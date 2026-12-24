-- The registration reward trigger has been removed. Remove its now-unused
-- helper so no dormant ₦700 registration-credit implementation remains.
DROP FUNCTION IF EXISTS private.credit_member_referral_reward();
