-- Tests for the contract v6 migration: course sources, duplicate lectures, merge_courses
-- (issue #140, docs/contracts.md §2.2, §2.3, §2.13, §2.14).
-- Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

select plan(38);

insert into auth.users (id, email) values
  ('11111111-1111-4111-8111-111111111111', 'alice@example.com'),
  ('22222222-2222-4222-8222-222222222222', 'bob@example.com');

create function pg_temp.login_as(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
end;
$$;

create function pg_temp.logout() returns void language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- Structure
-- ---------------------------------------------------------------------------
select has_table('public', 'course_sources', 'course_sources exists');
select has_column('public', 'source_files', 'course_source_id', 'source_files.course_source_id exists');
select has_column('public', 'lectures', 'duplicate_of', 'lectures.duplicate_of exists');
select has_function('public', 'merge_courses', array['uuid', 'uuid', 'boolean'], 'merge_courses exists');
select is(public.course_first_source_id('c0000000-0000-4000-8000-00000000000a'),
          '67334cdc-ba2e-5db1-9480-b94fdf32c63f'::uuid, 'first source id is uuid v5 of the course id (same vector as the app test)');
select is(public.course_first_source_id('3f2c1e5a-9b7d-4c8e-a1f0-123456789abc'),
          '44db342d-559c-5b3c-998a-bfc2bb46e635'::uuid, 'second test vector');

-- ---------------------------------------------------------------------------
-- Fixture (as postgres): Alice has course A (Teams folder) and B (Moodle) for the same subject.
--   A: la1 (file sha X, 1 reviewed card), la2 (file sha Y)
--   B: lb1 (file sha X, 2 reviewed cards), lb2 (file sha Z)
-- ---------------------------------------------------------------------------
insert into public.courses (id, user_id, name, source, moodle_site_url, moodle_course_id) values
  ('c0000000-0000-4000-8000-00000000000a', '11111111-1111-4111-8111-111111111111', 'Linear Algebra', 'folder', null, null),
  ('c0000000-0000-4000-8000-00000000000b', '11111111-1111-4111-8111-111111111111', 'Algebră liniară', 'moodle', 'https://moodle.example.edu', 42),
  ('c0000000-0000-4000-8000-0000000000bb', '22222222-2222-4222-8222-222222222222', 'Bob''s course', 'manual', null, null);

insert into public.course_sources (id, user_id, course_id, kind, name, moodle_site_url, moodle_course_id) values
  ('5c000000-0000-4000-8000-00000000000a', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000a', 'folder', 'Teams: Linear Algebra', null, null),
  ('5c000000-0000-4000-8000-00000000000b', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000b', 'moodle', 'Moodle: Algebră liniară', 'https://moodle.example.edu', 42);

insert into public.source_files (id, user_id, course_id, course_source_id, lecture_id, origin, file_name, mime_type,
                                 size_bytes, sha256, file_modified_at) values
  ('f0000000-0000-4000-8000-0000000000a1', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000a', '5c000000-0000-4000-8000-00000000000a', 'd0000000-0000-4000-8000-0000000000a1', 'folder', 'Curs 1.pdf', 'application/pdf', 1, repeat('a', 64), now()),
  ('f0000000-0000-4000-8000-0000000000a2', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000a', '5c000000-0000-4000-8000-00000000000a', 'd0000000-0000-4000-8000-0000000000a2', 'folder', 'Curs 2.pdf', 'application/pdf', 1, repeat('b', 64), now()),
  ('f0000000-0000-4000-8000-0000000000b1', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000b', '5c000000-0000-4000-8000-00000000000b', 'd0000000-0000-4000-8000-0000000000b1', 'moodle', 'Curs 1.pdf', 'application/pdf', 1, repeat('a', 64), now()),
  ('f0000000-0000-4000-8000-0000000000b2', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000b', '5c000000-0000-4000-8000-00000000000b', 'd0000000-0000-4000-8000-0000000000b2', 'moodle', 'Curs 3.pdf', 'application/pdf', 1, repeat('c', 64), now());

insert into public.lectures (id, user_id, course_id, source_file_id, title, order_index, status, output_language) values
  ('d0000000-0000-4000-8000-0000000000a1', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000a', 'f0000000-0000-4000-8000-0000000000a1', 'Curs 1', 0, 'ready', 'en'),
  ('d0000000-0000-4000-8000-0000000000a2', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000a', 'f0000000-0000-4000-8000-0000000000a2', 'Curs 2', 1, 'ready', 'en'),
  ('d0000000-0000-4000-8000-0000000000b1', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000b', 'f0000000-0000-4000-8000-0000000000b1', 'Curs 1', 0, 'ready', 'en'),
  ('d0000000-0000-4000-8000-0000000000b2', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000b', 'f0000000-0000-4000-8000-0000000000b2', 'Curs 3', 1, 'ready', 'en');

insert into public.flashcards (id, user_id, lecture_id, course_id, front, back, bloom_level) values
  ('ca000000-0000-4000-8000-0000000000a1', '11111111-1111-4111-8111-111111111111', 'd0000000-0000-4000-8000-0000000000a1', 'c0000000-0000-4000-8000-00000000000a', 'q', 'a', 'remember'),
  ('ca000000-0000-4000-8000-0000000000b1', '11111111-1111-4111-8111-111111111111', 'd0000000-0000-4000-8000-0000000000b1', 'c0000000-0000-4000-8000-00000000000b', 'q', 'a', 'remember'),
  ('ca000000-0000-4000-8000-0000000000b2', '11111111-1111-4111-8111-111111111111', 'd0000000-0000-4000-8000-0000000000b1', 'c0000000-0000-4000-8000-00000000000b', 'q', 'a', 'remember');

insert into public.card_states (user_id, card_id, state, due, stability, difficulty, reps) values
  ('11111111-1111-4111-8111-111111111111', 'ca000000-0000-4000-8000-0000000000a1', 'review', now(), 1, 5, 1),
  ('11111111-1111-4111-8111-111111111111', 'ca000000-0000-4000-8000-0000000000b1', 'review', now(), 1, 5, 3),
  ('11111111-1111-4111-8111-111111111111', 'ca000000-0000-4000-8000-0000000000b2', 'review', now(), 1, 5, 2);

insert into public.study_plans (id, user_id, course_id, exam_date, hours_per_day, start_date, fits,
                                required_hours_per_day, generated_at) values
  ('b0000000-0000-4000-8000-00000000000a', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000a', '2027-01-20',
   '{"mon":1,"tue":1,"wed":1,"thu":1,"fri":1,"sat":0,"sun":0}', '2026-12-06', true, 1, now()),
  ('b0000000-0000-4000-8000-00000000000b', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000b', '2027-01-20',
   '{"mon":1,"tue":1,"wed":1,"thu":1,"fri":1,"sat":0,"sun":0}', '2026-12-06', true, 1, now());

insert into public.study_tasks (id, user_id, plan_id, date, phase, type, lecture_id, estimated_minutes, done_at) values
  ('7a000000-0000-4000-8000-0000000000d1', '11111111-1111-4111-8111-111111111111', 'b0000000-0000-4000-8000-00000000000b', '2026-12-07', 'learn', 'learn_lecture', 'd0000000-0000-4000-8000-0000000000b2', 30, now()),
  ('7a000000-0000-4000-8000-0000000000d2', '11111111-1111-4111-8111-111111111111', 'b0000000-0000-4000-8000-00000000000b', '2026-12-08', 'learn', 'learn_lecture', 'd0000000-0000-4000-8000-0000000000b1', 30, null);

-- ---------------------------------------------------------------------------
-- course_sources rules
-- ---------------------------------------------------------------------------
select throws_ok($$
  insert into public.course_sources (user_id, course_id, kind, name, moodle_site_url, moodle_course_id)
  values ('11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000a', 'moodle', 'Moodle again',
          'https://moodle.example.edu', 42)
$$, '23505', null, 'a Moodle course is a source of at most one live course');
select throws_ok($$
  insert into public.course_sources (user_id, course_id, kind, name, moodle_site_url, moodle_course_id)
  values ('11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000a', 'folder', 'Folder', 'https://x', 1)
$$, '23514', null, 'a folder source has no Moodle fields');
select throws_ok($$
  insert into public.course_sources (user_id, course_id, kind, name)
  values ('11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000a', 'moodle', 'Moodle')
$$, '23514', null, 'a Moodle source names its Moodle course');

select pg_temp.login_as('22222222-2222-4222-8222-222222222222');
select is((select count(*)::int from public.course_sources), 0, 'Bob does not see Alice''s sources');
select throws_ok($$
  insert into public.course_sources (user_id, course_id, kind, name)
  values ('11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-00000000000a', 'folder', 'x')
$$, '42501', null, 'Bob cannot add a source for Alice');

select pg_temp.login_as('11111111-1111-4111-8111-111111111111');
select is((select count(*)::int from public.course_sources), 2, 'Alice sees her two sources');
select lives_ok($$
  insert into public.course_sources (id, course_id, kind, name)
  values ('5c000000-0000-4000-8000-0000000000a2', 'c0000000-0000-4000-8000-00000000000a', 'folder', 'Teams: Seminar')
$$, 'Alice adds a second source to course A');
select throws_ok($$ delete from public.course_sources where id = '5c000000-0000-4000-8000-0000000000a2' $$,
                 '42501', null, 'sources are soft-deleted only');
select is((select server_updated_at is not null from public.course_sources where id = '5c000000-0000-4000-8000-0000000000a2'),
          true, 'the server sets server_updated_at');

-- ---------------------------------------------------------------------------
-- lectures: duplicate is worker-owned
-- ---------------------------------------------------------------------------
select throws_ok($$ update public.lectures set status = 'duplicate' where id = 'd0000000-0000-4000-8000-0000000000a2' $$,
                 '42501', null, 'the app cannot set status duplicate');
select throws_ok($$ update public.lectures set duplicate_of = 'd0000000-0000-4000-8000-0000000000a1'
                     where id = 'd0000000-0000-4000-8000-0000000000a2' $$,
                 '42501', null, 'the app cannot set duplicate_of');

select pg_temp.logout();
update public.lectures set status = 'duplicate', duplicate_of = 'd0000000-0000-4000-8000-0000000000a1'
 where id = 'd0000000-0000-4000-8000-0000000000a2';
select is((select status from public.lectures where id = 'd0000000-0000-4000-8000-0000000000a2'), 'duplicate',
          'the worker (service role) sets status duplicate');
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');
select lives_ok($$ update public.lectures set deleted_at = now() where id = 'd0000000-0000-4000-8000-0000000000a2' $$,
                'the app soft-deletes a duplicate lecture (status unchanged)');
-- Undo for the merge tests below.
select pg_temp.logout();
update public.lectures set status = 'ready', duplicate_of = null, deleted_at = null
 where id = 'd0000000-0000-4000-8000-0000000000a2';

-- ---------------------------------------------------------------------------
-- merge_courses: errors
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');
select throws_ok($$ select public.merge_courses('c0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-00000000000a') $$,
                 '22023', 'same_course', 'merging a course into itself');
select throws_ok($$ select public.merge_courses('c0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-0000000000bb') $$,
                 'P0002', 'course_not_found', 'another user''s course');
select throws_ok($$ select public.merge_courses('c0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000999') $$,
                 'P0002', 'course_not_found', 'a course that does not exist');

select pg_temp.logout();
set local role anon;
select throws_ok($$ select public.merge_courses('c0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-00000000000b') $$,
                 '42501', null, 'anon cannot call merge_courses');
reset role;

-- ---------------------------------------------------------------------------
-- merge_courses: dry run changes nothing
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');
select is(public.merge_courses('c0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-00000000000b', true),
          '{"moved_lectures": 2, "removed_duplicates": 1, "kept_reviews": 2}'::jsonb,
          'dry run: 2 lectures move, 1 duplicate, the 2 reviews of the better copy are kept');
select is((select deleted_at is null from public.courses where id = 'c0000000-0000-4000-8000-00000000000b'), true,
          'dry run keeps course B');
select is((select course_id from public.lectures where id = 'd0000000-0000-4000-8000-0000000000b1'),
          'c0000000-0000-4000-8000-00000000000b'::uuid, 'dry run moves nothing');

-- ---------------------------------------------------------------------------
-- merge_courses: the merge
-- ---------------------------------------------------------------------------
select is(public.merge_courses('c0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-00000000000b'),
          '{"moved_lectures": 2, "removed_duplicates": 1, "kept_reviews": 2}'::jsonb,
          'merge returns the same counts as the dry run');

select is((select deleted_at is not null from public.courses where id = 'c0000000-0000-4000-8000-00000000000b'), true,
          'course B is soft-deleted');
select is((select count(*)::int from public.course_sources
            where course_id = 'c0000000-0000-4000-8000-00000000000a' and deleted_at is null), 3,
          'B''s Moodle source now belongs to A');
select is((select deleted_at is not null from public.lectures where id = 'd0000000-0000-4000-8000-0000000000a1'), true,
          'A''s copy (fewer reviews) is soft-deleted');
select is((select course_id from public.lectures where id = 'd0000000-0000-4000-8000-0000000000b1'),
          'c0000000-0000-4000-8000-00000000000a'::uuid, 'B''s reviewed copy is kept, in course A');
select is((select lecture_id from public.source_files where id = 'f0000000-0000-4000-8000-0000000000a1'),
          'd0000000-0000-4000-8000-0000000000b1'::uuid, 'the dropped lecture''s file points to the kept lecture');
select is((select deleted_at is not null from public.flashcards where id = 'ca000000-0000-4000-8000-0000000000a1'), true,
          'the dropped lecture''s flashcards are soft-deleted');
select is((select count(*)::int from public.card_states where card_id = 'ca000000-0000-4000-8000-0000000000a1'), 1,
          'its review history stays in the database');
select is((select array_agg(order_index order by order_index) from public.lectures
            where course_id = 'c0000000-0000-4000-8000-00000000000a' and deleted_at is null
              and id in ('d0000000-0000-4000-8000-0000000000b1', 'd0000000-0000-4000-8000-0000000000b2')),
          array[2, 3], 'moved lectures come after A''s, in their old order');
select is((select plan_id from public.study_tasks where id = '7a000000-0000-4000-8000-0000000000d1'),
          'b0000000-0000-4000-8000-00000000000a'::uuid, 'B''s done task moves into A''s plan');
select is((select deleted_at is not null from public.study_tasks where id = '7a000000-0000-4000-8000-0000000000d2'), true,
          'B''s open task is soft-deleted');
select is((select deleted_at is not null from public.study_plans where id = 'b0000000-0000-4000-8000-00000000000b'), true,
          'B''s plan is soft-deleted');

select * from finish();
rollback;
