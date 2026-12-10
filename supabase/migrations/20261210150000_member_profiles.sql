-- MY Neighbour: first member-profile foundation.
-- Review this migration before running it in Supabase.
-- This file is saved in GitHub only; it has NOT been applied to the live database.

create sequence if not exists public.member_number_seq
    start with 1
    increment by 1
    no cycle;

create table if not exists public.member_profiles (
    user_id uuid primary key references auth.users(id) on delete cascade,
    membership_number text not null unique,
    full_name text not null,
    username text not null,
    date_of_birth date not null,
    sex text not null check (sex in ('male', 'female')),
    neighbourhood text not null,
    phone_e164 text not null,
    phone_verified boolean not null default false,
    membership_status text not null default 'pending'
        check (membership_status in ('pending', 'verified', 'rejected', 'suspended')),
    role text not null default 'member',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint member_profiles_username_format
        check (username ~ '^[a-z0-9_]{3,20}$')
);

create unique index if not exists member_profiles_username_lower_unique
    on public.member_profiles (lower(username));

-- A phone number becomes unique only after it has been verified.
create unique index if not exists member_profiles_verified_phone_unique
    on public.member_profiles (phone_e164)
    where phone_verified = true;

alter table public.member_profiles enable row level security;

drop policy if exists "Members can read their own profile" on public.member_profiles;
create policy "Members can read their own profile"
    on public.member_profiles
    for select
    to authenticated
    using (auth.uid() = user_id);

-- Members cannot directly create, edit, or delete protected profile records.
revoke all on table public.member_profiles from anon, authenticated;
grant select on table public.member_profiles to authenticated;
grant all on table public.member_profiles to service_role;

create or replace function public.create_member_profile_after_email_verification()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_meta jsonb;
    v_full_name text;
    v_username text;
    v_dob date;
    v_sex text;
    v_today date;
    v_neighbourhood text;
    v_phone_raw text;
    v_phone_digits text;
    v_phone_e164 text;
    v_membership_number text;
begin
    -- A profile is created only after Supabase confirms the email address.
    if new.email_confirmed_at is null then
        return new;
    end if;

    -- Keep the operation safe if Supabase fires the trigger more than once.
    if exists (
        select 1
        from public.member_profiles
        where user_id = new.id
    ) then
        return new;
    end if;

    v_meta := coalesce(new.raw_user_meta_data, '{}'::jsonb);
    v_full_name := nullif(btrim(v_meta ->> 'full_name'), '');
    v_username := lower(nullif(btrim(v_meta ->> 'username'), ''));
    v_neighbourhood := nullif(btrim(v_meta ->> 'neighbourhood'), '');
    v_phone_raw := coalesce(v_meta ->> 'phone', '');
    v_dob := nullif(v_meta ->> 'date_of_birth', '')::date;
    v_sex := lower(nullif(btrim(v_meta ->> 'sex'), ''));
    v_today := (clock_timestamp() at time zone 'Africa/Lagos')::date;

    if v_full_name is null then
        raise exception 'A full name is required to create a member profile.';
    end if;
    if v_username is null or v_username !~ '^[a-z0-9_]{3,20}$' then
        raise exception 'Username must contain 3 to 20 letters, numbers or underscores.';
    end if;
    if v_neighbourhood is null then
        raise exception 'A neighbourhood is required to create a member profile.';
    end if;
    if v_dob is null or v_dob > (v_today - interval '18 years')::date then
        raise exception 'Members must be at least 18 years old.';
    end if;
    if v_sex not in ('male', 'female') or v_sex is null then
        raise exception 'Please select male or female for the sex field.';
    end if;

    v_phone_digits := regexp_replace(v_phone_raw, '[^0-9]', '', 'g');
    if v_phone_digits ~ '^0[789][01][0-9]{8}$' then
        v_phone_e164 := '+234' || substr(v_phone_digits, 2);
    elsif v_phone_digits ~ '^234[789][01][0-9]{8}$' then
        v_phone_e164 := '+' || v_phone_digits;
    else
        raise exception 'A valid Nigerian phone number is required.';
    end if;

    v_membership_number :=
        'MN-' || lpad(
            nextval('public.member_number_seq')::text,
            greatest(6, length(currval('public.member_number_seq')::text)),
            '0'
        );

    insert into public.member_profiles (
        user_id,
        membership_number,
        full_name,
        username,
        date_of_birth,
        sex,
        neighbourhood,
        phone_e164,
        phone_verified,
        membership_status,
        role
    ) values (
        new.id,
        v_membership_number,
        v_full_name,
        v_username,
        v_dob,
        v_sex,
        v_neighbourhood,
        v_phone_e164,
        false,
        'pending',
        'member'
    );

    return new;
end;
$$;

drop trigger if exists on_auth_user_created_member_profile on auth.users;
create trigger on_auth_user_created_member_profile
    after insert on auth.users
    for each row
    execute function public.create_member_profile_after_email_verification();

drop trigger if exists on_auth_email_verified_member_profile on auth.users;
create trigger on_auth_email_verified_member_profile
    after update of email_confirmed_at on auth.users
    for each row
    when (old.email_confirmed_at is null and new.email_confirmed_at is not null)
    execute function public.create_member_profile_after_email_verification();


-- Public profile lookup returns only approved public fields.
-- Private data (date of birth, phone, and email) is never returned here.
create or replace function public.get_public_member_profile(p_username text)
returns table (
    membership_number text,
    full_name text,
    username text,
    neighbourhood text,
    sex text,
    membership_status text
)
language sql
stable
security definer
set search_path = pg_catalog, public
as $
    select
        mp.membership_number,
        mp.full_name,
        mp.username,
        mp.neighbourhood,
        mp.sex,
        mp.membership_status
    from public.member_profiles as mp
    where lower(mp.username) = lower(btrim(p_username))
    limit 1;
$;

revoke all on function public.get_public_member_profile(text) from public, anon;
grant execute on function public.get_public_member_profile(text) to authenticated;

revoke all on function public.create_member_profile_after_email_verification() from public, anon, authenticated;
