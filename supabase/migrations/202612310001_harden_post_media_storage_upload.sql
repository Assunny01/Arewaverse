-- Harden Post uploads in the shared private story-media bucket.
-- A Post object may only be uploaded while its matching post_media row is pending.
-- Story uploads remain governed by the separate Story policy.

DROP POLICY IF EXISTS "Post owners upload their own media objects" ON storage.objects;

CREATE POLICY "Post owners upload their own media objects"
ON storage.objects
FOR INSERT
TO authenticated
WITH CHECK (
  bucket_id = 'story-media'
  AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
  AND COALESCE(array_length(storage.foldername(name), 1), 0) = 2
  AND EXISTS (
    SELECT 1
    FROM public.post_media AS pm
    JOIN public.posts AS p
      ON p.id = pm.post_id
    WHERE pm.storage_path = objects.name
      AND pm.author_id = (SELECT auth.uid())
      AND pm.upload_status = 'pending'
      AND p.author_id = pm.author_id
      AND p.deleted_at IS NULL
      AND pm.media_type IN ('image', 'video')
      AND (
        (
          pm.media_type = 'image'
          AND pm.mime_type IN ('image/jpeg', 'image/png', 'image/webp')
          AND pm.file_size BETWEEN 1 AND 5242880
          AND objects.metadata ->> 'mimetype' = pm.mime_type
          AND (objects.metadata ->> 'size')::bigint = pm.file_size
        )
        OR
        (
          pm.media_type = 'video'
          AND pm.mime_type IN ('video/mp4', 'video/webm')
          AND pm.file_size BETWEEN 1 AND 52428800
          AND objects.metadata ->> 'mimetype' = pm.mime_type
          AND (objects.metadata ->> 'size')::bigint = pm.file_size
        )
      )
  )
);
