# Supabase production migration inventory and repository reconciliation

Checked against Supabase migration history and GitHub branch `feature/social-rewards-foundation` on 2026-12-15.

## Important interpretation

Supabase reports **106 applied migration records**. The repository currently contains **17 SQL files** under `supabase/migrations` on this branch.

A migration is an exact repository match only when its 14-digit version prefix matches the version recorded by Supabase. Similar names or SQL that appears to perform a related task are not enough to establish equivalence. The inventory below therefore reports exact prefix matches only.

The earlier reconciliation note used inferred timestamps for several entries. That was not accurate enough. This document supersedes its migration-version list.

## Exact-prefix inventory

| Production version | Supabase recorded name | Repository file with same version prefix |
|---|---|---|
| 20261211174058 | `add_member_profile_privacy_controls` | Not present under this version |
| 20261211175052 | `require_auth_for_public_member_profile` | Not present under this version |
| 20261211180434 | `show_membership_number_on_public_profiles` | Not present under this version |
| 20261211181105 | `add_authenticated_member_search` | Not present under this version |
| 20261211184940 | `add_private_member_profile_photos` | Not present under this version |
| 20261211185000 | `grant_member_avatar_path_updates` | Not present under this version |
| 20261211191548 | `add_private_member_cover_photos` | Not present under this version |
| 20261211202855 | `create_private_chat_and_coin_foundation` | Not present under this version |
| 20261211203011 | `add_secure_private_chat_functions` | Not present under this version |
| 20261211203148 | `enforce_one_free_message_per_conversation` | Not present under this version |
| 20261211203408 | `add_private_chat_member_lookup_and_overview` | Not present under this version |
| 20261211203736 | `create_manual_bank_transfer_coin_purchase_system` | Not present under this version |
| 20261211203947 | `add_admin_coin_purchase_review_queue` | Not present under this version |
| 20261211220238 | `create_public_chat_rooms_and_moderation` | Not present under this version |
| 20261211220431 | `enforce_public_chat_suspensions_and_live_notifications` | Not present under this version |
| 20261211220523 | `tighten_public_chat_access_and_link_blocking` | Not present under this version |
| 20261211220541 | `add_public_chat_message_pinning_and_member_display` | Not present under this version |
| 20261211220603 | `keep_public_chat_appeal_window_open_after_expiry` | Not present under this version |
| 20261211220614 | `preserve_pending_public_chat_appeal_visibility` | Not present under this version |
| 20261211220626 | `fix_public_chat_message_list_query` | Not present under this version |
| 20261211220641 | `fix_public_chat_admin_queue_function_scope` | Not present under this version |
| 20261211220711 | `use_precise_join_and_message_timestamps` | Not present under this version |
| 20261211220752 | `block_all_public_chat_domain_links` | Not present under this version |
| 20261211220808 | `fix_public_chat_room_link_validation_boolean` | Not present under this version |
| 20261212121923 | `public_chat_reactions_replies_members_age_reads` | Not present under this version |
| 20261212122035 | `tighten_public_chat_age_and_access_checks` | Not present under this version |
| 20261212122042 | `restrict_public_chat_rpc_execution` | Not present under this version |
| 20261212122112 | `publish_public_chat_reactions_realtime` | Not present under this version |
| 20261212122124 | `harden_public_chat_member_and_reaction_access` | Not present under this version |
| 20261212122140 | `add_public_chat_hide_online_preference` | Not present under this version |
| 20261212143310 | `fix_chat_reaction_policy_and_coin_queue_lookup` | Not present under this version |
| 20261212143357 | `use_suspension_helper_for_chat_message_reads` | Not present under this version |
| 20261213001108 | `add_global_member_online_status_preference` | Not present under this version |
| 20261213014206 | `marketplace_advert_approval_and_enquiries` | Not present under this version |
| 20261213015549 | `create_member_notification_center` | Not present under this version |
| 20261213015553 | `harden_admin_notification_authorization` | Not present under this version |
| 20261213020417 | `schedule_due_public_chat_announcement_notifications` | Not present under this version |
| 20261213022154 | `enable_pg_net_for_member_push` | Not present under this version |
| 20261213022209 | `add_member_browser_push_delivery` | Not present under this version |
| 20261213022251 | `add_member_push_disable_rpc` | Not present under this version |
| 20261213031206 | `add_member_follow_system` | Not present under this version |
| 20261213171904 | `create_my_neighbour_ai_knowledge_foundation` | Not present under this version |
| 20261213221852 | `align_nigerian_phone_validation` | Not present under this version |
| 20261213223648 | `shared_device_account_risk` | Not present under this version |
| 20261214025811 | `private_chat_flat_message_pricing` | Not present under this version |
| 20261214030103 | `private_chat_free_message_per_participant` | Not present under this version |
| 20261214032351 | `unify_member_notifications_and_social_activity` | Not present under this version |
| 20261214032411 | `correct_unified_notification_read_status` | Not present under this version |
| 20261214032601 | `route_public_chat_alerts_into_member_notifications` | Not present under this version |
| 20261214033023 | `add_follow_and_social_push_notifications` | Not present under this version |
| 20261214043816 | `add_member_post_categories` | Not present under this version |
| 20261214111448 | `create_neighbourhood_groups_and_community_events` | Not present under this version |
| 20261214111500 | `enforce_community_event_capacity` | Not present under this version |
| 20261214111521 | `index_community_event_creator` | Not present under this version |
| 20261214112127 | `create_neighbourhood_group_discussions` | Not present under this version |
| 20261214112207 | `restrict_group_discussion_update_columns` | Not present under this version |
| 20261214112408 | `create_neighbourhood_group_post_reports` | Not present under this version |
| 20261214174656 | `create_neighbourhood_help_and_requests` | Not present under this version |
| 20261214174753 | `tighten_neighbourhood_help_post_resolution` | Not present under this version |
| 20261214175424 | `create_neighbourhood_polls_and_votes` | Not present under this version |
| 20261214190641 | `add_universal_search_listing_sources` | Not present under this version |
| 20261214190652 | `tighten_universal_listing_access_policies` | Not present under this version |
| 20261214192902 | `create_community_free_items` | Not present under this version |
| 20261214193025 | `consolidate_free_item_update_policy` | Not present under this version |
| 20261214193036 | `index_free_item_reviewers` | Not present under this version |
| 20261214193156 | `add_pet_details_to_lost_found` | Not present under this version |
| 20261214194304 | `add_verified_public_agency_updates` | Not present under this version |
| 20261214225735 | `make_private_chat_free` | Not present under this version |
| 20261214225843 | `preserve_wallet_return_for_free_chat` | Not present under this version |
| 20261214230024 | `enable_private_message_realtime` | Not present under this version |
| 20261214230913 | `block_links_in_private_chat` | Not present under this version |
| 20261215042626 | `add_private_aware_public_member_posts` | Not present under this version |
| 20261215053712 | `create_social_rewards_campaign_system` | Not present under this version |
| 20261215053956 | `consolidate_social_rewards_campaign_update_policy` | Not present under this version |
| 20261215054016 | `enforce_social_rewards_platform_urls_and_funding` | Not present under this version |
| 20261215054034 | `restrict_social_rewards_funding_to_approved_campaigns` | Not present under this version |
| 20261215054104 | `index_social_rewards_foreign_keys` | Not present under this version |
| 20261215054126 | `protect_social_rewards_campaign_reward_limits` | Not present under this version |
| 20261215054147 | `add_social_rewards_platform_commission` | Not present under this version |
| 20261215054219 | `allow_rejected_social_reward_funding_resubmission` | Not present under this version |
| 20261215054232 | `add_social_rewards_funding_review_note` | Not present under this version |
| 20261215055015 | `social_rewards_bank_account_settings` | `20261215055015_social_rewards_bank_account_settings.sql` |
| 20261215055253 | `social_rewards_manual_member_payouts` | `20261215055253_social_rewards_manual_member_payouts.sql` |
| 20261215055450 | `secure_social_rewards_manual_payout_updates` | `20261215055450_secure_social_rewards_manual_payout_updates.sql` |
| 20261215055911 | `index_social_reward_bank_account_updated_by` | Not present under this version |
| 20261215060030 | `atomic_social_reward_funding_confirmation` | Not present under this version |
| 20261215060156 | `social_reward_audit_log` | Not present under this version |
| 20261215062154 | `require_complete_social_reward_paid_records` | Not present under this version |
| 20261215062350 | `enforce_unique_social_reward_payout_references` | Not present under this version |
| 20261215064236 | `atomic_social_reward_member_payout` | Not present under this version |
| 20261215064449 | `atomic_social_reward_funding_rejection` | Not present under this version |
| 20261215064529 | `atomic_social_reward_campaign_review` | Not present under this version |
| 20261215064746 | `secure_atomic_social_reward_submission_review` | Not present under this version |
| 20261215064933 | `secure_social_reward_campaign_pause_resume` | Not present under this version |
| 20261215065051 | `secure_social_reward_task_submission` | Not present under this version |
| 20261215085351 | `social_reward_unique_normalized_funding_references` | Not present under this version |
| 20261215085427 | `restrict_social_reward_funding_to_manual_bank_transfer` | Not present under this version |
| 20261215085436 | `validate_social_reward_funding_campaign_ownership` | Not present under this version |
| 20261215085603 | `one_active_funding_record_per_social_reward_campaign` | Not present under this version |
| 20261215085836 | `owner_controlled_social_reward_campaign_cancellation_refunds` | Not present under this version |
| 20261215090106 | `support_unfunded_cancellation_and_finish_paused_task_reviews` | Not present under this version |
| 20261215090142 | `allow_unfunded_campaign_cancel_after_rejected_payment_claims` | Not present under this version |
| 20261215090236 | `allow_review_of_pre_pause_social_reward_submissions` | Not present under this version |
| 20261215090318 | `harden_social_reward_refund_transfer_reconciliation` | Not present under this version |
| 20261215090655 | `social_rewards_consistent_task_lock_order_and_dedupe_funding_index` | `20261215090655_social_rewards_consistent_task_lock_order_and_dedupe_funding_index.sql` |
| 20261215090819 | `social_rewards_global_transaction_reference_registry` | `20261215090819_social_rewards_global_transaction_reference_registry.sql` |

## Current Social Rewards files

- `20261215055015_social_rewards_bank_account_settings.sql`
- `20261215055253_social_rewards_manual_member_payouts.sql`
- `20261215055450_secure_social_rewards_manual_payout_updates.sql`
- `20261215060120_index_social_reward_bank_account_updated_by.sql`
- `20261215061230_atomic_social_reward_funding_confirmation.sql`
- `20261215062310_social_reward_audit_log.sql`
- `20261215090655_social_rewards_consistent_task_lock_order_and_dedupe_funding_index.sql`
- `20261215090819_social_rewards_global_transaction_reference_registry.sql`

The following recently corrected files now match the exact Supabase versions:
- `20261215090655_social_rewards_consistent_task_lock_order_and_dedupe_funding_index.sql`
- `20261215090819_social_rewards_global_transaction_reference_registry.sql`

The previous incorrectly prefixed files were removed from this branch. The applied production migrations were not re-run.

## Remaining work

1. For every production migration without an exact-prefix source file, recover the original SQL from its original authoring history or trusted backup.
2. For repository files whose prefix does not appear in production history, determine whether they are unapplied local work, superseded SQL, or migrations applied under a different version.
3. Compare each recovered migration with live database objects, policies, triggers, indexes, functions, constraints and grants before adding it to the canonical history.
4. Do not create empty placeholder files, guess migration timestamps, or reapply production migrations merely to make the history appear aligned.
5. Keep PR #2 draft until the complete migration source and clean-database replay path are verified.

## Safety status

This is an inventory only. It does not modify the production schema or migration history. It does not establish that the production database can currently be recreated from this Git branch alone.
