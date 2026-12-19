-- AREWAVERSE: comments and reactions for Home Feed
-- Run this migration in Supabase SQL Editor after reviewing the project schema.

create table if not exists public.post_comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  content text not null check (char_length(trim(content)) between 1 and 3000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create index if not exists post_comments_post_created_idx
  on public.post_comments (post_id, created_at asc)
  where deleted_at is null;

create table if not exists public.post_reactions (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  reaction_type text not null default 'like'
    check (reaction_type in ('like', 'love', 'insightful', 'support')),
  created_at timestamptz not null default now(),
  constraint post_reactions_one_per_user unique (post_id, user_id)
);

create index if not exists post_reactions_post_idx
  on public.post_reactions (post_id);

alter table public.post_comments enable row level security;
alter table public.post_reactions enable row level security;

grant select, insert, update on public.post_comments to authenticated;
grant select, insert, delete on public.post_reactions to authenticated;

drop policy if exists "Members can read comments on visible posts" on public.post_comments;
create policy "Members can read comments on visible posts"
on public.post_comments for select to authenticated
using (
  deleted_at is null
  and exists (
    select 1 from public.posts p
    where p.id = post_comments.post_id
      and p.status = 'published'
      and p.deleted_at is null
      and p.visibility in ('public', 'members')
  )
);

drop policy if exists "Members can comment on visible posts" on public.post_comments;
create policy "Members can comment on visible posts"
on public.post_comments for insert to authenticated
with check (
  author_id = auth.uid()
  and exists (
    select 1 from public.posts p
    where p.id = post_comments.post_id
      and p.status = 'published'
      and p.deleted_at is null
      and p.visibility in ('public', 'members')
  )
);

drop policy if exists "Authors can update their own comments" on public.post_comments;
create policy "Authors can update their own comments"
on public.post_comments for update to authenticated
using (author_id = auth.uid())
with check (author_id = auth.uid());

drop policy if exists "Members can read reactions on visible posts" on public.post_reactions;
create policy "Members can read reactions on visible posts"
on public.post_reactions for select to authenticated
using (
  exists (
    select 1 from public.posts p
    where p.id = post_reactions.post_id
      and p.status = 'published'
      and p.deleted_at is null
      and p.visibility in ('public', 'members')
  )
);

drop policy if exists "Members can react to visible posts" on public.post_reactions;
create policy "Members can react to visible posts"
on public.post_reactions for insert to authenticated
with check (
  user_id = auth.uid()
  and exists (
    select 1 from public.posts p
    where p.id = post_reactions.post_id
      and p.status = 'published'
      and p.deleted_at is null
      and p.visibility in ('public', 'members')
  )
);

drop policy if exists "Members can remove their own reactions" on public.post_reactions;
create policy "Members can remove their own reactions"
on public.post_reactions for delete to authenticated
using (user_id = auth.uid());
