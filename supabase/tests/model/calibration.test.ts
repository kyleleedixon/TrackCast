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
