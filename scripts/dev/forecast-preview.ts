// Live preview of the model for one track, without Supabase.
//   npm run preview                         → seed track (Eldora Speedway)
//   npm run preview -- 41.0 -93.5 "Name"    → any coordinates
//   npm run preview -- --json out.json      → also write the app payload
// Calls Open-Meteo's free API once (non-commercial development use).

import { writeFileSync } from "node:fs";
import { fetchOpenMeteo } from "../../supabase/functions/_shared/sources/openMeteo.ts";
import { buildForecast } from "../../supabase/functions/_shared/forecast/buildForecast.ts";

const args = process.argv.slice(2);
const jsonIdx = args.indexOf("--json");
const jsonOut = jsonIdx >= 0 ? args.splice(jsonIdx, 2)[1] : null;

// Seed track: Eldora Speedway, from OpenStreetMap (way 608397609), unverified.
const lat = args[0] ? Number(args[0]) : 40.3186573;
const lon = args[1] ? Number(args[1]) : -84.6338539;
const name = args[2] ?? "Eldora Speedway";

const { result } = await fetchOpenMeteo(lat, lon);
const built = buildForecast({
  track: {
    id: "00000000-0000-0000-0000-000000000001",
    name,
    city: args[0] ? null : "New Weston",
    state: args[0] ? null : "OH",
    lat,
    lon,
    status: "unverified",
    clayPct: null,
  },
  timezone: result.timezone,
  hourly: result.hourly,
  now: new Date(),
  forecastSource: "open_meteo",
  rainSource: "open_meteo",
  soilSource: null,
});

console.log(`${name} (${lat}, ${lon}) · ${result.timezone} · model ${built.payload.modelVersion}\n`);
for (const e of built.payload.evenings) {
  const rain = e.rain72h.days.map((d) => `${d.sameDay ? "today<6p" : d.weekday} ${(d.mm / 25.4).toFixed(2)}"`).join("  ");
  const labels = e.periods.map((p) => `${p.label ?? "—"}(${p.moisture.toFixed(2)})`).join(" → ");
  console.log(`${e.weekday} ${e.date}${e.isTonight ? " (tonight)" : ""}  sunset ${e.sunset}  [${e.confidence}]`);
  console.log(`   ${labels}`);
  console.log(`   ${e.summary}`);
  console.log(`   72h rain: ${rain}`);
  console.log(
    `   6–11 PM: ${e.hourly.map((h) => `${Math.round(h.tempC * 9 / 5 + 32)}°F/${h.precipProbPct ?? 0}%`).join(" ")}\n`,
  );
}
if (jsonOut) {
  writeFileSync(jsonOut, JSON.stringify(built.payload, null, 2));
  console.log(`Wrote ${jsonOut}`);
}
