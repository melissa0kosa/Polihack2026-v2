-- Tests for the contract v9 migration: lecture files in cloud storage (issue #188).
-- Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

select plan(14);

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
select has_column('public', 'source_files', 'storage_path', 'source_files.storage_path exists');
select has_column('public', 'source_files', 'stored_at', 'source_files.stored_at exists');
select is(
  (select public from storage.buckets where id = 'lecture-files'),
  false,
  'the lecture-files bucket exists and is private');
select is(
  (select file_size_limit from storage.buckets where id = 'lecture-files'),
  52428800::bigint,
  'files up to 50 MB');

-- ---------------------------------------------------------------------------
-- source_files columns, as alice
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');

insert into public.courses (id, name, source)
values ('a0000000-0000-4000-8000-000000000001', 'Databases', 'folder');
insert into public.source_files (id, course_id, origin, file_name, mime_type, size_bytes, sha256, file_modified_at)
values ('a0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001', 'folder',
        'L1.pdf', 'application/pdf', 1024, repeat('ab', 32), now());

select lives_ok($$
  update public.source_files
     set storage_path = '11111111-1111-4111-8111-111111111111/' || repeat('ab', 32), stored_at = now()
   where id = 'a0000000-0000-4000-8000-000000000002'
$$, 'storage_path {user_id}/{sha256} with stored_at is accepted');

select throws_ok($$
  update public.source_files
     set storage_path = '11111111-1111-4111-8111-111111111111/' || repeat('cd', 32)
   where id = 'a0000000-0000-4000-8000-000000000002'
$$, '23514', null, 'storage_path must match the file''s own hash');

select throws_ok($$
  update public.source_files set stored_at = null
   where id = 'a0000000-0000-4000-8000-000000000002'
$$, '23514', null, 'storage_path and stored_at are set together');

-- ---------------------------------------------------------------------------
-- Storage policies
-- ---------------------------------------------------------------------------
select lives_ok($$
  insert into storage.objects (bucket_id, name)
  values ('lecture-files', '11111111-1111-4111-8111-111111111111/' || repeat('ab', 32))
$$, 'alice can upload into her own folder');

select throws_ok($$
  insert into storage.objects (bucket_id, name)
  values ('lecture-files', '22222222-2222-4222-8222-222222222222/' || repeat('ab', 32))
$$, '42501', null, 'alice cannot upload into bob''s folder');

select throws_ok($$
  insert into storage.objects (bucket_id, name)
  values ('lecture-files', '11111111-1111-4111-8111-111111111111/notes.pdf')
$$, '42501', null, 'only {user_id}/{sha256} names');

select is(
  (select count(*)::int from storage.objects where bucket_id = 'lecture-files'),
  1,
  'alice sees her own file');

-- bob's file, written by the service role
select set_config('role', 'postgres', true);
insert into storage.objects (bucket_id, name)
values ('lecture-files', '22222222-2222-4222-8222-222222222222/' || repeat('ef', 32));

select pg_temp.login_as('11111111-1111-4111-8111-111111111111');
select is(
  (select count(*)::int from storage.objects
    where bucket_id = 'lecture-files' and name like '22222222-%'),
  0,
  'alice cannot see bob''s file');

select pg_temp.login_as('22222222-2222-4222-8222-222222222222');
select is(
  (select count(*)::int from storage.objects where bucket_id = 'lecture-files'),
  1,
  'bob sees only his own file');

-- Delete is checked by its policy: newer Storage versions block direct SQL deletes.
select set_config('role', 'postgres', true);
select ok(
  exists (
    select from pg_policies
     where schemaname = 'storage' and tablename = 'objects'
       and policyname = 'lecture files: owner can delete' and cmd = 'DELETE'
       and qual like '%foldername%' and qual like '%auth.uid()%'
  ),
  'only the owner can delete (own folder)');

select * from finish();
rollback;
