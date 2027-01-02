-- AREWAVERSE private 1:1 messaging foundation
-- DEV-first: direct conversations and text messages, with optional story context.

begin;

create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  participant_one uuid not null references public.profiles(id) on delete cascade,
  participant_two uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_message_at timestamptz,
  constraint conversations_distinct_participants check (participant_one <> participant_two),
  constraint conversations_canonical_participants check (participant_one < participant_two),
  constraint conversations_unique_direct_pair unique (participant_one, participant_two)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  content text not null,
  story_id uuid references public.stories(id) on delete set null,
  created_at timestamptz not null default now(),
  edited_at timestamptz,
  deleted_at timestamptz,
  constraint messages_content_length check (char_length(btrim(content)) between 1 and 5000)
);

create index if not exists conversations_participant_one_updated_idx
  on public.conversations (participant_one, updated_at desc);
create index if not exists conversations_participant_two_updated_idx
  on public.conversations (participant_two, updated_at desc);
create index if not exists messages_conversation_created_idx
  on public.messages (conversation_id, created_at desc);

alter table public.conversations enable row level security;
alter table public.messages enable row level security;

drop policy if exists "Participants can read their conversations" on public.conversations;
create policy "Participants can read their conversations"
on public.conversations for select to authenticated
using (auth.uid() in (participant_one, participant_two));

drop policy if exists "Participants can read their messages" on public.messages;
create policy "Participants can read their messages"
on public.messages for select to authenticated
using (
  exists (
    select 1 from public.conversations c
    where c.id = messages.conversation_id
      and auth.uid() in (c.participant_one, c.participant_two)
  )
);

drop policy if exists "Registered participants can send messages" on public.messages;
create policy "Registered participants can send messages"
on public.messages for insert to authenticated
with check (
  sender_id = auth.uid()
  and (auth.jwt()->>'is_anonymous') is distinct from 'true'
  and exists (
    select 1 from public.conversations c
    where c.id = messages.conversation_id
      and auth.uid() in (c.participant_one, c.participant_two)
  )
  and (
    story_id is null
    or exists (
      select 1 from public.stories s
      where s.id = messages.story_id
        and s.author_id <> auth.uid()
        and s.author_id in (
          select c.participant_one from public.conversations c where c.id = messages.conversation_id
          union
          select c.participant_two from public.conversations c where c.id = messages.conversation_id
        )
        and s.archived_at is null
        and s.expires_at > now()
        and (
          s.visibility = 'public'
          or (s.visibility = 'members' and auth.uid() is not null)
        )
    )
  )
);

create or replace function public.start_direct_conversation(p_other_user_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  caller_id uuid := auth.uid();
  first_id uuid;
  second_id uuid;
  result_id uuid;
begin
  if caller_id is null
     or (auth.jwt()->>'is_anonymous') = 'true' then
    raise exception 'A registered account is required to start a conversation.';
  end if;

  if p_other_user_id is null or p_other_user_id = caller_id then
    raise exception 'Choose another member to start a conversation.';
  end if;

  if not exists (
    select 1 from auth.users u
    where u.id = p_other_user_id and u.is_anonymous is not true
  ) then
    raise exception 'The selected member account is unavailable.';
  end if;

  first_id := least(caller_id, p_other_user_id);
  second_id := greatest(caller_id, p_other_user_id);

  insert into public.conversations (participant_one, participant_two)
  values (first_id, second_id)
  on conflict (participant_one, participant_two)
  do update set updated_at = public.conversations.updated_at
  returning id into result_id;

  return result_id;
end;
$function$;

revoke all on function public.start_direct_conversation(uuid) from public, anon;
grant execute on function public.start_direct_conversation(uuid) to authenticated;

create or replace function public.touch_conversation_after_message()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  update public.conversations
  set updated_at = new.created_at,
      last_message_at = new.created_at
  where id = new.conversation_id;
  return new;
end;
$function$;

drop trigger if exists messages_touch_conversation on public.messages;
create trigger messages_touch_conversation
after insert on public.messages
for each row execute function public.touch_conversation_after_message();

revoke all on public.conversations from anon, authenticated;
revoke all on public.messages from anon, authenticated;
grant select on public.conversations to authenticated;
grant select, insert on public.messages to authenticated;

commit;
