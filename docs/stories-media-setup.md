# AREWAVERSE Stories media — development setup

This implementation is a development-branch draft. It has **not** been deployed,
and no SQL has been run against Supabase.

## Current MVP limits

- One media file per Story.
- Photo: maximum 5 MiB.
- Video: maximum 50 MiB.
- Music: maximum 10 MiB (provisional).
- Story lifetime: 24 hours.
- No archive: archived records are treated as eligible for immediate cleanup.
- Private Storage bucket; public/member visibility is checked against the Story row.

Allowed MIME types are explicitly listed in the Storage migration. The client must
also inspect the selected file and enforce the same limits before upload. Do not
trust the filename extension or client validation alone.

## Upload contract for the dashboard

Use a path of:

`<auth-user-uuid>/<story-uuid>/<random-file-name>.<extension>`

The dashboard should:
1. Require sign-in and exactly one selected file for media Stories.
2. Check media type and size before uploading.
3. Create a Story UUID on the client.
4. Upload to the private `story-media` bucket at the path above.
5. Insert the Story row with `story_type`, `media_path`, `visibility`, and author.
6. If the Story insert fails, remove the just-uploaded object; show a useful error.
7. Render media only through authenticated Storage access or short-lived signed
   URLs generated after the Story's visibility has been verified.
8. Never store a public URL in `stories.content` or `stories.media_path`.

The Storage insert policy enforces the member folder, accepted MIME types, and
per-type byte limits. The bucket imposes a 50 MiB hard ceiling. A single upload
must not exceed its media-type limit.

## Cleanup architecture

The Edge Function `story-media-cleanup` uses the service-role key only on the
server. It accepts POST requests only and requires the separate
`STORY_CLEANUP_SECRET` header. It removes Storage objects first and deletes
Story rows only after successful object removal. Failed Storage removals remain
in the database and are retried on the next run. Story views/reactions are
removed by their Story foreign-key cascades.

A GitHub Actions workflow requests cleanup hourly. GitHub scheduled workflows
can be delayed, so expired Stories must also be hidden by the database read
policies and dashboard query; the scheduler is for physical deletion, not access
control.

## One-time setup after approval

1. Confirm the correct Supabase project and apply the migrations in order.
2. Deploy the Edge Function:
   `supabase functions deploy story-media-cleanup`
3. Set function secrets:
   - `STORY_CLEANUP_SECRET`: generate a long random secret used only by the workflow.
   - `SUPABASE_SERVICE_ROLE_KEY`: set the project's service-role key as an Edge
     Function secret; never place it in dashboard JavaScript or GitHub Actions.
4. Add GitHub repository Actions secrets:
   - `STORY_CLEANUP_URL`: `https://<project-ref>.supabase.co/functions/v1/story-media-cleanup`
   - `STORY_CLEANUP_SECRET`: same random secret as the Edge Function.
   - `STORY_CLEANUP_ANON_KEY`: the project's public anon/publishable key, used only to pass the Edge Function gateway JWT check. Never use the service-role key here.
5. Run the workflow manually once and inspect its response/logs before relying on
   the hourly schedule.

Do not put any real secret in this repository. This setup is intentionally not
automated by a migration because it depends on project-specific credentials.

## Important implementation note

The current dashboard still has a text-only Story composer and legacy Archive UI.
The media picker/player integration and removal of Archive UI are separate
frontend work and must be completed before calling Stories media end-to-end ready.
