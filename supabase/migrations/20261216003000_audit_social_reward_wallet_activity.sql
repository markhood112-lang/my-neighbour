-- Complete the Social Rewards audit trail for advertiser wallet activity.
-- Deposit status changes are already logged by the Admin confirmation/rejection RPCs.
-- This migration adds the missing initial deposit-submission and immutable ledger events.

create or replace function private.social_rewards_audit_wallet_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_details jsonb;
begin
  if tg_table_name = 'social_reward_wallet_deposits' then
    v_details := jsonb_build_object(
      'advertiser_id', new.advertiser_id,
      'amount_ngn', new.amount_ngn,
      'payment_method', new.payment_method,
      'payment_reference', new.payment_reference,
      'status', new.status
    );

    insert into public.social_reward_audit_log
      (actor_id, table_name, record_id, action, details)
    values
      (v_actor, 'social_reward_wallet_deposits', new.id, 'INSERT', v_details);

  elsif tg_table_name = 'social_reward_wallet_ledger' then
    v_details := jsonb_build_object(
      'advertiser_id', new.advertiser_id,
      'transaction_type', new.transaction_type,
      'amount_ngn', new.amount_ngn,
      'balance_after_ngn', new.balance_after_ngn,
      'deposit_id', new.deposit_id,
      'campaign_id', new.campaign_id
    );

    insert into public.social_reward_audit_log
      (actor_id, table_name, record_id, action, details)
    values
      (v_actor, 'social_reward_wallet_ledger', new.id, 'INSERT', v_details);

  else
    raise exception 'Unsupported Social Rewards wallet audit source: %', tg_table_name;
  end if;

  return new;
end;
$$;

drop trigger if exists social_reward_wallet_deposits_audit_insert
  on public.social_reward_wallet_deposits;
create trigger social_reward_wallet_deposits_audit_insert
after insert on public.social_reward_wallet_deposits
for each row
execute function private.social_rewards_audit_wallet_event();

drop trigger if exists social_reward_wallet_ledger_audit_insert
  on public.social_reward_wallet_ledger;
create trigger social_reward_wallet_ledger_audit_insert
after insert on public.social_reward_wallet_ledger
for each row
execute function private.social_rewards_audit_wallet_event();

revoke all on function private.social_rewards_audit_wallet_event()
  from public, anon, authenticated;

comment on function private.social_rewards_audit_wallet_event() is
  'Writes immutable audit events for advertiser wallet deposit submissions and wallet ledger credits/debits.';
