create or replace function public.admin_resolve_social_reward_submission_dispute(
 p_dispute_id uuid,p_approve boolean,p_admin_note text default null
) returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid();v_dispute public.social_reward_submission_disputes%rowtype;v_review jsonb;
 v_note text:=nullif(btrim(coalesce(p_admin_note,'')),'');
begin
 if v_actor is null or not private.social_rewards_is_staff() then raise exception 'Only active MY Neighbour Owner/Admin staff can resolve disputes.' using errcode='42501';end if;
 if p_dispute_id is null or p_approve is null then raise exception 'A dispute and decision are required.' using errcode='22023';end if;
 if v_note is not null and char_length(v_note)>2000 then raise exception 'The Admin note must be 2,000 characters or fewer.' using errcode='22023';end if;
 select * into v_dispute from public.social_reward_submission_disputes where id=p_dispute_id for update;
 if not found or v_dispute.status not in ('open','under_review') then raise exception 'This dispute is no longer open.' using errcode='40001';end if;
 if p_approve then
  v_review:=public.admin_review_social_reward_submission(v_dispute.submission_id,true,v_note,null);
  update public.social_reward_submission_disputes set status='resolved',admin_note=v_note,reviewed_at=clock_timestamp(),reviewed_by=v_actor where id=v_dispute.id;
 else
  update public.social_reward_submission_disputes set status='dismissed',admin_note=v_note,reviewed_at=clock_timestamp(),reviewed_by=v_actor where id=v_dispute.id;
  perform private.social_rewards_emit_member_notification(v_dispute.member_id,'proof_rejected','Dispute reviewed by Admin',coalesce(v_note,'Admin reviewed your proof dispute and upheld the rejection.'),jsonb_build_object('submission_id',v_dispute.submission_id,'dispute_id',v_dispute.id),'proof-dispute-result:'||v_dispute.id::text);
 end if;
 insert into public.social_reward_audit_log(actor_id,table_name,record_id,action,details)
 values(v_actor,'social_reward_submission_disputes',v_dispute.id,'UPDATE',jsonb_build_object('submission_id',v_dispute.submission_id,'campaign_id',v_dispute.campaign_id,'member_id',v_dispute.member_id,'status',case when p_approve then 'resolved' else 'dismissed' end,'admin_note',v_note,'decision',case when p_approve then 'admin_override_approved' else 'admin_upheld_rejection' end));
 return jsonb_build_object('dispute_id',v_dispute.id,'submission_id',v_dispute.submission_id,'status',case when p_approve then 'resolved' else 'dismissed' end,'review',v_review);
end;
$function$;
revoke all on function public.admin_resolve_social_reward_submission_dispute(uuid,boolean,text) from public,anon;
grant execute on function public.admin_resolve_social_reward_submission_dispute(uuid,boolean,text) to authenticated;