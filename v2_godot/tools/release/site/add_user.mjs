// node add_user.mjs <name> <password> [admin] → the SQL that adds (or resets) the user; run it with
// wrangler d1 execute 5e-site --remote --command "<sql>". Day to day, use /admin on the site instead.
import { webcrypto as crypto } from "node:crypto";
const [name, pass, admin] = process.argv.slice(2);
if (!name || !pass) { console.error("usage: node add_user.mjs <name> <password> [admin]"); process.exit(1); }
const salt = crypto.getRandomValues(new Uint8Array(16));
const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(pass), "PBKDF2", false, ["deriveBits"]);
const bits = await crypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt, iterations: 100000 }, key, 256);
const hex = (b) => Buffer.from(b).toString("hex");
const q = (s) => `'${String(s).replace(/'/g, "''")}'`;
console.log(`INSERT INTO users (name, hash, admin) VALUES (${q(name)}, ${q(`pbkdf2$100000$${hex(salt)}$${hex(bits)}`)}, ${admin === "admin" ? 1 : 0})
ON CONFLICT(name) DO UPDATE SET hash = excluded.hash, admin = excluded.admin;`);
