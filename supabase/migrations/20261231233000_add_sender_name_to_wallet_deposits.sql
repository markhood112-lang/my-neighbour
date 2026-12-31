alter table public.social_reward_wallet_deposits
  add column if not exists sender_name text;
alter table public.social_reward_wallet_deposits
  drop constraint if exists social_reward_wallet_deposits_sender_name_check;
alter table public.social_reward_wallet_deposits
  add constraint social_reward_wallet_deposits_sender_name_check
  check (sender_name is null or char_length(btrim(sender_name)) between 2 and 120);
drop function if exists public.submit_social_reward_wallet_deposit(bigint, text, text);
create function public.submit_social_reward_wallet_deposit(
  p_amount_ngn bigint,
  p_payment_reference text,
  p_sender_name text,
  p_transfer_note text default ''
)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, private
as $$
declare
  v_actor uuid := auth.uid();
  v_deposit_id uuid;
  v_reference text := btrim(coalesce(p_payment_reference,''));
  v_sender_name text := btrim(coalesce(p_sender_name,''));
  v_note text := btrim(coalesce(p_transfer_note,''));
begin
  if v_actor is null then
    raise exception 'Sign in before submitting a wallet deposit.' using errcode='42501';
  end if;
  if char_length(v_sender_name) not between 2 and 120 then
    raise exception 'Enter the sender name shown on the bank account used for the transfer (2 to 120 characters).' using errcode='22023';
  end if;
  if p_amount_ngn is null or p_amount_ngn < 1
     or char_length(v_reference) not between 3 and 200
     or char_length(v_note) > 1000 then
    raise exception 'Enter a valid whole-naira deposit amount and bank transfer reference.' using errcode='22023';
  end if;
  if not exists (select 1 from public.member_profiles mp
    where mp.user_id = v_actor and lower(coalesce(mp.membership_status,'')) = 'active') then
    raise exception 'Only active members can fund an advertiser wallet.' using errcode='42501';
  end if;
  insert into public.social_reward_advertiser_wallets(user_id)
  values(v_actor) on conflict(user_id) do nothing;
  insert into public.social_reward_wallet_deposits(
    advertiser_id, amount_ngn, payment_reference, sender_name, transfer_note
  ) values(v_actor, p_amount_ngn, v_reference, v_sender_name, v_note)
  returning id into v_deposit_id;
  return jsonb_build_object('deposit_id',v_deposit_id,'status','submitted',
    'amount_ngn',p_amount_ngn,'sender_name',v_sender_name);
exception when unique_violation then
  raise exception 'This bank transfer reference has already been submitted. Do not reuse it.' using errcode='23505';
end;
$$;
revoke all on function public.submit_social_reward_wallet_deposit(bigint, text, text, text) from public, anon;
grant execute on function public.submit_social_reward_wallet_deposit(bigint, text, text, text) to authenticated;
