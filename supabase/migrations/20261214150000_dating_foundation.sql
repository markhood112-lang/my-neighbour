-- Additive dating foundation for MY Neighbour.
-- Existing auth users, member profiles, wallets, payments, conversations and messages are retained.
-- Dating profiles are private by default until each member opts into discovery.

create table if not exists public.dating_profiles (
  user_id uuid primary key references public.member_profiles(user_id) on delete cascade,
  bio text not null default '' check (char_length(bio) <= 1000),
  city text,
  country text,
  interests text[] not null default '{}'::text[],
  relationship_goal text check (
    relationship_goal is null or relationship_goal in
    ('long_term', 'marriage', 'friendship', 'casual', 'not_sure')
  ),
  is_discoverable boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint dating_profiles_city_length check (city is null or char_length(city) <= 100),
  constraint dating_profiles_country_length check (country is null or char_length(country) <= 100),
  constraint dating_profiles_interests_count check (cardinality(interests) <= 30)
);

create table if not exists public.dating_preferences (
  user_id uuid primary key references public.member_profiles(user_id) on delete cascade,
  preferred_sexes text[] not null default array['male','female']::text[],
  min_age integer not null default 18 check (min_age between 18 and 99),
  max_age integer not null default 99 check (max_age between 18 and 99),
  preferred_city text,
  preferred_country text,
  updated_at timestamptz not null default now(),
  constraint dating_preferences_age_order check (min_age <= max_age),
  constraint dating_preferences_sexes check (
    cardinality(preferred_sexes) between 1 and 2
    and preferred_sexes <@ array['male','female']::text[]
  )
);

create table if not exists public.dating_likes (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references public.member_profiles(user_id) on delete cascade,
  recipient_id uuid not null references public.member_profiles(user_id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint dating_likes_not_self check (sender_id <> recipient_id),
  constraint dating_likes_one_per_pair unique (sender_id, recipient_id)
);

create table if not exists public.dating_matches (
  id uuid primary key default gen_random_uuid(),
  user_low uuid not null references public.member_profiles(user_id) on delete cascade,
  user_high uuid not null references public.member_profiles(user_id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint dating_matches_distinct_users check (user_low < user_high),
  constraint dating_matches_one_pair unique (user_low, user_high)
);

create index if not exists dating_profiles_discovery_idx
  on public.dating_profiles (is_discoverable, updated_at desc);
create index if not exists dating_likes_recipient_idx
  on public.dating_likes (recipient_id, created_at desc);
create index if not exists dating_matches_user_low_idx
  on public.dating_matches (user_low, created_at desc);
create index if not exists dating_matches_user_high_idx
  on public.dating_matches (user_high, created_at desc);

create or replace function public.touch_dating_updated_at()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists dating_profiles_touch_updated_at on public.dating_profiles;
create trigger dating_profiles_touch_updated_at
before update on public.dating_profiles
for each row execute function public.touch_dating_updated_at();

drop trigger if exists dating_preferences_touch_updated_at on public.dating_preferences;
create trigger dating_preferences_touch_updated_at
before update on public.dating_preferences
for each row execute function public.touch_dating_updated_at();

alter table public.dating_profiles enable row level security;
alter table public.dating_preferences enable row level security;
alter table public.dating_likes enable row level security;
alter table public.dating_matches enable row level security;

drop policy if exists "Members manage their own dating profile" on public.dating_profiles;
create policy "Members manage their own dating profile"
on public.dating_profiles
for all to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));

drop policy if exists "Members manage their own dating preferences" on public.dating_preferences;
create policy "Members manage their own dating preferences"
on public.dating_preferences
for all to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));

drop policy if exists "Members can read likes they sent" on public.dating_likes;
create policy "Members can read likes they sent"
on public.dating_likes
for select to authenticated
using (sender_id = (select auth.uid()));

drop policy if exists "Members can read their own matches" on public.dating_matches;
create policy "Members can read their own matches"
on public.dating_matches
for select to authenticated
using (
  user_low = (select auth.uid())
  or user_high = (select auth.uid())
);

revoke all on public.dating_profiles from anon, authenticated;
revoke all on public.dating_preferences from anon, authenticated;
revoke all on public.dating_likes from anon, authenticated;
revoke all on public.dating_matches from anon, authenticated;
grant select, insert, update on public.dating_profiles to authenticated;
grant select, insert, update on public.dating_preferences to authenticated;
grant select on public.dating_likes to authenticated;
grant select on public.dating_matches to authenticated;

create or replace function public.discover_dating_profiles(
  p_limit integer default 20,
  p_offset integer default 0
)
returns table (
  user_id uuid,
  username text,
  full_name text,
  age integer,
  city text,
  country text,
  bio text,
  interests text[],
  relationship_goal text,
  avatar_path text,
  cover_path text
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_my_sex text;
  v_my_city text;
  v_my_country text;
  v_min_age integer;
  v_max_age integer;
  v_preferred_sexes text[];
  v_preferred_city text;
  v_preferred_country text;
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;

  select mp.sex into v_my_sex
  from public.member_profiles mp
  where mp.user_id = v_user_id and mp.membership_status = 'active';

  if v_my_sex is null then
    raise exception 'An active member profile is required';
  end if;

  select dp.city, dp.country, coalesce(pref.min_age, 18),
         coalesce(pref.max_age, 99),
         coalesce(pref.preferred_sexes, array['male','female']::text[]),
         pref.preferred_city, pref.preferred_country
    into v_my_city, v_my_country, v_min_age, v_max_age,
         v_preferred_sexes, v_preferred_city, v_preferred_country
  from public.dating_profiles dp
  left join public.dating_preferences pref on pref.user_id = v_user_id
  where dp.user_id = v_user_id;

  if not found then
    raise exception 'Complete your dating profile before discovering people';
  end if;

  return query
  select
    candidate.user_id,
    candidate.username,
    candidate.full_name,
    extract(year from age(current_date, candidate.date_of_birth))::integer,
    dating.city,
    dating.country,
    dating.bio,
    dating.interests,
    dating.relationship_goal,
    candidate.avatar_path,
    candidate.cover_path
  from public.member_profiles candidate
  join public.dating_profiles dating on dating.user_id = candidate.user_id
  left join public.dating_preferences candidate_pref on candidate_pref.user_id = candidate.user_id
  where candidate.user_id <> v_user_id
    and candidate.membership_status = 'active'
    and dating.is_discoverable = true
    and candidate.sex = any(v_preferred_sexes)
    and extract(year from age(current_date, candidate.date_of_birth))::integer
        between v_min_age and v_max_age
    and extract(year from age(current_date, candidate.date_of_birth))::integer
        between coalesce(candidate_pref.min_age, 18) and coalesce(candidate_pref.max_age, 99)
    and (
      candidate_pref.user_id is null
      or v_my_sex = any(candidate_pref.preferred_sexes)
    )
    and (
      v_preferred_city is null
      or lower(coalesce(dating.city, '')) = lower(v_preferred_city)
    )
    and (
      v_preferred_country is null
      or lower(coalesce(dating.country, '')) = lower(v_preferred_country)
    )
    and (
      candidate_pref.preferred_city is null
      or lower(coalesce(v_my_city, '')) = lower(candidate_pref.preferred_city)
    )
    and (
      candidate_pref.preferred_country is null
      or lower(coalesce(v_my_country, '')) = lower(candidate_pref.preferred_country)
    )
    and not exists (
      select 1 from public.dating_likes sent
      where sent.sender_id = v_user_id and sent.recipient_id = candidate.user_id
    )
  order by dating.updated_at desc, candidate.created_at desc
  limit greatest(1, least(coalesce(p_limit, 20), 50))
  offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

create or replace function public.create_dating_match_after_like()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if exists (
    select 1
    from public.dating_likes reciprocal
    where reciprocal.sender_id = new.recipient_id
      and reciprocal.recipient_id = new.sender_id
  ) then
    insert into public.dating_matches (user_low, user_high)
    values (least(new.sender_id, new.recipient_id), greatest(new.sender_id, new.recipient_id))
    on conflict (user_low, user_high) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists dating_likes_create_match on public.dating_likes;
create trigger dating_likes_create_match
after insert on public.dating_likes
for each row execute function public.create_dating_match_after_like();

create or replace function public.send_dating_like(p_recipient_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_sender_id uuid := auth.uid();
begin
  if v_sender_id is null then
    raise exception 'Authentication required';
  end if;
  if p_recipient_id is null or p_recipient_id = v_sender_id then
    raise exception 'Invalid dating profile';
  end if;
  if not exists (
    select 1 from public.discover_dating_profiles(50, 0) d
    where d.user_id = p_recipient_id
  ) then
    raise exception 'This profile is not currently available to like';
  end if;

  insert into public.dating_likes (sender_id, recipient_id)
  values (v_sender_id, p_recipient_id)
  on conflict (sender_id, recipient_id) do nothing;

  return exists (
    select 1 from public.dating_matches m
    where m.user_low = least(v_sender_id, p_recipient_id)
      and m.user_high = greatest(v_sender_id, p_recipient_id)
  );
end;
$$;

create or replace function public.remove_dating_like(p_recipient_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_sender_id uuid := auth.uid();
begin
  if v_sender_id is null then
    raise exception 'Authentication required';
  end if;
  delete from public.dating_likes
  where sender_id = v_sender_id and recipient_id = p_recipient_id;
  return found;
end;
$$;

create or replace function public.get_dating_matches()
returns table (
  match_id uuid,
  matched_user_id uuid,
  username text,
  full_name text,
  age integer,
  city text,
  country text,
  bio text,
  interests text[],
  relationship_goal text,
  avatar_path text,
  matched_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;

  return query
  select
    m.id,
    other.user_id,
    other.username,
    other.full_name,
    extract(year from age(current_date, other.date_of_birth))::integer,
    dating.city,
    dating.country,
    dating.bio,
    dating.interests,
    dating.relationship_goal,
    other.avatar_path,
    m.created_at
  from public.dating_matches m
  join public.member_profiles other
    on other.user_id = case when m.user_low = v_user_id then m.user_high else m.user_low end
  join public.dating_profiles dating on dating.user_id = other.user_id
  where v_user_id in (m.user_low, m.user_high)
    and other.membership_status = 'active'
  order by m.created_at desc;
end;
$$;

revoke all on function public.touch_dating_updated_at() from public, anon, authenticated;
revoke all on function public.create_dating_match_after_like() from public, anon, authenticated;
revoke all on function public.discover_dating_profiles(integer, integer) from public, anon;
revoke all on function public.send_dating_like(uuid) from public, anon;
revoke all on function public.remove_dating_like(uuid) from public, anon;
revoke all on function public.get_dating_matches() from public, anon;
grant execute on function public.discover_dating_profiles(integer, integer) to authenticated;
grant execute on function public.send_dating_like(uuid) to authenticated;
grant execute on function public.remove_dating_like(uuid) to authenticated;
grant execute on function public.get_dating_matches() to authenticated;
