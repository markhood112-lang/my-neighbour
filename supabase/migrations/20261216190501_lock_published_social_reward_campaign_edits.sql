-- Once a Social Rewards campaign is published/funded, its advertised terms
-- and target cannot be edited. Operational fields (status and completion counts)
-- remain writable for moderation and task processing.

create or replace function private.prevent_published_social_reward_campaign_edits()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  if (old.status in ('active','paused','completed') or old.funding_status = 'funded')
     and (
       new.advertiser_id is distinct from old.advertiser_id
       or new.platform is distinct from old.platform
       or new.action_type is distinct from old.action_type
       or new.account_url is distinct from old.account_url
       or new.account_handle is distinct from old.account_handle
       or new.campaign_title is distinct from old.campaign_title
       or new.instructions is distinct from old.instructions
       or new.reward_per_member_ngn is distinct from old.reward_per_member_ngn
       or new.campaign_budget_ngn is distinct from old.campaign_budget_ngn
       or new.platform_fee_ngn is distinct from old.platform_fee_ngn
       or new.max_completions is distinct from old.max_completions
       or new.advertiser_authorised is distinct from old.advertiser_authorised
       or new.advertiser_authorised_at is distinct from old.advertiser_authorised_at
       or new.advertiser_request_id is distinct from old.advertiser_request_id
     ) then
    raise exception 'A published campaign cannot be edited. Its details, budget and follow target are locked.'
      using errcode = '23514';
  end if;
  return new;
end;
$$;

drop trigger if exists social_reward_campaign_lock_after_publish
  on public.social_reward_campaigns;

create trigger social_reward_campaign_lock_after_publish
before update on public.social_reward_campaigns
for each row
execute function private.prevent_published_social_reward_campaign_edits();

revoke all on function private.prevent_published_social_reward_campaign_edits()
  from public, anon, authenticated;
