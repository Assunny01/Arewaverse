-- Unified chronological feed activity: original posts and reposts.
-- security_invoker ensures underlying table grants and RLS remain in force.
grant select on public.post_reposts to anon;

create or replace view public.feed_activities
with (security_invoker = true)
as
select
  'post'::text as activity_type,
  p.id as activity_id,
  p.created_at as activity_created_at,
  p.id as post_id,
  p.author_id as actor_id,
  null::text as quote_content,
  p.author_id as post_author_id,
  p.post_type,
  p.content,
  p.visibility,
  p.location,
  p.mood,
  p.created_at as post_created_at,
  actor.display_name as actor_display_name,
  actor.username as actor_username,
  actor.avatar_url as actor_avatar_url,
  author.display_name as post_author_display_name,
  author.username as post_author_username,
  author.avatar_url as post_author_avatar_url
from public.posts p
join public.profiles actor on actor.id = p.author_id
join public.profiles author on author.id = p.author_id
where p.status = 'published'
  and p.deleted_at is null
  and p.visibility in ('public', 'members')

union all

select
  'repost'::text as activity_type,
  r.id as activity_id,
  r.created_at as activity_created_at,
  p.id as post_id,
  r.user_id as actor_id,
  r.quote_content,
  p.author_id as post_author_id,
  p.post_type,
  p.content,
  p.visibility,
  p.location,
  p.mood,
  p.created_at as post_created_at,
  actor.display_name as actor_display_name,
  actor.username as actor_username,
  actor.avatar_url as actor_avatar_url,
  author.display_name as post_author_display_name,
  author.username as post_author_username,
  author.avatar_url as post_author_avatar_url
from public.post_reposts r
join public.posts p on p.id = r.post_id
join public.profiles actor on actor.id = r.user_id
join public.profiles author on author.id = p.author_id
where p.status = 'published'
  and p.deleted_at is null
  and p.visibility in ('public', 'members');

grant select on public.feed_activities to anon, authenticated;
