create or replace function public.search_member_profiles_by_location(
  p_query text,
  p_location text default null
)
returns table(
  membership_number text,
  full_name text,
  username text,
  neighbourhood text,
  is_profile_locked boolean
)
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_query text := btrim(coalesce(p_query, ''));
  v_location text := btrim(coalesce(p_location, ''));
begin
  if auth.uid() is null then
    raise exception 'Authentication required to search members.'
      using errcode = '28000';
  end if;

  if char_length(v_query) < 2 or char_length(v_query) > 50
     or char_length(v_location) > 80 then
    return;
  end if;

  return query
  select
    mp.membership_number,
    case when mp.is_profile_locked then null::text else mp.full_name end,
    mp.username,
    mp.neighbourhood,
    mp.is_profile_locked
  from public.member_profiles as mp
  where mp.membership_status = 'active'
    and mp.user_id <> auth.uid()
    and (
      position(lower(v_query) in lower(mp.username)) > 0
      or position(lower(v_query) in lower(mp.neighbourhood)) > 0
      or (
        not mp.is_profile_locked
        and position(lower(v_query) in lower(mp.full_name)) > 0
      )
    )
    and (
      v_location = ''
      or position(lower(v_location) in lower(mp.neighbourhood)) > 0
    )
  order by mp.username
  limit 20;
end;
$function$;

revoke all on function public.search_member_profiles_by_location(text,text) from public, anon;
grant execute on function public.search_member_profiles_by_location(text,text) to authenticated;
