// Hand-made weather scenarios for sanity-checking the condition calls.
// Run: npm test   (prints every call so you can eyeball it)

import { test } from "node:test";
import assert from "node:assert/strict";
import { labelFor, runConditionModel } from "../../functions/_shared/model/conditionModel.ts";
import { MODEL_CONFIG } from "../../functions/_shared/model/config.ts";
import { calls, COOL_CLOUDY, type DaySpec, input, SUMMER_HOT_WINDY, SUMMER_MILD } from "./scenario.ts";

const SAT = "2026-07-18"; // a Saturday in July
const ORDER = ["black", "slick", "tacky", "heavy"]; // driest → wettest
const rank = (l: string | null) => ORDER.indexOf(l ?? "");

function log(name: string, out: ReturnType<typeof runConditionModel>) {
  console.log(`  ${name}: ${calls(out)} | ${out.confidence} | ${out.summary}`);
}

test("dry week + hot windy day → slick by the middle, black (rubbered up) late", () => {
  const out = runConditionModel(input(SAT, [SUMMER_HOT_WINDY, SUMMER_HOT_WINDY, SUMMER_HOT_WINDY, SUMMER_HOT_WINDY]));
  log("dry hot windy", out);
  const [e, m, l] = out.periods;
  assert.equal(out.rainRisk, false);
  assert.ok(["tacky", "slick"].includes(e.label!), `early ${e.label}`);
  assert.equal(m.label, "slick");
  assert.equal(out.rubberRisk, "high");
  assert.equal(l.label, "black");
  assert.ok(e.moisture > m.moisture && m.moisture > l.moisture, "should get drier as the night goes on");
  assert.equal(out.comeback, false, "wide dew-point spread and wind: no comeback");
  assert.match(out.summary, /black \(rubbered up\) late\.$/);
});

test("an inch of rain yesterday + cool cloudy night → heavy, high confidence", () => {
  const wetYesterday: DaySpec = { ...COOL_CLOUDY, rain: { 9: 6, 10: 8, 11: 6, 12: 5.4 } }; // 25.4 mm
  const out = runConditionModel(input(SAT, [COOL_CLOUDY, COOL_CLOUDY, wetYesterday, COOL_CLOUDY]));
  log("inch yesterday", out);
  assert.equal(out.rainRisk, false);
  assert.equal(out.periods[0].label, "heavy");
  assert.equal(out.periods[1].label, "heavy");
  assert.ok(rank(out.periods[2].label) >= rank("tacky"), `late ${out.periods[2].label}`);
  assert.equal(out.confidence, "high");
});

test("rain forecast during the evening → rain risk, no labels", () => {
  const stormy: DaySpec = { ...SUMMER_MILD, rain: { 20: 3, 21: 1.5 }, prob: { 19: 50, 20: 70, 21: 60 } };
  const out = runConditionModel(input(SAT, [SUMMER_MILD, SUMMER_MILD, SUMMER_MILD, stormy]));
  log("evening storm", out);
  assert.equal(out.rainRisk, true);
  assert.ok(out.periods.every((p) => p.label === null));
  assert.equal(out.rainRiskDetail?.peakTime, "20:00");
  assert.match(out.summary, /^Rain risk: up to 70% chance of rain 6–11 PM, heaviest around 8 PM/);
});

test("a 40% chance in the evening alone is not a rain-risk call, but lowers confidence", () => {
  const iffy: DaySpec = { ...SUMMER_MILD, prob: { 20: 40 } };
  const out = runConditionModel(input(SAT, [SUMMER_MILD, SUMMER_MILD, SUMMER_MILD, iffy]));
  log("40% evening", out);
  assert.equal(out.rainRisk, false);
  assert.notEqual(out.confidence, "high");
});

test("light rain three days ago + mild day → tacky to slick", () => {
  const lightRain: DaySpec = { ...SUMMER_MILD, rain: { 20: 3, 21: 2 } };
  const out = runConditionModel(input(SAT, [lightRain, SUMMER_MILD, SUMMER_MILD, SUMMER_MILD]));
  log("light rain day -3", out);
  assert.ok(["tacky", "heavy"].includes(out.periods[0].label!));
  assert.ok(["slick", "tacky"].includes(out.periods[2].label!));
});

test("rain this afternoon (stops at 4 PM) → heavy early; drying starts after the rain", () => {
  const pmRain: DaySpec = { ...SUMMER_MILD, rain: { 13: 4, 14: 6, 15: 3 }, prob: { 13: 90, 14: 90, 15: 80 } };
  const out = runConditionModel(input(SAT, [SUMMER_MILD, SUMMER_MILD, SUMMER_MILD, pmRain]));
  log("afternoon rain", out);
  assert.equal(out.inputs.dryingStartLocal, "16:00");
  assert.equal(out.periods[0].label, "heavy");
});

test("humid, calm night with narrowing dew-point spread → may come back late", () => {
  const humid: DaySpec = { ...SUMMER_MILD, tMinC: 20, tMaxC: 30, dewC: 18, dewEveningC: 22.5, windMs: 1.5 };
  const out = runConditionModel(input(SAT, [SUMMER_MILD, SUMMER_MILD, SUMMER_MILD, humid]));
  log("humid comeback", out);
  assert.equal(out.comeback, true);
  assert.ok(out.periods[2].comebackAdded > 0, "late gets the comeback");
  assert.equal(out.periods[0].comebackAdded, 0, "before sunset: no comeback");
  assert.match(out.summary, /may come back a little after dark\.$/);
});

test("same weather: high-clay soil stays wetter than sandy soil", () => {
  const days: [DaySpec, DaySpec, DaySpec, DaySpec] = [SUMMER_MILD, { ...SUMMER_MILD, rain: { 18: 8 } }, SUMMER_MILD, SUMMER_HOT_WINDY];
  const clay = runConditionModel(input(SAT, days, { clayPct: 50 }));
  const sand = runConditionModel(input(SAT, days, { clayPct: 8 }));
  log("high clay", clay);
  log("sandy", sand);
  for (let i = 0; i < 3; i++) assert.ok(clay.periods[i].moisture > sand.periods[i].moisture);
});

test("six days out → low confidence", () => {
  const out = runConditionModel(input(SAT, [SUMMER_MILD, SUMMER_MILD, SUMMER_MILD, SUMMER_MILD], { leadDays: 6 }));
  assert.equal(out.confidence, "low");
});

test("three days out → medium at best", () => {
  const out = runConditionModel(input(SAT, [SUMMER_MILD, SUMMER_MILD, SUMMER_MILD, SUMMER_MILD], { leadDays: 3 }));
  assert.ok(out.confidence !== "high");
});

test("calibration offset shifts the call wetter", () => {
  const days: [DaySpec, DaySpec, DaySpec, DaySpec] = [SUMMER_HOT_WINDY, SUMMER_HOT_WINDY, SUMMER_HOT_WINDY, SUMMER_HOT_WINDY];
  const base = runConditionModel(input(SAT, days));
  const wetter = runConditionModel(
    input(SAT, days, { calibration: { dryingMult: 0.7, moistureOffset: 0.15, scope: "track" } }),
  );
  log("calibrated wetter", wetter);
  for (let i = 0; i < 3; i++) assert.ok(wetter.periods[i].moisture > base.periods[i].moisture);
  assert.ok(rank(wetter.periods[2].label) > rank(base.periods[2].label));
});

test("near-freezing evening → caution note and lower confidence", () => {
  const winter: DaySpec = { tMinC: -4, tMaxC: 2, dewC: -6, et0DayMm: 0.5, cloudPct: 60, windMs: 2 };
  const out = runConditionModel(input("2026-12-19", [winter, winter, winter, winter], { sunsetLocalHours: 17.3 }));
  log("winter", out);
  assert.notEqual(out.confidence, "high");
  assert.ok(out.notes.some((n) => n.includes("freezing")));
});

test("unknown soil uses the default clay and says so", () => {
  const out = runConditionModel(input(SAT, [SUMMER_MILD, SUMMER_MILD, SUMMER_MILD, SUMMER_MILD], { clayPct: null }));
  assert.equal(out.inputs.clayPctUsed, MODEL_CONFIG.soil.defaultClayPct);
  assert.ok(out.notes.some((n) => n.includes("Soil data unavailable")));
});

test("label thresholds: moisture alone never says Black", () => {
  assert.equal(labelFor(0.9), "heavy");
  assert.equal(labelFor(0.6), "tacky");
  assert.equal(labelFor(0.35), "slick");
  assert.equal(labelFor(0.1), "slick", "what used to be Dry-slick is now Slick");
});

// ── Rubber (Black) risk ─────────────────────────────────────────────────────

test("rubber risk: hot, dry, windy day after a week without rain → High, late is Black", () => {
  const out = runConditionModel(input(SAT, [SUMMER_HOT_WINDY, SUMMER_HOT_WINDY, SUMMER_HOT_WINDY, SUMMER_HOT_WINDY]));
  console.log(`  rubber high: ${out.rubberRiskPoints} pts · ${out.rubberRiskFactors.join(", ")}`);
  assert.equal(out.rubberRisk, "high");
  assert.equal(out.periods[2].label, "black");
  assert.ok(out.notes.some((n) => n.startsWith("Rubber risk late: High")));
});

test("rubber risk: cool, humid night after rain → Low, no Black", () => {
  const wet: DaySpec = { ...COOL_CLOUDY, rain: { 10: 5, 11: 6, 12: 4 } };
  const humid: DaySpec = { ...COOL_CLOUDY, dewC: 11, dewEveningC: 11 };
  const out = runConditionModel(input(SAT, [COOL_CLOUDY, COOL_CLOUDY, wet, humid]));
  console.log(`  rubber low: ${out.rubberRiskPoints} pts · ${calls(out)}`);
  assert.equal(out.rubberRisk, "low");
  assert.ok(out.periods.every((p) => p.label !== "black"));
  assert.ok(!out.notes.some((n) => n.startsWith("Rubber risk")));
});

test("rubber risk: mild dry summer day → Medium shows as a note, late stays Slick", () => {
  const out = runConditionModel(input(SAT, [SUMMER_MILD, SUMMER_MILD, SUMMER_MILD, SUMMER_MILD]));
  console.log(`  rubber medium: ${out.rubberRiskPoints} pts · ${calls(out)}`);
  assert.equal(out.rubberRisk, "medium");
  assert.equal(out.periods[2].label, "slick");
  assert.ok(out.notes.some((n) => n.startsWith("Rubber risk late: Medium")));
});

test("rubber risk: a track that rubbers up often tips Medium to High; one that rarely does stays lower", () => {
  const days: [DaySpec, DaySpec, DaySpec, DaySpec] = [SUMMER_MILD, SUMMER_MILD, SUMMER_MILD, SUMMER_MILD];
  const neutral = runConditionModel(input(SAT, days));
  const rubbery = runConditionModel(input(SAT, days, { calibration: { dryingMult: 1, moistureOffset: 0, rubberTendency: 1, scope: "track" } }));
  const never = runConditionModel(input(SAT, days, { calibration: { dryingMult: 1, moistureOffset: 0, rubberTendency: -1, scope: "track" } }));
  assert.equal(neutral.rubberRisk, "medium");
  assert.equal(rubbery.rubberRisk, "high");
  assert.equal(rubbery.periods[2].label, "black");
  assert.equal(never.rubberRisk, "low");
});

test("rubber risk is not given when rain is forecast for the evening", () => {
  const stormy: DaySpec = { ...SUMMER_HOT_WINDY, rain: { 20: 3 }, prob: { 20: 70 } };
  const out = runConditionModel(input(SAT, [SUMMER_HOT_WINDY, SUMMER_HOT_WINDY, SUMMER_HOT_WINDY, stormy]));
  assert.equal(out.rainRisk, true);
  assert.equal(out.rubberRisk, null);
});
