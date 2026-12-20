// Payload builder tests against a real Open-Meteo response (Eldora Speedway,
// fetched 2026-12-19; weather data by Open-Meteo.com, CC BY 4.0).

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { parseOpenMeteo } from "../../functions/_shared/sources/openMeteo.ts";
import { buildForecast } from "../../functions/_shared/forecast/buildForecast.ts";

const raw = JSON.parse(
  readFileSync(new URL("./fixtures/open-meteo-eldora-2026-12-19.json", import.meta.url), "utf8"),
);
const om = parseOpenMeteo(raw);
const built = buildForecast({
  track: {
    id: "00000000-0000-0000-0000-000000000001", name: "Eldora Speedway", city: "New Weston", state: "OH",
    lat: 40.3186573, lon: -84.6338539, status: "unverified", clayPct: 22.5,
  },
  timezone: om.timezone,
  hourly: om.hourly,
  now: new Date("2026-12-19T20:00:00Z"), // 3 PM in Ohio
  forecastSource: "open_meteo",
  rainSource: "open_meteo",
  soilSource: "ssurgo:mukey/168498",
});

test("parses all 240 hours in local time", () => {
  assert.equal(om.timezone, "America/New_York");
  assert.equal(om.hourly.length, 240);
  assert.equal(om.hourly[0].time, "2026-12-16T00:00");
});

test("seven evenings starting tonight, in date order", () => {
  const e = built.payload.evenings;
  assert.equal(e.length, 7);
  assert.deepEqual(e.map((x) => x.date), [
    "2026-12-19", "2026-12-20", "2026-12-21", "2026-12-22", "2026-12-23", "2026-12-24", "2026-12-25",
  ]);
  assert.equal(e[0].isTonight, true);
  assert.equal(e[0].weekday, "Sat");
  assert.ok(e.slice(1).every((x) => !x.isTonight));
});

test("each evening has 72 hours of rain, day buckets and a 6–11 PM strip", () => {
  for (const e of built.payload.evenings) {
    assert.equal(e.rain72h.hourly.length, 72);
    assert.equal(e.rain72h.hourly.at(-1)!.time, `${e.date}T17:00`);
    const bucketSum = e.rain72h.days.reduce((a, d) => a + d.mm, 0);
    assert.ok(Math.abs(bucketSum - e.rain72h.totalMm) < 0.05);
    assert.equal(e.rain72h.days.at(-1)!.sameDay, true);
    assert.deepEqual(e.hourly.map((h) => h.time.slice(11)), ["18:00", "19:00", "20:00", "21:00", "22:00", "23:00"]);
  }
});

test("sunset in mid-December western Ohio is about 5:15 PM", () => {
  const [h, m] = built.payload.evenings[0].sunset.split(":").map(Number);
  assert.ok(Math.abs(h * 60 + m - (17 * 60 + 15)) <= 5, built.payload.evenings[0].sunset);
});

test("one prediction row per evening, matching the payload", () => {
  assert.equal(built.predictionRows.length, 7);
  built.predictionRows.forEach((row, i) => {
    const e = built.payload.evenings[i];
    assert.equal(row.evening_date, e.date);
    assert.equal(row.lead_days, i);
    assert.equal(row.rain_risk, e.rainRisk);
    assert.equal(row.middle, e.periods[1].label);
  });
});

test("rain-risk evenings carry no labels; others carry all three", () => {
  for (const e of built.payload.evenings) {
    if (e.rainRisk) assert.ok(e.periods.every((p) => p.label === null));
    else assert.ok(e.periods.every((p) => p.label !== null));
  }
});
