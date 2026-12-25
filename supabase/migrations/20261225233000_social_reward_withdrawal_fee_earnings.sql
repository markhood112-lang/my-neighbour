alter table public.social_reward_platform_earnings
  add column if not exists entry_type text not null default 'campaign_earning',
  add column if not exists withdrawal_request_id uuid;

alter table public.social_reward_platform_earnings
  alter column campaign_id drop not null,
  alter column submission_id drop not null;

alter table public.social_reward_platform_earnings
  add constraint social_reward_platform_earnings_withdrawal_request_id_fkey
  foreign key (withdrawal_request_id)
  references public.social_reward_withdrawal_requests(id)
  on delete restrict;

alter table public.social_reward_platform_earnings
  add constraint social_reward_platform_earnings_entry_type_check
  check (entry_type in ('campaign_earning','withdrawal_fee'));

create unique index social_reward_platform_earnings_withdrawal_request_uidx
  on public.social_reward_platform_earnings(withdrawal_request_id)
  where withdrawal_request_id is not null;

create or replace function public.admin_review_social_reward_withdrawal(
  p_withdrawal_id uuid,
  p_decision text,
  p_transfer_reference text default null,
  p_rejection_reason text default null
) returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_req public.social_reward_withdrawal_requests%rowtype;
  v_decision text := lower(btrim(coalesce(p_decision,'')));
  v_ref text := btrim(coalesce(p_transfer_reference,''));
  v_reason text := btrim(coalesce(p_rejection_reason,''));
begin
  if v_actor is null or not private.social_rewards_is_staff() then
    raise exception 'Only authorized staff can review withdrawals.' using errcode='42501';
  end if;
  select * into v_req from public.social_reward_withdrawal_requests
    where id=p_withdrawal_id for update;
  if not found then raise exception 'Withdrawal not found.' using errcode='P0002'; end if;
  if v_req.status='paid' and v_decision='approve' then
    return jsonb_build_object('id',v_req.id,'status',v_req.status,
      'amount_ngn',v_req.amount_ngn,'fee_ngn',v_req.fee_ngn,
      'available_balance_ngn',public.social_reward_available_balance(v_req.member_id),
      'fee_earning_created',false);
  end if;
  if v_req.status<>'pending' then
    raise exception 'Pending withdrawal not found.' using errcode='40001';
  end if;
  if v_req.member_id=v_actor then
    raise exception 'You cannot review your own withdrawal.' using errcode='42501';
  end if;
  if v_decision='approve' then
    if v_ref='' then raise exception 'Transfer reference required.' using errcode='22023'; end if;
    update public.social_reward_withdrawal_allocations
      set allocation_status='paid',settled_at=clock_timestamp()
      where withdrawal_id=v_req.id and allocation_status='reserved';
    update public.social_reward_withdrawal_requests
      set status='paid',transfer_reference=v_ref,reviewed_by=v_actor,
          reviewed_at=clock_timestamp()
      where id=v_req.id returning * into v_req;
    update public.social_reward_ledger l
      set entry_status='paid',payout_reference=v_ref,paid_at=clock_timestamp(),paid_by=v_actor
      where l.id in (
        select a.reward_entry_id from public.social_reward_withdrawal_allocations a
        where a.withdrawal_id=v_req.id and a.allocation_status='paid'
      )
      and l.entry_status='available'
      and (
        select coalesce(sum(a2.allocated_amount_ngn),0)
        from public.social_reward_withdrawal_allocations a2
        where a2.reward_entry_id=l.id and a2.allocation_status='paid'
      ) + (
        select coalesce(sum(o.amount_ngn),0)
        from public.social_reward_debt_offsets o where o.reward_entry_id=l.id
      ) >= l.amount_ngn;
    if coalesce(v_req.fee_ngn,0)>0 then
      insert into public.social_reward_platform_earnings
        (campaign_id,submission_id,amount_ngn,entry_type,withdrawal_request_id)
      values (null,null,v_req.fee_ngn,'withdrawal_fee',v_req.id)
      on conflict (withdrawal_request_id)
        where withdrawal_request_id is not null do nothing;
    end if;
  elsif v_decision='reject' then
    if length(v_reason)<5 then
      raise exception 'Rejection reason must be at least 5 characters.' using errcode='22023';
    end if;
    update public.social_reward_withdrawal_allocations
      set allocation_status='released',settled_at=clock_timestamp()
      where withdrawal_id=v_req.id and allocation_status='reserved';
    update public.social_reward_withdrawal_requests
      set status='rejected',fee_ngn=0,transfer_amount_ngn=0,
          rejection_reason=v_reason,reviewed_by=v_actor,reviewed_at=clock_timestamp()
      where id=v_req.id returning * into v_req;
  else
    raise exception 'Choose approve or reject.' using errcode='22023';
  end if;
  return jsonb_build_object('id',v_req.id,'status',v_req.status,
    'amount_ngn',v_req.amount_ngn,'fee_ngn',v_req.fee_ngn,
    'available_balance_ngn',public.social_reward_available_balance(v_req.member_id));
end
$function$;
