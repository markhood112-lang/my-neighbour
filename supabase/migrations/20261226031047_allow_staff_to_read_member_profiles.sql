-- Allow active owners and administrators to list member profiles in the unified Admin Panel.
-- Row-level security remains enabled; regular members retain access only to their own profile.

grant select on table public.member_profiles to authenticated;

drop policy if exists "Owner and admins can read all member profiles" on public.member_profiles;
create policy "Owner and admins can read all member profiles"
  on public.member_profiles
  for select
  to authenticated
  using (private.social_rewards_is_staff());
