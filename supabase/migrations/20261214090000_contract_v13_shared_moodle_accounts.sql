-- Contract v13 (issue #400, docs/contracts.md §2.18): a Moodle account can be linked to several
-- Sparq accounts. Drops the cross-account unique index and the moodle_account_taken check.
-- Still at most one live Moodle account per Sparq user (moodle_accounts_one_per_user).

drop index if exists public.moodle_accounts_one_sparq_account;

-- Lookups by Moodle account stay fast without the unique index.
create index if not exists moodle_accounts_by_moodle_account
  on public.moodle_accounts (lower(site_url), moodle_user_id)
  where deleted_at is null;

create or replace function public.link_moodle_account(
  site_url       text,
  site_name      text,
  moodle_user_id integer,
  username       text,
  full_name      text
)
returns public.moodle_accounts
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid  uuid := auth.uid();
  ts   timestamptz := now();
  site text := trim(link_moodle_account.site_url);
  uname text := trim(link_moodle_account.username);
  mid  integer := link_moodle_account.moodle_user_id;
  acct public.moodle_accounts;
begin
  if uid is null then
    raise exception 'unauthorized' using errcode = '42501';
  end if;
  if site is null or site = '' or uname is null or uname = '' or mid is null or mid < 1 then
    raise exception 'invalid_request' using errcode = '22023';
  end if;

  -- Same Moodle account already linked to this user: refresh it, keep the id.
  update public.moodle_accounts m
     set site_url = site,
         site_name = link_moodle_account.site_name,
         username = uname,
         full_name = link_moodle_account.full_name,
         linked_at = ts,
         updated_at = ts
   where m.user_id = uid and m.deleted_at is null
     and lower(m.site_url) = lower(site) and m.moodle_user_id = mid
  returning * into acct;
  if found then
    return acct;
  end if;

  -- Another account (or none): the old link goes, the new one comes.
  update public.moodle_accounts m
     set deleted_at = ts, updated_at = ts
   where m.user_id = uid and m.deleted_at is null;

  insert into public.moodle_accounts
    (user_id, site_url, site_name, moodle_user_id, username, full_name, linked_at,
     created_at, updated_at)
  values
    (uid, site, link_moodle_account.site_name, mid, uname, link_moodle_account.full_name, ts,
     ts, ts)
  returning * into acct;
  return acct;
end;
$$;

revoke all on function public.link_moodle_account(text, text, integer, text, text) from public, anon;
grant execute on function public.link_moodle_account(text, text, integer, text, text) to authenticated;
