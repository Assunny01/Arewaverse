-- AREWAVERSE core schema bootstrap
-- Reconstructed from read-only Production schema inspection.
-- Safe for a fresh Development project only; contains no user records.
-- Do not apply to Production as a replacement or destructive reset.

begin;

create sequence if not exists public.profiles_member_number_seq
  as bigint
  start with 1
  increment by 1
  minvalue 1
  no maxvalue
  cache 1;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null unique,
  display_name text,
  bio text,
  avatar_url text,
  visibility text default 'public'
    check (visibility in ('public', 'private')),
  created_at timestamptz default now(),
  member_number bigint not null unique
    default nextval('public.profiles_member_number_seq'::regclass),
  display_name_changed_at timestamptz,
  username_changed_at timestamptz
);

alter sequence public.profiles_member_number_seq
  owned by public.profiles.member_number;

create table if not exists public.posts (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references public.profiles(id) on delete cascade,
  post_type text not null
    check (post_type in ('standard', 'need_help', 'can_help')),
  content text not null default '',
  visibility text not null default 'public'
    check (visibility in ('public', 'members', 'private')),
  status text not null default 'published'
    check (status in ('published', 'draft')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create index if not exists posts_author_id_idx
  on public.posts (author_id);

create index if not exists posts_feed_created_at_idx
  on public.posts (created_at desc)
  where deleted_at is null;

-- Enforce the existing 14-day display-name and 30-day username change limits.
create or replace function public.enforce_profile_name_change_limits()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.display_name is distinct from old.display_name then
    if old.display_name_changed_at is not null
       and pg_catalog.now() < old.display_name_changed_at + interval '14 days' then
      raise exception 'Display name can only be changed once every 14 days.';
    end if;
    new.display_name_changed_at := pg_catalog.now();
  elsif new.display_name_changed_at is distinct from old.display_name_changed_at then
    raise exception 'Display name change timestamp cannot be edited directly.';
  end if;

  if new.username is distinct from old.username then
    if old.username_changed_at is not null
       and pg_catalog.now() < old.username_changed_at + interval '30 days' then
      raise exception 'Username can only be changed once every 30 days.';
    end if;
    new.username_changed_at := pg_catalog.now();
  elsif new.username_changed_at is distinct from old.username_changed_at then
    raise exception 'Username change timestamp cannot be edited directly.';
  end if;

  return new;
end;
$function$;

drop trigger if exists profile_name_change_limits on public.profiles;
create trigger profile_name_change_limits
before update on public.profiles
for each row execute function public.enforce_profile_name_change_limits();

-- Create a profile automatically for every new Supabase Auth user.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  new_username text;
  fallback_username text;
  new_display_name text;
begin
  fallback_username :=
    'member_' || pg_catalog.substring(
      pg_catalog.replace(new.id::text, '-', ''), 1, 12
    );

  new_username := coalesce(
    nullif(pg_catalog.lower(pg_catalog.btrim(new.raw_user_meta_data ->> 'username')), ''),
    fallback_username
  );

  new_display_name := coalesce(
    nullif(pg_catalog.btrim(new.raw_user_meta_data ->> 'display_name'), ''),
    new_username
  );

  begin
    insert into public.profiles (id, username, display_name)
    values (new.id, new_username, new_display_name);
  exception when unique_violation then
    insert into public.profiles (id, username, display_name)
    values (new.id, fallback_username, new_display_name);
  end;

  return new;
end;
$function$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_user();

alter table public.profiles enable row level security;
alter table public.posts enable row level security;

-- Anonymous visitors may read public profiles; signed-in members may also
-- read their own private profile. The view below is SECURITY INVOKER.
drop policy if exists "Authenticated members can view permitted profiles"
  on public.profiles;
create policy "Authenticated members can view permitted profiles"
on public.profiles for select to anon, authenticated
using (visibility = 'public' or auth.uid() = id);

drop policy if exists "Members can create their own profile"
  on public.profiles;
create policy "Members can create their own profile"
on public.profiles for insert to authenticated
with check (auth.uid() = id);

drop policy if exists "Members can update their own profile"
  on public.profiles;
create policy "Members can update their own profile"
on public.profiles for update to authenticated
using (auth.uid() = id)
with check (auth.uid() = id);

drop policy if exists "Public can read permitted posts"
  on public.posts;
create policy "Public can read permitted posts"
on public.posts for select to anon, authenticated
using (
  author_id = auth.uid()
  or (
    deleted_at is null
    and status = 'published'
    and (
      visibility = 'public'
      or (visibility = 'members' and auth.uid() is not null)
    )
  )
);

drop policy if exists "Members can create own posts"
  on public.posts;
create policy "Members can create own posts"
on public.posts for insert to authenticated
with check (author_id = auth.uid());

drop policy if exists "Members can update own posts"
  on public.posts;
create policy "Members can update own posts"
on public.posts for update to authenticated
using (author_id = auth.uid())
with check (author_id = auth.uid());

-- Least-privilege API grants. Profile UPDATE is explicitly granted here:
-- Production currently has an UPDATE policy but no table UPDATE grant.
grant usage on schema public to anon, authenticated;
revoke all on public.profiles from anon;
revoke update on public.profiles from authenticated;
grant select (id, username, display_name, avatar_url, bio, member_number)
  on public.profiles to anon;
grant select, insert on public.profiles to authenticated;
grant update (username, display_name, bio, avatar_url, visibility)
  on public.profiles to authenticated;
grant select on public.posts to anon;
grant select, insert, update on public.posts to authenticated;

-- A public, column-limited profile directory that still obeys base-table RLS.
drop view if exists public.public_profiles;
create view public.public_profiles
with (security_barrier = true, security_invoker = true)
as
select id, username, display_name, avatar_url, bio, member_number
from public.profiles
where visibility = 'public';

grant select on public.public_profiles to anon, authenticated;

commit;
