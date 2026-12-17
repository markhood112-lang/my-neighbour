-- Private chat message actions: edit own messages, hide own messages locally, and reply.
-- Hiding is per-user and enforced by RLS so a hidden message is not returned to that user.

alter table public.private_messages
  add column if not exists reply_to_message_id uuid
  references public.private_messages(id) on delete set null;

create index if not exists private_messages_reply_to_message_id_idx
  on public.private_messages(reply_to_message_id);

create table if not exists private.private_chat_message_hides (
  message_id uuid not null references public.private_messages(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (message_id, user_id)
);

alter table private.private_chat_message_hides enable row level security;
revoke all on table private.private_chat_message_hides from public, anon, authenticated;

create or replace function private.is_private_message_hidden(p_message_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from private.private_chat_message_hides h
    where h.message_id = p_message_id
      and h.user_id = (select auth.uid())
  );
$function$;

revoke all on function private.is_private_message_hidden(uuid) from public, anon;
grant execute on function private.is_private_message_hidden(uuid) to authenticated;

drop policy if exists "Conversation participants can read messages"
  on public.private_messages;

create policy "Conversation participants can read messages"
on public.private_messages
for select
to authenticated
using (
  exists (
    select 1
    from public.private_conversations c
    where c.id = private_messages.conversation_id
      and (select auth.uid()) in (c.requester_id, c.recipient_id)
  )
  and not (select private.is_private_message_hidden(private_messages.id))
);

create or replace function public.edit_private_chat_message(
  p_message_id uuid,
  p_body text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_clean_body text := trim(coalesce(p_body, ''));
begin
  if v_user_id is null then
    raise exception 'Sign in is required.';
  end if;
  if v_clean_body = '' or length(v_clean_body) > 4000 then
    raise exception 'Message must contain 1 to 4000 characters.';
  end if;
  if v_clean_body ~* '(^|[^[:alnum:]_])((https?://|www[.])[^[:space:]]+|[[:alnum:]][[:alnum:].-]*[.][[:alpha:]]{2,}([/?#][^[:space:]]*)?)' then
    raise exception 'Links are not allowed in private chat.';
  end if;
  if not exists (
    select 1 from public.member_profiles
    where user_id = v_user_id and membership_status = 'active'
  ) then
    raise exception 'Your membership is not active.';
  end if;

  update public.private_messages m
     set body = v_clean_body,
         edited_at = now()
   where m.id = p_message_id
     and m.sender_id = v_user_id
     and not exists (
       select 1 from private.private_chat_message_hides h
       where h.message_id = m.id and h.user_id = v_user_id
     )
     and exists (
       select 1 from public.private_conversations c
       where c.id = m.conversation_id
         and c.status = 'accepted'
         and v_user_id in (c.requester_id, c.recipient_id)
     );

  if not found then
    raise exception 'This message is not available for editing.';
  end if;
end;
$function$;

revoke all on function public.edit_private_chat_message(uuid, text) from public, anon;
grant execute on function public.edit_private_chat_message(uuid, text) to authenticated;

create or replace function public.hide_private_chat_message(p_message_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'Sign in is required.';
  end if;
  if not exists (
    select 1 from public.member_profiles
    where user_id = v_user_id and membership_status = 'active'
  ) then
    raise exception 'Your membership is not active.';
  end if;

  if not exists (
    select 1
    from public.private_messages m
    join public.private_conversations c on c.id = m.conversation_id
    where m.id = p_message_id
      and m.sender_id = v_user_id
      and c.status = 'accepted'
      and v_user_id in (c.requester_id, c.recipient_id)
  ) then
    raise exception 'Only your own message in an accepted conversation can be hidden.';
  end if;

  insert into private.private_chat_message_hides(message_id, user_id)
  values (p_message_id, v_user_id)
  on conflict (message_id, user_id) do nothing;
end;
$function$;

revoke all on function public.hide_private_chat_message(uuid) from public, anon;
grant execute on function public.hide_private_chat_message(uuid) to authenticated;

drop function public.send_private_message(uuid, text, text);

create function public.send_private_message(
  p_conversation_id uuid,
  p_body text,
  p_message_type text default 'text',
  p_reply_to_message_id uuid default null
)
returns table(message_id uuid, free_message boolean, coins_charged bigint, wallet_balance bigint)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_status text;
  v_units integer;
  v_balance bigint := 0;
  v_message_id uuid;
  v_clean_body text := trim(coalesce(p_body, ''));
begin
  if v_user_id is null then
    raise exception 'Sign in is required.';
  end if;
  if v_clean_body = '' or length(v_clean_body) > 4000 then
    raise exception 'Message must contain 1 to 4000 characters.';
  end if;
  if v_clean_body ~* '(^|[^[:alnum:]_])((https?://|www[.])[^[:space:]]+|[[:alnum:]][[:alnum:].-]*[.][[:alpha:]]{2,}([/?#][^[:space:]]*)?)' then
    raise exception 'Links are not allowed in private chat.';
  end if;
  if p_message_type is null or p_message_type not in ('text', 'sticker') then
    raise exception 'Only text and stickers are supported.';
  end if;

  select status into v_status
  from public.private_conversations
  where id = p_conversation_id
    and v_user_id in (requester_id, recipient_id)
  for update;
  if not found or v_status <> 'accepted' then
    raise exception 'This conversation is not available for messaging.';
  end if;

  if not exists (
    select 1 from public.member_profiles
    where user_id = v_user_id and membership_status = 'active'
  ) then
    raise exception 'Your membership is not active.';
  end if;

  if p_reply_to_message_id is not null and not exists (
    select 1
    from public.private_messages parent
    where parent.id = p_reply_to_message_id
      and parent.conversation_id = p_conversation_id
      and not exists (
        select 1 from private.private_chat_message_hides h
        where h.message_id = parent.id and h.user_id = v_user_id
      )
  ) then
    raise exception 'The message you are replying to is not available.';
  end if;

  -- Private chat remains free. Read the wallet only for RPC return compatibility.
  select balance into v_balance
  from public.member_coin_wallets
  where user_id = v_user_id;

  v_units := greatest(
    1,
    coalesce(array_length(regexp_split_to_array(v_clean_body, E'\\s+'), 1), 0)
  );

  insert into public.private_messages (
    conversation_id, sender_id, message_type, body,
    counted_units, coin_cost, is_free_message, reply_to_message_id
  )
  values (
    p_conversation_id, v_user_id, p_message_type, v_clean_body,
    v_units, 0, true, p_reply_to_message_id
  )
  returning id into v_message_id;

  update public.private_conversations
     set last_message_at = now(), updated_at = now()
   where id = p_conversation_id;

  return query
  select v_message_id, true, 0::bigint, coalesce(v_balance, 0);
end;
$function$;

revoke all on function public.send_private_message(uuid, text, text, uuid) from public, anon;
grant execute on function public.send_private_message(uuid, text, text, uuid) to authenticated;
