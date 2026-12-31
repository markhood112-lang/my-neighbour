-- Allow the notification types emitted by the missing Social Rewards event triggers.
alter table private.member_notifications
  drop constraint if exists member_notifications_notification_type_check;

alter table private.member_notifications
  add constraint member_notifications_notification_type_check
  check (notification_type = any (array[
    'like','comment','reply','follow','announcement','marketplace','job','chat',
    'account','system','community','safety','proof_approved','proof_rejected',
    'withdrawal_paid','withdrawal_rejected','referral_bonus','advertiser_new_proof',
    'campaign_available','proof_dispute','deposit_submitted','deposit_confirmed',
    'deposit_rejected','withdrawal_requested','referral_signup'
  ]::text[]));
