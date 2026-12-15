-- Fix Social Rewards follow pricing at NGN 10 advertiser / NGN 6 member / NGN 4 MY Neighbour.
-- Applies equally to TikTok, Instagram and Facebook follow campaigns.

create or replace function private.social_rewards_enforce_fixed_follow_rates()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.platform not in ('tiktok', 'instagram', 'facebook') then
    raise exception 'Only TikTok, Instagram and Facebook follow campaigns are supported.'
      using errcode = '22023';
  end if;
  if new.action_type <> 'follow' then
    raise exception 'Social Rewards campaigns must use the follow action.'
      using errcode = '22023';
  end if;
  if new.max_completions is null or new.max_completions < 1 or new.max_completions > 100000 then
    raise exception 'The approved follow limit must be between 1 and 100,000.'
      using errcode = '22023';
  end if;
  if new.campaign_budget_ngn is null
     or new.campaign_budget_ngn <> (new.max_completions::numeric * 10) then
    raise exception 'The advertiser campaign payment must equal ₦10 multiplied by the approved follow limit.'
      using errcode = '23514';
  end if;
  new.reward_per_member_ngn := 6;
  new.platform_fee_ngn := new.max_completions::numeric * 4;
  return new;
end;
$function$;

revoke all on function private.social_rewards_enforce_fixed_follow_rates() from public, anon, authenticated;

drop trigger if exists social_rewards_fixed_follow_rates on public.social_reward_campaigns;
create trigger social_rewards_fixed_follow_rates
before insert or update of platform, action_type, reward_per_member_ngn, campaign_budget_ngn, max_completions, platform_fee_ngn
on public.social_reward_campaigns
for each row
execute function private.social_rewards_enforce_fixed_follow_rates();

create or replace function public.admin_review_social_reward_campaign(
  p_campaign_id uuid,
  p_approve boolean,
  p_platform_fee_ngn numeric
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_campaign public.social_reward_campaigns%rowtype;
  v_fee numeric := coalesce(p_platform_fee_ngn, 0);
  v_reward_budget numeric;
  v_new_status text;
begin
  if v_actor is null or not private.social_rewards_is_staff() then
    raise exception 'Only active Owner/Admin staff can review advertiser campaigns.'
      using errcode = '42501';
  end if;
  if p_campaign_id is null then
    raise exception 'A campaign is required.'
      using errcode = '22023';
  end if;
  select *
    into v_campaign
    from public.social_reward_campaigns
   where id = p_campaign_id
   for update;
  if not found or v_campaign.status <> 'pending_review' then
    raise exception 'This campaign is no longer awaiting review.'
      using errcode = '40001';
  end if;

  if p_approve then
    if v_campaign.reward_per_member_ngn <> 6
       or v_campaign.max_completions is null
       or v_campaign.max_completions < 1
       or v_campaign.campaign_budget_ngn <> (v_campaign.max_completions::numeric * 10)
       or v_campaign.platform_fee_ngn <> (v_campaign.max_completions::numeric * 4)
       or v_fee <> (v_campaign.max_completions::numeric * 4) then
      raise exception 'This campaign does not match the fixed ₦10 advertiser / ₦6 member / ₦4 MY Neighbour follow rates.'
        using errcode = '23514';
    end if;
    v_reward_budget := v_campaign.reward_per_member_ngn * v_campaign.max_completions;
    if v_campaign.campaign_budget_ngn <> v_reward_budget + v_campaign.platform_fee_ngn then
      raise exception 'The campaign payment must cover all member rewards and MY Neighbour earnings.'
        using errcode = '23514';
    end if;
    if v_campaign.funding_status not in ('awaiting_payment', 'funded') then
      raise exception 'This campaign has an invalid funding status and cannot be approved.'
        using errcode = '22023';
    end if;
    v_new_status := case when v_campaign.funding_status = 'funded' then 'active' else 'approved' end;
  else
    if v_campaign.funding_status = 'funded' then
      raise exception 'This campaign has confirmed advertiser funding. Resolve the funding or refund separately before rejecting the campaign.'
        using errcode = '23514';
    end if;
    v_new_status := 'rejected';
  end if;

  update public.social_reward_campaigns
     set status = v_new_status,
         platform_fee_ngn = case when p_approve then v_campaign.max_completions::numeric * 4 else platform_fee_ngn end,
         reviewed_by = v_actor,
         reviewed_at = clock_timestamp(),
         updated_at = clock_timestamp()
   where id = v_campaign.id
     and status = 'pending_review';
  if not found then
    raise exception 'The campaign changed during review. No changes were made.'
      using errcode = '40001';
  end if;

  return jsonb_build_object(
    'campaign_id', v_campaign.id,
    'status', v_new_status,
    'funding_status', v_campaign.funding_status,
    'platform_fee_ngn', case when p_approve then v_campaign.max_completions::numeric * 4 else v_campaign.platform_fee_ngn end,
    'advertiser_price_per_follow_ngn', 10,
    'member_reward_per_follow_ngn', 6,
    'my_neighbour_earnings_per_follow_ngn', 4
  );
end;
$function$;

revoke all on function public.admin_review_social_reward_campaign(uuid, boolean, numeric) from public, anon;
grant execute on function public.admin_review_social_reward_campaign(uuid, boolean, numeric) to authenticated;
