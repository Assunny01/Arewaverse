CREATE OR REPLACE FUNCTION public.can_upload_post_media_object(
  p_storage_path text,
  p_mime_type text,
  p_file_size bigint
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.post_media AS pm
    JOIN public.posts AS p ON p.id = pm.post_id
    WHERE pm.storage_path = p_storage_path
      AND pm.author_id = (SELECT auth.uid())
      AND pm.upload_status = 'pending'
      AND p.author_id = pm.author_id
      AND p.deleted_at IS NULL
      AND pm.file_size = p_file_size
      AND pm.mime_type = p_mime_type
      AND (
        (
          pm.media_type = 'image'
          AND pm.mime_type IN ('image/jpeg', 'image/png', 'image/webp')
          AND pm.file_size BETWEEN 1 AND 5242880
        )
        OR
        (
          pm.media_type = 'video'
          AND pm.mime_type IN ('video/mp4', 'video/webm')
          AND pm.file_size BETWEEN 1 AND 52428800
        )
      )
  );
$$;

REVOKE ALL ON FUNCTION public.can_upload_post_media_object(text, text, bigint) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.can_upload_post_media_object(text, text, bigint) FROM anon;
GRANT EXECUTE ON FUNCTION public.can_upload_post_media_object(text, text, bigint) TO authenticated;

DROP POLICY IF EXISTS "Post owners upload their own media objects" ON storage.objects;

CREATE POLICY "Post owners upload their own media objects"
ON storage.objects
FOR INSERT
TO authenticated
WITH CHECK (
  bucket_id = 'story-media'
  AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
  AND COALESCE(array_length(storage.foldername(name), 1), 0) = 2
  AND public.can_upload_post_media_object(
    name,
    metadata ->> 'mimetype',
    NULLIF(metadata ->> 'size', '')::bigint
  )
);