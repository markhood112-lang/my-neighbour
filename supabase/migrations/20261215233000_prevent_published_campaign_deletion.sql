-- Preserve published campaign records even if someone attempts a direct DELETE.
create or replace function private.prevent_published_social_reward_campaign_cancellation()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  if tg_op = 'DELETE' then
    if old.status in ('active','paused','completed') or old.funding_status = 'funded' then
      raise exception 'A published or funded campaign cannot be deleted or cancelled.'
        using errcode = '23514';
    end if;
    return old;
  end if;

  if new.status = 'cancelled'
     and (
       old.status in ('active','paused','completed')
       or old.funding_status = 'funded'
     ) then
    raise exception 'A published or funded campaign cannot be deleted or cancelled.'
      using errcode = '23514';
  end if;
  return new;
end;
$$;

drop trigger if exists social_reward_campaign_no_cancel_after_publish
  on public.social_reward_campaigns;
drop trigger if exists social_reward_campaign_no_delete_after_publish
  on public.social_reward_campaigns;

-- Keep the event triggers separate so UPDATE OF column filtering is unambiguous.
create trigger social_reward_campaign_no_cancel_after_publish
before update of status on public.social_reward_campaigns
for each row
execute function private.prevent_published_social_reward_campaign_cancellation();

create trigger social_reward_campaign_no_delete_after_publish
before delete on public.social_reward_campaigns
for each row
execute function private.prevent_published_social_reward_campaign_cancellation();

revoke all on function private.prevent_published_social_reward_campaign_cancellation()
  from public, anon, authenticated;
