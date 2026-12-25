
do $$
declare v_definition text;v_old text:='select max(warning_number) into v_warn from public.social_reward_member_warnings where member_id=s.member_id;';
 v_new text:='select warning_number into v_warn from public.social_reward_member_warnings where member_id=s.member_id order by created_at desc,id desc limit 1;';
begin
 select pg_get_functiondef('public.admin_review_social_reward_unfollow_report(uuid,text,text)'::regprocedure) into v_definition;
 if position(v_old in v_definition)=0 then raise exception 'Expected warning count expression was not found; refusing to alter the report review function.';end if;
 v_definition:=replace(v_definition,v_old,v_new);
 execute v_definition;
end $$;
