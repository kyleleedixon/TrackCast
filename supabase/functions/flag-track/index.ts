// POST /functions/v1/flag-track   Authorization: Bearer <user access token>
// { track_id, kind: wrong_location|wrong_name|closed|duplicate|not_dirt|other, note?, duplicate_of? }
// One open flag of each kind per racer per track; 10 suggestions + flags per day.

import { cleanText, cors, DAILY_LIMIT, db, json, submissionsToday, userFrom, UUID } from "../_shared/http.ts";

const KINDS = new Set(["wrong_location", "wrong_name", "closed", "duplicate", "not_dirt", "other"]);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const userId = await userFrom(req);
  if (!userId) return json({ error: "Sign-in required" }, 401);

  // deno-lint-ignore no-explicit-any
  let body: any;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Body must be JSON" }, 400);
  }
  const trackId = String(body?.track_id ?? "");
  const kind = String(body?.kind ?? "");
  if (!UUID.test(trackId)) return json({ error: "Bad track id" }, 400);
  if (!KINDS.has(kind)) return json({ error: "Unknown problem type" }, 400);
  const note = cleanText(body?.note, 500) || null;
  if (kind === "other" && !note) return json({ error: "Please say what's wrong." }, 400);
  const duplicateOf = body?.duplicate_of && UUID.test(String(body.duplicate_of)) ? String(body.duplicate_of) : null;

  if ((await submissionsToday(userId)) >= DAILY_LIMIT) {
    return json({ error: "too_many", message: "That's the limit for today. Thanks for helping!" }, 429);
  }
  const { data: t } = await db.from("tracks").select("id,status,merged_into").eq("id", trackId).maybeSingle();
  if (!t || t.merged_into || !["verified", "unverified"].includes(t.status)) return json({ error: "Track not found" }, 404);

  const { error } = await db.from("track_flags").insert({ track_id: trackId, user_id: userId, kind, note, duplicate_of: duplicateOf });
  if (error?.code === "23505") return json({ ok: true, already: true });
  if (error) return json({ error: "Couldn't save" }, 500);
  return json({ ok: true });
});
