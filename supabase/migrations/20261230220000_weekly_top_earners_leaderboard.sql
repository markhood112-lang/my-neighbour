
create or replace function public.get_weekly_top_earners()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $function$
declare
  v_week_start timestamptz;
  v_week_end timestamptz;
  v_top jsonb := '[]'::jsonb;
  v_viewer_rank bigint;
  v_viewer_amount numeric(12,2) := 0;
  v_total bigint := 0;
  v_cutoff numeric(12,2);
  v_entry_amount numeric(12,2);
begin
  if auth.uid() is null then
    raise exception 'Authentication is required.' using errcode = '42501';
  end if;
  v_week_start := date_trunc('week', now() at time zone 'Africa/Lagos') at time zone 'Africa/Lagos';
  v_week_end := v_week_start + interval '7 days';
  with task_credits as (
    select l.member_id,l.submission_id,l.amount_ngn,l.created_at,
      coalesce((select sum(a.amount_ngn) from public.social_reward_adjustment_entries a
        where a.submission_id=l.submission_id and a.adjustment_type='earner_reversal'),0) as reversed_ngn
    from public.social_reward_ledger l
    where l.submission_id is not null and l.referral_id is null
      and l.entry_status in ('available','paid')
      and l.created_at>=v_week_start and l.created_at<v_week_end
  ), weekly as (
    select member_id,greatest(sum(amount_ngn-reversed_ngn),0)::numeric(12,2) as amount_ngn,
      min(created_at) as first_earned_at
    from task_credits group by member_id
    having sum(amount_ngn-reversed_ngn)>0
  ), ranked as (
    select row_number() over(order by w.amount_ngn desc,w.first_earned_at asc,w.member_id) as rank,
      w.member_id,w.amount_ngn,
      case when mp.is_profile_locked or nullif(btrim(mp.full_name),'') is null then 'Member'
      else (regexp_split_to_array(btrim(mp.full_name),'[[:space:]]+'))[1] ||
        case when array_length(regexp_split_to_array(btrim(mp.full_name),'[[:space:]]+'),1)>1
        then ' '||upper(left((regexp_split_to_array(btrim(mp.full_name),'[[:space:]]+'))[
          array_length(regexp_split_to_array(btrim(mp.full_name),'[[:space:]]+'),1)],1))||'.'
        else '' end end as display_name
    from weekly w join public.member_profiles mp on mp.user_id=w.member_id
    where lower(mp.membership_status)='active'
  )
  select count(*),coalesce(jsonb_agg(jsonb_build_object('rank',r.rank,'member_id',r.member_id,
    'display_name',r.display_name,'amount_ngn',r.amount_ngn) order by r.rank)
    filter(where r.rank<=50),'[]'::jsonb)
  into v_total,v_top from ranked r;
  with weekly as (
    select l.member_id,greatest(sum(l.amount_ngn-coalesce((select sum(a.amount_ngn)
      from public.social_reward_adjustment_entries a where a.submission_id=l.submission_id
      and a.adjustment_type='earner_reversal'),0)),0)::numeric(12,2) as amount_ngn,
      min(l.created_at) as first_earned_at
    from public.social_reward_ledger l
    where l.submission_id is not null and l.referral_id is null
      and l.entry_status in ('available','paid')
      and l.created_at>=v_week_start and l.created_at<v_week_end
    group by l.member_id
    having sum(l.amount_ngn-coalesce((select sum(a.amount_ngn)
      from public.social_reward_adjustment_entries a where a.submission_id=l.submission_id
      and a.adjustment_type='earner_reversal'),0))>0
  ), ranked as (
    select row_number() over(order by w.amount_ngn desc,w.first_earned_at asc,w.member_id) as rank,
      w.member_id,w.amount_ngn
    from weekly w join public.member_profiles mp on mp.user_id=w.member_id
    where lower(mp.membership_status)='active'
  )
  select r.rank,r.amount_ngn into v_viewer_rank,v_viewer_amount
  from ranked r where r.member_id=auth.uid();
  if v_total=0 then
    v_entry_amount:=100;
  elsif v_total>=50 then
    with weekly as (
      select l.member_id,greatest(sum(l.amount_ngn-coalesce((select sum(a.amount_ngn)
        from public.social_reward_adjustment_entries a where a.submission_id=l.submission_id
        and a.adjustment_type='earner_reversal'),0)),0)::numeric(12,2) as amount_ngn,
        min(l.created_at) as first_earned_at
      from public.social_reward_ledger l
      join public.member_profiles mp on mp.user_id=l.member_id
      where l.submission_id is not null and l.referral_id is null
        and l.entry_status in ('available','paid')
        and l.created_at>=v_week_start and l.created_at<v_week_end
        and lower(mp.membership_status)='active'
      group by l.member_id
      having sum(l.amount_ngn-coalesce((select sum(a.amount_ngn)
        from public.social_reward_adjustment_entries a where a.submission_id=l.submission_id
        and a.adjustment_type='earner_reversal'),0))>0
    ), ranked as (
      select row_number() over(order by amount_ngn desc,first_earned_at asc,member_id) as rank,amount_ngn
      from weekly
    )
    select amount_ngn into v_cutoff from ranked where rank=50;
    v_entry_amount:=coalesce(v_cutoff,0)+1;
  else
    select min(amount_ngn) into v_cutoff from (
      select greatest(sum(l.amount_ngn-coalesce((select sum(a.amount_ngn)
        from public.social_reward_adjustment_entries a where a.submission_id=l.submission_id
        and a.adjustment_type='earner_reversal'),0)),0)::numeric(12,2) as amount_ngn
      from public.social_reward_ledger l
      join public.member_profiles mp on mp.user_id=l.member_id
      where l.submission_id is not null and l.referral_id is null
        and l.entry_status in ('available','paid')
        and l.created_at>=v_week_start and l.created_at<v_week_end
        and lower(mp.membership_status)='active'
      group by l.member_id
      having sum(l.amount_ngn-coalesce((select sum(a.amount_ngn)
        from public.social_reward_adjustment_entries a where a.submission_id=l.submission_id
        and a.adjustment_type='earner_reversal'),0))>0
    ) lowest;
    v_entry_amount:=coalesce(v_cutoff,0)+1;
  end if;
  return jsonb_build_object('week_start',v_week_start,'week_end',v_week_end,
    'top_earners',v_top,'viewer_rank',v_viewer_rank,
    'viewer_amount_ngn',coalesce(v_viewer_amount,0),
    'top50_entry_amount_ngn',v_entry_amount,'real_earner_count',v_total);
end;
$function$;
revoke all on function public.get_weekly_top_earners() from public, anon;
grant execute on function public.get_weekly_top_earners() to authenticated;
