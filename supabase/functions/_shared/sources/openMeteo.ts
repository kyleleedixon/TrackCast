// Open-Meteo forecast client. One call per track returns the past 3 days and
// the next 7 days, hourly, in the track's local time zone.
// Terms: data CC BY 4.0 (credit Open-Meteo). The free API is non-commercial
// and limited to < 10,000 calls/day; set OPEN_METEO_API_KEY to use a paid plan.

import type { HourlyWeather } from "../model/types.ts";

export const OPEN_METEO_HOURLY_VARS = [
  "temperature_2m",
  "relative_humidity_2m",
  "dew_point_2m",
  "precipitation",
  "precipitation_probability",
  "cloud_cover",
  "wind_speed_10m",
  "et0_fao_evapotranspiration",
  "shortwave_radiation",
  "surface_pressure",
] as const; // 10 variables × 10 days = weight 1 call (Open-Meteo counts > 10 vars as extra)

export interface OpenMeteoResult {
  timezone: string;
  utcOffsetSeconds: number;
  /** Grid cell Open-Meteo actually used (it snaps to the model grid). */
  gridLat: number;
  gridLon: number;
  hourly: HourlyWeather[];
}

export function openMeteoUrl(lat: number, lon: number, apiKey?: string): string {
  const base = apiKey ? "https://customer-api.open-meteo.com/v1/forecast" : "https://api.open-meteo.com/v1/forecast";
  const p = new URLSearchParams({
    latitude: lat.toFixed(5),
    longitude: lon.toFixed(5),
    hourly: OPEN_METEO_HOURLY_VARS.join(","),
    wind_speed_unit: "ms",
    timezone: "auto",
    past_days: "3",
    forecast_days: "7",
  });
  if (apiKey) p.set("apikey", apiKey);
  return `${base}?${p}`;
}

// deno-lint-ignore no-explicit-any
export function parseOpenMeteo(json: any): OpenMeteoResult {
  const h = json?.hourly;
  if (!h || !Array.isArray(h.time)) throw new Error("Open-Meteo response has no hourly data");
  const num = (arr: (number | null)[] | undefined, i: number, fallback = 0) => {
    const v = arr?.[i];
    return typeof v === "number" && Number.isFinite(v) ? v : fallback;
  };
  const hourly: HourlyWeather[] = h.time.map((time: string, i: number) => ({
    time,
    tempC: num(h.temperature_2m, i),
    rhPct: num(h.relative_humidity_2m, i),
    dewPointC: num(h.dew_point_2m, i),
    precipMm: num(h.precipitation, i),
    precipProbPct: typeof h.precipitation_probability?.[i] === "number" ? h.precipitation_probability[i] : null,
    cloudPct: num(h.cloud_cover, i),
    windMs: num(h.wind_speed_10m, i),
    et0Mm: num(h.et0_fao_evapotranspiration, i),
    shortwaveWm2: num(h.shortwave_radiation, i),
    pressureHpa: typeof h.surface_pressure?.[i] === "number" ? h.surface_pressure[i] : null,
  }));
  return {
    timezone: json.timezone,
    utcOffsetSeconds: json.utc_offset_seconds,
    gridLat: json.latitude,
    gridLon: json.longitude,
    hourly,
  };
}

export async function fetchOpenMeteo(
  lat: number,
  lon: number,
  opts: { apiKey?: string; fetchImpl?: typeof fetch; timeoutMs?: number } = {},
): Promise<{ result: OpenMeteoResult; raw: unknown }> {
  const f = opts.fetchImpl ?? fetch;
  const res = await f(openMeteoUrl(lat, lon, opts.apiKey), {
    signal: AbortSignal.timeout(opts.timeoutMs ?? 15_000),
  });
  if (!res.ok) throw new Error(`Open-Meteo HTTP ${res.status}: ${(await res.text()).slice(0, 200)}`);
  const raw = await res.json();
  return { result: parseOpenMeteo(raw), raw };
}

/**
 * Several tracks in one request (Open-Meteo returns an array). Each location
 * still counts as one API call against the plan's quota.
 */
export async function fetchOpenMeteoMany(
  points: { lat: number; lon: number }[],
  opts: { apiKey?: string; fetchImpl?: typeof fetch; timeoutMs?: number } = {},
): Promise<{ result: OpenMeteoResult; raw: unknown }[]> {
  if (points.length === 0) return [];
  const f = opts.fetchImpl ?? fetch;
  const url = new URL(openMeteoUrl(0, 0, opts.apiKey));
  url.searchParams.set("latitude", points.map((p) => p.lat.toFixed(5)).join(","));
  url.searchParams.set("longitude", points.map((p) => p.lon.toFixed(5)).join(","));
  const res = await f(url.toString(), { signal: AbortSignal.timeout(opts.timeoutMs ?? 30_000) });
  if (!res.ok) throw new Error(`Open-Meteo HTTP ${res.status}: ${(await res.text()).slice(0, 200)}`);
  const json = await res.json();
  const list = Array.isArray(json) ? json : [json];
  if (list.length !== points.length) throw new Error(`Open-Meteo returned ${list.length} of ${points.length} locations`);
  return list.map((raw) => ({ result: parseOpenMeteo(raw), raw }));
}
