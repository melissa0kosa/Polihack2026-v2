-- Contract version 7 (docs/contracts.md §2.11, §2.12, §2.15, issue #174): personalised study plan.
--
--   study_preferences             new, one row per user; a missing row means all defaults
--   study_tasks.actual_minutes    time actually spent, measured by the app
--   study_plans.adjustments       reason codes for why the plan changed (jsonb array)
--   study_plans.advice_text       optional AI suggestion, at most 300 characters

-- ---------------------------------------------------------------------------
-- study_plans, study_tasks
-- ---------------------------------------------------------------------------
alter table public.study_plans
  add column adjustments jsonb not null default '[]'
    constraint study_plans_adjustments_check check (jsonb_typeof(adjustments) = 'array'),
  add column advice_text text
    constraint study_plans_advice_text_check check (length(advice_text) <= 300);

alter table public.study_tasks
  add column actual_minutes integer
    constraint study_tasks_actual_minutes_check check (actual_minutes >= 0);

-- ---------------------------------------------------------------------------
-- study_preferences (§2.15)
-- ---------------------------------------------------------------------------

-- rest_days must be a JSON array of distinct weekdays mon .. sun.
create function public.valid_weekdays(d jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select case
           when jsonb_typeof(d) is distinct from 'array' then false
           else (
             select coalesce(bool_and(jsonb_typeof(e) = 'string'
                                      and e #>> '{}' in ('mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun')), true)
                    and count(*) = count(distinct e)
               from jsonb_array_elements(d) as e
           )
         end;
$$;

create table public.study_preferences (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null default auth.uid() references auth.users (id) on delete cascade,
  session_minutes   integer not null default 45
    check (session_minutes between 15 and 120 and session_minutes % 5 = 0),
  break_minutes     integer not null default 10 check (break_minutes between 0 and 30),
  rest_days         jsonb not null default '[]' check (public.valid_weekdays(rest_days)),
  preferred_time    text check (preferred_time ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),
  task_order        text not null default 'course_order'
    check (task_order in ('course_order', 'hardest_first')),
  mix               text not null default 'balanced'
    check (mix in ('balanced', 'more_cards', 'more_quizzes')),
  adapt_to_activity boolean not null default true,
  ai_advice         boolean not null default false,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  server_updated_at timestamptz not null default now(),
  unique (user_id, id)
);

-- One active (non-deleted) row per user.
create unique index study_preferences_one_per_user
  on public.study_preferences (user_id) where deleted_at is null;

create index study_preferences_sync_idx on public.study_preferences (user_id, server_updated_at);

create trigger set_server_updated_at before insert or update on public.study_preferences
  for each row execute function public.set_server_updated_at();

alter table public.study_preferences enable row level security;

create policy "owner can read" on public.study_preferences for select to authenticated
  using (user_id = (select auth.uid()));
create policy "owner can insert" on public.study_preferences for insert to authenticated
  with check (user_id = (select auth.uid()));
create policy "owner can update" on public.study_preferences for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

revoke all on public.study_preferences from anon;
revoke delete, truncate on public.study_preferences from authenticated;
