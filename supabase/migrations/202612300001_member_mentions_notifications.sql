-- AREWAVERSE: member mentions and in-app notifications
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  actor_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid references public.posts(id) on delete cascade,
  comment_id uuid references public.post_comments(id) on delete cascade,
  notification_type text not null check (notification_type = 'mention'),
  created_at timestamptz not null default now(),
  read_at timestamptz,
  constraint notifications_source_check check (post_id is not null or comment_id is not null),
  constraint notifications_not_self check (recipient_id <> actor_id)
);

create unique index if not exists notifications_mention_post_unique
  on public.notifications(recipient_id, post_id)
  where post_id is not null and notification_type = 'mention';
create unique index if not exists notifications_mention_comment_unique
  on public.notifications(recipient_id, comment_id)
  where comment_id is not null and notification_type = 'mention';
create index if not exists notifications_recipient_created_idx
  on public.notifications(recipient_id, created_at desc);

alter table public.notifications enable row level security;
drop policy if exists "Members read their own notifications" on public.notifications;
create policy "Members read their own notifications"
  on public.notifications for select to authenticated
  using (recipient_id = auth.uid());
drop policy if exists "Members mark their own notifications read" on public.notifications;
create policy "Members mark their own notifications read"
  on public.notifications for update to authenticated
  using (recipient_id = auth.uid())
  with check (recipient_id = auth.uid());

grant select, update on public.notifications to authenticated;

create or replace function public.create_mention_notifications()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  matched_username text;
  target_profile_id uuid;
  source_post_id uuid;
  source_comment_id uuid;
  actor_profile_id uuid;
  body_text text;
begin
  if tg_table_name = 'posts' then
    if new.status <> 'published' or new.deleted_at is not null then
      return new;
    end if;
    actor_profile_id := new.author_id;
    source_post_id := new.id;
    body_text := coalesce(new.content, '');
  else
    actor_profile_id := new.author_id;
    source_comment_id := new.id;
    source_post_id := new.post_id;
    body_text := coalesce(new.content, '');
  end if;

  for matched_username in
    select distinct lower(m[1])
    from regexp_matches(body_text, '@([A-Za-z0-9_]{3,20})', 'g') as m
  loop
    select p.id into target_profile_id
    from public.profiles p
    where lower(p.username) = matched_username
    limit 1;

    if target_profile_id is not null and target_profile_id <> actor_profile_id then
      insert into public.notifications
        (recipient_id, actor_id, post_id, comment_id, notification_type)
      values
        (target_profile_id, actor_profile_id, source_post_id, source_comment_id, 'mention')
      on conflict do nothing;
    end if;
    target_profile_id := null;
  end loop;

  return new;
end;
$$;

drop trigger if exists posts_create_mention_notifications on public.posts;
create trigger posts_create_mention_notifications
after insert or update of content, status on public.posts
for each row execute function public.create_mention_notifications();

drop trigger if exists comments_create_mention_notifications on public.post_comments;
create trigger comments_create_mention_notifications
after insert or update of content on public.post_comments
for each row execute function public.create_mention_notifications();
