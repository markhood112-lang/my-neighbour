
create unique index if not exists social_reward_manual_payout_reference_uidx on public.social_reward_manual_payouts(payout_reference);

create or replace function public.admin_record_social_reward_payout(
 p_member_id uuid,p_amount_ngn numeric,p_payout_reference text,p_bank_reference_note text default null
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid();v_ref text:=btrim(coalesce(p_payout_reference,''));v_payout uuid;
 v_bank public.social_reward_member_bank_accounts%rowtype;v_left numeric:=p_amount_ngn;v_take numeric;
 v_entry record;v_alloc_count integer:=0;v_paid numeric:=0;
begin
 if v_actor is null or not private.social_rewards_is_staff() then raise exception 'Only authorized Owner/Admin staff can record payouts.' using errcode='42501';end if;
 if p_member_id is null or p_amount_ngn is null or p_amount_ngn<=0 or p_amount_ngn<>trunc(p_amount_ngn) or v_ref='' then raise exception 'Member, whole-naira payout amount and bank reference are required.' using errcode='22023';end if;
 if length(v_ref)>200 or (p_bank_reference_note is not null and length(p_bank_reference_note)>1000) then raise exception 'Payout reference or note is too long.' using errcode='22023';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_member_id::text,812));
 if p_amount_ngn>public.social_reward_available_balance(p_member_id) then raise exception 'Payout exceeds member available balance.' using errcode='22023';end if;
 select * into v_bank from public.social_reward_member_bank_accounts where user_id=p_member_id and account_number ~ '^[0-9]{10}$' for share;
 if not found then raise exception 'The member must save valid bank details before a payout can be recorded.' using errcode='23514';end if;
 insert into public.social_reward_manual_payouts(admin_id,member_id,amount_ngn,bank_name,account_name,account_number,payout_reference,bank_reference_note)
 values(v_actor,p_member_id,p_amount_ngn,v_bank.bank_name,v_bank.account_name,v_bank.account_number,v_ref,nullif(btrim(p_bank_reference_note),'')) returning id into v_payout;
 for v_entry in
  select l.id,l.amount_ngn,
   coalesce((select sum(a.allocated_amount_ngn) from public.social_reward_withdrawal_allocations a where a.reward_entry_id=l.id and a.allocation_status in ('reserved','paid','reversed')),0)
   +coalesce((select sum(o.amount_ngn) from public.social_reward_debt_offsets o where o.reward_entry_id=l.id),0)
   +coalesce((select sum(x.amount_ngn) from public.social_reward_adjustment_entries x where x.submission_id=l.submission_id and x.adjustment_type='earner_reversal'),0) consumed
  from public.social_reward_ledger l where l.member_id=p_member_id order by l.created_at,l.id for update
 loop
  exit when v_left<=0;v_take:=least(v_left,greatest(v_entry.amount_ngn-v_entry.consumed,0));
  if v_take>0 then
   insert into public.social_reward_withdrawal_allocations(source_type,manual_payout_id,reward_entry_id,member_id,allocated_amount_ngn,allocation_status,settled_at)
   values('manual_payout',v_payout,v_entry.id,p_member_id,v_take,'paid',clock_timestamp());
   v_left:=v_left-v_take;v_paid:=v_paid+v_take;v_alloc_count:=v_alloc_count+1;
  end if;
 end loop;
 if v_left>0 then raise exception 'FIFO allocation could not cover the requested payout.' using errcode='40001';end if;
 update public.social_reward_ledger l set entry_status='paid',payout_reference=v_ref,paid_at=clock_timestamp(),paid_by=v_actor
 where l.member_id=p_member_id and l.entry_status='available'
 and (select coalesce(sum(a.allocated_amount_ngn),0) from public.social_reward_withdrawal_allocations a where a.reward_entry_id=l.id and a.allocation_status='paid')
   +(select coalesce(sum(o.amount_ngn),0) from public.social_reward_debt_offsets o where o.reward_entry_id=l.id)>=l.amount_ngn;
 return jsonb_build_object('manual_payout_id',v_payout,'member_id',p_member_id,'paid_ngn',v_paid,'allocation_count',v_alloc_count,'available_balance_ngn',public.social_reward_available_balance(p_member_id));
end $$;

drop trigger if exists social_reward_manual_payouts_audit on public.social_reward_manual_payouts;
create trigger social_reward_manual_payouts_audit after insert or update or delete on public.social_reward_manual_payouts for each row execute function private.social_rewards_write_audit_log();
drop trigger if exists social_reward_withdrawal_allocations_audit on public.social_reward_withdrawal_allocations;
create trigger social_reward_withdrawal_allocations_audit after insert or update or delete on public.social_reward_withdrawal_allocations for each row execute function private.social_rewards_write_audit_log();
drop trigger if exists social_reward_member_debts_audit on public.social_reward_member_debts;
create trigger social_reward_member_debts_audit after insert or update or delete on public.social_reward_member_debts for each row execute function private.social_rewards_write_audit_log();
drop trigger if exists social_reward_debt_offsets_audit on public.social_reward_debt_offsets;
create trigger social_reward_debt_offsets_audit after insert or update or delete on public.social_reward_debt_offsets for each row execute function private.social_rewards_write_audit_log();
drop trigger if exists social_reward_adjustment_entries_audit on public.social_reward_adjustment_entries;
create trigger social_reward_adjustment_entries_audit after insert or update or delete on public.social_reward_adjustment_entries for each row execute function private.social_rewards_write_audit_log();
drop trigger if exists social_reward_unfollow_reports_audit on public.social_reward_unfollow_reports;
create trigger social_reward_unfollow_reports_audit after insert or update or delete on public.social_reward_unfollow_reports for each row execute function private.social_rewards_write_audit_log();
drop trigger if exists social_reward_member_warnings_audit on public.social_reward_member_warnings;
create trigger social_reward_member_warnings_audit after insert or update or delete on public.social_reward_member_warnings for each row execute function private.social_rewards_write_audit_log();
drop trigger if exists social_reward_member_notifications_audit on public.social_reward_member_notifications;
create trigger social_reward_member_notifications_audit after insert or update or delete on public.social_reward_member_notifications for each row execute function private.social_rewards_write_audit_log();
