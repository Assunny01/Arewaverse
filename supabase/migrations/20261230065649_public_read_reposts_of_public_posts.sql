-- Allow signed-out visitors to read repost activity only when the original
-- post is public, published, and not deleted. Members-only/private posts stay
-- protected by the existing authenticated-only policy.
create policy "Public visitors can read reposts of public posts"
on public.post_reposts
for select
to anon
using (
  exists (
    select 1
    from public.posts p
    where p.id = post_reposts.post_id
      and p.status = 'published'
      and p.deleted_at is null
      and p.visibility = 'public'
  )
);
