-- Contract version 9 (docs/contracts.md §2.2, §2.17, issue #188): lecture files in cloud storage.
--
--   source_files.storage_path   object path in the lecture-files bucket, {user_id}/{sha256}
--   source_files.stored_at      when the cloud copy was confirmed
--   storage bucket lecture-files   private; PDF and PPTX up to 50 MB
--   storage policies            a user reads, writes and deletes only their own {user_id}/ folder
--
-- Deleting the cloud copies of a deleted account needs the Storage API (objects can't be
-- removed with SQL); that belongs to the account deletion feature, not to this migration.

-- ---------------------------------------------------------------------------
-- source_files (§2.2)
-- ---------------------------------------------------------------------------
alter table public.source_files
  add column storage_path text,
  add column stored_at    timestamptz,
  -- The path is derived, so every device and the worker find the same object.
  add constraint source_files_storage_path_check
    check (storage_path is null or storage_path = user_id::text || '/' || sha256),
  -- Set together, once the upload is confirmed.
  add constraint source_files_stored_at_check
    check ((storage_path is null) = (stored_at is null));

-- ---------------------------------------------------------------------------
-- Bucket (§2.17)
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'lecture-files',
  'lecture-files',
  false,
  52428800, -- 50 MB
  array[
    'application/pdf',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation'
  ]
)
on conflict (id) do nothing;

-- ---------------------------------------------------------------------------
-- Policies: only the owner's folder, only {user_id}/{sha256} names
-- ---------------------------------------------------------------------------
create policy "lecture files: owner can read" on storage.objects for select to authenticated
  using (
    bucket_id = 'lecture-files'
    and (storage.foldername(name))[1] = (select auth.uid()::text)
  );

create policy "lecture files: owner can upload" on storage.objects for insert to authenticated
  with check (
    bucket_id = 'lecture-files'
    and (storage.foldername(name))[1] = (select auth.uid()::text)
    and name ~ '^[0-9a-f-]{36}/[0-9a-f]{64}$'
  );

create policy "lecture files: owner can replace" on storage.objects for update to authenticated
  using (
    bucket_id = 'lecture-files'
    and (storage.foldername(name))[1] = (select auth.uid()::text)
  )
  with check (
    bucket_id = 'lecture-files'
    and (storage.foldername(name))[1] = (select auth.uid()::text)
    and name ~ '^[0-9a-f-]{36}/[0-9a-f]{64}$'
  );

create policy "lecture files: owner can delete" on storage.objects for delete to authenticated
  using (
    bucket_id = 'lecture-files'
    and (storage.foldername(name))[1] = (select auth.uid()::text)
  );
