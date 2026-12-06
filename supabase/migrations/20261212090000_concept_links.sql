-- Concept links (docs/contracts.md §2.16, issues #173 and #315): the course knowledge graph.
-- Written by the worker only (service key, like notes); the app can only read its own rows.
--
--   concept_links                       new table, one row per link between two key concepts
--   concept_links_on_lecture_delete     soft-deletes a lecture's links on both sides

create table public.concept_links (
  -- Stable id from the worker (uuid5 of the link's lectures, concepts and type): upserts on id.
  id                uuid primary key,
  user_id           uuid not null references auth.users (id) on delete cascade,
  course_id         uuid not null,
  from_lecture_id   uuid not null,
  from_concept_id   text not null check (length(from_concept_id) > 0),
  to_lecture_id     uuid not null,
  to_concept_id     text not null check (length(to_concept_id) > 0),
  type              text not null check (type in ('prerequisite', 'part_of', 'related', 'same_as')),
  evidence          jsonb check (evidence is null or jsonb_typeof(evidence) = 'object'),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  server_updated_at timestamptz not null default now(),
  foreign key (user_id, course_id) references public.courses (user_id, id) on delete cascade,
  -- The owning lecture, like notes. No foreign key on to_lecture_id: it is an earlier lecture
  -- that may be deleted on its own (its links are then soft-deleted by the trigger below).
  foreign key (user_id, from_lecture_id) references public.lectures (user_id, id) on delete cascade
);

-- One live link per pair and type (agreed in #173); a safety net under the stable id.
create unique index concept_links_one_per_pair
  on public.concept_links (user_id, from_lecture_id, from_concept_id, to_lecture_id, to_concept_id, type)
  where deleted_at is null;

create index concept_links_sync_idx on public.concept_links (user_id, server_updated_at);
create index concept_links_course_idx on public.concept_links (user_id, course_id);
create index concept_links_to_lecture_idx on public.concept_links (user_id, to_lecture_id);

create trigger set_server_updated_at before insert or update on public.concept_links
  for each row execute function public.set_server_updated_at();

alter table public.concept_links enable row level security;

create policy "owner can read" on public.concept_links for select to authenticated
  using (user_id = (select auth.uid()));

revoke all on public.concept_links from anon;
revoke insert, update, delete, truncate on public.concept_links from authenticated;

-- A lecture soft-deleted by the app hides its links on both sides (§2.16 "Deleted lectures").
-- Security definer: the app (authenticated) deletes the lecture but cannot write concept_links.
create function public.concept_links_on_lecture_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.deleted_at is not null and old.deleted_at is null then
    update public.concept_links
       set deleted_at = new.deleted_at, updated_at = now()
     where user_id = new.user_id
       and (from_lecture_id = new.id or to_lecture_id = new.id)
       and deleted_at is null;
  end if;
  return new;
end;
$$;

revoke all on function public.concept_links_on_lecture_delete() from public, anon, authenticated;

create trigger concept_links_on_lecture_delete after update of deleted_at on public.lectures
  for each row execute function public.concept_links_on_lecture_delete();
