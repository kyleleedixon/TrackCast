// Sign in with Apple, keeping what you did anonymously.
// The app signs in with Apple (getting a new session), then calls this with
//   Authorization: Bearer <Apple session token>
//   body: { "anonymous_token": "<the old anonymous session token>" }
// Everything the anonymous user sent moves to the Apple account and the
// anonymous user is deleted. Both tokens are checked here; nothing is trusted
// from the body except a token that must itself be valid.

import { cors, db, json } from "../_shared/http.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST only" }, 405);

  const appleToken = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: apple, error: e1 } = await db.auth.getUser(appleToken);
  if (e1 || !apple?.user) return json({ error: "Sign in first" }, 401);
  if (apple.user.is_anonymous) return json({ error: "Sign in with Apple first" }, 400);

  let body: { anonymous_token?: string } = {};
  try { body = await req.json(); } catch { /* empty body is fine */ }
  if (!body.anonymous_token) return json({ linked: false, reason: "nothing to move" });

  const { data: anon, error: e2 } = await db.auth.getUser(body.anonymous_token);
  // An expired or already-merged anonymous session simply has nothing to move.
  if (e2 || !anon?.user) return json({ linked: false, reason: "anonymous session not found" });
  if (!anon.user.is_anonymous) return json({ linked: false, reason: "not an anonymous session" });
  if (anon.user.id === apple.user.id) return json({ linked: false, reason: "same user" });

  const { error } = await db.rpc("merge_users", { p_from: anon.user.id, p_to: apple.user.id });
  if (error) {
    console.error("merge_users", error.message);
    return json({ error: "Couldn't move your reports. Try again." }, 500);
  }
  return json({ linked: true });
});
