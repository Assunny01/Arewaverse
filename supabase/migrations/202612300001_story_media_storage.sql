-- AREWAVERSE Story media storage
-- Development-branch draft only. Do not run against Supabase until reviewed and approved.
-- One media object per Story. The bucket-level ceiling is 50 MB; RLS also
-- enforces per-media-type limits from Storage object metadata.
-- Photos: 5 MB. Videos: 50 MB. Music: 10 MB.

begin;

insert into storage.buckets (
  id, name, public, file_size_limit, allowed_mime_types
)
values (
  'story-media',
  'story-media',
  false,
  52428800,
  array[
    'image/jpeg',
    'image/png',
    'image/webp',
    'video/mp4',
    'video/webm',
    'audio/mpeg',
    'audio/mp4',
    'audio/aac',
    'audio/ogg',
    'audio/wav'
  ]
)
on conflict (id) do update
set
  name = excluded.name,
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Uploads are restricted to the authenticated member's own UUID folder.
-- The Story UUID is the second folder, preventing accidental path collisions.
drop policy if exists "Story owners upload their own media" on storage.objects;
create policy "Story owners upload their own media"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'story-media'
  and (storage.foldername(name))[1] = (select auth.uid()::text)
  and coalesce(array_length(storage.foldername(name), 1), 0) >= 3
  and metadata ? 'size'
  and metadata ? 'mimetype'
  and (
    (
      metadata->>'mimetype' in ('image/jpeg', 'image/png', 'image/webp')
      and (metadata->>'size')::bigint <= 5242880
    )
    or
    (
      metadata->>'mimetype' in ('video/mp4', 'video/webm')
      and (metadata->>'size')::bigint <= 52428800
    )
    or
    (
      metadata->>'mimetype' in ('audio/mpeg', 'audio/mp4', 'audio/aac', 'audio/ogg', 'audio/wav')
      and (metadata->>'size')::bigint <= 10485760
    )
  )
);

-- Read only media attached to a live, non-archived Story the requester may see.
-- Public Stories are readable without login; members-only Stories require auth.
drop policy if exists "Readers can access visible active Story media" on storage.objects;
create policy "Readers can access visible active Story media"
on storage.objects
for select
to anon, authenticated
using (
  bucket_id = 'story-media'
  and exists (
    select 1
    from public.stories s
    where s.media_path = storage.objects.name
      and s.archived_at is null
      and s.expires_at > now()
      and (
        s.author_id = (select auth.uid())
        or s.visibility = 'public'
        or (s.visibility = 'members' and (select auth.uid()) is not null)
      )
  )
);

-- Members may delete only objects in their own UUID folder.
-- No client UPDATE policy is provided: Story media paths are immutable.
drop policy if exists "Story owners delete their own media" on storage.objects;
create policy "Story owners delete their own media"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'story-media'
  and (storage.foldername(name))[1] = (select auth.uid()::text)
);

commit;
