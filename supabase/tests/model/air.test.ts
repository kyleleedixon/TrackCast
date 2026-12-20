import { test } from "node:test";
import assert from "node:assert/strict";
import { airMetrics, vaporPressureHpa } from "../../functions/_shared/model/air.ts";

test("standard sea-level air: density altitude ≈ 0 ft, density ≈ 100%", () => {
  const a = airMetrics(15, -60, 1013.25);
  assert.ok(Math.abs(a.densityAltitudeFt) <= 30, `${a.densityAltitudeFt}`);
  assert.ok(Math.abs(a.airDensityPct - 100) <= 0.2);
  assert.equal(a.pressureInHg, 29.92);
});

test("saturation vapor pressure at 20 °C ≈ 23.4 hPa", () => {
  assert.ok(Math.abs(vaporPressureHpa(20) - 23.37) < 0.1);
});

test("grains of water: muggy 75 °F dew point ≈ 130 grains; dry air is low", () => {
  const muggy = airMetrics(28, 23.9, 1013.25); // 75 °F dew point
  assert.ok(muggy.grains > 120 && muggy.grains < 140, `${muggy.grains}`);
  const dry = airMetrics(28, 0, 1013.25);
  assert.ok(dry.grains < 30, `${dry.grains}`);
});

test("hot, humid, high track: density altitude goes way up", () => {
  // ~1,000 ft elevation station pressure, 90 °F, humid.
  const a = airMetrics(32, 22, 977);
  assert.ok(a.densityAltitudeFt > 3000 && a.densityAltitudeFt < 4500, `${a.densityAltitudeFt}`);
  assert.ok(a.airDensityPct < 92);
});
