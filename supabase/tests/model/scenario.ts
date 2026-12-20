// Builds hand-made weather for model tests: four local days (evening day − 3
// through the evening day), with believable daily curves for temperature, sun
// and ET0. Each scenario overrides only what it cares about.

import type { HourlyWeather, ModelInput } from "../../functions/_shared/model/types.ts";
import { addDays } from "../../functions/_shared/model/time.ts";

export interface DaySpec {
  tMinC: number;
  tMaxC: number;
  /** Dew point (°C), constant through the day unless dewEveningC is set. */
  dewC: number;
  /** Dew point from 7 PM on (lets a scenario narrow the evening spread). */
  dewEveningC?: number;
  /** Daily ET0 total, mm (hot dry summer day ≈ 7, cool cloudy ≈ 1). */
  et0DayMm: number;
  cloudPct: number;
  windMs: number;
  /** Rain by local hour (0–23), mm. */
  rain?: Record<number, number>;
  /** Precipitation probability by local hour, %. Default 0. */
  prob?: Record<number, number>;
}

export const SUMMER_HOT_WINDY: DaySpec = { tMinC: 21, tMaxC: 34, dewC: 13, et0DayMm: 7.5, cloudPct: 5, windMs: 7 };
export const SUMMER_MILD: DaySpec = { tMinC: 17, tMaxC: 28, dewC: 16, et0DayMm: 5, cloudPct: 30, windMs: 3 };
export const COOL_CLOUDY: DaySpec = { tMinC: 9, tMaxC: 16, dewC: 10, et0DayMm: 1.2, cloudPct: 95, windMs: 2 };

function tempAt(d: DaySpec, hour: number): number {
  // Low at 6 AM, high at 3 PM, cosine in between.
  const phase = ((hour - 15 + 24) % 24) / 24;
  const c = Math.cos(2 * Math.PI * phase); // 1 at 3 PM, −1 at 3 AM
  return d.tMinC + ((d.tMaxC - d.tMinC) * (c + 1)) / 2;
}

function sunShape(hour: number): number {
  // Daylight 6 AM–8 PM, peak 1 PM.
  if (hour < 6 || hour > 20) return 0;
  return Math.sin((Math.PI * (hour - 6)) / 14);
}
const SUN_SUM = Array.from({ length: 24 }, (_, h) => sunShape(h)).reduce((a, b) => a + b, 0);

export function buildHourly(eveningDate: string, days: [DaySpec, DaySpec, DaySpec, DaySpec]): HourlyWeather[] {
  const out: HourlyWeather[] = [];
  days.forEach((d, i) => {
    const date = addDays(eveningDate, i - 3);
    for (let hour = 0; hour < 24; hour++) {
      const tempC = tempAt(d, hour);
      const dew = hour >= 19 && d.dewEveningC !== undefined ? d.dewEveningC : d.dewC;
      const dewPointC = Math.min(dew, tempC);
      const sun = sunShape(hour);
      // A little ET0 at night when it's windy and dry.
      const nightEt0 = hour < 6 || hour > 20 ? 0.02 * Math.max(0, d.windMs - 2) : 0;
      out.push({
        time: `${date}T${String(hour).padStart(2, "0")}:00`,
        tempC,
        rhPct: Math.round(100 * Math.exp((17.62 * dewPointC) / (243.12 + dewPointC) - (17.62 * tempC) / (243.12 + tempC))),
        dewPointC,
        precipMm: d.rain?.[hour] ?? 0,
        precipProbPct: d.prob?.[hour] ?? (d.rain?.[hour] ? 80 : 0),
        cloudPct: d.cloudPct,
        windMs: d.windMs,
        et0Mm: (d.et0DayMm * sun) / SUN_SUM + nightEt0,
        shortwaveWm2: 950 * sun * (1 - 0.75 * (d.cloudPct / 100)),
      });
    }
  });
  return out;
}

export function input(
  eveningDate: string,
  days: [DaySpec, DaySpec, DaySpec, DaySpec],
  extra: Partial<ModelInput> = {},
): ModelInput {
  return {
    eveningDate,
    hourly: buildHourly(eveningDate, days),
    sunsetLocalHours: 20.75,
    clayPct: 25,
    leadDays: 0,
    ...extra,
  };
}

/** "Tacky → Slick → Dry-slick" style string, for readable failures and logs. */
export function calls(out: { periods: { label: string | null; moisture: number }[] }): string {
  return out.periods.map((p) => `${p.label}(${p.moisture.toFixed(2)})`).join(" → ");
}
