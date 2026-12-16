-- Campaign posts are permanent public records after campaign publication.
-- Likes and comments remain separate tables and are unaffected.
create or replace function private.prevent_social_reward_campaign_post_changes()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  if old.social_reward_campaign_id is not null then
    raise exception 'A published campaign post cannot be edited or deleted.'
      using errcode = '23514';
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

drop trigger if exists social_reward_campaign_post_immutable
  on public.member_posts;

create trigger social_reward_campaign_post_immutable
before update or delete on public.member_posts
for each row
execute function private.prevent_social_reward_campaign_post_changes();

revoke all on function private.prevent_social_reward_campaign_post_changes()
  from public, anon, authenticated;
