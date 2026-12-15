# Social Rewards production migration reconciliation

This manifest records the Social Rewards migrations reported as applied by the MY Neighbour Supabase production project on 2026-12-15.

Important: the Supabase migration history stores version/name metadata, not the original SQL file contents. The entries below that are absent from the Git branch have **not** been reconstructed or represented by placeholder SQL. Their original SQL source must be recovered from the original development history or a backup before a clean database can be rebuilt from Git alone.

## Applied production migration history

| Version | Migration name |
|---|---|
| 20261215053712 | create_social_rewards_campaign_system |
| 20261215053956 | consolidate_social_rewards_campaign_update_policy |
| 20261215054016 | enforce_social_rewards_platform_urls_and_funding |
| 20261215054034 | restrict_social_rewards_funding_to_approved_campaigns |
| 20261215054104 | index_social_rewards_foreign_keys |
| 20261215054126 | protect_social_rewards_campaign_reward_limits |
| 20261215054147 | add_social_rewards_platform_commission |
| 20261215054219 | allow_rejected_social_reward_funding_resubmission |
| 20261215054232 | add_social_rewards_funding_review_note |
| 20261215055015 | social_rewards_bank_account_settings |
| 20261215055253 | social_rewards_manual_member_payouts |
| 20261215055450 | secure_social_rewards_manual_payout_updates |
| 20261215055911 | index_social_reward_bank_account_updated_by |
| 20261215060030 | atomic_social_reward_funding_confirmation |
| 20261215060156 | social_reward_audit_log |
| 20261215062154 | require_complete_social_reward_paid_records |
| 20261215062350 | enforce_unique_social_reward_payout_references |
| 20261215064236 | atomic_social_reward_member_payout |
| 20261215064449 | atomic_social_reward_funding_rejection |
| 20261215064529 | atomic_social_reward_campaign_review |
| 20261215064746 | secure_atomic_social_reward_submission_review |
| 20261215064933 | secure_social_reward_campaign_pause_resume |
| 20261215065051 | secure_social_reward_task_submission |
| 20261215085351 | social_reward_unique_normalized_funding_references |
| 20261215085427 | restrict_social_reward_funding_to_manual_bank_transfer |
| 20261215085436 | validate_social_reward_funding_campaign_ownership |
| 20261215085603 | one_active_funding_record_per_social_reward_campaign |
| 20261215085836 | owner_controlled_social_reward_campaign_cancellation_refunds |
| 20261215090106 | support_unfunded_cancellation_and_finish_paused_task_reviews |
| 20261215090142 | allow_unfunded_campaign_cancel_after_rejected_payment_claims |
| 20261215090236 | allow_review_of_pre_pause_social_reward_submissions |
| 20261215090318 | harden_social_reward_refund_transfer_reconciliation |
| 20261215090655 | social_rewards_consistent_task_lock_order_and_dedupe_funding_index |
| 20261215090820 | social_rewards_global_transaction_reference_registry |

## Current repository status

The draft PR currently contains these Social Rewards migration files:
- 20261215055015_social_rewards_bank_account_settings.sql
- 20261215055253_social_rewards_manual_member_payouts.sql
- 20261215055450_secure_social_rewards_manual_payout_updates.sql
- 20261215060120_index_social_reward_bank_account_updated_by.sql
- 20261215061230_atomic_social_reward_funding_confirmation.sql
- 20261215062310_social_reward_audit_log.sql
- 20261215090530_social_rewards_consistent_task_lock_order_and_dedupe_funding_index.sql
- 20261215090820_social_rewards_global_transaction_reference_registry.sql

Several production-applied migrations are therefore not yet represented by their original SQL files in the PR. This is a reproducibility gap, not evidence that the production database failed to apply them.

## Required recovery action

Recover the exact original SQL for every missing migration, compare it against the live schema and function definitions, and add the verified source files to the branch in version order. Do not blindly reapply already-applied production migrations. Do not use empty placeholder migrations as substitutes.
