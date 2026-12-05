-- Tests for the contract v4 migration: study plan goals (issue #93).
-- Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

select plan(14);

insert into auth.users (id, email) values
  ('11111111-1111-4111-8111-111111111111', 'alice@example.com');

create function pg_temp.login_as(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
end;
$$;

-- ---------------------------------------------------------------------------
-- Structure
-- ---------------------------------------------------------------------------
select has_column('public', 'study_plans', 'goal', 'study_plans.goal exists');
select col_not_null('public', 'study_plans', 'goal', 'goal is not null');
select col_default_is('public', 'study_plans', 'goal', 'exam', 'goal defaults to exam');
select col_is_null('public', 'study_plans', 'exam_date', 'exam_date is nullable');
select has_column('public', 'study_plans', 'target_date', 'study_plans.target_date exists');

-- ---------------------------------------------------------------------------
-- Rules, as the user
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');

insert into public.courses (id, name, source) values
  ('c0000000-0000-4000-8000-000000000001', 'Algorithms', 'manual'),
  ('c0000000-0000-4000-8000-000000000002', 'Circuits', 'manual'),
  ('c0000000-0000-4000-8000-000000000003', 'Physics', 'manual'),
  ('c0000000-0000-4000-8000-000000000004', 'Chemistry', 'manual');

select lives_ok($$
  insert into public.study_plans (course_id, exam_date, hours_per_day, start_date, fits, required_hours_per_day, generated_at)
  values ('c0000000-0000-4000-8000-000000000001', '2027-01-20',
          '{"mon":2,"tue":2,"wed":1.5,"thu":2,"fri":0,"sat":4,"sun":0}', '2026-12-06', true, 1.6, now())
$$, 'an existing-style plan (no goal given) is an exam plan');

select is((select goal from public.study_plans where course_id = 'c0000000-0000-4000-8000-000000000001'),
          'exam', 'its goal is exam');

select lives_ok($$
  insert into public.study_plans (course_id, goal, target_date, hours_per_day, start_date, fits, required_hours_per_day, generated_at)
  values ('c0000000-0000-4000-8000-000000000002', 'catch_up', '2026-12-20',
          '{"mon":1,"tue":1,"wed":1,"thu":1,"fri":1,"sat":0,"sun":0}', '2026-12-06', true, 0.8, now())
$$, 'a catch-up plan with a target date and no exam date');

select lives_ok($$
  insert into public.study_plans (course_id, goal, hours_per_day, start_date, fits, required_hours_per_day, generated_at)
  values ('c0000000-0000-4000-8000-000000000003', 'keep_up',
          '{"mon":1,"tue":0,"wed":1,"thu":0,"fri":1,"sat":0,"sun":0}', '2026-12-06', true, 0.5, now())
$$, 'a keep-up plan with neither date');

select throws_ok($$
  insert into public.study_plans (course_id, goal, hours_per_day, start_date, fits, required_hours_per_day, generated_at)
  values ('c0000000-0000-4000-8000-000000000004', 'exam',
          '{"mon":1,"tue":0,"wed":1,"thu":0,"fri":1,"sat":0,"sun":0}', '2026-12-06', true, 0.5, now())
$$, '23514', null, 'an exam plan needs an exam date');

select throws_ok($$
  insert into public.study_plans (course_id, goal, exam_date, hours_per_day, start_date, fits, required_hours_per_day, generated_at)
  values ('c0000000-0000-4000-8000-000000000004', 'revise', '2027-01-20',
          '{"mon":1,"tue":0,"wed":1,"thu":0,"fri":1,"sat":0,"sun":0}', '2026-12-06', true, 0.5, now())
$$, '23514', null, 'only exam plans have an exam date');

select throws_ok($$
  insert into public.study_plans (course_id, goal, target_date, hours_per_day, start_date, fits, required_hours_per_day, generated_at)
  values ('c0000000-0000-4000-8000-000000000004', 'keep_up', '2027-01-20',
          '{"mon":1,"tue":0,"wed":1,"thu":0,"fri":1,"sat":0,"sun":0}', '2026-12-06', true, 0.5, now())
$$, '23514', null, 'keep-up plans have no target date');

select throws_ok($$
  insert into public.study_plans (course_id, goal, hours_per_day, start_date, fits, required_hours_per_day, generated_at)
  values ('c0000000-0000-4000-8000-000000000004', 'cram',
          '{"mon":1,"tue":0,"wed":1,"thu":0,"fri":1,"sat":0,"sun":0}', '2026-12-06', true, 0.5, now())
$$, '23514', null, 'unknown goals are rejected');

select lives_ok($$
  update public.study_plans set goal = 'revise', exam_date = null, target_date = '2027-01-10'
   where course_id = 'c0000000-0000-4000-8000-000000000001'
$$, 'changing the goal updates the same plan');

select * from finish();
rollback;
