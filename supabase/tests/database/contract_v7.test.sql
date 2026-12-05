-- Tests for the contract v7 migration: personalised study plan (issue #174).
-- Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

select plan(22);

insert into auth.users (id, email) values
  ('11111111-1111-4111-8111-111111111111', 'alice@example.com'),
  ('22222222-2222-4222-8222-222222222222', 'bob@example.com');

create function pg_temp.login_as(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
end;
$$;

-- ---------------------------------------------------------------------------
-- Structure
-- ---------------------------------------------------------------------------
select has_table('public', 'study_preferences', 'study_preferences exists');
select has_column('public', 'study_tasks', 'actual_minutes', 'study_tasks.actual_minutes exists');
select col_is_null('public', 'study_tasks', 'actual_minutes', 'actual_minutes is nullable');
select col_default_is('public', 'study_plans', 'adjustments', '[]'::jsonb, 'adjustments defaults to []');
select has_column('public', 'study_plans', 'advice_text', 'study_plans.advice_text exists');
select has_trigger('public', 'study_preferences', 'set_server_updated_at', 'sync cursor trigger');

-- ---------------------------------------------------------------------------
-- study_preferences, as the user
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');

select lives_ok($$
  insert into public.study_preferences (id) values ('a0000000-0000-4000-8000-000000000001')
$$, 'a row with only an id gets the defaults');

select results_eq($$
  select session_minutes, break_minutes, rest_days, preferred_time, task_order, mix, adapt_to_activity, ai_advice
    from public.study_preferences
$$, $$
  values (45, 10, '[]'::jsonb, null::text, 'course_order'::text, 'balanced'::text, true, false)
$$, 'defaults as in §2.15');

select lives_ok($$
  update public.study_preferences
     set session_minutes = 30, break_minutes = 0, rest_days = '["sat", "sun"]',
         preferred_time = '07:30', task_order = 'hardest_first', mix = 'more_quizzes',
         adapt_to_activity = false, ai_advice = true
$$, 'every field can be changed within its range');

select throws_ok($$ update public.study_preferences set session_minutes = 10 $$,
  '23514', null, 'session shorter than 15 minutes');
select throws_ok($$ update public.study_preferences set session_minutes = 47 $$,
  '23514', null, 'session not in steps of 5');
select throws_ok($$ update public.study_preferences set break_minutes = 31 $$,
  '23514', null, 'break longer than 30 minutes');
select throws_ok($$ update public.study_preferences set rest_days = '["sat", "sat"]' $$,
  '23514', null, 'a rest day twice');
select throws_ok($$ update public.study_preferences set rest_days = '["saturday"]' $$,
  '23514', null, 'an unknown weekday');
select throws_ok($$ update public.study_preferences set rest_days = '"sat"' $$,
  '23514', null, 'rest_days not an array');
select throws_ok($$ update public.study_preferences set preferred_time = '24:00' $$,
  '23514', null, 'an invalid time');
select throws_ok($$ update public.study_preferences set mix = 'only_cards' $$,
  '23514', null, 'an unknown mix');

select throws_ok($$
  insert into public.study_preferences (id) values ('a0000000-0000-4000-8000-000000000002')
$$, '23505', null, 'one active row per user');

select pg_temp.login_as('22222222-2222-4222-8222-222222222222');
select is_empty($$ select * from public.study_preferences $$, 'another user sees nothing');
select lives_ok($$
  insert into public.study_preferences (id) values ('b0000000-0000-4000-8000-000000000001')
$$, 'another user has their own row');

-- ---------------------------------------------------------------------------
-- study_plans, study_tasks
-- ---------------------------------------------------------------------------
reset role;
insert into public.courses (id, user_id, name, source) values
  ('c0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', 'Algorithms', 'manual');

select throws_ok($$
  insert into public.study_plans (user_id, course_id, exam_date, hours_per_day, start_date, fits,
                                  required_hours_per_day, generated_at, adjustments)
  select '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001', '2027-01-20',
         '{"mon":1,"tue":1,"wed":1,"thu":1,"fri":1,"sat":0,"sun":0}', '2026-12-06', true, 1, now(),
         '{"code":"pace"}'
$$, '23514', null, 'adjustments must be an array');

select throws_ok($$
  insert into public.study_plans (user_id, course_id, exam_date, hours_per_day, start_date, fits,
                                  required_hours_per_day, generated_at, advice_text)
  select '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001', '2027-01-20',
         '{"mon":1,"tue":1,"wed":1,"thu":1,"fri":1,"sat":0,"sun":0}', '2026-12-06', true, 1, now(),
         repeat('x', 301)
$$, '23514', null, 'advice_text at most 300 characters');

select * from finish();
rollback;
