-- Contract version 10 (docs/contracts.md §2.11, §2.15, issue #179 / #264): break dates and
-- "Plan it anyway".
--
--   study_preferences.break_dates    specific days off (jsonb array of YYYY-MM-DD), at most 120
--   study_plans.pinned_lecture_ids   lectures triage never drops (jsonb array of uuids)

-- A JSON array of distinct, valid calendar dates written as YYYY-MM-DD, at most 120.
create function public.valid_break_dates(d jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  e jsonb;
  t text;
begin
  if jsonb_typeof(d) is distinct from 'array' then
    return false;
  end if;
  if jsonb_array_length(d) > 120 then
    return false;
  end if;
  for e in select * from jsonb_array_elements(d) loop
    if jsonb_typeof(e) <> 'string' then
      return false;
    end if;
    t := e #>> '{}';
    if t !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
      return false;
    end if;
    begin
      -- Rejects dates that don't exist, such as 2026-02-30.
      if to_char(t::date, 'YYYY-MM-DD') <> t then
        return false;
      end if;
    exception when others then
      return false;
    end;
  end loop;
  return (select count(*) = count(distinct x) from jsonb_array_elements(d) as x);
end;
$$;

-- A JSON array of distinct uuids.
create function public.valid_uuid_list(d jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  e jsonb;
begin
  if jsonb_typeof(d) is distinct from 'array' then
    return false;
  end if;
  for e in select * from jsonb_array_elements(d) loop
    if jsonb_typeof(e) <> 'string'
       or (e #>> '{}') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      return false;
    end if;
  end loop;
  return (select count(*) = count(distinct lower(x #>> '{}')) from jsonb_array_elements(d) as x);
end;
$$;

alter table public.study_preferences
  add column break_dates jsonb not null default '[]'
    constraint study_preferences_break_dates_check check (public.valid_break_dates(break_dates));

alter table public.study_plans
  add column pinned_lecture_ids jsonb not null default '[]'
    constraint study_plans_pinned_lecture_ids_check check (public.valid_uuid_list(pinned_lecture_ids));
