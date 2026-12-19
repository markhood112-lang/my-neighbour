-- Add whole-room reporting while preserving existing message reports.
begin;

alter table public.public_chat_reports
  alter column message_id drop not null;

create unique index if not exists public_chat_room_report_once_per_member
  on public.public_chat_reports(room_id, reported_by)
  where message_id is null;

create or replace function public.public_chat_report_room(
  p_room_id uuid,
  p_reason text,
  p_details text default ''
)
returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
  v_user uuid:=auth.uid();
  v_id uuid;
  v_details text:=left(coalesce(p_details,''),1000);
begin
  if v_user is null or not exists(
    select 1 from public.member_profiles mp
    where mp.user_id=v_user and mp.membership_status='active'
  ) then
    raise exception 'An active member account is required.';
  end if;
  if p_reason not in ('harassment','bullying','spam','hate','threats','inappropriate','other') then
    raise exception 'Choose a valid report reason.';
  end if;
  if public.public_chat_contains_link(v_details) then
    raise exception 'Links are not allowed in report details.';
  end if;
  if not exists(select 1 from public.public_chat_rooms r where r.id=p_room_id) then
    raise exception 'Public room not found.';
  end if;
  if not exists(
    select 1 from public.public_chat_memberships m
    where m.room_id=p_room_id and m.user_id=v_user and m.left_at is null
  ) then
    raise exception 'Join the room before reporting it.';
  end if;
  insert into public.public_chat_reports(room_id,message_id,reported_by,reason,details)
  values(p_room_id,null,v_user,p_reason,v_details)
  returning id into v_id;
  return v_id;
exception when unique_violation then
  raise exception 'You have already reported this room.';
end;
$$;

revoke all on function public.public_chat_report_room(uuid,text,text) from public,anon;
grant execute on function public.public_chat_report_room(uuid,text,text) to authenticated;

create or replace function public.public_chat_admin_list_reports()
returns table(
  report_id uuid,room_id uuid,room_name text,message_id uuid,message_body text,
  reported_by uuid,reporter_name text,reported_member_id uuid,
  reported_member_name text,reason text,details text,status text,created_at timestamptz
)
language plpgsql
security definer
set search_path=''
as $$
declare v_user uuid:=auth.uid();
begin
  if v_user is null or not exists(
    select 1 from public.member_profiles
    where user_id=v_user and role in ('owner','admin')
  ) then
    raise exception 'Administrator access is required.';
  end if;
  return query
  select r.id,r.room_id,rooms.name,r.message_id,
         coalesce(m.body,'[Whole room reported]'),
         r.reported_by,rp.full_name,m.sender_id,sp.full_name,
         r.reason,r.details,r.status,r.created_at
  from public.public_chat_reports r
  join public.public_chat_rooms rooms on rooms.id=r.room_id
  left join public.public_chat_messages m on m.id=r.message_id
  left join public.member_profiles rp on rp.user_id=r.reported_by
  left join public.member_profiles sp on sp.user_id=m.sender_id
  order by case when r.status='pending' then 0 else 1 end,r.created_at desc
  limit 300;
end;
$$;

revoke all on function public.public_chat_admin_list_reports() from public,anon;
grant execute on function public.public_chat_admin_list_reports() to authenticated;

commit;
