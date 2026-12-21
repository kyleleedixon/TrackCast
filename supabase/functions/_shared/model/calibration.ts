// Calibration steps learned from post-race reports. Pure functions; the
// weekly job (slice 5) loads reports, calls these and writes the results
// plus a calibration_log row explaining each change.

import { MODEL_CONFIG } from "./config.ts";
import type { ConditionLabel, RubberRisk } from "./types.ts";

const K = MODEL_CONFIG.calibration;

export interface RubberObservation {
  /** What the model said about the Late period's rubber risk that night. */
  predictedRisk: RubberRisk;
  /** What the racer reported for the Late period. */
  reportedLate: ConditionLabel;
  onSite: boolean;
  /** "They watered during the night" reports are left out by the caller. */
}

export interface TendencyUpdate {
  before: number;
  after: number;
  weightedReports: number;
  /** Observed minus expected Black rate: positive = rubbers up more than predicted. */
  meanError: number;
  changed: boolean;
  reason: string;
}

/**
 * Nudges a track's rubber tendency (−1…+1, neutral 0) toward what racers saw.
 * Each night's error is (reported Black ? 1 : 0) − (expected Black rate for the
 * predicted risk). The step is capped per week, and nothing moves until there
 * are enough weighted reports.
 */
export function updateRubberTendency(current: number, obs: RubberObservation[]): TendencyUpdate {
  const before = Math.max(-1, Math.min(1, current));
  let weight = 0;
  let errorSum = 0;
  for (const o of obs) {
    const w = o.onSite ? K.onSiteWeight : 1;
    const observed = o.reportedLate === "black" ? 1 : 0;
    errorSum += w * (observed - K.rubberExpected[o.predictedRisk]);
    weight += w;
  }
  const meanError = weight > 0 ? errorSum / weight : 0;
  if (weight < K.minReports) {
    return { before, after: before, weightedReports: weight, meanError, changed: false,
      reason: `Only ${weight.toFixed(1)} weighted reports; need ${K.minReports}` };
  }
  const step = Math.max(-K.rubberMaxStepPerWeek, Math.min(K.rubberMaxStepPerWeek, K.rubberLearningRate * meanError));
  const after = Math.round(Math.max(-1, Math.min(1, before + step)) * 1000) / 1000;
  return {
    before, after, weightedReports: weight, meanError, changed: after !== before,
    reason: meanError > 0
      ? `Racers reported Black late more often than predicted (${(meanError * 100).toFixed(0)} points over)`
      : `Racers reported Black late less often than predicted (${(-meanError * 100).toFixed(0)} points under)`,
  };
}

// ── Weekly job: moisture offset and drying multiplier ──────────────────────────

/** Wetness ladder. For moisture errors Black counts as Slick (rubber is trained separately). */
const MOISTURE_LEVEL: Record<ConditionLabel, number> = { heavy: 3, tacky: 2, slick: 1, black: 1 };

export function soilClass(clayPct: number | null | undefined): string {
  if (clayPct === null || clayPct === undefined || !Number.isFinite(clayPct)) return "clay_unknown";
  if (clayPct < K.soilClassBreaks.low) return "clay_low";
  if (clayPct > K.soilClassBreaks.high) return "clay_high";
  return "clay_mid";
}

/** One thing a racer told us, lined up with what we predicted (a calibration_observations row). */
export interface Observation {
  trackId: string;
  state: string | null;
  clayPct: number | null;
  night: string;
  userId: string;
  /** null for a verdict-only post-race report. */
  period: "early" | "middle" | "late" | null;
  reported: ConditionLabel | null;
  verdict: "spot_on" | "too_wet" | "too_dry" | null;
  predicted: ConditionLabel | null;
  predictedRubberRisk: RubberRisk | null;
  dryingMm: number | null;
  weight: number;
  source: "post_race" | "live";
  onSite: boolean;
  createdAt: string;
}

/** Reported minus predicted, in labels (positive = track was wetter than called). Null if not comparable. */
export function labelError(o: Observation): number | null {
  if (o.period && o.reported && o.predicted) return MOISTURE_LEVEL[o.reported] - MOISTURE_LEVEL[o.predicted];
  if (!o.period && o.verdict) return o.verdict === "too_wet" ? -1 : o.verdict === "too_dry" ? 1 : 0;
  return null;
}

/**
 * One voice per racer per track-night-period: a post-race report beats live
 * reports, and the latest live report beats earlier ones.
 */
export function dedupe(obs: Observation[]): Observation[] {
  const best = new Map<string, Observation>();
  for (const o of obs) {
    const key = `${o.trackId}|${o.night}|${o.userId}|${o.period ?? "verdict"}`;
    const cur = best.get(key);
    const rank = (x: Observation) => (x.source === "post_race" ? 1 : 0);
    if (!cur || rank(o) > rank(cur) || (rank(o) === rank(cur) && o.createdAt > cur.createdAt)) best.set(key, o);
  }
  return [...best.values()];
}

/** Drops reports 2+ labels away from both the rest of the crowd that night and the forecast. */
export function dropOutliers(obs: Observation[]): { kept: Observation[]; dropped: number } {
  const groups = new Map<string, { sum: number; w: number }>();
  for (const o of obs) {
    if (!o.period || !o.reported) continue;
    const k = `${o.trackId}|${o.night}|${o.period}`;
    const g = groups.get(k) ?? { sum: 0, w: 0 };
    g.sum += MOISTURE_LEVEL[o.reported] * o.weight;
    g.w += o.weight;
    groups.set(k, g);
  }
  const kept: Observation[] = [];
  let dropped = 0;
  for (const o of obs) {
    if (o.period && o.reported && o.predicted) {
      const g = groups.get(`${o.trackId}|${o.night}|${o.period}`)!;
      const level = MOISTURE_LEVEL[o.reported];
      const othersW = g.w - o.weight;
      // Everyone else's average; a lone report has no crowd to disagree with.
      const crowd = othersW > 0 ? (g.sum - level * o.weight) / othersW : level;
      if (Math.abs(level - crowd) >= K.outlierLabels && Math.abs(level - MOISTURE_LEVEL[o.predicted]) >= K.outlierLabels) {
        dropped++;
        continue;
      }
    }
    kept.push(o);
  }
  return { kept, dropped };
}

export interface MoistureCalibration {
  dryingMult: number;
  moistureOffset: number;
}

export interface MoistureUpdate {
  before: MoistureCalibration;
  after: MoistureCalibration;
  weightedReports: number;
  meanError: number;
  changed: boolean;
  reason: string;
}

const round3 = (v: number) => Math.round(v * 1000) / 1000;

/** One week's step for a scope, from its not-yet-used observations. */
export function updateMoisture(current: MoistureCalibration, obs: Observation[], minReports: number): MoistureUpdate {
  const scored = obs.map((o) => ({ o, e: labelError(o) })).filter((x): x is { o: Observation; e: number } => x.e !== null && x.o.weight > 0);
  const w = scored.reduce((a, x) => a + x.o.weight, 0);
  const meanError = w > 0 ? scored.reduce((a, x) => a + x.e * x.o.weight, 0) / w : 0;
  const before = { ...current };
  if (w < minReports) {
    return { before, after: before, weightedReports: w, meanError, changed: false,
      reason: `Waiting: ${w.toFixed(1)} weighted reports, need ${minReports}` };
  }

  // Moisture offset: positive error = wetter than called, so add moisture.
  const step = Math.max(-K.maxOffsetStepPerWeek, Math.min(K.maxOffsetStepPerWeek, K.learningRate * meanError * K.indexPerLabel));
  const offset = round3(Math.max(-K.offsetLimit, Math.min(K.offsetLimit, current.moistureOffset + step)));

  // Drying multiplier: compare errors on the more-drying half of nights with the less-drying half.
  let drying = current.dryingMult;
  let dryingNote = "";
  const withDrying = scored.filter((x) => x.o.dryingMm !== null && Number.isFinite(x.o.dryingMm));
  if (withDrying.length >= 2) {
    // Split nights into the less-drying and more-drying halves.
    const sorted = [...withDrying].sort((a, b) => a.o.dryingMm! - b.o.dryingMm!);
    const half = Math.floor(sorted.length / 2);
    const lo = sorted.slice(0, half);
    const hi = sorted.slice(half);
    const mean = (xs: typeof withDrying) => xs.reduce((a, x) => a + x.e * x.o.weight, 0) / xs.reduce((a, x) => a + x.o.weight, 0);
    const wHi = hi.reduce((a, x) => a + x.o.weight, 0);
    const wLo = lo.reduce((a, x) => a + x.o.weight, 0);
    if (wHi >= K.dryingTrendMinWeight && wLo >= K.dryingTrendMinWeight) {
      const diff = mean(hi) - mean(lo);
      if (Math.abs(diff) >= K.dryingTrendMinLabels) {
        // Wetter than called on strong-drying nights → we dry too fast → lower the multiplier.
        drying = round3(Math.max(K.dryingMin, Math.min(K.dryingMax, current.dryingMult * (1 - Math.sign(diff) * K.dryingStep))));
        dryingNote = diff > 0
          ? "; on strong-drying nights the track stayed wetter than called, so drying slowed"
          : "; on strong-drying nights the track dried more than called, so drying sped up";
      }
    }
  }

  const after = { dryingMult: drying, moistureOffset: offset };
  const changed = after.dryingMult !== before.dryingMult || after.moistureOffset !== before.moistureOffset;
  const direction = meanError > 0.05 ? "wetter than called" : meanError < -0.05 ? "drier than called" : "about as called";
  return {
    before, after, weightedReports: w, meanError, changed,
    reason: `${w.toFixed(1)} weighted reports; tracks ran ${direction} (mean ${meanError >= 0 ? "+" : ""}${meanError.toFixed(2)} labels)${dryingNote}`,
  };
}

/** Late-period observations that can train rubber tendency. */
export function rubberObservations(obs: Observation[]): RubberObservation[] {
  return obs
    .filter((o) => o.period === "late" && o.reported && o.predictedRubberRisk && o.weight > 0)
    .map((o) => ({ predictedRisk: o.predictedRubberRisk!, reportedLate: o.reported!, onSite: o.onSite }));
}
