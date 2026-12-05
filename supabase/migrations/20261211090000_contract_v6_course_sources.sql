-- Contract version 6, step 1 (docs/contracts.md §2.2, §2.3, §2.13, §2.14, issue #140):
-- one course can have several sources (Moodle + Teams).
--
--   course_sources              new: where a course's files come from (0..n per course)
--   source_files.course_source_id   the source a file was found in (null for uploads)
--   lectures.status 'duplicate' + duplicate_of   set by the worker for the same content in
--                                                 another file (§3.3 compare_lecture_ids)
--   merge_courses(target, source, dry_run)       merge course B into course A in one transaction
--
-- Step 2 (a later release) drops courses.source / moodle_site_url / moodle_course_id. They stay
-- here and keep being written for a course's first source, so older app builds keep syncing.

-- ---------------------------------------------------------------------------
-- course_sources (§2.13)
-- ---------------------------------------------------------------------------
-- folder_path is not here on purpose: it is local to each device and never synced.
create table public.course_sources (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null default auth.uid() references auth.users (id) on delete cascade,
  course_id         uuid not null,
  kind              text not null check (kind in ('folder', 'moodle')),
  name              text not null check (length(trim(name)) > 0),
  moodle_site_url   text,
  moodle_course_id  integer,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  server_updated_at timestamptz not null default now(),
  unique (user_id, id),
  -- A Moodle source names its Moodle course; a folder source has no Moodle fields.
  check (
    (kind = 'moodle' and moodle_site_url is not null and moodle_course_id is not null)
    or (kind = 'folder' and moodle_site_url is null and moodle_course_id is null)
  ),
  foreign key (user_id, course_id) references public.courses (user_id, id) on delete cascade
);

-- A Moodle course is a source of at most one live course.
create unique index course_sources_one_moodle_course
  on public.course_sources (user_id, moodle_site_url, moodle_course_id)
  where kind = 'moodle' and deleted_at is null;

create index course_sources_course_idx on public.course_sources (user_id, course_id);
create index course_sources_sync_idx on public.course_sources (user_id, server_updated_at);

create trigger set_server_updated_at before insert or update on public.course_sources
  for each row execute function public.set_server_updated_at();

alter table public.course_sources enable row level security;

create policy "owner can read" on public.course_sources for select to authenticated
  using (user_id = (select auth.uid()));
create policy "owner can insert" on public.course_sources for insert to authenticated
  with check (user_id = (select auth.uid()));
create policy "owner can update" on public.course_sources for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

revoke all on public.course_sources from anon;
revoke delete, truncate on public.course_sources from authenticated;

-- A course's first source has an id derived from the course id (uuid v5), the same on the server
-- and on every device (app: core/db/course_source_ids.dart). A device that finds a course without
-- a source (e.g. created by an older build) creates this row; two devices doing so write the same
-- row instead of two sources.
create extension if not exists "uuid-ossp" with schema extensions;

create function public.course_first_source_id(course_id uuid)
returns uuid
language sql
immutable
set search_path = ''
as $$
  select extensions.uuid_generate_v5('6f0b3d2a-6c64-4b8e-9a51-0c6e1d4b7f10'::uuid, course_id::text);
$$;

-- Backfill: one source per existing folder or Moodle course (manual courses have none). A
-- deleted course gets a deleted source.
insert into public.course_sources (id, user_id, course_id, kind, name, moodle_site_url,
                                   moodle_course_id, created_at, updated_at, deleted_at)
select public.course_first_source_id(c.id),
       c.user_id,
       c.id,
       c.source,
       case c.source when 'moodle' then 'Moodle: ' else 'Folder: ' end || c.name,
       case c.source when 'moodle' then c.moodle_site_url end,
       case c.source when 'moodle' then c.moodle_course_id end,
       c.created_at,
       c.updated_at,
       c.deleted_at
  from public.courses c
 where c.source = 'folder'
    or (c.source = 'moodle' and c.moodle_site_url is not null and c.moodle_course_id is not null);

-- ---------------------------------------------------------------------------
-- source_files.course_source_id (§2.2)
-- ---------------------------------------------------------------------------
alter table public.source_files
  add column course_source_id uuid,
  add foreign key (user_id, course_source_id)
    references public.course_sources (user_id, id) on delete cascade;

create index source_files_course_source_idx on public.source_files (user_id, course_source_id);

update public.source_files sf
   set course_source_id = cs.id
  from public.course_sources cs
 where cs.user_id = sf.user_id
   and cs.course_id = sf.course_id
   and cs.kind = sf.origin
   and sf.course_source_id is null;

-- ---------------------------------------------------------------------------
-- lectures: status 'duplicate' and duplicate_of (§2.3), both worker-owned
-- ---------------------------------------------------------------------------
alter table public.lectures drop constraint lectures_status_check;
alter table public.lectures add constraint lectures_status_check
  check (status in ('pending', 'queued', 'processing', 'ready', 'failed', 'duplicate'));

-- No foreign key: the other lecture may be soft-deleted later, and sync pushes lectures in any
-- order. The worker only sets it to a lecture of the same user.
alter table public.lectures add column duplicate_of uuid;

-- Same rules as in contract v2, with duplicate_of added to the worker-owned columns.
create or replace function public.lectures_app_column_check()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  worker_cols_new jsonb;
  worker_cols_old jsonb;
begin
  if current_user not in ('authenticated', 'anon') then
    return new;  -- service role (worker), merge_courses and migrations: no restriction
  end if;

  -- An upsert of an existing row fires BEFORE INSERT for the proposed row, then BEFORE UPDATE.
  -- Leave the check to the UPDATE trigger in that case, where the old values are known.
  if tg_op = 'INSERT' and exists (select 1 from public.lectures where id = new.id) then
    return new;
  end if;

  worker_cols_new := jsonb_build_object(
    'job_id', new.job_id, 'error_code', new.error_code, 'source_language', new.source_language,
    'slide_count', new.slide_count, 'duration_sec', new.duration_sec,
    'estimated_minutes', new.estimated_minutes, 'processed_at', new.processed_at,
    'suggested_title', new.suggested_title, 'duplicate_of', new.duplicate_of);

  if tg_op = 'INSERT' then
    if jsonb_strip_nulls(worker_cols_new) <> '{}'::jsonb then
      raise exception 'worker-owned lecture columns cannot be set by the app: %',
        (select string_agg(k, ', ') from jsonb_object_keys(jsonb_strip_nulls(worker_cols_new)) as k)
        using errcode = '42501';
    end if;
    if new.status not in ('pending', 'queued') then
      raise exception 'the app can only set lecture status to pending or queued, not %', new.status
        using errcode = '42501';
    end if;
  else
    worker_cols_old := jsonb_build_object(
      'job_id', old.job_id, 'error_code', old.error_code, 'source_language', old.source_language,
      'slide_count', old.slide_count, 'duration_sec', old.duration_sec,
      'estimated_minutes', old.estimated_minutes, 'processed_at', old.processed_at,
      'suggested_title', old.suggested_title, 'duplicate_of', old.duplicate_of);
    if worker_cols_new is distinct from worker_cols_old then
      raise exception 'worker-owned lecture columns cannot be changed by the app'
        using errcode = '42501';
    end if;
    if new.status is distinct from old.status and new.status not in ('pending', 'queued') then
      raise exception 'the app can only set lecture status to pending or queued, not %', new.status
        using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- merge_courses (§2.14)
-- ---------------------------------------------------------------------------
-- Security definer: users cannot write flashcards and quiz_questions themselves (§1). Every
-- statement is limited to auth.uid()'s rows, and both courses are checked first.
create function public.merge_courses(
  target_course_id uuid,
  source_course_id uuid,
  dry_run boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid          uuid := auth.uid();
  ts           timestamptz := now();
  next_index   integer;
  target_plan  uuid;
  n_moved      integer;
  n_duplicates integer;
  n_reviews    integer;
begin
  if target_course_id is null or source_course_id is null then
    raise exception 'course_not_found' using errcode = 'P0002';
  end if;
  if target_course_id = source_course_id then
    raise exception 'same_course' using errcode = '22023';
  end if;
  -- Lock both courses, so two merges of the same course cannot run at once.
  perform 1 from public.courses
    where id in (target_course_id, source_course_id) and user_id = uid and deleted_at is null
    for update;
  if (select count(*) from public.courses
       where id in (target_course_id, source_course_id) and user_id = uid and deleted_at is null) <> 2
  then
    raise exception 'course_not_found' using errcode = 'P0002';
  end if;

  -- Reviewed cards (at least one review) per live lecture of both courses.
  drop table if exists pg_temp.merge_reviewed;
  create temp table merge_reviewed on commit drop as
    select f.lecture_id, count(*)::integer as n
      from public.flashcards f
      join public.card_states s on s.user_id = f.user_id and s.card_id = f.id
     where f.user_id = uid
       and f.course_id in (target_course_id, source_course_id)
       and f.deleted_at is null and s.deleted_at is null and s.reps > 0
     group by f.lecture_id;

  -- Pairs of live lectures (one in A, one in B) whose live source files share a sha256. Each
  -- lecture is in at most one pair. keep_id has more review history; on a tie, A's lecture.
  drop table if exists pg_temp.merge_pairs;
  create temp table merge_pairs on commit drop as
    with files as (
      select sf.course_id, sf.lecture_id, sf.sha256
        from public.source_files sf
        join public.lectures l on l.id = sf.lecture_id and l.user_id = sf.user_id
       where sf.user_id = uid
         and sf.course_id in (target_course_id, source_course_id)
         and sf.deleted_at is null and l.deleted_at is null and l.course_id = sf.course_id
    ),
    matches as (
      select distinct a.lecture_id as a_id, b.lecture_id as b_id
        from files a
        join files b on b.sha256 = a.sha256
       where a.course_id = target_course_id and b.course_id = source_course_id
    ),
    one_per_b as (
      select distinct on (b_id) a_id, b_id from matches order by b_id, a_id
    ),
    one_per_a as (
      select distinct on (a_id) a_id, b_id from one_per_b order by a_id, b_id
    )
    select p.a_id, p.b_id,
           case when coalesce(rb.n, 0) > coalesce(ra.n, 0) then p.b_id else p.a_id end as keep_id,
           case when coalesce(rb.n, 0) > coalesce(ra.n, 0) then p.a_id else p.b_id end as drop_id
      from one_per_a p
      left join pg_temp.merge_reviewed ra on ra.lecture_id = p.a_id
      left join pg_temp.merge_reviewed rb on rb.lecture_id = p.b_id;

  select count(*) into n_moved
    from public.lectures
   where user_id = uid and course_id = source_course_id and deleted_at is null;
  select count(*) into n_duplicates from pg_temp.merge_pairs;
  select coalesce(sum(r.n), 0) into n_reviews
    from pg_temp.merge_reviewed r
   where r.lecture_id not in (select drop_id from pg_temp.merge_pairs)
     and exists (select 1 from public.lectures l
                  where l.id = r.lecture_id and l.user_id = uid and l.deleted_at is null);

  if dry_run then
    return jsonb_build_object('moved_lectures', n_moved, 'removed_duplicates', n_duplicates,
                              'kept_reviews', n_reviews);
  end if;

  -- 3. B's live lectures go after A's, in their old order (before they are moved).
  select coalesce(max(order_index) + 1, 0) into next_index
    from public.lectures
   where user_id = uid and course_id = target_course_id and deleted_at is null;

  update public.lectures l
     set order_index = next_index + o.rn - 1, course_id = target_course_id, updated_at = ts
    from (select id, row_number() over (order by order_index, created_at, id) as rn
            from public.lectures
           where user_id = uid and course_id = source_course_id and deleted_at is null) o
   where l.id = o.id;

  -- 1. Everything else of B moves to A (deleted rows too, so nothing points at course B).
  update public.lectures set course_id = target_course_id, updated_at = ts
   where user_id = uid and course_id = source_course_id;
  update public.course_sources set course_id = target_course_id, updated_at = ts
   where user_id = uid and course_id = source_course_id;
  update public.source_files set course_id = target_course_id, updated_at = ts
   where user_id = uid and course_id = source_course_id;
  update public.flashcards set course_id = target_course_id, updated_at = ts
   where user_id = uid and course_id = source_course_id;
  update public.quiz_questions set course_id = target_course_id, updated_at = ts
   where user_id = uid and course_id = source_course_id;
  update public.quiz_attempts set course_id = target_course_id, updated_at = ts
   where user_id = uid and course_id = source_course_id;

  -- 2. Duplicates: the dropped lecture's files point to the kept one; the dropped lecture, its
  -- flashcards and quiz questions are soft-deleted (their review history stays, §1). Study
  -- tasks and quiz attempts of the dropped lecture count for the kept one.
  update public.source_files sf set lecture_id = p.keep_id, updated_at = ts
    from pg_temp.merge_pairs p
   where sf.user_id = uid and sf.lecture_id = p.drop_id;
  update public.study_tasks t set lecture_id = p.keep_id, updated_at = ts
    from pg_temp.merge_pairs p
   where t.user_id = uid and t.lecture_id = p.drop_id;
  update public.quiz_attempts a set lecture_id = p.keep_id, updated_at = ts
    from pg_temp.merge_pairs p
   where a.user_id = uid and a.lecture_id = p.drop_id;
  update public.flashcards f set deleted_at = ts, updated_at = ts
    from pg_temp.merge_pairs p
   where f.user_id = uid and f.lecture_id = p.drop_id and f.deleted_at is null;
  update public.quiz_questions q set deleted_at = ts, updated_at = ts
    from pg_temp.merge_pairs p
   where q.user_id = uid and q.lecture_id = p.drop_id and q.deleted_at is null;
  update public.lectures l set deleted_at = ts, updated_at = ts
    from pg_temp.merge_pairs p
   where l.user_id = uid and l.id = p.drop_id and l.deleted_at is null;

  -- 4. B's done study tasks move into A's plan; B's plan is soft-deleted. When A has no plan
  -- yet, B's plan becomes A's instead, so no study time is lost.
  select id into target_plan
    from public.study_plans
   where user_id = uid and course_id = target_course_id and deleted_at is null
   order by generated_at desc
   limit 1;

  if target_plan is null then
    update public.study_plans set course_id = target_course_id, updated_at = ts
     where user_id = uid and course_id = source_course_id and deleted_at is null;
  else
    update public.study_tasks t set plan_id = target_plan, updated_at = ts
      from public.study_plans sp
     where sp.user_id = uid and sp.course_id = source_course_id and sp.deleted_at is null
       and t.user_id = uid and t.plan_id = sp.id and t.deleted_at is null
       and t.done_at is not null;
    update public.study_tasks t set deleted_at = ts, updated_at = ts
      from public.study_plans sp
     where sp.user_id = uid and sp.course_id = source_course_id and sp.deleted_at is null
       and t.user_id = uid and t.plan_id = sp.id and t.deleted_at is null;
    update public.study_plans set deleted_at = ts, updated_at = ts
     where user_id = uid and course_id = source_course_id and deleted_at is null;
  end if;

  update public.courses set deleted_at = ts, updated_at = ts
   where user_id = uid and id = source_course_id;
  update public.courses set updated_at = ts
   where user_id = uid and id = target_course_id;

  return jsonb_build_object('moved_lectures', n_moved, 'removed_duplicates', n_duplicates,
                            'kept_reviews', n_reviews);
end;
$$;

revoke all on function public.merge_courses(uuid, uuid, boolean) from public, anon;
grant execute on function public.merge_courses(uuid, uuid, boolean) to authenticated;
