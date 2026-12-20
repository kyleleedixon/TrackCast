// GET /functions/v1/forecast?track_id=<uuid>
//
// Returns the track's cached 7-evening forecast. If the cache is missing or
// stale, recomputes it on demand (one Open-Meteo call), stores every
// prediction, and returns the fresh payload. If Open-Meteo fails, the last
// cached payload is returned with `stale: true`.
//
// The app never calls weather APIs directly; this function is the only door.

import { createClient } from "npm:@supabase/supabase-js@2";
import { fetchOpenMeteo } from "../_shared/sources/openMeteo.ts";
import { applyObservedRain, OpenMeteoPastRain } from "../_shared/sources/rain.ts";
import { buildForecast, type ForecastPayload } from "../_shared/forecast/buildForecast.ts";
import type { Calibration } from "../_shared/model/types.ts";
import { localClockHoursIn, localDateIn } from "../_shared/model/time.ts";

const STALE_AFTER_MINUTES = Number(Deno.env.get("FORECAST_STALE_MINUTES") ?? 180);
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

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false } },
);

async function loadCalibration(trackId: string, state: string | null): Promise<Calibration> {
  const keys = [
    { scope: "track", key: trackId },
    ...(state ? [{ scope: "state", key: state }] : []),
    { scope: "global", key: "all" },
  ];
  const { data } = await supabase
    .from("calibration")
    .select("scope, scope_key, drying_mult, moisture_offset")
    .in("scope_key", keys.map((k) => k.key));
  for (const k of keys) {
    const row = data?.find((r) => r.scope === k.scope && r.scope_key === k.key);
    if (row) {
      return {
        dryingMult: row.drying_mult,
        moistureOffset: row.moisture_offset,
        scope: k.scope === "global" ? "global" : `${k.scope}:${k.key}`,
      };
    }
  }
  return { dryingMult: 1, moistureOffset: 0, scope: "none" };
}

async function recompute(trackId: string): Promise<ForecastPayload> {
  const { data: track, error } = await supabase
    .from("tracks")
    .select("id, name, city, state, lat, lon, status, clay_pct, clay_override, soil_source, timezone, merged_into")
    .eq("id", trackId)
    .single();
  if (error || !track) throw new HttpError(404, "Track not found");
  if (track.merged_into || !["verified", "unverified"].includes(track.status)) {
    throw new HttpError(404, "Track not available");
  }

  const apiKey = Deno.env.get("OPEN_METEO_API_KEY") || undefined;
  const { result, raw } = await fetchOpenMeteo(track.lat, track.lon, { apiKey });

  // Swappable rain source (v1: Open-Meteo's own past precipitation).
  const rainSource = new OpenMeteoPastRain();
  const hourly = applyObservedRain(result.hourly, await rainSource.observedRain());

  const calibration = await loadCalibration(track.id, track.state);
  const built = buildForecast({
    track: {
      id: track.id,
      name: track.name,
      city: track.city,
      state: track.state,
      lat: track.lat,
      lon: track.lon,
      status: track.status,
      clayPct: track.clay_override ?? track.clay_pct,
    },
    timezone: result.timezone,
    hourly,
    now: new Date(),
    calibration,
    forecastSource: "open_meteo",
    rainSource: rainSource.name,
    soilSource: track.soil_source,
  });

  // Store every prediction and link the ids into the payload.
  const { data: inserted, error: predErr } = await supabase
    .from("predictions")
    .insert(built.predictionRows)
    .select("id, evening_date");
  if (predErr) throw predErr;
  for (const e of built.payload.evenings) {
    e.predictionId = inserted?.find((r) => r.evening_date === e.date)?.id ?? null;
  }

  const tonight = built.payload.evenings[0];
  const cacheRow = {
    track_id: track.id,
    computed_at: built.payload.computedAt,
    payload: built.payload,
    tonight_label: tonight.rainRisk ? null : tonight.periods[1]?.label ?? null,
    tonight_rain_risk: tonight.rainRisk,
  };

  // Hours that have already happened, for comparing rain sources later.
  const now = new Date();
  const hh = String(Math.floor(localClockHoursIn(result.timezone, now))).padStart(2, "0");
  const nowLocal = `${localDateIn(result.timezone, now)}T${hh}:00`;
  const rainRows = hourly
    .filter((h) => h.time < nowLocal)
    .map((h) => ({ track_id: track.id, hour_local: h.time, source: rainSource.name, precip_mm: h.precipMm }));

  const writes = await Promise.all([
    supabase.from("forecast_cache").upsert(cacheRow),
    supabase.from("rain_observations").upsert(rainRows),
    supabase.from("weather_snapshots").insert({ track_id: track.id, source: "open_meteo", payload: raw }),
    track.timezone === result.timezone
      ? Promise.resolve({ error: null })
      : supabase.from("tracks").update({ timezone: result.timezone }).eq("id", track.id),
  ]);
  for (const w of writes) if (w.error) console.error("forecast write failed", w.error);

  return built.payload;
}

class HttpError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "GET") return json({ error: "Method not allowed" }, 405);

  const trackId = new URL(req.url).searchParams.get("track_id") ?? "";
  if (!UUID.test(trackId)) return json({ error: "track_id must be a UUID" }, 400);

  const { data: cached } = await supabase
    .from("forecast_cache")
    .select("computed_at, payload")
    .eq("track_id", trackId)
    .maybeSingle();

  const ageMin = cached ? (Date.now() - new Date(cached.computed_at).getTime()) / 60_000 : Infinity;
  // A cache from a previous local day has the wrong "tonight", so it's stale too.
  const firstEvening = (cached?.payload as ForecastPayload | undefined)?.evenings?.[0]?.date;
  const tz = (cached?.payload as ForecastPayload | undefined)?.track?.timezone;
  const todayLocal = tz ? localDateIn(tz, new Date()) : null;
  const fresh = cached && ageMin < STALE_AFTER_MINUTES && firstEvening === todayLocal;

  if (fresh) return json({ ...cached.payload, stale: false }, 200, { "Cache-Control": "public, max-age=300" });

  try {
    const payload = await recompute(trackId);
    return json({ ...payload, stale: false }, 200, { "Cache-Control": "public, max-age=300" });
  } catch (err) {
    if (err instanceof HttpError) return json({ error: err.message }, err.status);
    console.error("forecast recompute failed", err);
    if (cached) return json({ ...cached.payload, stale: true });
    return json({ error: "Forecast temporarily unavailable" }, 503);
  }
});
