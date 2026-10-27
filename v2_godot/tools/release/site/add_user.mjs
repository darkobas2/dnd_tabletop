// node add_user.mjs <name> <password>  → prints the USERS entry to merge into the USERS secret
import { webcrypto as crypto } from "node:crypto";
const [name, pass] = process.argv.slice(2);
if (!name || !pass) { console.error("usage: node add_user.mjs <name> <password>"); process.exit(1); }
const salt = crypto.getRandomValues(new Uint8Array(16));
const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(pass), "PBKDF2", false, ["deriveBits"]);
const bits = await crypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt, iterations: 100000 }, key, 256);
const hex = (b) => Buffer.from(b).toString("hex");
console.log(JSON.stringify({ [name]: `pbkdf2$100000$${hex(salt)}$${hex(bits)}` }));
