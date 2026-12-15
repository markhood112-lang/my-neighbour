-- Remove unnecessary TRUNCATE capability from browser-authenticated roles.
-- Row-level security does not apply to TRUNCATE, so these tables must not expose it.
revoke truncate on table
  public.social_reward_campaigns,
  public.social_reward_funding_records,
  public.social_reward_ledger,
  public.social_reward_submissions,
  public.social_reward_refund_records,
  public.social_reward_member_bank_accounts
from public, anon, authenticated;
