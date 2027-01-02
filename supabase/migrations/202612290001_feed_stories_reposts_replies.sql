-- AREWAVERSE Feed expansion
-- Adds comment replies/likes, permanent owner deletion, reposts and Stories metadata.
-- IMPORTANT:
--   * This file is a development-branch migration draft only.
--   * Do NOT apply it to any Supabase project until separately reviewed and approved.
--   * Story media paths are metadata only. No Storage bucket or Storage policy is created here.
--   * Private Story replies through Chat are deferred until the Chat schema exists.

begin;

-- ---------------------------------------------------------------------------
-- 1. Comment replies: one-level or nested replies are supported by parent_id.
-- A trigger ensures a reply cannot point to a comment on another post.
-- ---------------------------------------------------------------------------

alter table public.post_comments
  add column if not exists parent_comment_id uuid
  references public.post_comments(id) on delete cascade;

create index if not exists post_comments_parent_created_idx
  on public.post_comments (parent_comment_id, created_at asc)
  where parent_comment_id is not null and deleted_at is null;

create or replace function public.arewaverse_validate_comment_parent()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  parent_post_id uuid;
  parent_deleted_at timestamptz;
begin
  if new.parent_comment_id is null then
    return new;
  end if;

  if new.parent_comment_id = new.id then
    raise exception 'A comment cannot reply to itself';
  end if;

  select c.post_id, c.deleted_at
    into parent_post_id, parent_deleted_at
  from public.post_comments c
  where c.id = new.parent_comment_id;

  if not found then
    raise exception 'Parent comment does not exist or is not visible';
  end if;

  if parent_post_id is distinct from new.post_id then
    raise exception 'A reply must belong to the same post as its parent';
  end if;

  if parent_deleted_at is not null then
    raise exception 'Cannot reply to a deleted comment';
  end if;

  return new;
end;
$$;

drop trigger if exists arewaverse_validate_comment_parent
  on public.post_comments;
create trigger arewaverse_validate_comment_parent
before insert or update of parent_comment_id, post_id
on public.post_comments
for each row execute function public.arewaverse_validate_comment_parent();

-- ---------------------------------------------------------------------------
-- 2. Comment likes: one like per authenticated member per comment.
-- ---------------------------------------------------------------------------

create table if not exists public.post_comment_likes (
  id uuid primary key default gen_random_uuid(),
  comment_id uuid not null references public.post_comments(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint post_comment_likes_one_per_user
    unique (comment_id, user_id)
);

create index if not exists post_comment_likes_comment_idx
  on public.post_comment_likes (comment_id);

alter table public.post_comment_likes enable row level security;
grant select, insert, delete on public.post_comment_likes to authenticated;

drop policy if exists "Members can read likes on visible comments"
  on public.post_comment_likes;
create policy "Members can read likes on visible comments"
on public.post_comment_likes for select to authenticated
using (
  exists (
    select 1
    from public.post_comments c
    join public.posts p on p.id = c.post_id
    where c.id = post_comment_likes.comment_id
      and c.deleted_at is null
      and p.status = 'published'
      and p.deleted_at is null
      and p.visibility in ('public', 'members')
  )
);

drop policy if exists "Members can like visible comments"
  on public.post_comment_likes;
create policy "Members can like visible comments"
on public.post_comment_likes for insert to authenticated
with check (
  user_id = auth.uid()
  and exists (
    select 1
    from public.post_comments c
    join public.posts p on p.id = c.post_id
    where c.id = post_comment_likes.comment_id
      and c.deleted_at is null
      and p.status = 'published'
      and p.deleted_at is null
      and p.visibility in ('public', 'members')
  )
);

drop policy if exists "Members can remove their own comment likes"
  on public.post_comment_likes;
create policy "Members can remove their own comment likes"
on public.post_comment_likes for delete to authenticated
using (user_id = auth.uid());

-- Permanent deletion is restricted to the comment author. Replies and likes
-- are removed by their declared ON DELETE CASCADE foreign keys.
grant delete on public.post_comments to authenticated;

drop policy if exists "Authors can permanently delete their own comments"
  on public.post_comments;
create policy "Authors can permanently delete their own comments"
on public.post_comments for delete to authenticated
using (author_id = auth.uid());

-- ---------------------------------------------------------------------------
-- 3. Reposts and quote reposts.
-- Repost visibility always follows the original post. Soft-deleted or
-- unpublished originals therefore make their reposts unreadable.
-- ---------------------------------------------------------------------------

create table if not exists public.post_reposts (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  quote_content text
    check (quote_content is null or char_length(quote_content) <= 5000),
  created_at timestamptz not null default now(),
  constraint post_reposts_one_per_user unique (post_id, user_id)
);

create index if not exists post_reposts_post_created_idx
  on public.post_reposts (post_id, created_at desc);

create index if not exists post_reposts_user_created_idx
  on public.post_reposts (user_id, created_at desc);

alter table public.post_reposts enable row level security;
grant select, insert, delete on public.post_reposts to authenticated;
-- Quote edits are limited to the quote_content column; members cannot rewrite
-- repost ownership, original post identity, or creation timestamps.
revoke update on public.post_reposts from authenticated;
grant update (quote_content) on public.post_reposts to authenticated;

drop policy if exists "Members can read reposts of visible posts"
  on public.post_reposts;
create policy "Members can read reposts of visible posts"
on public.post_reposts for select to authenticated
using (
  exists (
    select 1 from public.posts p
    where p.id = post_reposts.post_id
      and p.status = 'published'
      and p.deleted_at is null
      and p.visibility in ('public', 'members')
  )
);

drop policy if exists "Members can repost visible posts"
  on public.post_reposts;
create policy "Members can repost visible posts"
on public.post_reposts for insert to authenticated
with check (
  user_id = auth.uid()
  and exists (
    select 1 from public.posts p
    where p.id = post_reposts.post_id
      and p.status = 'published'
      and p.deleted_at is null
      and p.visibility in ('public', 'members')
  )
);

drop policy if exists "Members can undo their own reposts"
  on public.post_reposts;
create policy "Members can undo their own reposts"
on public.post_reposts for delete to authenticated
using (user_id = auth.uid());

drop policy if exists "Members can edit their own quote reposts"
  on public.post_reposts;
create policy "Members can edit their own quote reposts"
on public.post_reposts for update to authenticated
using (user_id = auth.uid())
with check (user_id = auth.uid());

-- ---------------------------------------------------------------------------
-- 4. Stories.
-- Story media is stored later through a separately approved Supabase Storage
-- bucket. This table stores the object path, not a public URL.
-- ---------------------------------------------------------------------------

create table if not exists public.stories (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references public.profiles(id) on delete cascade,
  story_type text not null
    check (story_type in ('text', 'image', 'video', 'music')),
  content text
    check (content is null or char_length(content) <= 5000),
  media_path text,
  visibility text not null default 'public'
    check (visibility in ('public', 'members')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '24 hours'),
  archived_at timestamptz,
  constraint stories_expire_within_24_hours
    check (expires_at > created_at and expires_at <= created_at + interval '24 hours'),
  constraint stories_content_or_media_check
    check (
      (story_type = 'text' and nullif(trim(content), '') is not null and media_path is null)
      or
      (story_type in ('image', 'video', 'music') and nullif(trim(media_path), '') is not null)
    )
);

create index if not exists stories_active_visibility_idx
  on public.stories (visibility, created_at desc, expires_at)
  where archived_at is null;

create index if not exists stories_author_created_idx
  on public.stories (author_id, created_at desc);

-- Keep the 24-hour lifetime enforceable even if a client sends direct UPDATEs.
-- Authors may archive/edit their story, but cannot reset its creation or expiry time.
create or replace function public.arewaverse_protect_story_lifetime()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'INSERT' then
    -- Do not trust client-supplied timestamps or author identity.
    new.author_id := auth.uid();
    new.created_at := now();
    new.expires_at := new.created_at + interval '24 hours';
    return new;
  end if;

  if new.author_id is distinct from old.author_id then
    raise exception 'A story author cannot be changed';
  end if;

  if new.created_at is distinct from old.created_at
     or new.expires_at is distinct from old.expires_at then
    raise exception 'A story creation or expiry time cannot be changed';
  end if;

  return new;
end;
$$;

drop trigger if exists arewaverse_protect_story_lifetime on public.stories;
create trigger arewaverse_protect_story_lifetime
before insert or update
on public.stories
for each row execute function public.arewaverse_protect_story_lifetime();

alter table public.stories enable row level security;
grant select, insert, update, delete on public.stories to authenticated;
grant select on public.stories to anon;

drop policy if exists "Anyone can read active public stories"
  on public.stories;
create policy "Anyone can read active public stories"
on public.stories for select to anon, authenticated
using (
  visibility = 'public'
  and archived_at is null
  and expires_at > now()
);

drop policy if exists "Members can read active member stories"
  on public.stories;
create policy "Members can read active member stories"
on public.stories for select to authenticated
using (
  visibility = 'members'
  and archived_at is null
  and expires_at > now()
);

drop policy if exists "Authors can read all their own stories"
  on public.stories;
create policy "Authors can read all their own stories"
on public.stories for select to authenticated
using (author_id = auth.uid());

drop policy if exists "Members can create their own stories"
  on public.stories;
create policy "Members can create their own stories"
on public.stories for insert to authenticated
with check (author_id = auth.uid());

drop policy if exists "Authors can update their own stories"
  on public.stories;
create policy "Authors can update their own stories"
on public.stories for update to authenticated
using (author_id = auth.uid())
with check (author_id = auth.uid());

drop policy if exists "Authors can delete their own stories"
  on public.stories;
create policy "Authors can delete their own stories"
on public.stories for delete to authenticated
using (author_id = auth.uid());

-- Story views: only the story author can see the complete viewer list;
-- each viewer can see their own view record.
create table if not exists public.story_views (
  id uuid primary key default gen_random_uuid(),
  story_id uuid not null references public.stories(id) on delete cascade,
  viewer_id uuid not null references public.profiles(id) on delete cascade,
  viewed_at timestamptz not null default now(),
  constraint story_views_one_per_viewer unique (story_id, viewer_id)
);

create index if not exists story_views_story_viewed_idx
  on public.story_views (story_id, viewed_at desc);

alter table public.story_views enable row level security;
grant select, insert on public.story_views to authenticated;

drop policy if exists "Story authors and viewers can read view records"
  on public.story_views;
create policy "Story authors and viewers can read view records"
on public.story_views for select to authenticated
using (
  viewer_id = auth.uid()
  or exists (
    select 1 from public.stories s
    where s.id = story_views.story_id
      and s.author_id = auth.uid()
  )
);

drop policy if exists "Members can record views of visible stories"
  on public.story_views;
create policy "Members can record views of visible stories"
on public.story_views for insert to authenticated
with check (
  viewer_id = auth.uid()
  and exists (
    select 1 from public.stories s
    where s.id = story_views.story_id
      and s.author_id <> auth.uid()
      and s.archived_at is null
      and s.expires_at > now()
      and (
        s.visibility = 'public'
        or (s.visibility = 'members' and auth.uid() is not null)
      )
  )
);

-- Story reactions are private to the story author and the reacting member.
create table if not exists public.story_reactions (
  id uuid primary key default gen_random_uuid(),
  story_id uuid not null references public.stories(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  reaction_type text not null default 'like'
    check (reaction_type in ('like', 'love', 'insightful', 'support')),
  created_at timestamptz not null default now(),
  constraint story_reactions_one_per_user unique (story_id, user_id)
);

create index if not exists story_reactions_story_idx
  on public.story_reactions (story_id);

alter table public.story_reactions enable row level security;
grant select, insert, update, delete on public.story_reactions to authenticated;

drop policy if exists "Story authors and reactors can read story reactions"
  on public.story_reactions;
create policy "Story authors and reactors can read story reactions"
on public.story_reactions for select to authenticated
using (
  user_id = auth.uid()
  or exists (
    select 1 from public.stories s
    where s.id = story_reactions.story_id
      and s.author_id = auth.uid()
  )
);

drop policy if exists "Members can react to visible stories"
  on public.story_reactions;
create policy "Members can react to visible stories"
on public.story_reactions for insert to authenticated
with check (
  user_id = auth.uid()
  and exists (
    select 1 from public.stories s
    where s.id = story_reactions.story_id
      and s.author_id <> auth.uid()
      and s.archived_at is null
      and s.expires_at > now()
      and (
        s.visibility = 'public'
        or (s.visibility = 'members' and auth.uid() is not null)
      )
  )
);

-- Allow a member to change only their own reaction on a still-visible story.
drop policy if exists "Members can update their own story reactions"
  on public.story_reactions;
create policy "Members can update their own story reactions"
on public.story_reactions for update to authenticated
using (user_id = auth.uid())
with check (
  user_id = auth.uid()
  and exists (
    select 1 from public.stories s
    where s.id = story_reactions.story_id
      and s.author_id <> auth.uid()
      and s.archived_at is null
      and s.expires_at > now()
      and (
        s.visibility = 'public'
        or (s.visibility = 'members' and auth.uid() is not null)
      )
  )
);

drop policy if exists "Members can remove their own story reactions"
  on public.story_reactions;
create policy "Members can remove their own story reactions"
on public.story_reactions for delete to authenticated
using (user_id = auth.uid());

commit;
