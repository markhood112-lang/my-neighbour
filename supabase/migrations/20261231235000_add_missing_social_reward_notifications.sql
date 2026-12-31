-- Missing MY Neighbour notifications. All events use the existing private inbox helper.
-- No wallet, deposit approval, withdrawal review, or payout logic is changed.

create or replace function private.social_rewards_notify_wallet_deposit_submitted()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare v_admin record; v_sender text := coalesce(nullif(btrim(new.sender_name), ''), 'Name not provided'); v_body text;
begin
  v_body := 'Sender: ' || v_sender || ' · Amount: ₦' || pg_catalog.to_char(new.amount_ngn, 'FM999,999,990');
  for v_admin in
    select mp.user_id from public.member_profiles mp
    where mp.membership_status = 'active' and lower(coalesce(mp.role, 'member')) in ('owner', 'admin')
  loop
    begin
      perform private.social_rewards_emit_member_notification(
        v_admin.user_id, 'deposit_submitted', 'New advertiser deposit submitted', v_body,
        pg_catalog.jsonb_build_object('source','social_rewards','deposit_id',new.id,'advertiser_id',new.advertiser_id,'amount_ngn',new.amount_ngn,'sender_name',v_sender,'destination','admin-deposits'),
        'social-deposit-submitted:' || new.id::text || ':' || v_admin.user_id::text
      );
    exception when others then raise warning 'Deposit-submitted notification failed for deposit %, admin %: %', new.id, v_admin.user_id, sqlerrm;
    end;
  end loop;
  return new;
end;
$function$;

drop trigger if exists social_rewards_notify_wallet_deposit_submitted on public.social_reward_wallet_deposits;
create trigger social_rewards_notify_wallet_deposit_submitted after insert on public.social_reward_wallet_deposits
for each row execute function private.social_rewards_notify_wallet_deposit_submitted();


create or replace function private.social_rewards_notify_wallet_deposit_status()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare v_type text; v_title text; v_body text;
begin
  if new.status is not distinct from old.status then return new; end if;
  if new.status = 'confirmed' then
    v_type := 'deposit_confirmed'; v_title := 'Wallet deposit confirmed';
    v_body := '₦' || pg_catalog.to_char(new.amount_ngn, 'FM999,999,990') || ' has been credited to your advertiser wallet.';
  elsif new.status = 'rejected' then
    v_type := 'deposit_rejected'; v_title := 'Wallet deposit rejected';
    v_body := 'Your deposit of ₦' || pg_catalog.to_char(new.amount_ngn, 'FM999,999,990') ||
      ' was rejected. Reason: ' || coalesce(nullif(pg_catalog.btrim(new.review_note), ''), 'No reason was provided.');
  else return new;
  end if;
  begin
    perform private.social_rewards_emit_member_notification(
      new.advertiser_id, v_type, v_title, v_body,
      pg_catalog.jsonb_build_object('source','social_rewards','deposit_id',new.id,'amount_ngn',new.amount_ngn,'status',new.status,'destination','recharge'),
      'social-deposit-status:' || new.id::text || ':' || new.status
    );
  exception when others then raise warning 'Deposit-status notification failed for deposit %: %', new.id, sqlerrm;
  end;
  return new;
end;
$function$;

drop trigger if exists social_rewards_notify_wallet_deposit_status on public.social_reward_wallet_deposits;
create trigger social_rewards_notify_wallet_deposit_status after update of status on public.social_reward_wallet_deposits
for each row execute function private.social_rewards_notify_wallet_deposit_status();


create or replace function private.social_rewards_notify_withdrawal_requested()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare v_admin record; v_member_name text; v_body text;
begin
  select coalesce(nullif(pg_catalog.btrim(mp.full_name), ''), nullif(pg_catalog.btrim(mp.username), ''), 'A member')
    into v_member_name from public.member_profiles mp where mp.user_id = new.member_id;
  v_body := v_member_name || ' requested a withdrawal of ₦' || pg_catalog.to_char(new.amount_ngn, 'FM999,999,990');
  for v_admin in
    select mp.user_id from public.member_profiles mp
    where mp.membership_status = 'active' and lower(coalesce(mp.role, 'member')) in ('owner', 'admin')
  loop
    begin
      perform private.social_rewards_emit_member_notification(
        v_admin.user_id, 'withdrawal_requested', 'New withdrawal request', v_body,
        pg_catalog.jsonb_build_object('source','social_rewards','withdrawal_id',new.id,'member_id',new.member_id,'member_name',v_member_name,'amount_ngn',new.amount_ngn,'destination','admin-withdrawals'),
        'social-withdrawal-requested:' || new.id::text || ':' || v_admin.user_id::text
      );
    exception when others then raise warning 'Withdrawal-request notification failed for request %, admin %: %', new.id, v_admin.user_id, sqlerrm;
    end;
  end loop;
  return new;
end;
$function$;

drop trigger if exists social_rewards_notify_withdrawal_requested on public.social_reward_withdrawal_requests;
create trigger social_rewards_notify_withdrawal_requested after insert on public.social_reward_withdrawal_requests
for each row execute function private.social_rewards_notify_withdrawal_requested();


create or replace function private.social_rewards_notify_referral_signup()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if new.inviter_user_id is null then return new; end if;
  begin
    perform private.social_rewards_emit_member_notification(
      new.inviter_user_id, 'referral_signup', 'Your referral just joined', 'Your referral just joined',
      pg_catalog.jsonb_build_object('source','social_rewards','referral_id',new.id,'referred_user_id',new.referred_user_id,'destination','refer-earn'),
      'social-referral-signup:' || new.id::text
    );
  exception when others then raise warning 'Referral-signup notification failed for referral %: %', new.id, sqlerrm;
  end;
  return new;
end;
$function$;

drop trigger if exists social_rewards_notify_referral_signup on public.member_referrals;
create trigger social_rewards_notify_referral_signup after insert on public.member_referrals
for each row execute function private.social_rewards_notify_referral_signup();


-- Campaign announcements are one-time broadcasts. Pause/resume does not rebroadcast.
create or replace function private.social_rewards_notify_campaign_available()
returns trigger language plpgsql security definer set search_path = 'pg_catalog', 'public', 'private'
as $function$
declare v_member record; v_campaign_name text; v_body text;
begin
  if new.status <> 'active' or new.funding_status <> 'funded'
     or (old.status = 'active' and old.funding_status = 'funded') then return new; end if;
  if exists (select 1 from private.member_notifications mn
             where mn.dedupe_key like 'social-campaign:' || new.id::text || ':%') then return new; end if;
  v_campaign_name := coalesce(nullif(btrim(new.campaign_title),''),new.platform || ' campaign');
  v_body := 'A new campaign is available: ' || v_campaign_name || '. Earn ₦' ||
            to_char(new.reward_per_member_ngn,'FM999,999,990.00') || ' by completing it.';
  for v_member in
    select mp.user_id from public.member_profiles mp
    where mp.membership_status = 'active' and mp.user_id is distinct from new.advertiser_id
  loop
    begin
      perform private.social_rewards_emit_member_notification(
        v_member.user_id,'campaign_available','New campaign available',v_body,
        jsonb_build_object('source','social_rewards','campaign_id',new.id,'destination','available-campaigns'),
        'social-campaign:' || new.id::text || ':' || v_member.user_id::text
      );
    exception when others then raise warning 'Social Rewards campaign notification failed for campaign %, member %: %',new.id,v_member.user_id,sqlerrm;
    end;
  end loop;
  return new;
exception when others then
  raise warning 'Social Rewards campaign notification fan-out failed for campaign %: %',new.id,sqlerrm;
  return new;
end;
$function$;
