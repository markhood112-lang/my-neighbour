-- Owner-controlled pause/resume for Social Rewards campaigns.
-- Direct UPDATE is not granted to authenticated members; all state changes go through this RPC.

create or replace function public.social_reward_set_campaign_paused(
  p_campaign_id uuid,
  p_pause boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_campaign public.social_reward_campaigns%rowtype;
  v_funded_limit integer;
begin
  if v_actor is null then
    raise exception 'Sign in before changing campaign status.' using errcode = '42501';
  end if;
  if p_campaign_id is null or p_pause is null then
    raise exception 'A campaign and pause/resume action are required.' using errcode = '22023';
  end if;

  select * into v_campaign
  from public.social_reward_campaigns
  where id = p_campaign_id
  for update;

  if not found then
    raise exception 'Campaign not found.' using errcode = 'P0002';
  end if;
  if v_campaign.advertiser_id is distinct from v_actor then
    raise exception 'Only the campaign owner can pause or resume this campaign.' using errcode = '42501';
  end if;

  if p_pause then
    if v_campaign.status is distinct from 'active' then
      raise exception 'Only an active campaign can be paused. Current status: %.', v_campaign.status using errcode = '22023';
    end if;
    update public.social_reward_campaigns
       set status = 'paused', updated_at = pg_catalog.clock_timestamp()
     where id = v_campaign.id;
    return pg_catalog.jsonb_build_object('campaign_id',v_campaign.id,'status','paused');
  end if;

  if v_campaign.status is distinct from 'paused' then
    raise exception 'Only a paused campaign can be resumed. Current status: %.', v_campaign.status using errcode = '22023';
  end if;
  if v_campaign.expires_at is not null and v_campaign.expires_at <= pg_catalog.clock_timestamp() then
    raise exception 'This campaign has expired and cannot be resumed.' using errcode = '23514';
  end if;
  if v_campaign.funding_status is distinct from 'funded' then
    raise exception 'This campaign is not fully funded and cannot be resumed.' using errcode = '23514';
  end if;
  if v_campaign.max_completions is null or v_campaign.max_completions < 1
     or v_campaign.campaign_budget_ngn is null or v_campaign.campaign_budget_ngn <= 0
     or v_campaign.reward_per_member_ngn is null or v_campaign.reward_per_member_ngn <= 0 then
    raise exception 'This campaign has invalid funding or completion limits and cannot be resumed.' using errcode = '23514';
  end if;

  v_funded_limit := floor(
    v_campaign.campaign_budget_ngn /
    (v_campaign.reward_per_member_ngn +
      (coalesce(v_campaign.platform_fee_ngn,0) / nullif(v_campaign.max_completions,0)))
  )::integer;

  if v_campaign.approved_completions >= least(v_campaign.max_completions,coalesce(v_funded_limit,0)) then
    raise exception 'This campaign is full: all funded completion slots have been used.' using errcode = '23514';
  end if;

  update public.social_reward_campaigns
     set status = 'active', updated_at = pg_catalog.clock_timestamp()
   where id = v_campaign.id;

  return pg_catalog.jsonb_build_object('campaign_id',v_campaign.id,'status','active');
end;
$function$;

revoke all on function public.social_reward_set_campaign_paused(uuid, boolean) from public;
revoke all on function public.social_reward_set_campaign_paused(uuid, boolean) from anon;
grant execute on function public.social_reward_set_campaign_paused(uuid, boolean) to authenticated;
