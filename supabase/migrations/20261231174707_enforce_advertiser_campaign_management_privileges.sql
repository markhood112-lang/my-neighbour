-- Enforce RPC-only member changes for advertiser campaign management.
-- The advertiser review, pause/resume and dispute RPCs are installed by
-- 20261231174145_social_rewards_advertiser_review_campaign_management.

REVOKE UPDATE ON TABLE public.social_reward_campaigns FROM anon, authenticated;
REVOKE UPDATE ON TABLE public.social_reward_submissions FROM anon, authenticated;

REVOKE ALL ON FUNCTION public.advertiser_review_social_reward_submission(uuid, boolean, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.advertiser_review_social_reward_submission(uuid, boolean, text, text) TO authenticated;

REVOKE ALL ON FUNCTION public.set_social_reward_campaign_paused(uuid, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_social_reward_campaign_paused(uuid, boolean, text) TO authenticated;

REVOKE ALL ON FUNCTION public.dispute_social_reward_submission(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.dispute_social_reward_submission(uuid, text) TO authenticated;

REVOKE ALL ON FUNCTION public.admin_review_social_reward_submission(uuid, boolean, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_review_social_reward_submission(uuid, boolean, text, text) TO authenticated;
