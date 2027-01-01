alter table public.social_reward_ledger drop constraint social_reward_ledger_reward_source_check;
alter table public.social_reward_ledger add constraint social_reward_ledger_reward_source_check check (
  ((referral_id is not null) and campaign_id is null and submission_id is null and referral_submission_id is null)
  or
  ((referral_id is null) and referral_submission_id is null and campaign_id is not null and submission_id is not null)
  or
  (entry_type='daily_checkin' and campaign_id is null and submission_id is null and referral_id is null and referral_submission_id is null)
);
