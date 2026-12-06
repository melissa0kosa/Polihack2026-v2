-- Tests for the contract v12 migration: moodle_accounts, link_moodle_account and
-- unlink_moodle_account (issue #338, docs/contracts.md §2.18).
-- Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

select plan(31);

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
-- Structure: identity only, never a secret
-- ---------------------------------------------------------------------------
select has_table('public', 'moodle_accounts', 'moodle_accounts exists');
select columns_are('public', 'moodle_accounts', array[
  'id', 'user_id', 'site_url', 'site_name', 'moodle_user_id', 'username', 'full_name',
  'linked_at', 'created_at', 'updated_at', 'deleted_at', 'server_updated_at'
], 'only identity and sync columns: no token, no password');
select has_function('public', 'link_moodle_account',
  array['text', 'text', 'integer', 'text', 'text'], 'link_moodle_account exists');
select has_function('public', 'unlink_moodle_account', array[]::text[], 'unlink_moodle_account exists');

-- ---------------------------------------------------------------------------
-- Linking
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');

select lives_ok(
  $$ select public.link_moodle_account('https://moodle.utcn.ro', 'UTCN Moodle', 42, 'alice.b', 'Alice B') $$,
  'Alice links her Moodle account');

select results_eq(
  $$ select site_url, site_name, moodle_user_id, username, full_name, deleted_at is null
     from public.moodle_accounts $$,
  $$ values ('https://moodle.utcn.ro'::text, 'UTCN Moodle'::text, 42, 'alice.b'::text, 'Alice B'::text, true) $$,
  'Alice reads her linked account');

create temp table first_link as select id, server_updated_at from public.moodle_accounts;
grant select on first_link to authenticated;

select lives_ok(
  $$ select public.link_moodle_account('https://MOODLE.utcn.ro', 'UTCN', 42, 'alice.b', 'Alice Barbu') $$,
  'linking the same account again (host in other case) works');
select is((select count(*)::int from public.moodle_accounts), 1, 'still one row: the same account is refreshed');
select is((select id from public.moodle_accounts), (select id from first_link), 'and it keeps its id');
select is((select full_name from public.moodle_accounts), 'Alice Barbu', 'with the new full name');

-- Direct writes are not allowed: only the functions write.
select throws_ok(
  $$ insert into public.moodle_accounts (user_id, site_url, moodle_user_id, username)
     values ('11111111-1111-4111-8111-111111111111', 'https://x.example.edu', 1, 'a') $$,
  '42501', null, 'users cannot insert directly');
select throws_ok(
  $$ update public.moodle_accounts set username = 'mallory' $$,
  '42501', null, 'users cannot update directly');
select throws_ok(
  $$ delete from public.moodle_accounts $$,
  '42501', null, 'users cannot delete directly');

-- ---------------------------------------------------------------------------
-- A Moodle account shared by several Sparq accounts (v13, #400)
-- ---------------------------------------------------------------------------
select pg_temp.login_as('22222222-2222-4222-8222-222222222222');

select is((select count(*)::int from public.moodle_accounts), 0, 'Bob does not see Alice''s link');
select lives_ok(
  $$ select public.link_moodle_account('https://moodle.utcn.ro', 'UTCN Moodle', 42, 'alice.b', null) $$,
  'Bob can link the Moodle account Alice has too (v13)');
select lives_ok(
  $$ select public.link_moodle_account('https://Moodle.UTCN.ro', null, 42, 'alice.b', null) $$,
  'linking it again with the host in another case refreshes Bob''s row');
select pg_temp.logout();
select is((select count(*)::int from public.moodle_accounts
           where deleted_at is null and moodle_user_id = 42 and lower(site_url) = 'https://moodle.utcn.ro'),
  2, 'Alice and Bob each have a live link to the same Moodle account');
select pg_temp.login_as('22222222-2222-4222-8222-222222222222');
select lives_ok(
  $$ select public.link_moodle_account('https://moodle.utcn.ro', 'UTCN Moodle', 77, 'bob.c', 'Bob C') $$,
  'Bob links his own account on the same site');
select lives_ok(
  $$ select public.link_moodle_account('https://moodle.other.edu', null, 42, 'bob42', null) $$,
  'the same Moodle user id on another site is another account: Bob switches to it');
select results_eq(
  $$ select site_url, moodle_user_id from public.moodle_accounts where deleted_at is null $$,
  $$ values ('https://moodle.other.edu'::text, 42) $$,
  'switching accounts leaves one live row: the new one');
select is((select count(*)::int from public.moodle_accounts where deleted_at is not null), 2,
  'the old links are soft-deleted, so other devices pull the change');

-- ---------------------------------------------------------------------------
-- Invalid input and no session
-- ---------------------------------------------------------------------------
select throws_ok(
  $$ select public.link_moodle_account('  ', null, 5, 'x', null) $$,
  '22023', 'invalid_request', 'empty site_url is rejected');
select throws_ok(
  $$ select public.link_moodle_account('https://m.example.edu', null, 0, 'x', null) $$,
  '22023', 'invalid_request', 'moodle_user_id below 1 is rejected');
select throws_ok(
  $$ select public.link_moodle_account('https://m.example.edu', null, 5, '', null) $$,
  '22023', 'invalid_request', 'empty username is rejected');

select pg_temp.logout();
set local role anon;
select throws_ok(
  $$ select public.link_moodle_account('https://m.example.edu', null, 5, 'x', null) $$,
  '42501', null, 'anonymous users cannot call link_moodle_account');
reset role;

-- ---------------------------------------------------------------------------
-- Unlinking frees the account
-- ---------------------------------------------------------------------------
select pg_temp.login_as('11111111-1111-4111-8111-111111111111');
select lives_ok($$ select public.unlink_moodle_account() $$, 'Alice unlinks');
select is((select count(*)::int from public.moodle_accounts where deleted_at is null), 0,
  'Alice has no live link');
select lives_ok($$ select public.unlink_moodle_account() $$, 'unlinking again does nothing');

select pg_temp.login_as('22222222-2222-4222-8222-222222222222');
select lives_ok(
  $$ select public.link_moodle_account('https://moodle.utcn.ro', null, 42, 'alice.b', null) $$,
  'once Alice unlinked, the Moodle account can be linked by another Sparq account');

-- ---------------------------------------------------------------------------
-- Sync cursor and account deletion
-- ---------------------------------------------------------------------------
select pg_temp.logout();
select ok((select bool_and(server_updated_at is not null) from public.moodle_accounts),
  'every row has a server_updated_at');
delete from auth.users where id = '22222222-2222-4222-8222-222222222222';
select is((select count(*)::int from public.moodle_accounts
           where user_id = '22222222-2222-4222-8222-222222222222'), 0,
  'deleting the Sparq account deletes its Moodle links');

select * from finish();
rollback;
