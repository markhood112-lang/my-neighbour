-- Keep exposed RPC entry points SECURITY INVOKER; privileged work stays in private helpers.

create or replace function private.set_private_chat_disappearing_duration(
  p_conversation_id uuid,
  p_duration_seconds integer
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then raise exception 'Sign in is required.'; end if;
  if p_duration_seconds not in (0, 86400, 604800, 7776000) then
    raise exception 'Choose Off, 24 hours, 7 days or 90 days.';
  end if;
  update public.private_conversations
     set disappearing_duration_seconds = p_duration_seconds,
         updated_at = now()
   where id = p_conversation_id
     and status = 'accepted'
     and v_user_id in (requester_id, recipient_id);
  if not found then raise exception 'This accepted conversation is not available.'; end if;
end;
$function$;

create or replace function public.set_private_chat_disappearing_duration(
  p_conversation_id uuid,
  p_duration_seconds integer
)
returns void
language sql
security invoker
set search_path = ''
as $function$
  select private.set_private_chat_disappearing_duration(p_conversation_id, p_duration_seconds);
$function$;

create or replace function private.clear_private_chat_for_me(p_conversation_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_count integer := 0;
begin
  if v_user_id is null then raise exception 'Sign in is required.'; end if;
  if not exists (
    select 1 from public.private_conversations c
    where c.id = p_conversation_id
      and c.status = 'accepted'
      and v_user_id in (c.requester_id, c.recipient_id)
  ) then raise exception 'This accepted conversation is not available.'; end if;

  insert into private.private_chat_message_hides(message_id, user_id)
  select m.id, v_user_id
  from public.private_messages m
  where m.conversation_id = p_conversation_id
  on conflict (message_id, user_id) do nothing;

  get diagnostics v_count = row_count;

  delete from public.private_chat_starred_messages
  where conversation_id = p_conversation_id and user_id = v_user_id;
  return v_count;
end;
$function$;

create or replace function public.clear_private_chat_for_me(p_conversation_id uuid)
returns integer
language sql
security invoker
set search_path = ''
as $function$
  select private.clear_private_chat_for_me(p_conversation_id);
$function$;

create or replace function private.mark_private_chat_messages_read(p_conversation_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_count integer := 0;
begin
  if v_user_id is null then raise exception 'Sign in is required.'; end if;
  if not exists (
    select 1 from public.private_conversations c
    where c.id = p_conversation_id
      and c.status = 'accepted'
      and v_user_id in (c.requester_id, c.recipient_id)
  ) then raise exception 'This accepted conversation is not available.'; end if;

  if not coalesce((
    select s.read_receipts_enabled
    from public.private_chat_user_settings s
    where s.user_id = v_user_id and s.conversation_id = p_conversation_id
  ), true) then
    return 0;
  end if;

  insert into public.private_chat_message_reads(message_id, user_id)
  select m.id, v_user_id
  from public.private_messages m
  where m.conversation_id = p_conversation_id
    and m.sender_id <> v_user_id
    and (m.expires_at is null or m.expires_at > now())
    and not (select private.is_private_message_hidden(m.id))
  on conflict (message_id, user_id) do nothing;

  get diagnostics v_count = row_count;
  return v_count;
end;
$function$;

create or replace function public.mark_private_chat_messages_read(p_conversation_id uuid)
returns integer
language sql
security invoker
set search_path = ''
as $function$
  select private.mark_private_chat_messages_read(p_conversation_id);
$function$;

alter function public.get_private_chat_message_settings(uuid) security invoker;

revoke all on function private.set_private_chat_disappearing_duration(uuid, integer) from public, anon;
grant execute on function private.set_private_chat_disappearing_duration(uuid, integer) to authenticated;
revoke all on function private.clear_private_chat_for_me(uuid) from public, anon;
grant execute on function private.clear_private_chat_for_me(uuid) to authenticated;
revoke all on function private.mark_private_chat_messages_read(uuid) from public, anon;
grant execute on function private.mark_private_chat_messages_read(uuid) to authenticated;

revoke all on function public.set_private_chat_disappearing_duration(uuid, integer) from public, anon;
grant execute on function public.set_private_chat_disappearing_duration(uuid, integer) to authenticated;
revoke all on function public.clear_private_chat_for_me(uuid) from public, anon;
grant execute on function public.clear_private_chat_for_me(uuid) to authenticated;
revoke all on function public.mark_private_chat_messages_read(uuid) from public, anon;
grant execute on function public.mark_private_chat_messages_read(uuid) to authenticated;
