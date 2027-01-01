REVOKE EXECUTE ON FUNCTION public.admin_record_social_reward_payout(uuid[],text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_record_social_reward_payout(uuid[],text) TO authenticated;
