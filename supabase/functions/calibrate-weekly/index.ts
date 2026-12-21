// POST /functions/v1/calibrate-weekly   (scheduler only: Bearer CRON_SECRET)
//
// Learns from racers' reports. For every track, state, soil class and the whole
// country it takes the reports it hasn't learned from yet (last 8 weeks), and
// when there are enough, nudges the moisture offset and drying multiplier, and
// for tracks the rubber tendency. Every change is written to calibration_log.
// Rules and limits: model/calibration.ts and config.ts → calibration.
//
// POST body { "dry_run": true } computes and returns the changes without saving.

import { createClient } from "npm:@supabase/supabase-js@2";
import { MODEL_CONFIG } from "../_shared/model/config.ts";
import {
  dedupe, dropOutliers, type MoistureCalibration, type Observation, rubberObservations, soilClass,
  updateMoisture, updateRubberTendency,
} from "../_shared/model/calibration.ts";

const K = MODEL_CONFIG.calibration;
const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

interface CalRow {
  scope: string;
  scope_key: string;
  drying_mult: number;
  moisture_offset: number;
  rubber_tendency: number;
  n_reports: number;
  trained_through: string | null;
  rubber_trained_through: string | null;
}

Deno.serve(async (req) => {
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const cronSecret = Deno.env.get("CRON_SECRET") ?? "";
  if (!token || cronSecret.length < 32 || token !== cronSecret) return new Response("Forbidden", { status: 403 });
  // deno-lint-ignore no-explicit-any
  const body: any = await req.json().catch(() => ({}));
  const dryRun = body?.dry_run === true;

  // 1. Observations from the window.
  const since = new Date(Date.now() - K.windowWeeks * 7 * 24 * 3600_000).toISOString();
  // deno-lint-ignore no-explicit-any
  const rows: any[] = [];
  for (let from = 0; ; from += 1000) {
    const { data, error } = await db.from("calibration_observations").select("*").gte("created_at", since).range(from, from + 999);
    if (error) return Response.json({ error: error.message }, { status: 500 });
    rows.push(...(data ?? []));
    if (!data || data.length < 1000 || rows.length >= 100_000) break;
  }
  const all: Observation[] = rows.map((r) => ({
    trackId: r.track_id, state: r.state, clayPct: r.clay_pct, night: r.night, userId: r.user_id,
    period: r.period, reported: r.reported, verdict: r.verdict, predicted: r.predicted,
    predictedRubberRisk: r.predicted_rubber_risk, dryingMm: r.drying_mm, weight: Number(r.weight),
    source: r.source, onSite: r.on_site, createdAt: new Date(r.created_at).toISOString(),
  }));
  const deduped = dedupe(all);
  const { kept, dropped } = dropOutliers(deduped);

  // 2. Current calibration rows.
  const { data: calData } = await db.from("calibration").select("*");
  const cal = new Map<string, CalRow>((calData ?? []).map((r: CalRow) => [`${r.scope}|${r.scope_key}`, r]));
  const neutral: MoistureCalibration = { dryingMult: 1, moistureOffset: 0 };
  const values = (r?: CalRow): MoistureCalibration | null => (r ? { dryingMult: r.drying_mult, moistureOffset: r.moisture_offset } : null);

  // 3. Group by scope.
  type Scope = { scope: string; key: string; min: number; obs: Observation[]; fallback: () => MoistureCalibration };
  const scopes = new Map<string, Scope>();
  const add = (scope: string, key: string, min: number, o: Observation, fallback: () => MoistureCalibration) => {
    const id = `${scope}|${key}`;
    if (!scopes.has(id)) scopes.set(id, { scope, key, min, obs: [], fallback });
    scopes.get(id)!.obs.push(o);
  };
  for (const o of kept) {
    const soil = soilClass(o.clayPct);
    const regional = () =>
      values(cal.get(`state|${o.state}`)) ?? values(cal.get(`soil_class|${soil}`)) ?? values(cal.get("global|all")) ?? neutral;
    add("track", o.trackId, K.minReports, o, regional);
    if (o.state) add("state", o.state, K.minReportsRegional, o, () => values(cal.get("global|all")) ?? neutral);
    add("soil_class", soil, K.minReportsRegional, o, () => values(cal.get("global|all")) ?? neutral);
    add("global", "all", K.minReportsRegional, o, () => neutral);
  }

  // 4. Update each scope from the reports it hasn't learned from yet.
  const changes: unknown[] = [];
  const logs: Record<string, unknown>[] = [];
  const upserts: Record<string, unknown>[] = [];
  const latest = (xs: Observation[]) => xs.reduce((m, o) => (o.createdAt > m ? o.createdAt : m), "");

  for (const s of scopes.values()) {
    const row = cal.get(`${s.scope}|${s.key}`);
    const current = values(row) ?? s.fallback();
    const patch: Record<string, unknown> = {};

    const pending = s.obs.filter((o) => !row?.trained_through || o.createdAt > row.trained_through);
    const m = updateMoisture(current, pending, s.min);
    if (m.weightedReports >= s.min) {
      Object.assign(patch, {
        drying_mult: m.after.dryingMult, moisture_offset: m.after.moistureOffset,
        n_reports: Math.round((row?.n_reports ?? 0) + m.weightedReports), trained_through: latest(pending),
      });
      logs.push({ scope: s.scope, scope_key: s.key, before: m.before, after: m.after,
        n_reports: m.weightedReports, mean_error: m.meanError, reason: (m.changed ? "" : "No change: ") + m.reason });
    }

    if (s.scope === "track") {
      const pendingRubber = s.obs.filter((o) => !row?.rubber_trained_through || o.createdAt > row.rubber_trained_through);
      const r = updateRubberTendency(row?.rubber_tendency ?? 0, rubberObservations(pendingRubber));
      if (r.weightedReports >= K.minReports) {
        Object.assign(patch, { rubber_tendency: r.after, rubber_trained_through: latest(pendingRubber) });
        logs.push({ scope: s.scope, scope_key: s.key, before: { rubberTendency: r.before }, after: { rubberTendency: r.after },
          n_reports: r.weightedReports, mean_error: r.meanError, reason: (r.changed ? "Rubber: " : "Rubber, no change: ") + r.reason });
      }
    }

    if (Object.keys(patch).length > 0) {
      // A new row starts from the values the track was already using, so nothing jumps.
      upserts.push({
        scope: s.scope, scope_key: s.key,
        drying_mult: current.dryingMult, moisture_offset: current.moistureOffset,
        rubber_tendency: row?.rubber_tendency ?? 0, n_reports: row?.n_reports ?? 0,
        trained_through: row?.trained_through ?? null, rubber_trained_through: row?.rubber_trained_through ?? null,
        ...patch, updated_at: new Date().toISOString(),
      });
      changes.push({ scope: s.scope, key: s.key, ...patch });
    }
  }

  if (!dryRun && upserts.length > 0) {
    const { error } = await db.from("calibration").upsert(upserts, { onConflict: "scope,scope_key" });
    if (error) return Response.json({ error: error.message }, { status: 500 });
    await db.from("calibration_log").insert(logs);
  }
  return Response.json({
    dryRun, observations: all.length, afterDedupe: deduped.length, outliersDropped: dropped,
    scopes: scopes.size, updated: upserts.length, changes,
  });
});
