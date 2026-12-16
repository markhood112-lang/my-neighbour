-- Advertiser wallet, manual deposit confirmation, and atomic campaign publishing.
-- Existing campaign funding records are retained for historical audit purposes.

create table if not exists public.social_reward_advertiser_wallets (
  user_id uuid primary key references auth.users(id) on delete restrict,
  balance_ngn bigint not null default 0 check (balance_ngn >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.social_reward_advertiser_wallets enable row level security;
drop policy if exists "Advertisers can view own Social Rewards wallet" on public.social_reward_advertiser_wallets;
create policy "Advertisers can view own Social Rewards wallet"
  on public.social_reward_advertiser_wallets for select to authenticated
  using (user_id = (select auth.uid()) or (select private.social_rewards_is_staff()));

create table if not exists public.social_reward_wallet_deposits (
  id uuid primary key default gen_random_uuid(),
  advertiser_id uuid not null references auth.users(id) on delete restrict,
  amount_ngn bigint not null check (amount_ngn > 0),
  payment_method text not null default 'bank_transfer' check (payment_method = 'bank_transfer'),
  payment_reference text not null check (length(btrim(payment_reference)) between 3 and 200),
  transfer_note text not null default '' check (length(transfer_note) <= 1000),
  status text not null default 'submitted' check (status in ('submitted','confirmed','rejected')),
  review_note text,
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index if not exists social_reward_wallet_deposit_reference_unique
  on public.social_reward_wallet_deposits (lower(btrim(payment_reference)));
create index if not exists social_reward_wallet_deposits_status_created_idx
  on public.social_reward_wallet_deposits(status, created_at);
alter table public.social_reward_wallet_deposits enable row level security;
drop policy if exists "Advertisers and staff can view wallet deposits" on public.social_reward_wallet_deposits;
create policy "Advertisers and staff can view wallet deposits"
  on public.social_reward_wallet_deposits for select to authenticated
  using (advertiser_id = (select auth.uid()) or (select private.social_rewards_is_staff()));

create table if not exists public.social_reward_wallet_ledger (
  id uuid primary key default gen_random_uuid(),
  advertiser_id uuid not null references auth.users(id) on delete restrict,
  transaction_type text not null check (transaction_type in ('deposit_credit','campaign_debit')),
  amount_ngn bigint not null check (amount_ngn > 0),
  balance_after_ngn bigint not null check (balance_after_ngn >= 0),
  deposit_id uuid unique references public.social_reward_wallet_deposits(id) on delete restrict,
  campaign_id uuid unique references public.social_reward_campaigns(id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint social_reward_wallet_ledger_source_check check (
    (transaction_type = 'deposit_credit' and deposit_id is not null and campaign_id is null)
    or (transaction_type = 'campaign_debit' and campaign_id is not null and deposit_id is null)
  )
);
create index if not exists social_reward_wallet_ledger_advertiser_created_idx
  on public.social_reward_wallet_ledger(advertiser_id, created_at desc);
alter table public.social_reward_wallet_ledger enable row level security;
drop policy if exists "Advertisers and staff can view wallet ledger" on public.social_reward_wallet_ledger;
create policy "Advertisers and staff can view wallet ledger"
  on public.social_reward_wallet_ledger for select to authenticated
  using (advertiser_id = (select auth.uid()) or (select private.social_rewards_is_staff()));

create or replace function private.prevent_social_reward_wallet_ledger_mutation()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  raise exception 'Wallet ledger entries are immutable.';
end;
$$;
drop trigger if exists social_reward_wallet_ledger_immutable on public.social_reward_wallet_ledger;
create trigger social_reward_wallet_ledger_immutable
before update or delete on public.social_reward_wallet_ledger
for each row execute function private.prevent_social_reward_wallet_ledger_mutation();
revoke all on function private.prevent_social_reward_wallet_ledger_mutation() from public, anon, authenticated;

alter table public.member_posts
  add column if not exists social_reward_campaign_id uuid
  references public.social_reward_campaigns(id) on delete restrict;
create unique index if not exists member_posts_social_reward_campaign_unique
  on public.member_posts(social_reward_campaign_id)
  where social_reward_campaign_id is not null;

-- Idempotency key prevents duplicate campaign creation and wallet debits on client retries.
alter table public.social_reward_campaigns
  add column if not exists advertiser_request_id uuid;
create unique index if not exists social_reward_campaigns_advertiser_request_unique
  on public.social_reward_campaigns(advertiser_id, advertiser_request_id)
  where advertiser_request_id is not null;

-- Persist the advertiser's authorisation acknowledgement for audit review.
alter table public.social_reward_campaigns
  add column if not exists advertiser_authorised boolean not null default false,
  add column if not exists advertiser_authorised_at timestamptz;

-- Advertisers can no longer insert unfunded campaigns directly from the browser.
drop policy if exists "Active members can submit social reward campaigns" on public.social_reward_campaigns;

create or replace function public.submit_social_reward_wallet_deposit(
  p_amount_ngn bigint,
  p_payment_reference text,
  p_transfer_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, private
as $$
declare
  v_actor uuid := auth.uid();
  v_deposit_id uuid;
  v_reference text := btrim(coalesce(p_payment_reference,''));
  v_note text := btrim(coalesce(p_transfer_note,''));
begin
  if v_actor is null then raise exception 'Sign in before submitting a wallet deposit.' using errcode='42501'; end if;
  if p_amount_ngn is null or p_amount_ngn < 1 or length(v_reference) not between 3 and 200 or length(v_note) > 1000 then
    raise exception 'Enter a valid whole-naira deposit amount and bank transfer reference.' using errcode='22023';
  end if;
  if not exists(select 1 from public.member_profiles mp where mp.user_id=v_actor and lower(coalesce(mp.membership_status,''))='active') then
    raise exception 'Only active members can fund an advertiser wallet.' using errcode='42501';
  end if;
  insert into public.social_reward_advertiser_wallets(user_id) values(v_actor) on conflict(user_id) do nothing;
  insert into public.social_reward_wallet_deposits(advertiser_id,amount_ngn,payment_reference,transfer_note)
  values(v_actor,p_amount_ngn,v_reference,v_note) returning id into v_deposit_id;
  return jsonb_build_object('deposit_id',v_deposit_id,'status','submitted','amount_ngn',p_amount_ngn);
exception when unique_violation then
  raise exception 'This bank transfer reference has already been submitted. Do not reuse it.' using errcode='23505';
end;
$$;

create or replace function public.admin_confirm_social_reward_wallet_deposit(p_deposit_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, private
as $$
declare
  v_actor uuid := auth.uid();
  v_deposit public.social_reward_wallet_deposits%rowtype;
  v_balance bigint;
begin
  if v_actor is null or not private.social_rewards_is_staff() then
    raise exception 'Only active Owner/Admin staff can confirm wallet deposits.' using errcode='42501';
  end if;
  select * into v_deposit from public.social_reward_wallet_deposits where id=p_deposit_id for update;
  if not found or v_deposit.status <> 'submitted' then
    raise exception 'This deposit is no longer awaiting confirmation.' using errcode='23514';
  end if;
  insert into public.social_reward_advertiser_wallets(user_id) values(v_deposit.advertiser_id) on conflict(user_id) do nothing;
  select balance_ngn into v_balance from public.social_reward_advertiser_wallets where user_id=v_deposit.advertiser_id for update;
  update public.social_reward_advertiser_wallets
     set balance_ngn=balance_ngn+v_deposit.amount_ngn,updated_at=clock_timestamp()
   where user_id=v_deposit.advertiser_id
   returning balance_ngn into v_balance;
  insert into public.social_reward_wallet_ledger(advertiser_id,transaction_type,amount_ngn,balance_after_ngn,deposit_id)
  values(v_deposit.advertiser_id,'deposit_credit',v_deposit.amount_ngn,v_balance,v_deposit.id);
  update public.social_reward_wallet_deposits
     set status='confirmed',reviewed_by=v_actor,reviewed_at=clock_timestamp()
   where id=v_deposit.id;
  insert into public.social_reward_audit_log(actor_id,table_name,record_id,action,details)
  values(v_actor,'social_reward_wallet_deposits',v_deposit.id,'UPDATE',
    jsonb_build_object('status','confirmed','amount_ngn',v_deposit.amount_ngn,'advertiser_id',v_deposit.advertiser_id));
  return jsonb_build_object('deposit_id',v_deposit.id,'status','confirmed','credited_ngn',v_deposit.amount_ngn,'wallet_balance_ngn',v_balance);
end;
$$;

create or replace function public.admin_reject_social_reward_wallet_deposit(p_deposit_id uuid,p_review_note text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, private
as $$
declare
  v_actor uuid := auth.uid();
  v_deposit public.social_reward_wallet_deposits%rowtype;
  v_note text := btrim(coalesce(p_review_note,''));
begin
  if v_actor is null or not private.social_rewards_is_staff() then
    raise exception 'Only active Owner/Admin staff can reject wallet deposits.' using errcode='42501';
  end if;
  if length(v_note) < 5 or length(v_note) > 1000 then raise exception 'Provide a rejection reason of 5 to 1,000 characters.' using errcode='22023'; end if;
  select * into v_deposit from public.social_reward_wallet_deposits where id=p_deposit_id for update;
  if not found or v_deposit.status <> 'submitted' then raise exception 'This deposit is no longer awaiting review.' using errcode='23514'; end if;
  update public.social_reward_wallet_deposits
     set status='rejected',review_note=v_note,reviewed_by=v_actor,reviewed_at=clock_timestamp()
   where id=v_deposit.id;
  insert into public.social_reward_audit_log(actor_id,table_name,record_id,action,details)
  values(v_actor,'social_reward_wallet_deposits',v_deposit.id,'UPDATE',jsonb_build_object('status','rejected','reason',v_note));
  return jsonb_build_object('deposit_id',v_deposit.id,'status','rejected');
end;
$$;

create or replace function public.create_social_reward_wallet_campaign(
  p_platform text,
  p_account_url text,
  p_account_handle text,
  p_campaign_title text,
  p_instructions text,
  p_max_completions integer,
  p_advertiser_authorised boolean,
  p_request_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, private
as $$
declare
  v_actor uuid := auth.uid();
  v_budget bigint;
  v_balance bigint;
  v_campaign_id uuid;
  v_post_id uuid;
  v_existing public.social_reward_campaigns%rowtype;
  v_url text := btrim(coalesce(p_account_url,''));
  v_handle text := btrim(coalesce(p_account_handle,''));
  v_title text := btrim(coalesce(p_campaign_title,''));
  v_instructions text := btrim(coalesce(p_instructions,''));
begin
  if v_actor is null then raise exception 'Sign in before creating a campaign.' using errcode='42501'; end if;
  if p_request_id is null then
    raise exception 'A campaign request ID is required. Please retry publishing.' using errcode='22023';
  end if;
  if p_advertiser_authorised is distinct from true then
    raise exception 'Confirm that you are authorised to promote this account before publishing.' using errcode='42501';
  end if;
  if not exists(select 1 from public.member_profiles mp where mp.user_id=v_actor and lower(coalesce(mp.membership_status,''))='active') then
    raise exception 'Only active members can create campaigns.' using errcode='42501';
  end if;

  -- Serialize retries that carry the same advertiser/request ID. This makes a concurrent retry
  -- wait for the first transaction, then read and return its committed campaign instead of
  -- surfacing a unique-index error to the advertiser.
  perform pg_advisory_xact_lock(hashtextextended(v_actor::text || ':' || p_request_id::text, 0));

  -- Return the original result when a client retries the same request after a lost response.
  select * into v_existing
    from public.social_reward_campaigns
   where advertiser_id=v_actor and advertiser_request_id=p_request_id;
  if found then
    if v_existing.platform is distinct from p_platform
       or v_existing.account_url is distinct from v_url
       or v_existing.account_handle is distinct from v_handle
       or v_existing.campaign_title is distinct from v_title
       or v_existing.instructions is distinct from v_instructions
       or v_existing.max_completions is distinct from p_max_completions
       or v_existing.advertiser_authorised is distinct from p_advertiser_authorised then
      raise exception 'This request ID was already used for different campaign details. Start a new campaign request.' using errcode='23505';
    end if;
    select id into v_post_id from public.member_posts where social_reward_campaign_id=v_existing.id;
    select balance_ngn into v_balance from public.social_reward_advertiser_wallets where user_id=v_actor;
    return jsonb_build_object('campaign_id',v_existing.id,'post_id',v_post_id,'status',v_existing.status,'funding_status',v_existing.funding_status,'debited_ngn',v_existing.campaign_budget_ngn,'wallet_balance_ngn',coalesce(v_balance,0),'replayed',true);
  end if;

  if p_platform is null
     or p_platform not in ('tiktok','instagram','facebook')
     or p_max_completions is null
     or p_max_completions not between 1 and 100000
     or length(v_handle) not between 2 and 80
     or length(v_title) not between 5 and 120
     or length(v_instructions) not between 10 and 2000
     or v_url !~* '^https://'
     or (p_platform='tiktok' and v_url !~* '^https://([a-z0-9-]+\.)*tiktok\.com(/|$)')
     or (p_platform='instagram' and v_url !~* '^https://([a-z0-9-]+\.)*instagram\.com(/|$)')
     or (p_platform='facebook' and v_url !~* '^https://([a-z0-9-]+\.)*(facebook\.com|fb\.com)(/|$)') then
    raise exception 'Check the platform, profile URL, account handle, title, instructions and follow limit.' using errcode='22023';
  end if;
  v_budget := p_max_completions::bigint * 10;
  insert into public.social_reward_advertiser_wallets(user_id) values(v_actor) on conflict(user_id) do nothing;
  select balance_ngn into v_balance from public.social_reward_advertiser_wallets where user_id=v_actor for update;
  if v_balance < v_budget then
    raise exception 'Insufficient wallet balance. Campaign cost is % NGN and your available balance is % NGN.',v_budget,v_balance using errcode='23514';
  end if;
  insert into public.social_reward_campaigns(
    advertiser_id,platform,action_type,account_url,account_handle,campaign_title,instructions,
    reward_per_member_ngn,campaign_budget_ngn,platform_fee_ngn,max_completions,
    approved_completions,status,funding_status,advertiser_authorised,advertiser_authorised_at,
    advertiser_request_id
  ) values (
    v_actor,p_platform,'follow',v_url,v_handle,v_title,v_instructions,
    6,v_budget,p_max_completions::bigint*4,p_max_completions,
    0,'active','funded',p_advertiser_authorised,clock_timestamp(),p_request_id
  ) returning id into v_campaign_id;
  insert into public.member_posts(author_id,content,media_paths,category,social_reward_campaign_id)
  values(v_actor,v_title||E'\n'||v_instructions,'{}','Professional Services',v_campaign_id)
  returning id into v_post_id;
  update public.social_reward_advertiser_wallets
     set balance_ngn=balance_ngn-v_budget,updated_at=clock_timestamp()
   where user_id=v_actor returning balance_ngn into v_balance;
  insert into public.social_reward_wallet_ledger(advertiser_id,transaction_type,amount_ngn,balance_after_ngn,campaign_id)
  values(v_actor,'campaign_debit',v_budget,v_balance,v_campaign_id);
  -- The existing social_reward_campaigns audit trigger records campaign creation.
  return jsonb_build_object('campaign_id',v_campaign_id,'post_id',v_post_id,'status','active','funding_status','funded','debited_ngn',v_budget,'wallet_balance_ngn',v_balance);
end;
$$;

revoke all on function public.submit_social_reward_wallet_deposit(bigint,text,text) from public, anon;
revoke all on function public.admin_confirm_social_reward_wallet_deposit(uuid) from public, anon;
revoke all on function public.admin_reject_social_reward_wallet_deposit(uuid,text) from public, anon;
revoke all on function public.create_social_reward_wallet_campaign(text,text,text,text,text,integer,boolean,uuid) from public, anon;
grant execute on function public.submit_social_reward_wallet_deposit(bigint,text,text) to authenticated;
grant execute on function public.admin_confirm_social_reward_wallet_deposit(uuid) to authenticated;
grant execute on function public.admin_reject_social_reward_wallet_deposit(uuid,text) to authenticated;
grant execute on function public.create_social_reward_wallet_campaign(text,text,text,text,text,integer,boolean,uuid) to authenticated;

-- Explicitly remove all direct table privileges from browser roles. Wallet changes
-- must go through the SECURITY DEFINER RPCs below; RLS remains defense in depth.
revoke all privileges on table public.social_reward_advertiser_wallets,
  public.social_reward_wallet_deposits, public.social_reward_wallet_ledger
  from public, anon, authenticated;
grant select on public.social_reward_advertiser_wallets,
  public.social_reward_wallet_deposits, public.social_reward_wallet_ledger to authenticated;
