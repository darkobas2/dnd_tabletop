// /admin (admins only): add users, set their daily limits, block them, reset passwords, sign out their games.
import { esc, hashPassword, page, today } from "./lib.js";

const NAME_RE = /^[a-z0-9_.-]{2,32}$/i;

async function render(env, me, note = "", error = "") {
  const { results: users } = await env.DB.prepare(`SELECT u.*,
  (SELECT COUNT(*) FROM app_tokens t WHERE t.user = u.name AND t.revoked = 0) AS apps,
  (SELECT MAX(last_used) FROM app_tokens t WHERE t.user = u.name) AS seen,
  (SELECT count FROM usage s WHERE s.user = u.name AND s.day = ?1 AND s.kind = 'portrait') AS portraits,
  (SELECT count FROM usage s WHERE s.user = u.name AND s.day = ?1 AND s.kind = 'figure') AS figures
FROM users u ORDER BY u.name`).bind(today()).all();
  const act = (name, action, label, cls = "quiet") =>
    `<form method="post" style="display:inline"><input type="hidden" name="name" value="${esc(name)}">
<button class="${cls}" name="action" value="${action}">${label}</button></form>`;
  const row = (u) => {
    const self = u.name === me.name;
    return `<tr><td><strong>${esc(u.name)}</strong>${u.admin ? " <small>admin</small>" : ""}${u.blocked ? ' <small class="err">blocked</small>' : ""}
<br><small>${u.apps} game sign-in${u.apps === 1 ? "" : "s"}${u.seen ? ` · seen ${esc(u.seen)} UTC` : ""}</small></td>
<td><form method="post" class="row"><input type="hidden" name="name" value="${esc(u.name)}">
<label><small>Portraits/day</small><br><input class="num" type="number" min="0" max="1000" name="portraits" value="${u.portraits_per_day}"></label>
<label><small>Figures/day</small><br><input class="num" type="number" min="0" max="100" name="figures" value="${u.figures_per_day}"></label>
<button class="quiet" name="action" value="limits">Save</button></form>
<small>Today: ${u.portraits ?? 0} portraits, ${u.figures ?? 0} figures</small></td>
<td class="row">${self ? "" : act(u.name, u.blocked ? "unblock" : "block", u.blocked ? "Unblock" : "Block")}
${u.apps ? act(u.name, "revoke", "Sign out games") : ""}
<form method="post" class="row"><input type="hidden" name="name" value="${esc(u.name)}">
<input class="num" style="width:130px" type="password" name="pass" placeholder="new password" autocomplete="new-password" minlength="6">
<button class="quiet" name="action" value="password">Set</button></form>
${self ? "" : act(u.name, "delete", "Delete")}</td></tr>`;
  };
  return page("5e Tabletop: users", `<main class="wide"><h1>🐉 Users</h1>
<p>Who can download, and how many AI portraits and 3D figures each can make per day on your keys. <a href="/">Downloads</a></p>
${note ? `<p class="ok">${esc(note)}</p>` : ""}${error ? `<p class="err">${esc(error)}</p>` : ""}
<div class="card scroll"><table><tr><th>User</th><th>Daily limits</th><th></th></tr>${users.map(row).join("")}</table></div>
<form class="card" method="post"><strong>Add a user</strong>
<label>Name<input name="name" required pattern="[A-Za-z0-9_.\\-]{2,32}" autocomplete="off"></label>
<label>Password<input name="pass" type="password" required minlength="6" autocomplete="new-password"></label>
<button name="action" value="add">Add user</button></form>
<small>Signed in as ${esc(me.name)} · <a href="/logout">sign out</a></small></main>`, error ? 400 : 200);
}

export async function handleAdmin(req, env, me) {
  if (!me.admin) return page("Not allowed", `<main><h1>Not allowed</h1><p><a href="/">Back</a></p></main>`, 403);
  if (req.method !== "POST") return render(env, me);
  if (req.headers.get("Origin") !== new URL(req.url).origin) return new Response("Bad origin", { status: 403 });
  const f = await req.formData();
  const name = String(f.get("name") || "").trim();
  const pass = String(f.get("pass") || "");
  const db = env.DB;
  const self = name === me.name;
  switch (f.get("action")) {
    case "add": {
      if (!NAME_RE.test(name)) return render(env, me, "", "Names are 2–32 letters, digits, dots, dashes or underscores.");
      if (pass.length < 6) return render(env, me, "", "Passwords need at least 6 characters.");
      const r = await db.prepare("INSERT OR IGNORE INTO users (name, hash) VALUES (?, ?)").bind(name, await hashPassword(pass)).run();
      return r.meta.changes ? render(env, me, `Added ${name}.`) : render(env, me, "", `${name} already exists.`);
    }
    case "limits": {
      const n = (k, max) => Math.max(0, Math.min(max, parseInt(f.get(k), 10) || 0));
      await db.prepare("UPDATE users SET portraits_per_day = ?, figures_per_day = ? WHERE name = ?")
        .bind(n("portraits", 1000), n("figures", 100), name).run();
      return render(env, me, `Saved ${name}'s limits.`);
    }
    case "block":
    case "unblock":
      if (self) return render(env, me, "", "You cannot block yourself.");
      await db.prepare("UPDATE users SET blocked = ? WHERE name = ?").bind(f.get("action") === "block" ? 1 : 0, name).run();
      return render(env, me, `${name} is ${f.get("action") === "block" ? "blocked" : "unblocked"}.`);
    case "revoke":
      await db.prepare("UPDATE app_tokens SET revoked = 1 WHERE user = ?").bind(name).run();
      return render(env, me, `${name}'s games are signed out.`);
    case "password":
      if (pass.length < 6) return render(env, me, "", "Passwords need at least 6 characters.");
      await db.prepare("UPDATE users SET hash = ? WHERE name = ?").bind(await hashPassword(pass), name).run();
      return render(env, me, `New password set for ${name}.`);
    case "delete":
      if (self) return render(env, me, "", "You cannot delete yourself.");
      await db.batch([db.prepare("DELETE FROM app_tokens WHERE user = ?").bind(name),
        db.prepare("DELETE FROM usage WHERE user = ?").bind(name), db.prepare("DELETE FROM users WHERE name = ?").bind(name)]);
      return render(env, me, `Deleted ${name}.`);
  }
  return render(env, me, "", "Unknown action.");
}
