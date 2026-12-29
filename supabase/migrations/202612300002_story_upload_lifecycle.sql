-- AREWAVERSE: make Story media uploads transactional at the application level.
-- Development-branch draft only. Do not execute in Supabase until reviewed.
begin;

alter table public.stories
  add column if not exists upload_status text not null default 'ready';

alter table public.stories
  drop constraint if exists stories_upload_status_check;
alter table public.stories
  add constraint stories_upload_status_check
  check (upload_status in ('pending', 'ready'));

-- Public/member feeds and Storage reads must never expose unfinished uploads.
drop policy if exists "Anyone can read active public stories" on public.stories;
create policy "Anyone can read active public stories"
on public.stories for select to anon, authenticated
using (
  visibility = 'public' and upload_status = 'ready'
  and archived_at is null and expires_at > now()
);

drop policy if exists "Members can read active member stories" on public.stories;
create policy "Members can read active member stories"
on public.stories for select to authenticated
using (
  visibility = 'members' and upload_status = 'ready'
  and archived_at is null and expires_at > now()
);

-- An authenticated author can finalize only their own pending Story after
-- the exact object has appeared in the private Storage bucket.
create or replace function public.finalize_story_media(p_story_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public, storage, pg_temp
as $$
declare
  changed integer;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  update public.stories s
  set upload_status = 'ready'
  where s.id = p_story_id
    and s.author_id = auth.uid()
    and s.upload_status = 'pending'
    and s.story_type in ('image', 'video', 'music')
    and s.archived_at is null
    and s.expires_at > now()
    and exists (
      select 1 from storage.objects o
      where o.bucket_id = 'story-media'
        and o.name = s.media_path
    );

  get diagnostics changed = row_count;
  return changed = 1;
end;
$$;

revoke all on function public.finalize_story_media(uuid) from public;
grant execute on function public.finalize_story_media(uuid) to authenticated;

-- Upload is accepted only for the matching pending Story owned by this user.
drop policy if exists "Story owners upload their own media" on storage.objects;
create policy "Story owners upload their own media"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'story-media'
  and (storage.foldername(name))[1] = (select auth.uid()::text)
  and coalesce(array_length(storage.foldername(name), 1), 0) >= 3
  and exists (
    select 1 from public.stories s
    where s.author_id = (select auth.uid())
      and s.media_path = storage.objects.name
      and s.upload_status = 'pending'
      and s.archived_at is null
      and s.expires_at > now()
      and (
        (s.story_type = 'image' and metadata->>'mimetype' in ('image/jpeg','image/png','image/webp')
          and (metadata->>'size')::bigint <= 5242880)
        or
        (s.story_type = 'video' and metadata->>'mimetype' in ('video/mp4','video/webm')
          and (metadata->>'size')::bigint <= 52428800)
        or
        (s.story_type = 'music' and metadata->>'mimetype' in ('audio/mpeg','audio/mp4','audio/aac','audio/ogg','audio/wav')
          and (metadata->>'size')::bigint <= 10485760)
      )
  )
);

drop policy if exists "Readers can access visible active Story media" on storage.objects;
create policy "Readers can access visible active Story media"
on storage.objects for select to anon, authenticated
using (
  bucket_id = 'story-media'
  and exists (
    select 1 from public.stories s
    where s.media_path = storage.objects.name
      and s.upload_status = 'ready'
      and s.archived_at is null
      and s.expires_at > now()
      and (
        s.author_id = (select auth.uid())
        or s.visibility = 'public'
        or (s.visibility = 'members' and (select auth.uid()) is not null)
      )
  )
);

commit;
