-- Keep the Social Rewards campaign row as the first lock for both task
-- submission and task review. This matches submit_social_reward_task()
-- and owner_cancel_social_reward_campaign(), preventing lock-order inversion.
create or replace function public.admin_review_social_reward_submission(
  p_submission_id uuid,
  p_approve boolean,
  p_review_note text
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_submission public.social_reward_submissions%rowtype;
  v_campaign public.social_reward_campaigns%rowtype;
  v_note text := nullif(btrim(coalesce(p_review_note, '')), '');
  v_ledger_id uuid;
  v_updated_count integer;
begin
  if v_actor is null or not private.social_rewards_is_staff() then
    raise exception 'Only active MY Neighbour Owner/Admin staff can review member tasks.'
      using errcode = '42501';
  end if;
  if p_submission_id is null or p_approve is null then
    raise exception 'A task and a review decision are required.'
      using errcode = '22023';
  end if;
  if v_note is not null and char_length(v_note) > 2000 then
    raise exception 'The review note must be 2,000 characters or fewer.'
      using errcode = '22023';
  end if;

  -- Resolve the campaign, then always lock campaign before submission.
  select campaign_id into v_campaign.id
    from public.social_reward_submissions
   where id = p_submission_id;
  if not found then
    raise exception 'This member task could not be found.' using errcode = 'P0002';
  end if;

  select * into v_campaign
    from public.social_reward_campaigns
   where id = v_campaign.id
   for update;
  if not found then
    raise exception 'The campaign for this member task could not be found.' using errcode = 'P0002';
  end if;

  select * into v_submission
    from public.social_reward_submissions
   where id = p_submission_id
   for update;
  if not found
     or v_submission.campaign_id <> v_campaign.id
     or v_submission.status <> 'pending_review' then
    raise exception 'This member task is no longer awaiting review.' using errcode = '40001';
  end if;

  if p_approve then
    if v_campaign.status not in ('active','paused')
       or v_campaign.funding_status <> 'funded'
       or v_campaign.approved_completions >= v_campaign.max_completions
       or v_submission.reward_ngn <> v_campaign.reward_per_member_ngn then
      raise exception 'This campaign is no longer eligible for another reward. The task has not been approved and no reward was credited.'
        using errcode = '23514';
    end if;
    if exists (select 1 from public.social_reward_ledger where submission_id = v_submission.id) then
      raise exception 'A reward entry already exists for this task. The task was not changed.'
        using errcode = '23505';
    end if;
  end if;

  update public.social_reward_submissions
     set status = case when p_approve then 'approved' else 'rejected' end,
         review_note = v_note,
         reviewed_by = v_actor,
         reviewed_at = clock_timestamp()
   where id = v_submission.id and status = 'pending_review';
  get diagnostics v_updated_count = row_count;
  if v_updated_count <> 1 then
    raise exception 'The task changed during review. No changes were made.' using errcode = '40001';
  end if;

  if p_approve then
    select id into v_ledger_id
      from public.social_reward_ledger
     where submission_id = v_submission.id;
    if v_ledger_id is null then
      raise exception 'The reward entry was not created. The task approval has been cancelled.'
        using errcode = '23514';
    end if;
  end if;

  return jsonb_build_object(
    'submission_id', v_submission.id,
    'status', case when p_approve then 'approved' else 'rejected' end,
    'reward_credited', p_approve,
    'ledger_id', v_ledger_id,
    'reward_amount_ngn', case when p_approve then v_submission.reward_ngn else 0 end
  );
end;
$function$;

drop index if exists public.social_reward_one_active_funding_record_per_campaign;
