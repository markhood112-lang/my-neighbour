
create or replace function public.get_weekly_top_earners()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public, auth
as $function$
  with bounds as (
    select
      date_trunc('week', now() at time zone 'Africa/Lagos') at time zone 'Africa/Lagos' as week_start,
      (date_trunc('week', now() at time zone 'Africa/Lagos') + interval '7 days') at time zone 'Africa/Lagos' as week_end
  ),
  task_credits as materialized (
    select l.member_id,l.submission_id,l.amount_ngn,l.created_at,
      coalesce((select sum(a.amount_ngn) from public.social_reward_adjustment_entries a
        where a.submission_id=l.submission_id and a.adjustment_type='earner_reversal'),0) as reversed_ngn
    from public.social_reward_ledger l
    cross join bounds b
    where l.submission_id is not null and l.referral_id is null
      and l.entry_status in ('available','paid')
      and l.created_at>=b.week_start and l.created_at<b.week_end
  ),
  weekly as materialized (
    select member_id,greatest(sum(amount_ngn-reversed_ngn),0)::numeric(12,2) as amount_ngn,
      min(created_at) as first_earned_at
    from task_credits group by member_id
    having sum(amount_ngn-reversed_ngn)>0
  ),
  ranked as materialized (
    select row_number() over(order by w.amount_ngn desc,w.first_earned_at asc,w.member_id) as rank,
      w.member_id,w.amount_ngn,
      case
        when mp.is_profile_locked or nullif(btrim(mp.full_name),'') is null
          or array_length(parts.name_parts,1)<2 then 'Member'
        else parts.name_parts[1]||' '||upper(left(parts.name_parts[array_length(parts.name_parts,1)],1))||'.'
      end as display_name
    from weekly w
    join public.member_profiles mp on mp.user_id=w.member_id
    cross join lateral (select regexp_split_to_array(btrim(coalesce(mp.full_name,'')),'[[:space:]]+') as name_parts) parts
    where lower(mp.membership_status)='active'
  ),
  summary as (
    select count(*)::bigint as real_earner_count,
      coalesce(jsonb_agg(jsonb_build_object('rank',rank,'member_id',member_id,
        'display_name',display_name,'amount_ngn',amount_ngn) order by rank)
        filter(where rank<=50),'[]'::jsonb) as top_earners,
      case
        when count(*)=0 then 100::numeric
        when count(*)>=50 then coalesce((select amount_ngn from ranked where rank=50),0)+1
        else coalesce((select min(amount_ngn) from ranked),0)+1
      end as top50_entry_amount_ngn
    from ranked
  ),
  viewer as (select rank,amount_ngn from ranked where member_id=auth.uid())
  select jsonb_build_object(
    'week_start',b.week_start,'week_end',b.week_end,'top_earners',s.top_earners,
    'viewer_rank',(select rank from viewer),
    'viewer_amount_ngn',coalesce((select amount_ngn from viewer),0),
    'top50_entry_amount_ngn',s.top50_entry_amount_ngn,
    'real_earner_count',s.real_earner_count
  )
  from bounds b cross join summary s;
$function$;
revoke all on function public.get_weekly_top_earners() from public, anon;
grant execute on function public.get_weekly_top_earners() to authenticated;
