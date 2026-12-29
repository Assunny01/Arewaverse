-- Enforce the pending-first Story media lifecycle for every new client insert.
-- Also prevent a Story from being redirected to another Storage object after creation.
-- Development-branch draft only; do not execute until separately approved.

begin;

drop policy if exists "Members can create their own stories" on public.stories;
create policy "Members can create their own stories"
on public.stories for insert to authenticated
with check (
  author_id = auth.uid()
  and (
    (story_type = 'text' and upload_status = 'ready')
    or
    (story_type in ('image', 'video', 'music') and upload_status = 'pending')
  )
);

create or replace function public.arewaverse_guard_story_upload_status()
returns trigger
language plpgsql
security definer
set search_path = public, storage, pg_temp
as $$
begin
  -- A Story's media identity is fixed at creation. Content and visibility may
  -- still be edited under the existing author UPDATE policy.
  if new.story_type is distinct from old.story_type
     or new.media_path is distinct from old.media_path then
    raise exception 'Story media type and path cannot be changed';
  end if;

  if new.upload_status is distinct from old.upload_status then
    if old.upload_status <> 'pending' or new.upload_status <> 'ready' then
      raise exception 'Invalid Story upload status transition';
    end if;

    if new.story_type not in ('image', 'video', 'music')
       or not exists (
         select 1 from storage.objects o
         where o.bucket_id = 'story-media'
           and o.name = new.media_path
       ) then
      raise exception 'Story media must exist before the Story can be finalized';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists arewaverse_guard_story_upload_status on public.stories;
create trigger arewaverse_guard_story_upload_status
before update on public.stories
for each row execute function public.arewaverse_guard_story_upload_status();

commit;
