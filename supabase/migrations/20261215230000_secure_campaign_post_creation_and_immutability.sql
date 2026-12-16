-- Only the trusted campaign-publishing RPC may create a post linked to a campaign.
-- Normal member post inserts and edits must never attach a campaign ID.

drop policy if exists "Active members can create own posts" on public.member_posts;
create policy "Active members can create own posts"
  on public.member_posts
  for insert
  to authenticated
  with check (
    author_id = (select auth.uid())
    and social_reward_campaign_id is null
    and exists (
      select 1
      from public.member_profiles mp
      where mp.user_id = (select auth.uid())
        and mp.membership_status = 'active'
    )
  );

create or replace function private.prevent_social_reward_campaign_post_changes()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  if tg_op = 'DELETE' then
    if old.social_reward_campaign_id is not null then
      raise exception 'Campaign posts cannot be deleted.'
        using errcode = '23514';
    end if;
    return old;
  end if;

  if old.social_reward_campaign_id is not null
     or new.social_reward_campaign_id is not null then
    raise exception 'Campaign posts cannot be edited or linked through normal post updates.'
      using errcode = '23514';
  end if;

  return new;
end;
$$;

drop trigger if exists social_reward_campaign_post_immutable
  on public.member_posts;

create trigger social_reward_campaign_post_immutable
before update or delete on public.member_posts
for each row
execute function private.prevent_social_reward_campaign_post_changes();

revoke all on function private.prevent_social_reward_campaign_post_changes()
  from public, anon, authenticated;
