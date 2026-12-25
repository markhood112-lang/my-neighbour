
create or replace function private.social_reward_notify_warning()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 insert into public.social_reward_member_notifications(member_id,notification_type,message,report_id)
 values(new.member_id,'unfollow_warning',
  'Admin confirmed an unfollow report. This is warning '||new.warning_number||' of 3. Three confirmed warnings suspend new Social Rewards submissions.',
  new.report_id);
 return new;
end $$;
drop trigger if exists social_reward_warning_notification on public.social_reward_member_warnings;
create trigger social_reward_warning_notification after insert on public.social_reward_member_warnings
for each row execute function private.social_reward_notify_warning();

revoke all on function public.social_reward_available_balance(uuid) from public,anon,authenticated;
grant execute on function public.social_reward_available_balance(uuid) to service_role;
revoke all on function public.social_reward_my_balance() from public,anon;
grant execute on function public.social_reward_my_balance() to authenticated;
revoke all on function public.admin_get_social_reward_available_balance(uuid) from public,anon;
grant execute on function public.admin_get_social_reward_available_balance(uuid) to authenticated;
