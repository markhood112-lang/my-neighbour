-- Private chat message settings: per-member chat controls, clear-chat, stars and expiry.
-- Existing messages and conversation approval rules are preserved.

alter table public.private_conversations
  add column if not exists disappearing_duration_seconds integer not null default 0;

alter table public.private_conversations
  drop constraint if exists private_conversations_disappearing_duration_check;

alter table public.private_conversations
  add constraint private_conversations_disappearing_duration_check
  check (disappearing_duration_seconds in (0, 86400, 604800, 7776000));

alter table public.private_messages
  add column if not exists expires_at timestamptz;

create table if not exists public.private_chat_user_settings (
  user_id uuid not null references auth.users(id) on delete cascade,
  conversation_id uuid not null references public.private_conversations(id) on delete cascade,
  is_pinned boolean not null default false,
  is_archived boolean not null default false,
  read_receipts_enabled boolean not null default true,
  muted_until timestamptz,
  updated_at timestamptz not null default now(),
  primary key (user_id, conversation_id)
);

alter table public.private_chat_user_settings enable row level security;
revoke all on table public.private_chat_user_settings from public, anon;
grant select, insert, update, delete on table public.private_chat_user_settings to authenticated;

drop policy if exists "Members manage their private chat preferences" on public.private_chat_user_settings;
create policy "Members manage their private chat preferences"
on public.private_chat_user_settings
for all to authenticated
using (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.private_conversations c
    where c.id = conversation_id
      and (select auth.uid()) in (c.requester_id, c.recipient_id)
  )
)
with check (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.private_conversations c
    where c.id = conversation_id
      and (select auth.uid()) in (c.requester_id, c.recipient_id)
  )
);

create table if not exists public.private_chat_member_defaults (
  user_id uuid primary key references auth.users(id) on delete cascade,
  default_disappearing_seconds integer not null default 0
    check (default_disappearing_seconds in (0, 86400, 604800, 7776000)),
  updated_at timestamptz not null default now()
);

alter table public.private_chat_member_defaults enable row level security;
revoke all on table public.private_chat_member_defaults from public, anon;
grant select, insert, update, delete on table public.private_chat_member_defaults to authenticated;

drop policy if exists "Members manage their private chat defaults" on public.private_chat_member_defaults;
create policy "Members manage their private chat defaults"
on public.private_chat_member_defaults
for all to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));

create or replace function private.apply_private_chat_default_timer()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_seconds integer := 0;
begin
  select d.default_disappearing_seconds
    into v_seconds
  from public.private_chat_member_defaults d
  where d.user_id = new.requester_id;

  new.disappearing_duration_seconds := coalesce(v_seconds, 0);
  return new;
end;
$function$;

drop trigger if exists private_chat_apply_default_timer on public.private_conversations;
create trigger private_chat_apply_default_timer
before insert on public.private_conversations
for each row execute function private.apply_private_chat_default_timer();

create or replace function private.apply_private_message_expiry()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_seconds integer := 0;
begin
  select c.disappearing_duration_seconds
    into v_seconds
  from public.private_conversations c
  where c.id = new.conversation_id;

  if coalesce(v_seconds, 0) > 0 then
    new.expires_at := now() + make_interval(secs => v_seconds);
  else
    new.expires_at := null;
  end if;
  return new;
end;
$function$;

drop trigger if exists private_chat_set_message_expiry on public.private_messages;
create trigger private_chat_set_message_expiry
before insert on public.private_messages
for each row execute function private.apply_private_message_expiry();

drop policy if exists "Conversation participants can read messages" on public.private_messages;
create policy "Conversation participants can read messages"
on public.private_messages
for select to authenticated
using (
  exists (
    select 1
    from public.private_conversations c
    where c.id = private_messages.conversation_id
      and (select auth.uid()) in (c.requester_id, c.recipient_id)
  )
  and not (select private.is_private_message_hidden(private_messages.id))
  and (private_messages.expires_at is null or private_messages.expires_at > now())
);

create or replace function public.set_private_chat_disappearing_duration(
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

create or replace function public.get_private_chat_message_settings(p_conversation_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_result jsonb;
begin
  if v_user_id is null then raise exception 'Sign in is required.'; end if;
  if not exists (
    select 1 from public.private_conversations c
    where c.id = p_conversation_id
      and c.status = 'accepted'
      and v_user_id in (c.requester_id, c.recipient_id)
  ) then raise exception 'This accepted conversation is not available.'; end if;

  select jsonb_build_object(
    'disappearing_duration_seconds', coalesce(c.disappearing_duration_seconds, 0),
    'default_disappearing_seconds', coalesce(d.default_disappearing_seconds, 0),
    'is_pinned', coalesce(s.is_pinned, false),
    'is_archived', coalesce(s.is_archived, false),
    'read_receipts_enabled', coalesce(s.read_receipts_enabled, true),
    'muted_seconds_remaining', greatest(0, coalesce(floor(extract(epoch from (s.muted_until - now())))::integer, 0))
  )
  into v_result
  from public.private_conversations c
  left join public.private_chat_member_defaults d on d.user_id = v_user_id
  left join public.private_chat_user_settings s
    on s.conversation_id = c.id and s.user_id = v_user_id
  where c.id = p_conversation_id;

  return coalesce(v_result, '{}'::jsonb);
end;
$function$;

create or replace function public.clear_private_chat_for_me(p_conversation_id uuid)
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

create table if not exists public.private_chat_starred_messages (
  message_id uuid not null references public.private_messages(id) on delete cascade,
  conversation_id uuid not null references public.private_conversations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (message_id, user_id)
);

create index if not exists private_chat_starred_messages_user_conversation_idx
  on public.private_chat_starred_messages(user_id, conversation_id, created_at desc);

alter table public.private_chat_starred_messages enable row level security;
revoke all on table public.private_chat_starred_messages from public, anon;
grant select, insert, delete on table public.private_chat_starred_messages to authenticated;

drop policy if exists "Members manage their own private chat stars" on public.private_chat_starred_messages;
create policy "Members manage their own private chat stars"
on public.private_chat_starred_messages
for all to authenticated
using (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.private_messages m
    join public.private_conversations c on c.id = m.conversation_id
    where m.id = private_chat_starred_messages.message_id
      and m.conversation_id = private_chat_starred_messages.conversation_id
      and c.id = private_chat_starred_messages.conversation_id
      and c.status = 'accepted'
      and (select auth.uid()) in (c.requester_id, c.recipient_id)
  )
)
with check (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.private_messages m
    join public.private_conversations c on c.id = m.conversation_id
    where m.id = private_chat_starred_messages.message_id
      and m.conversation_id = private_chat_starred_messages.conversation_id
      and c.id = private_chat_starred_messages.conversation_id
      and c.status = 'accepted'
      and (select auth.uid()) in (c.requester_id, c.recipient_id)
  )
);

revoke all on function public.set_private_chat_disappearing_duration(uuid, integer) from public, anon;
grant execute on function public.set_private_chat_disappearing_duration(uuid, integer) to authenticated;
revoke all on function public.get_private_chat_message_settings(uuid) from public, anon;
grant execute on function public.get_private_chat_message_settings(uuid) to authenticated;
revoke all on function public.clear_private_chat_for_me(uuid) from public, anon;
grant execute on function public.clear_private_chat_for_me(uuid) to authenticated;

-- Respect per-member mute preferences when generating private-message alerts.
create or replace function private.notify_private_message_recipient()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_recipient uuid;
begin
  select case
           when pc.requester_id = new.sender_id then pc.recipient_id
           else pc.requester_id
         end
    into v_recipient
  from public.private_conversations pc
  where pc.id = new.conversation_id
    and new.sender_id in (pc.requester_id, pc.recipient_id)
    and pc.status = 'accepted';

  if v_recipient is not null then
    insert into private.member_notifications
      (user_id, notification_type, title, body, metadata)
    select v_recipient, 'chat', 'New private message',
           'You have received a new private message.',
           jsonb_build_object('conversation_id', new.conversation_id, 'message_id', new.id, 'event', 'message')
    where exists (
      select 1 from public.member_profiles mp
      where mp.user_id = v_recipient and mp.membership_status = 'active'
    )
    and not exists (
      select 1 from public.private_chat_user_settings s
      where s.user_id = v_recipient
        and s.conversation_id = new.conversation_id
        and s.muted_until > now()
    );
  end if;
  return new;
end;
$function$;

-- Read receipts are private to the two participants and can be disabled per member.
create table if not exists public.private_chat_message_reads (
  message_id uuid not null references public.private_messages(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  read_at timestamptz not null default now(),
  primary key (message_id, user_id)
);

create index if not exists private_chat_message_reads_user_idx
  on public.private_chat_message_reads(user_id, read_at desc);

alter table public.private_chat_message_reads enable row level security;
revoke all on table public.private_chat_message_reads from public, anon;
grant select on table public.private_chat_message_reads to authenticated;

drop policy if exists "Participants can see permitted private chat read receipts" on public.private_chat_message_reads;
create policy "Participants can see permitted private chat read receipts"
on public.private_chat_message_reads
for select to authenticated
using (
  exists (
    select 1
    from public.private_messages m
    join public.private_conversations c on c.id = m.conversation_id
    where m.id = private_chat_message_reads.message_id
      and c.status = 'accepted'
      and (select auth.uid()) in (c.requester_id, c.recipient_id)
      and (m.sender_id = (select auth.uid()) or private_chat_message_reads.user_id = (select auth.uid()))
      and coalesce((
        select s.read_receipts_enabled
        from public.private_chat_user_settings s
        where s.user_id = (select auth.uid()) and s.conversation_id = c.id
      ), true)
      and coalesce((
        select s.read_receipts_enabled
        from public.private_chat_user_settings s
        where s.user_id = private_chat_message_reads.user_id and s.conversation_id = c.id
      ), true)
  )
);

create or replace function public.mark_private_chat_messages_read(p_conversation_id uuid)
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

revoke all on function public.mark_private_chat_messages_read(uuid) from public, anon;
grant execute on function public.mark_private_chat_messages_read(uuid) to authenticated;

-- RLS-safe lookup of a participant's receipt preference; exposes only a boolean.
create or replace function private.private_chat_read_receipts_allowed(
  p_user_id uuid,
  p_conversation_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select coalesce((
    select s.read_receipts_enabled
    from public.private_chat_user_settings s
    where s.user_id = p_user_id
      and s.conversation_id = p_conversation_id
  ), true);
$function$;

revoke all on function private.private_chat_read_receipts_allowed(uuid, uuid) from public, anon;
grant execute on function private.private_chat_read_receipts_allowed(uuid, uuid) to authenticated;

drop policy if exists "Participants can see permitted private chat read receipts" on public.private_chat_message_reads;
create policy "Participants can see permitted private chat read receipts"
on public.private_chat_message_reads
for select to authenticated
using (
  exists (
    select 1
    from public.private_messages m
    join public.private_conversations c on c.id = m.conversation_id
    where m.id = private_chat_message_reads.message_id
      and c.status = 'accepted'
      and (select auth.uid()) in (c.requester_id, c.recipient_id)
      and (m.sender_id = (select auth.uid()) or private_chat_message_reads.user_id = (select auth.uid()))
      and (select private.private_chat_read_receipts_allowed((select auth.uid()), c.id))
      and (select private.private_chat_read_receipts_allowed(private_chat_message_reads.user_id, c.id))
  )
);
