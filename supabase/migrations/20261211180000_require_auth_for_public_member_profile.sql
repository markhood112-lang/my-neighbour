-- Require a real signed-in member before returning another member's public profile.
-- Keep private fields out of the public lookup response.
CREATE OR REPLACE FUNCTION public.get_public_member_profile(p_username text)
RETURNS TABLE (
  membership_number text,
  full_name text,
  username text,
  neighbourhood text,
  sex text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required to view member profiles.'
      USING ERRCODE = '28000';
  END IF;

  RETURN QUERY
  SELECT
    NULL::text AS membership_number,
    CASE WHEN mp.is_profile_locked THEN NULL::text ELSE mp.full_name END AS full_name,
    mp.username,
    mp.neighbourhood,
    CASE WHEN mp.is_profile_locked THEN NULL::text ELSE mp.sex END AS sex
  FROM public.member_profiles AS mp
  WHERE lower(mp.username) = lower(btrim(p_username))
    AND mp.membership_status = 'active'
  LIMIT 1;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_public_member_profile(text)
FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.get_public_member_profile(text)
TO authenticated;
