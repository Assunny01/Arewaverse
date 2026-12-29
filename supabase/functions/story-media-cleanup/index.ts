import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });

function constantTimeEqual(a: string, b: string): boolean {
  const encoder = new TextEncoder();
  const left = encoder.encode(a);
  const right = encoder.encode(b);
  let mismatch = left.length ^ right.length;
  const length = Math.max(left.length, right.length);
  for (let i = 0; i < length; i++) {
    mismatch |= (left[i] ?? 0) ^ (right[i] ?? 0);
  }
  return mismatch === 0;
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") {
    return json(405, { error: "Method not allowed" });
  }

  const expectedSecret = Deno.env.get("STORY_CLEANUP_SECRET") ?? "";
  const suppliedSecret = request.headers.get("x-story-cleanup-secret") ?? "";
  if (!expectedSecret || !constantTimeEqual(suppliedSecret, expectedSecret)) {
    return json(401, { error: "Unauthorized" });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) {
    console.error("Story cleanup environment is incomplete.");
    return json(500, { error: "Cleanup is not configured" });
  }

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const cutoff = new Date().toISOString();
  const { data: expired, error: queryError } = await admin
    .from("stories")
    .select("id, media_path")
    .or(`archived_at.not.is.null,expires_at.lte.${cutoff},and(upload_status.eq.pending,created_at.lte.${new Date(Date.now()-60*60*1000).toISOString()})`)
    .order("expires_at", { ascending: true })
    .limit(100);

  if (queryError) {
    console.error("Could not list expired Stories:", queryError);
    return json(500, { error: "Could not list expired Stories" });
  }

  let removedObjects = 0;
  let removedStories = 0;
  let failedObjects = 0;
  const deletableIds: string[] = [];

  for (const story of expired ?? []) {
    if (story.media_path) {
      const { error: storageError } = await admin.storage
        .from("story-media")
        .remove([story.media_path]);

      // Keep the database row if Storage removal fails. A later run retries it.
      if (storageError) {
        failedObjects++;
        console.error("Could not remove Story media:", story.id, storageError);
        continue;
      }
      removedObjects++;
    }
    deletableIds.push(story.id);
  }

  if (deletableIds.length) {
    const { error: deleteError, count } = await admin
      .from("stories")
      .delete({ count: "exact" })
      .in("id", deletableIds);

    if (deleteError) {
      console.error("Could not delete expired Story rows:", deleteError);
      return json(500, {
        removedObjects,
        failedObjects,
        error: "Media cleanup ran, but Story row deletion failed; retry is safe",
      });
    }
    removedStories = count ?? deletableIds.length;
  }

  return json(200, {
    checked: expired?.length ?? 0,
    removedObjects,
    removedStories,
    failedObjects,
    hasMore: (expired?.length ?? 0) === 100,
  });
});
