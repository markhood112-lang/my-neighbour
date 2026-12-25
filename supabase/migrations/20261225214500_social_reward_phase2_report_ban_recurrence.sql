
create or replace function public.submit_social_reward_unfollow_report(p_submission_id uuid,p_reason text,p_evidence_path text,p_evidence_sha256 text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid();s public.social_reward_submissions%rowtype;c public.social_reward_campaigns%rowtype;v_id uuid;
begin
 if v_actor is null then raise exception 'Sign in first.' using errcode='42501';end if;
 if p_reason is null or length(btrim(p_reason))<5 or length(p_reason)>1000 or p_evidence_path is null or p_evidence_sha256 !~ '^[0-9a-f]{64}$' then raise exception 'Reason and verified evidence screenshot are required.' using errcode='22023';end if;
 select * into s from public.social_reward_submissions where id=p_submission_id for share;
 if not found or s.status<>'approved' or s.member_id=v_actor or s.reviewed_at is null or s.reviewed_at<clock_timestamp()-interval '7 days' then raise exception 'Only the campaign advertiser can report an approved task within seven days.' using errcode='42501';end if;
 select * into c from public.social_reward_campaigns where id=s.campaign_id;
 if c.advertiser_id<>v_actor then raise exception 'Only the advertiser who owns this campaign can report this task.' using errcode='42501';end if;
 if exists(select 1 from public.social_reward_unfollow_reports where submission_id=s.id and status='confirmed') then raise exception 'This task already has a confirmed unfollow report.' using errcode='23514';end if;
 insert into public.social_reward_unfollow_reports(submission_id,campaign_id,advertiser_id,earner_id,reason,evidence_path,evidence_sha256)
 values(s.id,c.id,v_actor,s.member_id,btrim(p_reason),p_evidence_path,lower(p_evidence_sha256)) returning id into v_id;
 insert into public.social_reward_member_notifications(member_id,notification_type,message,report_id)
 values(s.member_id,'unfollow_report','An advertiser has reported this approved follow task. It is under review; no reward penalty has been applied.',v_id);
 return jsonb_build_object('report_id',v_id,'status','open');
exception when unique_violation then raise exception 'A report is already open or this evidence screenshot was already used.' using errcode='23505';
end $$;

create or replace function private.social_reward_number_warnings_after_lift()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_lifted_at timestamptz;v_count integer;
begin
 select lifted_at into v_lifted_at from public.social_reward_member_bans where member_id=new.member_id;
 if v_lifted_at is null then
  select count(*)::integer into v_count from public.social_reward_member_warnings where member_id=new.member_id;
 else
  select count(*)::integer into v_count from public.social_reward_member_warnings where member_id=new.member_id and created_at>v_lifted_at;
 end if;
 new.warning_number:=least(coalesce(v_count,0)+1,3);
 return new;
end $$;
drop trigger if exists social_reward_warning_period_number on public.social_reward_member_warnings;
create trigger social_reward_warning_period_number before insert on public.social_reward_member_warnings
for each row execute function private.social_reward_number_warnings_after_lift();
