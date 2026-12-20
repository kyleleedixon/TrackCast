// GET /functions/v1/forecast?track_id=<uuid>
//
// Returns the track's cached 7-evening forecast. If the cache is missing or
// stale (older than FORECAST_STALE_MINUTES, or from a previous local day),
// recomputes on demand with one Open-Meteo call. If Open-Meteo fails, the
// last cached payload is returned with `stale: true`.
//
// The app never calls weather APIs directly; this function is the only door.

import { createClient } from "npm:@supabase/supabase-js@2";
import { fetchOpenMeteo } from "../_shared/sources/openMeteo.ts";
import type { ForecastPayload } from "../_shared/forecast/buildForecast.ts";
import { computeAndStore, isLive, TRACK_COLUMNS, type TrackRow } from "../_shared/forecast/service.ts";
import { localDateIn } from "../_shared/model/time.ts";

const STALE_AFTER_MINUTES = Number(Deno.env.get("FORECAST_STALE_MINUTES") ?? 180);
const DAILY_BUDGET = Number(Deno.env.get("OPEN_METEO_DAILY_BUDGET") ?? 9000);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "GET, OPTIONS",
};

function json(body: unknown, status = 200, extra: Record<string, string> = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json", ...extra },
  });
}

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "GET") return json({ error: "Method not allowed" }, 405);

  const trackId = new URL(req.url).searchParams.get("track_id") ?? "";
  if (!UUID.test(trackId)) return json({ error: "track_id must be a UUID" }, 400);

  const { data: track } = await db.from("tracks").select(TRACK_COLUMNS).eq("id", trackId).maybeSingle();
  if (!track || !isLive(track as TrackRow)) return json({ error: "Track not found" }, 404);

  const { data: cached } = await db
    .from("forecast_cache")
    .select("computed_at, payload")
    .eq("track_id", trackId)
    .maybeSingle();

  // Remember that someone looked: recently viewed tracks refresh hourly.
  if (cached) {
    db.from("forecast_cache").update({ last_requested_at: new Date().toISOString() }).eq("track_id", trackId)
      .then(({ error }: { error: unknown }) => error && console.error("touch failed", error));
  }

  const payload = cached?.payload as ForecastPayload | undefined;
  const ageMin = cached ? (Date.now() - new Date(cached.computed_at).getTime()) / 60_000 : Infinity;
  const tz = payload?.track?.timezone;
  const sameDay = !!tz && payload?.evenings?.[0]?.date === localDateIn(tz, new Date());
  if (cached && ageMin < STALE_AFTER_MINUTES && sameDay) {
    return json({ ...payload, stale: false }, 200, { "Cache-Control": "public, max-age=300" });
  }

  try {
    const { data: used } = await db.rpc("bump_api_usage", { p_source: "open_meteo", p_calls: 1 });
    if (typeof used === "number" && used > DAILY_BUDGET) throw new Error("daily Open-Meteo budget used up");
    const weather = await fetchOpenMeteo(track.lat, track.lon, {
      apiKey: Deno.env.get("OPEN_METEO_API_KEY") || undefined,
    });
    const fresh = await computeAndStore(db, track as TrackRow, weather);
    await db.from("forecast_cache").update({ last_requested_at: new Date().toISOString() }).eq("track_id", trackId);
    return json({ ...fresh, stale: false }, 200, { "Cache-Control": "public, max-age=300" });
  } catch (err) {
    console.error("forecast recompute failed", trackId, err);
    if (cached) return json({ ...payload, stale: true });
    return json({ error: "Forecast temporarily unavailable" }, 503);
  }
});
