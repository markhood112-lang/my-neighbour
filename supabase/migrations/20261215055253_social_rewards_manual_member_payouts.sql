create table if not exists public.social_reward_member_bank_accounts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  bank_name text not null,
  account_name text not null,
  account_number text not null check (account_number ~ '^[0-9]{10}$'),
  updated_at timestamptz not null default now()
);

alter table public.social_reward_member_bank_accounts enable row level security;
grant select, insert, update on public.social_reward_member_bank_accounts to authenticated;

create policy "Members and staff can view social reward payout accounts"
  on public.social_reward_member_bank_accounts for select to authenticated
  using (user_id = (select auth.uid()) or (select private.social_rewards_is_staff()));

create policy "Active members can add their own social reward payout account"
  on public.social_reward_member_bank_accounts for insert to authenticated
  with check (user_id = (select auth.uid()) and exists (select 1 from public.member_profiles mp where mp.user_id = (select auth.uid()) and lower(coalesce(mp.membership_status,'')) = 'active'));

create policy "Members can update their own social reward payout account"
  on public.social_reward_member_bank_accounts for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()) and exists (select 1 from public.member_profiles mp where mp.user_id = (select auth.uid()) and lower(coalesce(mp.membership_status,'')) = 'active'));

create or replace function public.admin_pay_social_rewards(p_member_id uuid,p_payout_reference text)
returns table(total_paid numeric, entries_paid integer)
language plpgsql security definer
set search_path = pg_catalog, public, private, auth
as $function$
declare v_total numeric := 0; v_count integer := 0;
begin
  if auth.uid() is null or not private.social_rewards_is_staff() then raise exception 'Only active Owner/Admin staff can record Social Rewards payouts'; end if;
  if p_member_id is null or nullif(btrim(coalesce(p_payout_reference,'')), '') is null then raise exception 'A member and bank transfer reference are required'; end if;
  if not exists (select 1 from public.social_reward_member_bank_accounts a where a.user_id = p_member_id) then raise exception 'The member has not saved a payout bank account'; end if;
  with paid_rows as (update public.social_reward_ledger set entry_status='paid',payout_reference=btrim(p_payout_reference),paid_at=now(),paid_by=auth.uid() where member_id=p_member_id and entry_status='available' returning amount_ngn)
  select coalesce(sum(amount_ngn),0),count(*)::integer into v_total,v_count from paid_rows;
  if v_count=0 then raise exception 'This member has no available Social Rewards balance to pay'; end if;
  return query select v_total,v_count;
end;
$function$;
revoke all on function public.admin_pay_social_rewards(uuid,text) from public,anon;
grant execute on function public.admin_pay_social_rewards(uuid,text) to authenticated;
