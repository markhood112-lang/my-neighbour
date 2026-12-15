-- A single private registry prevents a bank reference from being reused
-- across advertiser funding, member payouts, and advertiser refunds.
-- The unique primary key is the concurrency-safe reservation point.
create table if not exists private.social_reward_transaction_reference_registry (
  reference_key text primary key,
  transaction_type text not null check (transaction_type in ('funding','member_payout','advertiser_refund')),
  source_record_id uuid not null,
  transaction_group_key text not null,
  created_at timestamptz not null default clock_timestamp()
);

alter table private.social_reward_transaction_reference_registry enable row level security;
revoke all on table private.social_reward_transaction_reference_registry from public, anon, authenticated;

create or replace function private.social_reward_reserve_transaction_reference()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_reference text;
  v_type text;
  v_source_id uuid;
  v_group_key text;
begin
  if tg_table_name = 'social_reward_funding_records' then
    v_reference := lower(btrim(coalesce(new.payment_reference,'')));
    v_type := 'funding';
    v_source_id := new.id;
    v_group_key := new.id::text;
  elsif tg_table_name = 'social_reward_refund_records' then
    if new.status <> 'paid' then
      return new;
    end if;
    v_reference := lower(btrim(coalesce(new.refund_reference,'')));
    v_type := 'advertiser_refund';
    v_source_id := new.id;
    v_group_key := new.id::text;
  elsif tg_table_name = 'social_reward_ledger' then
    if new.entry_status <> 'paid' then
      return new;
    end if;
    v_reference := lower(btrim(coalesce(new.payout_reference,'')));
    v_type := 'member_payout';
    v_source_id := new.id;
    v_group_key := new.member_id::text || ':' || new.paid_at::text || ':' || new.paid_by::text;
  else
    raise exception 'Unsupported Social Rewards reference source.'
      using errcode='22023';
  end if;

  if v_reference = '' then
    raise exception 'A non-empty bank transfer reference is required.'
      using errcode='22023';
  end if;

  insert into private.social_reward_transaction_reference_registry
    (reference_key,transaction_type,source_record_id,transaction_group_key)
  values (v_reference,v_type,v_source_id,v_group_key)
  on conflict (reference_key) do update
    set reference_key = excluded.reference_key
    where private.social_reward_transaction_reference_registry.transaction_type = excluded.transaction_type
      and private.social_reward_transaction_reference_registry.transaction_group_key = excluded.transaction_group_key;

  if not found then
    raise exception 'This bank transfer reference has already been used for another Social Rewards transaction.'
      using errcode='23505';
  end if;

  return new;
end;
$function$;

revoke all on function private.social_reward_reserve_transaction_reference() from public, anon, authenticated;

drop trigger if exists social_reward_funding_reference_registry on public.social_reward_funding_records;
create trigger social_reward_funding_reference_registry
before insert or update of payment_reference on public.social_reward_funding_records
for each row execute function private.social_reward_reserve_transaction_reference();

drop trigger if exists social_reward_refund_reference_registry on public.social_reward_refund_records;
create trigger social_reward_refund_reference_registry
before insert or update of status, refund_reference on public.social_reward_refund_records
for each row execute function private.social_reward_reserve_transaction_reference();

drop trigger if exists social_reward_ledger_reference_registry on public.social_reward_ledger;
create trigger social_reward_ledger_reference_registry
before insert or update of entry_status, payout_reference, paid_at, paid_by on public.social_reward_ledger
for each row execute function private.social_reward_reserve_transaction_reference();
