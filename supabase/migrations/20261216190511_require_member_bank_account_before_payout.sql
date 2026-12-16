-- Require a saved member payout account in the database before recording a manual payout.
-- This check belongs in the privileged RPC because SECURITY DEFINER bypasses RLS policies.

create or replace function public.admin_record_social_reward_payout(
  p_entry_ids uuid[],
  p_payout_reference text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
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
    raise exception 'Select at least one unpaid reward entry.'
      using errcode = '22023';
  end if;

  if v_reference = '' then
    raise exception 'A bank transfer reference is required.'
      using errcode = '22023';
  end if;

  select count(distinct x.id)::integer
    into v_requested_count
    from unnest(p_entry_ids) as x(id);

  if v_requested_count <> cardinality(p_entry_ids) then
    raise exception 'The payout contains duplicate reward entry IDs.'
      using errcode = '22023';
  end if;

  perform l.id
    from public.social_reward_ledger as l
   where l.id = any(p_entry_ids)
   order by l.id
   for update;

  select count(*)::integer,
         count(distinct l.member_id)::integer,
         coalesce(sum(l.amount_ngn), 0)
    into v_locked_count, v_member_count, v_total
    from public.social_reward_ledger as l
   where l.id = any(p_entry_ids)
     and l.entry_status = 'available';

  if v_locked_count <> v_requested_count then
    raise exception 'The payout could not be completed: one or more selected rewards are missing or no longer unpaid. No entries were changed.'
      using errcode = '40001';
  end if;

  if v_member_count <> 1 then
    raise exception 'A payout batch must contain rewards for exactly one member.'
      using errcode = '22023';
  end if;

  -- PostgreSQL 17 does not define min(uuid); select the sole member after
  -- the distinct-member count above has proved that exactly one exists.
  select l.member_id
    into v_member_id
    from public.social_reward_ledger as l
   where l.id = any(p_entry_ids)
     and l.entry_status = 'available'
   order by l.member_id
   limit 1;

  -- Lock the saved bank-account row so it cannot be changed or removed mid-payout.
  select a.user_id
    into v_bank_account_user_id
    from public.social_reward_member_bank_accounts as a
   where a.user_id = v_member_id
     and nullif(btrim(a.bank_name), '') is not null
     and nullif(btrim(a.account_name), '') is not null
     and a.account_number ~ '^[0-9]{10}$'
   for share;

  if not found then
    raise exception 'The member must save valid bank details before a payout can be recorded. No reward entries were changed.'
      using errcode = '23514';
  end if;

  update public.social_reward_ledger as l
     set entry_status = 'paid',
         payout_reference = v_reference,
         paid_at = v_paid_at,
         paid_by = v_actor
   where l.id = any(p_entry_ids)
     and l.entry_status = 'available';

  get diagnostics v_updated_count = row_count;

  if v_updated_count <> v_requested_count then
    raise exception 'The payout update was incomplete. The transaction has been cancelled.'
      using errcode = '40001';
  end if;

  return jsonb_build_object(
    'paid_count', v_updated_count,
    'paid_total_ngn', v_total,
    'member_id', v_member_id,
    'paid_at', v_paid_at
  );
end;
$function$;

revoke all on function public.admin_record_social_reward_payout(uuid[], text) from public, anon;
grant execute on function public.admin_record_social_reward_payout(uuid[], text) to authenticated;
