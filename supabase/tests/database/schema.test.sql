-- Schema and row-level security tests for supabase/migrations (issue #5).
-- Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

select plan(58);

-- ---------------------------------------------------------------------------
-- Helpers: two users, and switching the current session to one of them
-- ---------------------------------------------------------------------------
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
select has_table('public', t, t || ' exists')
  from unnest(array['courses', 'source_files', 'lectures', 'notes', 'flashcards', 'card_states',
                    'review_logs', 'quiz_questions', 'quiz_attempts', 'study_plans', 'study_tasks']) as t;

select is(
  (select count(*)::int from pg_tables where schemaname = 'public' and not rowsecurity),
  0,
  'RLS is enabled on every public table');

select hasnt_column('public', 'courses', 'folder_path', 'local-only folder_path is not synced');
select hasnt_column('public', 'source_files', 'local_path', 'local-only local_path is not synced');

select is(
  (select count(*)::int from information_schema.columns
    where table_schema = 'public' and column_name in ('user_id', 'created_at', 'updated_at', 'deleted_at')),
  (select count(*)::int from pg_tables where schemaname = 'public') * 4,
  'every table has user_id and the three sync columns');

-- ---------------------------------------------------------------------------
-- Alice creates her data through the API role
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');

select lives_ok($$
  insert into public.courses (id, name, source, color)
  values ('a0000000-0000-4000-8000-000000000001', 'Algorithms', 'folder', '#3B82F6')
$$, 'user can create a course (user_id defaults to auth.uid())');

select is(
  (select user_id from public.courses where id = 'a0000000-0000-4000-8000-000000000001'),
  '11111111-1111-4111-8111-111111111111'::uuid,
  'user_id is filled from the JWT');

select lives_ok($$
  insert into public.source_files (id, course_id, origin, file_name, mime_type, size_bytes, sha256, file_modified_at)
  values ('a0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001', 'folder',
          'L5.pdf', 'application/pdf', 1024, repeat('ab', 32), now())
$$, 'user can create a source file');

select lives_ok($$
  insert into public.lectures (id, course_id, source_file_id, title, order_index, output_language)
  values ('a0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000001',
          'a0000000-0000-4000-8000-000000000002', 'L5.pdf', 4, 'en')
$$, 'user can create a pending lecture before estimated_minutes is known');

select lives_ok($$
  update public.source_files set lecture_id = 'a0000000-0000-4000-8000-000000000003'
   where id = 'a0000000-0000-4000-8000-000000000002'
$$, 'user can link the source file back to its lecture');

select lives_ok($$
  insert into public.study_plans (id, course_id, exam_date, hours_per_day, start_date, fits, required_hours_per_day, generated_at)
  values ('a0000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000001', '2027-01-20',
          '{"mon":2,"tue":2,"wed":1.5,"thu":2,"fri":0,"sat":4,"sun":0}', '2026-12-05', true, 1.6, now())
$$, 'user can create a study plan');

select lives_ok($$
  insert into public.study_tasks (plan_id, date, phase, type, lecture_id, estimated_minutes)
  values ('a0000000-0000-4000-8000-000000000004', '2026-12-06', 'learn', 'learn_lecture',
          'a0000000-0000-4000-8000-000000000003', 45)
$$, 'user can create a study task');

-- ---------------------------------------------------------------------------
-- The worker (service role) writes generated content
-- ---------------------------------------------------------------------------
select pg_temp.logout();
set local role service_role;

select lives_ok($$
  insert into public.notes (user_id, lecture_id, language, content, verified, model, generated_at)
  values ('11111111-1111-4111-8111-111111111111', 'a0000000-0000-4000-8000-000000000003', 'en',
          '{"summary": {"text": "x", "citations": []}, "sections": []}', true, 'claude-sonnet-5-5', now())
$$, 'worker can write a note');

select throws_ok($$
  insert into public.notes (user_id, lecture_id, language, content, verified, model, generated_at)
  values ('11111111-1111-4111-8111-111111111111', 'a0000000-0000-4000-8000-000000000003', 'en',
          '{}', true, 'claude-sonnet-5-5', now())
$$, '23505', null, 'only one live note per lecture and language');

select lives_ok($$
  insert into public.flashcards (id, user_id, lecture_id, course_id, front, back, bloom_level, citations)
  values ('a0000000-0000-4000-8000-000000000005', '11111111-1111-4111-8111-111111111111',
          'a0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000001',
          'Q?', 'A.', 'understand', '[{"lecture_id": "a0000000-0000-4000-8000-000000000003", "slide": 18}]')
$$, 'worker can write a flashcard');

select lives_ok($$
  insert into public.quiz_questions (user_id, lecture_id, course_id, question, options, correct_option_id,
                                     explanation, topic, bloom_level, difficulty)
  values ('11111111-1111-4111-8111-111111111111', 'a0000000-0000-4000-8000-000000000003',
          'a0000000-0000-4000-8000-000000000001', 'Where is the min?',
          '[{"id":"a","text":"root"},{"id":"b","text":"leaf"},{"id":"c","text":"left"},{"id":"d","text":"any"}]',
          'a', 'Heap property.', 'Heap property', 'remember', 'easy')
$$, 'worker can write a quiz question');

select throws_ok($$
  insert into public.flashcards (user_id, lecture_id, course_id, front, back, bloom_level)
  values ('22222222-2222-4222-8222-222222222222', 'a0000000-0000-4000-8000-000000000003',
          'a0000000-0000-4000-8000-000000000001', 'Q?', 'A.', 'remember')
$$, '23503', null, 'a row cannot reference another user''s lecture, even for the service role');

-- ---------------------------------------------------------------------------
-- Alice: FSRS state, reviews, quiz attempts, generated content is read-only
-- ---------------------------------------------------------------------------
reset role;
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');

select lives_ok($$
  insert into public.card_states (card_id, state, due, stability, difficulty)
  values ('a0000000-0000-4000-8000-000000000005', 'new', now(), 0, 0)
$$, 'user can create card state');

select throws_ok($$
  insert into public.card_states (card_id, state, due, stability, difficulty)
  values ('a0000000-0000-4000-8000-000000000005', 'new', now(), 0, 0)
$$, '23505', null, 'one card state per user and card');

select lives_ok($$
  insert into public.review_logs (card_id, rating, state_before, reviewed_at, duration_ms)
  values ('a0000000-0000-4000-8000-000000000005', 3, 'new', now(), 4200)
$$, 'user can log a review');

select lives_ok($$
  insert into public.quiz_attempts (course_id, started_at, answers, score)
  values ('a0000000-0000-4000-8000-000000000001', now(), '[]', 0.75)
$$, 'user can save a whole-course quiz attempt (lecture_id null)');

select is((select count(*)::int from public.notes), 1, 'user can read own note');
select is((select count(*)::int from public.flashcards), 1, 'user can read own flashcards');

select throws_ok($$
  update public.flashcards set front = 'changed'
$$, '42501', null, 'user cannot edit worker-generated flashcards');

select throws_ok($$
  insert into public.notes (user_id, lecture_id, language, content, model, generated_at)
  values ('11111111-1111-4111-8111-111111111111', 'a0000000-0000-4000-8000-000000000003', 'ro', '{}', 'x', now())
$$, '42501', null, 'user cannot write notes');

select throws_ok($$
  delete from public.courses
$$, '42501', null, 'user cannot hard-delete (soft delete only)');

select lives_ok($$
  update public.courses set deleted_at = now(), updated_at = now()
   where id = 'a0000000-0000-4000-8000-000000000001'
$$, 'user can soft-delete a course');

-- ---------------------------------------------------------------------------
-- Constraints
-- ---------------------------------------------------------------------------
select throws_ok($$
  insert into public.courses (name, source) values ('X', 'dropbox')
$$, '23514', null, 'unknown enum value is rejected');

select throws_ok($$
  insert into public.courses (name, source, color) values ('X', 'manual', 'blue')
$$, '23514', null, 'color must be #RRGGBB');

select throws_ok($$
  insert into public.source_files (course_id, origin, file_name, mime_type, size_bytes, sha256, file_modified_at)
  values ('a0000000-0000-4000-8000-000000000001', 'folder', 'x.pdf', 'application/pdf', 1, 'not-a-hash', now())
$$, '23514', null, 'sha256 must be 64 lowercase hex characters');

select throws_ok($$
  insert into public.review_logs (card_id, rating, state_before, reviewed_at, duration_ms)
  values ('a0000000-0000-4000-8000-000000000005', 5, 'review', now(), 100)
$$, '23514', null, 'rating must be 1-4');

select throws_ok($$
  insert into public.quiz_attempts (course_id, started_at, score)
  values ('a0000000-0000-4000-8000-000000000001', now(), 1.5)
$$, '23514', null, 'score must be 0-1');

select ok(public.valid_hours_per_day('{"mon":0,"tue":16,"wed":0.5,"thu":8,"fri":7.5,"sat":0,"sun":12}'),
  'hours_per_day: valid week accepted');
select ok(not public.valid_hours_per_day('{"tue":1,"wed":1,"thu":1,"fri":1,"sat":1,"sun":1,"xxx":1}'),
  'hours_per_day: missing day rejected even with 7 keys');
select ok(not public.valid_hours_per_day('{"mon":"2","tue":1,"wed":1,"thu":1,"fri":1,"sat":1,"sun":1}'),
  'hours_per_day: string value rejected without a cast error');
select ok(not public.valid_hours_per_day('{"mon":1.25,"tue":1,"wed":1,"thu":1,"fri":1,"sat":1,"sun":1}'),
  'hours_per_day: must be in steps of 0.5');
select ok(not public.valid_hours_per_day('{"mon":17,"tue":1,"wed":1,"thu":1,"fri":1,"sat":1,"sun":1}'),
  'hours_per_day: max 16');
select ok(not public.valid_hours_per_day('[]'), 'hours_per_day: must be an object');

select throws_ok($$
  insert into public.study_plans (course_id, exam_date, hours_per_day, start_date, fits, required_hours_per_day, generated_at)
  values ('a0000000-0000-4000-8000-000000000001', '2027-01-20',
          '{"mon":2,"tue":2,"wed":2,"thu":2,"fri":2,"sat":2,"sun":2}', '2026-12-05', true, 1, now())
$$, '23505', null, 'only one active study plan per course');

update public.study_plans set deleted_at = now() where id = 'a0000000-0000-4000-8000-000000000004';

select lives_ok($$
  insert into public.study_plans (course_id, exam_date, hours_per_day, start_date, fits, required_hours_per_day, generated_at)
  values ('a0000000-0000-4000-8000-000000000001', '2027-01-20',
          '{"mon":2,"tue":2,"wed":2,"thu":2,"fri":2,"sat":2,"sun":2}', '2026-12-05', true, 1, now())
$$, 'a new plan is allowed once the old one is soft-deleted');

-- ---------------------------------------------------------------------------
-- Bob cannot see or touch Alice's data
-- ---------------------------------------------------------------------------
select pg_temp.login_as('22222222-2222-4222-8222-222222222222');

select is((select count(*)::int from public.courses), 0, 'other user sees no courses');
select is((select count(*)::int from public.notes), 0, 'other user sees no notes');
select is((select count(*)::int from public.flashcards), 0, 'other user sees no flashcards');

select lives_ok($$
  update public.lectures set title = 'hacked'
$$, 'update on someone else''s rows runs but matches nothing');

select throws_ok($$
  insert into public.courses (user_id, name, source)
  values ('11111111-1111-4111-8111-111111111111', 'Planted', 'manual')
$$, '42501', null, 'cannot insert a row for another user');

insert into public.courses (id, name, source)
values ('b0000000-0000-4000-8000-000000000001', 'Mine', 'manual');

select throws_ok($$
  insert into public.lectures (course_id, source_file_id, title, output_language)
  values ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002', 'stolen', 'en')
$$, '23503', null, 'cannot reference another user''s source file');

-- Anonymous visitors get nothing
select pg_temp.logout();
set local role anon;
select throws_ok($$ select * from public.courses $$, '42501', null, 'anon has no access');
reset role;

select is((select title from public.lectures where id = 'a0000000-0000-4000-8000-000000000003'),
  'L5.pdf', 'the other user''s update did not change the lecture');

select * from finish();
rollback;
