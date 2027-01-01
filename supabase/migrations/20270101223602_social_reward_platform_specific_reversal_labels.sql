CREATE OR REPLACE FUNCTION public.submit_social_reward_unfollow_report(p_submission_id uuid,p_reason text,p_evidence_path text,p_evidence_sha256 text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_actor uuid:=auth.uid(); s public.social_reward_submissions%rowtype; c public.social_reward_campaigns%rowtype; v_id uuid; v_action text; v_action_label text;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Sign in first.' USING errcode='42501'; END IF;
 IF p_reason IS NULL OR length(btrim(p_reason))<5 OR length(p_reason)>1000 OR p_evidence_path IS NULL OR p_evidence_sha256 !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'Reason and verified evidence screenshot are required.' USING errcode='22023'; END IF;
 SELECT * INTO s FROM public.social_reward_submissions WHERE id=p_submission_id FOR SHARE;
 IF NOT FOUND OR s.status<>'approved' OR s.member_id=v_actor OR s.reviewed_at IS NULL OR s.reviewed_at<clock_timestamp()-interval '7 days' THEN RAISE EXCEPTION 'Only the campaign advertiser can report an approved task within seven days.' USING errcode='42501'; END IF;
 SELECT * INTO c FROM public.social_reward_campaigns WHERE id=s.campaign_id;
 IF c.advertiser_id<>v_actor THEN RAISE EXCEPTION 'Only the advertiser who owns this campaign can report this task.' USING errcode='42501'; END IF;
 IF EXISTS(SELECT 1 FROM public.social_reward_unfollow_reports WHERE submission_id=s.id AND status='confirmed') THEN RAISE EXCEPTION 'This task already has a confirmed action-reversal report.' USING errcode='23514'; END IF;
 v_action:=coalesce(c.action_type,'follow');
 v_action_label:=CASE
  WHEN v_action='like' THEN 'unlike'
  WHEN v_action='comment' THEN 'deleted comment'
  WHEN c.platform='youtube' THEN 'unsubscribe'
  WHEN c.platform='whatsapp_channel' THEN 'unfollow channel'
  ELSE 'unfollow'
 END;
 INSERT INTO public.social_reward_unfollow_reports(submission_id,campaign_id,advertiser_id,earner_id,reason,evidence_path,evidence_sha256)
 VALUES(s.id,c.id,v_actor,s.member_id,btrim(p_reason),p_evidence_path,lower(p_evidence_sha256)) RETURNING id INTO v_id;
 INSERT INTO public.social_reward_member_notifications(member_id,notification_type,message,report_id)
 VALUES(s.member_id,'unfollow_report','An advertiser reported that the required action ('||v_action_label||') was undone or removed. Admin is reviewing the evidence; no reward penalty has been applied.',v_id);
 RETURN jsonb_build_object('report_id',v_id,'status','open','action_type',v_action);
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'A report is already open or this evidence screenshot was already used.' USING errcode='23505';
END $$;