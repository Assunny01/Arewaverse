# AREWAVERSE Stories media — development setup

The schema, Stories tables, private Storage bucket, upload lifecycle, and Storage policies have now been applied to the separate `AREWAVERSE-DEV` Supabase project and verified. Production remains untouched. The cleanup Edge Function and scheduled workflow are not deployed or configured yet.

## Current MVP limits

- One media file per Story.
- Photo: maximum 5 MiB.
- Video: maximum 50 MiB.
- Music: maximum 10 MiB (provisional).
- Story lifetime: 24 hours.
- No Story archive: archived records are eligible for immediate cleanup.
- Private Storage bucket; public/member visibility is checked against the Story row.
- Supported formats: JPEG, PNG, WebP; MP4, WebM; MPEG, MP4, AAC, OGG, WAV audio.

## Upload lifecycle

The dashboard and database use a pending-first lifecycle to avoid exposing a Story
before its media exists:

1. Require sign-in and exactly one selected file for media Stories.
2. Check MIME type and per-type size before upload.
3. Generate a Story UUID and a path:
   `<auth-user-uuid>/<story-uuid>/<random-file-name>.<extension>`
4. Insert the Story row as `pending` (text Stories are inserted as `ready`).
5. Upload the media object to the private `story-media` bucket.
6. Call `finalize_story_media(p_story_id)`. The database changes the Story to
   `ready` only when the exact Storage object exists.
7. If upload/finalization fails, the dashboard attempts to remove the object and
   pending row. A pending row older than one hour is also eligible for scheduled
   cleanup, including after a client/network failure.
8. Only ready, active Stories can be listed or used to authorize signed media URLs.

The database enforces the matching pending Story, author folder, media type, MIME
type and per-type size. The bucket imposes a 50 MiB hard ceiling. Story media type
and path are immutable after creation.

## Cleanup architecture

The Edge Function `story-media-cleanup` uses the service-role key only on the
server. It accepts POST requests only and requires the separate
`STORY_CLEANUP_SECRET` header. It removes Storage objects first and deletes Story
rows only after successful object removal. Failed Storage removals remain in the
database and are retried on a later run. Expired/archived Stories and stale pending
uploads are eligible for cleanup.

A GitHub Actions workflow requests cleanup hourly. Scheduled workflows may be
delayed, so expired Stories are hidden immediately by database read policies and
the dashboard query; the scheduler is for physical deletion, not access control.
The scheduled workflow will only run after the workflow is present on the
repository's default branch and the required GitHub secrets are configured.

## One-time setup after explicit approval

1. Confirm the project is `AREWAVERSE-DEV` (`yiwtgqxyudfdtlsmwgcr`), not Production.
2. Deploy the Edge Function:
   `supabase functions deploy story-media-cleanup`
3. Set Edge Function secrets:
   - `STORY_CLEANUP_SECRET`: a long random secret used only by the workflow.
   - `SUPABASE_SERVICE_ROLE_KEY`: the project's service-role key; never expose it
     in dashboard JavaScript or GitHub Actions.
4. Add GitHub repository Actions secrets:
   - `STORY_CLEANUP_URL`: `https://<project-ref>.supabase.co/functions/v1/story-media-cleanup`
   - `STORY_CLEANUP_SECRET`: same random secret as the Edge Function.
   - `STORY_CLEANUP_ANON_KEY`: the project's public anon JWT key for the Edge
     Function gateway. Never use the service-role key here.
5. Run the workflow manually once and inspect its response/logs before relying on
   the hourly schedule.

No real secrets belong in this repository. Project-specific setup is intentionally
not automated by SQL migrations.
