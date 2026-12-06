-- Contract v12 (issue #338, docs/contracts.md §2.18): the Moodle account a Sparq user has linked.
-- Identity only: never the password, never the token (the token stays in the device's OS
-- credential store). Written only through link_moodle_account / unlink_moodle_account.

-- ---------------------------------------------------------------------------
-- Table
-- ---------------------------------------------------------------------------
create table public.moodle_accounts (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null references auth.users (id) on delete cascade,
  site_url          text not null check (length(trim(site_url)) > 0),
  site_name         text,
  moodle_user_id    integer not null check (moodle_user_id > 0),
  username          text not null check (length(trim(username)) > 0),
  full_name         text,
  linked_at         timestamptz not null default now(),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  server_updated_at timestamptz not null default now()
);

-- At most one live Moodle account per Sparq user.
create unique index moodle_accounts_one_per_user
  on public.moodle_accounts (user_id)
  where deleted_at is null;

-- A Moodle account is linked to at most one Sparq account (across all users).
create unique index moodle_accounts_one_sparq_account
  on public.moodle_accounts (lower(site_url), moodle_user_id)
  where deleted_at is null;

create index moodle_accounts_sync_idx on public.moodle_accounts (user_id, server_updated_at);

create trigger set_server_updated_at before insert or update on public.moodle_accounts
  for each row execute function public.set_server_updated_at();

-- Users read their own rows; nobody writes them directly (only the functions below).
alter table public.moodle_accounts enable row level security;

create policy "owner can read" on public.moodle_accounts for select to authenticated
  using (user_id = (select auth.uid()));

revoke all on public.moodle_accounts from anon;
revoke insert, update, delete, truncate on public.moodle_accounts from authenticated;

-- ---------------------------------------------------------------------------
-- link_moodle_account: links the signed-in user's Moodle account (§2.18)
-- ---------------------------------------------------------------------------
create function public.link_moodle_account(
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

  -- Same Moodle account, live for another user: refused.
  if exists (
    select 1 from public.moodle_accounts m
    where lower(m.site_url) = lower(site) and m.moodle_user_id = mid
      and m.deleted_at is null and m.user_id <> uid
  ) then
    raise exception 'moodle_account_taken' using errcode = '23505';
  end if;

  -- Same account already linked to this user: refresh it, keep the id.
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

  begin
    insert into public.moodle_accounts
      (user_id, site_url, site_name, moodle_user_id, username, full_name, linked_at,
       created_at, updated_at)
    values
      (uid, site, link_moodle_account.site_name, mid, uname, link_moodle_account.full_name, ts,
       ts, ts)
    returning * into acct;
  exception when unique_violation then
    -- Another user linked the same account at the same moment.
    raise exception 'moodle_account_taken' using errcode = '23505';
  end;
  return acct;
end;
$$;

-- ---------------------------------------------------------------------------
-- unlink_moodle_account: soft-deletes the signed-in user's link (§2.18)
-- ---------------------------------------------------------------------------
create function public.unlink_moodle_account()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  ts  timestamptz := now();
begin
  if uid is null then
    raise exception 'unauthorized' using errcode = '42501';
  end if;
  update public.moodle_accounts
     set deleted_at = ts, updated_at = ts
   where user_id = uid and deleted_at is null;
end;
$$;

revoke all on function public.link_moodle_account(text, text, integer, text, text) from public, anon;
grant execute on function public.link_moodle_account(text, text, integer, text, text) to authenticated;
revoke all on function public.unlink_moodle_account() from public, anon;
grant execute on function public.unlink_moodle_account() to authenticated;
