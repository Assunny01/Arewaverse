-- Run message-to-conversation timestamp updates with narrowly scoped definer rights.
-- The function is trigger-only; direct execution is revoked from API roles.
create or replace function public.touch_conversation_after_message()
returns trigger
language plpgsql
security definer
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
revoke all on function public.touch_conversation_after_message() from public, anon, authenticated;
