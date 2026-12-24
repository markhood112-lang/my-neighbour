-- Apply the new rate only to campaigns created after this migration.
-- Existing campaigns keep their stored reward, budget and platform fee.

CREATE OR REPLACE FUNCTION private.social_rewards_enforce_fixed_follow_rates()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  IF NEW.platform NOT IN ('tiktok', 'instagram', 'facebook') THEN
    RAISE EXCEPTION 'Only TikTok, Instagram and Facebook follow campaigns are supported.'
      USING errcode = '22023';
  END IF;
  IF NEW.action_type <> 'follow' THEN
    RAISE EXCEPTION 'Social Rewards campaigns must use the follow action.'
      USING errcode = '22023';
  END IF;
  IF NEW.max_completions IS NULL OR NEW.max_completions < 1 OR NEW.max_completions > 100000 THEN
    RAISE EXCEPTION 'The approved follow limit must be between 1 and 100,000.'
      USING errcode = '22023';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.campaign_budget_ngn IS NULL
       OR NEW.campaign_budget_ngn <> (NEW.max_completions::numeric * 20) THEN
      RAISE EXCEPTION 'The advertiser campaign payment must equal ₦20 multiplied by the approved follow limit.'
        USING errcode = '23514';
    END IF;
    NEW.reward_per_member_ngn := 15;
    NEW.platform_fee_ngn := NEW.max_completions::numeric * 5;
  ELSE
    IF NEW.max_completions IS DISTINCT FROM OLD.max_completions
       OR NEW.campaign_budget_ngn IS DISTINCT FROM OLD.campaign_budget_ngn
       OR NEW.reward_per_member_ngn IS DISTINCT FROM OLD.reward_per_member_ngn
       OR NEW.platform_fee_ngn IS DISTINCT FROM OLD.platform_fee_ngn
       OR NEW.platform IS DISTINCT FROM OLD.platform
       OR NEW.action_type IS DISTINCT FROM OLD.action_type THEN
      RAISE EXCEPTION 'Campaign pricing and follow limits are locked after creation. Existing campaign rates cannot be changed.'
        USING errcode = '23514';
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_social_reward_wallet_campaign(
  p_platform text,p_account_url text,p_account_handle text,p_campaign_title text,
  p_instructions text,p_max_completions integer,p_advertiser_authorised boolean,p_request_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog','public','private'
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_budget bigint;
  v_balance bigint;
  v_campaign_id uuid;
  v_post_id uuid;
  v_existing public.social_reward_campaigns%rowtype;
  v_url text := btrim(coalesce(p_account_url,''));
  v_handle text := btrim(coalesce(p_account_handle,''));
  v_title text := btrim(coalesce(p_campaign_title,''));
  v_instructions text := btrim(coalesce(p_instructions,''));
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Sign in before creating a campaign.' USING errcode='42501'; END IF;
  IF p_request_id IS NULL THEN RAISE EXCEPTION 'A campaign request ID is required. Please retry publishing.' USING errcode='22023'; END IF;
  IF p_advertiser_authorised IS DISTINCT FROM true THEN RAISE EXCEPTION 'Confirm that you are authorised to promote this account before publishing.' USING errcode='42501'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.member_profiles mp WHERE mp.user_id=v_actor AND lower(coalesce(mp.membership_status,''))='active') THEN
    RAISE EXCEPTION 'Only active members can create campaigns.' USING errcode='42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_actor::text || ':' || p_request_id::text, 0));
  SELECT * INTO v_existing FROM public.social_reward_campaigns
   WHERE advertiser_id=v_actor AND advertiser_request_id=p_request_id;
  IF FOUND THEN
    IF v_existing.platform IS DISTINCT FROM p_platform
       OR v_existing.account_url IS DISTINCT FROM v_url
       OR v_existing.account_handle IS DISTINCT FROM v_handle
       OR v_existing.campaign_title IS DISTINCT FROM v_title
       OR v_existing.instructions IS DISTINCT FROM v_instructions
       OR v_existing.max_completions IS DISTINCT FROM p_max_completions
       OR v_existing.advertiser_authorised IS DISTINCT FROM p_advertiser_authorised THEN
      RAISE EXCEPTION 'This request ID was already used for different campaign details. Start a new campaign request.' USING errcode='23505';
    END IF;
    SELECT id INTO v_post_id FROM public.member_posts WHERE social_reward_campaign_id=v_existing.id;
    SELECT balance_ngn INTO v_balance FROM public.social_reward_advertiser_wallets WHERE user_id=v_actor;
    RETURN jsonb_build_object('campaign_id',v_existing.id,'post_id',v_post_id,'status',v_existing.status,'funding_status',v_existing.funding_status,'debited_ngn',v_existing.campaign_budget_ngn,'wallet_balance_ngn',coalesce(v_balance,0),'replayed',true);
  END IF;

  IF p_platform IS NULL OR p_platform NOT IN ('tiktok','instagram','facebook')
     OR p_max_completions IS NULL OR p_max_completions NOT BETWEEN 1 AND 100000
     OR length(v_handle) NOT BETWEEN 2 AND 80
     OR length(v_title) NOT BETWEEN 5 AND 120
     OR length(v_instructions) NOT BETWEEN 10 AND 2000
     OR v_url !~* '^https://'
     OR (p_platform='tiktok' AND v_url !~* '^https://([a-z0-9-]+\\.)*tiktok\\.com(/|$)')
     OR (p_platform='instagram' AND v_url !~* '^https://([a-z0-9-]+\\.)*instagram\\.com(/|$)')
     OR (p_platform='facebook' AND v_url !~* '^https://([a-z0-9-]+\\.)*(facebook\\.com|fb\\.com)(/|$)') THEN
    RAISE EXCEPTION 'Check the platform, profile URL, account handle, title, instructions and follow limit.' USING errcode='22023';
  END IF;

  v_budget := p_max_completions::bigint * 20;
  INSERT INTO public.social_reward_advertiser_wallets(user_id) VALUES(v_actor) ON CONFLICT(user_id) DO NOTHING;
  SELECT balance_ngn INTO v_balance FROM public.social_reward_advertiser_wallets WHERE user_id=v_actor FOR UPDATE;
  IF v_balance < v_budget THEN
    RAISE EXCEPTION 'Insufficient wallet balance. Campaign cost is % NGN and your available balance is % NGN.',v_budget,v_balance USING errcode='23514';
  END IF;

  INSERT INTO public.social_reward_campaigns(
    advertiser_id,platform,action_type,account_url,account_handle,campaign_title,instructions,
    reward_per_member_ngn,campaign_budget_ngn,platform_fee_ngn,max_completions,
    approved_completions,status,funding_status,advertiser_authorised,advertiser_authorised_at,advertiser_request_id
  ) VALUES (
    v_actor,p_platform,'follow',v_url,v_handle,v_title,v_instructions,
    15,v_budget,p_max_completions::bigint*5,p_max_completions,
    0,'active','funded',p_advertiser_authorised,clock_timestamp(),p_request_id
  ) RETURNING id INTO v_campaign_id;

  INSERT INTO public.member_posts(author_id,content,media_paths,category,social_reward_campaign_id)
  VALUES(v_actor,v_title||E'\n'||v_instructions,'{}','Professional Services',v_campaign_id)
  RETURNING id INTO v_post_id;

  UPDATE public.social_reward_advertiser_wallets SET balance_ngn=balance_ngn-v_budget,updated_at=clock_timestamp()
   WHERE user_id=v_actor RETURNING balance_ngn INTO v_balance;
  INSERT INTO public.social_reward_wallet_ledger(advertiser_id,transaction_type,amount_ngn,balance_after_ngn,campaign_id)
  VALUES(v_actor,'campaign_debit',v_budget,v_balance,v_campaign_id);

  RETURN jsonb_build_object('campaign_id',v_campaign_id,'post_id',v_post_id,'status','active','funding_status','funded','debited_ngn',v_budget,'wallet_balance_ngn',v_balance);
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_review_social_reward_campaign(p_campaign_id uuid,p_approve boolean,p_platform_fee_ngn numeric)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_campaign public.social_reward_campaigns%rowtype;
  v_fee numeric := coalesce(p_platform_fee_ngn,0);
  v_new_status text;
BEGIN
  IF v_actor IS NULL OR NOT private.social_rewards_is_staff() THEN
    RAISE EXCEPTION 'Only active Owner/Admin staff can review advertiser campaigns.' USING errcode='42501';
  END IF;
  IF p_campaign_id IS NULL THEN RAISE EXCEPTION 'A campaign is required.' USING errcode='22023'; END IF;

  SELECT * INTO v_campaign FROM public.social_reward_campaigns WHERE id=p_campaign_id FOR UPDATE;
  IF NOT FOUND OR v_campaign.status <> 'pending_review' THEN
    RAISE EXCEPTION 'This campaign is no longer awaiting review.' USING errcode='40001';
  END IF;

  IF p_approve THEN
    IF v_campaign.max_completions IS NULL OR v_campaign.max_completions < 1
       OR v_campaign.reward_per_member_ngn <= 0 OR v_campaign.platform_fee_ngn < 0
       OR v_campaign.campaign_budget_ngn < (v_campaign.max_completions::numeric*v_campaign.reward_per_member_ngn)+v_campaign.platform_fee_ngn
       OR v_fee <> v_campaign.platform_fee_ngn THEN
      RAISE EXCEPTION 'This campaign does not match its saved reward, platform fee and total budget.' USING errcode='23514';
    END IF;
    IF v_campaign.funding_status NOT IN ('awaiting_payment','funded') THEN
      RAISE EXCEPTION 'This campaign has an invalid funding status and cannot be approved.' USING errcode='22023';
    END IF;
    v_new_status := CASE WHEN v_campaign.funding_status='funded' THEN 'active' ELSE 'approved' END;
  ELSE
    IF v_campaign.funding_status='funded' THEN
      RAISE EXCEPTION 'This campaign has confirmed advertiser funding. Resolve the funding or refund separately before rejecting the campaign.' USING errcode='23514';
    END IF;
    v_new_status := 'rejected';
  END IF;

  UPDATE public.social_reward_campaigns
     SET status=v_new_status,reviewed_by=v_actor,reviewed_at=clock_timestamp(),updated_at=clock_timestamp()
   WHERE id=v_campaign.id AND status='pending_review';
  IF NOT FOUND THEN RAISE EXCEPTION 'The campaign changed during review. No changes were made.' USING errcode='40001'; END IF;

  RETURN jsonb_build_object(
    'campaign_id',v_campaign.id,'status',v_new_status,'funding_status',v_campaign.funding_status,
    'platform_fee_ngn',v_campaign.platform_fee_ngn,
    'advertiser_price_per_follow_ngn',v_campaign.campaign_budget_ngn/v_campaign.max_completions,
    'member_reward_per_follow_ngn',v_campaign.reward_per_member_ngn,
    'my_neighbour_earnings_per_follow_ngn',v_campaign.platform_fee_ngn/v_campaign.max_completions
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_confirm_social_reward_funding(p_funding_record_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog','public','private','auth'
AS $function$
DECLARE
  v_funding public.social_reward_funding_records%rowtype;
  v_campaign public.social_reward_campaigns%rowtype;
BEGIN
  IF auth.uid() IS NULL OR NOT private.social_rewards_is_staff() THEN RAISE EXCEPTION 'Only active Owner/Admin staff can confirm advertiser funding'; END IF;
  IF p_funding_record_id IS NULL THEN RAISE EXCEPTION 'A funding record is required'; END IF;

  SELECT * INTO v_funding FROM public.social_reward_funding_records WHERE id=p_funding_record_id FOR UPDATE;
  IF NOT FOUND OR v_funding.status <> 'submitted' THEN RAISE EXCEPTION 'This payment reference is no longer awaiting review'; END IF;
  IF v_funding.payment_method <> 'bank_transfer' THEN RAISE EXCEPTION 'Only manually submitted bank transfers can be confirmed'; END IF;

  SELECT * INTO v_campaign FROM public.social_reward_campaigns WHERE id=v_funding.campaign_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'The campaign for this payment could not be found'; END IF;
  IF v_campaign.advertiser_id <> v_funding.advertiser_id THEN RAISE EXCEPTION 'The funding advertiser does not own this campaign'; END IF;
  IF v_campaign.status NOT IN ('approved','pending_review') THEN RAISE EXCEPTION 'Only an approved or still-pending campaign can receive funding confirmation'; END IF;
  IF v_campaign.funding_status <> 'awaiting_payment' THEN RAISE EXCEPTION 'This campaign is not awaiting payment'; END IF;
  IF v_campaign.max_completions IS NULL OR v_campaign.max_completions < 1
     OR v_campaign.reward_per_member_ngn <= 0 OR v_campaign.platform_fee_ngn < 0
     OR v_campaign.campaign_budget_ngn < (v_campaign.max_completions::numeric*v_campaign.reward_per_member_ngn)+v_campaign.platform_fee_ngn THEN
    RAISE EXCEPTION 'The campaign does not match its saved reward, platform fee and total budget.';
  END IF;
  IF v_funding.amount_ngn <> v_campaign.campaign_budget_ngn THEN
    RAISE EXCEPTION 'The advertiser transfer must exactly match this campaign total of % NGN.',v_campaign.campaign_budget_ngn;
  END IF;

  UPDATE public.social_reward_campaigns
     SET funding_status='funded',status=CASE WHEN status='approved' THEN 'active' ELSE status END,updated_at=now()
   WHERE id=v_campaign.id;
  UPDATE public.social_reward_funding_records SET status='confirmed',reviewed_by=auth.uid(),reviewed_at=now()
   WHERE id=v_funding.id;
END;
$function$;

CREATE OR REPLACE FUNCTION private.social_rewards_record_platform_earning()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_campaign public.social_reward_campaigns%rowtype;
  v_platform_earning numeric;
BEGIN
  IF NEW.status='approved' AND OLD.status IS DISTINCT FROM 'approved' THEN
    SELECT * INTO v_campaign FROM public.social_reward_campaigns WHERE id=NEW.campaign_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'The campaign for this approved follow could not be found.' USING errcode='23503'; END IF;

    IF NOT EXISTS (
      SELECT 1 FROM public.social_reward_wallet_ledger wl
       WHERE wl.campaign_id=NEW.campaign_id AND wl.transaction_type='campaign_debit'
    ) THEN
      RETURN NEW;
    END IF;

    IF v_campaign.max_completions IS NULL OR v_campaign.max_completions < 1
       OR v_campaign.reward_per_member_ngn <= 0 OR v_campaign.platform_fee_ngn < 0
       OR v_campaign.campaign_budget_ngn < (v_campaign.reward_per_member_ngn*v_campaign.max_completions)+v_campaign.platform_fee_ngn
       OR NEW.reward_ngn <> v_campaign.reward_per_member_ngn THEN
      RAISE EXCEPTION 'Cannot record platform earnings for a campaign outside its saved follow pricing.' USING errcode='23514';
    END IF;

    v_platform_earning := v_campaign.platform_fee_ngn/v_campaign.max_completions;
    INSERT INTO public.social_reward_platform_earnings(campaign_id,submission_id,amount_ngn)
    VALUES(NEW.campaign_id,NEW.id,v_platform_earning)
    ON CONFLICT (submission_id) DO NOTHING;
    IF NOT FOUND THEN RAISE EXCEPTION 'A platform earning already exists for this approved follow.' USING errcode='23505'; END IF;
  END IF;
  RETURN NEW;
END;
$function$;
