
do $$
declare v_definition text;v_old text:='pg_advisory_xact_lock(hashtextextended(p_member_id::text,812))';
 v_new text:='pg_advisory_xact_lock(hashtextextended(p_member_id::text,0))';
begin
 select pg_get_functiondef('public.admin_record_social_reward_payout(uuid,numeric,text,text)'::regprocedure) into v_definition;
 if position(v_old in v_definition)=0 then raise exception 'Expected manual payout member lock was not found.';end if;
 v_definition:=replace(v_definition,v_old,v_new);
 execute v_definition;
end $$;
