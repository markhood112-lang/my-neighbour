-- Route auto-approved worker notifications to Submitted Tasks / My Earnings.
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
      pg_catalog.jsonb_build_object(
        'source','social_rewards','submission_id',new.id,'campaign_id',new.campaign_id,
        'destination',case when v_auto then 'my-earnings' else 'my-campaigns' end,
        'auto_approved',v_auto
      ),
      v_key
    );
  exception when others then
    raise warning 'Social Rewards proof notification failed for submission %: %',new.id,sqlerrm;
  end;
  return new;
end;
$function$;
