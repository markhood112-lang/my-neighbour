-- Referral rewards are earned from approved tasks, not registrations.
-- Existing referral ledger entries are intentionally preserved unchanged.

ALTER TABLE public.social_reward_ledger
  ADD COLUMN referral_submission_id uuid
  REFERENCES public.social_reward_submissions(id)
  ON DELETE RESTRICT;

ALTER TABLE public.social_reward_ledger
  DROP CONSTRAINT social_reward_ledger_referral_id_key;

ALTER TABLE public.social_reward_ledger
  DROP CONSTRAINT social_reward_ledger_reward_source_check;

ALTER TABLE public.social_reward_ledger
  ADD CONSTRAINT social_reward_ledger_reward_source_check
  CHECK (
    (
      referral_id IS NOT NULL
      AND campaign_id IS NULL
      AND submission_id IS NULL
    )
    OR
    (
      referral_id IS NULL
      AND referral_submission_id IS NULL
      AND campaign_id IS NOT NULL
      AND submission_id IS NOT NULL
    )
  );

CREATE UNIQUE INDEX social_reward_ledger_referral_submission_unique
  ON public.social_reward_ledger (referral_id, referral_submission_id)
  WHERE referral_id IS NOT NULL
    AND referral_submission_id IS NOT NULL;

-- Stop the old one-time ₦700 registration credit.
DROP TRIGGER IF EXISTS member_referrals_credit_social_reward
  ON public.member_referrals;

-- Pay ₦1 to the inviter for each newly approved task by the referred member,
-- with a hard cumulative cap of ₦700 per referred member.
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

  -- Serialize all approvals belonging to the same referred member.
  SELECT r.id, r.inviter_user_id
    INTO v_referral_id, v_inviter_user_id
    FROM public.member_referrals r
   WHERE r.referred_user_id = NEW.member_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN NEW;
  END IF;

  -- Count both available and already-paid referral earnings toward the cap.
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

  RETURN NEW;
END;
$function$;

CREATE TRIGGER social_reward_referral_task_credit
  AFTER UPDATE OF status ON public.social_reward_submissions
  FOR EACH ROW
  WHEN (NEW.status = 'approved' AND OLD.status IS DISTINCT FROM 'approved')
  EXECUTE FUNCTION private.social_rewards_credit_referral_task_reward();

COMMENT ON COLUMN public.social_reward_ledger.referral_submission_id IS
  'Approved task submission that generated this ₦1 referral reward; NULL for preserved legacy registration bonuses.';
