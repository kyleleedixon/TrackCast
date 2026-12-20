// Nearest US town for a point, from the Census Bureau's Gazetteer place file
// (public domain): every incorporated place and Census Designated Place with
// its internal point. Used when a track sits outside town limits, so it reads
// "Rossburg, OH" instead of "Darke County, OH".

import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, readdirSync } from "node:fs";

const DIR = "data/census";
const URL = "https://www2.census.gov/geo/docs/maps-data/data/gazetteer/2025_Gazetteer/2025_Gaz_place_national.zip";

export interface Place {
  state: string;
  name: string;
  lat: number;
  lon: number;
  incorporated: boolean;
}

// "Abbeville city" → "Abbeville"; "Indianapolis city (balance)" → "Indianapolis".
const SUFFIX =
  /\s+(city and borough|consolidated government|unified government|metropolitan government|metro government|urban county|municipality|borough|city|town|township|village|CDP|comunidad|zona urbana)(\s*\(balance\))?$/i;

export function placeName(raw: string): string {
  return raw.replace(SUFFIX, "").replace(/\s*\(balance\)$/i, "").trim();
}

export function loadPlaces(): Place[] {
  mkdirSync(DIR, { recursive: true });
  let file = readdirSync(DIR).find((f) => /_Gaz_place_national\.txt$/.test(f));
  if (!file) {
    console.log("   downloading Census place list…");
    execFileSync("curl", ["-sfL", "-o", `${DIR}/places.zip`, URL]);
    execFileSync("unzip", ["-o", "-q", `${DIR}/places.zip`, "-d", DIR]);
    file = readdirSync(DIR).find((f) => /_Gaz_place_national\.txt$/.test(f));
  }
  if (!file || !existsSync(`${DIR}/${file}`)) throw new Error("Census place list not found");
  const lines = readFileSync(`${DIR}/${file}`, "utf8").trim().split(/\r?\n/);
  const head = lines[0].split("|").map((h) => h.trim());
  const col = (n: string) => head.indexOf(n);
  const [iS, iN, iF, iLat, iLon] = [col("USPS"), col("NAME"), col("FUNCSTAT"), col("INTPTLAT"), col("INTPTLONG")];
  return lines.slice(1).map((l) => {
    const f = l.split("|");
    return {
      state: f[iS].trim(),
      name: placeName(f[iN].trim()),
      lat: Number(f[iLat]),
      lon: Number(f[iLon]),
      incorporated: f[iF].trim() === "A",
    };
  }).filter((p) => p.name && Number.isFinite(p.lat) && Number.isFinite(p.lon));
}

function miles(aLat: number, aLon: number, bLat: number, bLon: number): number {
  const r = Math.PI / 180;
  const dLat = (bLat - aLat) * r;
  const dLon = (bLon - aLon) * r;
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(aLat * r) * Math.cos(bLat * r) * Math.sin(dLon / 2) ** 2;
  return 3958.8 * 2 * Math.asin(Math.sqrt(h));
}

/**
 * Nearest place in the same state within `maxMiles`. Unincorporated CDPs count
 * as 2 miles farther, so a real town wins over a tiny census place next to it.
 */
export function nearestTown(places: Place[], state: string, lat: number, lon: number, maxMiles = 20): { name: string; miles: number } | null {
  let best: { name: string; miles: number; score: number } | null = null;
  for (const p of places) {
    if (p.state !== state || Math.abs(p.lat - lat) > 0.5 || Math.abs(p.lon - lon) > 0.7) continue;
    const d = miles(lat, lon, p.lat, p.lon);
    const score = d + (p.incorporated ? 0 : 2);
    if (d <= maxMiles && (!best || score < best.score)) best = { name: p.name, miles: d, score };
  }
  return best ? { name: best.name, miles: Math.round(best.miles * 10) / 10 } : null;
}
