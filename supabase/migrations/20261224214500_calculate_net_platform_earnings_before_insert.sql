-- Platform earnings are immutable, so calculate the inviter's ₦1 cost
-- before inserting the platform earning rather than updating it afterwards.

CREATE OR REPLACE FUNCTION private.social_rewards_record_platform_earning()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_campaign public.social_reward_campaigns%rowtype;
  v_platform_earning numeric;
  v_referral_id uuid;
  v_referral_earned numeric(12,2);
BEGIN
  IF NEW.status = 'approved' AND OLD.status IS DISTINCT FROM 'approved' THEN
    SELECT * INTO v_campaign
      FROM public.social_reward_campaigns
     WHERE id = NEW.campaign_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'The campaign for this approved follow could not be found.'
        USING errcode = '23503';
    END IF;

    IF NOT EXISTS (
      SELECT 1
        FROM public.social_reward_wallet_ledger wl
       WHERE wl.campaign_id = NEW.campaign_id
         AND wl.transaction_type = 'campaign_debit'
    ) THEN
      RETURN NEW;
    END IF;

    IF v_campaign.max_completions IS NULL
       OR v_campaign.max_completions < 1
       OR v_campaign.reward_per_member_ngn <= 0
       OR v_campaign.platform_fee_ngn < 0
       OR v_campaign.campaign_budget_ngn < (v_campaign.reward_per_member_ngn * v_campaign.max_completions) + v_campaign.platform_fee_ngn
       OR NEW.reward_ngn <> v_campaign.reward_per_member_ngn THEN
      RAISE EXCEPTION 'Cannot record platform earnings for a campaign outside its saved follow pricing.'
        USING errcode = '23514';
    END IF;

    v_platform_earning := v_campaign.platform_fee_ngn / v_campaign.max_completions;

    -- Lock the referral before reading the cap. The referral-credit trigger
    -- runs later for the same approval and uses this same row lock.
    SELECT r.id
      INTO v_referral_id
      FROM public.member_referrals r
     WHERE r.referred_user_id = NEW.member_id
     FOR UPDATE;

    IF FOUND THEN
      SELECT COALESCE(sum(l.amount_ngn), 0)
        INTO v_referral_earned
        FROM public.social_reward_ledger l
       WHERE l.referral_id = v_referral_id
         AND l.entry_status IN ('available', 'paid');

      IF v_referral_earned + 1 <= 700 THEN
        v_platform_earning := GREATEST(v_platform_earning - 1, 0);
      END IF;
    END IF;

    INSERT INTO public.social_reward_platform_earnings(campaign_id, submission_id, amount_ngn)
    VALUES (NEW.campaign_id, NEW.id, v_platform_earning)
    ON CONFLICT (submission_id) DO NOTHING;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'A platform earning already exists for this approved follow.'
        USING errcode = '23505';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION private.social_rewards_credit_referral_task_reward()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_referral_id uuid;
  v_inviter_user_id uuid;
  v_earned numeric(12,2);
BEGIN
  IF NEW.status IS DISTINCT FROM 'approved'
     OR OLD.status IS NOT DISTINCT FROM 'approved' THEN
    RETURN NEW;
  END IF;

  SELECT r.id, r.inviter_user_id
    INTO v_referral_id, v_inviter_user_id
    FROM public.member_referrals r
   WHERE r.referred_user_id = NEW.member_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(sum(l.amount_ngn), 0)
    INTO v_earned
    FROM public.social_reward_ledger l
   WHERE l.referral_id = v_referral_id
     AND l.entry_status IN ('available', 'paid');

  IF v_earned + 1 > 700 THEN
    RETURN NEW;
  END IF;

  INSERT INTO public.social_reward_ledger (
    member_id, referral_id, referral_submission_id, amount_ngn, entry_status
  )
  VALUES (v_inviter_user_id, v_referral_id, NEW.id, 1, 'available')
  ON CONFLICT (referral_id, referral_submission_id)
    WHERE referral_id IS NOT NULL
      AND referral_submission_id IS NOT NULL
  DO NOTHING;

  RETURN NEW;
END;
$function$;
