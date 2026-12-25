do $$
declare
  v_definition text;
  v_old text;
  v_new text;
begin
  select pg_get_functiondef('public.admin_review_social_reward_unfollow_report(uuid,text,text)'::regprocedure)
    into v_definition;
  v_old := '  select cycle_number,event_type into v_cycle,v_last_cycle_event
    from public.social_reward_warning_cycle_events where member_id=s.member_id
    order by created_at desc,id desc limit 1;
  if v_cycle is null then v_cycle:=1;
  elsif v_last_cycle_event=''lift'' then v_cycle:=v_cycle+1;
  end if;';
  v_new := '  select cycle_number,event_type into v_cycle,v_last_cycle_event
    from public.social_reward_warning_cycle_events where member_id=s.member_id
    order by created_at desc,id desc limit 1;
  if v_cycle is null then v_cycle:=1;
  else
    declare v_event_cycle int:=v_cycle;
    begin
      select coalesce(max(cycle_number),0) into v_cycle
        from public.social_reward_member_warnings where member_id=s.member_id;
      if v_last_cycle_event=''lift'' then v_cycle:=greatest(v_cycle,v_event_cycle+1);
      elsif v_cycle=0 then v_cycle:=1;
      end if;
    end;
  end if;';
  if position(v_old in v_definition)=0 then
    raise exception 'Could not locate warning cycle selection block; migration stopped safely.';
  end if;
  v_definition:=replace(v_definition,v_old,v_new);
  execute v_definition;
end $$;
