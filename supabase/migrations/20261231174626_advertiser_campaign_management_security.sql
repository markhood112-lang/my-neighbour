-- Applied to Supabase project dckotrwpcxeckldklrbf as migration
-- 20261231174626_advertiser_campaign_management_security.
-- Advertiser review, Admin override, dispute and pause/resume are implemented by
-- existing SECURITY DEFINER RPCs with explicit auth.uid()/ownership checks.
-- The approved-submission trigger writes the unique reward ledger row and
-- increments approved_completions in the same transaction.
-- Rejected proofs no longer count as reserved slots; existing budget calculations
-- therefore release their reserved capacity automatically.

revoke update on table public.social_reward_campaigns from anon, authenticated;
revoke update on table public.social_reward_submissions from anon, authenticated;

do $$
declare r record;
begin
  for r in
    select schemaname, tablename, policyname
    from pg_policies
    where schemaname='public'
      and tablename in ('social_reward_campaigns','social_reward_submissions')
      and cmd='UPDATE'
  loop
    execute format('drop policy %I on %I.%I',r.policyname,r.schemaname,r.tablename);
  end loop;

  if to_regprocedure('public.advertiser_review_social_reward_submission(uuid,boolean,text,text)') is null
     or to_regprocedure('public.admin_review_social_reward_submission(uuid,boolean,text,text)') is null
     or to_regprocedure('public.set_social_reward_campaign_paused(uuid,boolean,text)') is null
     or to_regprocedure('public.dispute_social_reward_submission(uuid,text)') is null
     or to_regprocedure('public.admin_resolve_social_reward_submission_dispute(uuid,boolean,text)') is null then
    raise exception 'Required advertiser campaign management RPCs are missing; migration stopped.';
  end if;

  if not exists (
    select 1 from pg_proc
    where oid='public.advertiser_review_social_reward_submission(uuid,boolean,text,text)'::regprocedure
      and prosecdef
      and coalesce(array_to_string(proconfig,','),'') like '%search_path=%'
  ) then
    raise exception 'Advertiser review RPC must be SECURITY DEFINER with a pinned search_path.';
  end if;
end $$;

revoke all on function public.advertiser_review_social_reward_submission(uuid,boolean,text,text) from public, anon;
revoke all on function public.admin_review_social_reward_submission(uuid,boolean,text,text) from public, anon;
revoke all on function public.set_social_reward_campaign_paused(uuid,boolean,text) from public, anon;
revoke all on function public.dispute_social_reward_submission(uuid,text) from public, anon;
revoke all on function public.admin_resolve_social_reward_submission_dispute(uuid,boolean,text) from public, anon;

grant execute on function public.advertiser_review_social_reward_submission(uuid,boolean,text,text) to authenticated;
grant execute on function public.admin_review_social_reward_submission(uuid,boolean,text,text) to authenticated;
grant execute on function public.set_social_reward_campaign_paused(uuid,boolean,text) to authenticated;
grant execute on function public.dispute_social_reward_submission(uuid,text) to authenticated;
grant execute on function public.admin_resolve_social_reward_submission_dispute(uuid,boolean,text) to authenticated;

-- Route proof outcome notifications to the consolidated My Campaigns page.
create or replace function private.social_rewards_notify_submission_status()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_type text;
  v_title text;
  v_body text;
  v_key text;
begin
  if new.status is not distinct from old.status then return new; end if;
  if new.status='approved' then
    v_type:='proof_approved';
    v_title:='Proof approved 🎉';
    v_body:='₦'||pg_catalog.to_char(new.reward_ngn,'FM999,999,990.00')||' added to your wallet';
  elsif new.status='rejected' then
    v_type:='proof_rejected';
    v_title:='Proof rejected';
    v_body:=coalesce(nullif(pg_catalog.btrim(new.review_note),''),nullif(pg_catalog.btrim(new.rejection_reason),''),'Your proof was not approved.');
  else
    return new;
  end if;
  v_key:='social-proof:'||new.id::text||':'||new.status;
  begin
    perform private.social_rewards_emit_member_notification(
      new.member_id,v_type,v_title,v_body,
      pg_catalog.jsonb_build_object('source','social_rewards','submission_id',new.id,'campaign_id',new.campaign_id,'destination','my-campaigns'),
      v_key
    );
  exception when others then
    raise warning 'Social Rewards proof notification failed for submission %: %',new.id,sqlerrm;
  end;
  return new;
end;
$function$;
