-- Worker files in Supabase Storage (issue #218).
-- The online worker (Render free plan) loses its disk on every restart and sleep. It keeps a copy
-- of its own files here (chat search index, concept graph, duplicate texts, slide images, job and
-- lecture records) and fetches them back when they are missing locally.
--
-- Private, and no policies on purpose: only the worker's service-role key (which bypasses RLS)
-- can read or write it. Students never access this bucket; the app gets everything through the
-- worker API and the public tables. Not part of docs/contracts.md: worker-internal storage.
insert into storage.buckets (id, name, public, file_size_limit)
values ('worker-files', 'worker-files', false, 52428800) -- 50 MB per object
on conflict (id) do nothing;
