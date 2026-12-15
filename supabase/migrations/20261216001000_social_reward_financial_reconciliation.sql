-- Complete Social Rewards financial reconciliation.
-- Records MY Neighbour's earned share only when a member follow is approved,
-- and reserves wallet deposit references in the existing shared transaction registry.

alter table private.social_reward_transaction_reference_registry
  drop constraint if exists social_reward_transaction_reference_regi_transaction_type_check;
alter table private.social_reward_transaction_reference_registry
  add constraint social_reward_transaction_reference_regi_transaction_type_check
  check (transaction_type in ('funding','member_payout','advertiser_refund','advertiser_wallet_deposit'));

create or replace function private.social_reward_reserve_transaction_reference()
returns trigger
language plpgsql
security definer
set search_path = ''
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
    if new.status <> 'paid' then return new; end if;
    v_reference := lower(btrim(coalesce(new.refund_reference,'')));
    v_type := 'advertiser_refund';
    v_source_id := new.id;
    v_group_key := new.id::text;
  elsif tg_table_name = 'social_reward_ledger' then
    if new.entry_status <> 'paid' then return new; end if;
    v_reference := lower(btrim(coalesce(new.payout_reference,'')));
    v_type := 'member_payout';
    v_source_id := new.id;
    v_group_key := new.member_id::text || ':' || new.paid_at::text || ':' || new.paid_by::text;
  elsif tg_table_name = 'social_reward_wallet_deposits' then
    v_reference := lower(btrim(coalesce(new.payment_reference,'')));
    v_type := 'advertiser_wallet_deposit';
    v_source_id := new.id;
    v_group_key := new.id::text;
  else
    raise exception 'Unsupported Social Rewards reference source.' using errcode='22023';
  end if;

  if v_reference = '' then
    raise exception 'A non-empty bank transfer reference is required.' using errcode='22023';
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

drop trigger if exists social_reward_wallet_deposit_reference_registry
  on public.social_reward_wallet_deposits;
create trigger social_reward_wallet_deposit_reference_registry
before insert or update of payment_reference
on public.social_reward_wallet_deposits
for each row execute function private.social_reward_reserve_transaction_reference();

create table if not exists public.social_reward_platform_earnings (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.social_reward_campaigns(id) on delete restrict,
  submission_id uuid not null unique references public.social_reward_submissions(id) on delete restrict,
  amount_ngn numeric(12,2) not null check (amount_ngn = 4),
  created_at timestamptz not null default now()
);
create index if not exists social_reward_platform_earnings_campaign_created_idx
  on public.social_reward_platform_earnings(campaign_id, created_at desc);

alter table public.social_reward_platform_earnings enable row level security;
drop policy if exists "Social Rewards staff can view platform earnings"
  on public.social_reward_platform_earnings;
create policy "Social Rewards staff can view platform earnings"
  on public.social_reward_platform_earnings
  for select to authenticated
  using ((select private.social_rewards_is_staff()));

revoke all privileges on table public.social_reward_platform_earnings from public, anon, authenticated;
grant select on public.social_reward_platform_earnings to authenticated;

drop trigger if exists social_reward_platform_earnings_immutable
  on public.social_reward_platform_earnings;
create trigger social_reward_platform_earnings_immutable
before update or delete on public.social_reward_platform_earnings
for each row execute function private.prevent_social_reward_wallet_ledger_mutation();

create or replace function private.social_rewards_record_platform_earning()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_campaign public.social_reward_campaigns%rowtype;
begin
  if new.status = 'approved' and old.status is distinct from 'approved' then
    select * into v_campaign
      from public.social_reward_campaigns
     where id = new.campaign_id;
    if not found then
      raise exception 'The campaign for this approved follow could not be found.'
        using errcode = '23503';
    end if;

    -- Only campaigns paid for through the advertiser wallet earn the new
    -- per-approved-follow platform ledger entry. Legacy funded campaigns
    -- continue using their historical financial records.
    if not exists (
      select 1
        from public.social_reward_wallet_ledger wl
       where wl.campaign_id = new.campaign_id
         and wl.transaction_type = 'campaign_debit'
    ) then
      return new;
    end if;

    if v_campaign.reward_per_member_ngn <> 6
       or v_campaign.platform_fee_ngn <> (v_campaign.max_completions::numeric * 4)
       or new.reward_ngn <> 6 then
      raise exception 'Cannot record platform earnings for a campaign outside the fixed ₦10/₦6/₦4 pricing rules.'
        using errcode = '23514';
    end if;

    insert into public.social_reward_platform_earnings(campaign_id,submission_id,amount_ngn)
    values(new.campaign_id,new.id,4)
    on conflict (submission_id) do nothing;

    if not found then
      raise exception 'A platform earning already exists for this approved follow.'
        using errcode = '23505';
    end if;
  end if;
  return new;
end;
$function$;

revoke all on function private.social_rewards_record_platform_earning() from public, anon, authenticated;
drop trigger if exists social_reward_record_platform_earning
  on public.social_reward_submissions;
create trigger social_reward_record_platform_earning
after update of status on public.social_reward_submissions
for each row
execute function private.social_rewards_record_platform_earning();

create or replace view public.social_reward_campaign_financial_reconciliation
with (security_invoker = true)
as
select
  c.id as campaign_id,
  c.advertiser_id,
  c.max_completions,
  c.approved_completions,
  c.campaign_budget_ngn,
  wl.amount_ngn as advertiser_funded_ngn,
  coalesce(r.member_rewards_earned_ngn,0) as member_rewards_earned_ngn,
  coalesce(r.member_rewards_paid_ngn,0) as member_rewards_paid_ngn,
  coalesce(r.member_rewards_outstanding_ngn,0) as member_rewards_outstanding_ngn,
  coalesce(e.platform_earnings_ngn,0) as my_neighbour_earned_ngn,
  (c.max_completions - c.approved_completions)::numeric * 10 as unearned_unapproved_slots_ngn,
  (c.approved_completions::numeric * 10)
    - coalesce(r.member_rewards_earned_ngn,0)
    - coalesce(e.platform_earnings_ngn,0) as approved_follow_reconciliation_difference_ngn
from public.social_reward_campaigns c
join public.social_reward_wallet_ledger wl
  on wl.campaign_id = c.id and wl.transaction_type = 'campaign_debit'
left join lateral (
  select
    coalesce(sum(l.amount_ngn),0) as member_rewards_earned_ngn,
    coalesce(sum(l.amount_ngn) filter (where l.entry_status='paid'),0) as member_rewards_paid_ngn,
    coalesce(sum(l.amount_ngn) filter (where l.entry_status='available'),0) as member_rewards_outstanding_ngn
  from public.social_reward_ledger l
  where l.campaign_id=c.id
) r on true
left join lateral (
  select coalesce(sum(pe.amount_ngn),0) as platform_earnings_ngn
  from public.social_reward_platform_earnings pe
  where pe.campaign_id=c.id
) e on true;

revoke all on public.social_reward_campaign_financial_reconciliation from public, anon;
grant select on public.social_reward_campaign_financial_reconciliation to authenticated;
