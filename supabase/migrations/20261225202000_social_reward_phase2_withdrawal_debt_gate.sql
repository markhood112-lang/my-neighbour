
create or replace function public.request_social_reward_withdrawal(p_amount_ngn integer)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_member uuid:=auth.uid();v_now timestamptz:=clock_timestamp();v_lagos timestamp without time zone;v_date date;v_bank public.social_reward_member_bank_accounts%rowtype;
 v_request public.social_reward_withdrawal_requests%rowtype;v_left numeric:=p_amount_ngn;v_take numeric;v_fee integer;v_transfer integer;e record;v_count int:=0;
begin
 if v_member is null or not exists(select 1 from public.member_profiles where user_id=v_member and lower(membership_status)='active') then raise exception 'Only active members can request withdrawal.' using errcode='42501';end if;
 if p_amount_ngn is null or p_amount_ngn<1000 then raise exception 'Minimum withdrawal is ₦1,000.' using errcode='22023';end if;
 perform pg_advisory_xact_lock(hashtextextended(v_member::text,0));
 if coalesce((select sum(d.debt_amount_ngn) from public.social_reward_member_debts d where d.member_id=v_member),0)>
    coalesce((select sum(o.amount_ngn) from public.social_reward_debt_offsets o where o.member_id=v_member),0) then raise exception 'Withdrawal is blocked while you have outstanding reward debt.' using errcode='23514';end if;
 v_lagos:=v_now at time zone 'Africa/Lagos';v_date:=v_lagos::date;
 if v_lagos::time<time '10:00' or v_lagos::time>=time '18:00' then raise exception 'Withdrawal is open daily from 10am to 6pm.' using errcode='22023';end if;
 if exists(select 1 from public.social_reward_withdrawal_requests where member_id=v_member and request_date_lagos=v_date) then raise exception 'You have already withdrawn today. Try again tomorrow.' using errcode='23505';end if;
 select * into v_bank from public.social_reward_member_bank_accounts where user_id=v_member and account_number ~ '^[0-9]{10}$' for share;
 if not found then raise exception 'Save valid bank details before requesting a withdrawal.' using errcode='23514';end if;
 if p_amount_ngn>public.social_reward_available_balance(v_member) then raise exception 'Withdrawal exceeds available balance.' using errcode='22023';end if;
 v_fee:=round(p_amount_ngn*.10)::integer;v_transfer:=p_amount_ngn-v_fee;
 insert into public.social_reward_withdrawal_requests(member_id,bank_name,account_name,account_number,amount_ngn,fee_ngn,transfer_amount_ngn,request_date_lagos,status,created_at)
 values(v_member,v_bank.bank_name,v_bank.account_name,v_bank.account_number,p_amount_ngn,v_fee,v_transfer,v_date,'pending',v_now) returning * into v_request;
 for e in select l.id,l.amount_ngn,
  coalesce((select sum(a.allocated_amount_ngn) from public.social_reward_withdrawal_allocations a where a.reward_entry_id=l.id and a.allocation_status in ('reserved','paid','reversed')),0)
  +coalesce((select sum(o.amount_ngn) from public.social_reward_debt_offsets o where o.reward_entry_id=l.id),0)
  +coalesce((select sum(x.amount_ngn) from public.social_reward_adjustment_entries x where x.submission_id=l.submission_id and x.adjustment_type='earner_reversal'),0) used
 from public.social_reward_ledger l where l.member_id=v_member order by l.created_at,l.id for update
 loop
  exit when v_left<=0;v_take:=least(v_left,greatest(e.amount_ngn-e.used,0));
  if v_take>0 then insert into public.social_reward_withdrawal_allocations(source_type,withdrawal_id,reward_entry_id,member_id,allocated_amount_ngn,allocation_status)
   values('withdrawal',v_request.id,e.id,v_member,v_take,'reserved');v_left:=v_left-v_take;v_count:=v_count+1;end if;
 end loop;
 if v_left>0 then raise exception 'FIFO allocation could not cover the requested withdrawal.' using errcode='40001';end if;
 return jsonb_build_object('id',v_request.id,'amount_ngn',p_amount_ngn,'fee_ngn',v_fee,'transfer_amount_ngn',v_transfer,'status','pending','available_balance_ngn',public.social_reward_available_balance(v_member));
end $$;
