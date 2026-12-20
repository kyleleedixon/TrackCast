// USDA NRCS Soil Data Access (SSURGO): topsoil clay % at a point.
// Public US-government service, no key. Called once per track; the result is
// cached on the track row. Docs: https://sdmdataaccess.sc.egov.usda.gov/
//
// Method: the map unit under the point → its dominant component (largest
// comppct_r) → clay % of that component's top horizon (starting above 15 cm).
// Caveat: this is the native soil, not the hauled-in racing clay.

const SDA_URL = "https://sdmdataaccess.sc.egov.usda.gov/tabular/post.rest";

export interface SoilResult {
  clayPct: number | null;
  mukey: string | null;
  mapUnit: string | null;
  component: string | null;
  componentPct: number | null;
  horizonCm: string | null;
  /** Why clay is null, e.g. urban land or water with no horizon data. */
  note: string | null;
}

/** WKT for the point itself, or a square about `radiusM` around it. */
function wktAround(lat: number, lon: number, radiusM = 0): string {
  if (!Number.isFinite(lat) || !Number.isFinite(lon)) throw new Error("bad coordinates");
  if (radiusM === 0) return `POINT(${lon.toFixed(6)} ${lat.toFixed(6)})`;
  const dLat = radiusM / 111_320;
  const dLon = radiusM / (111_320 * Math.cos((lat * Math.PI) / 180));
  const [s, n, w, e] = [lat - dLat, lat + dLat, lon - dLon, lon + dLon].map((v) => v.toFixed(6));
  return `POLYGON((${w} ${s}, ${e} ${s}, ${e} ${n}, ${w} ${n}, ${w} ${s}))`;
}

export function soilQuery(lat: number, lon: number, radiusM = 0): string {
  const wkt = wktAround(lat, lon, radiusM);
  // Around the point, skip components with no clay data (fill, urban land, water).
  const requireClay = radiusM > 0 ? "AND ch.claytotal_r IS NOT NULL" : "";
  return `
SELECT TOP 1 mu.mukey, mu.muname, co.compname, co.comppct_r, ch.hzdept_r, ch.hzdepb_r, ch.claytotal_r
FROM mapunit mu
JOIN component co ON co.mukey = mu.mukey
LEFT JOIN chorizon ch ON ch.cokey = co.cokey AND ch.hzdept_r < 15 AND ch.claytotal_r IS NOT NULL
WHERE mu.mukey IN (SELECT * FROM SDA_Get_Mukey_from_intersection_with_WktWgs84('${wkt}')) ${requireClay}
ORDER BY co.comppct_r DESC, CASE WHEN ch.claytotal_r IS NULL THEN 1 ELSE 0 END, ch.hzdept_r ASC`;
}

type Opts = { fetchImpl?: typeof fetch; timeoutMs?: number };

/**
 * Clay % at the track point. Tracks often sit on mapped fill ("Udorthents",
 * "Urban land") with no clay data; then the dominant native soil within
 * ~500 m is used instead, and `note` says so.
 */
export async function fetchTopsoilClay(lat: number, lon: number, opts: Opts = {}): Promise<SoilResult> {
  const atPoint = await querySoil(lat, lon, 0, opts);
  if (atPoint.clayPct !== null) return atPoint;
  const around = await querySoil(lat, lon, 500, opts);
  if (around.clayPct !== null) {
    return {
      ...around,
      note: `Track sits on ${atPoint.mapUnit ?? "unmapped ground"}; using the main native soil within 500 m`,
    };
  }
  return atPoint;
}

async function querySoil(lat: number, lon: number, radiusM: number, opts: Opts): Promise<SoilResult> {
  const f = opts.fetchImpl ?? fetch;
  const res = await f(SDA_URL, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ query: soilQuery(lat, lon, radiusM), format: "JSON+COLUMNNAME" }),
    signal: AbortSignal.timeout(opts.timeoutMs ?? 30_000),
  });
  if (!res.ok) throw new Error(`Soil Data Access HTTP ${res.status}`);
  const text = await res.text();
  // SDA returns an empty body (or {}) when nothing intersects, e.g. outside survey areas.
  if (!text.trim() || text.trim() === "{}") {
    return { clayPct: null, mukey: null, mapUnit: null, component: null, componentPct: null, horizonCm: null, note: "No soil survey at this point" };
  }
  const table: string[][] = JSON.parse(text).Table ?? [];
  if (table.length < 2) {
    return { clayPct: null, mukey: null, mapUnit: null, component: null, componentPct: null, horizonCm: null, note: "No soil survey at this point" };
  }
  const [cols, row] = table;
  const get = (name: string) => row[cols.indexOf(name)] ?? null;
  const clay = get("claytotal_r");
  const top = get("hzdept_r");
  const bottom = get("hzdepb_r");
  return {
    clayPct: clay === null || clay === "" ? null : Number(clay),
    mukey: get("mukey"),
    mapUnit: get("muname"),
    component: get("compname"),
    componentPct: get("comppct_r") === null ? null : Number(get("comppct_r")),
    horizonCm: top !== null && bottom !== null ? `${top}–${bottom}` : null,
    note: clay === null || clay === "" ? `No clay data for ${get("compname") ?? "this map unit"}` : null,
  };
}
