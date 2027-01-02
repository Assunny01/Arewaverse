-- Public-safe feed projection for anonymous visitors and authenticated members.
-- This view intentionally runs with its owner's privileges; every exposed row
-- is explicitly visibility-filtered, and private profile fields are masked.
create or replace view public.feed_activities
with (security_barrier = true)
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
  case when actor.visibility = 'public' then actor.display_name else null end as actor_display_name,
  case when actor.visibility = 'public' then actor.username else null end as actor_username,
  case when actor.visibility = 'public' then actor.avatar_url else null end as actor_avatar_url,
  case when author.visibility = 'public' then author.display_name else null end as post_author_display_name,
  case when author.visibility = 'public' then author.username else null end as post_author_username,
  case when author.visibility = 'public' then author.avatar_url else null end as post_author_avatar_url
from public.posts p
join public.profiles actor on actor.id = p.author_id
join public.profiles author on author.id = p.author_id
where p.status = 'published'
  and p.deleted_at is null
  and (
    p.visibility = 'public'
    or (auth.role() = 'authenticated' and p.visibility = 'members')
  )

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
  case when actor.visibility = 'public' then actor.display_name else null end as actor_display_name,
  case when actor.visibility = 'public' then actor.username else null end as actor_username,
  case when actor.visibility = 'public' then actor.avatar_url else null end as actor_avatar_url,
  case when author.visibility = 'public' then author.display_name else null end as post_author_display_name,
  case when author.visibility = 'public' then author.username else null end as post_author_username,
  case when author.visibility = 'public' then author.avatar_url else null end as post_author_avatar_url
from public.post_reposts r
join public.posts p on p.id = r.post_id
join public.profiles actor on actor.id = r.user_id
join public.profiles author on author.id = p.author_id
where p.status = 'published'
  and p.deleted_at is null
  and (
    p.visibility = 'public'
    or (auth.role() = 'authenticated' and p.visibility = 'members')
  );

grant select on public.feed_activities to anon, authenticated;

-- Limited profile projection for public Story authors.
create or replace view public.public_profiles
with (security_barrier = true)
as
select id, username, display_name, avatar_url
from public.profiles
where visibility = 'public';

grant select on public.public_profiles to anon, authenticated;
