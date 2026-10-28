// 3D figures for AI tokens, made on the DM's GPU server. The game: POST /api/figures (the token PNG; counts against
// the user's daily figure limit), GET /api/figures/<id> (status, stage, progress, place in the queue),
// GET /api/figures/<id>/glb, DELETE /api/figures/<id>. The runner (a user with runner = 1, tools/figures/runner.py):
// POST /api/runner/claim, GET /api/runner/<id>/token, POST /api/runner/<id>/progress, PUT /api/runner/<id>/glb,
// POST /api/runner/<id>/fail. A job the runner stops reporting on for STALE_MIN minutes is queued again.
import { hex, json, take, today } from "./lib.js";

const MAX_PNG = 8 * 1024 * 1024;
const MAX_GLB = 64 * 1024 * 1024;
const MAX_OPEN = 3;
const STALE_MIN = 15;
const KEEP_DAYS = 7;
const ID_RE = /^[0-9a-f]{24}$/;
const PNG_MAGIC = [0x89, 0x50, 0x4e, 0x47];

const err = (status, error, message) => json({ error, message }, status);

async function refund(env, job) {
  await env.DB.prepare("UPDATE usage SET count = count - 1 WHERE user = ? AND day = ? AND kind = 'figure' AND count > 0")
    .bind(job.user, job.day).run();
}

async function removeJob(env, job) {
  await env.FILES.delete([`figures/in/${job.id}.png`, `figures/out/${job.id}.glb`]);
  await env.DB.prepare("DELETE FROM figure_jobs WHERE id = ?").bind(job.id).run();
}

async function position(env, job) {
  const r = await env.DB.prepare("SELECT COUNT(*) AS n FROM figure_jobs WHERE status = 'queued' AND created < ?")
    .bind(job.created).first();
  return (r?.n ?? 0) + 1;
}

function view(job, pos) {
  return { id: job.id, name: job.name, status: job.status, stage: job.stage, progress: job.progress,
    message: job.message, position: job.status === "queued" ? pos : 0 };
}

export async function handleFigures(req, env, user, path) {
  const rest = path.slice("/api/figures".length);
  if (rest === "" && req.method === "POST") {
    if (+(req.headers.get("Content-Length") || 0) > MAX_PNG) return err(413, "too_big", "The token picture is too big.");
    const body = new Uint8Array(await req.arrayBuffer());
    if (body.length > MAX_PNG) return err(413, "too_big", "The token picture is too big.");
    if (body.length < 8 || PNG_MAGIC.some((b, i) => body[i] !== b)) return err(400, "not_png", "Only a PNG token can become a figure.");
    const open = await env.DB.prepare("SELECT COUNT(*) AS n FROM figure_jobs WHERE user = ? AND status IN ('queued', 'working')")
      .bind(user.name).first();
    if ((open?.n ?? 0) >= MAX_OPEN) return err(429, "busy", `You already have ${MAX_OPEN} figures on the way. Wait for one to finish.`);
    if (!(await take(env, user, "figure"))) {
      return err(429, "limit", user.figures_per_day > 0
        ? `You have ordered today's ${user.figures_per_day} 3D figures on 5e.illegal.audio. More tomorrow.`
        : "3D figures on 5e.illegal.audio are switched off for your account.");
    }
    const id = hex(crypto.getRandomValues(new Uint8Array(12)));
    const name = (new URL(req.url).searchParams.get("name") || "").replace(/[\u0000-\u001f]/g, "").slice(0, 80);
    await env.FILES.put(`figures/in/${id}.png`, body, { httpMetadata: { contentType: "image/png" } });
    await env.DB.prepare("INSERT INTO figure_jobs (id, user, name, day) VALUES (?, ?, ?, ?)").bind(id, user.name, name, today()).run();
    const job = await env.DB.prepare("SELECT * FROM figure_jobs WHERE id = ?").bind(id).first();
    return json(view(job, await position(env, job)));
  }
  const m = rest.match(/^\/([0-9a-f]+)(\/glb)?$/);
  if (!m || !ID_RE.test(m[1])) return err(404, "not_found", "No such figure.");
  const job = await env.DB.prepare("SELECT * FROM figure_jobs WHERE id = ? AND user = ?").bind(m[1], user.name).first();
  if (!job) return err(404, "not_found", "This figure is gone from 5e.illegal.audio.");
  if (m[2]) {
    const obj = job.status === "done" ? await env.FILES.get(`figures/out/${job.id}.glb`) : null;
    if (!obj) return err(404, "not_ready", "The figure is not ready yet.");
    return new Response(obj.body, { headers: { "Content-Type": "model/gltf-binary", "Content-Length": obj.size, "Cache-Control": "no-store" } });
  }
  if (req.method === "DELETE") {
    if (job.status === "queued") await refund(env, job);
    await removeJob(env, job);
    return json({ ok: true });
  }
  return json(view(job, await position(env, job)));
}

export async function handleRunner(req, env, user, path) {
  if (!user.runner) return err(403, "not_runner", "Not the figure runner.");
  if (path === "/api/runner/claim" && req.method === "POST") {
    // Housekeeping: stale work goes back in the queue, old finished jobs go.
    await env.DB.prepare(`UPDATE figure_jobs SET status = 'queued', stage = '', progress = 0
WHERE status = 'working' AND heartbeat < datetime('now', '-${STALE_MIN} minutes')`).run();
    const { results: old } = await env.DB.prepare(`SELECT * FROM figure_jobs
WHERE status IN ('done', 'failed') AND finished < datetime('now', '-${KEEP_DAYS} days') LIMIT 50`).all();
    for (const o of old) await removeJob(env, o);
    const job = await env.DB.prepare(`UPDATE figure_jobs SET status = 'working', stage = 'starting', progress = 0,
heartbeat = datetime('now') WHERE id = (SELECT id FROM figure_jobs WHERE status = 'queued' ORDER BY created LIMIT 1)
RETURNING id, name`).first();
    return job ? json(job) : new Response(null, { status: 204 });
  }
  const m = path.match(/^\/api\/runner\/([0-9a-f]+)\/(token|progress|glb|fail)$/);
  if (!m || !ID_RE.test(m[1])) return err(404, "not_found", "No such job.");
  const job = await env.DB.prepare("SELECT * FROM figure_jobs WHERE id = ?").bind(m[1]).first();
  // A job the player deleted, or one given to another run, tells the runner to stop.
  if (!job || job.status !== "working") return json({ error: "gone", cancelled: true }, 410);
  const what = m[2];
  if (what === "token") {
    const obj = await env.FILES.get(`figures/in/${job.id}.png`);
    return obj ? new Response(obj.body, { headers: { "Content-Type": "image/png" } }) : err(404, "not_found", "No token.");
  }
  if (what === "progress" && req.method === "POST") {
    const b = await req.json().catch(() => ({}));
    const p = Math.min(1, Math.max(0, Number(b.progress) || 0));
    await env.DB.prepare("UPDATE figure_jobs SET stage = ?, progress = ?, heartbeat = datetime('now') WHERE id = ?")
      .bind(String(b.stage || "").slice(0, 40), p, job.id).run();
    return json({ ok: true });
  }
  if (what === "glb" && req.method === "PUT") {
    if (+(req.headers.get("Content-Length") || 0) > MAX_GLB) return err(413, "too_big", "Figure too big.");
    const body = await req.arrayBuffer();
    if (body.byteLength > MAX_GLB || body.byteLength < 12) return err(400, "bad_glb", "Not a figure.");
    await env.FILES.put(`figures/out/${job.id}.glb`, body, { httpMetadata: { contentType: "model/gltf-binary" } });
    await env.FILES.delete(`figures/in/${job.id}.png`);
    await env.DB.prepare("UPDATE figure_jobs SET status = 'done', stage = 'done', progress = 1, finished = datetime('now') WHERE id = ?")
      .bind(job.id).run();
    return json({ ok: true });
  }
  if (what === "fail" && req.method === "POST") {
    const b = await req.json().catch(() => ({}));
    await refund(env, job);
    await env.DB.prepare("UPDATE figure_jobs SET status = 'failed', message = ?, finished = datetime('now') WHERE id = ?")
      .bind(String(b.message || "The figure could not be made.").slice(0, 300), job.id).run();
    return json({ ok: true });
  }
  return err(405, "method", "Method not allowed.");
}
