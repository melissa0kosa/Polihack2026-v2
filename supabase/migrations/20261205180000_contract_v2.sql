-- Contract version 2 (docs/contracts.md, issue #27).
--
--   1. server_updated_at: sync cursor set by the server on every insert and update
--   2. lectures: suggested_title, and column ownership between the app and the worker
--   5. card_states: stability and difficulty are null before the first review
--
-- Points 3, 4 and 6 need no schema change: the worker already writes generated content with the
-- service-role key, soft delete already exists, and lectures.estimated_minutes is already nullable.

-- ---------------------------------------------------------------------------
-- 1. server_updated_at (contracts §1 "Sync cursor")
-- ---------------------------------------------------------------------------

-- Always overwrites whatever the client sent, so the cursor cannot be faked or set in the past.
-- clock_timestamp() (not now()) so rows written later in a long transaction still sort later.
create function public.set_server_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.server_updated_at := clock_timestamp();
  return new;
end;
$$;

do $$
declare
  t text;
begin
  foreach t in array array[
    'courses', 'source_files', 'lectures', 'notes', 'flashcards', 'card_states',
    'review_logs', 'quiz_questions', 'quiz_attempts', 'study_plans', 'study_tasks'
  ] loop
    execute format(
      'alter table public.%I add column server_updated_at timestamptz not null default now()', t);
    execute format(
      'create trigger set_server_updated_at before insert or update on public.%I
         for each row execute function public.set_server_updated_at()', t);
    -- Pulls filter on (user_id, server_updated_at) now; the updated_at index is no longer used.
    execute format('drop index public.%I', t || '_sync_idx');
    execute format(
      'create index %I on public.%I (user_id, server_updated_at)', t || '_sync_idx', t);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------
-- 2. lectures: suggested_title and column ownership (contracts §2.3)
-- ---------------------------------------------------------------------------
alter table public.lectures add column suggested_title text;

-- The app (role authenticated) may only write its own columns. Worker-owned columns (job_id,
-- error_code, source_language, slide_count, duration_sec, estimated_minutes, processed_at,
-- suggested_title, and status from 'processing' on) are written with the service role only.
--
-- A trigger rather than column privileges: PostgREST upserts (used by sync) also write id and
-- user_id in the ON CONFLICT branch, which column-level UPDATE grants would refuse.
--
-- The app may set status only to 'pending' or 'queued' (e.g. re-queue a failed lecture).
-- Pushing an unchanged status is allowed, so the app can rename a 'ready' lecture.
create function public.lectures_app_column_check()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  worker_cols_new jsonb;
  worker_cols_old jsonb;
begin
  if current_user not in ('authenticated', 'anon') then
    return new;  -- service role (worker) and migrations: no restriction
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
    'suggested_title', new.suggested_title);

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
      'suggested_title', old.suggested_title);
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

create trigger lectures_app_column_check before insert or update on public.lectures
  for each row execute function public.lectures_app_column_check();

-- ---------------------------------------------------------------------------
-- 5. card_states: FSRS stability and difficulty are null before the first review (contracts §2.7)
-- ---------------------------------------------------------------------------
alter table public.card_states alter column stability drop not null;
alter table public.card_states alter column difficulty drop not null;
alter table public.card_states add check (stability is null or stability >= 0);
alter table public.card_states add check (difficulty is null or difficulty between 0 and 10);
