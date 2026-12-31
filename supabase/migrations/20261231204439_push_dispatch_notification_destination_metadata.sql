-- Include notification metadata in the dispatcher payload so push clicks can reuse in-app destinations.
create or replace function public.claim_member_push_deliveries_with_metadata(p_limit integer default 50)
returns table(delivery_id uuid,endpoint text,p256dh text,auth_key text,notification_title text,notification_body text,link_path text,notification_metadata jsonb)
language sql security definer set search_path=''
as $$
 select c.delivery_id,c.endpoint,c.p256dh,c.auth_key,c.notification_title,c.notification_body,c.link_path,n.metadata
 from public.claim_member_push_deliveries(p_limit) c
 join private.member_push_deliveries d on d.id=c.delivery_id
 join private.member_notifications n on n.id=d.notification_id;
$$;
revoke all on function public.claim_member_push_deliveries_with_metadata(integer) from public,anon,authenticated;
grant execute on function public.claim_member_push_deliveries_with_metadata(integer) to service_role;
