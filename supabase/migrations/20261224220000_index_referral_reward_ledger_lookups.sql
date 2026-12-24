-- Keep per-friend cap checks and referral history lookups indexed.
CREATE INDEX social_reward_ledger_referral_cap_idx
  ON public.social_reward_ledger (referral_id, entry_status)
  WHERE referral_id IS NOT NULL;

-- Support the new foreign key from each referral reward to its approved task.
CREATE INDEX social_reward_ledger_referral_submission_id_idx
  ON public.social_reward_ledger (referral_submission_id)
  WHERE referral_submission_id IS NOT NULL;
