-- MY Neighbour account security questions and recovery lockout.
create extension if not exists pgcrypto with schema extensions;
create schema if not exists private;

create table if not exists private.member_security_questions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  question_key text not null check (question_key in ('mother_first_name','first_school','town_of_birth','favourite_food')),
  answer_hash text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists private.member_security_recovery_attempts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  failed_attempts integer not null default 0 check (failed_attempts between 0 and 5),
  locked_until timestamptz,
  updated_at timestamptz not null default now()
);
alter table private.member_security_questions enable row level security;
alter table private.member_security_recovery_attempts enable row level security;
revoke all on private.member_security_questions, private.member_security_recovery_attempts from public, anon, authenticated;
grant all on private.member_security_questions, private.member_security_recovery_attempts to service_role;

create or replace function public.mn_security_question_status(p_user_id uuid)
returns boolean language sql stable security definer set search_path = pg_catalog, private
as $$ select exists(select 1 from private.member_security_questions where user_id = p_user_id); $$;

create or replace function public.mn_security_question_lookup(p_email text)
returns text language sql stable security definer set search_path = pg_catalog, auth, private
as $$
 select q.question_key from auth.users u
 join private.member_security_questions q on q.user_id = u.id
 where lower(u.email) = lower(btrim(p_email)) limit 1;
$$;

create or replace function public.mn_security_question_save(p_user_id uuid,p_question_key text,p_answer text)
returns boolean language plpgsql security definer set search_path = pg_catalog, private, extensions
as $$
declare v_answer text := lower(btrim(coalesce(p_answer,'')));
begin
 if p_user_id is null or coalesce(p_question_key,'') not in ('mother_first_name','first_school','town_of_birth','favourite_food')
    or length(v_answer) < 2 or length(v_answer) > 100 then
   raise exception 'A valid security question and answer are required.';
 end if;
 insert into private.member_security_questions(user_id,question_key,answer_hash)
 values(p_user_id,p_question_key,extensions.crypt(v_answer,extensions.gen_salt('bf',12)))
 on conflict(user_id) do update set question_key=excluded.question_key,answer_hash=excluded.answer_hash,updated_at=now();
 insert into private.member_security_recovery_attempts(user_id,failed_attempts,locked_until,updated_at)
 values(p_user_id,0,null,now())
 on conflict(user_id) do update set failed_attempts=0,locked_until=null,updated_at=now();
 return true;
end;
$$;

create or replace function public.mn_security_question_verify(p_email text,p_answer text)
returns table(user_id uuid,verified boolean,locked_until timestamptz,remaining_attempts integer)
language plpgsql security definer set search_path = pg_catalog, auth, private, extensions
as $$
declare v_user_id uuid; v_hash text; v_attempts integer; v_lock timestamptz; v_answer text:=lower(btrim(coalesce(p_answer,'')));
begin
 select u.id into v_user_id from auth.users u where lower(u.email)=lower(btrim(coalesce(p_email,''))) limit 1;
 if v_user_id is null then return query select null::uuid,false,null::timestamptz,0; return; end if;
 select q.answer_hash into v_hash from private.member_security_questions q where q.user_id=v_user_id;
 if v_hash is null then return query select v_user_id,false,null::timestamptz,0; return; end if;
 insert into private.member_security_recovery_attempts(user_id) values(v_user_id) on conflict(user_id) do nothing;
 select a.failed_attempts,a.locked_until into v_attempts,v_lock
 from private.member_security_recovery_attempts a where a.user_id=v_user_id for update;
 if v_lock is not null and v_lock>now() then return query select v_user_id,false,v_lock,0; return; end if;
 if v_lock is not null and v_lock<=now() then
  v_attempts:=0;
  update private.member_security_recovery_attempts
   set failed_attempts=0,locked_until=null,updated_at=now()
   where member_security_recovery_attempts.user_id=v_user_id;
 end if;
 if extensions.crypt(v_answer,v_hash)=v_hash then
  update private.member_security_recovery_attempts set failed_attempts=0,locked_until=null,updated_at=now() where member_security_recovery_attempts.user_id=v_user_id;
  return query select v_user_id,true,null::timestamptz,5; return;
 end if;
 v_attempts:=least(coalesce(v_attempts,0)+1,5);
 v_lock:=case when v_attempts>=5 then now()+interval '30 minutes' else null end;
 update private.member_security_recovery_attempts set failed_attempts=v_attempts,locked_until=v_lock,updated_at=now() where member_security_recovery_attempts.user_id=v_user_id;
 return query select v_user_id,false,v_lock,greatest(5-v_attempts,0);
end;
$$;

revoke all on function public.mn_security_question_status(uuid) from public,anon,authenticated;
revoke all on function public.mn_security_question_lookup(text) from public,anon,authenticated;
revoke all on function public.mn_security_question_save(uuid,text,text) from public,anon,authenticated;
revoke all on function public.mn_security_question_verify(text,text) from public,anon,authenticated;
grant execute on function public.mn_security_question_status(uuid) to service_role;
grant execute on function public.mn_security_question_lookup(text) to service_role;
grant execute on function public.mn_security_question_save(uuid,text,text) to service_role;
grant execute on function public.mn_security_question_verify(text,text) to service_role;
