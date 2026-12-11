ALTER TABLE public.member_profiles
  ADD COLUMN IF NOT EXISTS cover_path text,
  ADD COLUMN IF NOT EXISTS cover_changed_at timestamptz;

CREATE OR REPLACE FUNCTION public.enforce_member_cover_change_limit()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $function$
BEGIN
  IF NEW.cover_path IS DISTINCT FROM OLD.cover_path THEN
    IF OLD.cover_changed_at IS NOT NULL
       AND OLD.cover_changed_at > now() - interval '7 days' THEN
      RAISE EXCEPTION 'Cover photo can only be changed once every 7 days.';
    END IF;
    NEW.cover_changed_at := now();
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS enforce_member_cover_change_limit
ON public.member_profiles;

CREATE TRIGGER enforce_member_cover_change_limit
BEFORE UPDATE OF cover_path ON public.member_profiles
FOR EACH ROW
EXECUTE FUNCTION public.enforce_member_cover_change_limit();

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'member-covers',
  'member-covers',
  false,
  3145728,
  ARRAY['image/jpeg','image/png','image/webp']::text[]
)
ON CONFLICT (id) DO UPDATE
SET public = false,
    file_size_limit = 3145728,
    allowed_mime_types = ARRAY['image/jpeg','image/png','image/webp']::text[];

DROP POLICY IF EXISTS "Authenticated members can view member covers" ON storage.objects;
CREATE POLICY "Authenticated members can view member covers"
ON storage.objects FOR SELECT TO authenticated
USING (bucket_id = 'member-covers');

DROP POLICY IF EXISTS "Members can upload their own cover" ON storage.objects;
CREATE POLICY "Members can upload their own cover"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'member-covers'
  AND (storage.foldername(name))[1] = (select auth.uid())::text
);

DROP POLICY IF EXISTS "Members can update their own cover" ON storage.objects;
CREATE POLICY "Members can update their own cover"
ON storage.objects FOR UPDATE TO authenticated
USING (
  bucket_id = 'member-covers'
  AND (storage.foldername(name))[1] = (select auth.uid())::text
)
WITH CHECK (
  bucket_id = 'member-covers'
  AND (storage.foldername(name))[1] = (select auth.uid())::text
);

DROP POLICY IF EXISTS "Members can delete their own cover" ON storage.objects;
CREATE POLICY "Members can delete their own cover"
ON storage.objects FOR DELETE TO authenticated
USING (
  bucket_id = 'member-covers'
  AND (storage.foldername(name))[1] = (select auth.uid())::text
);

DROP FUNCTION IF EXISTS public.get_public_member_profile(text);

CREATE FUNCTION public.get_public_member_profile(p_username text)
RETURNS TABLE (
  membership_number text,
  full_name text,
  username text,
  neighbourhood text,
  sex text,
  avatar_path text,
  cover_path text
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
    mp.membership_number,
    CASE WHEN mp.is_profile_locked THEN NULL::text ELSE mp.full_name END,
    mp.username,
    mp.neighbourhood,
    CASE WHEN mp.is_profile_locked THEN NULL::text ELSE mp.sex END,
    mp.avatar_path,
    mp.cover_path
  FROM public.member_profiles AS mp
  WHERE lower(mp.username) = lower(btrim(p_username))
    AND mp.membership_status = 'active'
  LIMIT 1;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_public_member_profile(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_public_member_profile(text) TO authenticated;
GRANT UPDATE (cover_path) ON TABLE public.member_profiles TO authenticated;