CREATE OR REPLACE FUNCTION public.search_member_profiles(p_query text)
RETURNS TABLE (
  membership_number text,
  full_name text,
  username text,
  neighbourhood text,
  is_profile_locked boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_query text := btrim(coalesce(p_query, ''));
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required to search members.'
      USING ERRCODE = '28000';
  END IF;

  IF char_length(v_query) < 2 OR char_length(v_query) > 50 THEN
    RETURN;
  END IF;

  RETURN QUERY
  SELECT
    mp.membership_number,
    CASE WHEN mp.is_profile_locked THEN NULL::text ELSE mp.full_name END,
    mp.username,
    mp.neighbourhood,
    mp.is_profile_locked
  FROM public.member_profiles AS mp
  WHERE mp.membership_status = 'active'
    AND mp.user_id <> auth.uid()
    AND (
      position(lower(v_query) in lower(mp.username)) > 0
      OR position(lower(v_query) in lower(mp.neighbourhood)) > 0
      OR (
        NOT mp.is_profile_locked
        AND position(lower(v_query) in lower(mp.full_name)) > 0
      )
    )
  ORDER BY mp.username
  LIMIT 20;
END;
$function$;

REVOKE ALL ON FUNCTION public.search_member_profiles(text)
FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.search_member_profiles(text)
TO authenticated;
