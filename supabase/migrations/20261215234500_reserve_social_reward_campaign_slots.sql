-- Reserve a campaign slot as soon as a member submits proof.
-- The campaign row lock serializes this count with other submissions and reviews.
create or replace function public.submit_social_reward_task(
  p_campaign_id uuid,
  p_member_social_handle text,
  p_proof_note text,
  p_proof_url text
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_campaign public.social_reward_campaigns%rowtype;
  v_handle text := btrim(coalesce(p_member_social_handle, ''));
  v_note text := btrim(coalesce(p_proof_note, ''));
  v_url text := nullif(btrim(coalesce(p_proof_url, '')), '');
  v_submission_id uuid;
  v_reserved_slots integer;
begin
  if v_actor is null then
    raise exception 'Sign in before submitting a Social Rewards task.'
      using errcode = '42501';
  end if;

  if p_campaign_id is null or v_handle = '' then
    raise exception 'Choose a campaign and enter your social account handle.'
      using errcode = '22023';
  end if;
  if char_length(v_handle) < 2 or char_length(v_handle) > 80 then
    raise exception 'The social handle must be between 2 and 80 characters.'
      using errcode = '22023';
  end if;
  if char_length(v_note) < 10 or char_length(v_note) > 2000 then
    raise exception 'The proof details must be between 10 and 2,000 characters.'
      using errcode = '22023';
  end if;
  if v_url is not null and (char_length(v_url) > 2048 or v_url !~* '^https://') then
    raise exception 'The proof link must be an HTTPS link of 2,048 characters or fewer.'
      using errcode = '22023';
  end if;

  if not exists (
    select 1
      from public.member_profiles mp
     where mp.user_id = v_actor
       and lower(coalesce(mp.membership_status, '')) = 'active'
  ) then
    raise exception 'Only active members can submit Social Rewards tasks.'
      using errcode = '42501';
  end if;

  -- Lock the campaign before counting slots. All submissions and Admin reviews
  -- use this same lock order, so concurrent members cannot overbook the target.
  select *
    into v_campaign
    from public.social_reward_campaigns
   where id = p_campaign_id
   for update;

  if not found
     or v_campaign.status <> 'active'
     or v_campaign.funding_status <> 'funded'
     or v_campaign.approved_completions >= v_campaign.max_completions then
    raise exception 'This campaign is not accepting tasks right now.'
      using errcode = '23514';
  end if;

  if v_campaign.advertiser_id = v_actor then
    raise exception 'You cannot submit a task for your own campaign.'
      using errcode = '42501';
  end if;

  select count(*)::integer
    into v_reserved_slots
    from public.social_reward_submissions
   where campaign_id = v_campaign.id
     and status in ('pending_review', 'approved');

  if v_reserved_slots >= v_campaign.max_completions then
    raise exception 'All task slots for this campaign have been reserved. Please choose another campaign.'
      using errcode = '23514';
  end if;

  insert into public.social_reward_submissions
    (campaign_id, member_id, member_social_handle, proof_note, proof_url, reward_ngn, status)
  values
    (v_campaign.id, v_actor, v_handle, nullif(v_note, ''), v_url, v_campaign.reward_per_member_ngn, 'pending_review')
  returning id into v_submission_id;

  return jsonb_build_object(
    'submission_id', v_submission_id,
    'campaign_id', v_campaign.id,
    'status', 'pending_review',
    'reward_ngn', v_campaign.reward_per_member_ngn,
    'reserved_slots', v_reserved_slots + 1,
    'max_completions', v_campaign.max_completions
  );
exception
  when unique_violation then
    raise exception 'You have already submitted this campaign.'
      using errcode = '23505';
end;
$function$;
