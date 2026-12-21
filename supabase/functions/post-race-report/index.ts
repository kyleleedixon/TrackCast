// POST /functions/v1/post-race-report   Authorization: Bearer <user access token>
// { track_id, evening_date: "YYYY-MM-DD", early?, middle?, late?, verdict: spot_on|too_wet|too_dry,
//   comment?, watered?: boolean }
// One report per racer per track per evening (sending again updates it). Open
// for tonight from 7 PM track time and for the two evenings before. On-site
// check-ins count 1.5×; "watered during the night" reports are kept but not learned from.

import { cleanText, cors, db, json, userFrom, UUID } from "../_shared/http.ts";

const LABELS = new Set(["heavy", "tacky", "slick", "black"]);
const VERDICTS = new Set(["spot_on", "too_wet", "too_dry"]);
const PER_DAY_MAX = 10;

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
  const evening = String(body?.evening_date ?? "");
  const verdict = String(body?.verdict ?? "");
  const label = (v: unknown) => (v === null || v === undefined || v === "" ? null : String(v));
  const [early, middle, late] = [label(body?.early), label(body?.middle), label(body?.late)];
  if (!UUID.test(trackId)) return json({ error: "Bad track id" }, 400);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(evening)) return json({ error: "Bad evening date" }, 400);
  if (!VERDICTS.has(verdict)) return json({ error: "Pick how the forecast did." }, 400);
  for (const l of [early, middle, late]) if (l !== null && !LABELS.has(l)) return json({ error: "Unknown condition" }, 400);

  const since = new Date(Date.now() - 24 * 3600_000).toISOString();
  const { count } = await db.from("post_race_reports").select("id", { count: "exact", head: true })
    .eq("user_id", userId).gt("created_at", since);
  if ((count ?? 0) >= PER_DAY_MAX) return json({ error: "too_many", message: "That's the limit for today. Thanks for helping!" }, 429);

  const { data, error } = await db.rpc("save_post_race_report", {
    p_user_id: userId, p_track_id: trackId, p_evening_date: evening,
    p_early: early, p_middle: middle, p_late: late, p_verdict: verdict,
    p_comment: cleanText(body?.comment, 500) || null, p_watered: body?.watered === true,
  });
  if (error) {
    if (error.code === "P0002") return json({ error: "Track not found" }, 404);
    if (error.code === "P0001") return json({ error: "That evening isn't open for reports." }, 400);
    return json({ error: "Couldn't save the report" }, 500);
  }
  const row = Array.isArray(data) ? data[0] : data;
  return json({ ok: true, on_site: row?.on_site ?? false, updated: row?.updated ?? false });
});
