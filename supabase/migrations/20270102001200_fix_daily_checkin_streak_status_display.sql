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
  if v_user is null then raise exception 'Sign in first.' using errcode='42501'; end if;
  select c.claim_date,c.streak_day into v_last_date,v_last_day
  from public.social_reward_daily_checkins c where c.user_id=v_user order by c.claim_date desc limit 1;
  v_today_claimed := coalesce(v_last_date=v_today,false);
  if v_last_date >= v_today - 1 then
    v_next_day := case when v_today_claimed then v_last_day when v_last_day=7 then 1 else v_last_day+1 end;
    v_streak_count := v_last_day;
    v_expected := v_last_date;
    for v_row in
      select c.claim_date,c.streak_day,c.reward_ngn
      from public.social_reward_daily_checkins c
      where c.user_id=v_user and c.claim_date between v_last_date-6 and v_last_date
      order by c.claim_date desc
    loop
      exit when v_row.claim_date <> v_expected;
      v_days := v_days || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('day',v_row.streak_day,'claim_date',v_row.claim_date,'reward_ngn',v_row.reward_ngn));
      v_expected := v_expected - 1;
    end loop;
  end if;
  return pg_catalog.jsonb_build_object('today',v_today,'today_claimed',v_today_claimed,'streak_count',v_streak_count,'next_day',v_next_day,'claimed_days',v_days);
end;
$function$;
