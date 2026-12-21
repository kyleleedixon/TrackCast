import { test } from "node:test";
import assert from "node:assert/strict";
import { updateRubberTendency, type RubberObservation } from "../../functions/_shared/model/calibration.ts";
import { MODEL_CONFIG } from "../../functions/_shared/model/config.ts";

const night = (predictedRisk: RubberObservation["predictedRisk"], reportedLate: RubberObservation["reportedLate"], onSite = false) =>
  ({ predictedRisk, reportedLate, onSite });

test("rubber tendency starts neutral and doesn't move with too few reports", () => {
  const u = updateRubberTendency(0, [night("low", "black"), night("low", "black")]);
  assert.equal(u.changed, false);
  assert.equal(u.after, 0);
});

test("a track reported Black on low-risk nights learns to rubber up more (capped per week)", () => {
  const obs = Array.from({ length: 8 }, () => night("low", "black"));
  const u = updateRubberTendency(0, obs);
  assert.ok(u.after > 0);
  assert.equal(u.after, MODEL_CONFIG.calibration.rubberMaxStepPerWeek, "one week can only move it so far");
});

test("a track that never goes Black on high-risk nights learns to rubber up less", () => {
  const obs = Array.from({ length: 6 }, () => night("high", "slick"));
  const u = updateRubberTendency(0.2, obs);
  assert.ok(u.after < 0.2);
  assert.ok(u.after >= 0.2 - MODEL_CONFIG.calibration.rubberMaxStepPerWeek - 1e-9);
});

test("on-site reports count more, and tendency stays within −1…+1", () => {
  const u = updateRubberTendency(0.95, Array.from({ length: 4 }, () => night("low", "black", true)));
  assert.equal(u.weightedReports, 4 * MODEL_CONFIG.calibration.onSiteWeight);
  assert.equal(u.after, 1);
});

// ── Weekly job ─────────────────────────────────────────────────────────────────
import { dedupe, dropOutliers, labelError, rubberObservations, soilClass, updateMoisture, type Observation } from "../../functions/_shared/model/calibration.ts";

let seq = 0;
function obs(p: Partial<Observation>): Observation {
  seq++;
  return {
    trackId: "t1", state: "OH", clayPct: 25, night: "2027-05-01", userId: `u${seq}`,
    period: "middle", reported: "tacky", verdict: null, predicted: "tacky", predictedRubberRisk: "low",
    dryingMm: 2, weight: 1, source: "post_race", onSite: false, createdAt: `2027-05-02T0${seq % 10}:00:00Z`,
    ...p,
  };
}

test("label error: wetter than called is positive; black counts as slick for moisture", () => {
  assert.equal(labelError(obs({ reported: "heavy", predicted: "tacky" })), 1);
  assert.equal(labelError(obs({ reported: "slick", predicted: "tacky" })), -1);
  assert.equal(labelError(obs({ reported: "black", predicted: "slick" })), 0);
  assert.equal(labelError(obs({ period: null, reported: null, verdict: "too_wet" })), -1, "forecast too wet → track was drier");
  assert.equal(labelError(obs({ period: null, reported: null, verdict: "too_dry" })), 1);
  assert.equal(labelError(obs({ predicted: null })), null, "rain-risk nights have no call to compare");
});

test("one voice per racer per night and period: post-race beats live", () => {
  const live = obs({ userId: "same", source: "live", reported: "slick" });
  const post = obs({ userId: "same", source: "post_race", reported: "tacky" });
  const out = dedupe([live, post]);
  assert.equal(out.length, 1);
  assert.equal(out[0].source, "post_race");
});

test("outliers far from both the crowd and the forecast are dropped", () => {
  const crowd = [1, 2, 3, 4].map(() => obs({ reported: "heavy", predicted: "heavy" }));
  const odd = obs({ reported: "slick", predicted: "heavy" }); // 2 labels from the crowd and from the forecast
  const { kept, dropped } = dropOutliers([...crowd, odd]);
  assert.equal(dropped, 1);
  assert.equal(kept.length, 4);
});

test("too few reports: nothing moves", () => {
  const u = updateMoisture({ dryingMult: 1, moistureOffset: 0 }, [obs({ reported: "heavy" })], 5);
  assert.equal(u.changed, false);
});

test("a track consistently wetter than called gets a positive offset, capped per week", () => {
  const all = Array.from({ length: 8 }, () => obs({ reported: "heavy", predicted: "tacky" }));
  const u = updateMoisture({ dryingMult: 1, moistureOffset: 0 }, all, 5);
  assert.ok(u.changed);
  assert.equal(u.after.moistureOffset, 0.05, "0.5 × 1 label × 0.2 = 0.1, capped to 0.05");
  assert.match(u.reason, /wetter than called/);
});

test("offset stays within ±0.25", () => {
  const all = Array.from({ length: 8 }, () => obs({ reported: "slick", predicted: "heavy" }));
  const u = updateMoisture({ dryingMult: 1, moistureOffset: -0.24 }, all, 5);
  assert.equal(u.after.moistureOffset, -0.25);
});

test("wetter than called only on strong-drying nights → drying slows down", () => {
  const hot = Array.from({ length: 4 }, () => obs({ reported: "heavy", predicted: "tacky", dryingMm: 6 }));
  const mild = Array.from({ length: 4 }, () => obs({ reported: "tacky", predicted: "tacky", dryingMm: 1 }));
  const u = updateMoisture({ dryingMult: 1, moistureOffset: 0 }, [...hot, ...mild], 5);
  assert.ok(u.after.dryingMult < 1, `${u.after.dryingMult}`);
});

test("rubber observations come only from late-period reports", () => {
  const r = rubberObservations([obs({ period: "late", reported: "black", predictedRubberRisk: "medium" }), obs({ period: "middle" })]);
  assert.equal(r.length, 1);
  assert.equal(r[0].reportedLate, "black");
});

test("soil classes", () => {
  assert.equal(soilClass(10), "clay_low");
  assert.equal(soilClass(25), "clay_mid");
  assert.equal(soilClass(40), "clay_high");
  assert.equal(soilClass(null), "clay_unknown");
});
