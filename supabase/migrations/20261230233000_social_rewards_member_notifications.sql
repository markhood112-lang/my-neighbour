-- Extend the existing private member inbox for Social Rewards events.
-- Campaign-available fan-out is intentionally excluded pending a volume/latency review.

alter table private.member_notifications add column if not exists dedupe_key text;
create unique index if not exists member_notifications_dedupe_key_uidx
 on private.member_notifications(dedupe_key) where dedupe_key is not null;

alter table private.member_notifications drop constraint if exists member_notifications_notification_type_check;
alter table private.member_notifications add constraint member_notifications_notification_type_check
 check (notification_type = any (array[
 'like','comment','reply','follow','announcement','marketplace','job','chat','account','system','community','safety',
 'proof_approved','proof_rejected','withdrawal_paid','withdrawal_rejected','referral_bonus','advertiser_new_proof','campaign_available'
 ]::text[]));

create or replace function private.social_rewards_emit_member_notification(
 p_user_id uuid,p_type text,p_title text,p_body text,p_metadata jsonb,p_dedupe_key text
) returns void language plpgsql security definer set search_path=''
as $$
begin
 if p_user_id is null or nullif(btrim(p_title),'') is null or nullif(btrim(p_dedupe_key),'') is null then return; end if;
 insert into private.member_notifications(user_id,notification_type,title,body,metadata,dedupe_key)
 values(p_user_id,p_type,left(p_title,160),left(coalesce(p_body,''),1000),coalesce(p_metadata,'{}'::jsonb),p_dedupe_key)
 on conflict (dedupe_key) where dedupe_key is not null do nothing;
end;
$$;
revoke all on function private.social_rewards_emit_member_notification(uuid,text,text,text,jsonb,text) from public,anon,authenticated;

create or replace function private.social_rewards_notify_submission_status()
returns trigger language plpgsql security definer set search_path='pg_catalog','public'
as $$
declare v_type text; v_title text; v_body text; v_key text;
begin
 if new.status is not distinct from old.status then return new; end if;
 if new.status='approved' then
  v_type:='proof_approved';v_title:='Proof approved 🎉';
  v_body:='₦'||to_char(new.reward_ngn,'FM999,999,990.00')||' added to your wallet';
 elsif new.status='rejected' then
  v_type:='proof_rejected';v_title:='Proof rejected';
  v_body:=coalesce(nullif(btrim(new.review_note),''),nullif(btrim(new.rejection_reason),''),'Your proof was not approved.');
 else return new;
 end if;
 v_key:='social-proof:'||new.id::text||':'||new.status;
 begin
  perform private.social_rewards_emit_member_notification(new.member_id,v_type,v_title,v_body,
   jsonb_build_object('source','social_rewards','submission_id',new.id,'campaign_id',new.campaign_id,'destination',case when new.status='approved' then 'my-earnings' else 'my-tasks' end),v_key);
 exception when others then raise warning 'Social Rewards proof notification failed for submission %: %',new.id,sqlerrm;
 end;
 return new;
end;
$$;

create or replace function private.social_rewards_notify_withdrawal_status()
returns trigger language plpgsql security definer set search_path='pg_catalog','public'
as $$
declare v_type text;v_title text;v_body text;v_key text;
begin
 if new.status is not distinct from old.status then return new; end if;
 if new.status='paid' then
  v_type:='withdrawal_paid';v_title:='Withdrawal paid ₦'||to_char(new.transfer_amount_ngn,'FM999,999,990');
  v_body:='Your withdrawal has been paid to your bank account.';
 elsif new.status='rejected' then
  v_type:='withdrawal_rejected';v_title:='Withdrawal rejected';
  v_body:=coalesce(nullif(btrim(new.rejection_reason),''),'Your withdrawal request was rejected.');
 else return new;
 end if;
 v_key:='social-withdrawal:'||new.id::text||':'||new.status;
 begin
  perform private.social_rewards_emit_member_notification(new.member_id,v_type,v_title,v_body,
   jsonb_build_object('source','social_rewards','withdrawal_id',new.id,'destination','my-earnings'),v_key);
 exception when others then raise warning 'Social Rewards withdrawal notification failed for request %: %',new.id,sqlerrm;
 end;
 return new;
end;
$$;

create or replace function private.social_rewards_notify_referral_bonus()
returns trigger language plpgsql security definer set search_path='pg_catalog','public'
as $$
begin
 if new.referral_id is null or new.referral_submission_id is null then return new; end if;
 begin
  perform private.social_rewards_emit_member_notification(new.member_id,'referral_bonus',
   'Referral bonus ₦'||to_char(new.amount_ngn,'FM999,999,990.00')||' earned',
   'You earned a referral bonus from a friend completing an approved task.',
   jsonb_build_object('source','social_rewards','referral_id',new.referral_id,'submission_id',new.referral_submission_id,'destination','refer-earn'),
   'social-referral-bonus:'||new.id::text);
 exception when others then raise warning 'Social Rewards referral notification failed for ledger entry %: %',new.id,sqlerrm;
 end;
 return new;
end;
$$;

create or replace function private.social_rewards_notify_advertiser_new_proof()
returns trigger language plpgsql security definer set search_path='pg_catalog','public'
as $$
declare v_advertiser uuid;v_campaign_name text;
begin
 if new.status<>'pending_review' then return new; end if;
 select c.advertiser_id,coalesce(nullif(btrim(c.campaign_title),''),c.platform||' campaign')
 into v_advertiser,v_campaign_name from public.social_reward_campaigns c where c.id=new.campaign_id;
 if v_advertiser is null then return new; end if;
 begin
  perform private.social_rewards_emit_member_notification(v_advertiser,'advertiser_new_proof',
   'New proof submitted','New proof submitted on your campaign '||v_campaign_name,
   jsonb_build_object('source','social_rewards','submission_id',new.id,'campaign_id',new.campaign_id,'destination','my-campaigns'),
   'social-advertiser-proof:'||new.id::text);
 exception when others then raise warning 'Social Rewards advertiser proof notification failed for submission %: %',new.id,sqlerrm;
 end;
 return new;
end;
$$;

drop trigger if exists social_rewards_notify_submission_status on public.social_reward_submissions;
create trigger social_rewards_notify_submission_status after update of status on public.social_reward_submissions
 for each row execute function private.social_rewards_notify_submission_status();

drop trigger if exists social_rewards_notify_withdrawal_status on public.social_reward_withdrawal_requests;
create trigger social_rewards_notify_withdrawal_status after update of status on public.social_reward_withdrawal_requests
 for each row execute function private.social_rewards_notify_withdrawal_status();

drop trigger if exists social_rewards_notify_referral_bonus on public.social_reward_ledger;
create trigger social_rewards_notify_referral_bonus after insert on public.social_reward_ledger
 for each row execute function private.social_rewards_notify_referral_bonus();

drop trigger if exists social_rewards_notify_advertiser_new_proof on public.social_reward_submissions;
create trigger social_rewards_notify_advertiser_new_proof after insert on public.social_reward_submissions
 for each row execute function private.social_rewards_notify_advertiser_new_proof();

 
-- Fan out campaign publication notifications only to active members. Current active
-- membership count was checked before enabling this event; dedupe is per campaign/user.
create or replace function private.social_rewards_notify_campaign_available()
returns trigger language plpgsql security definer set search_path='pg_catalog','public'
as $$
declare v_member record;v_campaign_name text;v_body text;
begin
 if new.status<>'active' or new.funding_status<>'funded'
    or (old.status='active' and old.funding_status='funded') then return new; end if;
 v_campaign_name:=coalesce(nullif(btrim(new.campaign_title),''),new.platform||' campaign');
 v_body:='A new campaign is available: '||v_campaign_name||'. Earn ₦'||to_char(new.reward_per_member_ngn,'FM999,999,990.00')||' by completing it.';
 for v_member in
  select mp.user_id from public.member_profiles mp
  where mp.membership_status='active' and mp.user_id is distinct from new.advertiser_id
 loop
  begin
   perform private.social_rewards_emit_member_notification(v_member.user_id,'campaign_available',
    'New campaign available',v_body,
    jsonb_build_object('source','social_rewards','campaign_id',new.id,'destination','available-campaigns'),
    'social-campaign:'||new.id::text||':'||v_member.user_id::text);
  exception when others then
   raise warning 'Social Rewards campaign notification failed for campaign %, member %: %',new.id,v_member.user_id,sqlerrm;
  end;
 end loop;
 return new;
exception when others then
 raise warning 'Social Rewards campaign notification fan-out failed for campaign %: %',new.id,sqlerrm;
 return new;
end;
$$;
drop trigger if exists social_rewards_notify_campaign_available on public.social_reward_campaigns;
create trigger social_rewards_notify_campaign_available after update of status,funding_status on public.social_reward_campaigns
 for each row execute function private.social_rewards_notify_campaign_available();
