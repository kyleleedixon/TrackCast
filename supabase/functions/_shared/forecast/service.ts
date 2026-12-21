// Compute a track's forecast from fetched weather and store everything:
// predictions (append-only), the cache the app reads, past rain, raw snapshot.
// Used by both the on-demand `forecast` endpoint and the `refresh-forecasts` job.
//
// The Supabase client is typed loosely so this file also type-checks under
// Node (tests/tsc) without Deno's npm: imports.

import { buildForecast, type ForecastPayload } from "./buildForecast.ts";
import type { OpenMeteoResult } from "../sources/openMeteo.ts";
import { applyObservedRain, OpenMeteoPastRain, type RainSource } from "../sources/rain.ts";
import type { Calibration } from "../model/types.ts";
import { localClockHoursIn, localDateIn } from "../model/time.ts";
import { soilClass } from "../model/calibration.ts";

// deno-lint-ignore no-explicit-any
export type Db = any;

export interface TrackRow {
  id: string;
  name: string;
  city: string | null;
  state: string | null;
  lat: number;
  lon: number;
  status: string;
  clay_pct: number | null;
  clay_override: number | null;
  soil_source: string | null;
  timezone: string | null;
  merged_into: string | null;
}

export const TRACK_COLUMNS =
  "id, name, city, state, lat, lon, status, clay_pct, clay_override, soil_source, timezone, merged_into";

export function isLive(t: TrackRow): boolean {
  return !t.merged_into && (t.status === "verified" || t.status === "unverified");
}

/** Track → state → soil class → global calibration, first match wins. */
export async function loadCalibration(db: Db, trackId: string, state: string | null, clayPct: number | null = null): Promise<Calibration> {
  const keys = [
    { scope: "track", key: trackId },
    ...(state ? [{ scope: "state", key: state }] : []),
    { scope: "soil_class", key: soilClass(clayPct) },
    { scope: "global", key: "all" },
  ];
  const { data } = await db
    .from("calibration")
    .select("scope, scope_key, drying_mult, moisture_offset, rubber_tendency")
    .in("scope_key", keys.map((k) => k.key));
  for (const k of keys) {
    // deno-lint-ignore no-explicit-any
    const row = data?.find((r: any) => r.scope === k.scope && r.scope_key === k.key);
    if (row) {
      return {
        dryingMult: row.drying_mult,
        moistureOffset: row.moisture_offset,
        rubberTendency: row.rubber_tendency ?? 0,
        scope: k.scope === "global" ? "global" : `${k.scope}:${k.key}`,
      };
    }
  }
  return { dryingMult: 1, moistureOffset: 0, rubberTendency: 0, scope: "none" };
}

export async function computeAndStore(
  db: Db,
  track: TrackRow,
  weather: { result: OpenMeteoResult; raw: unknown },
  opts: { rainSource?: RainSource; now?: Date; keepSnapshot?: boolean } = {},
): Promise<ForecastPayload> {
  const now = opts.now ?? new Date();
  const { result, raw } = weather;
  const rainSource = opts.rainSource ?? new OpenMeteoPastRain();

  const beforeLocal = `${localDateIn(result.timezone, now)}T${
    String(Math.floor(localClockHoursIn(result.timezone, now))).padStart(2, "0")
  }:00`;
  const observed = await rainSource.observedRain(track.id, result.hourly[0]?.time ?? beforeLocal, beforeLocal);
  const hourly = applyObservedRain(result.hourly, observed);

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
    now,
    calibration: await loadCalibration(db, track.id, track.state, track.clay_override ?? track.clay_pct),
    forecastSource: "open_meteo",
    rainSource: rainSource.name,
    soilSource: track.soil_source,
  });

  const { data: inserted, error: predErr } = await db
    .from("predictions")
    .insert(built.predictionRows)
    .select("id, evening_date");
  if (predErr) throw new Error(`predictions insert: ${predErr.message}`);
  for (const e of built.payload.evenings) {
    // deno-lint-ignore no-explicit-any
    e.predictionId = inserted?.find((r: any) => r.evening_date === e.date)?.id ?? null;
  }

  const tonight = built.payload.evenings[0];
  const rainRows = hourly
    .filter((h) => h.time < beforeLocal)
    .map((h) => ({ track_id: track.id, hour_local: h.time, source: rainSource.name, precip_mm: h.precipMm }));

  const writes = await Promise.all([
    db.from("forecast_cache").upsert({
      track_id: track.id,
      computed_at: built.payload.computedAt,
      payload: built.payload,
      tonight_label: tonight.rainRisk ? null : tonight.periods[1]?.label ?? null,
      tonight_rain_risk: tonight.rainRisk,
      refresh_error: null,
    }),
    db.from("rain_observations").upsert(rainRows),
    opts.keepSnapshot === false
      ? Promise.resolve({ error: null })
      : db.from("weather_snapshots").insert({ track_id: track.id, source: "open_meteo", payload: raw }),
    track.timezone === result.timezone
      ? Promise.resolve({ error: null })
      : db.from("tracks").update({ timezone: result.timezone }).eq("id", track.id),
  ]);
  for (const w of writes) if (w.error) console.error("forecast write failed", track.id, w.error);

  return built.payload;
}
