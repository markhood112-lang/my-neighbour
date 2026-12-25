
create table if not exists public.social_reward_manual_payouts (
 id uuid primary key default gen_random_uuid(),
 admin_id uuid not null references auth.users(id),
 member_id uuid not null references auth.users(id),
 amount_ngn numeric(12,2) not null check(amount_ngn>0),
 bank_name text,
 account_name text,
 account_number text,
 payout_reference text not null check(length(btrim(payout_reference)) between 1 and 200),
 bank_reference_note text,
 created_at timestamptz not null default clock_timestamp()
);
create table if not exists public.social_reward_withdrawal_allocations (
 id uuid primary key default gen_random_uuid(),
 source_type text not null check(source_type in ('withdrawal','manual_payout')),
 withdrawal_id uuid references public.social_reward_withdrawal_requests(id) on delete restrict,
 manual_payout_id uuid references public.social_reward_manual_payouts(id) on delete restrict,
 reward_entry_id uuid not null references public.social_reward_ledger(id) on delete restrict,
 member_id uuid not null references auth.users(id) on delete restrict,
 allocated_amount_ngn numeric(12,2) not null check(allocated_amount_ngn>0),
 allocation_status text not null check(allocation_status in ('reserved','paid','released','reversed')),
 created_at timestamptz not null default clock_timestamp(),
 settled_at timestamptz,
 constraint social_reward_allocation_source_check check (
  (source_type='withdrawal' and withdrawal_id is not null and manual_payout_id is null)
  or (source_type='manual_payout' and withdrawal_id is null and manual_payout_id is not null)
 )
);
create index if not exists social_reward_alloc_member_status_idx on public.social_reward_withdrawal_allocations(member_id,allocation_status);
create index if not exists social_reward_alloc_entry_status_idx on public.social_reward_withdrawal_allocations(reward_entry_id,allocation_status);
create unique index if not exists social_reward_alloc_withdrawal_entry_uidx on public.social_reward_withdrawal_allocations(withdrawal_id,reward_entry_id) where withdrawal_id is not null;
create table if not exists public.social_reward_member_debts (
 id uuid primary key default gen_random_uuid(),
 member_id uuid not null references auth.users(id) on delete restrict,
 source_submission_id uuid references public.social_reward_submissions(id) on delete restrict,
 reward_entry_id uuid references public.social_reward_ledger(id) on delete restrict,
 debt_amount_ngn numeric(12,2) not null check(debt_amount_ngn>0),
 created_at timestamptz not null default clock_timestamp(),
 created_by uuid references auth.users(id),
 unique(reward_entry_id)
);
create table if not exists public.social_reward_debt_offsets (
 id uuid primary key default gen_random_uuid(),
 debt_id uuid not null references public.social_reward_member_debts(id) on delete restrict,
 reward_entry_id uuid not null references public.social_reward_ledger(id) on delete restrict,
 member_id uuid not null references auth.users(id) on delete restrict,
 amount_ngn numeric(12,2) not null check(amount_ngn>0),
 created_at timestamptz not null default clock_timestamp(),
 unique(debt_id,reward_entry_id)
);
create table if not exists public.social_reward_adjustment_entries (
 id uuid primary key default gen_random_uuid(),
 submission_id uuid not null references public.social_reward_submissions(id) on delete restrict,
 member_id uuid not null references auth.users(id) on delete restrict,
 adjustment_type text not null check(adjustment_type in ('earner_reversal','referral_reversal','platform_reversal')),
 amount_ngn numeric(12,2) not null check(amount_ngn>0),
 original_amount_ngn numeric(12,2) not null check(original_amount_ngn>0),
 debt_created_ngn numeric(12,2) not null default 0 check(debt_created_ngn>=0),
 created_at timestamptz not null default clock_timestamp(),
 unique(submission_id,adjustment_type,member_id)
);
create table if not exists public.social_reward_unfollow_reports (
 id uuid primary key default gen_random_uuid(),
 submission_id uuid not null references public.social_reward_submissions(id) on delete restrict,
 campaign_id uuid not null references public.social_reward_campaigns(id) on delete restrict,
 advertiser_id uuid not null references auth.users(id) on delete restrict,
 earner_id uuid not null references auth.users(id) on delete restrict,
 reason text not null check(length(btrim(reason)) between 5 and 1000),
 evidence_path text not null,
 evidence_sha256 text not null check(evidence_sha256 ~ '^[0-9a-f]{64}$'),
 status text not null default 'open' check(status in ('open','confirmed','dismissed')),
 admin_id uuid references auth.users(id),
 admin_note text,
 created_at timestamptz not null default clock_timestamp(),
 reviewed_at timestamptz
);
create unique index if not exists social_reward_one_open_report_per_submission on public.social_reward_unfollow_reports(submission_id) where status='open';
create unique index if not exists social_reward_report_evidence_hash_uidx on public.social_reward_unfollow_reports(evidence_sha256);
create table if not exists public.social_reward_member_warnings (
 id uuid primary key default gen_random_uuid(),
 member_id uuid not null references auth.users(id) on delete restrict,
 report_id uuid not null unique references public.social_reward_unfollow_reports(id) on delete restrict,
 warning_number integer not null check(warning_number between 1 and 3),
 created_at timestamptz not null default clock_timestamp()
);
create table if not exists public.social_reward_member_bans (
 member_id uuid primary key references auth.users(id) on delete restrict,
 banned_at timestamptz not null default clock_timestamp(),
 warning_count integer not null default 3,
 lifted_at timestamptz,
 lifted_by uuid references auth.users(id),
 lift_reason text
);
create table if not exists public.social_reward_advertiser_report_flags (
 advertiser_id uuid primary key references auth.users(id) on delete restrict,
 dismissed_report_count integer not null default 0,
 flagged_at timestamptz
);
create table if not exists public.social_reward_member_notifications (
 id uuid primary key default gen_random_uuid(),
 member_id uuid not null references auth.users(id) on delete cascade,
 notification_type text not null,
 message text not null,
 report_id uuid references public.social_reward_unfollow_reports(id),
 created_at timestamptz not null default clock_timestamp(),
 read_at timestamptz
);

alter table public.social_reward_manual_payouts enable row level security;
alter table public.social_reward_withdrawal_allocations enable row level security;
alter table public.social_reward_member_debts enable row level security;
alter table public.social_reward_debt_offsets enable row level security;
alter table public.social_reward_adjustment_entries enable row level security;
alter table public.social_reward_unfollow_reports enable row level security;
alter table public.social_reward_member_warnings enable row level security;
alter table public.social_reward_member_bans enable row level security;
alter table public.social_reward_advertiser_report_flags enable row level security;
alter table public.social_reward_member_notifications enable row level security;

drop policy if exists social_reward_alloc_staff_read on public.social_reward_withdrawal_allocations;
create policy social_reward_alloc_staff_read on public.social_reward_withdrawal_allocations for select to authenticated using(member_id=auth.uid() or private.social_rewards_is_staff());
drop policy if exists social_reward_manual_payout_staff_read on public.social_reward_manual_payouts;
create policy social_reward_manual_payout_staff_read on public.social_reward_manual_payouts for select to authenticated using(member_id=auth.uid() or private.social_rewards_is_staff());
drop policy if exists social_reward_debts_owner_staff_read on public.social_reward_member_debts;
create policy social_reward_debts_owner_staff_read on public.social_reward_member_debts for select to authenticated using(member_id=auth.uid() or private.social_rewards_is_staff());
drop policy if exists social_reward_offsets_owner_staff_read on public.social_reward_debt_offsets;
create policy social_reward_offsets_owner_staff_read on public.social_reward_debt_offsets for select to authenticated using(member_id=auth.uid() or private.social_rewards_is_staff());
drop policy if exists social_reward_adjustments_owner_staff_read on public.social_reward_adjustment_entries;
create policy social_reward_adjustments_owner_staff_read on public.social_reward_adjustment_entries for select to authenticated using(member_id=auth.uid() or private.social_rewards_is_staff());
drop policy if exists social_reward_reports_party_staff_read on public.social_reward_unfollow_reports;
create policy social_reward_reports_party_staff_read on public.social_reward_unfollow_reports for select to authenticated using(advertiser_id=auth.uid() or earner_id=auth.uid() or private.social_rewards_is_staff());
drop policy if exists social_reward_warnings_owner_staff_read on public.social_reward_member_warnings;
create policy social_reward_warnings_owner_staff_read on public.social_reward_member_warnings for select to authenticated using(member_id=auth.uid() or private.social_rewards_is_staff());
drop policy if exists social_reward_bans_owner_staff_read on public.social_reward_member_bans;
create policy social_reward_bans_owner_staff_read on public.social_reward_member_bans for select to authenticated using(member_id=auth.uid() or private.social_rewards_is_staff());
drop policy if exists social_reward_report_flags_staff_read on public.social_reward_advertiser_report_flags;
create policy social_reward_report_flags_staff_read on public.social_reward_advertiser_report_flags for select to authenticated using(private.social_rewards_is_staff());
drop policy if exists social_reward_notifications_owner_read on public.social_reward_member_notifications;
create policy social_reward_notifications_owner_read on public.social_reward_member_notifications for select to authenticated using(member_id=auth.uid());

create or replace function public.social_reward_available_balance(p_member_id uuid)
returns numeric language sql stable security definer set search_path=''
as $$
 select greatest(coalesce((select sum(l.amount_ngn) from public.social_reward_ledger l where l.member_id=p_member_id),0)
  -coalesce((select sum(a.allocated_amount_ngn) from public.social_reward_withdrawal_allocations a where a.member_id=p_member_id and a.allocation_status in ('reserved','paid','reversed')),0)
  -coalesce((select sum(o.amount_ngn) from public.social_reward_debt_offsets o where o.member_id=p_member_id),0)
  -coalesce((select sum(r.amount_ngn) from public.social_reward_adjustment_entries r where r.member_id=p_member_id and r.adjustment_type in ('earner_reversal','referral_reversal')),0),0);
$$;
create or replace function private.social_reward_apply_debt_offset()
returns trigger language plpgsql security definer set search_path=''
as $$
declare d record; v_remaining numeric:=new.amount_ngn; v_offset numeric;
begin
 if new.entry_status not in ('available','paid') then return new; end if;
 for d in select x.id,x.debt_amount_ngn-coalesce(sum(o.amount_ngn),0) due
   from public.social_reward_member_debts x left join public.social_reward_debt_offsets o on o.debt_id=x.id
   where x.member_id=new.member_id group by x.id,x.debt_amount_ngn
   having x.debt_amount_ngn>coalesce(sum(o.amount_ngn),0) order by x.created_at,x.id for update of x
 loop
  exit when v_remaining<=0;
  v_offset:=least(v_remaining,d.due);
  insert into public.social_reward_debt_offsets(debt_id,reward_entry_id,member_id,amount_ngn)
  values(d.id,new.id,new.member_id,v_offset) on conflict(debt_id,reward_entry_id) do nothing;
  if found then v_remaining:=v_remaining-v_offset; end if;
 end loop;
 return new;
end $$;
drop trigger if exists social_reward_apply_debt_offset_after_insert on public.social_reward_ledger;
create trigger social_reward_apply_debt_offset_after_insert after insert on public.social_reward_ledger
for each row execute function private.social_reward_apply_debt_offset();

create or replace function public.admin_record_social_reward_payout(
 p_member_id uuid,p_amount_ngn numeric,p_payout_reference text,p_bank_reference_note text default null
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_ref text:=btrim(coalesce(p_payout_reference,'')); v_payout uuid;
 v_bank public.social_reward_member_bank_accounts%rowtype; v_left numeric:=p_amount_ngn; v_take numeric;
 v_entry record; v_alloc_count integer:=0; v_paid numeric:=0;
begin
 if v_actor is null or not private.social_rewards_is_staff() then raise exception 'Only authorized Owner/Admin staff can record payouts.' using errcode='42501'; end if;
 if p_member_id is null or p_amount_ngn is null or p_amount_ngn<=0 or v_ref='' then raise exception 'Member, positive payout amount and bank reference are required.' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_member_id::text,812));
 if p_amount_ngn>public.social_reward_available_balance(p_member_id) then raise exception 'Payout exceeds member available balance.' using errcode='22023'; end if;
 select * into v_bank from public.social_reward_member_bank_accounts where user_id=p_member_id for share;
 insert into public.social_reward_manual_payouts(admin_id,member_id,amount_ngn,bank_name,account_name,account_number,payout_reference,bank_reference_note)
 values(v_actor,p_member_id,p_amount_ngn,v_bank.bank_name,v_bank.account_name,v_bank.account_number,v_ref,nullif(btrim(p_bank_reference_note),'')) returning id into v_payout;
 for v_entry in
  select l.id,l.amount_ngn,coalesce((select sum(a.allocated_amount_ngn) from public.social_reward_withdrawal_allocations a where a.reward_entry_id=l.id and a.allocation_status in ('reserved','paid','reversed')),0)
    +coalesce((select sum(o.amount_ngn) from public.social_reward_debt_offsets o where o.reward_entry_id=l.id),0)
    +coalesce((select sum(x.amount_ngn) from public.social_reward_adjustment_entries x where x.submission_id=l.submission_id and x.adjustment_type='earner_reversal'),0) consumed
  from public.social_reward_ledger l where l.member_id=p_member_id order by l.created_at,l.id for update
 loop
  exit when v_left<=0;
  v_take:=least(v_left,greatest(v_entry.amount_ngn-v_entry.consumed,0));
  if v_take>0 then
   insert into public.social_reward_withdrawal_allocations(source_type,manual_payout_id,reward_entry_id,member_id,allocated_amount_ngn,allocation_status,settled_at)
   values('manual_payout',v_payout,v_entry.id,p_member_id,v_take,'paid',clock_timestamp());
   v_left:=v_left-v_take;v_paid:=v_paid+v_take;v_alloc_count:=v_alloc_count+1;
  end if;
 end loop;
 if v_left>0 then raise exception 'FIFO allocation could not cover the requested payout.' using errcode='40001'; end if;
 update public.social_reward_ledger l set entry_status='paid',payout_reference=v_ref,paid_at=clock_timestamp(),paid_by=v_actor
 where l.member_id=p_member_id and l.entry_status='available'
 and (select coalesce(sum(a.allocated_amount_ngn),0) from public.social_reward_withdrawal_allocations a where a.reward_entry_id=l.id and a.allocation_status='paid')
   + (select coalesce(sum(o.amount_ngn),0) from public.social_reward_debt_offsets o where o.reward_entry_id=l.id)
   >=l.amount_ngn;
 return jsonb_build_object('manual_payout_id',v_payout,'member_id',p_member_id,'paid_ngn',v_paid,'allocation_count',v_alloc_count,'available_balance_ngn',public.social_reward_available_balance(p_member_id));
end $$;

create or replace function public.request_social_reward_withdrawal(p_amount_ngn integer)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_member uuid:=auth.uid(); v_now timestamptz:=clock_timestamp(); v_local timestamp; v_date date; v_bank public.social_reward_member_bank_accounts%rowtype;
 v_request public.social_reward_withdrawal_requests%rowtype; v_left numeric:=p_amount_ngn; v_take numeric; v_fee integer; v_transfer integer; e record; v_count int:=0;
begin
 if v_member is null or not exists(select 1 from public.member_profiles where user_id=v_member and lower(membership_status)='active') then raise exception 'Only active members can request withdrawal.' using errcode='42501'; end if;
 if p_amount_ngn is null or p_amount_ngn<1000 then raise exception 'Minimum withdrawal is ₦1,000.' using errcode='22023'; end if;
 v_local:=v_now at time zone 'Africa/Lagos';v_date:=v_local::date;
 if v_local::time<time '10:00' or v_local::time>=time '18:00' then raise exception 'Withdrawal is open daily from 10am to 6pm.' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(hashtextextended(v_member::text,0));
 if exists(select 1 from public.social_reward_withdrawal_requests where member_id=v_member and request_date_lagos=v_date) then raise exception 'You have already withdrawn today. Try again tomorrow.' using errcode='23505'; end if;
 if coalesce((select sum(d.debt_amount_ngn) from public.social_reward_member_debts d where d.member_id=v_member),0)>
    coalesce((select sum(o.amount_ngn) from public.social_reward_debt_offsets o where o.member_id=v_member),0) then raise exception 'Withdrawal is blocked while you have outstanding reward debt.' using errcode='23514'; end if;
 select * into v_bank from public.social_reward_member_bank_accounts where user_id=v_member and account_number ~ '^[0-9]{10}$' for share;
 if not found then raise exception 'Save valid bank details before requesting a withdrawal.' using errcode='23514'; end if;
 if p_amount_ngn>public.social_reward_available_balance(v_member) then raise exception 'Withdrawal exceeds available balance.' using errcode='22023'; end if;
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
 if v_left>0 then raise exception 'FIFO allocation could not cover the requested withdrawal.' using errcode='40001'; end if;
 return jsonb_build_object('id',v_request.id,'amount_ngn',p_amount_ngn,'fee_ngn',v_fee,'transfer_amount_ngn',v_transfer,'status','pending','available_balance_ngn',public.social_reward_available_balance(v_member));
end $$;

create or replace function public.admin_review_social_reward_withdrawal(p_withdrawal_id uuid,p_decision text,p_transfer_reference text default null,p_rejection_reason text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid();v_req public.social_reward_withdrawal_requests%rowtype;v_decision text:=lower(btrim(coalesce(p_decision,'')));v_ref text:=btrim(coalesce(p_transfer_reference,''));v_reason text:=btrim(coalesce(p_rejection_reason,''));
begin
 if v_actor is null or not private.social_rewards_is_staff() then raise exception 'Only authorized staff can review withdrawals.' using errcode='42501';end if;
 select * into v_req from public.social_reward_withdrawal_requests where id=p_withdrawal_id for update;
 if not found or v_req.status<>'pending' then raise exception 'Pending withdrawal not found.' using errcode='40001';end if;
 if v_req.member_id=v_actor then raise exception 'You cannot review your own withdrawal.' using errcode='42501';end if;
 if v_decision='approve' then
  if v_ref='' then raise exception 'Transfer reference required.' using errcode='22023';end if;
  update public.social_reward_withdrawal_allocations set allocation_status='paid',settled_at=clock_timestamp()
   where withdrawal_id=v_req.id and allocation_status='reserved';
  update public.social_reward_withdrawal_requests set status='paid',transfer_reference=v_ref,reviewed_by=v_actor,reviewed_at=clock_timestamp() where id=v_req.id returning * into v_req;
 elsif v_decision='reject' then
  if length(v_reason)<5 then raise exception 'Rejection reason must be at least 5 characters.' using errcode='22023';end if;
  update public.social_reward_withdrawal_allocations set allocation_status='released',settled_at=clock_timestamp()
   where withdrawal_id=v_req.id and allocation_status='reserved';
  update public.social_reward_withdrawal_requests set status='rejected',fee_ngn=0,transfer_amount_ngn=0,rejection_reason=v_reason,reviewed_by=v_actor,reviewed_at=clock_timestamp() where id=v_req.id returning * into v_req;
 else raise exception 'Choose approve or reject.' using errcode='22023';end if;
 return jsonb_build_object('id',v_req.id,'status',v_req.status,'amount_ngn',v_req.amount_ngn,'available_balance_ngn',public.social_reward_available_balance(v_req.member_id));
end $$;

create or replace function public.submit_social_reward_unfollow_report(p_submission_id uuid,p_reason text,p_evidence_path text,p_evidence_sha256 text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid();s public.social_reward_submissions%rowtype;c public.social_reward_campaigns%rowtype;v_id uuid;
begin
 if v_actor is null then raise exception 'Sign in first.' using errcode='42501';end if;
 if p_reason is null or length(btrim(p_reason))<5 or length(p_reason)>1000 or p_evidence_path is null or p_evidence_sha256 !~ '^[0-9a-f]{64}$' then raise exception 'Reason and verified evidence screenshot are required.' using errcode='22023';end if;
 select * into s from public.social_reward_submissions where id=p_submission_id for share;
 if not found or s.status<>'approved' or s.member_id=v_actor or s.reviewed_at is null or s.reviewed_at<clock_timestamp()-interval '7 days' then raise exception 'Only the campaign advertiser can report an approved task within seven days.' using errcode='42501';end if;
 select * into c from public.social_reward_campaigns where id=s.campaign_id;
 if c.advertiser_id<>v_actor then raise exception 'Only the advertiser who owns this campaign can report it.' using errcode='42501';end if;
 insert into public.social_reward_unfollow_reports(submission_id,campaign_id,advertiser_id,earner_id,reason,evidence_path,evidence_sha256)
 values(s.id,c.id,v_actor,s.member_id,btrim(p_reason),p_evidence_path,lower(p_evidence_sha256)) returning id into v_id;
 insert into public.social_reward_member_notifications(member_id,notification_type,message,report_id)
 values(s.member_id,'unfollow_report','An advertiser has reported this approved follow task. It is under review; no reward penalty has been applied.',v_id);
 return jsonb_build_object('report_id',v_id,'status','open');
exception when unique_violation then raise exception 'A report is already open or this evidence screenshot was already used.' using errcode='23505';
end $$;

create or replace function public.admin_review_social_reward_unfollow_report(p_report_id uuid,p_decision text,p_admin_note text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid();r public.social_reward_unfollow_reports%rowtype;s public.social_reward_submissions%rowtype;c public.social_reward_campaigns%rowtype;
 v_decision text:=lower(btrim(coalesce(p_decision,'')));l record;v_paid numeric;v_unpaid numeric;v_debt numeric;v_warn int;v_ref record;v_platform numeric;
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
  update public.social_reward_withdrawal_allocations set allocation_status='released',settled_at=clock_timestamp()
   where reward_entry_id=l.id and allocation_status='reserved';
  v_debt:=least(v_paid,l.amount_ngn);v_unpaid:=greatest(l.amount_ngn-v_paid,0);
  if v_unpaid>0 then
   insert into public.social_reward_adjustment_entries(submission_id,member_id,adjustment_type,amount_ngn,original_amount_ngn)
   values(s.id,s.member_id,'earner_reversal',v_unpaid,l.amount_ngn);
   insert into public.social_reward_withdrawal_allocations(source_type,manual_payout_id,reward_entry_id,member_id,allocated_amount_ngn,allocation_status)
   values('manual_payout',null,l.id,s.member_id,v_unpaid,'reversed');
  end if;
  if v_debt>0 then insert into public.social_reward_member_debts(member_id,source_submission_id,reward_entry_id,debt_amount_ngn,created_by)
   values(s.member_id,s.id,l.id,v_debt,v_actor);end if;
  update public.social_reward_ledger set entry_status=case when v_unpaid=l.amount_ngn then 'reversed' else 'paid' end where id=l.id;
  select coalesce(pe.amount_ngn,0) into v_platform from public.social_reward_platform_earnings pe where pe.submission_id=s.id;
  if v_platform>0 then
   insert into public.social_reward_adjustment_entries(submission_id,member_id,adjustment_type,amount_ngn,original_amount_ngn)
   values(s.id,c.advertiser_id,'platform_reversal',v_platform,v_platform);
  end if;
  select * into v_ref from public.social_reward_ledger where referral_submission_id=s.id for update;
  if found then
   select coalesce(sum(a.allocated_amount_ngn),0) into v_paid from public.social_reward_withdrawal_allocations a where a.reward_entry_id=v_ref.id and a.allocation_status='paid';
   v_unpaid:=greatest(v_ref.amount_ngn-v_paid,0);
   if v_unpaid>0 then insert into public.social_reward_adjustment_entries(submission_id,member_id,adjustment_type,amount_ngn,original_amount_ngn)
    values(s.id,v_ref.member_id,'referral_reversal',v_unpaid,v_ref.amount_ngn);end if;
   if v_paid>0 then insert into public.social_reward_member_debts(member_id,source_submission_id,reward_entry_id,debt_amount_ngn,created_by)
    values(v_ref.member_id,s.id,v_ref.id,v_paid,v_actor) on conflict(reward_entry_id) do nothing;end if;
   update public.social_reward_ledger set entry_status=case when v_unpaid=v_ref.amount_ngn then 'reversed' else 'paid' end where id=v_ref.id;
  end if;
  insert into public.social_reward_member_warnings(member_id,report_id,warning_number)
  select s.member_id,r.id,coalesce(max(w.warning_number),0)+1 from public.social_reward_member_warnings w where w.member_id=s.member_id;
  select max(warning_number) into v_warn from public.social_reward_member_warnings where member_id=s.member_id;
  if v_warn>=3 then insert into public.social_reward_member_bans(member_id,warning_count) values(s.member_id,v_warn)
   on conflict(member_id) do update set warning_count=excluded.warning_count,lifted_at=null,lifted_by=null,lift_reason=null;end if;
  if c.status='completed' and c.funding_status='funded' and c.approved_completions>=c.max_completions then
   update public.social_reward_campaigns set approved_completions=greatest(approved_completions-1,0),status='active' where id=c.id;
  else update public.social_reward_campaigns set approved_completions=greatest(approved_completions-1,0) where id=c.id;end if;
 end if;
 return jsonb_build_object('report_id',r.id,'status','confirmed','warning_count',coalesce(v_warn,0),'earner_debt_ngn',coalesce(v_debt,0),'earner_reversed_ngn',coalesce(v_unpaid,0));
end $$;

create or replace function public.admin_lift_social_reward_ban(p_member_id uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid();
begin
 if v_actor is null or not private.social_rewards_is_staff() then raise exception 'Only Owner/Admin staff can lift bans.' using errcode='42501';end if;
 if p_reason is null or length(btrim(p_reason))<5 then raise exception 'A reason of at least five characters is required.' using errcode='22023';end if;
 update public.social_reward_member_bans set lifted_at=clock_timestamp(),lifted_by=v_actor,lift_reason=btrim(p_reason) where member_id=p_member_id and lifted_at is null;
 if not found then raise exception 'No active Social Rewards ban was found.' using errcode='P0002';end if;
 return jsonb_build_object('member_id',p_member_id,'ban_lifted',true);
end $$;

create or replace function private.social_rewards_credit_referral_task_reward()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_referral_id uuid;v_inviter_user_id uuid;v_earned numeric(12,2);
begin
 if new.status is distinct from 'approved' or old.status is not distinct from 'approved' then return new;end if;
 select r.id,r.inviter_user_id into v_referral_id,v_inviter_user_id from public.member_referrals r where r.referred_user_id=new.member_id for update;
 if not found then return new;end if;
 select coalesce(sum(l.amount_ngn),0) into v_earned from public.social_reward_ledger l where l.referral_id=v_referral_id;
 if v_earned+1>700 then return new;end if;
 insert into public.social_reward_ledger(member_id,referral_id,referral_submission_id,amount_ngn,entry_status)
 values(v_inviter_user_id,v_referral_id,new.id,1,'available')
 on conflict(referral_id,referral_submission_id) where referral_id is not null and referral_submission_id is not null do nothing;
 return new;
end $$;

create or replace function public.admin_record_social_reward_payout(p_entry_ids uuid[],p_payout_reference text)
returns jsonb language plpgsql security definer set search_path=''
as $$
begin
 raise exception 'Use admin_record_social_reward_payout(p_member_id, amount_ngn, payout_reference, bank_reference_note).'
 using errcode='0A000';
end $$;
