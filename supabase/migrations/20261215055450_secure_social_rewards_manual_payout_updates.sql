drop function if exists public.admin_pay_social_rewards(uuid,text);

revoke update on public.social_reward_ledger from anon, authenticated;
grant update (entry_status, payout_reference, paid_at, paid_by)
  on public.social_reward_ledger to authenticated;

drop policy if exists "Staff can record manual social reward payouts" on public.social_reward_ledger;
create policy "Staff can record manual social reward payouts"
  on public.social_reward_ledger for update to authenticated
  using (entry_status = 'available' and (select private.social_rewards_is_staff()))
  with check (
    entry_status = 'paid'
    and paid_by = (select auth.uid())
    and paid_at is not null
    and nullif(btrim(coalesce(payout_reference,'')), '') is not null
    and (select private.social_rewards_is_staff())
    and exists (select 1 from public.social_reward_member_bank_accounts a where a.user_id = social_reward_ledger.member_id)
  );
