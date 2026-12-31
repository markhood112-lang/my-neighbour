-- Enforce one pending/approved proof per member and campaign, while allowing
-- another attempt after rejection whenever the campaign is active and has slots.
CREATE OR REPLACE FUNCTION public.submit_social_reward_task_with_proof(
 p_member_id uuid,
 p_campaign_id uuid,
 p_member_social_handle text,
 p_proof_note text,
 p_proof_url text,
 p_proof_image_path text,
 p_proof_image_sha256 text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
 v_campaign public.social_reward_campaigns%rowtype;
 v_handle text := btrim(coalesce(p_member_social_handle,''));
 v_normalized_handle text;
 v_note text := nullif(btrim(coalesce(p_proof_note,'')),'');
 v_url text := nullif(btrim(coalesce(p_proof_url,'')),'');
 v_hash text := lower(coalesce(p_proof_image_sha256,''));
 v_submission_id uuid;
 v_reserved_slots integer;
 v_duplicate boolean;
 v_username_reused boolean;
BEGIN
 IF coalesce(auth.jwt()->>'role','') <> 'service_role' THEN
  RAISE EXCEPTION 'Submission must be verified by the proof service.' USING errcode='42501';
 END IF;
 IF p_member_id IS NULL OR p_campaign_id IS NULL OR v_handle='' OR length(v_handle) NOT BETWEEN 2 AND 80 OR p_proof_image_path IS NULL OR length(p_proof_image_path)>500 OR v_hash !~ '^[0-9a-f]{64}$' THEN
  RAISE EXCEPTION 'A valid social username and verified screenshot are required.' USING errcode='22023';
 END IF;
 IF split_part(p_proof_image_path,'/',1)<>p_member_id::text OR split_part(p_proof_image_path,'/',2)<>p_campaign_id::text OR array_length(string_to_array(p_proof_image_path,'/'),1)<>3 THEN
  RAISE EXCEPTION 'The proof image path does not belong to this member and campaign.' USING errcode='42501';
 END IF;
 IF v_note IS NOT NULL AND length(v_note)>2000 THEN
  RAISE EXCEPTION 'The optional proof note must be 2,000 characters or fewer.' USING errcode='22023';
 END IF;
 IF v_url IS NOT NULL AND (length(v_url)>2048 OR v_url !~* '^https://') THEN
  RAISE EXCEPTION 'The optional proof link must be HTTPS and 2,048 characters or fewer.' USING errcode='22023';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM public.member_profiles mp WHERE mp.user_id=p_member_id AND lower(coalesce(mp.membership_status,''))='active') THEN
  RAISE EXCEPTION 'Only active members can submit Social Rewards tasks.' USING errcode='42501';
 END IF;
 IF EXISTS(SELECT 1 FROM public.social_reward_member_bans b WHERE b.member_id=p_member_id AND b.lifted_at IS NULL) THEN
  RAISE EXCEPTION 'Your Social Rewards submissions are suspended after three confirmed unfollow warnings. Contact Admin if you believe this is an error.' USING errcode='42501';
 END IF;
 v_normalized_handle:=regexp_replace(regexp_replace(lower(v_handle),'^@',''),'[[:space:]]','','g');
 SELECT * INTO v_campaign FROM public.social_reward_campaigns WHERE id=p_campaign_id FOR UPDATE;
 IF NOT FOUND OR v_campaign.status<>'active' OR v_campaign.funding_status<>'funded' OR v_campaign.approved_completions>=v_campaign.max_completions THEN
  RAISE EXCEPTION 'This campaign is not accepting tasks right now.' USING errcode='23514';
 END IF;
 IF v_campaign.advertiser_id=p_member_id THEN
  RAISE EXCEPTION 'You cannot submit a task for your own campaign.' USING errcode='42501';
 END IF;

 -- Fast, readable rejection; the partial unique index remains the final
 -- concurrency-safe guarantee if two requests arrive at nearly the same time.
 IF EXISTS(
  SELECT 1 FROM public.social_reward_submissions s
  WHERE s.campaign_id=p_campaign_id
    AND s.member_id=p_member_id
    AND s.status IN ('pending_review','approved')
 ) THEN
  RAISE EXCEPTION 'You already submitted proof for this campaign. Check My Tasks for its status.' USING errcode='23505';
 END IF;

 PERFORM pg_advisory_xact_lock(hashtextextended('social-proof-hash:'||v_hash,0));
 PERFORM pg_advisory_xact_lock(hashtextextended('social-proof-user:'||v_campaign.platform||':'||v_normalized_handle,0));
 SELECT count(*)::integer INTO v_reserved_slots
 FROM public.social_reward_submissions
 WHERE campaign_id=p_campaign_id AND status IN ('pending_review','approved');
 IF v_reserved_slots>=v_campaign.max_completions THEN
  RAISE EXCEPTION 'All task slots for this campaign have been reserved. Please choose another campaign.' USING errcode='23514';
 END IF;

 SELECT EXISTS(SELECT 1 FROM public.social_reward_submissions s WHERE s.proof_image_sha256=v_hash) INTO v_duplicate;
 SELECT EXISTS(
  SELECT 1
  FROM public.social_reward_submissions s
  JOIN public.social_reward_campaigns old_campaign ON old_campaign.id=s.campaign_id
  WHERE old_campaign.platform=v_campaign.platform
    AND regexp_replace(regexp_replace(lower(btrim(s.member_social_handle)),'^@',''),'[[:space:]]','','g')=v_normalized_handle
    AND s.member_id<>p_member_id
 ) INTO v_username_reused;
 IF v_duplicate THEN
  UPDATE public.social_reward_submissions SET duplicate_proof=true
  WHERE proof_image_sha256=v_hash AND duplicate_proof=false;
 END IF;
 IF v_username_reused THEN
  UPDATE public.social_reward_submissions s SET username_reused=true
  FROM public.social_reward_campaigns old_campaign
  WHERE old_campaign.id=s.campaign_id
    AND old_campaign.platform=v_campaign.platform
    AND regexp_replace(regexp_replace(lower(btrim(s.member_social_handle)),'^@',''),'[[:space:]]','','g')=v_normalized_handle
    AND s.member_id<>p_member_id AND s.username_reused=false;
 END IF;

 INSERT INTO public.social_reward_submissions(
  campaign_id,member_id,member_social_handle,proof_note,proof_url,reward_ngn,status,
  proof_image_path,proof_image_sha256,proof_submitted_at,duplicate_proof,username_reused,rejection_reason
 )
 VALUES(
  p_campaign_id,p_member_id,v_handle,v_note,v_url,v_campaign.reward_per_member_ngn,'pending_review',
  p_proof_image_path,v_hash,clock_timestamp(),v_duplicate,v_username_reused,NULL
 )
 RETURNING id INTO v_submission_id;

 RETURN jsonb_build_object(
  'submission_id',v_submission_id,'campaign_id',p_campaign_id,'status','pending_review',
  'reward_ngn',v_campaign.reward_per_member_ngn,'reserved_slots',v_reserved_slots+1,
  'max_completions',v_campaign.max_completions,'duplicate_proof',v_duplicate,'username_reused',v_username_reused
 );
EXCEPTION WHEN unique_violation THEN
 RAISE EXCEPTION 'You already have an active submission for this campaign, or this proof file was already attached.' USING errcode='23505';
END;
$function$;
