// 5e.illegal.audio: password login, a download page for the release zips in R2 (releases/), the admin page (/admin)
// and the game's API (/api/: sign-in tokens, and on top of them the AI services on the DM's keys); play.<site> is the
// players' side of a table opened over the internet (room.js).
import { COOKIE, esc, login, page, sessionCookie, sessionUser } from "./lib.js";
import { handleAdmin } from "./admin.js";
import { handleApi } from "./api.js";
import { handlePlay } from "./room.js";

export { Room } from "./room.js";

const size = (n) => (n > 1e9 ? (n / 1e9).toFixed(2) + " GB" : (n / 1e6).toFixed(1) + " MB");

function loginPage(error = "") {
  return page("5e Tabletop: sign in", `<main><h1>🐉 5e Tabletop</h1><p>Sign in to download.</p>
<form class="card" method="post" action="/login">${error ? `<p class="err">${esc(error)}</p>` : ""}
<label>User<input name="user" autocomplete="username" required></label>
<label>Password<input name="pass" type="password" autocomplete="current-password" required></label>
<button>Sign in</button></form></main>`, error ? 401 : 200);
}

async function downloads(env, user) {
  const list = await env.FILES.list({ prefix: "releases/" });
  const files = list.objects.filter((o) => o.key.endsWith(".zip")).sort((a, b) => b.uploaded - a.uploaded);
  const row = (o) => {
    const name = o.key.slice("releases/".length);
    const os = /addon-adventures/i.test(name) ? "🧩 Adventures addon (unzip into the game folder)" : /addon/i.test(name) ? "🧩 Backgrounds addon (unzip into the game folder)" : /windows/i.test(name) ? "🪟 Windows" : /linux/i.test(name) ? "🐧 Linux" : "📦";
    return `<div class="card dl"><div><strong>${os}</strong><br><small>${esc(name)} · ${size(o.size)} · ${o.uploaded.toISOString().slice(0, 10)}</small></div>
<a class="btn" href="/dl/${encodeURIComponent(name)}">Download</a></div>`;
  };
  return page("5e Tabletop: downloads", `<main><h1>🐉 5e Tabletop</h1>
<p>A virtual tabletop for 5e: 2D and 3D tables on the DM's computer, players join from their phones on the same Wi-Fi
or over the internet.</p>
${files.length ? files.map(row).join("") : `<div class="card">No builds uploaded yet.</div>`}
<div class="card"><strong>Getting started</strong><p>Unzip anywhere and run <code>5e-Tabletop.exe</code> (Windows) or
<code>5e-Tabletop.x86_64</code> (Linux, <code>chmod +x</code> first). Keep the folders next to it: maps and tokens live there.
Sign in with this site's user and password under <strong>🔑 API key</strong> in the launcher for AI portraits
(${user.portraits_per_day} a day) and 3D figures of new characters (${user.figures_per_day} a day), and to let phones join
your table over the internet (<strong>📡 Player View</strong> → “Phones over the internet”). Animated maps need your own Gemini
API key.</p><p><strong>🧩 Addons</strong> go <em>into</em> the unzipped game folder, the one with <code>5e-Tabletop.exe</code>
or <code>5e-Tabletop.x86_64</code> and <code>map_library</code>. Afterwards it has a <code>_rules_custom</code> folder (backgrounds)
or a <code>_campaign_templates</code> folder (adventures). On Windows, Extract All asks for a folder: pick the game folder
and delete the extra name it adds at the end. On Linux: <code>unzip &lt;addon&gt;.zip -d &lt;game folder&gt;</code>.
Restart the app.</p></div>
<small>Signed in as ${esc(user.name)} · ${user.admin ? '<a href="/admin">users</a> · ' : ""}<a href="/logout">sign out</a> · Rules content: SRD 5.1 / 5.2.1, CC-BY-4.0.
Not affiliated with Wizards of the Coast.</small></main>`);
}

export default {
  async fetch(req, env, ctx) {
    const url = new URL(req.url);
    // wrangler dev rewrites every host to the route's; tests there mark phone requests (--var DEV_PLAY:1).
    if (url.hostname.startsWith("play.") || (env.DEV_PLAY === "1" && req.headers.has("x-dev-play"))) return handlePlay(req, env, url);
    if (url.pathname.startsWith("/api/")) return handleApi(req, env, ctx, url.pathname);
    if (url.pathname === "/login" && req.method === "POST") {
      const form = await req.formData();
      const user = await login(env, String(form.get("user") || "").trim(), String(form.get("pass") || ""));
      if (!user) return loginPage("Wrong user or password.");
      return new Response(null, { status: 303, headers: { Location: "/", "Set-Cookie": await sessionCookie(env, user.name) } });
    }
    if (url.pathname === "/logout") {
      return new Response(null, { status: 303, headers: { Location: "/", "Set-Cookie": `${COOKIE}=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Lax` } });
    }
    const user = await sessionUser(req, env);
    if (!user) return loginPage();
    if (url.pathname === "/admin") return handleAdmin(req, env, user);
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
