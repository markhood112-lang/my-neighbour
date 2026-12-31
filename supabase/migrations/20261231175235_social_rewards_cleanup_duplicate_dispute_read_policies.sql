-- Keep one combined RLS read policy for dispute owners and staff.
drop policy if exists "Members view own social reward disputes" on public.social_reward_submission_disputes;
drop policy if exists "Staff view social reward disputes" on public.social_reward_submission_disputes;
