create or replace function public.admin_confirm_social_reward_funding(p_funding_record_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, private, auth
as $function$
declare
  v_funding public.social_reward_funding_records%rowtype;
  v_campaign public.social_reward_campaigns%rowtype;
begin
  if auth.uid() is null or not private.social_rewards_is_staff() then
    raise exception 'Only active Owner/Admin staff can confirm advertiser funding';
  end if;

  if p_funding_record_id is null then
    raise exception 'A funding record is required';
  end if;

  select * into v_funding
  from public.social_reward_funding_records
  where id = p_funding_record_id
  for update;

  if not found or v_funding.status <> 'submitted' then
    raise exception 'This payment reference is no longer awaiting review';
  end if;

  select * into v_campaign
  from public.social_reward_campaigns
  where id = v_funding.campaign_id
  for update;

  if not found then
    raise exception 'The campaign for this payment could not be found';
  end if;

  if v_campaign.status not in ('approved', 'pending_review') then
    raise exception 'Only an approved or still-pending campaign can receive funding confirmation';
  end if;

  if v_campaign.funding_status <> 'awaiting_payment' then
    raise exception 'This campaign is not awaiting payment';
  end if;

  if v_funding.amount_ngn < v_campaign.campaign_budget_ngn then
    raise exception 'The submitted payment is below the full campaign budget';
  end if;

  update public.social_reward_campaigns
  set funding_status = 'funded',
      status = case when status = 'approved' then 'active' else status end,
      updated_at = now()
  where id = v_campaign.id;

  update public.social_reward_funding_records
  set status = 'confirmed',
      reviewed_by = auth.uid(),
      reviewed_at = now()
  where id = v_funding.id;
end;
$function$;

revoke all on function public.admin_confirm_social_reward_funding(uuid) from public, anon;
grant execute on function public.admin_confirm_social_reward_funding(uuid) to authenticated;
