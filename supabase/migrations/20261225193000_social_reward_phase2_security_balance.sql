
create or replace function public.submit_social_reward_task_with_proof(p_member_id uuid,p_campaign_id uuid,p_member_social_handle text,p_proof_note text,p_proof_url text,p_proof_image_path text,p_proof_image_sha256 text)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 v_campaign public.social_reward_campaigns%rowtype;v_handle text:=btrim(coalesce(p_member_social_handle,''));v_normalized_handle text;
 v_note text:=nullif(btrim(coalesce(p_proof_note,'')),'');v_url text:=nullif(btrim(coalesce(p_proof_url,'')),'');v_hash text:=lower(coalesce(p_proof_image_sha256,''));
 v_submission_id uuid;v_reserved_slots integer;v_rejected_count integer;v_duplicate boolean;v_username_reused boolean;
begin
 if coalesce(auth.jwt()->>'role','')<>'service_role' then raise exception 'Submission must be verified by the proof service.' using errcode='42501';end if;
 if p_member_id is null or p_campaign_id is null or v_handle='' or length(v_handle) not between 2 and 80 or p_proof_image_path is null or length(p_proof_image_path)>500 or v_hash !~ '^[0-9a-f]{64}$' then raise exception 'A valid social username and verified screenshot are required.' using errcode='22023';end if;
 if split_part(p_proof_image_path,'/',1)<>p_member_id::text or split_part(p_proof_image_path,'/',2)<>p_campaign_id::text or array_length(string_to_array(p_proof_image_path,'/'),1)<>3 then raise exception 'The proof image path does not belong to this member and campaign.' using errcode='42501';end if;
 if v_note is not null and length(v_note)>2000 then raise exception 'The optional proof note must be 2,000 characters or fewer.' using errcode='22023';end if;
 if v_url is not null and (length(v_url)>2048 or v_url !~* '^https://') then raise exception 'The optional proof link must be HTTPS and 2,048 characters or fewer.' using errcode='22023';end if;
 if not exists(select 1 from public.member_profiles mp where mp.user_id=p_member_id and lower(coalesce(mp.membership_status,''))='active') then raise exception 'Only active members can submit Social Rewards tasks.' using errcode='42501';end if;
 if exists(select 1 from public.social_reward_member_bans b where b.member_id=p_member_id and b.lifted_at is null) then raise exception 'Your Social Rewards submissions are suspended after three confirmed unfollow warnings. Contact Admin if you believe this is an error.' using errcode='42501';end if;
 v_normalized_handle:=regexp_replace(regexp_replace(lower(v_handle),'^@',''),'[[:space:]]','','g');
 select * into v_campaign from public.social_reward_campaigns where id=p_campaign_id for update;
 if not found or v_campaign.status<>'active' or v_campaign.funding_status<>'funded' or v_campaign.approved_completions>=v_campaign.max_completions then raise exception 'This campaign is not accepting tasks right now.' using errcode='23514';end if;
 if v_campaign.advertiser_id=p_member_id then raise exception 'You cannot submit a task for your own campaign.' using errcode='42501';end if;
 perform pg_advisory_xact_lock(hashtextextended('social-proof-hash:'||v_hash,0));
 perform pg_advisory_xact_lock(hashtextextended('social-proof-user:'||v_campaign.platform||':'||v_normalized_handle,0));
 select count(*) filter(where status='rejected')::integer into v_rejected_count from public.social_reward_submissions where campaign_id=p_campaign_id and member_id=p_member_id;
 if coalesce(v_rejected_count,0)>=2 then raise exception 'You have used both submissions for this campaign. A further resubmission is not available.' using errcode='23514';end if;
 select count(*)::integer into v_reserved_slots from public.social_reward_submissions where campaign_id=p_campaign_id and status in ('pending_review','approved');
 if v_reserved_slots>=v_campaign.max_completions then raise exception 'All task slots for this campaign have been reserved. Please choose another campaign.' using errcode='23514';end if;
 select exists(select 1 from public.social_reward_submissions s where s.proof_image_sha256=v_hash) into v_duplicate;
 select exists(select 1 from public.social_reward_submissions s join public.social_reward_campaigns old_campaign on old_campaign.id=s.campaign_id
  where old_campaign.platform=v_campaign.platform and regexp_replace(regexp_replace(lower(btrim(s.member_social_handle)),'^@',''),'[[:space:]]','','g')=v_normalized_handle and s.member_id<>p_member_id) into v_username_reused;
 if v_duplicate then update public.social_reward_submissions set duplicate_proof=true where proof_image_sha256=v_hash and duplicate_proof=false;end if;
 if v_username_reused then update public.social_reward_submissions s set username_reused=true from public.social_reward_campaigns old_campaign
  where old_campaign.id=s.campaign_id and old_campaign.platform=v_campaign.platform and regexp_replace(regexp_replace(lower(btrim(s.member_social_handle)),'^@',''),'[[:space:]]','','g')=v_normalized_handle and s.member_id<>p_member_id and s.username_reused=false;end if;
 insert into public.social_reward_submissions(campaign_id,member_id,member_social_handle,proof_note,proof_url,reward_ngn,status,proof_image_path,proof_image_sha256,proof_submitted_at,duplicate_proof,username_reused,rejection_reason)
 values(p_campaign_id,p_member_id,v_handle,v_note,v_url,v_campaign.reward_per_member_ngn,'pending_review',p_proof_image_path,v_hash,clock_timestamp(),v_duplicate,v_username_reused,null)
 returning id into v_submission_id;
 return jsonb_build_object('submission_id',v_submission_id,'campaign_id',p_campaign_id,'status','pending_review','reward_ngn',v_campaign.reward_per_member_ngn,'reserved_slots',v_reserved_slots+1,'max_completions',v_campaign.max_completions,'duplicate_proof',v_duplicate,'username_reused',v_username_reused);
exception when unique_violation then raise exception 'You already have an active submission for this campaign, or this proof file was already attached.' using errcode='23505';
end;
$function$;

create or replace function public.admin_get_social_reward_available_balance(p_member_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_available numeric;v_debt numeric;
begin
 if auth.uid() is null or not private.social_rewards_is_staff() then raise exception 'Only staff can view another member payout balance.' using errcode='42501';end if;
 select public.social_reward_available_balance(p_member_id) into v_available;
 select greatest(coalesce(sum(d.debt_amount_ngn),0)-coalesce((select sum(o.amount_ngn) from public.social_reward_debt_offsets o where o.member_id=p_member_id),0),0)
 into v_debt from public.social_reward_member_debts d where d.member_id=p_member_id;
 return jsonb_build_object('available_ngn',v_available,'outstanding_debt_ngn',v_debt);
end $$;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('social-reward-unfollow-evidence','social-reward-unfollow-evidence',false,5242880,array['image/jpeg','image/png','image/webp'])
on conflict(id) do update set public=false,file_size_limit=5242880,allowed_mime_types=array['image/jpeg','image/png','image/webp'];
drop policy if exists social_reward_unfollow_evidence_report_parties_read on storage.objects;
create policy social_reward_unfollow_evidence_report_parties_read on storage.objects for select to authenticated using(
 bucket_id='social-reward-unfollow-evidence' and exists(
  select 1 from public.social_reward_unfollow_reports r
  where r.evidence_path=name and (r.advertiser_id=auth.uid() or r.earner_id=auth.uid() or private.social_rewards_is_staff())
 )
);
