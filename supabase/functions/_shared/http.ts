// Shared bits for the app-facing Edge Functions: CORS, JSON replies, the
// service-role client, the anonymous user check and the daily limit.

import { createClient } from "npm:@supabase/supabase-js@2";

export const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

export const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The calling user's id, from their Supabase access token; null if missing or invalid. */
export async function userFrom(req: Request): Promise<string | null> {
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return null;
  const { data, error } = await db.auth.getUser(token);
  return error || !data?.user ? null : data.user.id;
}

/** Suggestions plus flags by this user in the last 24 hours. */
export async function submissionsToday(userId: string): Promise<number> {
  const since = new Date(Date.now() - 24 * 3600_000).toISOString();
  const [a, b] = await Promise.all([
    db.from("track_submissions").select("id", { count: "exact", head: true }).eq("user_id", userId).gt("created_at", since),
    db.from("track_flags").select("id", { count: "exact", head: true }).eq("user_id", userId).gt("created_at", since),
  ]);
  return (a.count ?? 0) + (b.count ?? 0);
}

export const DAILY_LIMIT = 10;

export function cleanText(v: unknown, max: number): string {
  return String(v ?? "").replace(/[\u0000-\u001f\u007f]/g, " ").replace(/\s+/g, " ").trim().slice(0, max);
}
