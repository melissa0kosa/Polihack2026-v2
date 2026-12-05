-- Initial schema: tables from docs/contracts.md (contract version 1), §2.
--
-- Conventions (contracts §1):
--   * ids are client- or worker-generated UUIDs (no server default needed, but one is provided)
--   * every table has user_id, created_at, updated_at, deleted_at (soft delete, never hard-delete)
--   * enums are lowercase text values, enforced with CHECK constraints
--   * local-only fields (courses.folder_path, source_files.local_path) are not stored here
--
-- Ownership:
--   * every child row references its parent through (user_id, parent_id), so a row can never
--     point at another user's course, lecture, card or plan
--   * users can read, insert and update their own rows; nobody can DELETE through the API
--     (soft delete via deleted_at only)
--   * notes, flashcards and quiz_questions are written by the worker with the service-role key
--     (bypasses RLS); users can only read them

-- ---------------------------------------------------------------------------
-- courses (§2.1)
-- ---------------------------------------------------------------------------
create table public.courses (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name             text not null check (length(trim(name)) > 0),
  code             text,
  source           text not null check (source in ('folder', 'moodle', 'manual')),
  moodle_site_url  text,
  moodle_course_id integer,
  color            text check (color ~ '^#[0-9A-Fa-f]{6}$'),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz,
  unique (user_id, id)
);

-- ---------------------------------------------------------------------------
-- source_files (§2.2)
-- ---------------------------------------------------------------------------
create table public.source_files (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null default auth.uid() references auth.users (id) on delete cascade,
  course_id        uuid not null,
  -- Back-pointer to the lecture made from this file. No foreign key on purpose:
  -- lectures.source_file_id already references source_files, and a second FK would create a
  -- cycle that offline sync could not push in any order.
  lecture_id       uuid,
  origin           text not null check (origin in ('folder', 'moodle', 'upload')),
  file_name        text not null check (length(file_name) > 0),
  mime_type        text not null,
  size_bytes       bigint not null check (size_bytes >= 0),
  sha256           text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  moodle_file_url  text,
  file_modified_at timestamptz not null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz,
  unique (user_id, id),
  foreign key (user_id, course_id) references public.courses (user_id, id) on delete cascade
);

-- ---------------------------------------------------------------------------
-- lectures (§2.3)
-- ---------------------------------------------------------------------------
create table public.lectures (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null default auth.uid() references auth.users (id) on delete cascade,
  course_id         uuid not null,
  source_file_id    uuid not null,
  title             text not null,
  order_index       integer not null default 0 check (order_index >= 0),
  status            text not null default 'pending'
                      check (status in ('pending', 'queued', 'processing', 'ready', 'failed')),
  job_id            uuid,
  error_code        text,
  source_language   text,
  output_language   text not null,
  slide_count       integer check (slide_count >= 0),
  duration_sec      double precision check (duration_sec >= 0),
  -- The contract lists this as a plain int, but the app creates the lecture (status 'pending')
  -- before the worker has computed it, so it must be nullable until processing finishes (#27).
  estimated_minutes integer check (estimated_minutes >= 0),
  processed_at      timestamptz,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  unique (user_id, id),
  foreign key (user_id, course_id) references public.courses (user_id, id) on delete cascade,
  foreign key (user_id, source_file_id) references public.source_files (user_id, id) on delete cascade
);

-- ---------------------------------------------------------------------------
-- notes (§2.5), written by the worker
-- ---------------------------------------------------------------------------
create table public.notes (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users (id) on delete cascade,
  lecture_id   uuid not null,
  language     text not null,
  content      jsonb not null check (jsonb_typeof(content) = 'object'),
  verified     boolean not null default false,
  model        text not null,
  generated_at timestamptz not null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz,
  foreign key (user_id, lecture_id) references public.lectures (user_id, id) on delete cascade
);

-- One live note per lecture and output language.
create unique index notes_one_per_lecture_language
  on public.notes (lecture_id, language) where deleted_at is null;

-- ---------------------------------------------------------------------------
-- flashcards (§2.6), written by the worker
-- ---------------------------------------------------------------------------
create table public.flashcards (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users (id) on delete cascade,
  lecture_id  uuid not null,
  course_id   uuid not null,
  front       text not null,
  back        text not null,
  concept_id  text,
  bloom_level text not null
                check (bloom_level in ('remember', 'understand', 'apply', 'analyze', 'evaluate', 'create')),
  citations   jsonb not null default '[]' check (jsonb_typeof(citations) = 'array'),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  unique (user_id, id),
  foreign key (user_id, lecture_id) references public.lectures (user_id, id) on delete cascade,
  foreign key (user_id, course_id) references public.courses (user_id, id) on delete cascade
);

-- ---------------------------------------------------------------------------
-- card_states (§2.7), FSRS state, written only by the app
-- ---------------------------------------------------------------------------
create table public.card_states (
  user_id        uuid not null default auth.uid() references auth.users (id) on delete cascade,
  card_id        uuid not null,
  state          text not null check (state in ('new', 'learning', 'review', 'relearning')),
  due            timestamptz not null,
  stability      double precision not null,
  difficulty     double precision not null,
  scheduled_days integer not null default 0 check (scheduled_days >= 0),
  reps           integer not null default 0 check (reps >= 0),
  lapses         integer not null default 0 check (lapses >= 0),
  step           integer check (step >= 0),
  last_review    timestamptz,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted_at     timestamptz,
  primary key (user_id, card_id),
  foreign key (user_id, card_id) references public.flashcards (user_id, id) on delete cascade
);

-- ---------------------------------------------------------------------------
-- review_logs (§2.8)
-- ---------------------------------------------------------------------------
create table public.review_logs (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null default auth.uid() references auth.users (id) on delete cascade,
  card_id      uuid not null,
  rating       smallint not null check (rating between 1 and 4),
  state_before text not null check (state_before in ('new', 'learning', 'review', 'relearning')),
  reviewed_at  timestamptz not null,
  duration_ms  integer not null check (duration_ms >= 0),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz,
  foreign key (user_id, card_id) references public.flashcards (user_id, id) on delete cascade
);

-- ---------------------------------------------------------------------------
-- quiz_questions (§2.9), written by the worker
-- ---------------------------------------------------------------------------
create table public.quiz_questions (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null references auth.users (id) on delete cascade,
  lecture_id        uuid not null,
  course_id         uuid not null,
  question          text not null,
  options           jsonb not null check (jsonb_typeof(options) = 'array' and jsonb_array_length(options) = 4),
  correct_option_id text not null check (correct_option_id in ('a', 'b', 'c', 'd')),
  explanation       text not null,
  topic             text not null,
  concept_id        text,
  bloom_level       text not null
                      check (bloom_level in ('remember', 'understand', 'apply', 'analyze', 'evaluate', 'create')),
  difficulty        text not null check (difficulty in ('easy', 'medium', 'hard')),
  citations         jsonb not null default '[]' check (jsonb_typeof(citations) = 'array'),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  foreign key (user_id, lecture_id) references public.lectures (user_id, id) on delete cascade,
  foreign key (user_id, course_id) references public.courses (user_id, id) on delete cascade
);

-- ---------------------------------------------------------------------------
-- quiz_attempts (§2.10)
-- ---------------------------------------------------------------------------
create table public.quiz_attempts (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  course_id   uuid not null,
  lecture_id  uuid,  -- null = whole-course quiz
  started_at  timestamptz not null,
  finished_at timestamptz,
  answers     jsonb not null default '[]' check (jsonb_typeof(answers) = 'array'),
  score       double precision not null default 0 check (score between 0 and 1),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  check (finished_at is null or finished_at >= started_at),
  foreign key (user_id, course_id) references public.courses (user_id, id) on delete cascade,
  foreign key (user_id, lecture_id) references public.lectures (user_id, id) on delete cascade
);

-- ---------------------------------------------------------------------------
-- study_plans (§2.11)
-- ---------------------------------------------------------------------------

-- hours_per_day must be exactly { mon .. sun }, each a number from 0 to 16 in steps of 0.5.
create function public.valid_hours_per_day(h jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  -- CASE (not AND) so the numeric cast only runs on numbers: SQL does not guarantee
  -- short-circuit evaluation. A missing key gives jsonb_typeof(null) = null -> false.
  select case
           when jsonb_typeof(h) is distinct from 'object' then false
           when (select count(*) from jsonb_object_keys(h)) <> 7 then false
           else (
             select bool_and(
                      case
                        when jsonb_typeof(h -> d) is distinct from 'number' then false
                        else (h ->> d)::numeric between 0 and 16
                             and mod((h ->> d)::numeric * 2, 1) = 0
                      end)
               from unnest(array['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun']) as d
           )
         end;
$$;

create table public.study_plans (
  id                     uuid primary key default gen_random_uuid(),
  user_id                uuid not null default auth.uid() references auth.users (id) on delete cascade,
  course_id              uuid not null,
  exam_date              date not null,
  hours_per_day          jsonb not null check (public.valid_hours_per_day(hours_per_day)),
  start_date             date not null,
  fits                   boolean not null,
  required_hours_per_day double precision not null check (required_hours_per_day >= 0),
  generated_at           timestamptz not null,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  deleted_at             timestamptz,
  unique (user_id, id),
  foreign key (user_id, course_id) references public.courses (user_id, id) on delete cascade
);

-- One active (non-deleted) plan per course.
create unique index study_plans_one_active_per_course
  on public.study_plans (course_id) where deleted_at is null;

-- ---------------------------------------------------------------------------
-- study_tasks (§2.12)
-- ---------------------------------------------------------------------------
create table public.study_tasks (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null default auth.uid() references auth.users (id) on delete cascade,
  plan_id           uuid not null,
  date              date not null,
  phase             text not null check (phase in ('learn', 'review', 'final')),
  type              text not null check (type in ('learn_lecture', 'review_cards', 'quiz', 'mock_exam')),
  lecture_id        uuid,
  card_count        integer check (card_count >= 0),
  estimated_minutes integer not null check (estimated_minutes >= 0),
  done_at           timestamptz,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  foreign key (user_id, plan_id) references public.study_plans (user_id, id) on delete cascade,
  foreign key (user_id, lecture_id) references public.lectures (user_id, id) on delete cascade
);

-- ---------------------------------------------------------------------------
-- Indexes: foreign keys, sync pulls (user_id, updated_at), due cards
-- ---------------------------------------------------------------------------
create index courses_sync_idx        on public.courses        (user_id, updated_at);
create index source_files_sync_idx   on public.source_files   (user_id, updated_at);
create index source_files_course_idx on public.source_files   (user_id, course_id);
create index source_files_sha_idx    on public.source_files   (user_id, sha256);
create index lectures_sync_idx       on public.lectures       (user_id, updated_at);
create index lectures_course_idx     on public.lectures       (user_id, course_id, order_index);
create index lectures_source_idx     on public.lectures       (user_id, source_file_id);
create index notes_sync_idx          on public.notes          (user_id, updated_at);
create index notes_lecture_idx       on public.notes          (user_id, lecture_id);
create index flashcards_sync_idx     on public.flashcards     (user_id, updated_at);
create index flashcards_lecture_idx  on public.flashcards     (user_id, lecture_id);
create index flashcards_course_idx   on public.flashcards     (user_id, course_id);
create index card_states_sync_idx    on public.card_states    (user_id, updated_at);
create index card_states_due_idx     on public.card_states    (user_id, due) where deleted_at is null;
create index review_logs_sync_idx    on public.review_logs    (user_id, updated_at);
create index review_logs_card_idx    on public.review_logs    (user_id, card_id);
create index quiz_questions_sync_idx on public.quiz_questions (user_id, updated_at);
create index quiz_questions_lecture_idx on public.quiz_questions (user_id, lecture_id);
create index quiz_questions_course_idx  on public.quiz_questions (user_id, course_id);
create index quiz_attempts_sync_idx  on public.quiz_attempts  (user_id, updated_at);
create index quiz_attempts_course_idx on public.quiz_attempts (user_id, course_id);
create index quiz_attempts_lecture_idx on public.quiz_attempts (user_id, lecture_id);
create index study_plans_sync_idx    on public.study_plans    (user_id, updated_at);
create index study_tasks_sync_idx    on public.study_tasks    (user_id, updated_at);
create index study_tasks_plan_idx    on public.study_tasks    (user_id, plan_id, date);
create index study_tasks_lecture_idx on public.study_tasks    (user_id, lecture_id);

-- ---------------------------------------------------------------------------
-- Row-level security
-- ---------------------------------------------------------------------------
alter table public.courses        enable row level security;
alter table public.source_files   enable row level security;
alter table public.lectures       enable row level security;
alter table public.notes          enable row level security;
alter table public.flashcards     enable row level security;
alter table public.card_states    enable row level security;
alter table public.review_logs    enable row level security;
alter table public.quiz_questions enable row level security;
alter table public.quiz_attempts  enable row level security;
alter table public.study_plans    enable row level security;
alter table public.study_tasks    enable row level security;

-- Tables the app writes: owner can select, insert, update. No delete policy (soft delete only).
do $$
declare
  t text;
begin
  foreach t in array array[
    'courses', 'source_files', 'lectures', 'card_states', 'review_logs',
    'quiz_attempts', 'study_plans', 'study_tasks'
  ] loop
    execute format(
      'create policy "owner can read" on public.%I for select to authenticated
         using (user_id = (select auth.uid()))', t);
    execute format(
      'create policy "owner can insert" on public.%I for insert to authenticated
         with check (user_id = (select auth.uid()))', t);
    execute format(
      'create policy "owner can update" on public.%I for update to authenticated
         using (user_id = (select auth.uid()))
         with check (user_id = (select auth.uid()))', t);
  end loop;
end;
$$;

-- Tables the worker writes (service role, bypasses RLS): owner can only read.
do $$
declare
  t text;
begin
  foreach t in array array['notes', 'flashcards', 'quiz_questions'] loop
    execute format(
      'create policy "owner can read" on public.%I for select to authenticated
         using (user_id = (select auth.uid()))', t);
  end loop;
end;
$$;

-- Defence in depth: the API roles never get DELETE, and anon gets nothing.
revoke all on all tables in schema public from anon;
revoke delete, truncate on all tables in schema public from authenticated;
revoke insert, update on public.notes, public.flashcards, public.quiz_questions from authenticated;
