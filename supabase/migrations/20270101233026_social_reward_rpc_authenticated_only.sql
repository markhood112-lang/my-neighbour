REVOKE EXECUTE ON FUNCTION public.admin_lift_social_reward_ban(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_lift_social_reward_ban(uuid,text) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.admin_record_social_reward_payout(uuid,numeric,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_record_social_reward_payout(uuid,numeric,text,text) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.admin_review_social_reward_unfollow_report(uuid,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_review_social_reward_unfollow_report(uuid,text,text) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.create_social_reward_wallet_campaign(text,text,text,text,text,integer,boolean,uuid,text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_social_reward_wallet_campaign(text,text,text,text,text,integer,boolean,uuid,text,text,text) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.submit_social_reward_unfollow_report(uuid,text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_social_reward_unfollow_report(uuid,text,text,text) TO authenticated;
