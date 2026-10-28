// Tables over the internet. The DM's game keeps one WebSocket open to /api/room/<code> (signed in); phones open
// play.<site>/join/<code>/..., which leaves the code in a cookie, and every request after that reaches the game's own
// player-view server through the room: each phone request or WebSocket is a stream of raw HTTP/1.1 bytes (phone
// WebSockets are framed here, as a browser would). Messages to and from the game are binary:
// [type u8][stream id u32 LE][payload]; the room also sends the game {t: "ready", base} as text.
import { DurableObject } from "cloudflare:workers";
import { esc, page } from "./lib.js";

const T_OPEN = 1, T_DATA = 2, T_CLOSE = 3, T_ACK = 4;
export const CODE_RE = /^[a-km-np-z2-9]{12}$/;   // SiteTunnel.CODE_CHARS
const ROOM_COOKIE = "5e_room";
const MAX_STREAMS = 256;
const MAX_HEAD = 64 * 1024;
const HEAD_TIMEOUT_MS = 30000;
// Request headers the game's server gets; the rest (cookies, Cloudflare's) stay here.
const PASS = ["accept", "accept-language", "cache-control", "if-range", "origin", "pragma", "range", "user-agent"];
// Response headers that belong to the hop between the game and the room.
const HOP = ["connection", "content-length", "keep-alive", "transfer-encoding"];
const enc = new TextEncoder(), dec = new TextDecoder();

const concat = (a, b) => {
  if (!a.length) return b;
  const out = new Uint8Array(a.length + b.length);
  out.set(a);
  out.set(b, a.length);
  return out;
};
const u32 = (n) => { const b = new Uint8Array(4); new DataView(b.buffer).setUint32(0, n, true); return b; };

function headEnd(b) {
  for (let i = 0; i + 3 < b.length; i++) if (b[i] === 13 && b[i + 1] === 10 && b[i + 2] === 13 && b[i + 3] === 10) return i;
  return -1;
}

function parseHead(text) {
  const lines = text.split("\r\n");
  const status = parseInt(lines[0].split(" ")[1], 10);
  const headers = new Headers();
  for (const l of lines.slice(1)) {
    const k = l.indexOf(":");
    if (k > 0) headers.append(l.slice(0, k).trim(), l.slice(k + 1).trim());
  }
  return { status, headers };
}

// A client (masked) WebSocket frame, as the game's server expects from a browser.
function clientFrame(opcode, payload) {
  const n = payload.length;
  const ext = n < 126 ? 0 : n < 65536 ? 2 : 8;
  const out = new Uint8Array(2 + ext + 4 + n);
  out[0] = 0x80 | opcode;
  out[1] = 0x80 | (ext === 0 ? n : ext === 2 ? 126 : 127);
  const dv = new DataView(out.buffer);
  if (ext === 2) dv.setUint16(2, n);
  if (ext === 8) dv.setBigUint64(2, BigInt(n));
  const mask = crypto.getRandomValues(new Uint8Array(4));
  out.set(mask, 2 + ext);
  for (let i = 0; i < n; i++) out[6 + ext + i] = payload[i] ^ mask[i & 3];
  return out;
}

const closed = (msg) => page("5e Tabletop", `<main><h1>🐉 5e Tabletop</h1><div class="card">${esc(msg)}</div></main>`, 503);

export class Room extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.host = null;
    this.streams = new Map();
    this.next = 1;
  }

  async fetch(req) {
    const url = new URL(req.url);
    if (url.pathname === "/__host") return this.hostConnect(req);
    if (!this.host) return closed("The DM's table is not open right now. Ask the DM to start the player view with “join over the internet” switched on, then reload this page.");
    if (this.streams.size >= MAX_STREAMS) return new Response("Too many connections", { status: 503 });
    return req.headers.get("Upgrade")?.toLowerCase() === "websocket" ? this.phoneSocket(req, url) : this.phoneRequest(req, url);
  }

  // ---- the game ----

  async hostConnect(req) {
    const [client, ws] = Object.values(new WebSocketPair());
    ws.accept();
    ws.binaryType = "arraybuffer";
    const user = req.headers.get("x-room-user");
    const owner = await this.ctx.storage.get("owner");
    if (owner && owner !== user) {
      ws.close(4403, "This table address belongs to another account.");
      return new Response(null, { status: 101, webSocket: client });
    }
    if (!owner) await this.ctx.storage.put("owner", user);
    if (this.host) {
      try { this.host.close(4409, "The table was opened again on another computer."); } catch {}
      this.endStreams();
    }
    this.host = ws;
    const gone = () => {
      if (this.host !== ws) return;
      this.host = null;
      this.endStreams();
      try { ws.close(1000, "bye"); } catch {}
    };
    ws.addEventListener("message", (e) => { if (this.host === ws && typeof e.data !== "string") this.fromHost(new Uint8Array(e.data)); });
    ws.addEventListener("close", gone);
    ws.addEventListener("error", gone);
    ws.send(JSON.stringify({ t: "ready", base: req.headers.get("x-play-base") }));
    return new Response(null, { status: 101, webSocket: client });
  }

  send(type, id, payload) {
    const msg = new Uint8Array(5 + payload.length);
    msg[0] = type;
    new DataView(msg.buffer).setUint32(1, id, true);
    msg.set(payload, 5);
    try { this.host?.send(msg); } catch { /* the close event ends the streams */ }
  }

  fromHost(msg) {
    if (msg.length < 5) return;
    const id = new DataView(msg.buffer, msg.byteOffset).getUint32(1, true);
    const s = this.streams.get(id);
    if (!s) return;
    if (msg[0] === T_DATA) this.onData(s, msg.subarray(5));
    else if (msg[0] === T_CLOSE) this.end(s, false);
  }

  endStreams() {
    for (const s of [...this.streams.values()]) this.end(s, false);
  }

  // ---- phones ----

  open(req, url, ws) {
    const id = this.next;
    this.next = this.next >= 0xffffffff ? 1 : this.next + 1;
    const s = { id, ws, head: new Uint8Array(0), started: false, frames: new Uint8Array(0), writer: null, left: 0 };
    this.streams.set(id, s);
    let head = `${req.method} ${url.pathname}${url.search} HTTP/1.1\r\nHost: ${url.host}\r\n`;
    for (const k of PASS) {
      const v = req.headers.get(k);
      if (v !== null) head += `${k}: ${v.replace(/[\r\n]/g, "")}\r\n`;
    }
    if (ws) {
      const key = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(16))));
      head += `Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: ${key}\r\n`;
    } else {
      head += "Connection: close\r\n";
    }
    this.send(T_OPEN, id, enc.encode(JSON.stringify({ ip: req.headers.get("cf-connecting-ip") || "" })));
    this.send(T_DATA, id, enc.encode(head + "\r\n"));
    return s;
  }

  phoneRequest(req, url) {
    return new Promise((resolve) => {
      const s = this.open(req, url, null);
      s.method = req.method;
      s.resolve = resolve;
      s.timer = setTimeout(() => this.end(s, true), HEAD_TIMEOUT_MS);
    });
  }

  phoneSocket(req, url) {
    const [client, ws] = Object.values(new WebSocketPair());
    ws.accept();
    ws.binaryType = "arraybuffer";
    const s = this.open(req, url, ws);
    ws.addEventListener("message", (e) => {
      if (!this.streams.has(s.id)) return;
      const text = typeof e.data === "string";
      this.send(T_DATA, s.id, clientFrame(text ? 1 : 2, text ? enc.encode(e.data) : new Uint8Array(e.data)));
    });
    const gone = (e) => {
      if (!this.streams.has(s.id)) return;
      const code = e?.code && e.code >= 1000 && e.code < 5000 && e.code !== 1005 && e.code !== 1006 ? e.code : 1000;
      this.send(T_DATA, s.id, clientFrame(8, new Uint8Array([code >> 8, code & 255])));
      this.end(s, true);
    };
    ws.addEventListener("close", gone);
    ws.addEventListener("error", gone);
    return new Response(null, { status: 101, webSocket: client });
  }

  onData(s, bytes) {
    if (!s.started) {
      s.head = concat(s.head, bytes);
      const i = headEnd(s.head);
      if (i < 0) {
        if (s.head.length > MAX_HEAD) this.end(s, true);
        else this.ack(s, bytes.length);
        return;
      }
      s.started = true;
      clearTimeout(s.timer);
      const { status, headers } = parseHead(dec.decode(s.head.subarray(0, i)));
      const rest = s.head.subarray(i + 4);
      s.head = null;
      if (s.ws) {
        if (status !== 101) return this.end(s, true);
        this.ack(s, bytes.length - rest.length);
        return this.wsData(s, rest, rest.length);
      }
      this.respond(s, status, headers);
      this.ack(s, bytes.length - rest.length);
      bytes = rest;
    }
    if (s.ws) this.wsData(s, bytes, bytes.length);
    else this.body(s, bytes);
  }

  ack(s, n) {
    if (n > 0) this.send(T_ACK, s.id, u32(n));
  }

  respond(s, status, headers) {
    const len = parseInt(headers.get("content-length") || "", 10);
    for (const h of HOP) headers.delete(h);
    if (s.method === "HEAD" || status === 204 || status === 304 || len === 0 || !(len > 0)) {
      s.resolve(new Response(null, { status, headers }));
      s.resolve = null;
      return;
    }
    const { readable, writable } = new FixedLengthStream(len);
    s.writer = writable.getWriter();
    s.left = len;
    s.resolve(new Response(readable, { status, headers }));
    s.resolve = null;
  }

  body(s, bytes) {
    if (!s.writer || !bytes.length) return;
    const chunk = bytes.subarray(0, s.left);
    s.left -= chunk.length;
    const n = bytes.length;
    s.writer.write(chunk).then(() => this.ack(s, n), () => this.end(s, true));
    if (s.left === 0) {
      s.writer.close().catch(() => {});
      s.writer = null;
    }
  }

  // Frames from the game's server (never masked) to the phone; pings are answered here.
  wsData(s, bytes, n) {
    this.ack(s, n);
    let b = concat(s.frames, bytes);
    while (b.length >= 2) {
      let len = b[1] & 0x7f, off = 2;
      const dv = new DataView(b.buffer, b.byteOffset, b.length);
      if (len === 126) { if (b.length < 4) break; len = dv.getUint16(2); off = 4; }
      else if (len === 127) { if (b.length < 10) break; len = Number(dv.getBigUint64(2)); off = 10; }
      if (b.length < off + len) break;
      const op = b[0] & 0x0f, payload = b.slice(off, off + len);
      b = b.subarray(off + len);
      try {
        if (op === 1) s.ws.send(dec.decode(payload));
        else if (op === 2) s.ws.send(payload);
        else if (op === 9) this.send(T_DATA, s.id, clientFrame(0xa, payload));
        else if (op === 8) {
          const code = payload.length >= 2 ? (payload[0] << 8) | payload[1] : 1000;
          s.ws.close(code === 1005 || code === 1006 ? 1000 : code, dec.decode(payload.subarray(2)));
          return this.end(s, true);
        }
      } catch {
        return this.end(s, true);
      }
    }
    s.frames = b.slice();
  }

  // Ends a stream; [tell] = the game does not know yet.
  end(s, tell) {
    if (!this.streams.delete(s.id)) return;
    clearTimeout(s.timer);
    if (tell) this.send(T_CLOSE, s.id, new Uint8Array(0));
    if (s.resolve) s.resolve(new Response("The DM's table did not answer.", { status: 502 }));
    if (s.writer) s.writer.abort().catch(() => {});
    if (s.ws) try { s.ws.close(1001, "The DM's table closed."); } catch {}
  }
}

// /api/room/<code> on the site: the game opens its room (a WebSocket; a refusal comes as a close code and reason).
export async function hostRoom(req, env, user, code, url) {
  if (req.headers.get("Upgrade")?.toLowerCase() !== "websocket") return new Response("WebSocket only", { status: 426 });
  const refuse = (codeNum, reason) => {
    const [client, ws] = Object.values(new WebSocketPair());
    ws.accept();
    ws.close(codeNum, reason);
    return new Response(null, { status: 101, webSocket: client });
  };
  if (!user) return refuse(4401, "Sign in to 5e.illegal.audio again (🔑 API key in the launcher).");
  if (!CODE_RE.test(code)) return refuse(4403, "Bad table address.");
  const headers = new Headers(req.headers);
  headers.set("x-room-user", user.name);
  headers.set("x-play-base", `${env.PLAY_ORIGIN || `${url.protocol}//play.${url.host}`}/join/${code}/`);
  headers.delete("Authorization");
  const stub = env.ROOMS.get(env.ROOMS.idFromName(code));
  return stub.fetch(new Request("https://room/__host", { headers }));
}

// play.<site>: /join/<code>/<rest> keeps the code in a cookie and goes on to /<rest> (the #fragment stays); the rest
// goes to the room in the cookie.
export async function handlePlay(req, env, url) {
  const m = url.pathname.match(/^\/join\/([^/]+)(\/.*)?$/);
  if (m) {
    if (!CODE_RE.test(m[1])) return new Response("Not found", { status: 404 });
    return new Response(null, { status: 302, headers: { Location: (m[2] || "/") + url.search, "Cache-Control": "no-store",
      "Set-Cookie": `${ROOM_COOKIE}=${m[1]}; Path=/; Max-Age=2592000; HttpOnly; Secure; SameSite=Lax` } });
  }
  const code = (req.headers.get("Cookie") || "").match(new RegExp(`(?:^|;\\s*)${ROOM_COOKIE}=([^;]+)`))?.[1] || "";
  if (!CODE_RE.test(code)) return closed("Open the address or scan the QR code the DM gave you.");
  if (req.method !== "GET" && req.method !== "HEAD") return new Response("Method not allowed", { status: 405 });
  return env.ROOMS.get(env.ROOMS.idFromName(code)).fetch(req);
}
