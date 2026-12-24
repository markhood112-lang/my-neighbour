-- The fixed follow fee is now ₦5 per task. Referral rewards are paid
-- from that platform share, so referred approvals reduce net platform earnings by ₦1.

ALTER TABLE public.social_reward_platform_earnings
  DROP CONSTRAINT social_reward_platform_earnings_amount_ngn_check;

ALTER TABLE public.social_reward_platform_earnings
  ADD CONSTRAINT social_reward_platform_earnings_amount_ngn_check
  CHECK (amount_ngn >= 0);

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
  v_inserted_count integer;
BEGIN
  IF NEW.status IS DISTINCT FROM 'approved'
     OR OLD.status IS NOT DISTINCT FROM 'approved' THEN
    RETURN NEW;
  END IF;

  -- Serialize approvals for the same referred friend before checking the cap.
  SELECT r.id, r.inviter_user_id
    INTO v_referral_id, v_inviter_user_id
    FROM public.member_referrals r
   WHERE r.referred_user_id = NEW.member_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN NEW;
  END IF;

  -- Already-paid and currently-available rewards both count toward ₦700.
  SELECT COALESCE(sum(l.amount_ngn), 0)
    INTO v_earned
    FROM public.social_reward_ledger l
   WHERE l.referral_id = v_referral_id
     AND l.entry_status IN ('available', 'paid');

  IF v_earned + 1 > 700 THEN
    RETURN NEW;
  END IF;

  INSERT INTO public.social_reward_ledger (
    member_id,
    referral_id,
    referral_submission_id,
    amount_ngn,
    entry_status
  )
  VALUES (
    v_inviter_user_id,
    v_referral_id,
    NEW.id,
    1,
    'available'
  )
  ON CONFLICT (referral_id, referral_submission_id)
    WHERE referral_id IS NOT NULL
      AND referral_submission_id IS NOT NULL
  DO NOTHING;

  GET DIAGNOSTICS v_inserted_count = ROW_COUNT;

  -- Record the inviter's ₦1 as a cost against the platform's gross share.
  -- The platform earnings trigger runs first for this approval event.
  IF v_inserted_count = 1 THEN
    UPDATE public.social_reward_platform_earnings
       SET amount_ngn = GREATEST(amount_ngn - 1, 0)
     WHERE submission_id = NEW.id;
  END IF;

  RETURN NEW;
END;
$function$;

COMMENT ON CONSTRAINT social_reward_platform_earnings_amount_ngn_check
  ON public.social_reward_platform_earnings IS
  'Net platform earnings may be zero or greater after deducting per-task referral rewards.';
