// Hand-made weather scenarios for sanity-checking the condition calls.
// Run: npm test   (prints every call so you can eyeball it)

import { test } from "node:test";
import assert from "node:assert/strict";
import { labelFor, runConditionModel } from "../../functions/_shared/model/conditionModel.ts";
import { MODEL_CONFIG } from "../../functions/_shared/model/config.ts";
import { calls, COOL_CLOUDY, type DaySpec, input, SUMMER_HOT_WINDY, SUMMER_MILD } from "./scenario.ts";

const SAT = "2026-07-18"; // a Saturday in July
const ORDER = ["dry_slick", "slick", "tacky", "heavy"];
const rank = (l: string | null) => ORDER.indexOf(l ?? "");

function log(name: string, out: ReturnType<typeof runConditionModel>) {
  console.log(`  ${name}: ${calls(out)} | ${out.confidence} | ${out.summary}`);
}

test("dry week + hot windy day → dries out through the night", () => {
  const out = runConditionModel(input(SAT, [SUMMER_HOT_WINDY, SUMMER_HOT_WINDY, SUMMER_HOT_WINDY, SUMMER_HOT_WINDY]));
  log("dry hot windy", out);
  const [e, m, l] = out.periods;
  assert.equal(out.rainRisk, false);
  assert.ok(["tacky", "slick"].includes(e.label!), `early ${e.label}`);
  assert.ok(["slick", "dry_slick"].includes(m.label!), `middle ${m.label}`);
  assert.equal(l.label, "dry_slick");
  assert.ok(e.moisture > m.moisture && m.moisture > l.moisture, "should get drier as the night goes on");
  assert.equal(out.comeback, false, "wide dew-point spread and wind: no comeback");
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

test("label thresholds", () => {
  assert.equal(labelFor(0.9), "heavy");
  assert.equal(labelFor(0.6), "tacky");
  assert.equal(labelFor(0.35), "slick");
  assert.equal(labelFor(0.1), "dry_slick");
});
