
create or replace function private.social_reward_fill_reversal_withdrawal_review()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.status='rejected' and old.status='pending'
   and new.rejection_reason='Cancelled due to confirmed unfollow reversal' then
  new.reviewed_by:=coalesce(new.reviewed_by,auth.uid());
  new.reviewed_at:=coalesce(new.reviewed_at,clock_timestamp());
 end if;
 return new;
end $$;
drop trigger if exists social_reward_reversal_withdrawal_review_fields on public.social_reward_withdrawal_requests;
create trigger social_reward_reversal_withdrawal_review_fields before update of status on public.social_reward_withdrawal_requests
for each row execute function private.social_reward_fill_reversal_withdrawal_review();
