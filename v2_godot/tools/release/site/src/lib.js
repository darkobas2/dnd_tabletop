// Shared helpers: hashing, sessions, the users table, daily limits and the page frame.
export const COOKIE = "s5e";
export const SESSION_DAYS = 30;
export const PBKDF2_ITER = 100000;
/** Daily limits per kind: the users column that holds each. */
export const LIMITS = { portrait: "portraits_per_day", figure: "figures_per_day" };

const enc = new TextEncoder();
export const hex = (b) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
const unhex = (s) => new Uint8Array(s.match(/../g).map((h) => parseInt(h, 16)));

export async function hmac(secret, msg) {
  const k = await crypto.subtle.importKey("raw", enc.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(await crypto.subtle.sign("HMAC", k, enc.encode(msg)));
}

export const sha256 = async (s) => hex(await crypto.subtle.digest("SHA-256", enc.encode(s)));

export function same(a, b) {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

async function pbkdf2(pass, salt, iter) {
  const key = await crypto.subtle.importKey("raw", enc.encode(pass), "PBKDF2", false, ["deriveBits"]);
  return hex(await crypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt, iterations: iter }, key, 256));
}

export async function hashPassword(pass) {
  const salt = crypto.getRandomValues(new Uint8Array(16));
  return `pbkdf2$${PBKDF2_ITER}$${hex(salt)}$${await pbkdf2(pass, salt, PBKDF2_ITER)}`;
}

export async function checkPassword(stored, pass) {
  const [kind, iter, salt, want] = (stored || "").split("$");
  if (kind !== "pbkdf2") return false;
  return same(await pbkdf2(pass, unhex(salt), +iter), want);
}

/** The users row for name, or null when there is none or it is blocked. */
export async function activeUser(env, name) {
  const u = await env.DB.prepare("SELECT * FROM users WHERE name = ?").bind(name).first();
  return u && !u.blocked ? u : null;
}

/** The user row for name and password, or null. */
export async function login(env, name, pass) {
  const u = await activeUser(env, name);
  return u && (await checkPassword(u.hash, pass)) ? u : null;
}

export async function sessionCookie(env, name) {
  const exp = Date.now() + SESSION_DAYS * 864e5;
  const val = encodeURIComponent(`${name}|${exp}|${await hmac(env.SESSION_SECRET, `${name}|${exp}`)}`);
  return `${COOKIE}=${val}; Path=/; Max-Age=${SESSION_DAYS * 86400}; HttpOnly; Secure; SameSite=Lax`;
}

/** The browser session's user row, or null. */
export async function sessionUser(req, env) {
  const m = (req.headers.get("Cookie") || "").match(new RegExp(`(?:^|; )${COOKIE}=([^;]+)`));
  if (!m) return null;
  const [name, exp, sig] = decodeURIComponent(m[1]).split("|");
  if (!sig || Date.now() > +exp || !same(sig, await hmac(env.SESSION_SECRET, `${name}|${exp}`))) return null;
  return activeUser(env, name);
}

export const today = () => new Date().toISOString().slice(0, 10);

/** Counts one use of kind for user today; false (nothing counted) when the day's limit is reached. */
export async function take(env, user, kind) {
  const limit = user[LIMITS[kind]] | 0;
  if (limit <= 0) return false;
  const row = await env.DB.prepare(`INSERT INTO usage (user, day, kind, count) VALUES (?1, ?2, ?3, 1)
ON CONFLICT(user, day, kind) DO UPDATE SET count = count + 1 WHERE count < ?4 RETURNING count`)
    .bind(user.name, today(), kind, limit).first();
  return row !== null;
}

/** Gives back a use that failed upstream. */
export async function refund(env, user, kind) {
  await env.DB.prepare("UPDATE usage SET count = count - 1 WHERE user = ? AND day = ? AND kind = ? AND count > 0")
    .bind(user.name, today(), kind).run();
}

/** {kind: count} used today. */
export async function usedToday(env, name) {
  const { results } = await env.DB.prepare("SELECT kind, count FROM usage WHERE user = ? AND day = ?").bind(name, today()).all();
  return Object.fromEntries(Object.keys(LIMITS).map((k) => [k, results.find((r) => r.kind === k)?.count ?? 0]));
}

export const esc = (s) => String(s).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

export function page(title, body, status = 200, headers = {}) {
  return new Response(`<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title><style>
:root{--bg:#0d0f14;--card:#171a22;--text:#e8e4d8;--dim:#9a968a;--accent:#d4a24c;--line:#2a2e38}
@media (prefers-color-scheme: light){:root{--bg:#f4f1ea;--card:#fff;--text:#1d1b16;--dim:#6b665a;--accent:#9a6a12;--line:#ddd6c6}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:16px/1.5 system-ui,sans-serif}
main{max-width:720px;margin:0 auto;padding:48px 16px}main.wide{max-width:1000px}h1{font-size:28px;margin:0 0 4px}p{color:var(--dim)}
.card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:20px;margin:16px 0}
a{color:var(--accent)}.dl{display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap}
.btn,button{background:var(--accent);color:#111;border:0;border-radius:6px;padding:10px 16px;font-weight:600;text-decoration:none;cursor:pointer}
button.quiet{background:transparent;color:var(--accent);border:1px solid var(--line);padding:6px 10px}
input{width:100%;padding:10px;margin:6px 0 12px;border-radius:6px;border:1px solid var(--line);background:var(--bg);color:var(--text)}
input.num{width:64px;margin:0;padding:6px}.row{display:flex;gap:8px;align-items:center;flex-wrap:wrap}
table{width:100%;border-collapse:collapse}td,th{padding:8px 6px;border-bottom:1px solid var(--line);text-align:left;vertical-align:middle}
.scroll{overflow-x:auto}.err{color:#e5534b}.ok{color:#57ab5a}small{color:var(--dim)}code{background:var(--line);padding:1px 5px;border-radius:4px}
</style></head><body>${body}</body></html>`, {
    status, headers: { "Content-Type": "text/html; charset=utf-8", "X-Frame-Options": "DENY", "Cache-Control": "no-store", ...headers },
  });
}

export const json = (data, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });
