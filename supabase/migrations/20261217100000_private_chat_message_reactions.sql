-- Private one-to-one chat reactions, separate from public-chat reactions.
-- Reads and writes are limited to active participants in accepted conversations.

create table if not exists public.private_chat_message_reactions (
  message_id uuid not null references public.private_messages(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  reaction text not null check (reaction in ('👍', '❤️', '😂', '😮', '😢', '🙏')),
  created_at timestamptz not null default now(),
  primary key (message_id, user_id)
);

create index if not exists private_chat_message_reactions_user_idx
  on public.private_chat_message_reactions (user_id);

alter table public.private_chat_message_reactions enable row level security;

revoke all on table public.private_chat_message_reactions from public, anon, authenticated;
grant select on table public.private_chat_message_reactions to authenticated;

drop policy if exists "Accepted private chat participants can read reactions"
  on public.private_chat_message_reactions;

create policy "Accepted private chat participants can read reactions"
  on public.private_chat_message_reactions
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.private_messages m
      join public.private_conversations c on c.id = m.conversation_id
      where m.id = private_chat_message_reactions.message_id
        and c.status = 'accepted'
        and (auth.uid() = c.requester_id or auth.uid() = c.recipient_id)
        and exists (
          select 1 from public.member_profiles me
          where me.user_id = auth.uid()
            and me.membership_status = 'active'
        )
        and exists (
          select 1 from public.member_profiles other_member
          where other_member.user_id = case
            when auth.uid() = c.requester_id then c.recipient_id
            else c.requester_id
          end
            and other_member.membership_status = 'active'
        )
    )
  );

create or replace function public.toggle_private_chat_message_reaction(
  p_message_id uuid,
  p_reaction text
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_existing_reaction text;
begin
  if v_user_id is null then
    raise exception 'You must be signed in to react to a message.';
  end if;

  if p_reaction is null
     or p_reaction not in ('👍', '❤️', '😂', '😮', '😢', '🙏') then
    raise exception 'That reaction is not supported.';
  end if;

  if not exists (
    select 1
    from public.private_messages m
    join public.private_conversations c on c.id = m.conversation_id
    where m.id = p_message_id
      and c.status = 'accepted'
      and (v_user_id = c.requester_id or v_user_id = c.recipient_id)
      and exists (
        select 1 from public.member_profiles me
        where me.user_id = v_user_id
          and me.membership_status = 'active'
      )
      and exists (
        select 1 from public.member_profiles other_member
        where other_member.user_id = case
          when v_user_id = c.requester_id then c.recipient_id
          else c.requester_id
        end
          and other_member.membership_status = 'active'
      )
  ) then
    raise exception 'This message is not available for reactions.';
  end if;

  select r.reaction into v_existing_reaction
  from public.private_chat_message_reactions r
  where r.message_id = p_message_id and r.user_id = v_user_id;

  if v_existing_reaction = p_reaction then
    delete from public.private_chat_message_reactions
    where message_id = p_message_id and user_id = v_user_id;
  else
    insert into public.private_chat_message_reactions (message_id, user_id, reaction)
    values (p_message_id, v_user_id, p_reaction)
    on conflict (message_id, user_id)
    do update set reaction = excluded.reaction, created_at = now();
  end if;
end;
$$;

revoke all on function public.toggle_private_chat_message_reaction(uuid, text) from public, anon;
grant execute on function public.toggle_private_chat_message_reaction(uuid, text) to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'private_chat_message_reactions'
     ) then
    alter publication supabase_realtime
      add table public.private_chat_message_reactions;
  end if;
end;
$$;
