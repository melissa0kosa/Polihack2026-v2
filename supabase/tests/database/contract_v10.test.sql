-- Tests for the contract v10 migration: break dates and pinned lectures (issue #179 / #264).
-- Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

select plan(17);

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
select col_default_is('public', 'study_preferences', 'break_dates', '[]'::jsonb, 'break_dates defaults to []');
select col_not_null('public', 'study_preferences', 'break_dates', 'break_dates is not null');
select col_default_is('public', 'study_plans', 'pinned_lecture_ids', '[]'::jsonb, 'pinned_lecture_ids defaults to []');
select col_not_null('public', 'study_plans', 'pinned_lecture_ids', 'pinned_lecture_ids is not null');

-- ---------------------------------------------------------------------------
-- break_dates, as the user
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');

insert into public.study_preferences (id) values ('a0000000-0000-4000-8000-000000000001');

select lives_ok($$
  update public.study_preferences set break_dates = '["2026-12-24", "2026-12-25", "2027-01-01"]'
$$, 'valid, distinct dates are accepted');
select lives_ok($$ update public.study_preferences set break_dates = '[]' $$, 'an empty list is accepted');
select lives_ok($$
  update public.study_preferences
     set break_dates = (select jsonb_agg(to_char(date '2027-01-01' + i, 'YYYY-MM-DD')) from generate_series(0, 119) as i)
$$, '120 dates are accepted');

select throws_ok($$
  update public.study_preferences
     set break_dates = (select jsonb_agg(to_char(date '2027-01-01' + i, 'YYYY-MM-DD')) from generate_series(0, 120) as i)
$$, '23514', null, 'more than 120 dates are rejected');
select throws_ok($$ update public.study_preferences set break_dates = '["2026-12-24", "2026-12-24"]' $$,
                 '23514', null, 'each date once');
select throws_ok($$ update public.study_preferences set break_dates = '["2026-02-30"]' $$,
                 '23514', null, 'a date that does not exist');
select throws_ok($$ update public.study_preferences set break_dates = '["24.12.2026"]' $$,
                 '23514', null, 'dates are YYYY-MM-DD');
select throws_ok($$ update public.study_preferences set break_dates = '[20261224]' $$,
                 '23514', null, 'dates are strings');
select throws_ok($$ update public.study_preferences set break_dates = '"2026-12-24"' $$,
                 '23514', null, 'break_dates is an array');

-- ---------------------------------------------------------------------------
-- pinned_lecture_ids
-- ---------------------------------------------------------------------------
insert into public.courses (id, user_id, name, source) values
  ('c0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', 'Algorithms', 'manual');
insert into public.study_plans (id, course_id, exam_date, hours_per_day, start_date, fits,
                                required_hours_per_day, generated_at)
values ('b0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000001', '2027-01-20',
        '{"mon":1,"tue":1,"wed":1,"thu":1,"fri":1,"sat":0,"sun":0}', '2026-12-06', true, 1, now());

select is((select pinned_lecture_ids from public.study_plans), '[]'::jsonb, 'a new plan pins nothing');
select lives_ok($$
  update public.study_plans
     set pinned_lecture_ids = '["d0000000-0000-4000-8000-000000000001", "D0000000-0000-4000-8000-000000000002"]'
$$, 'uuids are accepted');
select throws_ok($$
  update public.study_plans
     set pinned_lecture_ids = '["d0000000-0000-4000-8000-000000000001", "D0000000-0000-4000-8000-000000000001"]'
$$, '23514', null, 'each lecture once');
select throws_ok($$ update public.study_plans set pinned_lecture_ids = '["lecture 4"]' $$,
                 '23514', null, 'only uuids');

select * from finish();
rollback;
