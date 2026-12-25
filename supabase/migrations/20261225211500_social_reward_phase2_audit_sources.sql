
create or replace function private.social_rewards_write_audit_log()
returns trigger language plpgsql security definer set search_path='pg_catalog','public','private','auth'
as $function$
declare
 v_old jsonb:=case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) else null end;
 v_new jsonb:=case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) else null end;
 v_row jsonb;v_id uuid;v_details jsonb;
begin
 v_row:=coalesce(v_new,v_old);v_id:=(v_row->>'id')::uuid;
 if tg_table_name='social_reward_campaigns' then
  v_details:=jsonb_build_object('campaign_title',v_row->'campaign_title','platform',v_row->'platform','advertiser_id',v_row->'advertiser_id','status',v_row->'status','funding_status',v_row->'funding_status','campaign_budget_ngn',v_row->'campaign_budget_ngn','platform_fee_ngn',v_row->'platform_fee_ngn','approved_completions',v_row->'approved_completions','max_completions',v_row->'max_completions');
 elsif tg_table_name='social_reward_funding_records' then
  v_details:=jsonb_build_object('campaign_id',v_row->'campaign_id','advertiser_id',v_row->'advertiser_id','amount_ngn',v_row->'amount_ngn','payment_method',v_row->'payment_method','payment_reference',v_row->'payment_reference','status',v_row->'status','reviewed_by',v_row->'reviewed_by');
 elsif tg_table_name='social_reward_submissions' then
  v_details:=jsonb_build_object('campaign_id',v_row->'campaign_id','member_id',v_row->'member_id','member_social_handle',v_row->'member_social_handle','reward_ngn',v_row->'reward_ngn','status',v_row->'status','reviewed_by',v_row->'reviewed_by');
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
