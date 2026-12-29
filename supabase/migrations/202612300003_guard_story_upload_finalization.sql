-- Prevent clients from marking a pending Story as ready without its Storage object.
-- Development-branch draft only; do not execute until reviewed and approved.
begin;

create or replace function public.arewaverse_guard_story_upload_status()
returns trigger
language plpgsql
security definer
set search_path = public, storage, pg_temp
as $$
begin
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
before update of upload_status on public.stories
for each row execute function public.arewaverse_guard_story_upload_status();

commit;
