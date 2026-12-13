-- MY Neighbour: shared-browser multiple-account risk observations.
-- Browser identifiers are random and resettable; they are not proof of identity.
-- Device observations expire after 90 days unless tied to an unresolved incident.

create table if not exists public.member_device_observations (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    device_hash text not null check (device_hash ~ '^[a-f0-9]{64}$'),
    first_seen_at timestamptz not null default now(),
    last_seen_at timestamptz not null default now(),
    expires_at timestamptz not null default (now() + interval '90 days'),
    constraint member_device_observations_user_device_unique unique (user_id, device_hash)
);

create index if not exists member_device_observations_hash_expiry_idx
    on public.member_device_observations (device_hash, expires_at);

create table if not exists public.security_incidents (
    id uuid primary key default gen_random_uuid(),
    incident_type text not null check (incident_type in ('shared_device_multiple_accounts')),
    severity text not null default 'review' check (severity in ('review')),
    status text not null default 'open' check (status in ('open', 'investigating', 'resolved', 'dismissed')),
    device_hash text not null check (device_hash ~ '^[a-f0-9]{64}$'),
    detected_account_count integer not null check (detected_account_count >= 3),
    related_user_ids uuid[] not null default '{}',
    details jsonb not null default '{}'::jsonb,
    detected_at timestamptz not null default now(),
    reviewed_by uuid references auth.users(id) on delete set null,
    reviewed_at timestamptz,
    review_note text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create unique index if not exists security_incidents_one_open_device_idx
    on public.security_incidents (device_hash)
    where incident_type = 'shared_device_multiple_accounts'
      and status in ('open', 'investigating');

create index if not exists security_incidents_status_detected_idx
    on public.security_incidents (status, detected_at desc);

alter table public.member_device_observations enable row level security;
alter table public.security_incidents enable row level security;

revoke all on table public.member_device_observations from anon, authenticated;
revoke all on table public.security_incidents from anon, authenticated;
grant all on table public.member_device_observations to service_role;
grant all on table public.security_incidents to service_role;

create or replace function public.purge_expired_member_device_observations()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_deleted integer;
begin
    delete from public.member_device_observations as observation
    where observation.expires_at <= now()
      and not exists (
          select 1
          from public.security_incidents as incident
          where incident.device_hash = observation.device_hash
            and incident.status in ('open', 'investigating')
      );
    get diagnostics v_deleted = row_count;
    return v_deleted;
end;
$$;

revoke all on function public.purge_expired_member_device_observations() from public, anon, authenticated;
grant execute on function public.purge_expired_member_device_observations() to service_role;

create or replace function public.register_member_device(
    p_user_id uuid,
    p_device_hash text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_user_ids uuid[];
    v_count integer;
    v_incident_id uuid;
begin
    if p_user_id is null or p_device_hash is null or p_device_hash !~ '^[a-f0-9]{64}$' then
        raise exception 'A valid authenticated member and device identifier are required.';
    end if;

    if not exists (
        select 1 from public.member_profiles
        where user_id = p_user_id and membership_status = 'active'
    ) then
        raise exception 'An active MY Neighbour member profile is required.';
    end if;

    perform public.purge_expired_member_device_observations();

    insert into public.member_device_observations (user_id, device_hash, first_seen_at, last_seen_at, expires_at)
    values (p_user_id, p_device_hash, now(), now(), now() + interval '90 days')
    on conflict (user_id, device_hash)
    do update set last_seen_at = excluded.last_seen_at,
                  expires_at = excluded.expires_at;

    select array_agg(distinct user_id order by user_id)
      into v_user_ids
      from public.member_device_observations
     where device_hash = p_device_hash
       and expires_at > now();

    v_count := coalesce(cardinality(v_user_ids), 0);

    if v_count >= 3 then
        insert into public.security_incidents (
            incident_type, severity, status, device_hash,
            detected_account_count, related_user_ids, details
        )
        values (
            'shared_device_multiple_accounts', 'review', 'open', p_device_hash,
            v_count, v_user_ids,
            jsonb_build_object('account_count', v_count, 'detection_window_days', 90)
        )
        on conflict (device_hash)
        where incident_type = 'shared_device_multiple_accounts'
          and status in ('open', 'investigating')
        do update set detected_account_count = excluded.detected_account_count,
                      related_user_ids = excluded.related_user_ids,
                      details = excluded.details,
                      updated_at = now()
        returning id into v_incident_id;

        if v_incident_id is null then
            select id into v_incident_id
            from public.security_incidents
            where device_hash = p_device_hash
              and incident_type = 'shared_device_multiple_accounts'
              and status in ('open', 'investigating')
            order by detected_at desc
            limit 1;
        end if;
    end if;

    return jsonb_build_object(
        'account_count', v_count,
        'incident_created', v_incident_id is not null,
        'incident_id', v_incident_id
    );
end;
$$;

revoke all on function public.register_member_device(uuid, text) from public, anon, authenticated;
grant execute on function public.register_member_device(uuid, text) to service_role;

-- Run retention cleanup daily. Expired observations linked to unresolved incidents are retained.
do $$
begin
    if exists (select 1 from cron.job where jobname = 'my-neighbour-device-observation-retention') then
        perform cron.unschedule(jobid)
        from cron.job
        where jobname = 'my-neighbour-device-observation-retention';
    end if;
    perform cron.schedule(
        'my-neighbour-device-observation-retention',
        '17 2 * * *',
        'select public.purge_expired_member_device_observations();'
    );
end;
$$;
