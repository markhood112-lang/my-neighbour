-- MY Neighbour Task 1: member withdrawals, bank-detail lock and admin review.
-- Apply this migration in the Supabase SQL Editor after deploying the matching member.html.

alter table public.social_reward_member_bank_accounts
  add column if not exists locked_at timestamptz;

update public.social_reward_member_bank_accounts
   set locked_at = coalesce(locked_at, updated_at, now())
 where locked_at is null;

alter table public.social_reward_member_bank_accounts
  alter column locked_at set default now(),
  alter column locked_at set not null;

create table if not exists public.social_reward_member_bank_account_changes (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references auth.users(id) on delete restrict,
  old_bank_name text not null,
  old_account_name text not null,
  old_account_number text not null,
  new_bank_name text not null,
  new_account_name text not null,
  new_account_number text not null check (new_account_number ~ '^[0-9]{10}$'),
  reason text not null check (length(btrim(reason)) >= 5),
  changed_by uuid not null references auth.users(id),
  changed_at timestamptz not null default now()
);

create index if not exists social_reward_bank_changes_member_date_idx
  on public.social_reward_member_bank_account_changes (member_id, changed_at desc);

alter table public.social_reward_member_bank_account_changes enable row level security;
revoke all on public.social_reward_member_bank_account_changes from anon, authenticated;
grant select on public.social_reward_member_bank_account_changes to authenticated;

create policy "Social Rewards staff can view bank detail change history"
  on public.social_reward_member_bank_account_changes
  for select to authenticated
  using ((select private.social_rewards_is_staff()));

create table if not exists public.social_reward_withdrawal_requests (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references auth.users(id) on delete restrict,
  bank_name text not null,
  account_name text not null,
  account_number text not null check (account_number ~ '^[0-9]{10}$'),
  amount_ngn integer not null check (amount_ngn >= 1000),
  fee_ngn integer not null check (fee_ngn >= 0),
  transfer_amount_ngn integer not null check (transfer_amount_ngn >= 0),
  request_date_lagos date not null,
  status text not null default 'pending' check (status in ('pending','paid','rejected')),
  transfer_reference text,
  rejection_reason text,
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  constraint social_reward_withdrawal_amount_math
    check (
      (status in ('pending','paid')
        and fee_ngn = round(amount_ngn * 0.10)::integer
        and transfer_amount_ngn = amount_ngn - fee_ngn)
      or
      (status = 'rejected' and fee_ngn = 0 and transfer_amount_ngn = 0)
    ),
  constraint social_reward_withdrawal_review_fields
    check (
      (status = 'pending' and reviewed_by is null and reviewed_at is null
        and transfer_reference is null and rejection_reason is null)
      or
      (status = 'paid' and reviewed_by is not null and reviewed_at is not null
        and nullif(btrim(coalesce(transfer_reference,'')), '') is not null
        and rejection_reason is null)
      or
      (status = 'rejected' and reviewed_by is not null and reviewed_at is not null
        and nullif(btrim(coalesce(rejection_reason,'')), '') is not null
        and transfer_reference is null)
    ),
  constraint social_reward_withdrawal_once_per_lagos_day unique (member_id, request_date_lagos)
);

create index if not exists social_reward_withdrawals_admin_queue_idx
  on public.social_reward_withdrawal_requests (status, created_at desc);

create index if not exists social_reward_withdrawals_member_history_idx
  on public.social_reward_withdrawal_requests (member_id, created_at desc);

create unique index if not exists social_reward_withdrawal_reference_unique
  on public.social_reward_withdrawal_requests (lower(transfer_reference))
  where transfer_reference is not null;

alter table public.social_reward_withdrawal_requests enable row level security;
revoke all on public.social_reward_withdrawal_requests from anon, authenticated;
grant select on public.social_reward_withdrawal_requests to authenticated;

create policy "Members and Social Rewards staff can view permitted withdrawals"
  on public.social_reward_withdrawal_requests
  for select to authenticated
  using (
    member_id = (select auth.uid())
    or (select private.social_rewards_is_staff())
  );

-- Members can create their first bank account only. They cannot update or delete it.
drop policy if exists "Members can update their own social reward payout account"
  on public.social_reward_member_bank_accounts;
revoke update, delete on public.social_reward_member_bank_accounts from anon, authenticated;
grant select, insert on public.social_reward_member_bank_accounts to authenticated;

create or replace function public.request_social_reward_withdrawal(p_amount_ngn integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_member_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_lagos timestamp without time zone;
  v_lagos_date date;
  v_lagos_time time without time zone;
  v_bank_name text;
  v_account_name text;
  v_account_number text;
  v_ledger_balance numeric := 0;
  v_reserved numeric := 0;
  v_available numeric := 0;
  v_fee integer;
  v_transfer integer;
  v_request public.social_reward_withdrawal_requests%rowtype;
begin
  if v_member_id is null then
    raise exception 'Please sign in before requesting a withdrawal.' using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.member_profiles mp
     where mp.user_id = v_member_id
       and lower(coalesce(mp.membership_status,'')) = 'active'
  ) then
    raise exception 'Only active members can request a withdrawal.' using errcode = '42501';
  end if;

  if p_amount_ngn is null or p_amount_ngn < 1000 then
    raise exception 'Minimum withdrawal is ₦1,000.' using errcode = '22023';
  end if;

  v_lagos := v_now at time zone 'Africa/Lagos';
  v_lagos_date := v_lagos::date;
  v_lagos_time := v_lagos::time;

  if v_lagos_time < time '10:00' or v_lagos_time >= time '18:00' then
    raise exception 'Withdrawal is open daily from 10am to 6pm.' using errcode = '22023';
  end if;

  -- Serialize requests for this member, including concurrent/double-click requests.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_member_id::text, 0));

  if exists (
    select 1 from public.social_reward_withdrawal_requests w
     where w.member_id = v_member_id
       and w.request_date_lagos = v_lagos_date
  ) then
    raise exception 'You have already withdrawn today. Try again tomorrow from 10am.' using errcode = '23505';
  end if;

  select a.bank_name, a.account_name, a.account_number
    into v_bank_name, v_account_name, v_account_number
    from public.social_reward_member_bank_accounts a
   where a.user_id = v_member_id
     and nullif(btrim(a.bank_name),'') is not null
     and nullif(btrim(a.account_name),'') is not null
     and a.account_number ~ '^[0-9]{10}$'
   for share;

  if not found then
    raise exception 'Save your Nigerian bank details before requesting a withdrawal.' using errcode = '23514';
  end if;

  -- Lock reward rows in a stable order before reading the spendable amount.
  perform l.id
    from public.social_reward_ledger l
   where l.member_id = v_member_id
     and l.entry_status = 'available'
   order by l.id
   for update;

  select coalesce(sum(l.amount_ngn),0)
    into v_ledger_balance
    from public.social_reward_ledger l
   where l.member_id = v_member_id
     and l.entry_status = 'available';

  select coalesce(sum(w.amount_ngn),0)
    into v_reserved
    from public.social_reward_withdrawal_requests w
   where w.member_id = v_member_id
     and w.status in ('pending','paid');

  v_available := v_ledger_balance - v_reserved;

  if p_amount_ngn > v_available then
    raise exception 'Your withdrawal amount is higher than your available wallet balance of ₦% .',
      to_char(greatest(v_available,0), 'FM999,999,999,990')
      using errcode = '22023';
  end if;

  v_fee := round(p_amount_ngn * 0.10)::integer;
  v_transfer := p_amount_ngn - v_fee;

  insert into public.social_reward_withdrawal_requests (
    member_id, bank_name, account_name, account_number,
    amount_ngn, fee_ngn, transfer_amount_ngn, request_date_lagos, status, created_at
  ) values (
    v_member_id, v_bank_name, v_account_name, v_account_number,
    p_amount_ngn, v_fee, v_transfer, v_lagos_date, 'pending', v_now
  )
  returning * into v_request;

  return jsonb_build_object(
    'id', v_request.id,
    'amount_ngn', v_request.amount_ngn,
    'fee_ngn', v_request.fee_ngn,
    'transfer_amount_ngn', v_request.transfer_amount_ngn,
    'status', v_request.status,
    'created_at', v_request.created_at,
    'available_balance_ngn', v_available - p_amount_ngn
  );
end;
$function$;

create or replace function public.admin_review_social_reward_withdrawal(
  p_withdrawal_id uuid,
  p_decision text,
  p_transfer_reference text default null,
  p_rejection_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_request public.social_reward_withdrawal_requests%rowtype;
  v_decision text := lower(btrim(coalesce(p_decision,'')));
  v_reference text := btrim(coalesce(p_transfer_reference,''));
  v_reason text := btrim(coalesce(p_rejection_reason,''));
  v_reviewed_at timestamptz := clock_timestamp();
begin
  if v_actor is null or not private.social_rewards_is_staff() then
    raise exception 'Only authorized MY Neighbour Owner/Admin staff can review withdrawals.' using errcode = '42501';
  end if;

  select * into v_request
    from public.social_reward_withdrawal_requests
   where id = p_withdrawal_id
   for update;

  if not found then
    raise exception 'Withdrawal request not found.' using errcode = 'P0002';
  end if;

  if v_request.member_id = v_actor then
    raise exception 'You cannot approve or reject your own withdrawal request.' using errcode = '42501';
  end if;

  if v_request.status <> 'pending' then
    raise exception 'This withdrawal request has already been reviewed.' using errcode = '40001';
  end if;

  if v_decision = 'approve' then
    if v_reference = '' then
      raise exception 'A bank transfer reference is required before approval.' using errcode = '22023';
    end if;

    update public.social_reward_withdrawal_requests
       set status = 'paid',
           transfer_reference = v_reference,
           reviewed_by = v_actor,
           reviewed_at = v_reviewed_at
     where id = p_withdrawal_id
     returning * into v_request;
  elsif v_decision = 'reject' then
    if length(v_reason) < 5 then
      raise exception 'Enter a rejection reason of at least 5 characters.' using errcode = '22023';
    end if;

    update public.social_reward_withdrawal_requests
       set status = 'rejected',
           fee_ngn = 0,
           transfer_amount_ngn = 0,
           rejection_reason = v_reason,
           reviewed_by = v_actor,
           reviewed_at = v_reviewed_at
     where id = p_withdrawal_id
     returning * into v_request;
    -- Rejected amounts are excluded from the reserved-balance calculation,
    -- returning the full gross amount to the member without a fee.
  else
    raise exception 'Choose approve or reject.' using errcode = '22023';
  end if;

  return jsonb_build_object(
    'id', v_request.id,
    'member_id', v_request.member_id,
    'status', v_request.status,
    'amount_ngn', v_request.amount_ngn,
    'fee_ngn', case when v_request.status = 'rejected' then 0 else v_request.fee_ngn end,
    'transfer_amount_ngn', v_request.transfer_amount_ngn,
    'transfer_reference', v_request.transfer_reference,
    'rejection_reason', v_request.rejection_reason,
    'reviewed_at', v_request.reviewed_at
  );
end;
$function$;

create or replace function public.admin_change_social_reward_member_bank_account(
  p_member_id uuid,
  p_bank_name text,
  p_account_name text,
  p_account_number text,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_old public.social_reward_member_bank_accounts%rowtype;
  v_new_bank text := btrim(coalesce(p_bank_name,''));
  v_new_name text := btrim(coalesce(p_account_name,''));
  v_new_number text := btrim(coalesce(p_account_number,''));
  v_reason text := btrim(coalesce(p_reason,''));
  v_changed_at timestamptz := clock_timestamp();
  v_change_id uuid;
begin
  if v_actor is null or not private.social_rewards_is_staff() then
    raise exception 'Only authorized MY Neighbour Owner/Admin staff can change member bank details.' using errcode = '42501';
  end if;
  if p_member_id is null or v_new_bank = '' or v_new_name = '' or v_new_number !~ '^[0-9]{10}$' then
    raise exception 'Enter a bank name, account name and valid 10-digit account number.' using errcode = '22023';
  end if;
  if length(v_reason) < 5 then
    raise exception 'Enter the member request/reason for changing these bank details.' using errcode = '22023';
  end if;

  select * into v_old
    from public.social_reward_member_bank_accounts
   where user_id = p_member_id
   for update;

  if not found then
    raise exception 'This member has no saved bank details to change.' using errcode = 'P0002';
  end if;

  update public.social_reward_member_bank_accounts
     set bank_name = v_new_bank,
         account_name = v_new_name,
         account_number = v_new_number,
         updated_at = v_changed_at,
         locked_at = coalesce(locked_at, v_changed_at)
   where user_id = p_member_id;

  insert into public.social_reward_member_bank_account_changes (
    member_id, old_bank_name, old_account_name, old_account_number,
    new_bank_name, new_account_name, new_account_number, reason, changed_by, changed_at
  ) values (
    p_member_id, v_old.bank_name, v_old.account_name, v_old.account_number,
    v_new_bank, v_new_name, v_new_number, v_reason, v_actor, v_changed_at
  ) returning id into v_change_id;

  return jsonb_build_object('change_id',v_change_id,'member_id',p_member_id,'changed_at',v_changed_at);
end;
$function$;

-- The legacy manual payout action must not pay a member's rewards after
-- any withdrawal has been reserved or paid through the new withdrawal flow.
create or replace function public.admin_record_social_reward_payout(
  p_entry_ids uuid[],
  p_payout_reference text
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_reference text := btrim(coalesce(p_payout_reference, ''));
  v_paid_at timestamptz := clock_timestamp();
  v_requested_count integer;
  v_locked_count integer;
  v_member_count integer;
  v_member_id uuid;
  v_total numeric;
  v_updated_count integer;
  v_bank_account_user_id uuid;
begin
  if v_actor is null or not private.social_rewards_is_staff() then
    raise exception 'Only authorized MY Neighbour Owner/Admin staff can record member payouts.'
      using errcode = '42501';
  end if;

  if p_entry_ids is null or cardinality(p_entry_ids) = 0 then
    raise exception 'Select at least one unpaid reward entry.' using errcode = '22023';
  end if;
  if v_reference = '' then
    raise exception 'A bank transfer reference is required.' using errcode = '22023';
  end if;

  select count(distinct x.id)::integer into v_requested_count
    from unnest(p_entry_ids) as x(id);
  if v_requested_count <> cardinality(p_entry_ids) then
    raise exception 'The payout contains duplicate reward entry IDs.' using errcode = '22023';
  end if;

  perform l.id
    from public.social_reward_ledger l
   where l.id = any(p_entry_ids)
   order by l.id
   for update;

  select count(*)::integer, count(distinct l.member_id)::integer, coalesce(sum(l.amount_ngn),0)
    into v_locked_count, v_member_count, v_total
    from public.social_reward_ledger l
   where l.id = any(p_entry_ids)
     and l.entry_status = 'available';

  if v_locked_count <> v_requested_count then
    raise exception 'The payout could not be completed: one or more selected rewards are missing or no longer unpaid. No entries were changed.' using errcode = '40001';
  end if;
  if v_member_count <> 1 then
    raise exception 'A payout batch must contain rewards for exactly one member.' using errcode = '22023';
  end if;

  select l.member_id into v_member_id
    from public.social_reward_ledger l
   where l.id = any(p_entry_ids)
     and l.entry_status = 'available'
   order by l.member_id
   limit 1;

  if exists (
    select 1 from public.social_reward_withdrawal_requests w
     where w.member_id = v_member_id and w.status in ('pending','paid')
  ) then
    raise exception 'This member is using the withdrawal request system. Do not record a separate manual reward payout.' using errcode = '23514';
  end if;

  select a.user_id into v_bank_account_user_id
    from public.social_reward_member_bank_accounts a
   where a.user_id = v_member_id
     and nullif(btrim(a.bank_name),'') is not null
     and nullif(btrim(a.account_name),'') is not null
     and a.account_number ~ '^[0-9]{10}$'
   for share;

  if not found then
    raise exception 'The member must save valid bank details before a payout can be recorded. No reward entries were changed.' using errcode = '23514';
  end if;

  update public.social_reward_ledger l
     set entry_status = 'paid',
         payout_reference = v_reference,
         paid_at = v_paid_at,
         paid_by = v_actor
   where l.id = any(p_entry_ids)
     and l.entry_status = 'available';

  get diagnostics v_updated_count = row_count;
  if v_updated_count <> v_requested_count then
    raise exception 'The payout update was incomplete. The transaction has been cancelled.' using errcode = '40001';
  end if;

  return jsonb_build_object('paid_count',v_updated_count,'paid_total_ngn',v_total,'member_id',v_member_id,'paid_at',v_paid_at);
end;
$function$;

revoke all on function public.request_social_reward_withdrawal(integer) from public, anon;
revoke all on function public.admin_review_social_reward_withdrawal(uuid,text,text,text) from public, anon;
revoke all on function public.admin_change_social_reward_member_bank_account(uuid,text,text,text,text) from public, anon;
-- This older all-at-once payout RPC is not used by the current member page.
-- Disable it so it cannot bypass withdrawal reservations.
revoke all on function public.admin_pay_social_rewards(uuid,text) from public, anon, authenticated;

revoke all on function public.admin_record_social_reward_payout(uuid[],text) from public, anon;

grant execute on function public.request_social_reward_withdrawal(integer) to authenticated;
grant execute on function public.admin_review_social_reward_withdrawal(uuid,text,text,text) to authenticated;
grant execute on function public.admin_change_social_reward_member_bank_account(uuid,text,text,text,text) to authenticated;
grant execute on function public.admin_record_social_reward_payout(uuid[],text) to authenticated;

notify pgrst, 'reload schema';
