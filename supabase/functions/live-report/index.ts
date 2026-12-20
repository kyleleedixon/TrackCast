// POST /functions/v1/live-report   Authorization: Bearer <user access token>
// { "track_id": "<uuid>", "label": "heavy|tacky|slick|black", "lat"?: n, "lon"?: n }
//
// "How's the track right now?" Every device has an anonymous Supabase user.
// Rules: one report per user per track every 15 minutes, at most 12 per hour
// overall. If the phone shares its location, the report counts as on-site
// within 1,000 m of the track; only that distance is stored, never the coordinates.
// Responds with the track's fresh 2-hour summary.

import { createClient } from "npm:@supabase/supabase-js@2";
import { isLive, TRACK_COLUMNS, type TrackRow } from "../_shared/forecast/service.ts";

const PER_TRACK_MINUTES = 15;
const PER_HOUR_MAX = 12;
const ON_SITE_METERS = 1000;
const LABELS = new Set(["heavy", "tacky", "slick", "black"]);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

function meters(aLat: number, aLon: number, bLat: number, bLon: number): number {
  const r = Math.PI / 180;
  const h = Math.sin(((bLat - aLat) * r) / 2) ** 2 +
    Math.cos(aLat * r) * Math.cos(bLat * r) * Math.sin(((bLon - aLon) * r) / 2) ** 2;
  return 6371000 * 2 * Math.asin(Math.sqrt(h));
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return json({ error: "Sign-in required" }, 401);
  const { data: auth, error: authError } = await db.auth.getUser(token);
  if (authError || !auth?.user) return json({ error: "Sign-in required" }, 401);
  const userId = auth.user.id;

  // deno-lint-ignore no-explicit-any
  let body: any;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Body must be JSON" }, 400);
  }
  const trackId = String(body?.track_id ?? "");
  const label = String(body?.label ?? "");
  if (!UUID.test(trackId)) return json({ error: "Bad track_id" }, 400);
  if (!LABELS.has(label)) return json({ error: "label must be heavy, tacky, slick or black" }, 400);
  const lat = Number(body?.lat);
  const lon = Number(body?.lon);
  const hasLocation = body?.lat != null && body?.lon != null && Number.isFinite(lat) && Number.isFinite(lon) &&
    Math.abs(lat) <= 90 && Math.abs(lon) <= 180;

  const { data: track } = await db.from("tracks").select(TRACK_COLUMNS).eq("id", trackId).maybeSingle();
  if (!track || !isLive(track as TrackRow)) return json({ error: "Track not found" }, 404);
  const t = track as TrackRow;

  // Rate limits.
  const since15 = new Date(Date.now() - PER_TRACK_MINUTES * 60_000).toISOString();
  const { data: recent } = await db.from("live_reports").select("created_at")
    .eq("user_id", userId).eq("track_id", trackId).gt("created_at", since15)
    .order("created_at", { ascending: false }).limit(1);
  if (recent && recent.length > 0) {
    const waitS = Math.ceil((new Date(recent[0].created_at).getTime() + PER_TRACK_MINUTES * 60_000 - Date.now()) / 1000);
    return json({ error: "too_soon", retry_after_seconds: Math.max(1, waitS) }, 429);
  }
  const sinceHour = new Date(Date.now() - 3600_000).toISOString();
  const { count: hourCount } = await db.from("live_reports").select("id", { count: "exact", head: true })
    .eq("user_id", userId).gt("created_at", sinceHour);
  if ((hourCount ?? 0) >= PER_HOUR_MAX) return json({ error: "too_many", retry_after_seconds: 900 }, 429);

  const distance = hasLocation ? Math.round(meters(lat, lon, t.lat, t.lon) / 10) * 10 : null;

  // Link to tonight's prediction, for later accuracy checks.
  let predictionId: number | null = null;
  const { data: cache } = await db.from("forecast_cache").select("payload").eq("track_id", trackId).maybeSingle();
  const tonight = cache?.payload?.evenings?.find((e: { isTonight?: boolean }) => e.isTonight);
  if (typeof tonight?.predictionId === "number") predictionId = tonight.predictionId;

  const { error: insertError } = await db.from("live_reports").insert({
    track_id: trackId,
    user_id: userId,
    label,
    on_site: distance !== null && distance <= ON_SITE_METERS,
    distance_m: distance,
    prediction_id: predictionId,
  });
  if (insertError) return json({ error: "Couldn't save the report" }, 500);

  const { data: summary } = await db.rpc("live_summary", { p_track_id: trackId });
  return json({ ok: true, on_site: distance !== null && distance <= ON_SITE_METERS, summary: summary?.[0] ?? null });
});
