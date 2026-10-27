// 5e.illegal.audio: password login, then a download page for the release zips in R2 (releases/).
const COOKIE = "s5e";
const SESSION_DAYS = 30;
const enc = new TextEncoder();
const hex = (b) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
const unhex = (s) => new Uint8Array(s.match(/../g).map((h) => parseInt(h, 16)));

async function hmac(secret, msg) {
  const k = await crypto.subtle.importKey("raw", enc.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(await crypto.subtle.sign("HMAC", k, enc.encode(msg)));
}

function same(a, b) {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

async function checkPassword(stored, pass) {
  const [kind, iter, salt, want] = (stored || "").split("$");
  if (kind !== "pbkdf2") return false;
  const key = await crypto.subtle.importKey("raw", enc.encode(pass), "PBKDF2", false, ["deriveBits"]);
  const bits = await crypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt: unhex(salt), iterations: +iter }, key, 256);
  return same(hex(bits), want);
}

async function sessionUser(req, env) {
  const m = (req.headers.get("Cookie") || "").match(new RegExp(`(?:^|; )${COOKIE}=([^;]+)`));
  if (!m) return null;
  const [user, exp, sig] = decodeURIComponent(m[1]).split("|");
  if (!sig || Date.now() > +exp || !same(sig, await hmac(env.SESSION_SECRET, `${user}|${exp}`))) return null;
  return user in JSON.parse(env.USERS || "{}") ? user : null;
}

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const size = (n) => (n > 1e9 ? (n / 1e9).toFixed(2) + " GB" : (n / 1e6).toFixed(1) + " MB");

function page(title, body, status = 200, headers = {}) {
  return new Response(`<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title><style>
:root{--bg:#0d0f14;--card:#171a22;--text:#e8e4d8;--dim:#9a968a;--accent:#d4a24c;--line:#2a2e38}
@media (prefers-color-scheme: light){:root{--bg:#f4f1ea;--card:#fff;--text:#1d1b16;--dim:#6b665a;--accent:#9a6a12;--line:#ddd6c6}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:16px/1.5 system-ui,sans-serif}
main{max-width:720px;margin:0 auto;padding:48px 16px}h1{font-size:28px;margin:0 0 4px}p{color:var(--dim)}
.card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:20px;margin:16px 0}
a{color:var(--accent)}.dl{display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap}
.btn,button{background:var(--accent);color:#111;border:0;border-radius:6px;padding:10px 16px;font-weight:600;text-decoration:none;cursor:pointer}
input{width:100%;padding:10px;margin:6px 0 12px;border-radius:6px;border:1px solid var(--line);background:var(--bg);color:var(--text)}
.err{color:#e5534b}small{color:var(--dim)}code{background:var(--line);padding:1px 5px;border-radius:4px}
</style></head><body><main>${body}</main></body></html>`, {
    status, headers: { "Content-Type": "text/html; charset=utf-8", "X-Frame-Options": "DENY", "Cache-Control": "no-store", ...headers },
  });
}

function loginPage(error = "") {
  return page("5e Tabletop: sign in", `<h1>🐉 5e Tabletop</h1><p>Sign in to download.</p>
<form class="card" method="post" action="/login">${error ? `<p class="err">${esc(error)}</p>` : ""}
<label>User<input name="user" autocomplete="username" required></label>
<label>Password<input name="pass" type="password" autocomplete="current-password" required></label>
<button>Sign in</button></form>`, error ? 401 : 200);
}

async function downloads(env, user) {
  const list = await env.FILES.list({ prefix: "releases/" });
  const files = list.objects.filter((o) => o.key.endsWith(".zip")).sort((a, b) => b.uploaded - a.uploaded);
  const row = (o) => {
    const name = o.key.slice("releases/".length);
    const os = /addon/i.test(name) ? "🧩 Backgrounds addon (unzip next to the program)" : /windows/i.test(name) ? "🪟 Windows" : /linux/i.test(name) ? "🐧 Linux" : "📦";
    return `<div class="card dl"><div><strong>${os}</strong><br><small>${esc(name)} · ${size(o.size)} · ${o.uploaded.toISOString().slice(0, 10)}</small></div>
<a class="btn" href="/dl/${encodeURIComponent(name)}">Download</a></div>`;
  };
  return page("5e Tabletop: downloads", `<h1>🐉 5e Tabletop</h1>
<p>A virtual tabletop for 5e: 2D and 3D tables on the DM's computer, players join from their phones on the same Wi-Fi.</p>
${files.length ? files.map(row).join("") : `<div class="card">No builds uploaded yet.</div>`}
<div class="card"><strong>Getting started</strong><p>Unzip anywhere and run <code>5e-Tabletop.exe</code> (Windows) or
<code>5e-Tabletop.x86_64</code> (Linux, <code>chmod +x</code> first). Keep the folders next to it: maps and tokens live there.
AI portraits and animated maps need your own Gemini API key: <strong>🔑 API key</strong> in the launcher.</p></div>
<small>Signed in as ${esc(user)} · <a href="/logout">sign out</a> · Rules content: SRD 5.1 / 5.2.1, CC-BY-4.0.
Not affiliated with Wizards of the Coast.</small>`);
}

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    if (url.pathname === "/login" && req.method === "POST") {
      const form = await req.formData();
      const user = String(form.get("user") || "").trim();
      const users = JSON.parse(env.USERS || "{}");
      if (!(await checkPassword(users[user], String(form.get("pass") || "")))) return loginPage("Wrong user or password.");
      const exp = Date.now() + SESSION_DAYS * 864e5;
      const val = encodeURIComponent(`${user}|${exp}|${await hmac(env.SESSION_SECRET, `${user}|${exp}`)}`);
      return new Response(null, { status: 303, headers: { Location: "/",
        "Set-Cookie": `${COOKIE}=${val}; Path=/; Max-Age=${SESSION_DAYS * 86400}; HttpOnly; Secure; SameSite=Lax` } });
    }
    if (url.pathname === "/logout") {
      return new Response(null, { status: 303, headers: { Location: "/", "Set-Cookie": `${COOKIE}=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Lax` } });
    }
    const user = await sessionUser(req, env);
    if (!user) return loginPage();
    if (url.pathname.startsWith("/dl/")) {
      const name = decodeURIComponent(url.pathname.slice(4));
      if (name.includes("/")) return new Response("Not found", { status: 404 });
      const obj = await env.FILES.get(`releases/${name}`);
      if (!obj) return new Response("Not found", { status: 404 });
      return new Response(obj.body, { headers: { "Content-Type": "application/zip", "Content-Length": obj.size,
        "Content-Disposition": `attachment; filename="${name}"`, "Cache-Control": "private, no-store" } });
    }
    return downloads(env, user);
  },
};
