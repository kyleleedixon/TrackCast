// ★ TrackCast condition model v1: rules-based, explainable, tunable. ★
//
// Pure function: weather in, condition call out. No network, no database.
// Every number comes from config.ts; README.md explains each rule.
//
//   M(period) = basePrepped
//             + antecedent term          (rule 1: rain in the last 72 h, weighted by age)
//             − drying × soil × calib    (rules 2 & 3: ET0 + wind + sun since prep)
//             − laps(period)             (rule 4)
//             + comeback(period)         (rule 5: after sunset, narrow dew-point spread)
//             + calibration offset
//   rule 6: rain 6–11 PM → rain-risk warning instead of labels
//   rule 7: M → Heavy / Tacky / Slick, plus confidence
//   rule 7b: rubber risk for Late; only High turns a Slick late period Black
//   rule 8: template sentence (summary.ts)

import { MODEL_CONFIG, MODEL_VERSION } from "./config.ts";
import type {
  Calibration,
  ConditionLabel,
  Confidence,
  HourlyWeather,
  ModelInput,
  ModelOutput,
  PeriodKey,
  PeriodResult,
  RainRiskDetail,
  RubberRisk,
} from "./types.ts";
import { localHour, localTimeString } from "./time.ts";
import { conditionSentence, rainRiskSentence, WATERING_NOTE } from "./summary.ts";

const C = MODEL_CONFIG;
const PERIOD_KEYS: PeriodKey[] = ["early", "middle", "late"];
const NO_CALIBRATION: Calibration = { dryingMult: 1, moistureOffset: 0, rubberTendency: 0, scope: "none" };

const clamp = (x: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, x));
const lerp = (a: number, b: number, t: number) => a + (b - a) * t;
const round = (x: number, places = 3) => Math.round(x * 10 ** places) / 10 ** places;

export function labelFor(moisture: number): ConditionLabel {
  if (moisture >= C.labels.heavyMin) return "heavy";
  if (moisture >= C.labels.tackyMin) return "tacky";
  return "slick";
}

/** Soil factors from clay %: how fast it dries, and how much rain it holds. */
export function soilFactors(clayPct: number | null) {
  const clay = clayPct ?? C.soil.defaultClayPct;
  const t = clamp((clay - C.soil.clayLowPct) / (C.soil.clayHighPct - C.soil.clayLowPct), 0, 1);
  return {
    clayPctUsed: clay,
    clayKnown: clayPct !== null,
    dryFactor: lerp(C.soil.dryFactorAtLowClay, C.soil.dryFactorAtHighClay, t),
    retention: lerp(C.soil.retentionAtLowClay, C.soil.retentionAtHighClay, t),
  };
}

function boostedEt0(h: HourlyWeather): number {
  const d = C.drying;
  const wind = clamp(1 + d.windBoostPerMs * (h.windMs - d.windBoostFromMs), 1, d.windBoostMax);
  const sun = 1 + d.sunBoostMax * clamp(h.shortwaveWm2 / d.sunFullWm2, 0, 1);
  return Math.max(0, h.et0Mm) * wind * sun;
}

export function runConditionModel(input: ModelInput): ModelOutput {
  const cal = input.calibration ?? NO_CALIBRATION;
  const byHour = new Map<number, HourlyWeather>();
  for (const h of input.hourly) byHour.set(localHour(h.time), h);

  const E = localHour(`${input.eveningDate}T${String(C.evening.startHour).padStart(2, "0")}:00`);
  const dayStart = E - C.evening.startHour; // local midnight
  const soil = soilFactors(input.clayPct);

  // ── Rule 1: antecedent moisture ────────────────────────────────────────────
  const windows = C.antecedent.windowWeights.map((weight, i) => ({
    hoursAgo: `${i * 24}–${(i + 1) * 24}h`,
    rainMm: 0,
    et0Mm: 0,
    weight,
  }));
  for (let t = E - 72; t < E; t++) {
    const h = byHour.get(t);
    if (!h) continue;
    const w = windows[Math.floor((E - 1 - t) / 24)];
    w.rainMm += Math.max(0, h.precipMm);
    w.et0Mm += Math.max(0, h.et0Mm);
  }
  let weighted = 0;
  for (const w of windows) {
    weighted += w.weight * (w.rainMm * soil.retention - C.antecedent.priorEvapFraction * w.et0Mm);
  }
  const antecedentTerm = weighted >= 0
    ? Math.min(weighted * C.antecedent.rainPerMm, C.antecedent.maxRainBoost)
    : Math.max(weighted * C.antecedent.deficitPerMm, -C.antecedent.maxDeficit);

  // ── Rule 2: when does drying start? Prep time, or after the last rain. ─────
  let dryStart = dayStart + C.drying.prepHour;
  for (let t = dayStart; t < E + 5; t++) {
    const h = byHour.get(t);
    if (h && h.precipMm >= C.drying.wetHourMm && t + 1 > dryStart) dryStart = t + 1;
  }

  // ── Rule 6: rain during the evening ────────────────────────────────────────
  let maxProb = 0;
  let maxHourMm = 0;
  let totalMm = 0;
  let peakT = E;
  let peakScore = -1;
  let minTemp = Infinity;
  for (let t = E; t <= dayStart + C.evening.endHour; t++) {
    const h = byHour.get(t);
    if (!h) continue;
    const prob = h.precipProbPct ?? 0;
    maxProb = Math.max(maxProb, prob);
    maxHourMm = Math.max(maxHourMm, h.precipMm);
    totalMm += h.precipMm;
    minTemp = Math.min(minTemp, h.tempC);
    const score = h.precipMm * 100 + prob;
    if (score > peakScore) {
      peakScore = score;
      peakT = t;
    }
  }
  const rainRisk =
    maxHourMm >= C.rainRisk.hourMm || totalMm >= C.rainRisk.totalMm || maxProb >= C.rainRisk.probPct;
  const rainRiskDetail: RainRiskDetail | null = rainRisk
    ? { maxProbPct: maxProb, totalMm: round(totalMm, 2), peakTime: localTimeString(peakT).slice(11, 16) }
    : null;

  // ── Rules 2–5 per period ───────────────────────────────────────────────────
  const periods: PeriodResult[] = PERIOD_KEYS.map((key) => {
    const p = C.evening.periods[key];
    const mid = dayStart + p.mid;

    let dryingMm = 0;
    for (let t = Math.floor(dryStart); t < mid; t++) {
      const h = byHour.get(t);
      if (!h) continue;
      const overlap = Math.min(t + 1, mid) - Math.max(t, dryStart);
      if (overlap > 0) dryingMm += boostedEt0(h) * overlap;
    }
    const dryingTerm = dryingMm * C.drying.perMm * soil.dryFactor * cal.dryingMult;
    const lapsAdjust = C.laps[key];

    // Rule 5: comeback after sunset.
    let comebackAdded = 0;
    const sinceSunset = p.mid - input.sunsetLocalHours;
    const h = byHour.get(Math.floor(mid));
    if (sinceSunset > 0 && h) {
      const spread = h.tempC - h.dewPointC;
      if (spread <= C.comeback.maxSpreadC && h.windMs < C.comeback.maxWindMs) {
        const strength = 1 - Math.max(0, spread) / C.comeback.maxSpreadC;
        const ramp = Math.min(1, sinceSunset / C.comeback.rampHours);
        comebackAdded = C.comeback.maxAdd * strength * ramp;
      }
    }

    const moisture =
      C.basePreppedMoisture + antecedentTerm - dryingTerm - lapsAdjust + comebackAdded + cal.moistureOffset;

    return {
      key,
      label: rainRisk ? null : labelFor(moisture),
      moisture: round(moisture),
      comebackAdded: round(comebackAdded),
      dryingMm: round(dryingMm, 2),
      lapsAdjust,
    };
  });

  const comeback = !rainRisk && periods.some((p) => p.comebackAdded >= C.comeback.flagMin);

  // ── Rule 7b: rubber (Black) risk for the Late period ────────────────────────
  let rubberRisk: RubberRisk | null = null;
  let rubberPoints = 0;
  const rubberFactors: string[] = [];
  if (!rainRisk) {
    const R = C.rubber;
    const add = (points: number, why: string) => {
      rubberPoints += points;
      rubberFactors.push(why);
    };
    let maxDayTemp = -Infinity;
    let cloudSum = 0;
    let cloudHours = 0;
    let dayEt0 = 0;
    for (let hr = 0; hr < 24; hr++) {
      const h = byHour.get(dayStart + hr);
      if (!h) continue;
      dayEt0 += Math.max(0, h.et0Mm);
      if (hr >= 10 && hr < 18) {
        maxDayTemp = Math.max(maxDayTemp, h.tempC);
        cloudSum += h.cloudPct;
        cloudHours++;
      }
    }
    let rhSum = 0;
    let rhHours = 0;
    for (let t = E; t <= dayStart + C.evening.endHour; t++) {
      const h = byHour.get(t);
      if (h) {
        rhSum += h.rhPct;
        rhHours++;
      }
    }
    const [, mid, late] = periods;
    if (mid.label === "slick") add(R.middleSlickPoints, "Slick by the middle of the night");
    if (maxDayTemp >= R.hotDayC) add(R.hotPoints, `Hot day (${Math.round((maxDayTemp * 9) / 5 + 32)}°F)`);
    if (dayEt0 >= R.dryDayEt0Mm) add(R.dryDayPoints, "Strong drying during the day");
    if (weighted <= 0) add(R.noRecentRainPoints, "No recent rain");
    if (cloudHours > 0 && cloudSum / cloudHours <= R.sunnyMaxCloudPct) add(R.sunnyPoints, "Sunny afternoon");
    if (rhHours > 0 && rhSum / rhHours <= R.lowHumidityPct) add(R.lowHumidityPoints, "Low evening humidity");
    if (late.moisture <= R.hardMoistureMax) add(R.hardPoints, "Hard, dry surface late");
    if (late.moisture <= R.hardMoistureMax && soil.clayPctUsed >= R.hardClayPct) add(R.hardClayPoints, "Clay-rich soil packs hard");
    add(R.lapsPoints, "Most laps run by late");
    if (late.comebackAdded >= C.comeback.flagMin) {
      rubberPoints += R.comebackPoints;
      rubberFactors.push("Moisture may come back after dark (lowers the risk)");
    }
    const tendency = clamp(cal.rubberTendency ?? 0, -1, 1);
    if (tendency !== 0) {
      rubberPoints += tendency * R.tendencyPoints;
      rubberFactors.push(tendency > 0 ? "This track tends to rubber up" : "This track rarely rubbers up");
    }
    rubberRisk = rubberPoints >= R.highMin ? "high" : rubberPoints >= R.mediumMin ? "medium" : "low";
    if (rubberRisk === "high" && late.label === "slick") late.label = "black";
  }

  // ── Confidence ─────────────────────────────────────────────────────────────
  const reasons: string[] = [];
  let level = input.leadDays <= C.confidence.highMaxLeadDays
    ? 2
    : input.leadDays <= C.confidence.mediumMaxLeadDays
    ? 1
    : 0;
  reasons.push(
    input.leadDays === 0 ? "Tonight's forecast" : `${input.leadDays} day${input.leadDays === 1 ? "" : "s"} out`,
  );
  const doubts: string[] = [];
  const floors = [C.labels.heavyMin, C.labels.tackyMin];
  if (!rainRisk && periods.some((p) => floors.some((f) => Math.abs(p.moisture - f) < C.confidence.nearThreshold))) {
    doubts.push("On the line between two conditions");
  }
  if (!rainRisk && maxProb >= C.confidence.ambiguousProbMin && maxProb <= C.confidence.ambiguousProbMax) {
    doubts.push(`${Math.round(maxProb)}% chance of rain this evening`);
  }
  let sameDayProb = 0;
  let sameDayMm = 0;
  for (let t = dayStart; t < E; t++) {
    const h = byHour.get(t);
    if (!h) continue;
    sameDayProb = Math.max(sameDayProb, h.precipProbPct ?? 0);
    sameDayMm += h.precipMm;
  }
  if (sameDayProb >= C.confidence.ambiguousProbMin && sameDayProb <= C.confidence.sameDayAmbiguousProbMax && sameDayMm > 0) {
    doubts.push("Uncertain rain earlier in the day");
  }
  const cold = minTemp <= C.confidence.coldEveningC;
  if (cold) doubts.push("Near-freezing temperatures");
  level = Math.max(0, level - Math.min(2, doubts.length));
  reasons.push(...doubts);
  const confidence: Confidence = (["low", "medium", "high"] as const)[level];

  // ── Summary and notes ──────────────────────────────────────────────────────
  const [early, middle, late] = periods;
  const summary = rainRisk
    ? rainRiskSentence(rainRiskDetail!)
    : conditionSentence(early.label!, middle.label!, late.label!, comeback);
  const notes = [WATERING_NOTE];
  if (cold) notes.push("Near or below freezing: the surface may be frozen or behave unlike a normal race night.");
  if (!soil.clayKnown) notes.push("Soil data unavailable for this spot; assumed an average clay content.");
  if (rubberRisk === "medium") notes.push("Rubber risk late: Medium. The track could go black (rubbered up) late in the night.");
  if (rubberRisk === "high" && late.label === "black") {
    notes.push("Rubber risk late: High. Expect the surface to go black (rubbered up) late in the night.");
  }

  return {
    modelVersion: MODEL_VERSION,
    eveningDate: input.eveningDate,
    rainRisk,
    rainRiskDetail,
    periods,
    comeback,
    confidence,
    confidenceReasons: reasons,
    rubberRisk,
    rubberRiskPoints: round(rubberPoints, 2),
    rubberRiskFactors: rubberFactors,
    summary,
    notes,
    inputs: {
      antecedentWindows: windows.map((w) => ({ ...w, rainMm: round(w.rainMm, 2), et0Mm: round(w.et0Mm, 2) })),
      antecedentWeightedMm: round(weighted, 2),
      antecedentTerm: round(antecedentTerm),
      clayPctUsed: soil.clayPctUsed,
      clayKnown: soil.clayKnown,
      soilDryFactor: round(soil.dryFactor),
      soilRetention: round(soil.retention),
      dryingStartLocal: localTimeString(dryStart).slice(11, 16),
      calibration: cal,
      minEveningTempC: Number.isFinite(minTemp) ? minTemp : NaN,
    },
  };
}

