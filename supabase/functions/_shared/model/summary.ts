// Plain-English summary sentences, built from templates (no LLM in v1).

import type { ConditionLabel, RainRiskDetail } from "./types.ts";
import { clock12 } from "./time.ts";

const WORD: Record<ConditionLabel, string> = {
  heavy: "heavy",
  tacky: "tacky",
  slick: "slick",
  black: "black (rubbered up)",
};

function cap(s: string): string {
  return s.charAt(0).toUpperCase() + s.slice(1);
}

export function labelWord(label: ConditionLabel): string {
  return WORD[label];
}

/**
 * "Heavy early, tacky through the middle, slick late, may come back a little after dark."
 * Repeated labels are merged: "Tacky all night." / "Heavy early, slick the rest of the night."
 */
export function conditionSentence(
  early: ConditionLabel,
  middle: ConditionLabel,
  late: ConditionLabel,
  comeback: boolean,
): string {
  const e = WORD[early];
  const m = WORD[middle];
  const l = WORD[late];
  let body: string;
  if (early === middle && middle === late) {
    body = `${e} all night`;
  } else if (early === middle) {
    body = `${e} early and through the middle, ${l} late`;
  } else if (middle === late) {
    body = `${e} early, ${m} the rest of the night`;
  } else {
    body = `${e} early, ${m} through the middle, ${l} late`;
  }
  if (comeback) body += ", may come back a little after dark";
  return cap(body) + ".";
}

export function rainRiskSentence(detail: RainRiskDetail): string {
  const [hh, mm] = detail.peakTime.split(":").map(Number);
  const at = clock12(hh + mm / 60);
  const chance = detail.maxProbPct > 0 ? `up to ${Math.round(detail.maxProbPct)}% chance of rain 6–11 PM` : "rain possible 6–11 PM";
  const parts = [chance];
  if (detail.totalMm >= 0.25) {
    const inches = detail.totalMm / 25.4;
    parts.push(`heaviest around ${at}`, `about ${inches < 0.1 ? inches.toFixed(2) : inches.toFixed(1)}" total`);
  } else {
    parts.push(`most likely around ${at}`);
  }
  return `Rain risk: ${parts.join(", ")}. No condition call until it passes.`;
}

export const WATERING_NOTE =
  "Track crews water and work the surface, which can change conditions from what the weather alone suggests.";
