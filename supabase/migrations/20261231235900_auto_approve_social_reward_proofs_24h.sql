-- Auto-approve funded Social Rewards proofs left pending for 24 hours.
-- Manual and automatic approvals share the same locked review/payment function.
create or replace function private.social_rewards_review_submission(
  p_submission_id uuid,p_approve boolean,p_review_note text,p_rejection_reason text,
  p_actor uuid,p_auto_approve boolean default false
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_submission public.social_reward_submissions%rowtype;
  v_campaign public.social_reward_campaigns%rowtype;
  v_reason text:=nullif(pg_catalog.btrim(coalesce(p_rejection_reason,'')),'');
  v_note text:=nullif(pg_catalog.btrim(coalesce(p_review_note,'')),'');
  v_ledger_id uuid; v_updated integer; v_funded_limit integer; v_submitted_at timestamptz;
begin
  if p_submission_id is null or p_approve is null then raise exception 'A submission and review decision are required.' using errcode='22023'; end if;
  if p_auto_approve and not p_approve then raise exception 'Automatic review can only approve a proof.' using errcode='22023'; end if;
  if not p_auto_approve and p_actor is null then raise exception 'Sign in before reviewing campaign proofs.' using errcode='42501'; end if;
  if v_note is not null and pg_catalog.char_length(v_note)>2000 then raise exception 'The review note must be 2,000 characters or fewer.' using errcode='22023'; end if;
  if p_approve and v_reason is not null then raise exception 'An approval cannot include a rejection reason.' using errcode='22023'; end if;
  if not p_approve and (v_reason is null or pg_catalog.char_length(v_reason)<5 or pg_catalog.char_length(v_reason)>2000) then raise exception 'A rejection reason of 5 to 2,000 characters is required.' using errcode='22023'; end if;

  select * into v_submission from public.social_reward_submissions where id=p_submission_id;
  if not found then raise exception 'The submitted proof could not be found.' using errcode='P0002'; end if;

  -- Always lock campaign before submission, for both manual and scheduled reviews.
  select * into v_campaign from public.social_reward_campaigns where id=v_submission.campaign_id for update;
  if not found then raise exception 'The campaign for this proof could not be found.' using errcode='P0002'; end if;
  if not p_auto_approve and v_campaign.advertiser_id is distinct from p_actor then
    raise exception 'Only the advertiser who owns this campaign can review its proofs.' using errcode='42501';
  end if;

  select * into v_submission from public.social_reward_submissions where id=p_submission_id for update;
  if not found or v_submission.campaign_id is distinct from v_campaign.id or v_submission.status is distinct from 'pending_review' then
    raise exception 'This proof is no longer pending review.' using errcode='40001';
  end if;
  if v_submission.member_id is null or v_submission.member_id=v_campaign.advertiser_id
     or (not p_auto_approve and v_submission.member_id=p_actor) then
    raise exception 'An advertiser cannot review or earn from their own campaign.' using errcode='42501';
  end if;

  v_submitted_at:=coalesce(v_submission.proof_submitted_at,v_submission.created_at);
  if p_auto_approve and (v_submitted_at is null or v_submitted_at>pg_catalog.clock_timestamp()-interval '24 hours') then
    raise exception 'This proof has not been pending for 24 hours.' using errcode='23514';
  end if;

  if p_approve then
    if v_campaign.max_completions is null or v_campaign.max_completions<1
       or v_campaign.reward_per_member_ngn is null or v_campaign.reward_per_member_ngn<=0 then
      raise exception 'This campaign has invalid reward limits.' using errcode='23514';
    end if;
    v_funded_limit:=floor(v_campaign.campaign_budget_ngn/
      (v_campaign.reward_per_member_ngn+(coalesce(v_campaign.platform_fee_ngn,0)/nullif(v_campaign.max_completions,0))))::integer;
    if v_campaign.status not in ('active','paused')
       or v_campaign.funding_status is distinct from 'funded'
       or (v_campaign.expires_at is not null and v_campaign.expires_at<=pg_catalog.clock_timestamp())
       or v_campaign.approved_completions>=least(v_campaign.max_completions,coalesce(v_funded_limit,0))
       or v_submission.reward_ngn is distinct from v_campaign.reward_per_member_ngn then
      raise exception 'This campaign is expired, unfunded, or has no remaining funded reward slots.' using errcode='23514';
    end if;
    if exists(select 1 from public.social_reward_ledger l where l.submission_id=v_submission.id) then
      raise exception 'A reward has already been credited for this proof.' using errcode='23505';
    end if;
  end if;

  perform pg_catalog.set_config('app.social_rewards_audit_reason',
    case when p_auto_approve then 'Auto-approved after 24 hours'
         when p_approve then coalesce(v_note,'Advertiser approved proof') else v_reason end,true);

  update public.social_reward_submissions
  set status=case when p_approve then 'approved' else 'rejected' end,
      review_note=case when p_approve then v_note else v_reason end,
      rejection_reason=case when p_approve then null else 'Other' end,
      reviewed_by=case when p_auto_approve then null else p_actor end,
      reviewed_at=pg_catalog.clock_timestamp()
  where id=v_submission.id and status='pending_review';
  get diagnostics v_updated=row_count;
  if v_updated<>1 then raise exception 'The proof changed during review. Refresh and try again.' using errcode='40001'; end if;

  if p_approve then
    -- Existing approval trigger remains the sole worker-payment/slot-credit path.
    select l.id into v_ledger_id from public.social_reward_ledger l where l.submission_id=v_submission.id;
    if v_ledger_id is null then raise exception 'The approval did not create its reward ledger entry. The transaction was cancelled.' using errcode='23514'; end if;
  end if;

  if p_auto_approve then
    perform private.social_rewards_emit_member_notification(
      v_campaign.advertiser_id,'proof_auto_approved','Proof auto-approved after 24 hours',
      'A pending proof on '||coalesce(nullif(pg_catalog.btrim(v_campaign.campaign_title),''),v_campaign.platform||' campaign')||
        ' was automatically approved after 24 hours.',
      pg_catalog.jsonb_build_object('source','social_rewards','submission_id',v_submission.id,
        'campaign_id',v_campaign.id,'destination','my-campaigns','auto_approved',true),
      'social-proof-auto-advertiser:'||v_submission.id::text
    );
  end if;

  return pg_catalog.jsonb_build_object('submission_id',v_submission.id,'campaign_id',v_campaign.id,
    'status',case when p_approve then 'approved' else 'rejected' end,'reward_credited',p_approve,
    'ledger_id',v_ledger_id,'reward_amount_ngn',case when p_approve then v_submission.reward_ngn else 0 end,
    'slot_released',not p_approve,'auto_approved',p_auto_approve);
end;
$function$;
revoke all on function private.social_rewards_review_submission(uuid,boolean,text,text,uuid,boolean) from public,anon,authenticated;

create or replace function public.advertiser_review_social_reward_submission(
  p_submission_id uuid,p_approve boolean,p_review_note text default null,p_rejection_reason text default null
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare v_actor uuid:=auth.uid();
begin
  if v_actor is null then raise exception 'Sign in before reviewing campaign proofs.' using errcode='42501'; end if;
  return private.social_rewards_review_submission(p_submission_id,p_approve,p_review_note,p_rejection_reason,v_actor,false);
end;
$function$;
revoke all on function public.advertiser_review_social_reward_submission(uuid,boolean,text,text) from public,anon,authenticated;
grant execute on function public.advertiser_review_social_reward_submission(uuid,boolean,text,text) to authenticated;

create or replace function private.social_rewards_notify_submission_status()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_type text; v_title text; v_body text; v_key text;
  v_auto boolean:=current_setting('app.social_rewards_audit_reason',true)='Auto-approved after 24 hours';
begin
  if new.status is not distinct from old.status then return new; end if;
  if new.status='approved' then
    v_type:='proof_approved';
    if v_auto then
      v_title:='Proof auto-approved';
      v_body:='Proof auto-approved, ₦'||pg_catalog.to_char(new.reward_ngn,'FM999,999,990.00')||' added to your wallet';
    else
      v_title:='Proof approved 🎉';
      v_body:='₦'||pg_catalog.to_char(new.reward_ngn,'FM999,999,990.00')||' added to your wallet';
    end if;
  elsif new.status='rejected' then
    v_type:='proof_rejected'; v_title:='Proof rejected';
    v_body:=coalesce(nullif(pg_catalog.btrim(new.review_note),''),nullif(pg_catalog.btrim(new.rejection_reason),''),'Your proof was not approved.');
  else return new;
  end if;
  v_key:='social-proof:'||new.id::text||':'||new.status;
  begin
    perform private.social_rewards_emit_member_notification(new.member_id,v_type,v_title,v_body,
      pg_catalog.jsonb_build_object('source','social_rewards','submission_id',new.id,'campaign_id',new.campaign_id,
        'destination','my-campaigns','auto_approved',v_auto),v_key);
  exception when others then
    raise warning 'Social Rewards proof notification failed for submission %: %',new.id,sqlerrm;
  end;
  return new;
end;
$function$;

alter table private.member_notifications drop constraint if exists member_notifications_notification_type_check;
alter table private.member_notifications add constraint member_notifications_notification_type_check
check (notification_type=any(array[
  'like','comment','reply','follow','announcement','marketplace','job','chat','account','system','community','safety',
  'proof_approved','proof_rejected','withdrawal_paid','withdrawal_rejected','referral_bonus','advertiser_new_proof',
  'campaign_available','proof_dispute','deposit_submitted','deposit_confirmed','deposit_rejected','withdrawal_requested',
  'referral_signup','proof_auto_approved'
]::text[]));

create or replace function private.social_rewards_auto_approve_due_submissions()
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare v_submission_id uuid; v_approved integer:=0; v_skipped integer:=0; v_error text;
begin
  for v_submission_id in
    select s.id from public.social_reward_submissions s
    where s.status='pending_review'
      and coalesce(s.proof_submitted_at,s.created_at)<=pg_catalog.clock_timestamp()-interval '24 hours'
    order by coalesce(s.proof_submitted_at,s.created_at),s.id
    limit 200
  loop
    begin
      perform private.social_rewards_review_submission(v_submission_id,true,null,null,null,true);
      v_approved:=v_approved+1;
    exception when others then
      v_skipped:=v_skipped+1; v_error:=sqlerrm;
      raise warning 'Social Rewards auto-approval skipped submission %: %',v_submission_id,v_error;
    end;
  end loop;
  return pg_catalog.jsonb_build_object('approved',v_approved,'skipped',v_skipped);
end;
$function$;
revoke all on function private.social_rewards_auto_approve_due_submissions() from public,anon,authenticated;

select cron.schedule('my-neighbour-auto-approve-social-proofs','0 * * * *',
  'select private.social_rewards_auto_approve_due_submissions();');
