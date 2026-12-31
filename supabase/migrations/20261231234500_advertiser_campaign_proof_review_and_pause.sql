-- Advertiser-owned proof review and campaign pause/resume.
-- Existing approval triggers remain the single payment/slot/notification path.

create or replace function public.advertiser_review_social_reward_submission(
  p_submission_id uuid,
  p_approve boolean,
  p_review_note text default null,
  p_rejection_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_submission public.social_reward_submissions%rowtype;
  v_campaign public.social_reward_campaigns%rowtype;
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_rejection_reason,'')),'');
  v_note text := nullif(pg_catalog.btrim(coalesce(p_review_note,'')),'');
  v_ledger_id uuid;
  v_updated integer;
begin
  if v_actor is null then
    raise exception 'Sign in before reviewing campaign proofs.' using errcode='42501';
  end if;
  if p_submission_id is null or p_approve is null then
    raise exception 'A submission and review decision are required.' using errcode='22023';
  end if;
  if v_note is not null and pg_catalog.char_length(v_note)>2000 then
    raise exception 'The review note must be 2,000 characters or fewer.' using errcode='22023';
  end if;
  if p_approve and v_reason is not null then
    raise exception 'An approval cannot include a rejection reason.' using errcode='22023';
  end if;
  if not p_approve and (v_reason is null or pg_catalog.char_length(v_reason)<5 or pg_catalog.char_length(v_reason)>2000) then
    raise exception 'A rejection reason of 5 to 2,000 characters is required.' using errcode='22023';
  end if;

  select * into v_submission from public.social_reward_submissions where id=p_submission_id;
  if not found then raise exception 'The submitted proof could not be found.' using errcode='P0002'; end if;

  select * into v_campaign from public.social_reward_campaigns
  where id=v_submission.campaign_id for update;
  if not found or v_campaign.advertiser_id is distinct from v_actor then
    raise exception 'Only the advertiser who owns this campaign can review its proofs.' using errcode='42501';
  end if;

  select * into v_submission from public.social_reward_submissions
  where id=p_submission_id for update;
  if not found or v_submission.campaign_id is distinct from v_campaign.id
     or v_submission.status is distinct from 'pending_review' then
    raise exception 'This proof is no longer pending review.' using errcode='40001';
  end if;
  if v_submission.member_id is null or v_submission.member_id=v_actor
     or v_submission.member_id=v_campaign.advertiser_id then
    raise exception 'An advertiser cannot review or earn from their own campaign.' using errcode='42501';
  end if;

  if p_approve then
    if v_campaign.status not in ('active','paused')
       or v_campaign.funding_status is distinct from 'funded'
       or (v_campaign.expires_at is not null and v_campaign.expires_at<=pg_catalog.clock_timestamp())
       or v_campaign.approved_completions>=v_campaign.max_completions
       or v_submission.reward_ngn is distinct from v_campaign.reward_per_member_ngn then
      raise exception 'This campaign is expired, unfunded, or has no funded slots remaining.' using errcode='23514';
    end if;
    if exists(select 1 from public.social_reward_ledger l where l.submission_id=v_submission.id) then
      raise exception 'A reward has already been credited for this proof.' using errcode='23505';
    end if;
  end if;

  perform pg_catalog.set_config('app.social_rewards_audit_reason',
    case when p_approve then coalesce(v_note,'Advertiser approved proof') else v_reason end,true);

  update public.social_reward_submissions
  set status=case when p_approve then 'approved' else 'rejected' end,
      review_note=case when p_approve then v_note else v_reason end,
      rejection_reason=case when p_approve then null else v_reason end,
      reviewed_by=v_actor,reviewed_at=pg_catalog.clock_timestamp()
  where id=v_submission.id and status='pending_review';
  get diagnostics v_updated=row_count;
  if v_updated<>1 then raise exception 'The proof changed during review. Refresh and try again.' using errcode='40001'; end if;

  if p_approve then
    select l.id into v_ledger_id from public.social_reward_ledger l where l.submission_id=v_submission.id;
    if v_ledger_id is null then
      raise exception 'The approval did not create its reward ledger entry. The transaction was cancelled.' using errcode='23514';
    end if;
  end if;

  return pg_catalog.jsonb_build_object('submission_id',v_submission.id,'campaign_id',v_campaign.id,
    'status',case when p_approve then 'approved' else 'rejected' end,'reward_credited',p_approve,
    'ledger_id',v_ledger_id,'reward_amount_ngn',case when p_approve then v_submission.reward_ngn else 0 end,
    'slot_released',not p_approve);
end;
$function$;

revoke all on function public.advertiser_review_social_reward_submission(uuid,boolean,text,text) from public,anon,authenticated;
grant execute on function public.advertiser_review_social_reward_submission(uuid,boolean,text,text) to authenticated;

create or replace function public.set_social_reward_campaign_paused(
  p_campaign_id uuid,p_paused boolean,p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_campaign public.social_reward_campaigns%rowtype;
  v_reason text:=nullif(pg_catalog.btrim(coalesce(p_reason,'')),'');
begin
  if v_actor is null then raise exception 'Sign in before changing campaign status.' using errcode='42501'; end if;
  if p_campaign_id is null or p_paused is null then raise exception 'A campaign and pause/resume action are required.' using errcode='22023'; end if;
  if v_reason is not null and pg_catalog.char_length(v_reason)>1000 then raise exception 'The reason must be 1,000 characters or fewer.' using errcode='22023'; end if;

  select * into v_campaign from public.social_reward_campaigns where id=p_campaign_id for update;
  if not found or v_campaign.advertiser_id is distinct from v_actor then
    raise exception 'Only the campaign owner can pause or resume this campaign.' using errcode='42501';
  end if;

  if p_paused then
    if v_campaign.status is distinct from 'active' then raise exception 'Only an active campaign can be paused.' using errcode='23514'; end if;
    perform pg_catalog.set_config('app.social_rewards_audit_reason',coalesce(v_reason,'Advertiser paused campaign'),true);
    update public.social_reward_campaigns set status='paused',updated_at=pg_catalog.clock_timestamp()
    where id=v_campaign.id and status='active';
  else
    if v_campaign.status is distinct from 'paused' then raise exception 'Only a paused campaign can be resumed.' using errcode='23514'; end if;
    if v_campaign.funding_status is distinct from 'funded' then raise exception 'An unfunded campaign cannot be resumed.' using errcode='23514'; end if;
    if v_campaign.expires_at is not null and v_campaign.expires_at<=pg_catalog.clock_timestamp() then raise exception 'An expired campaign cannot be resumed.' using errcode='23514'; end if;
    if v_campaign.approved_completions>=v_campaign.max_completions then raise exception 'A campaign with no remaining approved slots cannot be resumed.' using errcode='23514'; end if;
    perform pg_catalog.set_config('app.social_rewards_audit_reason',coalesce(v_reason,'Advertiser resumed campaign'),true);
    update public.social_reward_campaigns set status='active',updated_at=pg_catalog.clock_timestamp()
    where id=v_campaign.id and status='paused' and funding_status='funded'
      and (expires_at is null or expires_at>pg_catalog.clock_timestamp());
  end if;
  if not found then raise exception 'The campaign status changed before this action completed.' using errcode='40001'; end if;
  return pg_catalog.jsonb_build_object('campaign_id',v_campaign.id,'status',case when p_paused then 'paused' else 'active' end,'reason',v_reason);
end;
$function$;

revoke all on function public.set_social_reward_campaign_paused(uuid,boolean,text) from public,anon,authenticated;
grant execute on function public.set_social_reward_campaign_paused(uuid,boolean,text) to authenticated;

revoke update on table public.social_reward_submissions from anon,authenticated;
revoke update on table public.social_reward_campaigns from anon,authenticated;
