alter table public.social_reward_member_warnings
  add column if not exists cycle_number integer not null default 1;

create table if not exists public.social_reward_warning_cycle_events (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references auth.users(id) on delete restrict,
  cycle_number integer not null check (cycle_number > 0),
  event_type text not null check (event_type in ('ban','lift')),
  warning_count integer not null default 0 check (warning_count >= 0),
  reason text not null,
  actor_id uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default clock_timestamp()
);
create index if not exists social_reward_warning_cycle_events_member_created_idx
  on public.social_reward_warning_cycle_events(member_id, created_at desc, id desc);
alter table public.social_reward_warning_cycle_events enable row level security;
drop policy if exists social_reward_warning_cycle_events_member_staff_read on public.social_reward_warning_cycle_events;
create policy social_reward_warning_cycle_events_member_staff_read
  on public.social_reward_warning_cycle_events for select to authenticated
  using (member_id = auth.uid() or private.social_rewards_is_staff());
grant select on public.social_reward_warning_cycle_events to authenticated;

insert into public.social_reward_warning_cycle_events(member_id,cycle_number,event_type,warning_count,reason,actor_id,created_at)
select b.member_id,
       greatest(coalesce((select max(w.cycle_number) from public.social_reward_member_warnings w where w.member_id=b.member_id),1),1),
       'ban',b.warning_count,'Existing recorded Social Rewards ban',null,b.banned_at
from public.social_reward_member_bans b
where not exists (
  select 1 from public.social_reward_warning_cycle_events e
  where e.member_id=b.member_id and e.event_type='ban' and e.created_at=b.banned_at
);

update public.social_reward_member_warnings set cycle_number=1 where cycle_number is null or cycle_number<1;

do $$
declare
  v_definition text;
  v_old text;
  v_new text;
begin
  select pg_get_functiondef('public.admin_review_social_reward_unfollow_report(uuid,text,text)'::regprocedure)
    into v_definition;
  v_old := 'declare v_actor uuid:=auth.uid();r public.social_reward_unfollow_reports%rowtype;s public.social_reward_submissions%rowtype;c public.social_reward_campaigns%rowtype;
 v_decision text:=lower(btrim(coalesce(p_decision,'''')));l public.social_reward_ledger%rowtype;v_paid numeric;v_unpaid numeric;v_debt numeric;v_warn int;v_ref public.social_reward_ledger%rowtype;v_platform numeric;w record;v_remaining numeric;v_note text:=btrim(coalesce(p_admin_note,''''));';
  v_new := 'declare v_actor uuid:=auth.uid();r public.social_reward_unfollow_reports%rowtype;s public.social_reward_submissions%rowtype;c public.social_reward_campaigns%rowtype;
 v_decision text:=lower(btrim(coalesce(p_decision,'''')));l public.social_reward_ledger%rowtype;v_paid numeric;v_unpaid numeric;v_debt numeric;v_warn int;v_ref public.social_reward_ledger%rowtype;v_platform numeric;w record;v_remaining numeric;v_note text:=btrim(coalesce(p_admin_note,''''));v_cycle int;v_last_cycle_event text;';
  if position(v_old in v_definition)=0 then raise exception 'Could not locate expected unfollow review declaration; migration stopped safely.'; end if;
  v_definition := replace(v_definition,v_old,v_new);
  v_old := '  insert into public.social_reward_member_warnings(member_id,report_id,warning_number)
  select s.member_id,r.id,coalesce(max(warning_number),0)+1 from public.social_reward_member_warnings where member_id=s.member_id;
  select warning_number into v_warn from public.social_reward_member_warnings where member_id=s.member_id order by created_at desc,id desc limit 1;
  if v_warn>=3 then insert into public.social_reward_member_bans(member_id,warning_count) values(s.member_id,v_warn)
   on conflict(member_id) do update set warning_count=excluded.warning_count,lifted_at=null,lifted_by=null,lift_reason=null;end if;';
  v_new := '  select cycle_number,event_type into v_cycle,v_last_cycle_event
    from public.social_reward_warning_cycle_events where member_id=s.member_id
    order by created_at desc,id desc limit 1;
  if v_cycle is null then v_cycle:=1;
  elsif v_last_cycle_event=''lift'' then v_cycle:=v_cycle+1;
  end if;
  select count(*)::int+1 into v_warn from public.social_reward_member_warnings
    where member_id=s.member_id and cycle_number=v_cycle;
  insert into public.social_reward_member_warnings(member_id,report_id,warning_number,cycle_number)
    values(s.member_id,r.id,v_warn,v_cycle);
  if v_warn>=3 then
    insert into public.social_reward_member_bans(member_id,warning_count)
      values(s.member_id,v_warn)
      on conflict(member_id) do update set warning_count=excluded.warning_count,banned_at=clock_timestamp(),lifted_at=null,lifted_by=null,lift_reason=null;
    if v_warn=3 then
      insert into public.social_reward_warning_cycle_events(member_id,cycle_number,event_type,warning_count,reason,actor_id)
      values(s.member_id,v_cycle,''ban'',v_warn,''Three confirmed unfollow warnings in this warning cycle.'',v_actor);
    end if;
  end if;';
  if position(v_old in v_definition)=0 then raise exception 'Could not locate expected warning allocation block; migration stopped safely.'; end if;
  v_definition := replace(v_definition,v_old,v_new);
  execute v_definition;
end $$;

create or replace function public.admin_lift_social_reward_ban(p_member_id uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_cycle integer;
  v_warning_count integer;
begin
  if v_actor is null or not private.social_rewards_is_staff() then
    raise exception 'Only Owner/Admin staff can lift bans.' using errcode='42501';
  end if;
  if p_reason is null or length(btrim(p_reason))<5 then
    raise exception 'A reason of at least five characters is required.' using errcode='22023';
  end if;
  select coalesce(max(w.cycle_number),1),count(*)::integer
    into v_cycle,v_warning_count
    from public.social_reward_member_warnings w
   where w.member_id=p_member_id
     and w.cycle_number=(select coalesce(max(w2.cycle_number),1) from public.social_reward_member_warnings w2 where w2.member_id=p_member_id);
  update public.social_reward_member_bans
     set lifted_at=clock_timestamp(),lifted_by=v_actor,lift_reason=btrim(p_reason)
   where member_id=p_member_id and lifted_at is null;
  if not found then raise exception 'No active Social Rewards ban was found.' using errcode='P0002'; end if;
  insert into public.social_reward_warning_cycle_events(member_id,cycle_number,event_type,warning_count,reason,actor_id)
  values(p_member_id,v_cycle,'lift',v_warning_count,btrim(p_reason),v_actor);
  return jsonb_build_object('member_id',p_member_id,'ban_lifted',true,'completed_cycle',v_cycle,'next_cycle',v_cycle+1);
end
$function$;
