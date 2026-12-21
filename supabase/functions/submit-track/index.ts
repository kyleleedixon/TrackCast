// POST /functions/v1/submit-track   Authorization: Bearer <user access token>
//
// A racer suggests a missing track.
//   { name, lat, lon, note? }                 → checks for duplicates first
//   { name, lat, lon, note?, force: true }    → "it's a different track", create anyway
//   { confirm_track_id }                      → "yes, that one" for a pending track
// Replies:
//   { status: "possible_duplicates", candidates: [...] }
//   { status: "exists", track_id }            (it's already in the app)
//   { status: "created" | "confirmed", track_id, backers }
// New tracks are 'pending' (hidden from the app) until an admin approves them.
// Limit: 10 suggestions + flags per user per day.

import { cleanText, cors, DAILY_LIMIT, db, json, submissionsToday, userFrom, UUID } from "../_shared/http.ts";

const PLACEHOLDER = "[Unnamed OSM oval]";

async function backers(trackId: string): Promise<number> {
  const { count } = await db.from("track_submissions").select("id", { count: "exact", head: true }).eq("track_id", trackId);
  return count ?? 0;
}

/** State and town from the US Census geocoder (public domain). Best effort. */
async function placeOf(lat: number, lon: number): Promise<{ state: string | null; city: string | null }> {
  try {
    const url = "https://geocoding.geo.census.gov/geocoder/geographies/coordinates?" + new URLSearchParams({
      x: lon.toFixed(6), y: lat.toFixed(6), benchmark: "Public_AR_Current", vintage: "Current_Current",
      format: "json", layers: "States,Counties,Incorporated Places,Census Designated Places",
    });
    const res = await fetch(url, { signal: AbortSignal.timeout(8000) });
    const g = (await res.json())?.result?.geographies ?? {};
    const first = (k: string) => g[k]?.[0];
    const place: string | undefined = first("Incorporated Places")?.BASENAME ?? first("Census Designated Places")?.BASENAME;
    const county: string | undefined = first("Counties")?.BASENAME;
    return {
      state: first("States")?.STUSAB ?? null,
      city: place?.replace(/\s*\(balance\)$/i, "") ?? (county ? `${county} County` : null),
    };
  } catch {
    return { state: null, city: null };
  }
}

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
  if ((await submissionsToday(userId)) >= DAILY_LIMIT) {
    return json({ error: "too_many", message: "That's the limit for today. Thanks for helping!" }, 429);
  }
  const note = cleanText(body?.note, 500) || null;

  // "Yes, it's that one."
  if (body?.confirm_track_id) {
    const id = String(body.confirm_track_id);
    if (!UUID.test(id)) return json({ error: "Bad track id" }, 400);
    const { data: t } = await db.from("tracks").select("id,status,merged_into").eq("id", id).maybeSingle();
    if (!t || t.merged_into || t.status === "closed") return json({ error: "Track not found" }, 404);
    if (t.status !== "pending") return json({ status: "exists", track_id: id });
    const { error } = await db.from("track_submissions").insert({ user_id: userId, track_id: id, kind: "confirm", note });
    if (error && error.code !== "23505") return json({ error: "Couldn't save" }, 500);
    return json({ status: "confirmed", track_id: id, backers: await backers(id) });
  }

  const name = cleanText(body?.name, 80);
  const lat = Number(body?.lat);
  const lon = Number(body?.lon);
  if (name.length < 3) return json({ error: "Please enter the track's name." }, 400);
  // Roughly the US and territories.
  if (!(lat >= 17 && lat <= 72 && lon >= -180 && lon <= -64)) return json({ error: "Please drop the pin on the track." }, 400);

  const place = await placeOf(lat, lon);
  const { data: dupes } = await db.rpc("track_duplicates", { p_lat: lat, p_lon: lon, p_name: name, p_state: place.state ?? "", p_miles: 1 });
  const all = (dupes ?? []) as { id: string; name: string; city: string | null; state: string | null; status: string; distance_miles: number; backers: number }[];

  // An unnamed OSM oval right where the pin is: the racer just told us its name.
  const unnamed = all.find((d) => d.name === PLACEHOLDER && d.distance_miles <= 0.5);
  const candidates = all.filter((d) => d.name !== PLACEHOLDER);
  if (unnamed && candidates.length === 0) {
    await db.from("tracks").update({ name }).eq("id", unnamed.id).eq("name", PLACEHOLDER);
    const { error } = await db.from("track_submissions").insert({ user_id: userId, track_id: unnamed.id, kind: "new", name, lat, lon, note });
    if (error && error.code !== "23505") return json({ error: "Couldn't save" }, 500);
    return json({ status: "created", track_id: unnamed.id, backers: await backers(unnamed.id) });
  }

  if (candidates.length > 0 && body?.force !== true) {
    return json({
      status: "possible_duplicates",
      candidates: candidates.map((c) => ({
        id: c.id, name: c.name, city: c.city, state: c.state,
        pending: c.status === "pending",
        distance_miles: Math.round(c.distance_miles * 10) / 10,
        backers: c.backers,
      })),
    });
  }

  const { data: created, error: insertError } = await db.from("tracks").insert({
    name, city: place.city, state: place.state, lat, lon,
    status: "pending", source: "user_submission",
  }).select("id").single();
  if (insertError || !created) return json({ error: "Couldn't save" }, 500);
  await db.from("track_submissions").insert({ user_id: userId, track_id: created.id, kind: "new", name, lat, lon, note });
  return json({ status: "created", track_id: created.id, backers: 1 });
});
