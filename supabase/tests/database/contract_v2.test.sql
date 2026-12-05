-- Tests for the contract v2 migration (issue #27).
-- Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

select plan(29);

insert into auth.users (id, email) values
  ('11111111-1111-4111-8111-111111111111', 'alice@example.com');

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
select is(
  (select count(*)::int from information_schema.columns
    where table_schema = 'public' and column_name = 'server_updated_at' and is_nullable = 'NO'),
  (select count(*)::int from pg_tables where schemaname = 'public'),
  'every table has a non-null server_updated_at');

select is(
  (select count(*)::int from pg_trigger
    where tgname = 'set_server_updated_at' and not tgisinternal),
  (select count(*)::int from pg_tables where schemaname = 'public'),
  'every table has the server_updated_at trigger');

select has_column('public', 'lectures', 'suggested_title', 'lectures.suggested_title exists');
select col_is_null('public', 'card_states', 'stability', 'card_states.stability is nullable');
select col_is_null('public', 'card_states', 'difficulty', 'card_states.difficulty is nullable');
select col_is_null('public', 'lectures', 'estimated_minutes', 'lectures.estimated_minutes is nullable');

-- ---------------------------------------------------------------------------
-- 1. server_updated_at is set by the server
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');

insert into public.courses (id, name, source, server_updated_at)
values ('a0000000-0000-4000-8000-000000000001', 'Algorithms', 'folder', '2000-01-01T00:00:00Z');

select ok(
  (select server_updated_at > '2020-01-01' from public.courses
    where id = 'a0000000-0000-4000-8000-000000000001'),
  'a client-sent server_updated_at is ignored on insert');

create temp table cursor_before as
  select server_updated_at as v from public.courses where id = 'a0000000-0000-4000-8000-000000000001';
grant select on cursor_before to authenticated;

-- An offline edit pushed late, with an old updated_at, still moves the sync cursor forward.
update public.courses
   set name = 'Algorithms II', updated_at = '2001-01-01T00:00:00Z', server_updated_at = '2000-01-01T00:00:00Z'
 where id = 'a0000000-0000-4000-8000-000000000001';

select ok(
  (select c.server_updated_at > b.v from public.courses c, cursor_before b
    where c.id = 'a0000000-0000-4000-8000-000000000001'),
  'an update moves server_updated_at forward even with an old updated_at');

select is(
  (select updated_at from public.courses where id = 'a0000000-0000-4000-8000-000000000001'),
  '2001-01-01T00:00:00Z'::timestamptz,
  'updated_at stays as the client sent it (last-write-wins uses it)');

-- ---------------------------------------------------------------------------
-- 2. lectures: column ownership
-- ---------------------------------------------------------------------------
insert into public.source_files (id, course_id, origin, file_name, mime_type, size_bytes, sha256, file_modified_at)
values ('a0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001', 'folder',
        'L5.pdf', 'application/pdf', 1024, repeat('ab', 32), now());

select lives_ok($$
  insert into public.lectures (id, course_id, source_file_id, title, order_index, output_language, status)
  values ('a0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000001',
          'a0000000-0000-4000-8000-000000000002', 'L5.pdf', 4, 'en', 'queued')
$$, 'app can create a queued lecture');

select throws_ok($$
  insert into public.lectures (course_id, source_file_id, title, output_language, status)
  values ('a0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002', 'x', 'en', 'ready')
$$, '42501', null, 'app cannot create a lecture as ready');

select throws_ok($$
  insert into public.lectures (course_id, source_file_id, title, output_language, estimated_minutes)
  values ('a0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002', 'x', 'en', 30)
$$, '42501', null, 'app cannot set a worker-owned column on insert');

select throws_ok($$
  update public.lectures set status = 'processing' where id = 'a0000000-0000-4000-8000-000000000003'
$$, '42501', null, 'app cannot set status to processing');

select throws_ok($$
  update public.lectures set suggested_title = 'Heaps' where id = 'a0000000-0000-4000-8000-000000000003'
$$, '42501', null, 'app cannot write suggested_title');

select throws_ok($$
  update public.lectures set job_id = gen_random_uuid() where id = 'a0000000-0000-4000-8000-000000000003'
$$, '42501', null, 'app cannot write job_id');

-- The worker (service role) moves the lecture on.
select pg_temp.logout();
set local role service_role;

select lives_ok($$
  update public.lectures
     set status = 'ready', suggested_title = 'Heaps and Priority Queues', estimated_minutes = 68,
         slide_count = 34, processed_at = now()
   where id = 'a0000000-0000-4000-8000-000000000003'
$$, 'worker can write its own lecture columns');

reset role;
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');

select lives_ok($$
  update public.lectures set title = 'Heaps and Priority Queues', updated_at = now()
   where id = 'a0000000-0000-4000-8000-000000000003'
$$, 'app can rename a ready lecture without touching status');

select lives_ok($$
  update public.lectures set status = 'ready', order_index = 5
   where id = 'a0000000-0000-4000-8000-000000000003'
$$, 'app can push an unchanged status');

select throws_ok($$
  update public.lectures set status = 'failed' where id = 'a0000000-0000-4000-8000-000000000003'
$$, '42501', null, 'app cannot set status to failed');

select lives_ok($$
  update public.lectures set status = 'queued' where id = 'a0000000-0000-4000-8000-000000000003'
$$, 'app can re-queue a lecture');

select is(
  (select suggested_title from public.lectures where id = 'a0000000-0000-4000-8000-000000000003'),
  'Heaps and Priority Queues',
  'worker-owned columns survive the app''s updates');

-- Sync pushes with an upsert (PostgREST: INSERT ... ON CONFLICT (id) DO UPDATE on the sent columns).
select lives_ok($$
  insert into public.lectures (id, user_id, course_id, source_file_id, title, order_index, output_language, status, updated_at)
  values ('a0000000-0000-4000-8000-000000000003', '11111111-1111-4111-8111-111111111111',
          'a0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002',
          'Heaps (synced)', 5, 'en', 'queued', now())
  on conflict (id) do update set
    user_id = excluded.user_id, course_id = excluded.course_id, source_file_id = excluded.source_file_id,
    title = excluded.title, order_index = excluded.order_index, output_language = excluded.output_language,
    status = excluded.status, updated_at = excluded.updated_at
$$, 'app can upsert an existing lecture with its own columns');

select lives_ok($$
  insert into public.lectures (id, course_id, source_file_id, title, output_language, status)
  values ('a0000000-0000-4000-8000-000000000006', 'a0000000-0000-4000-8000-000000000001',
          'a0000000-0000-4000-8000-000000000002', 'new.pdf', 'en', 'pending')
  on conflict (id) do update set title = excluded.title
$$, 'app can upsert a new lecture');

select throws_ok($$
  insert into public.lectures (id, course_id, source_file_id, title, output_language, status, slide_count)
  values ('a0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000001',
          'a0000000-0000-4000-8000-000000000002', 'x', 'en', 'queued', 1)
  on conflict (id) do update set slide_count = excluded.slide_count
$$, '42501', null, 'app cannot change a worker-owned column through an upsert');

select is(
  (select title || '/' || suggested_title from public.lectures where id = 'a0000000-0000-4000-8000-000000000003'),
  'Heaps (synced)/Heaps and Priority Queues',
  'the upsert changed only the app-owned columns');

-- ---------------------------------------------------------------------------
-- 4 + 5. FSRS state before the first review, soft-deleted cards keep their history
-- ---------------------------------------------------------------------------
select pg_temp.logout();
set local role service_role;
insert into public.flashcards (id, user_id, lecture_id, course_id, front, back, bloom_level)
values ('a0000000-0000-4000-8000-000000000005', '11111111-1111-4111-8111-111111111111',
        'a0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000001',
        'Q?', 'A.', 'understand');
reset role;
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');

select lives_ok($$
  insert into public.card_states (card_id, state, due)
  values ('a0000000-0000-4000-8000-000000000005', 'new', now())
$$, 'a new card state has no stability or difficulty yet');

select throws_ok($$
  update public.card_states set difficulty = 11 where card_id = 'a0000000-0000-4000-8000-000000000005'
$$, '23514', null, 'difficulty is at most 10');

-- Re-processing: the worker soft-deletes the old card; its state and history stay valid.
select pg_temp.logout();
set local role service_role;
update public.flashcards set deleted_at = now() where id = 'a0000000-0000-4000-8000-000000000005';
reset role;
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');

select lives_ok($$
  insert into public.review_logs (card_id, rating, state_before, reviewed_at, duration_ms)
  values ('a0000000-0000-4000-8000-000000000005', 3, 'new', now(), 4200)
$$, 'a soft-deleted card still accepts its pending review log');

select is((select count(*)::int from public.card_states), 1, 'card state of a soft-deleted card is kept');

select pg_temp.logout();
select * from finish();
rollback;
