// Calibration steps learned from post-race reports. Pure functions; the
// weekly job (slice 5) loads reports, calls these and writes the results
// plus a calibration_log row explaining each change.

import { MODEL_CONFIG } from "./config.ts";
import type { ConditionLabel, RubberRisk } from "./types.ts";

const K = MODEL_CONFIG.calibration;

export interface RubberObservation {
  /** What the model said about the Late period that night. */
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
