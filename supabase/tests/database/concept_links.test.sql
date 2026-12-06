-- Tests for the concept_links migration (docs/contracts.md §2.16, issue #315).
-- Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

select plan(16);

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

select has_table('public', 'concept_links', 'concept_links exists');

-- Fixture (as postgres, like the worker's service key): Alice's course with lectures 1 and 2.
insert into public.courses (id, user_id, name, source) values
  ('c0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', 'Algorithms', 'folder');
insert into public.source_files (id, user_id, course_id, lecture_id, origin, file_name, mime_type,
                                 size_bytes, sha256, file_modified_at) values
  ('f0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000001', 'folder', 'Heaps.pdf', 'application/pdf', 1, repeat('a', 64), now()),
  ('f0000000-0000-4000-8000-000000000002', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000002', 'folder', 'Sorting.pdf', 'application/pdf', 1, repeat('b', 64), now());
insert into public.lectures (id, user_id, course_id, source_file_id, title, order_index, status, output_language) values
  ('d0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', 'Heaps', 0, 'ready', 'en'),
  ('d0000000-0000-4000-8000-000000000002', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000002', 'Sorting', 1, 'ready', 'en');

-- Worker writes: a link inside lecture 2 and a same_as link from lecture 2 to lecture 1.
insert into public.concept_links (id, user_id, course_id, from_lecture_id, from_concept_id,
                                  to_lecture_id, to_concept_id, type, evidence) values
  ('a0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001',
   'd0000000-0000-4000-8000-000000000002', 'k1', 'd0000000-0000-4000-8000-000000000002', 'k2', 'prerequisite',
   '{"lecture_id": "d0000000-0000-4000-8000-000000000002", "slide": 3, "quote": "first"}'),
  ('a0000000-0000-4000-8000-000000000002', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001',
   'd0000000-0000-4000-8000-000000000002', 'k2', 'd0000000-0000-4000-8000-000000000001', 'k1', 'same_as', null);

select isnt((select server_updated_at from public.concept_links where id = 'a0000000-0000-4000-8000-000000000001'),
            null, 'server_updated_at is set');

-- Upsert on the stable id updates the row instead of adding one.
insert into public.concept_links (id, user_id, course_id, from_lecture_id, from_concept_id,
                                  to_lecture_id, to_concept_id, type)
values ('a0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001',
        'd0000000-0000-4000-8000-000000000002', 'k1', 'd0000000-0000-4000-8000-000000000002', 'k2', 'prerequisite')
on conflict (id) do update set evidence = excluded.evidence, updated_at = now();
select is((select count(*)::int from public.concept_links), 2, 'upsert on id keeps one row per link');

-- Checks
select throws_ok(
  $$insert into public.concept_links (id, user_id, course_id, from_lecture_id, from_concept_id, to_lecture_id, to_concept_id, type)
    values (gen_random_uuid(), '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001',
            'd0000000-0000-4000-8000-000000000001', 'k1', 'd0000000-0000-4000-8000-000000000001', 'k2', 'causes')$$,
  '23514', null, 'unknown link types are rejected');
select throws_ok(
  $$insert into public.concept_links (id, user_id, course_id, from_lecture_id, from_concept_id, to_lecture_id, to_concept_id, type)
    values (gen_random_uuid(), '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001',
            'd0000000-0000-4000-8000-000000000002', 'k1', 'd0000000-0000-4000-8000-000000000002', 'k2', 'prerequisite')$$,
  '23505', null, 'a second live link for the same pair and type is rejected');
select throws_ok(
  $$insert into public.concept_links (id, user_id, course_id, from_lecture_id, from_concept_id, to_lecture_id, to_concept_id, type)
    values (gen_random_uuid(), '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001',
            'd0000000-0000-4000-8000-0000000000ff', 'k1', 'd0000000-0000-4000-8000-000000000001', 'k2', 'related')$$,
  '23503', null, 'the owning lecture must exist');
select throws_ok(
  $$insert into public.concept_links (id, user_id, course_id, from_lecture_id, from_concept_id, to_lecture_id, to_concept_id, type)
    values (gen_random_uuid(), '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001',
            'd0000000-0000-4000-8000-000000000001', '', 'd0000000-0000-4000-8000-000000000001', 'k2', 'related')$$,
  '23514', null, 'empty concept ids are rejected');

-- Alice (app) can read her links but not write them.
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');
select is((select count(*)::int from public.concept_links), 2, 'the owner reads her links');
select throws_ok(
  $$insert into public.concept_links (id, user_id, course_id, from_lecture_id, from_concept_id, to_lecture_id, to_concept_id, type)
    values (gen_random_uuid(), '11111111-1111-4111-8111-111111111111', 'c0000000-0000-4000-8000-000000000001',
            'd0000000-0000-4000-8000-000000000001', 'k1', 'd0000000-0000-4000-8000-000000000001', 'k3', 'related')$$,
  '42501', null, 'the app cannot insert links');
select throws_ok(
  $$update public.concept_links set type = 'related' where id = 'a0000000-0000-4000-8000-000000000001'$$,
  '42501', null, 'the app cannot update links');
select throws_ok(
  $$delete from public.concept_links where id = 'a0000000-0000-4000-8000-000000000001'$$,
  '42501', null, 'the app cannot delete links');

-- Bob sees none of them.
select pg_temp.login_as('22222222-2222-4222-8222-222222222222');
select is((select count(*)::int from public.concept_links), 0, 'another user reads nothing');

-- Anonymous gets nothing.
select pg_temp.logout();
set local role anon;
select throws_ok($$select * from public.concept_links$$, '42501', null, 'anon cannot read links');
reset role;

-- Alice soft-deletes lecture 1 in the app: the same_as link pointing at it is hidden,
-- the link inside lecture 2 stays.
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');
update public.lectures set deleted_at = now() where id = 'd0000000-0000-4000-8000-000000000001';
select pg_temp.logout();
select isnt((select deleted_at from public.concept_links where id = 'a0000000-0000-4000-8000-000000000002'),
            null, 'deleting the target lecture soft-deletes the link pointing at it');
select is((select deleted_at from public.concept_links where id = 'a0000000-0000-4000-8000-000000000001'),
          null, 'links not touching the deleted lecture stay');

-- Deleting the owning lecture hides its own links too.
update public.lectures set deleted_at = now() where id = 'd0000000-0000-4000-8000-000000000002';
select isnt((select deleted_at from public.concept_links where id = 'a0000000-0000-4000-8000-000000000001'),
            null, 'deleting the owning lecture soft-deletes its links');

select * from finish();
rollback;
