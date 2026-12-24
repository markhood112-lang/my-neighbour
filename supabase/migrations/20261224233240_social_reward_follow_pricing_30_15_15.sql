-- New advertiser pricing applies only to newly inserted follow campaigns.
-- Existing campaign rows retain their stored budget, reward, and platform fee.
-- Referral accounting and the ₦700-per-friend cap are intentionally unchanged.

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
       OR NEW.campaign_budget_ngn <> (NEW.max_completions::numeric * 30) THEN
      RAISE EXCEPTION 'The advertiser campaign payment must equal ₦30 multiplied by the approved follow limit.'
        USING errcode = '23514';
    END IF;
    NEW.reward_per_member_ngn := 15;
    NEW.platform_fee_ngn := NEW.max_completions::numeric * 15;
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
  p_platform text,
  p_account_url text,
  p_account_handle text,
  p_campaign_title text,
  p_instructions text,
  p_max_completions integer,
  p_advertiser_authorised boolean,
  p_request_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private'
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
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Sign in before creating a campaign.' USING errcode='42501';
  END IF;
  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'A campaign request ID is required. Please retry publishing.' USING errcode='22023';
  END IF;
  IF p_advertiser_authorised IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Confirm that you are authorised to promote this account before publishing.' USING errcode='42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.member_profiles mp
    WHERE mp.user_id=v_actor AND lower(coalesce(mp.membership_status,''))='active'
  ) THEN
    RAISE EXCEPTION 'Only active members can create campaigns.' USING errcode='42501';
  END IF;

  -- Preserve per-advertiser/request idempotency and replay behavior.
  PERFORM pg_advisory_xact_lock(hashtextextended(v_actor::text || ':' || p_request_id::text, 0));
  SELECT * INTO v_existing
  FROM public.social_reward_campaigns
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
    SELECT id INTO v_post_id
    FROM public.member_posts
    WHERE social_reward_campaign_id=v_existing.id;
    SELECT balance_ngn INTO v_balance
    FROM public.social_reward_advertiser_wallets
    WHERE user_id=v_actor;
    RETURN jsonb_build_object(
      'campaign_id',v_existing.id,
      'post_id',v_post_id,
      'status',v_existing.status,
      'funding_status',v_existing.funding_status,
      'debited_ngn',v_existing.campaign_budget_ngn,
      'wallet_balance_ngn',coalesce(v_balance,0),
      'replayed',true
    );
  END IF;

  IF p_platform IS NULL
     OR p_platform NOT IN ('tiktok','instagram','facebook')
     OR p_max_completions IS NULL
     OR p_max_completions NOT BETWEEN 1 AND 100000
     OR length(v_handle) NOT BETWEEN 2 AND 80
     OR length(v_title) NOT BETWEEN 5 AND 120
     OR length(v_instructions) NOT BETWEEN 10 AND 2000
     OR v_url !~* '^https://'
     OR (p_platform='tiktok' AND v_url !~* '^https://([a-z0-9-]+\\.)*tiktok\\.com(/|$)')
     OR (p_platform='instagram' AND v_url !~* '^https://([a-z0-9-]+\\.)*instagram\\.com(/|$)')
     OR (p_platform='facebook' AND v_url !~* '^https://([a-z0-9-]+\\.)*(facebook\\.com|fb\\.com)(/|$)') THEN
    RAISE EXCEPTION 'Check the platform, profile URL, account handle, title, instructions and follow limit.' USING errcode='22023';
  END IF;

  v_budget := p_max_completions::bigint * 30;

  INSERT INTO public.social_reward_advertiser_wallets(user_id)
  VALUES(v_actor) ON CONFLICT(user_id) DO NOTHING;

  -- Preserve the row lock before checking and deducting the balance.
  SELECT balance_ngn INTO v_balance
  FROM public.social_reward_advertiser_wallets
  WHERE user_id=v_actor FOR UPDATE;

  IF v_balance < v_budget THEN
    RAISE EXCEPTION 'Insufficient wallet balance. Campaign cost is % NGN and your available balance is % NGN.',v_budget,v_balance
      USING errcode='23514';
  END IF;

  INSERT INTO public.social_reward_campaigns(
    advertiser_id,platform,action_type,account_url,account_handle,campaign_title,instructions,
    reward_per_member_ngn,campaign_budget_ngn,platform_fee_ngn,max_completions,
    approved_completions,status,funding_status,advertiser_authorised,advertiser_authorised_at,
    advertiser_request_id
  ) VALUES (
    v_actor,p_platform,'follow',v_url,v_handle,v_title,v_instructions,
    15,v_budget,p_max_completions::bigint*15,p_max_completions,
    0,'active','funded',p_advertiser_authorised,clock_timestamp(),p_request_id
  ) RETURNING id INTO v_campaign_id;

  INSERT INTO public.member_posts(author_id,content,media_paths,category,social_reward_campaign_id)
  VALUES(v_actor,v_title||chr(10)||v_instructions,'{}','Professional Services',v_campaign_id)
  RETURNING id INTO v_post_id;

  UPDATE public.social_reward_advertiser_wallets
  SET balance_ngn=balance_ngn-v_budget,updated_at=clock_timestamp()
  WHERE user_id=v_actor
  RETURNING balance_ngn INTO v_balance;

  INSERT INTO public.social_reward_wallet_ledger(
    advertiser_id,transaction_type,amount_ngn,balance_after_ngn,campaign_id
  ) VALUES(v_actor,'campaign_debit',v_budget,v_balance,v_campaign_id);

  RETURN jsonb_build_object(
    'campaign_id',v_campaign_id,
    'post_id',v_post_id,
    'status','active',
    'funding_status','funded',
    'debited_ngn',v_budget,
    'wallet_balance_ngn',v_balance
  );
END;
$function$;
