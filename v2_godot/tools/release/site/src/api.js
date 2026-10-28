// The game's API: sign in for a token (Authorization: Bearer), who am I and today's limits, sign out, the AI
// services on the DM's keys (gemini.js), 3D figures from the DM's GPU server (figures.js) and the DM's table over the internet (room.js).
import { LIMITS, hex, json, login, sha256, usedToday } from "./lib.js";
import { googleError, handleGemini } from "./gemini.js";
import { hostRoom } from "./room.js";
import { handleFigures, handleRunner } from "./figures.js";

const TOKEN_PREFIX = "5e_";

/** The token's user row (not blocked, token not revoked), or null. */
export async function tokenUser(req, env, ctx) {
  const m = (req.headers.get("Authorization") || "").match(/^Bearer\s+(\S+)$/);
  if (!m || !m[1].startsWith(TOKEN_PREFIX)) return null;
  const id = await sha256(m[1]);
  const u = await env.DB.prepare(`SELECT u.* FROM app_tokens t JOIN users u ON u.name = t.user
WHERE t.id = ? AND t.revoked = 0 AND u.blocked = 0`).bind(id).first();
  if (u) ctx.waitUntil(env.DB.prepare("UPDATE app_tokens SET last_used = datetime('now') WHERE id = ?").bind(id).run());
  return u ? { ...u, token_id: id } : null;
}

async function me(env, user) {
  const used = await usedToday(env, user.name);
  const limits = Object.fromEntries(Object.entries(LIMITS).map(([k, col]) => [k, user[col]]));
  return json({ user: user.name, limits, used });
}

export async function handleApi(req, env, ctx, path) {
  if (path === "/api/login" && req.method === "POST") {
    let body;
    try {
      body = await req.json();
    } catch {
      return json({ error: "bad_request" }, 400);
    }
    const user = await login(env, String(body.user || "").trim(), String(body.pass || ""));
    if (!user) return json({ error: "wrong_login", message: "Wrong user or password." }, 401);
    const token = TOKEN_PREFIX + hex(crypto.getRandomValues(new Uint8Array(32)));
    await env.DB.prepare("INSERT INTO app_tokens (id, user, label) VALUES (?, ?, ?)")
      .bind(await sha256(token), user.name, String(body.label || "").slice(0, 80)).run();
    return json({ token, user: user.name });
  }
  const user = await tokenUser(req, env, ctx);
  if (path.startsWith("/api/room/")) return hostRoom(req, env, user, path.slice("/api/room/".length), new URL(req.url));
  const gemini = path.startsWith("/api/gemini/v1beta/");
  if (!user) {
    const msg = "Sign in to 5e.illegal.audio again (🔑 API key in the launcher).";
    return gemini ? googleError(401, "SITE_SIGNED_OUT", msg) : json({ error: "signed_out", message: msg }, 401);
  }
  if (gemini) return handleGemini(req, env, ctx, user, path);
  if (path === "/api/figures" || path.startsWith("/api/figures/")) return handleFigures(req, env, user, path);
  if (path.startsWith("/api/runner/")) return handleRunner(req, env, user, path);
  if (path === "/api/me") return me(env, user);
  if (path === "/api/logout" && req.method === "POST") {
    await env.DB.prepare("UPDATE app_tokens SET revoked = 1 WHERE id = ?").bind(user.token_id).run();
    return json({ ok: true });
  }
  return json({ error: "not_found" }, 404);
}
