-- Restore the approved ₦15 earner / ₦15 platform split for @ovie's funded campaign
-- and prevent task approvals from exceeding the campaign's funded per-follow capacity.

CREATE OR REPLACE FUNCTION public.admin_review_social_reward_submission(p_submission_id uuid, p_approve boolean, p_review_note text, p_rejection_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_actor uuid:=auth.uid(); v_submission public.social_reward_submissions%rowtype; v_campaign public.social_reward_campaigns%rowtype;
 v_note text:=nullif(btrim(coalesce(p_review_note,'')),''); v_reason text:=nullif(btrim(coalesce(p_rejection_reason,'')),'');
 v_ledger_id uuid; v_updated_count integer; v_funded_limit integer;
BEGIN
 IF v_actor IS NULL OR NOT private.social_rewards_is_staff() THEN RAISE EXCEPTION 'Only active MY Neighbour Owner/Admin staff can review member tasks.' USING errcode='42501'; END IF;
 IF p_submission_id IS NULL OR p_approve IS NULL THEN RAISE EXCEPTION 'A task and a review decision are required.' USING errcode='22023'; END IF;
 IF v_note IS NOT NULL AND char_length(v_note)>2000 THEN RAISE EXCEPTION 'The review note must be 2,000 characters or fewer.' USING errcode='22023'; END IF;
 IF p_approve AND v_reason IS NOT NULL THEN RAISE EXCEPTION 'An approval cannot include a rejection reason.' USING errcode='22023'; END IF;
 IF NOT p_approve AND (v_reason IS NULL OR v_reason NOT IN ('Screenshot unclear','Not following target','Wrong account','Duplicate proof','Other')) THEN
  RAISE EXCEPTION 'Choose one of the fixed rejection reasons.' USING errcode='22023';
 END IF;
 SELECT campaign_id INTO v_campaign.id FROM public.social_reward_submissions WHERE id=p_submission_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'This member task could not be found.' USING errcode='P0002'; END IF;
 SELECT * INTO v_campaign FROM public.social_reward_campaigns WHERE id=v_campaign.id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'The campaign for this member task could not be found.' USING errcode='P0002'; END IF;
 SELECT * INTO v_submission FROM public.social_reward_submissions WHERE id=p_submission_id FOR UPDATE;
 IF NOT FOUND OR v_submission.campaign_id<>v_campaign.id OR v_submission.status<>'pending_review' THEN
  RAISE EXCEPTION 'This member task is no longer awaiting review.' USING errcode='40001';
 END IF;
 IF p_approve THEN
  v_funded_limit := floor(v_campaign.campaign_budget_ngn /
    (v_campaign.reward_per_member_ngn + (v_campaign.platform_fee_ngn / nullif(v_campaign.max_completions,0))))::integer;
  IF v_campaign.status NOT IN ('active','paused') OR v_campaign.funding_status<>'funded'
   OR v_campaign.approved_completions>=least(v_campaign.max_completions,coalesce(v_funded_limit,0))
   OR v_submission.reward_ngn<>v_campaign.reward_per_member_ngn THEN
   RAISE EXCEPTION 'This campaign has reached its confirmed funding limit or is no longer eligible for another reward. The task has not been approved and no reward was credited.' USING errcode='23514';
  END IF;
  IF EXISTS(SELECT 1 FROM public.social_reward_ledger WHERE submission_id=v_submission.id) THEN
   RAISE EXCEPTION 'A reward entry already exists for this task. The task was not changed.' USING errcode='23505';
  END IF;
 END IF;
 UPDATE public.social_reward_submissions SET status=CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
  review_note=v_note,rejection_reason=CASE WHEN p_approve THEN NULL ELSE v_reason END,
  reviewed_by=v_actor,reviewed_at=clock_timestamp()
 WHERE id=v_submission.id AND status='pending_review';
 GET DIAGNOSTICS v_updated_count=ROW_COUNT;
 IF v_updated_count<>1 THEN RAISE EXCEPTION 'The task changed during review. No changes were made.' USING errcode='40001'; END IF;
 IF p_approve THEN
  SELECT id INTO v_ledger_id FROM public.social_reward_ledger WHERE submission_id=v_submission.id;
  IF v_ledger_id IS NULL THEN RAISE EXCEPTION 'The reward entry was not created. The task approval has been cancelled.' USING errcode='23514'; END IF;
 END IF;
 RETURN jsonb_build_object('submission_id',v_submission.id,'status',CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
  'rejection_reason',CASE WHEN p_approve THEN NULL ELSE v_reason END,'reward_credited',p_approve,'ledger_id',v_ledger_id,
  'reward_amount_ngn',CASE WHEN p_approve THEN v_submission.reward_ngn ELSE 0 END);
END
$function$;

-- The published-campaign lock and fixed-rate trigger are bypassed only for this
-- verified, unpaid legacy campaign. Both triggers are restored immediately.
ALTER TABLE public.social_reward_campaigns DISABLE TRIGGER social_reward_campaign_lock_after_publish;
ALTER TABLE public.social_reward_campaigns DISABLE TRIGGER social_rewards_fixed_follow_rates;
UPDATE public.social_reward_campaigns
SET reward_per_member_ngn=15,
    platform_fee_ngn=499995,
    max_completions=33333,
    updated_at=clock_timestamp()
WHERE id='b9a08378-140c-47ed-88e9-7c3e6a5278b0'
  AND campaign_budget_ngn=1000000
  AND reward_per_member_ngn=6
  AND approved_completions=0
  AND status='active'
  AND funding_status='funded';
ALTER TABLE public.social_reward_campaigns ENABLE TRIGGER social_reward_campaign_lock_after_publish;
ALTER TABLE public.social_reward_campaigns ENABLE TRIGGER social_rewards_fixed_follow_rates;
