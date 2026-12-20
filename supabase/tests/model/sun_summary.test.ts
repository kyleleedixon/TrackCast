import { test } from "node:test";
import assert from "node:assert/strict";
import { sunsetUtc } from "../../functions/_shared/model/sun.ts";
import { localClockHoursIn } from "../../functions/_shared/model/time.ts";
import { conditionSentence } from "../../functions/_shared/model/summary.ts";

function sunsetLocal(date: string, lat: number, lon: number, tz: string): number {
  const s = sunsetUtc(date, lat, lon);
  assert.ok(s);
  return localClockHoursIn(tz, s);
}

const near = (actual: number, expected: number, minutes = 3) =>
  assert.ok(Math.abs(actual - expected) * 60 <= minutes, `got ${(actual).toFixed(3)}h, expected ${expected.toFixed(3)}h`);

// Reference sunsets (well-known almanac values, rounded to the minute).
test("sunset: New York City, summer solstice ≈ 8:31 PM EDT", () => {
  near(sunsetLocal("2026-06-21", 40.7128, -74.006, "America/New_York"), 20 + 31 / 60);
});

test("sunset: New York City, winter solstice ≈ 4:32 PM EST", () => {
  near(sunsetLocal("2026-12-21", 40.7128, -74.006, "America/New_York"), 16 + 32 / 60);
});

test("sunset: west of the date line in UTC (Los Angeles, summer ≈ 8:08 PM PDT)", () => {
  near(sunsetLocal("2026-06-21", 34.0522, -118.2437, "America/Los_Angeles"), 20 + 8 / 60);
});

test("summary templates merge repeated labels", () => {
  assert.equal(conditionSentence("tacky", "tacky", "tacky", false), "Tacky all night.");
  assert.equal(conditionSentence("heavy", "slick", "slick", false), "Heavy early, slick the rest of the night.");
  assert.equal(conditionSentence("heavy", "heavy", "tacky", false), "Heavy early and through the middle, tacky late.");
  assert.equal(
    conditionSentence("heavy", "tacky", "slick", true),
    "Heavy early, tacky through the middle, slick late, may come back a little after dark.",
  );
  assert.equal(
    conditionSentence("tacky", "slick", "black", false),
    "Tacky early, slick through the middle, black (rubbered up) late.",
  );
});
