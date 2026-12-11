-- Align database phone validation with the MY Neighbour signup form.
-- This is a new corrective migration; do not rewrite or rerun the original
-- member-profile migration.

create or replace function public.create_member_profile_after_signup()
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
    -- Create the profile immediately when the auth account is created.
    -- Email confirmation is deliberately not required.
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

    -- Remove formatting, then accept local and international Nigerian formats.
    v_phone_digits := regexp_replace(v_phone_raw, '[^0-9]', '', 'g');

    if left(v_phone_digits, 2) = '00' then
        v_phone_digits := substr(v_phone_digits, 3);
    end if;
    if left(v_phone_digits, 3) = '234' then
        v_phone_digits := substr(v_phone_digits, 4);
    end if;
    if left(v_phone_digits, 1) = '0' then
        v_phone_digits := substr(v_phone_digits, 2);
    end if;

    -- Ten national digits beginning with 7, 8 or 9 are required.
    if v_phone_digits !~ '^[789][0-9]{9}$' then
        raise exception 'A valid Nigerian phone number is required.';
    end if;

    v_phone_e164 := '+234' || v_phone_digits;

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
        'active',
        'member'
    );

    return new;
end;
$$;
