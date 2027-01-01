alter table public.social_reward_ledger
  add column if not exists entry_type text not null default 'campaign_reward',
  add column if not exists entry_label text;

create table if not exists public.social_reward_daily_checkins (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  claim_date date not null,
  streak_day smallint not null check (streak_day between 1 and 7),
  reward_ngn numeric(12,2) not null check (reward_ngn in (5,10,15,20,50)),
  ledger_entry_id uuid not null unique references public.social_reward_ledger(id),
  created_at timestamptz not null default clock_timestamp(),
  constraint social_reward_daily_checkins_user_date_key unique(user_id,claim_date)
);

create index if not exists social_reward_daily_checkins_user_date_idx
  on public.social_reward_daily_checkins(user_id,claim_date desc);

alter table public.social_reward_daily_checkins enable row level security;
revoke all on table public.social_reward_daily_checkins from public, anon, authenticated;

create or replace function public.social_reward_daily_checkin_status()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_today date := (pg_catalog.clock_timestamp() at time zone 'Africa/Lagos')::date;
  v_last_date date;
  v_last_day integer;
  v_next_day integer := 1;
  v_streak_count integer := 0;
  v_today_claimed boolean := false;
  v_expected date;
  v_row record;
  v_days jsonb := '[]'::jsonb;
begin
  if v_user is null then
    raise exception 'Sign in first.' using errcode='42501';
  end if;
  select c.claim_date,c.streak_day into v_last_date,v_last_day
  from public.social_reward_daily_checkins c
  where c.user_id=v_user order by c.claim_date desc limit 1;
  v_today_claimed := coalesce(v_last_date=v_today,false);
  if v_last_date >= v_today - 1 then
    v_next_day := case when v_today_claimed then v_last_day when v_last_day=7 then 1 else v_last_day+1 end;
    v_expected := v_last_date;
    for v_row in
      select c.claim_date,c.streak_day,c.reward_ngn
      from public.social_reward_daily_checkins c
      where c.user_id=v_user and c.claim_date between v_today-6 and v_today
      order by c.claim_date desc
    loop
      exit when v_row.claim_date <> v_expected;
      v_streak_count := v_streak_count + 1;
      v_days := v_days || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('day',v_row.streak_day,'claim_date',v_row.claim_date,'reward_ngn',v_row.reward_ngn));
      v_expected := v_expected - 1;
    end loop;
  end if;
  return pg_catalog.jsonb_build_object('today',v_today,'today_claimed',v_today_claimed,'streak_count',v_streak_count,'next_day',v_next_day,'claimed_days',v_days);
end;
$function$;

create or replace function public.claim_social_reward_daily_checkin()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_today date := (pg_catalog.clock_timestamp() at time zone 'Africa/Lagos')::date;
  v_last_date date;
  v_last_day integer;
  v_day integer := 1;
  v_reward numeric(12,2);
  v_checkin_id uuid;
  v_ledger_id uuid;
begin
  if v_user is null then raise exception 'Sign in first.' using errcode='42501'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('daily-checkin:'||v_user::text,0));
  select c.claim_date,c.streak_day into v_last_date,v_last_day
  from public.social_reward_daily_checkins c where c.user_id=v_user order by c.claim_date desc limit 1;
  if v_last_date=v_today then
    raise exception 'You have already claimed today’s check-in bonus.' using errcode='23505';
  elsif v_last_date=v_today-1 then
    v_day := case when v_last_day=7 then 1 else v_last_day+1 end;
  else
    v_day := 1;
  end if;
  v_reward := case v_day when 1 then 5 when 2 then 5 when 3 then 10 when 4 then 10 when 5 then 15 when 6 then 20 when 7 then 50 end;
  insert into public.social_reward_ledger(member_id,amount_ngn,entry_status,entry_type,entry_label)
  values(v_user,v_reward,'available','daily_checkin','Daily check-in Day '||v_day)
  returning id into v_ledger_id;
  insert into public.social_reward_daily_checkins(user_id,claim_date,streak_day,reward_ngn,ledger_entry_id)
  values(v_user,v_today,v_day,v_reward,v_ledger_id)
  returning id into v_checkin_id;
  return pg_catalog.jsonb_build_object('checkin_id',v_checkin_id,'ledger_entry_id',v_ledger_id,'claim_date',v_today,'day',v_day,'reward_ngn',v_reward,'label','Daily check-in Day '||v_day);
end;
$function$;

revoke all on function public.social_reward_daily_checkin_status() from public,anon;
revoke all on function public.claim_social_reward_daily_checkin() from public,anon;
grant execute on function public.social_reward_daily_checkin_status() to authenticated;
grant execute on function public.claim_social_reward_daily_checkin() to authenticated;
