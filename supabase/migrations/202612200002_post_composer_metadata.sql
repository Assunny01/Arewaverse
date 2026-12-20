-- AREWAVERSE: finalize post composer metadata
-- Adds optional mood and enables the agreed Article/Project post types.
-- Draft visibility remains governed by the existing posts RLS policies.

alter table public.posts
  add column if not exists mood text;

alter table public.posts
  drop constraint if exists posts_post_type_check;

alter table public.posts
  add constraint posts_post_type_check
  check (post_type = any (array[
    'standard'::text,
    'need_help'::text,
    'can_help'::text,
    'article'::text,
    'project'::text
  ]));

alter table public.posts
  drop constraint if exists posts_mood_check;

alter table public.posts
  add constraint posts_mood_check
  check (
    mood is null
    or mood = any (array[
      'happy'::text,
      'grateful'::text,
      'motivated'::text,
      'thoughtful'::text,
      'inspired'::text,
      'low'::text,
      'focused'::text
    ])
  );

comment on column public.posts.mood is
  'Optional mood selected by the author when publishing a contribution.';
