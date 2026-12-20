// POST /functions/v1/refresh-forecasts   (called by pg_cron every 15 minutes)
//
// 1. Picks tracks that are due:
//      never computed → cache from a previous local day → hot (viewed in the
//      last 24 h, cache older than REFRESH_HOT_HOURS) → everything else older
//      than REFRESH_BASE_HOURS.
// 2. Fetches Open-Meteo in batches of 25 locations, computes and stores.
// 3. Looks up soil for a few tracks that don't have it yet.
// Stops early at the daily Open-Meteo budget or the time limit.
//
// Defaults suit Open-Meteo's free tier (< 10,000 calls/day). With a paid plan,
// set REFRESH_BASE_HOURS=3, HOT_TRACK_CAP=300, OPEN_METEO_DAILY_BUDGET=30000.

import { createClient } from "npm:@supabase/supabase-js@2";
import { fetchOpenMeteoMany } from "../_shared/sources/openMeteo.ts";
import { fetchTopsoilClay } from "../_shared/sources/ssurgo.ts";
import { computeAndStore, TRACK_COLUMNS, type TrackRow } from "../_shared/forecast/service.ts";

const env = (k: string, d: number) => Number(Deno.env.get(k) ?? d);
const BASE_HOURS = env("REFRESH_BASE_HOURS", 6);
const HOT_HOURS = env("REFRESH_HOT_HOURS", 1);
const HOT_CAP = env("HOT_TRACK_CAP", 100);
const DAILY_BUDGET = env("OPEN_METEO_DAILY_BUDGET", 9000);
const MAX_PER_RUN = env("REFRESH_MAX_PER_RUN", 200);
const SOIL_PER_RUN = env("SOIL_LOOKUPS_PER_RUN", 15);
const BATCH = 25;
const TIME_LIMIT_MS = 110_000;

const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const db = createClient(Deno.env.get("SUPABASE_URL")!, SERVICE_KEY, { auth: { persistSession: false } });

Deno.serve(async (req) => {
  // Only the scheduler may run this: it sends CRON_SECRET (stored in both the
  // function secrets and the database vault as 'cron_secret').
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const cronSecret = Deno.env.get("CRON_SECRET") ?? "";
  if (!token || cronSecret.length < 32 || token !== cronSecret) return new Response("Forbidden", { status: 403 });

  const started = Date.now();
  const report = { due: 0, refreshed: 0, failed: 0, soil: 0, budgetLeft: 0, stoppedBy: "done" };

  // ── Budget ────────────────────────────────────────────────────────────────
  const today = new Date().toISOString().slice(0, 10);
  const { data: usage } = await db.from("api_usage").select("calls").eq("day", today).eq("source", "open_meteo")
    .maybeSingle();
  let budgetLeft = DAILY_BUDGET - (usage?.calls ?? 0);

  // ── Due tracks ──────────────────────────────────────────────────────────
  const { data: due, error } = await db.rpc("tracks_due_for_refresh", {
    p_base_hours: BASE_HOURS,
    p_hot_hours: HOT_HOURS,
    p_hot_cap: HOT_CAP,
    p_limit: Math.max(0, Math.min(MAX_PER_RUN, budgetLeft)),
  });
  if (error) return Response.json({ error: error.message }, { status: 500 });
  const ids: string[] = (due ?? []).map((r: { id: string }) => r.id);
  report.due = ids.length;

  for (let i = 0; i < ids.length; i += BATCH) {
    if (Date.now() - started > TIME_LIMIT_MS) { report.stoppedBy = "time"; break; }
    if (budgetLeft <= 0) { report.stoppedBy = "budget"; break; }
    const batchIds = ids.slice(i, i + Math.min(BATCH, budgetLeft));
    const { data: tracks } = await db.from("tracks").select(TRACK_COLUMNS).in("id", batchIds);
    const list = (tracks ?? []) as TrackRow[];
    if (list.length === 0) continue;

    let weather;
    try {
      await db.rpc("bump_api_usage", { p_source: "open_meteo", p_calls: list.length });
      budgetLeft -= list.length;
      weather = await fetchOpenMeteoMany(list.map((t) => ({ lat: t.lat, lon: t.lon })), {
        apiKey: Deno.env.get("OPEN_METEO_API_KEY") || undefined,
      });
    } catch (err) {
      console.error("Open-Meteo batch failed", err);
      report.failed += list.length;
      await markErrors(list.map((t) => t.id), String(err));
      continue;
    }

    await Promise.all(list.map(async (track, j) => {
      try {
        // Raw snapshots only for the on-demand path; the batch would store too much.
        await computeAndStore(db, track, weather[j], { keepSnapshot: false });
        report.refreshed++;
      } catch (err) {
        report.failed++;
        console.error("compute failed", track.id, err);
        await markErrors([track.id], String(err));
      }
    }));
  }

  // ── Soil for tracks that don't have it yet ─────────────────────────────────────
  if (Date.now() - started < TIME_LIMIT_MS) {
    const { data: needSoil } = await db.from("tracks").select("id, lat, lon")
      .is("soil_fetched_at", null).is("merged_into", null).in("status", ["verified", "unverified", "pending"])
      .limit(SOIL_PER_RUN);
    for (const t of needSoil ?? []) {
      if (Date.now() - started > TIME_LIMIT_MS) break;
      try {
        const soil = await fetchTopsoilClay(t.lat, t.lon);
        await db.from("tracks").update({
          clay_pct: soil.clayPct,
          soil_source: soil.clayPct === null ? null : `ssurgo:mukey/${soil.mukey}`,
          soil_note: [soil.mapUnit, soil.note].filter(Boolean).join(" — ") || null,
          soil_fetched_at: new Date().toISOString(),
        }).eq("id", t.id);
        report.soil++;
      } catch (err) {
        console.error("soil lookup failed", t.id, err); // retried next run
      }
    }
  }

  report.budgetLeft = budgetLeft;
  console.log("refresh-forecasts", JSON.stringify(report));
  return Response.json(report);
});

async function markErrors(ids: string[], message: string) {
  await db.from("forecast_cache").update({ refresh_error: message.slice(0, 300) }).in("track_id", ids);
}
