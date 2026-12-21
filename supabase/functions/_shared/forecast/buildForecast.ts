// Turns a track + hourly weather into the 7-evening forecast payload the app
// reads, plus the prediction rows to store. No database or network here.
// The payload shape is the contract with the iOS app: see docs/API.md and
// ios/TrackCast/Models/Forecast.swift. Bump PAYLOAD_VERSION on breaking changes.

import { airMetrics } from "../model/air.ts";
import { runConditionModel } from "../model/conditionModel.ts";
import { MODEL_CONFIG, MODEL_VERSION } from "../model/config.ts";
import { sunsetUtc } from "../model/sun.ts";
import { addDays, localClockHoursIn, localDateIn, localHour, localTimeString, weekdayShort } from "../model/time.ts";
import type { Calibration, HourlyWeather, ModelOutput } from "../model/types.ts";

export const PAYLOAD_VERSION = 1;
export const EVENINGS = 7;

export interface TrackInfo {
  id: string;
  name: string;
  city: string | null;
  state: string | null;
  lat: number;
  lon: number;
  status: string;
  clayPct: number | null;
}

export interface EveningPayload {
  date: string;
  weekday: string;
  leadDays: number;
  isTonight: boolean;
  sunset: string; // local "HH:MM"
  predictionId: number | null;
  rainRisk: boolean;
  rainRiskDetail: ModelOutput["rainRiskDetail"];
  periods: { key: string; label: string | null; moisture: number }[];
  comeback: boolean;
  confidence: string;
  confidenceReasons: string[];
  /** "low" | "medium" | "high" chance the Late period goes Black; null with a rain-risk warning. */
  rubberRisk: string | null;
  rubberRiskFactors: string[];
  summary: string;
  notes: string[];
  rain72h: {
    totalMm: number;
    /** 72 hourly values, oldest first, ending at 5 PM (the hour before the evening starts). */
    hourly: { time: string; mm: number }[];
    /** Calendar-day buckets inside the 72 hours, oldest first. Last one is "before 6 PM" on the evening's day. */
    days: { date: string; weekday: string; mm: number; partial: boolean; sameDay: boolean }[];
  };
  /** 6 PM through 11 PM. */
  hourly: {
    time: string;
    tempC: number;
    rhPct: number;
    dewPointC: number;
    windMs: number;
    cloudPct: number;
    precipMm: number;
    precipProbPct: number | null;
    /** Jetting numbers; null when pressure is missing. */
    grains: number | null;
    densityAltitudeFt: number | null;
    airDensityPct: number | null;
    pressureInHg: number | null;
  }[];
}

export interface ForecastPayload {
  payloadVersion: number;
  modelVersion: string;
  computedAt: string;
  track: TrackInfo & { timezone: string };
  sources: { forecast: string; rain: string; soil: string | null };
  evenings: EveningPayload[];
}

export interface BuiltForecast {
  payload: ForecastPayload;
  /** One per evening, same order; ready for the predictions table (without id). */
  predictionRows: Record<string, unknown>[];
  outputs: ModelOutput[];
}

const r = (x: number, p = 2) => Math.round(x * 10 ** p) / 10 ** p;

function jetting(h: HourlyWeather) {
  if (typeof h.pressureHpa !== "number") {
    return { grains: null, densityAltitudeFt: null, airDensityPct: null, pressureInHg: null };
  }
  return airMetrics(h.tempC, h.dewPointC, h.pressureHpa);
}

export function buildForecast(args: {
  track: TrackInfo;
  timezone: string;
  hourly: HourlyWeather[];
  now: Date;
  calibration?: Calibration;
  forecastSource: string;
  rainSource: string;
  soilSource: string | null;
}): BuiltForecast {
  const { track, timezone, hourly, now } = args;
  const byTime = new Map(hourly.map((h) => [h.time, h]));
  const today = localDateIn(timezone, now);
  const { startHour, endHour } = MODEL_CONFIG.evening;

  const evenings: EveningPayload[] = [];
  const predictionRows: Record<string, unknown>[] = [];
  const outputs: ModelOutput[] = [];

  for (let i = 0; i < EVENINGS; i++) {
    const date = addDays(today, i);
    const sunset = sunsetUtc(date, track.lat, track.lon);
    const sunsetHours = sunset ? localClockHoursIn(timezone, sunset) : 20;

    const out = runConditionModel({
      eveningDate: date,
      hourly,
      sunsetLocalHours: sunsetHours,
      clayPct: track.clayPct,
      leadDays: i,
      calibration: args.calibration,
    });
    outputs.push(out);

    // 72 h of rain before 6 PM, hourly and by calendar day.
    const E = localHour(`${date}T${String(startHour).padStart(2, "0")}:00`);
    const rainHourly: { time: string; mm: number }[] = [];
    const dayTotals = new Map<string, { mm: number; hours: number }>();
    for (let t = E - 72; t < E; t++) {
      const time = localTimeString(t);
      const mm = byTime.get(time)?.precipMm ?? 0;
      rainHourly.push({ time, mm: r(mm) });
      const d = time.slice(0, 10);
      const cur = dayTotals.get(d) ?? { mm: 0, hours: 0 };
      cur.mm += mm;
      cur.hours += 1;
      dayTotals.set(d, cur);
    }
    const days = [...dayTotals.entries()].map(([d, v]) => ({
      date: d,
      weekday: weekdayShort(d),
      mm: r(v.mm),
      partial: v.hours < 24,
      sameDay: d === date,
    }));

    const strip: EveningPayload["hourly"] = [];
    for (let hr = startHour; hr <= endHour; hr++) {
      const h = byTime.get(`${date}T${String(hr).padStart(2, "0")}:00`);
      if (!h) continue;
      strip.push({
        time: h.time,
        tempC: r(h.tempC, 1),
        rhPct: Math.round(h.rhPct),
        dewPointC: r(h.dewPointC, 1),
        windMs: r(h.windMs, 1),
        cloudPct: Math.round(h.cloudPct),
        precipMm: r(h.precipMm),
        precipProbPct: h.precipProbPct,
        ...jetting(h),
      });
    }

    evenings.push({
      date,
      weekday: weekdayShort(date),
      leadDays: i,
      isTonight: i === 0,
      sunset: sunset ? clock(sunsetHours) : "",
      predictionId: null,
      rainRisk: out.rainRisk,
      rainRiskDetail: out.rainRiskDetail,
      periods: out.periods.map((p) => ({ key: p.key, label: p.label, moisture: p.moisture })),
      comeback: out.comeback,
      confidence: out.confidence,
      confidenceReasons: out.confidenceReasons,
      rubberRisk: out.rubberRisk,
      rubberRiskFactors: out.rubberRiskFactors,
      summary: out.summary,
      notes: out.notes,
      rain72h: { totalMm: r(rainHourly.reduce((a, b) => a + b.mm, 0)), hourly: rainHourly, days },
      hourly: strip,
    });

    predictionRows.push({
      track_id: track.id,
      evening_date: date,
      lead_days: i,
      model_version: MODEL_VERSION,
      calibration: out.inputs.calibration,
      inputs: {
        ...out.inputs,
        rubberRiskPoints: out.rubberRiskPoints,
        rubberRiskFactors: out.rubberRiskFactors,
        // Per-period drying (mm of ET0), so calibration can tell if errors follow hot, drying days.
        dryingMm: Object.fromEntries(out.periods.map((p) => [p.key, p.dryingMm])),
        sunsetLocal: clock(sunsetHours), forecastSource: args.forecastSource, rainSource: args.rainSource,
      },
      moisture: Object.fromEntries(out.periods.map((p) => [p.key, p.moisture])),
      early: out.periods[0].label,
      middle: out.periods[1].label,
      late: out.periods[2].label,
      comeback: out.comeback,
      rain_risk: out.rainRisk,
      rubber_risk: out.rubberRisk,
      confidence: out.confidence,
      summary: out.summary,
    });
  }

  return {
    payload: {
      payloadVersion: PAYLOAD_VERSION,
      modelVersion: MODEL_VERSION,
      computedAt: now.toISOString(),
      track: { ...track, timezone },
      sources: { forecast: args.forecastSource, rain: args.rainSource, soil: args.soilSource },
      evenings,
    },
    predictionRows,
    outputs,
  };
}

function clock(hours: number): string {
  const total = Math.round(hours * 60);
  return `${String(Math.floor(total / 60) % 24).padStart(2, "0")}:${String(total % 60).padStart(2, "0")}`;
}
