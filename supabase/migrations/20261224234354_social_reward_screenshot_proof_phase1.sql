-- Phase 1: private screenshot proof for Social Rewards follow tasks.
-- No unfollow reporting, reward reversals, debt, or bans are included.
ALTER TABLE public.social_reward_submissions
 ADD COLUMN IF NOT EXISTS proof_image_path text,
 ADD COLUMN IF NOT EXISTS proof_image_sha256 text,
 ADD COLUMN IF NOT EXISTS proof_submitted_at timestamptz,
 ADD COLUMN IF NOT EXISTS duplicate_proof boolean NOT NULL DEFAULT false,
 ADD COLUMN IF NOT EXISTS username_reused boolean NOT NULL DEFAULT false,
 ADD COLUMN IF NOT EXISTS rejection_reason text;
ALTER TABLE public.social_reward_submissions ALTER COLUMN proof_note DROP NOT NULL;
ALTER TABLE public.social_reward_submissions DROP CONSTRAINT IF EXISTS social_reward_submissions_proof_note_check;
ALTER TABLE public.social_reward_submissions ADD CONSTRAINT social_reward_submissions_proof_note_check CHECK(proof_note IS NULL OR length(btrim(proof_note)) BETWEEN 1 AND 2000);
ALTER TABLE public.social_reward_submissions ADD CONSTRAINT social_reward_submissions_proof_image_sha256_check CHECK(proof_image_sha256 IS NULL OR proof_image_sha256 ~ '^[0-9a-f]{64}$');
ALTER TABLE public.social_reward_submissions ADD CONSTRAINT social_reward_submissions_rejection_reason_check CHECK(rejection_reason IS NULL OR rejection_reason IN ('Screenshot unclear','Not following target','Wrong account','Duplicate proof','Other'));
ALTER TABLE public.social_reward_submissions DROP CONSTRAINT IF EXISTS social_reward_one_submission_per_member;
CREATE UNIQUE INDEX IF NOT EXISTS social_reward_one_active_submission_per_member ON public.social_reward_submissions(campaign_id,member_id) WHERE status IN ('pending_review','approved');
CREATE UNIQUE INDEX IF NOT EXISTS social_reward_submission_proof_path_unique ON public.social_reward_submissions(proof_image_path) WHERE proof_image_path IS NOT NULL;
CREATE INDEX IF NOT EXISTS social_reward_submission_proof_hash_idx ON public.social_reward_submissions(proof_image_sha256) WHERE proof_image_sha256 IS NOT NULL;
CREATE INDEX IF NOT EXISTS social_reward_submission_username_platform_idx ON public.social_reward_submissions(campaign_id,member_social_handle);
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types) VALUES('social-reward-proofs','social-reward-proofs',false,5242880,ARRAY['image/jpeg','image/png','image/webp']::text[])
ON CONFLICT(id) DO UPDATE SET name=EXCLUDED.name,public=false,file_size_limit=5242880,allowed_mime_types=EXCLUDED.allowed_mime_types;
DROP POLICY IF EXISTS "social reward proof owner upload" ON storage.objects;
CREATE POLICY "social reward proof owner upload" ON storage.objects FOR INSERT TO authenticated WITH CHECK (
 bucket_id='social-reward-proofs' AND (storage.foldername(name))[1]=(SELECT auth.uid())::text
 AND (storage.foldername(name))[2] IS NOT NULL AND EXISTS (
  SELECT 1 FROM public.social_reward_campaigns c JOIN public.member_profiles mp ON mp.user_id=(SELECT auth.uid())
  WHERE c.id::text=(storage.foldername(name))[2] AND c.advertiser_id<>(SELECT auth.uid())
   AND c.status='active' AND c.funding_status='funded' AND lower(coalesce(mp.membership_status,''))='active'
 ));
DROP POLICY IF EXISTS "social reward proof authorized read" ON storage.objects;
CREATE POLICY "social reward proof authorized read" ON storage.objects FOR SELECT TO authenticated USING (
 bucket_id='social-reward-proofs' AND (
  (storage.foldername(name))[1]=(SELECT auth.uid())::text OR (SELECT private.social_rewards_is_staff())
  OR EXISTS(SELECT 1 FROM public.social_reward_submissions s JOIN public.social_reward_campaigns c ON c.id=s.campaign_id
   WHERE s.proof_image_path=name AND c.advertiser_id=(SELECT auth.uid()))
 ));
DROP FUNCTION IF EXISTS public.submit_social_reward_task(uuid,text,text,text);
CREATE OR REPLACE FUNCTION public.submit_social_reward_task_with_proof(p_member_id uuid,p_campaign_id uuid,p_member_social_handle text,p_proof_note text,p_proof_url text,p_proof_image_path text,p_proof_image_sha256 text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
 v_campaign public.social_reward_campaigns%rowtype; v_handle text:=btrim(coalesce(p_member_social_handle,''));
 v_normalized_handle text; v_note text:=nullif(btrim(coalesce(p_proof_note,'')),'');
 v_url text:=nullif(btrim(coalesce(p_proof_url,'')),''); v_hash text:=lower(coalesce(p_proof_image_sha256,''));
 v_submission_id uuid; v_reserved_slots integer; v_rejected_count integer; v_duplicate boolean; v_username_reused boolean;
BEGIN
 IF coalesce(auth.jwt()->>'role','')<>'service_role' THEN RAISE EXCEPTION 'Submission must be verified by the proof service.' USING errcode='42501'; END IF;
 IF p_member_id IS NULL OR p_campaign_id IS NULL OR v_handle='' OR length(v_handle) NOT BETWEEN 2 AND 80 OR p_proof_image_path IS NULL OR length(p_proof_image_path)>500 OR v_hash !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'A valid social username and verified screenshot are required.' USING errcode='22023'; END IF;
 IF split_part(p_proof_image_path,'/',1)<>p_member_id::text OR split_part(p_proof_image_path,'/',2)<>p_campaign_id::text OR array_length(string_to_array(p_proof_image_path,'/'),1)<>3 THEN RAISE EXCEPTION 'The proof image path does not belong to this member and campaign.' USING errcode='42501'; END IF;
 IF v_note IS NOT NULL AND length(v_note)>2000 THEN RAISE EXCEPTION 'The optional proof note must be 2,000 characters or fewer.' USING errcode='22023'; END IF;
 IF v_url IS NOT NULL AND (length(v_url)>2048 OR v_url !~* '^https://') THEN RAISE EXCEPTION 'The optional proof link must be HTTPS and 2,048 characters or fewer.' USING errcode='22023'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.member_profiles mp WHERE mp.user_id=p_member_id AND lower(coalesce(mp.membership_status,''))='active') THEN RAISE EXCEPTION 'Only active members can submit Social Rewards tasks.' USING errcode='42501'; END IF;
 v_normalized_handle:=regexp_replace(regexp_replace(lower(v_handle),'^@',''),'[[:space:]]','','g');
 PERFORM pg_advisory_xact_lock(hashtextextended('social-proof-hash:'||v_hash,0));
 SELECT * INTO v_campaign FROM public.social_reward_campaigns WHERE id=p_campaign_id FOR UPDATE;
 IF NOT FOUND OR v_campaign.status<>'active' OR v_campaign.funding_status<>'funded' OR v_campaign.approved_completions>=v_campaign.max_completions THEN RAISE EXCEPTION 'This campaign is not accepting tasks right now.' USING errcode='23514'; END IF;
 IF v_campaign.advertiser_id=p_member_id THEN RAISE EXCEPTION 'You cannot submit a task for your own campaign.' USING errcode='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('social-proof-user:'||v_campaign.platform||':'||v_normalized_handle,0));
 SELECT count(*) FILTER(WHERE status='rejected')::integer INTO v_rejected_count FROM public.social_reward_submissions WHERE campaign_id=p_campaign_id AND member_id=p_member_id;
 IF coalesce(v_rejected_count,0)>=2 THEN RAISE EXCEPTION 'You have used both submissions for this campaign. A further resubmission is not available.' USING errcode='23514'; END IF;
 SELECT count(*)::integer INTO v_reserved_slots FROM public.social_reward_submissions WHERE campaign_id=p_campaign_id AND status IN ('pending_review','approved');
 IF v_reserved_slots>=v_campaign.max_completions THEN RAISE EXCEPTION 'All task slots for this campaign have been reserved. Please choose another campaign.' USING errcode='23514'; END IF;
 SELECT EXISTS(SELECT 1 FROM public.social_reward_submissions s WHERE s.proof_image_sha256=v_hash) INTO v_duplicate;
 SELECT EXISTS(SELECT 1 FROM public.social_reward_submissions s JOIN public.social_reward_campaigns old_campaign ON old_campaign.id=s.campaign_id
  WHERE old_campaign.platform=v_campaign.platform AND regexp_replace(regexp_replace(lower(btrim(s.member_social_handle)),'^@',''),'[[:space:]]','','g')=v_normalized_handle AND s.member_id<>p_member_id) INTO v_username_reused;
 INSERT INTO public.social_reward_submissions(campaign_id,member_id,member_social_handle,proof_note,proof_url,reward_ngn,status,proof_image_path,proof_image_sha256,proof_submitted_at,duplicate_proof,username_reused,rejection_reason)
 VALUES(p_campaign_id,p_member_id,v_handle,v_note,v_url,v_campaign.reward_per_member_ngn,'pending_review',p_proof_image_path,v_hash,clock_timestamp(),v_duplicate,v_username_reused,NULL) RETURNING id INTO v_submission_id;
 RETURN jsonb_build_object('submission_id',v_submission_id,'campaign_id',p_campaign_id,'status','pending_review','reward_ngn',v_campaign.reward_per_member_ngn,'reserved_slots',v_reserved_slots+1,'max_completions',v_campaign.max_completions,'duplicate_proof',v_duplicate,'username_reused',v_username_reused);
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'You already have an active submission for this campaign, or this proof file was already attached.' USING errcode='23505';
END;
$function$;
REVOKE ALL ON FUNCTION public.submit_social_reward_task_with_proof(uuid,uuid,text,text,text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.submit_social_reward_task_with_proof(uuid,uuid,text,text,text,text,text) TO service_role;
DROP FUNCTION IF EXISTS public.admin_review_social_reward_submission(uuid,boolean,text);
CREATE OR REPLACE FUNCTION public.admin_review_social_reward_submission(p_submission_id uuid,p_approve boolean,p_review_note text,p_rejection_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
 v_actor uuid:=auth.uid(); v_submission public.social_reward_submissions%rowtype; v_campaign public.social_reward_campaigns%rowtype;
 v_note text:=nullif(btrim(coalesce(p_review_note,'')),''); v_reason text:=nullif(btrim(coalesce(p_rejection_reason,'')),''); v_ledger_id uuid; v_updated_count integer;
BEGIN
 IF v_actor IS NULL OR NOT private.social_rewards_is_staff() THEN RAISE EXCEPTION 'Only active MY Neighbour Owner/Admin staff can review member tasks.' USING errcode='42501'; END IF;
 IF p_submission_id IS NULL OR p_approve IS NULL THEN RAISE EXCEPTION 'A task and a review decision are required.' USING errcode='22023'; END IF;
 IF v_note IS NOT NULL AND char_length(v_note)>2000 THEN RAISE EXCEPTION 'The review note must be 2,000 characters or fewer.' USING errcode='22023'; END IF;
 IF p_approve AND v_reason IS NOT NULL THEN RAISE EXCEPTION 'An approval cannot include a rejection reason.' USING errcode='22023'; END IF;
 IF NOT p_approve AND (v_reason IS NULL OR v_reason NOT IN ('Screenshot unclear','Not following target','Wrong account','Duplicate proof','Other')) THEN RAISE EXCEPTION 'Choose one of the fixed rejection reasons.' USING errcode='22023'; END IF;
 SELECT campaign_id INTO v_campaign.id FROM public.social_reward_submissions WHERE id=p_submission_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'This member task could not be found.' USING errcode='P0002'; END IF;
 SELECT * INTO v_campaign FROM public.social_reward_campaigns WHERE id=v_campaign.id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'The campaign for this member task could not be found.' USING errcode='P0002'; END IF;
 SELECT * INTO v_submission FROM public.social_reward_submissions WHERE id=p_submission_id FOR UPDATE;
 IF NOT FOUND OR v_submission.campaign_id<>v_campaign.id OR v_submission.status<>'pending_review' THEN RAISE EXCEPTION 'This member task is no longer awaiting review.' USING errcode='40001'; END IF;
 IF p_approve THEN
  IF v_campaign.status NOT IN ('active','paused') OR v_campaign.funding_status<>'funded' OR v_campaign.approved_completions>=v_campaign.max_completions OR v_submission.reward_ngn<>v_campaign.reward_per_member_ngn THEN RAISE EXCEPTION 'This campaign is no longer eligible for another reward. The task has not been approved and no reward was credited.' USING errcode='23514'; END IF;
  IF EXISTS(SELECT 1 FROM public.social_reward_ledger WHERE submission_id=v_submission.id) THEN RAISE EXCEPTION 'A reward entry already exists for this task. The task was not changed.' USING errcode='23505'; END IF;
 END IF;
 UPDATE public.social_reward_submissions SET status=CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,review_note=v_note,rejection_reason=CASE WHEN p_approve THEN NULL ELSE v_reason END,reviewed_by=v_actor,reviewed_at=clock_timestamp()
 WHERE id=v_submission.id AND status='pending_review';
 GET DIAGNOSTICS v_updated_count=ROW_COUNT;
 IF v_updated_count<>1 THEN RAISE EXCEPTION 'The task changed during review. No changes were made.' USING errcode='40001'; END IF;
 IF p_approve THEN SELECT id INTO v_ledger_id FROM public.social_reward_ledger WHERE submission_id=v_submission.id;
  IF v_ledger_id IS NULL THEN RAISE EXCEPTION 'The reward entry was not created. The task approval has been cancelled.' USING errcode='23514'; END IF;
 END IF;
 RETURN jsonb_build_object('submission_id',v_submission.id,'status',CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,'rejection_reason',CASE WHEN p_approve THEN NULL ELSE v_reason END,'reward_credited',p_approve,'ledger_id',v_ledger_id,'reward_amount_ngn',CASE WHEN p_approve THEN v_submission.reward_ngn ELSE 0 END);
END;
$function$;
REVOKE ALL ON FUNCTION public.admin_review_social_reward_submission(uuid,boolean,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.admin_review_social_reward_submission(uuid,boolean,text,text) TO authenticated;
