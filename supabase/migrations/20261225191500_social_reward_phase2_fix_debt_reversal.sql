
create or replace function private.social_reward_apply_debt_offset()
returns trigger language plpgsql security definer set search_path=''
as $$
declare d record;v_remaining numeric:=new.amount_ngn;v_offset numeric;
begin
 if new.entry_status not in ('available','paid') then return new;end if;
 perform 1 from public.social_reward_member_debts x where x.member_id=new.member_id order by x.created_at,x.id for update;
 for d in
  select x.id,x.debt_amount_ngn-coalesce((select sum(o.amount_ngn) from public.social_reward_debt_offsets o where o.debt_id=x.id),0) due
  from public.social_reward_member_debts x
  where x.member_id=new.member_id
  and x.debt_amount_ngn>coalesce((select sum(o.amount_ngn) from public.social_reward_debt_offsets o where o.debt_id=x.id),0)
  order by x.created_at,x.id
 loop
  exit when v_remaining<=0;
  v_offset:=least(v_remaining,d.due);
  insert into public.social_reward_debt_offsets(debt_id,reward_entry_id,member_id,amount_ngn)
  values(d.id,new.id,new.member_id,v_offset) on conflict(debt_id,reward_entry_id) do nothing;
  if found then v_remaining:=v_remaining-v_offset;end if;
 end loop;
 return new;
end $$;

create or replace function public.admin_review_social_reward_unfollow_report(p_report_id uuid,p_decision text,p_admin_note text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid();r public.social_reward_unfollow_reports%rowtype;s public.social_reward_submissions%rowtype;c public.social_reward_campaigns%rowtype;
 v_decision text:=lower(btrim(coalesce(p_decision,'')));l public.social_reward_ledger%rowtype;v_paid numeric;v_unpaid numeric;v_debt numeric;v_warn int;v_ref public.social_reward_ledger%rowtype;v_platform numeric;w record;v_remaining numeric;
begin
 if v_actor is null or not private.social_rewards_is_staff() then raise exception 'Only Owner/Admin staff can review reports.' using errcode='42501';end if;
 select * into r from public.social_reward_unfollow_reports where id=p_report_id for update;
 if not found then raise exception 'Report not found.' using errcode='P0002';end if;
 if r.status<>'open' then return jsonb_build_object('report_id',r.id,'status',r.status,'already_reviewed',true);end if;
 select * into s from public.social_reward_submissions where id=r.submission_id for update;
 select * into c from public.social_reward_campaigns where id=r.campaign_id for update;
 if v_decision='dismiss' then
  update public.social_reward_unfollow_reports set status='dismissed',admin_id=v_actor,admin_note=nullif(btrim(p_admin_note),''),reviewed_at=clock_timestamp() where id=r.id;
  insert into public.social_reward_advertiser_report_flags(advertiser_id,dismissed_report_count) values(r.advertiser_id,1)
   on conflict(advertiser_id) do update set dismissed_report_count=public.social_reward_advertiser_report_flags.dismissed_report_count+1;
  update public.social_reward_advertiser_report_flags set flagged_at=coalesce(flagged_at,clock_timestamp()) where advertiser_id=r.advertiser_id and dismissed_report_count>=3;
  return jsonb_build_object('report_id',r.id,'status','dismissed','earner_penalty',0);
 elsif v_decision<>'confirm' then raise exception 'Choose confirm or dismiss.' using errcode='22023';end if;
 update public.social_reward_unfollow_reports set status='confirmed',admin_id=v_actor,admin_note=nullif(btrim(p_admin_note),''),reviewed_at=clock_timestamp() where id=r.id;
 select * into l from public.social_reward_ledger where submission_id=s.id for update;
 if found then
  select coalesce(sum(a.allocated_amount_ngn),0) into v_paid from public.social_reward_withdrawal_allocations a where a.reward_entry_id=l.id and a.allocation_status='paid';
  select v_paid+coalesce(sum(o.amount_ngn),0) into v_paid from public.social_reward_debt_offsets o where o.reward_entry_id=l.id;
  for w in select distinct withdrawal_id from public.social_reward_withdrawal_allocations where reward_entry_id=l.id and allocation_status='reserved' and withdrawal_id is not null loop
   update public.social_reward_withdrawal_allocations set allocation_status='released',settled_at=clock_timestamp()
    where withdrawal_id=w.withdrawal_id and reward_entry_id=l.id and allocation_status='reserved';
   select coalesce(sum(allocated_amount_ngn),0) into v_remaining from public.social_reward_withdrawal_allocations where withdrawal_id=w.withdrawal_id and allocation_status='reserved';
   if v_remaining<1000 then
    update public.social_reward_withdrawal_allocations set allocation_status='released',settled_at=clock_timestamp() where withdrawal_id=w.withdrawal_id and allocation_status='reserved';
    update public.social_reward_withdrawal_requests set status='rejected',fee_ngn=0,transfer_amount_ngn=0,rejection_reason='Cancelled due to confirmed unfollow reversal',reviewed_at=clock_timestamp()
     where id=w.withdrawal_id and status='pending';
   else
    update public.social_reward_withdrawal_requests set amount_ngn=v_remaining::integer,fee_ngn=round(v_remaining*.10)::integer,transfer_amount_ngn=v_remaining::integer-round(v_remaining*.10)::integer
     where id=w.withdrawal_id and status='pending';
   end if;
  end loop;
  v_debt:=least(v_paid,l.amount_ngn);v_unpaid:=greatest(l.amount_ngn-v_paid,0);
  if v_unpaid>0 then
   insert into public.social_reward_adjustment_entries(submission_id,member_id,adjustment_type,amount_ngn,original_amount_ngn)
   values(s.id,s.member_id,'earner_reversal',v_unpaid,l.amount_ngn);
  end if;
  if v_debt>0 then insert into public.social_reward_member_debts(member_id,source_submission_id,reward_entry_id,debt_amount_ngn,created_by)
   values(s.member_id,s.id,l.id,v_debt,v_actor);end if;
  update public.social_reward_ledger set entry_status=case when v_unpaid=l.amount_ngn then 'reversed' else 'paid' end,
   payout_reference=case when v_paid>0 then coalesce(payout_reference,'UNFOLLOW-REVERSAL') else payout_reference end,
   paid_at=case when v_paid>0 then coalesce(paid_at,clock_timestamp()) else paid_at end,
   paid_by=case when v_paid>0 then coalesce(paid_by,v_actor) else paid_by end
   where id=l.id and (v_unpaid=l.amount_ngn or v_paid>=l.amount_ngn);
  select amount_ngn into v_platform from public.social_reward_platform_earnings where submission_id=s.id;
  if coalesce(v_platform,0)>0 then
   insert into public.social_reward_adjustment_entries(submission_id,member_id,adjustment_type,amount_ngn,original_amount_ngn)
   values(s.id,c.advertiser_id,'platform_reversal',v_platform,v_platform);
  end if;
  select * into v_ref from public.social_reward_ledger where referral_submission_id=s.id for update;
  if found then
   select coalesce(sum(a.allocated_amount_ngn),0) into v_paid from public.social_reward_withdrawal_allocations a where a.reward_entry_id=v_ref.id and a.allocation_status='paid';
   select v_paid+coalesce(sum(o.amount_ngn),0) into v_paid from public.social_reward_debt_offsets o where o.reward_entry_id=v_ref.id;
   v_unpaid:=greatest(v_ref.amount_ngn-v_paid,0);
   if v_unpaid>0 then insert into public.social_reward_adjustment_entries(submission_id,member_id,adjustment_type,amount_ngn,original_amount_ngn)
    values(s.id,v_ref.member_id,'referral_reversal',v_unpaid,v_ref.amount_ngn);end if;
   if v_paid>0 then insert into public.social_reward_member_debts(member_id,source_submission_id,reward_entry_id,debt_amount_ngn,created_by)
    values(v_ref.member_id,s.id,v_ref.id,v_paid,v_actor) on conflict(reward_entry_id) do nothing;end if;
   update public.social_reward_ledger set entry_status=case when v_unpaid=v_ref.amount_ngn then 'reversed' else 'paid' end,
    payout_reference=case when v_paid>0 then coalesce(payout_reference,'UNFOLLOW-REVERSAL') else payout_reference end,
    paid_at=case when v_paid>0 then coalesce(paid_at,clock_timestamp()) else paid_at end,
    paid_by=case when v_paid>0 then coalesce(paid_by,v_actor) else paid_by end
    where id=v_ref.id and (v_unpaid=v_ref.amount_ngn or v_paid>=v_ref.amount_ngn);
  end if;
  insert into public.social_reward_member_warnings(member_id,report_id,warning_number)
  select s.member_id,r.id,coalesce(max(warning_number),0)+1 from public.social_reward_member_warnings where member_id=s.member_id;
  select max(warning_number) into v_warn from public.social_reward_member_warnings where member_id=s.member_id;
  if v_warn>=3 then insert into public.social_reward_member_bans(member_id,warning_count) values(s.member_id,v_warn)
   on conflict(member_id) do update set warning_count=excluded.warning_count,lifted_at=null,lifted_by=null,lift_reason=null;end if;
  if c.status='completed' and c.funding_status='funded' and c.approved_completions>=c.max_completions then
   update public.social_reward_campaigns set approved_completions=greatest(approved_completions-1,0),status='active' where id=c.id;
  else update public.social_reward_campaigns set approved_completions=greatest(approved_completions-1,0) where id=c.id;end if;
 end if;
 return jsonb_build_object('report_id',r.id,'status','confirmed','warning_count',coalesce(v_warn,0),'earner_debt_ngn',coalesce(v_debt,0),'earner_reversed_ngn',coalesce(v_unpaid,0));
end $$;
