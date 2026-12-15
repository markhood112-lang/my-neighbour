create table if not exists public.social_reward_bank_account (
  singleton boolean primary key default true check (singleton),
  bank_name text not null default '',
  account_name text not null default '',
  account_number text not null default '',
  payment_instructions text not null default 'Use your campaign title or campaign ID as the transfer narration. Never share your bank PIN or OTP.',
  is_active boolean not null default false,
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now(),
  constraint social_reward_bank_account_number_format check (account_number = '' or account_number ~ '^[0-9]{10}$')
);

alter table public.social_reward_bank_account enable row level security;
grant select, insert, update on public.social_reward_bank_account to authenticated;

create policy "Active members can view social rewards payment account"
  on public.social_reward_bank_account for select to authenticated
  using (exists (select 1 from public.member_profiles mp where mp.user_id = (select auth.uid()) and lower(coalesce(mp.membership_status,'')) = 'active'));

create policy "Social rewards staff can insert payment account"
  on public.social_reward_bank_account for insert to authenticated
  with check ((select private.social_rewards_is_staff()) and updated_by = (select auth.uid()));

create policy "Social rewards staff can update payment account"
  on public.social_reward_bank_account for update to authenticated
  using ((select private.social_rewards_is_staff()))
  with check ((select private.social_rewards_is_staff()) and updated_by = (select auth.uid()));

insert into public.social_reward_bank_account (singleton, bank_name, account_name, account_number, is_active)
values (true, '', '', '', false)
on conflict (singleton) do nothing;
