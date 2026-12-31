-- Phase 1: secure existing per-device subscriptions and add an authenticated test-send path.
alter table private.member_push_subscriptions enable row level security;
drop policy if exists member_push_subscriptions_select_own on private.member_push_subscriptions;
drop policy if exists member_push_subscriptions_insert_own on private.member_push_subscriptions;
drop policy if exists member_push_subscriptions_update_own on private.member_push_subscriptions;
drop policy if exists member_push_subscriptions_delete_own on private.member_push_subscriptions;
create policy member_push_subscriptions_select_own on private.member_push_subscriptions
 for select to authenticated using ((select auth.uid()) = user_id);
create policy member_push_subscriptions_insert_own on private.member_push_subscriptions
 for insert to authenticated with check ((select auth.uid()) = user_id);
create policy member_push_subscriptions_update_own on private.member_push_subscriptions
 for update to authenticated using ((select auth.uid()) = user_id)
 with check ((select auth.uid()) = user_id);
create policy member_push_subscriptions_delete_own on private.member_push_subscriptions
 for delete to authenticated using ((select auth.uid()) = user_id);

create or replace function public.queue_my_push_test_notification()
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user_id uuid := auth.uid(); v_notification_id uuid;
begin
 if v_user_id is null then raise exception 'Authentication required'; end if;
 if not exists(select 1 from private.member_notification_preferences p where p.user_id=v_user_id and p.push_enabled) then
  raise exception 'Turn on phone notifications first.';
 end if;
 if not exists(select 1 from private.member_push_subscriptions s where s.user_id=v_user_id) then
  raise exception 'No phone subscription found. Turn on phone notifications first.';
 end if;
 insert into private.member_notifications(user_id,notification_type,title,body,link_path,metadata,dedupe_key)
 values(v_user_id,'system','MY Neighbour test notification','Your phone notifications are working.','member.html#page-notifications',
  jsonb_build_object('push_test',true,'destination','notifications'),'push-test:'||gen_random_uuid()::text)
 returning id into v_notification_id;
 insert into private.member_push_deliveries(notification_id,subscription_id,user_id)
 select v_notification_id,s.id,v_user_id from private.member_push_subscriptions s where s.user_id=v_user_id
 on conflict(notification_id,subscription_id) do nothing;
 return v_notification_id;
end;
$$;
revoke all on function public.queue_my_push_test_notification() from public,anon;
grant execute on function public.queue_my_push_test_notification() to authenticated;

create or replace function public.claim_member_push_test_deliveries(p_user_id uuid,p_limit integer default 10)
returns table(delivery_id uuid,endpoint text,p256dh text,auth_key text,notification_title text,notification_body text,link_path text,notification_metadata jsonb)
language plpgsql security definer set search_path=''
as $$
begin
 if p_user_id is null then raise exception 'User id required'; end if;
 return query
 with picked as (
  select d.id from private.member_push_deliveries d
  join private.member_notifications n on n.id=d.notification_id
  where d.user_id=p_user_id and n.metadata->>'push_test'='true'
   and d.status in ('pending','processing') and d.next_attempt_at<=now() and d.attempts<5
   and (n.expires_at is null or n.expires_at>now())
  order by d.created_at for update of d skip locked
  limit greatest(1,least(coalesce(p_limit,10),20))
 ), claimed as (
  update private.member_push_deliveries d set status='processing',attempts=d.attempts+1
  from picked where d.id=picked.id
  returning d.id,d.notification_id,d.subscription_id,d.user_id
 )
 select c.id,s.endpoint,s.p256dh,s.auth_key,n.title,n.body,n.link_path,n.metadata
 from claimed c
 join private.member_push_subscriptions s on s.id=c.subscription_id
 join private.member_notifications n on n.id=c.notification_id;
end;
$$;
revoke all on function public.claim_member_push_test_deliveries(uuid,integer) from public,anon,authenticated;
grant execute on function public.claim_member_push_test_deliveries(uuid,integer) to service_role;
