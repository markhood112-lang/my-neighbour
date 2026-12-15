-- Published campaign details remain readable on their permanent feed posts
-- after completion or while paused. Only active, funded campaigns accept tasks.
drop policy if exists "Social rewards campaigns visible to active members"
  on public.social_reward_campaigns;

create policy "Social rewards campaigns visible to active members"
  on public.social_reward_campaigns
  for select
  to authenticated
  using (
    advertiser_id = (select auth.uid())
    or (select private.social_rewards_is_staff())
    or (
      funding_status = 'funded'
      and status in ('active','paused','completed')
      and exists (
        select 1
        from public.member_profiles mp
        where mp.user_id = (select auth.uid())
          and lower(coalesce(mp.membership_status,'')) = 'active'
      )
    )
  );
