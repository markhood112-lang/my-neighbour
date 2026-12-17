-- Private-chat delivery receipts. A recipient acknowledges delivery only after
-- the message is loaded in their accepted conversation.
create table if not exists public.private_chat_message_deliveries (
  message_id uuid not null references public.private_messages(id) on delete cascade,
  conversation_id uuid not null references public.private_conversations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  delivered_at timestamptz not null default now(),
  primary key (message_id, user_id)
);

create index if not exists private_chat_message_deliveries_conversation_idx
  on public.private_chat_message_deliveries(conversation_id, delivered_at desc);

alter table public.private_chat_message_deliveries enable row level security;
revoke all on table public.private_chat_message_deliveries from public, anon;
grant select on table public.private_chat_message_deliveries to authenticated;

drop policy if exists "Senders can see delivery receipts for their messages"
  on public.private_chat_message_deliveries;
create policy "Senders can see delivery receipts for their messages"
on public.private_chat_message_deliveries
for select to authenticated
using (
  exists (
    select 1
    from public.private_messages m
    join public.private_conversations c on c.id = m.conversation_id
    where m.id = private_chat_message_deliveries.message_id
      and c.id = private_chat_message_deliveries.conversation_id
      and c.status = 'accepted'
      and m.sender_id = (select auth.uid())
      and private_chat_message_deliveries.user_id in (c.requester_id, c.recipient_id)
      and private_chat_message_deliveries.user_id <> (select auth.uid())
  )
);

create or replace function private.mark_private_chat_messages_delivered(p_conversation_id uuid)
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
  ) then
    raise exception 'This accepted conversation is not available.';
  end if;

  insert into public.private_chat_message_deliveries
    (message_id, conversation_id, user_id)
  select m.id, m.conversation_id, v_user_id
  from public.private_messages m
  where m.conversation_id = p_conversation_id
    and m.sender_id <> v_user_id
    and (m.expires_at is null or m.expires_at > now())
  on conflict (message_id, user_id) do nothing;

  get diagnostics v_count = row_count;
  return v_count;
end;
$function$;

create or replace function public.mark_private_chat_messages_delivered(p_conversation_id uuid)
returns integer
language sql
security invoker
set search_path = ''
as $function$
  select private.mark_private_chat_messages_delivered(p_conversation_id);
$function$;

revoke all on function private.mark_private_chat_messages_delivered(uuid) from public, anon;
grant execute on function private.mark_private_chat_messages_delivered(uuid) to authenticated;
revoke all on function public.mark_private_chat_messages_delivered(uuid) from public, anon;
grant execute on function public.mark_private_chat_messages_delivered(uuid) to authenticated;

-- Publish delivery receipt inserts so the sender's ticks update immediately.
do $publication$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'private_chat_message_deliveries'
  ) then
    alter publication supabase_realtime
      add table public.private_chat_message_deliveries;
  end if;
end;
$publication$;
