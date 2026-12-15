create table if not exists public.social_reward_audit_log (
  id bigint generated always as identity primary key,
  event_at timestamptz not null default now(),
  actor_id uuid,
  table_name text not null,
  record_id uuid not null,
  action text not null check (action in ('INSERT','UPDATE','DELETE')),
  details jsonb not null default '{}'::jsonb
);

create index if not exists social_reward_audit_log_event_at_idx
  on public.social_reward_audit_log (event_at desc, id desc);
create index if not exists social_reward_audit_log_actor_event_idx
  on public.social_reward_audit_log (actor_id, event_at desc);

alter table public.social_reward_audit_log enable row level security;

drop policy if exists "Active Owner Admin can view Social Rewards audit log" on public.social_reward_audit_log;
create policy "Active Owner Admin can view Social Rewards audit log"
  on public.social_reward_audit_log
  for select to authenticated
  using (private.social_rewards_is_staff());

revoke all on public.social_reward_audit_log from anon, authenticated;
grant select on public.social_reward_audit_log to authenticated;
revoke insert, update, delete, truncate, references, trigger on public.social_reward_audit_log from anon, authenticated;

create or replace function private.social_rewards_write_audit_log()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, private, auth
as $function$
declare
  v_old jsonb := case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) else null end;
  v_new jsonb := case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) else null end;
  v_row jsonb;
  v_id uuid;
  v_details jsonb;
begin
  v_row := coalesce(v_new, v_old);
  v_id := (v_row ->> 'id')::uuid;

  if tg_table_name = 'social_reward_campaigns' then
    v_details := jsonb_build_object(
      'campaign_title', v_row -> 'campaign_title',
      'platform', v_row -> 'platform',
      'advertiser_id', v_row -> 'advertiser_id',
      'status', v_row -> 'status',
      'funding_status', v_row -> 'funding_status',
      'campaign_budget_ngn', v_row -> 'campaign_budget_ngn',
      'platform_fee_ngn', v_row -> 'platform_fee_ngn',
      'approved_completions', v_row -> 'approved_completions',
      'max_completions', v_row -> 'max_completions'
    );
  elsif tg_table_name = 'social_reward_funding_records' then
    v_details := jsonb_build_object(
      'campaign_id', v_row -> 'campaign_id',
      'advertiser_id', v_row -> 'advertiser_id',
      'amount_ngn', v_row -> 'amount_ngn',
      'payment_method', v_row -> 'payment_method',
      'payment_reference', v_row -> 'payment_reference',
      'status', v_row -> 'status',
      'reviewed_by', v_row -> 'reviewed_by'
    );
  elsif tg_table_name = 'social_reward_submissions' then
    v_details := jsonb_build_object(
      'campaign_id', v_row -> 'campaign_id',
      'member_id', v_row -> 'member_id',
      'member_social_handle', v_row -> 'member_social_handle',
      'reward_ngn', v_row -> 'reward_ngn',
      'status', v_row -> 'status',
      'reviewed_by', v_row -> 'reviewed_by'
    );
  elsif tg_table_name = 'social_reward_ledger' then
    v_details := jsonb_build_object(
      'campaign_id', v_row -> 'campaign_id',
      'submission_id', v_row -> 'submission_id',
      'member_id', v_row -> 'member_id',
      'amount_ngn', v_row -> 'amount_ngn',
      'entry_status', v_row -> 'entry_status',
      'payout_reference', v_row -> 'payout_reference',
      'paid_by', v_row -> 'paid_by'
    );
  else
    raise exception 'Unsupported Social Rewards audit source: %', tg_table_name;
  end if;

  insert into public.social_reward_audit_log
    (actor_id, table_name, record_id, action, details)
  values
    (auth.uid(), tg_table_name, v_id, tg_op, v_details);

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$function$;

revoke all on function private.social_rewards_write_audit_log() from public, anon, authenticated;

drop trigger if exists social_reward_campaigns_audit on public.social_reward_campaigns;
create trigger social_reward_campaigns_audit
after insert or update or delete on public.social_reward_campaigns
for each row execute function private.social_rewards_write_audit_log();

drop trigger if exists social_reward_funding_records_audit on public.social_reward_funding_records;
create trigger social_reward_funding_records_audit
after insert or update or delete on public.social_reward_funding_records
for each row execute function private.social_rewards_write_audit_log();

drop trigger if exists social_reward_submissions_audit on public.social_reward_submissions;
create trigger social_reward_submissions_audit
after insert or update or delete on public.social_reward_submissions
for each row execute function private.social_rewards_write_audit_log();

drop trigger if exists social_reward_ledger_audit on public.social_reward_ledger;
create trigger social_reward_ledger_audit
after insert or update or delete on public.social_reward_ledger
for each row execute function private.social_rewards_write_audit_log();
