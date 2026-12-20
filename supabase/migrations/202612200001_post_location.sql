-- AREWAVERSE: optional location attached to a post
-- Run this migration in the Supabase SQL Editor.
alter table public.posts
  add column if not exists location text;

comment on column public.posts.location is
  'Optional user-supplied or user-approved place label displayed with the post.';
