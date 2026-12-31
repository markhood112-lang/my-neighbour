-- Applied to Supabase project dckotrwpcxeckldklrbf as migration 20261231174145.
-- Advertiser-owned proof review, idempotent credit through existing submission triggers,
-- pause/resume controls, rejection disputes, and richer audit details.

alter table public.social_reward_campaigns add column if not exists expires_at timestamptz;

create table if not exists public.social_reward_submission_disputes (
 id uuid primary key default gen_random_uuid(),
 submission_id uuid not null unique references public.social_reward_submissions(id) on delete restrict,
 campaign_id uuid not null references public.social_reward_campaigns(id) on delete restrict,
 member_id uuid not null references auth.users(id) on delete restrict,
 reason text not null check(char_length(btrim(reason)) between 5 and 2000),
 status text not null default 'open' check(status in ('open','under_review','resolved','dismissed')),
 admin_note text,
 created_at timestamptz not null default clock_timestamp(),
 reviewed_at timestamptz,
 reviewed_by uuid references auth.users(id)
);
alter table public.social_reward_submission_disputes enable row level security;
revoke all on public.social_reward_submission_disputes from anon,authenticated;
grant select on public.social_reward_submission_disputes to authenticated;
drop policy if exists "Members and staff can view submission disputes" on public.social_reward_submission_disputes;
create policy "Members and staff can view submission disputes" on public.social_reward_submission_disputes
 for select to authenticated using(member_id=(select auth.uid()) or (select private.social_rewards_is_staff()));

alter table private.member_notifications drop constraint if exists member_notifications_notification_type_check;
alter table private.member_notifications add constraint member_notifications_notification_type_check
 check(notification_type=any(array['like','comment','reply','follow','announcement','marketplace','job','chat','account','system','community','safety','proof_approved','proof_rejected','withdrawal_paid','withdrawal_rejected','referral_bonus','advertiser_new_proof','campaign_available','proof_dispute']));

create or replace function private.social_rewards_write_audit_log()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare
 v_old jsonb:=case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) else null end;
 v_new jsonb:=case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) else null end;
 v_row jsonb;v_id uuid;v_details jsonb;v_reason text:=nullif(current_setting('app.social_rewards_audit_reason',true),'');
begin
 v_row:=coalesce(v_new,v_old);v_id:=(v_row->>'id')::uuid;
 if tg_table_name='social_reward_campaigns' then
  v_details:=jsonb_build_object('campaign_title',v_row->'campaign_title','platform',v_row->'platform','advertiser_id',v_row->'advertiser_id','status',v_row->'status','funding_status',v_row->'funding_status','campaign_budget_ngn',v_row->'campaign_budget_ngn','platform_fee_ngn',v_row->'platform_fee_ngn','approved_completions',v_row->'approved_completions','max_completions',v_row->'max_completions','expires_at',v_row->'expires_at','audit_reason',v_reason);
 elsif tg_table_name='social_reward_funding_records' then
  v_details:=jsonb_build_object('campaign_id',v_row->'campaign_id','advertiser_id',v_row->'advertiser_id','amount_ngn',v_row->'amount_ngn','payment_method',v_row->'payment_method','payment_reference',v_row->'payment_reference','status',v_row->'status','reviewed_by',v_row->'reviewed_by');
 elsif tg_table_name='social_reward_submissions' then
  v_details:=jsonb_build_object('campaign_id',v_row->'campaign_id','member_id',v_row->'member_id','member_social_handle',v_row->'member_social_handle','reward_ngn',v_row->'reward_ngn','status',v_row->'status','reviewed_by',v_row->'reviewed_by','reviewed_at',v_row->'reviewed_at','rejection_reason',v_row->'rejection_reason','review_note',v_row->'review_note','audit_reason',v_reason);
 elsif tg_table_name='social_reward_ledger' then
  v_details:=jsonb_build_object('campaign_id',v_row->'campaign_id','submission_id',v_row->'submission_id','member_id',v_row->'member_id','amount_ngn',v_row->'amount_ngn','entry_status',v_row->'entry_status','payout_reference',v_row->'payout_reference','paid_by',v_row->'paid_by');
 elsif tg_table_name='social_reward_refund_records' then
  v_details:=jsonb_build_object('campaign_id',v_row->'campaign_id','funding_record_id',v_row->'funding_record_id','advertiser_id',v_row->'advertiser_id','funded_amount_ngn',v_row->'funded_amount_ngn','member_rewards_paid_ngn',v_row->'member_rewards_paid_ngn','refund_amount_ngn',v_row->'refund_amount_ngn','status',v_row->'status','refund_reference',v_row->'refund_reference','approved_by',v_row->'approved_by','paid_by',v_row->'paid_by');
 elsif tg_table_name='social_reward_manual_payouts' then
  v_details:=jsonb_build_object('member_id',v_row->'member_id','admin_id',v_row->'admin_id','amount_ngn',v_row->'amount_ngn','bank_name',v_row->'bank_name','account_name',v_row->'account_name','payout_reference',v_row->'payout_reference');
 elsif tg_table_name='social_reward_withdrawal_allocations' then
  v_details:=jsonb_build_object('source_type',v_row->'source_type','withdrawal_id',v_row->'withdrawal_id','manual_payout_id',v_row->'manual_payout_id','reward_entry_id',v_row->'reward_entry_id','member_id',v_row->'member_id','allocated_amount_ngn',v_row->'allocated_amount_ngn','allocation_status',v_row->'allocation_status');
 elsif tg_table_name='social_reward_member_debts' then
  v_details:=jsonb_build_object('member_id',v_row->'member_id','source_submission_id',v_row->'source_submission_id','reward_entry_id',v_row->'reward_entry_id','debt_amount_ngn',v_row->'debt_amount_ngn');
 elsif tg_table_name='social_reward_debt_offsets' then
  v_details:=jsonb_build_object('debt_id',v_row->'debt_id','reward_entry_id',v_row->'reward_entry_id','member_id',v_row->'member_id','amount_ngn',v_row->'amount_ngn');
 elsif tg_table_name='social_reward_adjustment_entries' then
  v_details:=jsonb_build_object('submission_id',v_row->'submission_id','member_id',v_row->'member_id','adjustment_type',v_row->'adjustment_type','amount_ngn',v_row->'amount_ngn','original_amount_ngn',v_row->'original_amount_ngn','debt_created_ngn',v_row->'debt_created_ngn');
 elsif tg_table_name='social_reward_unfollow_reports' then
  v_details:=jsonb_build_object('submission_id',v_row->'submission_id','campaign_id',v_row->'campaign_id','advertiser_id',v_row->'advertiser_id','earner_id',v_row->'earner_id','status',v_row->'status','admin_id',v_row->'admin_id');
 elsif tg_table_name='social_reward_member_warnings' then
  v_details:=jsonb_build_object('member_id',v_row->'member_id','report_id',v_row->'report_id','warning_number',v_row->'warning_number');
 elsif tg_table_name='social_reward_member_notifications' then
  v_details:=jsonb_build_object('member_id',v_row->'member_id','notification_type',v_row->'notification_type','report_id',v_row->'report_id');
 else raise exception 'Unsupported Social Rewards audit source: %',tg_table_name;
 end if;
 insert into public.social_reward_audit_log(actor_id,table_name,record_id,action,details) values(auth.uid(),tg_table_name,v_id,tg_op,v_details);
 if tg_op='DELETE' then return old;end if;return new;
end;
$function$;

create or replace function public.advertiser_review_social_reward_submission(p_submission_id uuid,p_approve boolean,p_review_note text default null,p_rejection_reason text default null)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid();v_submission public.social_reward_submissions%rowtype;v_campaign public.social_reward_campaigns%rowtype;
 v_note text:=nullif(btrim(coalesce(p_review_note,'')),'');v_reason text:=nullif(btrim(coalesce(p_rejection_reason,'')),'');
 v_ledger_id uuid;v_updated_count integer;v_funded_limit integer;
begin
 if v_actor is null then raise exception 'Sign in to review this campaign proof.' using errcode='42501';end if;
 if p_submission_id is null or p_approve is null then raise exception 'A task and review decision are required.' using errcode='22023';end if;
 if v_note is not null and char_length(v_note)>2000 then raise exception 'The review note is too long.' using errcode='22023';end if;
 if p_approve and v_reason is not null then raise exception 'An approval cannot include a rejection reason.' using errcode='22023';end if;
 if not p_approve and (v_reason is null or char_length(v_reason)<5 or char_length(v_reason)>1000) then raise exception 'Enter a rejection reason between 5 and 1,000 characters.' using errcode='22023';end if;
 select * into v_submission from public.social_reward_submissions where id=p_submission_id;
 if not found then raise exception 'This proof could not be found.' using errcode='P0002';end if;
 select * into v_campaign from public.social_reward_campaigns where id=v_submission.campaign_id for update;
 if not found or v_campaign.advertiser_id<>v_actor then raise exception 'Only the advertiser who owns this campaign can review its proofs.' using errcode='42501';end if;
 select * into v_submission from public.social_reward_submissions where id=p_submission_id for update;
 if not found or v_submission.campaign_id<>v_campaign.id or v_submission.status<>'pending_review' then raise exception 'This proof is no longer pending review.' using errcode='40001';end if;
 if v_submission.member_id=v_actor or v_submission.member_id=v_campaign.advertiser_id then raise exception 'An advertiser cannot approve or reject their own proof.' using errcode='42501';end if;
 if p_approve then
  v_funded_limit:=floor(v_campaign.campaign_budget_ngn/(v_campaign.reward_per_member_ngn+(v_campaign.platform_fee_ngn/nullif(v_campaign.max_completions,0))))::integer;
  if v_campaign.status not in ('active','paused') or v_campaign.funding_status<>'funded' or (v_campaign.expires_at is not null and v_campaign.expires_at<=clock_timestamp()) or v_campaign.approved_completions>=least(v_campaign.max_completions,coalesce(v_funded_limit,0)) or v_submission.reward_ngn<>v_campaign.reward_per_member_ngn then raise exception 'This campaign is expired, paused/unfunded, or has no remaining funded reward slots.' using errcode='23514';end if;
  if exists(select 1 from public.social_reward_ledger where submission_id=v_submission.id) then raise exception 'A reward has already been credited for this proof.' using errcode='23505';end if;
 end if;
 perform pg_catalog.set_config('app.social_rewards_audit_reason',case when p_approve then coalesce(v_note,'Advertiser approved proof') else v_reason end,true);
 update public.social_reward_submissions set status=case when p_approve then 'approved' else 'rejected' end,review_note=case when p_approve then v_note else v_reason end,rejection_reason=case when p_approve then null else 'Other' end,reviewed_by=v_actor,reviewed_at=clock_timestamp()
 where id=v_submission.id and status='pending_review';
 get diagnostics v_updated_count=row_count;if v_updated_count<>1 then raise exception 'The proof changed during review. Refresh and try again.' using errcode='40001';end if;
 if p_approve then select id into v_ledger_id from public.social_reward_ledger where submission_id=v_submission.id;if v_ledger_id is null then raise exception 'The reward ledger entry was not created; approval was cancelled.' using errcode='23514';end if;end if;
 return jsonb_build_object('submission_id',v_submission.id,'campaign_id',v_campaign.id,'status',case when p_approve then 'approved' else 'rejected' end,'rejection_reason',case when p_approve then null else v_reason end,'reward_credited',p_approve,'ledger_id',v_ledger_id,'reward_amount_ngn',case when p_approve then v_submission.reward_ngn else 0 end);
end;
$function$;
revoke all on function public.advertiser_review_social_reward_submission(uuid,boolean,text,text) from public,anon;
grant execute on function public.advertiser_review_social_reward_submission(uuid,boolean,text,text) to authenticated;

create or replace function public.admin_review_social_reward_submission(p_submission_id uuid,p_approve boolean,p_review_note text,p_rejection_reason text)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid();v_submission public.social_reward_submissions%rowtype;v_campaign public.social_reward_campaigns%rowtype;
 v_note text:=nullif(btrim(coalesce(p_review_note,'')),'');v_reason text:=nullif(btrim(coalesce(p_rejection_reason,'')),'');
 v_ledger_id uuid;v_updated_count integer;v_funded_limit integer;
begin
 if v_actor is null or not private.social_rewards_is_staff() then raise exception 'Only active MY Neighbour Owner/Admin staff can review member tasks.' using errcode='42501';end if;
 if p_submission_id is null or p_approve is null then raise exception 'A task and review decision are required.' using errcode='22023';end if;
 if v_note is not null and char_length(v_note)>2000 then raise exception 'The review note must be 2,000 characters or fewer.' using errcode='22023';end if;
 if p_approve and v_reason is not null then raise exception 'An approval cannot include a rejection reason.' using errcode='22023';end if;
 if not p_approve and (v_reason is null or v_reason not in ('Screenshot unclear','Not following target','Wrong account','Duplicate proof','Other')) then raise exception 'Choose one of the fixed rejection reasons.' using errcode='22023';end if;
 select * into v_submission from public.social_reward_submissions where id=p_submission_id;
 if not found then raise exception 'This member task could not be found.' using errcode='P0002';end if;
 select * into v_campaign from public.social_reward_campaigns where id=v_submission.campaign_id for update;
 if not found then raise exception 'The campaign for this member task could not be found.' using errcode='P0002';end if;
 select * into v_submission from public.social_reward_submissions where id=p_submission_id for update;
 if not found or v_submission.campaign_id<>v_campaign.id or (v_submission.status<>'pending_review' and not (p_approve and v_submission.status='rejected')) then raise exception 'This member task is no longer eligible for this review action.' using errcode='40001';end if;
 if v_submission.member_id=v_campaign.advertiser_id then raise exception 'A member cannot earn from their own campaign.' using errcode='42501';end if;
 if p_approve then
  v_funded_limit:=floor(v_campaign.campaign_budget_ngn/(v_campaign.reward_per_member_ngn+(v_campaign.platform_fee_ngn/nullif(v_campaign.max_completions,0))))::integer;
  if v_campaign.status not in ('active','paused') or v_campaign.funding_status<>'funded' or (v_campaign.expires_at is not null and v_campaign.expires_at<=clock_timestamp()) or v_campaign.approved_completions>=least(v_campaign.max_completions,coalesce(v_funded_limit,0)) or v_submission.reward_ngn<>v_campaign.reward_per_member_ngn then raise exception 'This campaign has reached its funded limit or is no longer eligible for another reward.' using errcode='23514';end if;
  if exists(select 1 from public.social_reward_ledger where submission_id=v_submission.id) then raise exception 'A reward entry already exists for this task.' using errcode='23505';end if;
 end if;
 perform pg_catalog.set_config('app.social_rewards_audit_reason',case when p_approve then coalesce(v_note,'Admin override approved proof') else coalesce(v_note,v_reason) end,true);
 update public.social_reward_submissions set status=case when p_approve then 'approved' else 'rejected' end,review_note=v_note,rejection_reason=case when p_approve then null else v_reason end,reviewed_by=v_actor,reviewed_at=clock_timestamp()
 where id=v_submission.id and (status='pending_review' or (p_approve and status='rejected'));
 get diagnostics v_updated_count=row_count;if v_updated_count<>1 then raise exception 'The task changed during review. No changes were made.' using errcode='40001';end if;
 if p_approve then select id into v_ledger_id from public.social_reward_ledger where submission_id=v_submission.id;if v_ledger_id is null then raise exception 'The reward entry was not created. The approval has been cancelled.' using errcode='23514';end if;end if;
 return jsonb_build_object('submission_id',v_submission.id,'status',case when p_approve then 'approved' else 'rejected' end,'rejection_reason',case when p_approve then null else v_reason end,'reward_credited',p_approve,'ledger_id',v_ledger_id,'reward_amount_ngn',case when p_approve then v_submission.reward_ngn else 0 end,'admin_override',v_submission.status='rejected' and p_approve);
end;
$function$;
revoke all on function public.admin_review_social_reward_submission(uuid,boolean,text,text) from public,anon;
grant execute on function public.admin_review_social_reward_submission(uuid,boolean,text,text) to authenticated;

create or replace function public.set_social_reward_campaign_paused(p_campaign_id uuid,p_paused boolean,p_reason text default null)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid();v_campaign public.social_reward_campaigns%rowtype;v_reason text:=nullif(btrim(coalesce(p_reason,'')),'');
begin
 if v_actor is null then raise exception 'Sign in to manage this campaign.' using errcode='42501';end if;
 if p_campaign_id is null or p_paused is null then raise exception 'A campaign and pause/resume action are required.' using errcode='22023';end if;
 if v_reason is not null and char_length(v_reason)>1000 then raise exception 'Reason must be 1,000 characters or fewer.' using errcode='22023';end if;
 select * into v_campaign from public.social_reward_campaigns where id=p_campaign_id for update;
 if not found or v_campaign.advertiser_id<>v_actor then raise exception 'Only the campaign owner can pause or resume this campaign.' using errcode='42501';end if;
 if v_campaign.status not in ('active','paused') then raise exception 'Only active or paused campaigns can be changed.' using errcode='23514';end if;
 if v_campaign.funding_status<>'funded' then raise exception 'An unfunded campaign cannot be resumed.' using errcode='23514';end if;
 if not p_paused and v_campaign.expires_at is not null and v_campaign.expires_at<=clock_timestamp() then raise exception 'This campaign has expired and cannot be resumed.' using errcode='23514';end if;
 if p_paused and v_campaign.status='paused' then return jsonb_build_object('campaign_id',v_campaign.id,'status','paused','changed',false);end if;
 if not p_paused and v_campaign.status='active' then return jsonb_build_object('campaign_id',v_campaign.id,'status','active','changed',false);end if;
 perform pg_catalog.set_config('app.social_rewards_audit_reason',coalesce(v_reason,case when p_paused then 'Paused by advertiser' else 'Resumed by advertiser' end),true);
 update public.social_reward_campaigns set status=case when p_paused then 'paused' else 'active' end,updated_at=clock_timestamp() where id=v_campaign.id;
 return jsonb_build_object('campaign_id',v_campaign.id,'status',case when p_paused then 'paused' else 'active' end,'changed',true);
end;
$function$;
revoke all on function public.set_social_reward_campaign_paused(uuid,boolean,text) from public,anon;
grant execute on function public.set_social_reward_campaign_paused(uuid,boolean,text) to authenticated;

create or replace function public.dispute_social_reward_submission(p_submission_id uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid();v_submission public.social_reward_submissions%rowtype;v_dispute_id uuid;v_admin record;
begin
 if v_actor is null then raise exception 'Sign in to dispute a rejected proof.' using errcode='42501';end if;
 if p_submission_id is null or nullif(btrim(coalesce(p_reason,'')),'') is null or char_length(btrim(p_reason)) not between 5 and 2000 then raise exception 'Explain your dispute in 5 to 2,000 characters.' using errcode='22023';end if;
 select * into v_submission from public.social_reward_submissions where id=p_submission_id for update;
 if not found or v_submission.member_id<>v_actor or v_submission.status<>'rejected' then raise exception 'Only the earner can dispute their rejected proof.' using errcode='42501';end if;
 insert into public.social_reward_submission_disputes(submission_id,campaign_id,member_id,reason) values(v_submission.id,v_submission.campaign_id,v_actor,btrim(p_reason)) returning id into v_dispute_id;
 for v_admin in select mp.user_id from public.member_profiles mp where lower(coalesce(mp.role,'member')) in ('owner','admin') and lower(coalesce(mp.membership_status,''))='active'
 loop
  perform private.social_rewards_emit_member_notification(v_admin.user_id,'proof_dispute','A member disputed a rejected proof','A member has asked Admin to review a rejected Social Rewards proof.',jsonb_build_object('submission_id',v_submission.id,'campaign_id',v_submission.campaign_id,'dispute_id',v_dispute_id),'proof-dispute:'||v_dispute_id::text||':'||v_admin.user_id::text);
 end loop;
 return jsonb_build_object('dispute_id',v_dispute_id,'submission_id',v_submission.id,'status','open');
exception when unique_violation then raise exception 'A dispute has already been submitted for this proof.' using errcode='23505';
end;
$function$;
revoke all on function public.dispute_social_reward_submission(uuid,text) from public,anon;
grant execute on function public.dispute_social_reward_submission(uuid,text) to authenticated;
