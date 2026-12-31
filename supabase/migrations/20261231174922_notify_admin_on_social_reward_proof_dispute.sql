create or replace function public.dispute_social_reward_submission(p_submission_id uuid,p_reason text)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid();
 v_submission public.social_reward_submissions%rowtype;
 v_campaign public.social_reward_campaigns%rowtype;
 v_id uuid;
 v_admin record;
begin
 if v_actor is null then raise exception 'Sign in to dispute this rejection.' using errcode='42501';end if;
 if p_submission_id is null or nullif(btrim(coalesce(p_reason,'')),'') is null or char_length(btrim(p_reason))<5 or char_length(btrim(p_reason))>2000 then
  raise exception 'Enter a dispute reason between 5 and 2,000 characters.' using errcode='22023';
 end if;
 select * into v_submission from public.social_reward_submissions where id=p_submission_id for update;
 if not found or v_submission.member_id<>v_actor then raise exception 'You can only dispute your own proof.' using errcode='42501';end if;
 if v_submission.status<>'rejected' then raise exception 'Only a rejected proof can be disputed.' using errcode='23514';end if;
 select * into v_campaign from public.social_reward_campaigns where id=v_submission.campaign_id;
 if not found then raise exception 'The campaign could not be found.' using errcode='P0002';end if;
 insert into public.social_reward_submission_disputes(submission_id,campaign_id,member_id,reason)
 values(v_submission.id,v_submission.campaign_id,v_actor,btrim(p_reason)) returning id into v_id;
 insert into public.social_reward_audit_log(actor_id,table_name,record_id,action,details)
 values(v_actor,'social_reward_submission_disputes',v_id,'INSERT',jsonb_build_object('submission_id',v_submission.id,'campaign_id',v_submission.campaign_id,'member_id',v_actor,'advertiser_id',v_campaign.advertiser_id,'reason',btrim(p_reason),'status','open'));
 for v_admin in select mp.user_id from public.member_profiles mp where lower(coalesce(mp.role,'member')) in ('owner','admin') and lower(coalesce(mp.membership_status,''))='active'
 loop
  perform private.social_rewards_emit_member_notification(v_admin.user_id,'proof_dispute','A member disputed a rejected proof','A member has asked Admin to review a rejected Social Rewards proof.',jsonb_build_object('submission_id',v_submission.id,'campaign_id',v_submission.campaign_id,'dispute_id',v_id),'proof-dispute:'||v_id::text||':'||v_admin.user_id::text);
 end loop;
 return jsonb_build_object('dispute_id',v_id,'status','open');
exception when unique_violation then raise exception 'A dispute has already been submitted for this proof.' using errcode='23505';
end;
$function$;
revoke all on function public.dispute_social_reward_submission(uuid,text) from public,anon;
grant execute on function public.dispute_social_reward_submission(uuid,text) to authenticated;