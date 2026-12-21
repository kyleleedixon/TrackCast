// OpenStreetMap → TrackCast track candidates.
//
//   node scripts/osm/import.ts            → writes data/osm/*.json|csv and supabase/seed/osm_tracks.sql
//
// What it does, in order:
//   1. Overpass: every US raceway/track way tagged with a dirt-like surface,
//      plus named motorsport facility areas (to borrow a name for unnamed track lines).
//   2. Keeps closed, oval-shaped loops ⅛ mile – ~1¼ miles long; drops motocross,
//      karting, RC, ATV, drag and test tracks by tag and by name.
//   3. Names each loop from its own `name`, else from the named facility around it.
//      Never invents a name: unnamed loops go to data/osm/unnamed.csv for review.
//   4. Merges loops within 400 m (inner/outer ovals at one facility).
//   5. Looks up state and city with the US Census geocoder (public domain).
//      Outside town limits, uses the nearest town from the Census place list.
//
// Data © OpenStreetMap contributors, ODbL 1.0. Everything is imported as
// status 'unverified', source 'osm', source_ref 'osm:way/<id>'.
// Overpass fair use: a few large queries, run once; results are cached in data/osm/.

import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { loadPlaces, nearestTown } from "./nearestTown.ts";

// Public Overpass instances, tried in turn (the main one is often overloaded).
const OVERPASS_SERVERS = [
  "https://overpass-api.de/api/interpreter",
  "https://overpass.private.coffee/api/interpreter",
  "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
];
const UA = "TrackCast-import/0.1 (one-time track list import)";
const OUT = "data/osm";
const SURFACES = "dirt|clay|ground|earth|unpaved|compacted|soil";

const EXCLUDE_SPORT = /motocross|karting|rc_car|model|bmx|atv|cycling|horse|running|athletics|equestrian|drag|motorcycle|go.?kart/i;
const EXCLUDE_NAME =
  /\b(mx|moto ?cross|motocross|atv|utv|kart|karting|go.?kart|rc|r\/c|bmx|\d+ ?cc|pit ?bike|enduro|mud|drag|dragway|drag strip|proving ground|test track|horse|harness|trotting|equestrian|rodeo|bike|youth|mini|quad|offroad|off-road|tractor|truck pull|skid ?pad|rallycross|autocross)\b/i;

interface OsmEl {
  type: string;
  id: number;
  tags?: Record<string, string>;
  center?: { lat: number; lon: number };
  bounds?: { minlat: number; minlon: number; maxlat: number; maxlon: number };
  geometry?: { lat: number; lon: number }[];
  nodes?: number[];
}

async function overpassFetch(query: string): Promise<string> {
  let lastError = "";
  for (let attempt = 0; attempt < OVERPASS_SERVERS.length * 2; attempt++) {
    const server = OVERPASS_SERVERS[attempt % OVERPASS_SERVERS.length];
    try {
      const res = await fetch(server, {
        method: "POST",
        headers: { "User-Agent": UA, "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ data: query }),
        signal: AbortSignal.timeout(330_000),
      });
      const text = await res.text();
      if (res.ok && text.trimStart().startsWith("{")) return text;
      lastError = `${server} → HTTP ${res.status}`;
    } catch (err) {
      lastError = `${server} → ${(err as Error).message}`;
    }
    console.warn(`   ${lastError}; trying next server`);
    await new Promise((r) => setTimeout(r, 10_000));
  }
  throw new Error(`Overpass failed: ${lastError}`);
}

async function overpass(query: string, cacheFile: string): Promise<OsmEl[]> {
  const path = `${OUT}/${cacheFile}`;
  if (existsSync(path)) return JSON.parse(readFileSync(path, "utf8")).elements;
  const text = await overpassFetch(query);
  writeFileSync(path, text);
  return JSON.parse(text).elements;
}

// ── geometry helpers ─────────────────────────────────────────────────────────
const R = 6_371_000;
const rad = (d: number) => (d * Math.PI) / 180;
function dist(a: { lat: number; lon: number }, b: { lat: number; lon: number }): number {
  const dLat = rad(b.lat - a.lat);
  const dLon = rad(b.lon - a.lon);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(h));
}
function loopStats(g: { lat: number; lon: number }[]) {
  let perimeter = 0;
  for (let i = 1; i < g.length; i++) perimeter += dist(g[i - 1], g[i]);
  // Shoelace area in a local metric projection.
  const lat0 = g[0].lat;
  const pts = g.map((p) => ({ x: rad(p.lon) * R * Math.cos(rad(lat0)), y: rad(p.lat) * R }));
  let area = 0;
  for (let i = 1; i < pts.length; i++) area += pts[i - 1].x * pts[i].y - pts[i].x * pts[i - 1].y;
  area = Math.abs(area) / 2;
  // 4πA/P²: 1 for a circle, ≈ 0.6–0.9 for a stadium oval, low for twisty courses.
  const compactness = perimeter > 0 ? (4 * Math.PI * area) / (perimeter * perimeter) : 0;
  const lat = g.reduce((s, p) => s + p.lat, 0) / g.length;
  const lon = g.reduce((s, p) => s + p.lon, 0) / g.length;
  return { perimeter, area, compactness, lat, lon };
}

// ── main ─────────────────────────────────────────────────────────────────────
mkdirSync(OUT, { recursive: true });
mkdirSync("supabase/seed", { recursive: true });

console.log("1/5 Fetching dirt raceways…");
const ways = await overpass(
  `[out:json][timeout:300];
area["ISO3166-1"="US"][admin_level=2]->.us;
(
  way["highway"="raceway"]["surface"~"^(${SURFACES})$"](area.us);
  way["leisure"="track"]["surface"~"^(${SURFACES})$"]["sport"~"motor|speedway|stock_car|auto"](area.us);
);
out tags geom;`,
  "raceways.json",
);

console.log("2/5 Fetching named motorsport facilities (optional)…");
const facilities = process.env.SKIP_FACILITIES ? [] as OsmEl[] : await overpass(
  `[out:json][timeout:300];
area["ISO3166-1"="US"][admin_level=2]->.us;
(
  wr["leisure"~"^(sports_centre|stadium|track)$"]["sport"~"motor|speedway|stock_car|auto"]["name"](area.us);
  wr["landuse"="raceway"]["name"](area.us);
  wr["leisure"="fairground"]["name"](area.us);
  wr["landuse"="fairground"]["name"](area.us);
);
out tags bb;`,
  "facilities.json",
).catch((err) => {
  console.warn(`   Skipped: ${(err as Error).message}. Unnamed loops go to the review file; rerun later to name them.`);
  return [] as OsmEl[];
});

interface Candidate {
  osmId: number;
  name: string | null;
  nameFrom: "way" | "facility" | null;
  lat: number;
  lon: number;
  perimeterM: number;
  compactness: number;
  surface: string;
  sport: string | null;
  members: number[];
  state?: string;
  city?: string;
  county?: string;
}

const rejected: Record<string, number> = {};
const reject = (why: string) => (rejected[why] = (rejected[why] ?? 0) + 1);

const loops: Candidate[] = [];
for (const w of ways) {
  const t = w.tags ?? {};
  const g = w.geometry ?? [];
  if (t.sport && EXCLUDE_SPORT.test(t.sport) && !/motor|speedway|stock/i.test(t.sport)) { reject("sport tag"); continue; }
  if (t.name && EXCLUDE_NAME.test(t.name)) { reject("name looks like MX/kart/etc."); continue; }
  if (t.access === "private" || t.motocross) { reject("private / motocross tag"); continue; }
  if (g.length < 8) { reject("too few points"); continue; }
  const closed = dist(g[0], g[g.length - 1]) < 15;
  if (!closed) { reject("not a closed loop"); continue; }
  const s = loopStats(g);
  if (s.perimeter < 180 || s.perimeter > 2200) { reject("length outside ⅛–1¼ mile"); continue; }
  if (s.compactness < 0.45) { reject("not oval-shaped"); continue; }
  loops.push({
    osmId: w.id,
    name: t.name ?? null,
    nameFrom: t.name ? "way" : null,
    lat: s.lat,
    lon: s.lon,
    perimeterM: Math.round(s.perimeter),
    compactness: Math.round(s.compactness * 100) / 100,
    surface: t.surface,
    sport: t.sport ?? null,
    members: [w.id],
  });
}
console.log(`   ${ways.length} raceways → ${loops.length} oval loops`);

console.log("3/5 Naming from facilities and merging duplicates…");
for (const c of loops) {
  if (c.name) continue;
  let best: { name: string; size: number } | null = null;
  for (const f of facilities) {
    const b = f.bounds;
    const name = f.tags?.name;
    if (!b || !name || EXCLUDE_NAME.test(name)) continue;
    if (c.lat >= b.minlat && c.lat <= b.maxlat && c.lon >= b.minlon && c.lon <= b.maxlon) {
      const size = (b.maxlat - b.minlat) * (b.maxlon - b.minlon);
      if (!best || size < best.size) best = { name, size }; // smallest enclosing facility
    }
  }
  if (best) {
    c.name = best.name;
    c.nameFrom = "facility";
  }
}

// Merge loops within 400 m: keep the longest, prefer a way-level name.
loops.sort((a, b) => b.perimeterM - a.perimeterM);
const merged: Candidate[] = [];
for (const c of loops) {
  const host = merged.find((m) => dist(m, c) < 400);
  if (host) {
    host.members.push(c.osmId);
    if (!host.name && c.name) { host.name = c.name; host.nameFrom = c.nameFrom; }
    else if (host.nameFrom === "facility" && c.nameFrom === "way") { host.name = c.name; host.nameFrom = "way"; }
  } else merged.push(c);
}
// Hand corrections (typos in OSM), keyed by way id. See scripts/osm/corrections.json.
const corrections: Record<string, { name?: string }> = JSON.parse(readFileSync("scripts/osm/corrections.json", "utf8"));
for (const c of merged) {
  const fix = corrections[String(c.osmId)];
  if (fix?.name) c.name = fix.name;
}
const named = merged.filter((c) => c.name);
const unnamed = merged.filter((c) => !c.name);
console.log(`   ${merged.length} facilities after merging: ${named.length} named, ${unnamed.length} unnamed`);

console.log("4/5 Looking up state and city (US Census geocoder)…");
// Census Bureau geocoder: public domain, no key. One call per facility, cached.
const adminCache = `${OUT}/admin.json`;
const admin: Record<string, { state?: string; city?: string; county?: string }> = existsSync(adminCache)
  ? JSON.parse(readFileSync(adminCache, "utf8"))
  : {};
const todo = merged.filter((c) => !admin[c.osmId]?.state);
let done = 0;
for (const c of todo) {
  const url = "https://geocoding.geo.census.gov/geocoder/geographies/coordinates?" + new URLSearchParams({
    x: c.lon.toFixed(6), y: c.lat.toFixed(6),
    benchmark: "Public_AR_Current", vintage: "Current_Current", format: "json",
    layers: "States,Counties,Incorporated Places,Census Designated Places",
  });
  try {
    const res = await fetch(url, { headers: { "User-Agent": UA }, signal: AbortSignal.timeout(30_000) });
    const geo = (await res.json())?.result?.geographies ?? {};
    const first = (k: string) => geo[k]?.[0];
    const state = first("States")?.STUSAB;
    // Consolidated cities come back as "Indianapolis city (balance)".
    const rawPlace: string | undefined = first("Incorporated Places")?.BASENAME ?? first("Census Designated Places")?.BASENAME;
    const place = rawPlace?.replace(/(\s+(city|town|village|borough))?\s*\(balance\)$/i, "");
    const county = first("Counties")?.BASENAME;
    // Outside a town, the county is more recognizable than a township name.
    admin[c.osmId] = { state, city: place ?? (county ? `${county} County` : undefined), county };
  } catch (err) {
    console.warn(`   geocode failed for way ${c.osmId}: ${(err as Error).message}`);
  }
  if (++done % 25 === 0) {
    writeFileSync(adminCache, JSON.stringify(admin));
    process.stdout.write(`   ${done}/${todo.length}\r`);
  }
  await new Promise((r) => setTimeout(r, 250));
}
writeFileSync(adminCache, JSON.stringify(admin));
const places = loadPlaces();
let nearTown = 0;
for (const c of merged) {
  const a = admin[c.osmId] ?? {};
  let city = a.city?.replace(/(\s+(city|town|village|borough))?\s*\(balance\)$/i, "");
  // Not inside a town: name it after the nearest one (racers know tracks by town, not county).
  if (a.state && (!city || / County$/.test(city))) {
    const town = nearestTown(places, a.state, c.lat, c.lon);
    if (town) {
      city = town.name;
      nearTown++;
    }
  }
  Object.assign(c, a, { city });
}
console.log(`   ${nearTown} tracks outside town limits named after the nearest town`);
console.log();

console.log("5/5 Writing outputs…");
const csvEsc = (v: unknown) => {
  const s = v === null || v === undefined ? "" : String(v);
  return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
};
const header = ["name", "city", "state", "lat", "lon", "source_ref", "name_from", "perimeter_m", "surface", "osm_members"];
const row = (c: Candidate) =>
  [c.name, c.city, c.state, c.lat.toFixed(6), c.lon.toFixed(6), `osm:way/${c.osmId}`, c.nameFrom, c.perimeterM, c.surface, c.members.join(" ")]
    .map(csvEsc).join(",");
writeFileSync(`${OUT}/tracks.csv`, [header.join(","), ...named.map(row)].join("\n") + "\n");
writeFileSync(`${OUT}/unnamed.csv`, [header.join(","), ...unnamed.map(row)].join("\n") + "\n");

const sqlStr = (v: string | null | undefined) => (v ? `'${v.replace(/'/g, "''")}'` : "null");
const usNamed = named.filter((c) => c.state && /^[A-Z]{2}$/.test(c.state));
const sql = [
  "-- Generated by scripts/osm/import.ts. Do not edit by hand; rerun the script.",
  "-- Track locations © OpenStreetMap contributors, ODbL 1.0 (https://www.openstreetmap.org/copyright).",
  `-- ${usNamed.length} named dirt ovals, all 'unverified'. Re-running updates OSM fields`,
  "-- only on tracks an admin hasn't verified, closed or merged.",
  "insert into public.tracks (name, city, state, lat, lon, status, source, source_ref, surface_notes) values",
  usNamed.map((c) =>
    `  (${sqlStr(c.name)}, ${sqlStr(c.city)}, ${sqlStr(c.state)}, ${c.lat.toFixed(6)}, ${c.lon.toFixed(6)}, 'unverified', 'osm', 'osm:way/${c.osmId}', ${sqlStr(`OSM surface: ${c.surface}; loop ≈ ${(c.perimeterM / 1609.34).toFixed(2)} mi`)})`
  ).join(",\n"),
  "on conflict (source_ref) where source_ref is not null do update set",
  "  name = excluded.name, city = excluded.city, state = excluded.state,",
  "  lat = excluded.lat, lon = excluded.lon, surface_notes = excluded.surface_notes",
  "  where public.tracks.status = 'unverified' and public.tracks.merged_into is null;",
  "",
].join("\n");
writeFileSync("supabase/seed/osm_tracks.sql", sql);

// Unnamed ovals go to the admin's Pending queue under a placeholder name (never
// shown in the app). An admin names them from satellite view, or a racer's
// suggestion at the same spot names them.
const usUnnamed = unnamed.filter((c) => c.state && /^[A-Z]{2}$/.test(c.state));
writeFileSync("supabase/seed/osm_unnamed_pending.sql", [
  "-- Generated by scripts/osm/import.ts. Unnamed OSM dirt ovals, status 'pending' (hidden from the app).",
  "-- Track locations © OpenStreetMap contributors, ODbL 1.0. Re-running never overwrites a track already named or reviewed.",
  "insert into public.tracks (name, city, state, lat, lon, status, source, source_ref, surface_notes) values",
  usUnnamed.map((c) =>
    `  ('[Unnamed OSM oval]', ${sqlStr(c.city)}, ${sqlStr(c.state)}, ${c.lat.toFixed(6)}, ${c.lon.toFixed(6)}, 'pending', 'osm', 'osm:way/${c.osmId}', ${sqlStr(`OSM surface: ${c.surface}; loop ≈ ${(c.perimeterM / 1609.34).toFixed(2)} mi`)})`
  ).join(",\n"),
  "on conflict (source_ref) where source_ref is not null do nothing;",
  "",
].join("\n"));

const byState: Record<string, number> = {};
for (const c of usNamed) byState[c.state!] = (byState[c.state!] ?? 0) + 1;
console.log(`\nRejected: ${JSON.stringify(rejected)}`);
console.log(`Named tracks: ${usNamed.length} (no state: ${named.length - usNamed.length}); unnamed for review: ${unnamed.length}`);
console.log(`By state: ${Object.entries(byState).sort((a, b) => b[1] - a[1]).map(([s, n]) => `${s} ${n}`).join(", ")}`);
console.log(`Wrote ${OUT}/tracks.csv, ${OUT}/unnamed.csv, supabase/seed/osm_tracks.sql, supabase/seed/osm_unnamed_pending.sql (${usUnnamed.length})`);
