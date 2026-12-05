-- Tests for the worker-files bucket (issue #218). Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

select plan(3);

insert into auth.users (id, email) values
  ('11111111-1111-4111-8111-111111111111', 'alice@example.com');

select is(
  (select public from storage.buckets where id = 'worker-files'),
  false,
  'the worker-files bucket exists and is private');

-- The worker's copy of alice's chat index, written with the service role.
insert into storage.objects (bucket_id, name, owner)
values ('worker-files', 'users/11111111-1111-4111-8111-111111111111/lectures/l1/index.json', null);

-- A signed-in student, even the owner of that lecture, can neither see nor add worker files.
select set_config('role', 'authenticated', true);
select set_config('request.jwt.claims',
  json_build_object('sub', '11111111-1111-4111-8111-111111111111', 'role', 'authenticated')::text, true);

select is(
  (select count(*) from storage.objects where bucket_id = 'worker-files'),
  0::bigint,
  'students cannot read worker files');
select throws_ok(
  $$insert into storage.objects (bucket_id, name) values ('worker-files', 'users/x/evil.json')$$,
  '42501',
  null,
  'students cannot write worker files');

select * from finish();
rollback;
