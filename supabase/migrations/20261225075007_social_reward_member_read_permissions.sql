-- These tables already have owner/staff SELECT RLS policies.
-- Table-level SELECT grants are also required for authenticated PostgREST reads.
grant select on table
  public.social_reward_unfollow_reports,
  public.social_reward_withdrawal_allocations,
  public.social_reward_debt_offsets,
  public.social_reward_member_notifications
to authenticated;
