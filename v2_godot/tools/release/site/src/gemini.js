// /api/gemini/v1beta/...: the game's AI portraits on the DM's Gemini key (secret GEMINI_API_KEY). Only the model list
// and image models' generateContent pass; each image counts against the user's daily portrait limit (given back when
// Google answers with an error). Errors come in Google's shape with a SITE_ status, so the game shows the message.
import { refund, take } from "./lib.js";

const GOOGLE = "https://generativelanguage.googleapis.com/v1beta";
const MAX_BODY = 20 * 1024 * 1024;
const MODEL_RE = /^[a-z0-9][a-z0-9.\-]{0,95}$/;

export const googleError = (code, status, message) =>
  new Response(JSON.stringify({ error: { code, status, message } }), {
    status: code, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });

async function forward(url, init, env) {
  const res = await fetch(url, { ...init, headers: { ...init.headers, "x-goog-api-key": env.GEMINI_API_KEY } });
  return new Response(res.body, { status: res.status, headers: { "Content-Type": res.headers.get("Content-Type") || "application/json",
    "Cache-Control": "no-store" } });
}

export async function handleGemini(req, env, ctx, user, path) {
  if (!env.GEMINI_API_KEY) return googleError(503, "SITE_OFF", "AI portraits through 5e.illegal.audio are not set up yet.");
  const rest = path.slice("/api/gemini/v1beta".length);
  if (rest === "/models" && req.method === "GET") {
    const q = new URL(req.url).searchParams;
    const out = new URLSearchParams();
    for (const k of ["pageSize", "pageToken"]) if (q.has(k)) out.set(k, q.get(k));
    return forward(`${GOOGLE}/models?${out}`, { method: "GET", headers: {} }, env);
  }
  const m = rest.match(/^\/models\/([^/:]+):generateContent$/);
  if (!m || req.method !== "POST" || !MODEL_RE.test(m[1]) || !m[1].includes("image")) {
    return googleError(403, "SITE_NOT_ALLOWED", "Only AI portraits go through 5e.illegal.audio. Animated maps need your own Gemini API key.");
  }
  if (+(req.headers.get("Content-Length") || 0) > MAX_BODY) return googleError(413, "SITE_TOO_BIG", "The photo is too big to send.");
  const body = await req.arrayBuffer();
  if (body.byteLength > MAX_BODY) return googleError(413, "SITE_TOO_BIG", "The photo is too big to send.");
  if (!(await take(env, user, "portrait"))) {
    return googleError(429, "SITE_LIMIT", user.portraits_per_day > 0
      ? `You have made today's ${user.portraits_per_day} AI portraits on 5e.illegal.audio. More tomorrow, or use your own Gemini API key.`
      : "AI portraits on 5e.illegal.audio are switched off for your account. Use your own Gemini API key.");
  }
  let res;
  try {
    res = await forward(`${GOOGLE}/models/${m[1]}:generateContent`, { method: "POST", body,
      headers: { "Content-Type": "application/json" } }, env);
  } catch (e) {
    ctx.waitUntil(refund(env, user, "portrait"));
    return googleError(502, "SITE_UPSTREAM", "Could not reach Google from 5e.illegal.audio. Try again.");
  }
  if (!res.ok) ctx.waitUntil(refund(env, user, "portrait"));
  return res;
}
