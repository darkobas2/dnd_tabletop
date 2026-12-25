"use strict";
// The player app (/play) and the TV view (/tv) on the v2 protocol (/v2/ws): connection, map, dice, the lobby, and the
// App object the other scripts (sheet.js, actions.js, spells.js, levelup.js, photo.js) build on. Every text from the
// table is set with textContent, never parsed as HTML.
(function () {
  var TV = location.pathname === "/tv";
  // Before the board measures its canvas: the TV has no header and no tabs.
  if (TV) document.body.classList.add("tv");
  var STALE_MS = 15000;
  var WAKE_MS = 6500;
  var PENDING_MAX_MS = 20000;
  // The server closes a socket that sends a bigger frame (1009).
  var MAX_FRAME = 16 * 1024;

  var store = {
    get: function (k) { try { return localStorage.getItem(k); } catch (e) { return null; } },
    set: function (k, v) { try { localStorage.setItem(k, v); } catch (e) { /* private mode */ } },
    del: function (k) { try { localStorage.removeItem(k); } catch (e) { /* private mode */ } }
  };

  function hex(n) {
    var a = new Uint8Array(n);
    crypto.getRandomValues(a);
    return Array.prototype.map.call(a, function (b) { return ("0" + b.toString(16)).slice(-2); }).join("");
  }

  // The link (#k=...) is the credential; localStorage only remembers it for a page opened without one.
  function readToken() {
    var m = /(?:^|[#&])k=([A-Za-z0-9_-]{22})(?:&|$)/.exec(location.hash || "");
    if (m) { store.set("itp.k", m[1]); return m[1]; }
    return store.get("itp.k");
  }

  // The table's shared tablet (#t=...): it plays whichever character's turn it is.
  function readTable() {
    var m = /(?:^|[#&])t=([A-Za-z0-9_-]{22})(?:&|$)/.exec(location.hash || "");
    return m ? m[1] : null;
  }

  function deviceId() {
    var d = store.get("itp.did");
    if (!d || !/^[0-9a-f]{16}$/.test(d)) { d = hex(8); store.set("itp.did", d); }
    return d;
  }

  function deviceName() {
    var ua = navigator.userAgent || "";
    if (/iPhone/.test(ua)) return "iPhone";
    if (/iPad/.test(ua)) return "iPad";
    if (/Android/.test(ua)) return /Mobile/.test(ua) ? "Android phone" : "Android tablet";
    if (/Macintosh/.test(ua)) return "Mac";
    if (/Windows/.test(ua)) return "Windows PC";
    if (/CrOS/.test(ua)) return "Chromebook";
    if (/Linux/.test(ua)) return "Linux PC";
    return "Browser";
  }

  var S = {
    table: TV ? null : readTable(), tableInfo: null,
    token: TV || readTable() ? null : readToken(), inst: hex(8), did: deviceId(), n: 0, ws: null, wsId: 0, boot: "", lastSeq: 0,
    joinedSeq: 0, lastMsg: 0, backoff: 500, timer: null, pending: [], welcome: null, state: null, mapId: null, me: null,
    fatal: false, history: [], tab: "map", vis: "public", adv: "", count: 1, mod: 0, die: 20, conds: [], lastRoll: null,
    rolling: false, lobby: null, claimed: "", messages: [], unread: 0, lastSent: 0, publicH: [], handouts: [], seenH: {},
    openH: "", openSig: "", pendingH: "", tvScroll: 0
  };
  window.__app = S;

  var hooks = {};
  // Other scripts listen here: "me", "state", "welcome", "event" (ev, fresh), "ack" (ack, msg), "tab", "longpress".
  function on(name, fn) { (hooks[name] = hooks[name] || []).push(fn); }
  function emit(name, a, b) { (hooks[name] || []).forEach(function (fn) { fn(a, b); }); }

  function $(id) { return document.getElementById(id); }
  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = String(text);
    return e;
  }
  function add(parent, child) { parent.appendChild(child); return child; }
  function clear(node) { while (node.firstChild) node.removeChild(node.firstChild); }
  function signed(n) { n = Number(n) || 0; return (n >= 0 ? "+" : "") + n; }
  function button(cls, text, onClick) {
    var b = el("button", cls, text);
    b.type = "button";
    if (onClick) b.addEventListener("click", onClick);
    return b;
  }
  function card(parent, title) {
    var c = add(parent, el("div", "card"));
    if (title) add(c, el("h3", "", title));
    return c;
  }

  // At most three lines show; [onTap] makes the toast a button (the whole text, the messages).
  function toast(text, level, ms, onTap) {
    var box = $("toasts");
    var t = el("div", "toast " + (level || ""));
    add(t, el("span", "", text));
    add(box, t);
    if (onTap) {
      t.classList.add("tap");
      t.addEventListener("click", function () { if (t.parentNode) t.parentNode.removeChild(t); onTap(); });
    }
    while (box.children.length > 3) box.removeChild(box.firstChild);
    setTimeout(function () { if (t.parentNode) t.parentNode.removeChild(t); }, ms || 3800);
  }
  function overlay(title, text, label, onClick) {
    $("ov-title").textContent = title;
    $("ov-text").textContent = text;
    var b = $("ov-btn");
    b.textContent = label || "";
    b.classList.toggle("hidden", !label);
    b.onclick = onClick || null;
    $("overlay").classList.remove("hidden");
  }
  function hideOverlay() { $("overlay").classList.add("hidden"); }
  function fatal(title, text, label, onClick) {
    S.fatal = true;
    clearTimeout(S.timer);
    S.timer = null;
    setConn("off");
    overlay(title, text, label, onClick);
  }
  // Browsers allow it only after the user touched the page.
  function vibrate(ms) {
    try {
      var ua = navigator.userActivation;
      if (navigator.vibrate && (!ua || ua.hasBeenActive)) navigator.vibrate(ms);
    } catch (e) { /* not on iOS */ }
  }

  // Drawing a page again takes away what the finger holds, and the phone then drops the scroll: while a finger is down
  // or its swipe still rolls, the table's updates wait.
  var finger = { down: false, at: 0, rolled: 0, later: {}, timer: null };
  ["touchstart", "touchmove", "touchend", "touchcancel"].forEach(function (n) {
    document.addEventListener(n, function (e) { finger.down = e.touches.length > 0; finger.at = Date.now(); }, { passive: true, capture: true });
  });
  document.addEventListener("scroll", function () { finger.rolled = Date.now(); }, { passive: true, capture: true });
  function scrolling() {
    var now = Date.now();
    return (finger.down && now - finger.at < 4000) || (now - finger.at < 3000 && now - finger.rolled < 150);
  }
  function whenStill(key, draw) {
    if (!scrolling()) { delete finger.later[key]; draw(); return; }
    finger.later[key] = draw;
    if (!finger.timer) finger.timer = setInterval(function () {
      if (scrolling()) return;
      clearInterval(finger.timer);
      finger.timer = null;
      var todo = finger.later;
      finger.later = {};
      Object.keys(todo).forEach(function (k) { todo[k](); });
    }, 100);
  }

  // A tap on the map opens a sheet as the finger lifts; the browser then sends that tap's click to whatever the sheet
  // put under it.
  var sheetOpened = 0;
  $("rollsheet").addEventListener("click", function (e) {
    if (e.isTrusted && Date.now() - sheetOpened < 350) { e.stopPropagation(); e.preventDefault(); }
  }, true);

  // The bottom sheet every dialog of the app uses (one at a time); returns its panel. The same sheet drawn again keeps
  // its place.
  function openSheet(title, kind) {
    var root = $("rollsheet");
    var was = root.querySelector(".panel"), top = was && root.dataset.kind === kind && root.dataset.title === title ? was.scrollTop : 0;
    if (!was) sheetOpened = Date.now();
    clear(root);
    root.dataset.title = title;
    if (top) Promise.resolve().then(function () { panel.scrollTop = top; });
    root.classList.remove("hidden");
    root.dataset.kind = kind || "";
    var panel = add(root, el("div", "panel"));
    document.body.classList.add("sheet-on");
    root.onclick = function (e) { if (e.target === root) closeSheet(); };
    var h = add(panel, el("h2"));
    add(h, el("span", "", title));
    add(h, button("close", "✕", closeSheet));
    return panel;
  }
  function closeSheet() {
    $("rollsheet").classList.add("hidden");
    clear($("rollsheet"));
    $("rollsheet").dataset.kind = "";
    document.body.classList.remove("sheet-on");
  }
  function sheetKind() { return $("rollsheet").classList.contains("hidden") ? "" : $("rollsheet").dataset.kind; }

  function setConn(kind) {
    var d = $("conn");
    d.className = "dot " + kind;
    d.title = kind === "on" ? "Connected" : (kind === "wait" ? "Connecting…" : "Disconnected — reconnecting");
  }

  function wsUrl() { return (location.protocol === "https:" ? "wss://" : "ws://") + location.host + "/v2/ws"; }
  function mode() { return TV ? "tv" : (S.table ? "table" : (S.token ? "player" : "lobby")); }

  function connect() {
    clearTimeout(S.timer);
    S.timer = null;
    if (S.fatal) return;
    if (S.ws && (S.ws.readyState === 0 || S.ws.readyState === 1)) return;
    var id = ++S.wsId;
    var ws;
    try { ws = new WebSocket(wsUrl()); } catch (e) { schedule(); return; }
    S.ws = ws;
    setConn("wait");
    ws.onopen = function () {
      if (id !== S.wsId) return;
      S.lastMsg = Date.now();
      var m = mode();
      ws.send(JSON.stringify({ t: "hello", v: 2, k: m === "player" ? S.token : (m === "table" ? S.table : undefined), mode: m, inst: S.inst,
        did: S.did, last_seq: S.lastSeq, boot: S.boot, dev: deviceName() }));
    };
    ws.onmessage = function (ev) {
      if (id !== S.wsId) return;
      S.lastMsg = Date.now();
      var msg;
      try { msg = JSON.parse(ev.data); } catch (e) { return; }
      if (msg && typeof msg === "object") handle(msg);
    };
    ws.onclose = function (ev) {
      if (id !== S.wsId) return;
      S.ws = null;
      S.welcome = null;
      setConn("off");
      closed(ev.code, ev.reason || "");
    };
  }

  function drop() {
    if (!S.ws) return;
    var w = S.ws;
    S.ws = null;
    S.welcome = null;
    S.wsId++;
    try { w.close(1000); } catch (e) { /* already closed */ }
  }

  function schedule(ms) {
    if (S.timer || S.fatal) return;
    var d = (ms || S.backoff) * (0.8 + Math.random() * 0.4);
    S.backoff = Math.min(10000, S.backoff * 2);
    S.timer = setTimeout(function () { S.timer = null; connect(); }, d);
  }

  function connectNow() {
    clearTimeout(S.timer);
    S.timer = null;
    S.backoff = 500;
    connect();
  }

  // The phone woke up, came back from the background or the network returned: a socket that has been quiet
  // longer than a tick is most likely dead (iOS drops them silently), so it is replaced at once.
  function wake() {
    if (S.fatal) return;
    if (S.ws && S.ws.readyState === 1 && Date.now() - S.lastMsg < WAKE_MS) return;
    if (S.ws && S.ws.readyState === 0) return;
    drop();
    connectNow();
  }
  window.__wake = wake;
  window.__act = function (msg) { return act(msg); };

  function closed(code, reason) {
    switch (code) {
      case 4001:
        fatal("Disconnected by the DM", "The DM closed this connection.", "Reconnect", function () {
          S.fatal = false; hideOverlay(); connectNow();
        });
        return;
      case 4003:
        if (S.table) {
          fatal("This table link no longer works", "Ask the DM to show the tablet's new QR code (📡 Players).", "Try again",
            function () { S.fatal = false; hideOverlay(); connectNow(); });
          return;
        }
        if (store.get("itp.k") === S.token) store.del("itp.k");
        fatal("This link no longer works", "Ask the DM for your new link or QR code, or pick your character and let the DM confirm it.",
          "Pick my character", function () { S.fatal = false; S.token = null; hideOverlay(); connectNow(); });
        return;
      case 4009:
        fatal("Open somewhere else", reason || "Your character was opened on another device or tab.", "Use it here", function () {
          S.fatal = false; hideOverlay(); connectNow();
        });
        return;
      case 4029:
        toast("Too many attempts — trying again in a minute.", "warn", 6000);
        schedule(60000);
        return;
      case 1008:
        toast("Too many messages — reconnecting in a moment.", "warn");
        schedule(10000);
        return;
      case 1009:
        // The last action was too big for the table: refused, never sent again.
        refuse(S.lastSent, { ok: false, code: "too_big", msg: "That was too much to send at once." });
        schedule();
        return;
      default:
        // A lobby socket the DM paired closes on purpose: the player's own socket follows at once.
        if (S.token && S.lobby) { connectNow(); return; }
        schedule();
    }
  }

  setInterval(function () {
    if (S.ws && S.ws.readyState === 1 && S.lastMsg && Date.now() - S.lastMsg > STALE_MS) {
      drop();
      setConn("off");
      schedule(300);
    }
  }, 1000);
  document.addEventListener("visibilitychange", function () {
    board.setVisible(!document.hidden && (TV || S.tab === "map"));
    if (!document.hidden) wake();
  });
  window.addEventListener("pageshow", function (e) { if (e.persisted) wake(); });
  // Another join link opened in this tab: only the fragment changed, so the page starts over with the new key.
  window.addEventListener("hashchange", function () {
    var t = readToken();
    if (TV || S.table || readTable() || !t || t === S.token) return;
    startOver(t);
  });
  window.addEventListener("pagehide", function () { drop(); });
  window.addEventListener("online", function () { wake(); });
  window.addEventListener("focus", function () { wake(); });

  function startOver(token) {
    S.token = token;
    S.fatal = false;
    S.me = null;
    S.history = [];
    S.boot = "";
    S.lastSeq = 0;
    S.pending = [];
    S.centered = false;
    S.lastRoll = null;
    S.rolling = false;
    S.lobby = null;
    S.messages = [];
    S.unread = 0;
    clear($("toasts"));
    emit("reset");
    closeSheet();
    hideLobby();
    S.seenH = {};
    S.pendingH = "";
    updateOwn();
    renderSheet();
    updateDice();
    renderHeader();
    hideOverlay();
    drop();
    connectNow();
  }

  function handle(m) {
    switch (m.t) {
      case "welcome":
        S.welcome = m;
        S.backoff = 500;
        if (m.role !== "lobby") { S.lobby = null; hideLobby(); }
        if (S.boot !== m.boot) { S.boot = m.boot; S.lastSeq = 0; S.history = []; }
        S.joinedSeq = m.seq;
        setConn("on");
        hideOverlay();
        resend();
        renderHeader();
        updateDice();
        emit("welcome", m);
        break;
      case "state":
        S.state = m.snap || null;
        S.publicH = m.handouts || [];
        if ((m.map_id || "") !== S.mapId) S.centered = false;
        S.mapId = m.map_id || "";
        if (S.state) board.setState(S.state, S.mapId);
        firstView();
        renderMapUi();
        syncHandouts();
        emit("state", m);
        break;
      case "me":
        S.me = m;
        updateOwn();
        firstView();
        renderHeader();
        whenStill("sheet", renderSheet);
        renderMapUi();
        syncHandouts();
        emit("me", m);
        break;
      case "event":
        onEvent(m);
        break;
      case "ack":
        onAck(m);
        break;
      case "table":
        onTable(m);
        break;
      case "lobby":
        S.lobby = m;
        if (m.denied || m.gone) S.claimed = "";
        renderLobby(m);
        break;
      case "paired":
        paired(m);
        break;
    }
  }

  // The tablet switched characters: the old one's "me" and unsent actions go; the new "me" follows.
  function onTable(m) {
    var before = S.welcome && S.welcome.seat ? S.welcome.seat.id : "";
    var now = m.seat ? m.seat.id : "";
    S.tableInfo = m;
    if (S.welcome) { S.welcome.seat = m.seat || undefined; S.welcome.policy = m.policy; }
    if (before !== now) {
      S.me = null;
      S.pending = [];
      closeSheet();
      if (before && now) toast("Now playing " + m.seat.name, "info");
    }
    renderTableBar();
    renderHeader();
    renderSheet();
    renderMapUi();
  }

  function renderTableBar() {
    var bar = $("tablebar");
    if (!bar) {
      bar = el("div", "");
      bar.id = "tablebar";
      $("top").insertAdjacentElement("afterend", bar);
      document.body.classList.add("table");
    }
    clear(bar);
    var info = S.tableInfo;
    if (!info || !info.offer || !info.offer.length) {
      add(bar, el("span", "tnote", "No player characters on this map yet."));
      return;
    }
    info.offer.forEach(function (e) {
      var b = add(bar, el("button", e.id === info.current ? "tchar on" : "tchar", e.name));
      b.type = "button";
      b.disabled = !!info.follow;
      b.addEventListener("click", function () {
        if (e.id === info.current || info.follow) return;
        act({ t: "table_pick", seat: e.id });
      });
    });
    if (info.follow) add(bar, el("span", "tnote", "⚔ follows the turn"));
  }

  function act(msg) {
    msg.n = ++S.n;
    msg.at = Date.now();
    S.pending.push(msg);
    send(msg);
    return msg.n;
  }

  function send(msg) {
    if (!S.ws || S.ws.readyState !== 1 || !S.welcome) return;
    var copy = {};
    for (var k in msg) if (k !== "at" && k !== "cb") copy[k] = msg[k];
    var text = JSON.stringify(copy);
    if (new TextEncoder().encode(text).length > MAX_FRAME) {
      refuse(msg.n, { ok: false, code: "too_big", msg: "That is too much to send at once; make it shorter." });
      return;
    }
    S.lastSent = msg.n;
    S.ws.send(text);
  }

  // A pending action answered here instead of by the table.
  function refuse(n, a) {
    a.re = n;
    onAck(a);
  }

  // After a reconnect: actions without an answer go again with the same number; the server never applies one twice.
  function resend() {
    var now = Date.now();
    S.pending = S.pending.filter(function (m) {
      if (now - m.at > PENDING_MAX_MS) {
        if (m.t === "move") board.moveAcked(m.id, false);
        if (m.cb) m.cb({ ok: false, code: "timeout", msg: "The table did not answer." });
        return false;
      }
      return true;
    });
    S.pending.slice().forEach(send);
  }

  function onAck(a) {
    var i = -1;
    for (var k = 0; k < S.pending.length; k++) if (S.pending[k].n === a.re) i = k;
    if (i < 0) return;
    var m = S.pending.splice(i, 1)[0];
    if (m.t === "move") board.moveAcked(m.id, !!a.ok);
    if (m.t === "roll" && S.rolling) { S.rolling = false; updateDice(); }
    var quiet = m.cb ? m.cb(a) : false;
    if (!a.ok && a.code !== "duplicate" && !quiet) toast(a.msg || "The table refused that.", "bad");
    emit("ack", a, m);
  }

  function mySeat() { return S.welcome && S.welcome.seat ? S.welcome.seat.id : ""; }

  function onEvent(ev) {
    if (typeof ev.seq !== "number" || ev.seq <= S.lastSeq) return;
    S.lastSeq = ev.seq;
    var fresh = ev.seq > S.joinedSeq;
    if (ev.kind === "roll") {
      var mine = ev.by && ev.by.seat === mySeat();
      S.history.unshift(ev);
      if (S.history.length > 60) S.history.length = 60;
      if (mine) S.lastRoll = ev;
      if (fresh && mine) {
        S.rolling = false;
        if (S.tab !== "dice") toast(rollText(ev), ev.crit ? "good" : (ev.fumble ? "bad" : ""));
        vibrate(30);
      } else if (fresh && (TV || ev.vis === "public")) {
        toast(rollText(ev), ev.crit ? "good" : (ev.fumble ? "bad" : ""), TV ? 6000 : 3000);
      }
      updateDice();
    } else if (ev.kind === "turn") {
      // The event comes before the new "me", so it says itself whose turn it is.
      if (fresh && !TV && ev.active && S.me && ev.active.id === S.me.creature_id) { toast("Your turn!", "good"); vibrate([60, 60, 60]); }
      renderMapUi();
    } else if (ev.kind === "notice" && fresh) {
      toast(ev.text || "", ev.level === "warn" ? "warn" : (ev.level || ""), 5000, longText(ev.text));
    } else if (ev.kind === "handout" && fresh && !TV) {
      // The lists (state, me) say what shows; the event only opens it, once it is listed.
      S.pendingH = ev.hid || "";
      vibrate([40, 40, 40]);
      syncHandouts();
    }
    emit("event", ev, fresh);
  }

  // A tap on a cut toast shows its whole text.
  function longText(text) {
    if (!text || text.length < 140) return null;
    return function () {
      var panel = openSheet("Message", "text");
      add(panel, el("div", "text", text));
    };
  }

  function rollText(ev) {
    var who = ev.by && ev.by.name ? ev.by.name + ": " : "";
    var what = ev.label || ev.expr || "roll";
    if (ev.blind) return who + what + " — rolled; only the DM sees the result";
    var dc = typeof ev.dc === "number" ? " vs DC " + ev.dc + (ev.success ? " ✓" : " ✗") : "";
    return who + what + " " + ev.total + dc + (ev.manual ? " (real dice)" : "") + (ev.vis === "dm" ? " (DM only)" : "");
  }

  var board = new window.Board($("board"), {
    interactive: !TV,
    // The TV's initiative list sits on the right; the map fits beside it.
    insetRight: function () { return TV && !$("init-strip").classList.contains("hidden") ? 284 : 0; },
    canDrag: function (c) { return canMove(c); },
    onMapReady: function () { firstView(); },
    onDrop: function (id, cell) {
      act({ t: "move", id: id, cell: cell });
    },
    onHiddenDrop: function () { toast("That part of the map is not revealed yet.", "warn"); },
    onLongPress: function (cell) { emit("longpress", cell); },
    onTap: function (c) {
      if (board.target) { board.target.onPick(c); return; }
      if (!c) return;
      if (S.me && S.me.creature_id && board.own[c.id] && !canMove(c)) {
        toast(S.me.locked ? "The DM has paused your phone." : "You can move only on your turn.", "warn");
        return;
      }
      var hp = c.is_player && typeof c.hp === "number" ? " — " + c.hp + "/" + c.hp_max + " HP" : "";
      var conds = (c.conditions || []).length ? " · " + c.conditions.join(", ") : "";
      var buffs = (c.buffs || []).length ? " · ✨ " + c.buffs.join(", ") : "";
      toast(String(c.name || "") + hp + conds + buffs, "", 2200);
    }
  });
  window.__board = board;

  // A new map opens on the player's own token at a playable zoom (the whole map is one tap away), once its size is
  // known (a video map's comes with its metadata).
  function firstView() {
    if (TV || S.centered || !S.state || !S.me || !S.me.creature_id || !board.sizeKnown()) return;
    if (board.centerOn(S.me.creature_id)) S.centered = true;
  }

  // The server decides; this only spares the player a drag it would refuse (a summon may act on its own turn).
  function canMove(c) {
    if (!S.me || S.me.locked) return false;
    var st = S.state;
    if (S.me.move === "own_turn" && st && st.combat_started && !S.me.my_turn && !(c && st.active_creature_id === c.id)) return false;
    return true;
  }

  function updateOwn() {
    var me = S.me;
    if (!me || !me.creature_id) { board.setOwn([], null); return; }
    var ids = [me.creature_id].concat(me.summons || []);
    board.setOwn(ids, { id: me.creature_id, hidden: !!me.hidden, position: me.position, footprint: me.footprint,
      name: me.character ? me.character.name : "" });
  }

  fetch("/app/conditions.json").then(function (r) { return r.json(); }).then(function (list) {
    S.conds = list || [];
    board.setConditions(S.conds);
    renderSheet();
  }).catch(function () { /* badges fall back to "?" */ });

  function condInfo(name) {
    for (var i = 0; i < S.conds.length; i++) if (S.conds[i].name === name) return S.conds[i];
    return { name: name, color: "#888888", glyph: "?" };
  }

  function character() { return S.me && S.me.character ? S.me.character : null; }
  function sheet() { var c = character(); return c && c.sheet ? c.sheet : {}; }
  function policy() { return S.me && S.me.policy ? S.me.policy : (S.welcome && S.welcome.policy ? S.welcome.policy : {}); }

  function renderHeader() {
    if (TV) return;
    var c = character();
    var name = c && c.name ? c.name : (S.welcome && S.welcome.seat ? S.welcome.seat.name : (S.token ? "Player" : "Pick your character"));
    $("who-name").textContent = name;
    var sh = sheet();
    var sub = [sh.classes, sh.species].filter(function (x) { return !!x; }).join(" · ");
    if (S.me && !S.me.on_map) sub = (sub ? sub + " · " : "") + "not on this map";
    $("who-sub").textContent = sub;
    var pill = $("hp-pill");
    if (c && typeof c.hp === "number") {
      pill.classList.remove("hidden");
      pill.textContent = "♥ " + c.hp + "/" + c.hp_max + (c.hp_temp > 0 ? " +" + c.hp_temp : "");
      var f = c.hp_max > 0 ? c.hp / c.hp_max : 1;
      pill.className = f < 0.25 ? "low" : (f < 0.5 ? "mid" : "");
    } else {
      pill.classList.add("hidden");
    }
    $("btn-msg").classList.toggle("hidden", !S.welcome || !S.welcome.seat);
    document.title = name + " · Interactive Tabletop";
  }

  // What is left of the turn: action, bonus action, reaction (struck out once used) and the feet of movement.
  function turnPips(banner, t, mine) {
    if (!t) return;
    var box = add(banner, el("span", "pips"));
    var pip = function (label, used, tip) { var p = add(box, el("span", "pip" + (used ? " used" : ""), label)); p.title = tip; };
    if (mine) {
      var atk = t.per_action > 1 && t.attacks > 0 && t.attacks < t.per_action ? " " + t.attacks + "/" + t.per_action : "";
      pip("Action" + atk, t.action && t.attacks >= t.per_action || (t.action && t.attacks === 0), "Your action");
      pip("Bonus", t.bonus, "Your bonus action");
    }
    pip("Reaction", t.reaction, "Your reaction, back at the start of your turn");
    if (mine) pip(t.left + " ft", t.left <= 0, "Movement left this turn (speed " + t.speed + " ft)");
  }

  function renderMapUi() {
    var st = S.state, me = S.me;
    var banner = $("turn-banner");
    banner.className = "hidden";
    if (me && me.locked && !TV) {
      banner.className = "next";
      banner.textContent = "The DM has paused your phone";
    } else if (st && st.combat_started) {
      if (me && me.my_turn) { banner.className = "mine"; banner.textContent = "Your turn!"; turnPips(banner, me.turn, true); }
      else if (me && me.next_up) { banner.className = "next"; banner.textContent = "You're next · Round " + (st.round_number || 1); }
      else {
        var who = activeName();
        banner.className = "";
        banner.textContent = "Round " + (st.round_number || 1) + (who ? " · " + who : "");
      }
      if (me && !me.my_turn) turnPips(banner, me.turn, false);
    }
    var strip = $("init-strip");
    clear(strip);
    var order = st && st.combat_started ? (st.initiative_order || []) : [];
    strip.classList.toggle("hidden", order.length === 0);
    var mine = me && me.creature_id;
    order.forEach(function (c) {
      var cls = "chip" + (c.id === st.active_creature_id ? " active" : "") + (c.id === mine ? " me" : "") +
        ((c.conditions || []).indexOf("Dead") >= 0 ? " dead" : "");
      var chip = add(strip, el("div", cls));
      add(chip, el("span", "ipip" + (c.is_player ? " pc" : (c.ally ? " ally" : ""))));
      add(chip, el("span", "nm", c.name));
      if (c.initiative !== null && c.initiative !== undefined) add(chip, el("span", "muted", Math.round(c.initiative)));
    });
    if (TV && strip.dataset.shown !== String(order.length > 0)) { strip.dataset.shown = String(order.length > 0); board.fit(); }
    if (TV) {
      // A long fight first gets smaller chips; a longer one scrolls to keep the active one in view.
      strip.classList.remove("dense");
      if (strip.scrollHeight > strip.clientHeight + 1) strip.classList.add("dense");
    }
    var active = strip.querySelector(".chip.active");
    if (active) {
      // Scrolled inside the strip only (the TV's list runs down the side, the phone's along the bottom).
      if (TV) strip.scrollTop = Math.max(0, active.offsetTop - (strip.clientHeight - active.offsetHeight) / 2);
      else strip.scrollLeft = Math.max(0, active.offsetLeft - (strip.clientWidth - active.offsetWidth) / 2);
    }
    var note = $("map-note");
    var noMap = !st || !(st.map_width_sq > 0);
    note.classList.toggle("hidden", !noMap && !(me && !me.on_map && !TV));
    if (noMap) note.textContent = "Waiting for the DM to open a map…";
    else if (me && !me.on_map) note.textContent = (character() ? character().name : "Your character") + " is not on this map.";
    $("btn-me").disabled = !(me && me.creature_id);
    emit("mapui");
    stripRoom();
  }

  function activeName() {
    var st = S.state;
    if (!st || !st.active_creature_id) return "";
    var list = st.creatures || [];
    for (var i = 0; i < list.length; i++) if (list[i].id === st.active_creature_id) return list[i].name;
    return "";
  }

  $("btn-me").addEventListener("click", function () {
    if (S.me && S.me.creature_id && !board.centerOn(S.me.creature_id)) toast("Your token is not on the map.", "warn");
  });
  $("btn-fit").addEventListener("click", function () { board.fit(); });

  function showTab(name) {
    S.tab = name;
    Array.prototype.forEach.call(document.querySelectorAll("#tabs button"), function (b) {
      b.classList.toggle("active", b.getAttribute("data-tab") === name);
    });
    ["map", "sheet", "spells", "dice", "handouts"].forEach(function (t) {
      $("pane-" + t).classList.toggle("active", t === name);
    });
    board.setVisible(name === "map" && !document.hidden);
    stripRoom();
    if (name === "dice") updateDice();
    if (name === "sheet") renderSheet();
    if (name === "handouts") renderHandouts();
    emit("tab", name);
  }
  Array.prototype.forEach.call(document.querySelectorAll("#tabs button"), function (b) {
    b.addEventListener("click", function () { showTab(b.getAttribute("data-tab")); });
  });

  // sheet.js draws the Character tab.
  function renderSheet() { if (!TV && App.renderSheet) App.renderSheet(); }

  function abilityName(id) {
    return { STR: "Strength", DEX: "Dexterity", CON: "Constitution", INT: "Intelligence", WIS: "Wisdom", CHA: "Charisma" }[id] || id;
  }

  function ordinal(n) {
    var s = ["th", "st", "nd", "rd"], v = n % 100;
    return n + (s[(v - 20) % 10] || s[v] || s[0]);
  }

  // Advantage or Disadvantage the rules give a d20 roll: {mode: "adv" | "dis" | "", why: ["Poisoned", ...]} from the
  // character's conditions and, for an attack, the target's ({target, dist, long}). Both cancel out.
  var ATTACKER_DIS = ["Blinded", "Frightened", "Poisoned", "Prone", "Restrained"];
  var TARGET_ADV = ["Blinded", "Paralyzed", "Petrified", "Restrained", "Stunned", "Unconscious"];
  function advHint(kind, key, opts) {
    opts = opts || {};
    var mine = ((character() || {}).conditions || []), adv = [], dis = [];
    var has = function (list, n) { return list.indexOf(n) >= 0; };
    if (kind === "attack") {
      mine.forEach(function (n) { if (has(ATTACKER_DIS, n)) dis.push("you are " + n); });
      if (has(mine, "Invisible")) adv.push("you are Invisible");
      var t = opts.target, tc = (t && t.conditions) || [];
      tc.forEach(function (n) { if (has(TARGET_ADV, n)) adv.push(t.name + " is " + n); });
      if (has(tc, "Invisible")) dis.push(t.name + " is Invisible");
      if (has(tc, "Prone")) (opts.dist <= 5 ? adv : dis).push(t.name + " is Prone" + (opts.dist <= 5 ? "" : " and you are not next to it"));
      if (opts.long) dis.push("long range");
    } else if (kind === "skill" || kind === "ability" || kind === "initiative") {
      ["Poisoned", "Frightened"].forEach(function (n) { if (has(mine, n)) dis.push("you are " + n); });
      if (kind === "initiative" && has(mine, "Invisible")) adv.push("you are Invisible");
    } else if (kind === "save" && key === "DEX" && has(mine, "Restrained")) {
      dis.push("you are Restrained");
    }
    var mode = adv.length && !dis.length ? "adv" : (dis.length && !adv.length ? "dis" : "");
    return { mode: mode, why: adv.concat(dis) };
  }
  function advNote(h) {
    if (!h.why.length) return "";
    return (h.mode === "adv" ? "▲ Advantage: " : h.mode === "dis" ? "▼ Disadvantage: " : "Advantage and Disadvantage cancel out: ") + h.why.join(", ") + ".";
  }

  // The roll sheet: Advantage, who sees it, the table's roll or a real d20. [opts]: rid (the DM's request: its
  // visibility, no real dice when blind), death (a death save: no Advantage), note.
  function openRoll(title, check, mod, opts) {
    opts = opts || {};
    var blind = opts.vis === "blind";
    var panel = openSheet(title + (check.kind === "death" ? "" : " " + signed(mod)), "roll");
    if (opts.note) add(panel, el("p", "muted", opts.note));
    var hint = check.kind === "death" ? { mode: "", why: [] } : advHint(check.kind, check.key);
    var adv = hint.mode;
    if (check.kind !== "death") {
      var segA = segment(panel, [["adv", "Advantage"], ["", "Normal"], ["dis", "Disadvantage"]], adv, function (v) { adv = v; });
      segA.style.marginBottom = "8px";
      if (hint.why.length) add(panel, el("p", "muted advnote", advNote(hint)));
    }
    if (opts.rid) add(panel, el("p", "muted", { public: "Everyone sees the result.", dm: "Only the DM sees the result.",
      blind: "A blind roll: the table rolls it and only the DM sees the result." }[opts.vis] || ""));
    else visSegment(panel);
    var extra = function (m) { if (opts.rid) m.rid = opts.rid; return m; };
    var go = add(panel, button("primary", "🎲 Roll " + title, function () {
      rollAction(extra({ check: check, adv: adv }));
      closeSheet();
    }));
    go.style.width = "100%";
    go.style.marginTop = "10px";
    if (blind) return;
    var phys = add(panel, el("div", "row"));
    var inp = add(phys, el("input"));
    inp.type = "number";
    inp.inputMode = "numeric";
    inp.min = "1";
    inp.max = "20";
    inp.placeholder = "Rolled a real d20? e.g. 14";
    inp.className = "grow";
    add(phys, button("ghost", "Send", function () {
      var v = parseInt(inp.value, 10);
      if (!(v >= 1 && v <= 20)) { toast("Type the number the d20 shows (1–20).", "warn"); return; }
      rollAction(extra({ check: check, adv: adv, manual: { d20: v } }));
      closeSheet();
    }));
  }

  function rollAction(extra) {
    if (!S.welcome) { toast("Not connected — the roll waits until the table answers.", "warn"); }
    var msg = { t: "roll", vis: S.vis };
    for (var k in extra) msg[k] = extra[k];
    S.rolling = true;
    act(msg);
    updateDice();
  }

  function segment(parent, options, value, onPick) {
    var seg = add(parent, el("div", "seg"));
    options.forEach(function (o) {
      var b = add(seg, button(o[0] === value ? "on" : "", o[1], function () {
        Array.prototype.forEach.call(seg.children, function (x) { x.classList.remove("on"); });
        b.classList.add("on");
        onPick(o[0]);
      }));
      b.dataset.v = o[0];
    });
    return seg;
  }

  function syncSegment(seg, value) {
    if (!seg) return;
    Array.prototype.forEach.call(seg.children, function (b) { b.classList.toggle("on", b.dataset.v === value); });
  }

  function rollVis() { return S.welcome && S.welcome.policy ? S.welcome.policy.roll_vis : ["public", "dm"]; }

  function visSegment(parent) {
    var allowed = rollVis();
    var opts = [["public", "👁 Everyone sees it"], ["dm", "🔒 DM only"]].filter(function (o) { return allowed.indexOf(o[0]) >= 0; });
    return segment(parent, opts, S.vis, function (v) { S.vis = v; });
  }

  // The Dice tab is built once; rolls at the table and taps only update it, so what the player types stays.
  var dice = null;

  function buildDice() {
    if (TV) return;
    var root = $("dice");
    var d = dice = {};
    d.requests = add(root, el("div", "reqcards"));
    d.result = add(card(root), el("div", "result"));

    var dc = card(root, "Dice");
    var grid = add(dc, el("div", "dgrid"));
    d.dies = [4, 6, 8, 10, 12, 20, 100].map(function (n) {
      var b = add(grid, button("", "d" + n, function () { S.die = n; updateDice(); }));
      b.dataset.die = String(n);
      return b;
    });
    var row = add(dc, el("div", "row"));
    d.count = stepper(row, "Dice", 1, 10, function () { return S.count; }, function (v) { S.count = v; updateDice(); });
    d.mod = stepper(row, "Bonus", -10, 20, function () { return S.mod; }, function (v) { S.mod = v; updateDice(); });
    d.advRow = add(dc, el("div", "row"));
    d.adv = segment(d.advRow, [["adv", "Adv."], ["", "Normal"], ["dis", "Dis."]], S.adv, function (v) { S.adv = v; updateDice(); });
    d.adv.classList.add("grow");
    d.visRow = add(dc, el("div", "row"));
    d.go = add(dc, button("primary", "", function () { rollAction({ expr: diceExpr() }); }));
    d.go.style.width = "100%";
    d.go.style.marginTop = "10px";

    var cc = card(root, "Your own expression");
    var crow = add(cc, el("div", "row"));
    var inp = d.expr = add(crow, el("input", "grow"));
    inp.type = "text";
    inp.placeholder = "e.g. 2d6+3 or 4d6kh3";
    inp.autocapitalize = "off";
    inp.spellcheck = false;
    add(crow, button("ghost", "Roll", function () {
      var v = inp.value.trim();
      if (v) rollAction({ expr: v });
    }));
    inp.addEventListener("keydown", function (e) { if (e.key === "Enter" && inp.value.trim()) rollAction({ expr: inp.value.trim() }); });

    var pc = card(root, "Rolled real dice?");
    var prow = add(pc, el("div", "row"));
    var tot = d.total = add(prow, el("input", "grow"));
    tot.type = "number";
    tot.inputMode = "numeric";
    tot.placeholder = "I rolled… (total)";
    add(prow, button("ghost", "Send", function () {
      var v = parseInt(tot.value, 10);
      if (isNaN(v)) { toast("Type the total you rolled.", "warn"); return; }
      rollAction({ expr: diceExpr(), manual: { total: v } });
    }));
    add(pc, el("div", "muted", "Uses the dice picked above as the label; the visibility setting applies too."));

    d.hist = add(card(root, "Rolls at the table"), el("ul", "hist"));
    updateDice();
  }

  function updateDice() {
    if (TV || !dice) return;
    var d = dice, r = S.lastRoll;
    clear(d.result);
    if (S.rolling) add(d.result, el("div", "tot", "…"));
    else if (r && r.blind) {
      add(d.result, el("div", "tot", "🙈"));
      add(d.result, el("div", "how", (r.label || "Roll") + " · blind: only the DM sees the result"));
    } else if (r) {
      add(d.result, el("div", "tot" + (r.crit ? " crit" : (r.fumble ? " fumble" : "")), r.total));
      add(d.result, el("div", "how", [r.label, r.expr, r.detail].filter(Boolean).join(" · ") + (r.vis === "dm" ? " · DM only" : "")));
    } else add(d.result, el("div", "how", "Pick dice and roll. The table rolls them, so everyone can trust the result."));

    d.dies.forEach(function (b) { b.classList.toggle("on", Number(b.dataset.die) === S.die); });
    d.count.textContent = String(S.count);
    d.mod.textContent = signed(S.mod);
    d.advRow.classList.toggle("hidden", S.die !== 20);
    syncSegment(d.adv, S.adv);
    var allowed = rollVis().join();
    if (d.visKey !== allowed) {
      clear(d.visRow);
      visSegment(d.visRow).classList.add("grow");
      d.visKey = allowed;
    }
    syncSegment(d.visRow.firstChild, S.vis);
    d.go.textContent = "🎲 Roll " + diceExpr();

    clear(d.hist);
    if (!S.history.length) add(d.hist, el("li", "muted", "No rolls yet."));
    S.history.forEach(function (ev) {
      var mine = ev.by && ev.by.seat === mySeat();
      var li = add(d.hist, el("li", mine ? "mine" : ""));
      var who = add(li, el("div", "who"));
      add(who, el("div", "n", (ev.by ? ev.by.name : "") + " · " + (ev.label || ev.expr || "roll")));
      add(who, el("div", "d", ev.blind ? "blind: only the DM sees the result" : [ev.expr, ev.detail].filter(Boolean).join(" · ") +
        (ev.vis === "dm" ? " · DM only" : "") + (ev.manual ? " · real dice" : "") +
        (typeof ev.dc === "number" ? " · DC " + ev.dc + (ev.success ? " ✓" : " ✗") : "")));
      add(li, el("div", "t" + (ev.crit ? " crit" : (ev.fumble ? " fumble" : "")), ev.blind ? "?" : ev.total));
    });
    emit("dice", d);
  }

  function diceExpr() {
    var d = S.count + "d" + S.die;
    if (S.die === 20 && S.count === 1 && S.adv) d = (S.adv === "adv" ? "2d20kh1" : "2d20kl1");
    return d + (S.mod ? (S.mod > 0 ? "+" + S.mod : String(S.mod)) : "");
  }

  // −/+ around a value; returns the value's element.
  function stepper(parent, label, lo, hi, get, set) {
    var s = add(parent, el("div", "step grow"));
    add(s, el("span", "muted", label));
    add(s, button("", "−", function () { set(Math.max(lo, get() - 1)); }));
    var v = add(s, el("span", "v"));
    add(s, button("", "+", function () { set(Math.min(hi, get() + 1)); }));
    return v;
  }

  // Handouts the DM shows: the ones for everyone come with the state, the player's own with "me"; newest first ("order"
  // grows with every showing, also within one second).
  function handoutList() {
    var out = [], seen = {};
    [S.me && S.me.handouts, S.publicH].forEach(function (list) {
      (list || []).forEach(function (h) {
        if (h && h.hid && !seen[h.hid]) { seen[h.hid] = true; out.push(h); }
      });
    });
    out.sort(function (a, b) { return ((b.order || 0) - (a.order || 0)) || ((b.at || 0) - (a.at || 0)); });
    return out;
  }

  function findHandout(hid) {
    for (var i = 0; i < S.handouts.length; i++) if (S.handouts[i].hid === hid) return S.handouts[i];
    return null;
  }

  function handoutSig(h) { return h ? [h.hid, h.at, h.order, h.title, h.text, h.image || ""].join("|") : ""; }

  function syncHandouts() {
    S.handouts = handoutList();
    if (TV) {
      // The TV shows the newest handout for everyone until the DM stops it.
      var top = S.handouts[0] || null;
      if (!top) closeHandout();
      else if (handoutSig(top) !== S.openSig) openHandout(top.hid);
      return;
    }
    var open = findHandout(S.openH);
    if (S.openH && !open) closeHandout();
    else if (open && handoutSig(open) !== S.openSig) openHandout(open.hid);
    if (S.pendingH && findHandout(S.pendingH)) {
      var hid = S.pendingH;
      S.pendingH = "";
      openHandout(hid);
    }
    var tab = $("tab-handouts");
    tab.classList.toggle("hidden", S.handouts.length === 0);
    if (!S.handouts.length && S.tab === "handouts") showTab("map");
    var unseen = S.handouts.filter(function (h) { return !S.seenH[h.hid]; }).length;
    var badge = $("ho-badge");
    badge.textContent = String(unseen);
    badge.classList.toggle("hidden", unseen === 0);
    whenStill("handouts", renderHandouts);
  }

  function renderHandouts() {
    if (TV) return;
    var root = $("handouts");
    clear(root);
    if (!S.handouts.length) { add(root, el("p", "muted", "No handouts right now.")); return; }
    S.handouts.forEach(function (h) {
      var b = add(root, button("hcard" + (S.seenH[h.hid] ? "" : " new"), null, function () { openHandout(h.hid); }));
      if (h.image) {
        var img = add(b, el("img"));
        img.alt = "";
        img.src = h.image;
      } else add(b, el("div", "hico", "📜"));
      var txt = add(b, el("div", "grow"));
      add(txt, el("div", "t", h.title || "Handout"));
      if (h.text) add(txt, el("div", "x", h.text));
      else if (h.image) add(txt, el("div", "x", "Picture — tap to open"));
    });
    add(root, el("p", "muted", "Handouts stay here while the DM shows them."));
  }

  function openHandout(hid) {
    var h = findHandout(hid);
    if (!h) return;
    S.openH = hid;
    S.openSig = handoutSig(h);
    S.seenH[hid] = true;
    var root = $("handout");
    clear(root);
    root.classList.remove("hidden");
    var panel = add(root, el("div", "hpanel"));
    var head = add(panel, el("div", "hhead"));
    add(head, el("h2", "", h.title || "Handout"));
    if (!TV) add(head, button("close", "✕", closeHandout));
    var body = add(panel, el("div", "hbody"));
    if (h.image) {
      var img = add(body, el("img", "himg"));
      img.alt = h.title || "";
      img.src = h.image;
      if (TV) img.addEventListener("load", fitTv);
      else {
        img.addEventListener("click", function () { img.classList.toggle("zoom"); });
        add(body, el("div", "hhint", "Tap the picture to zoom"));
      }
    }
    if (h.text) add(body, el("div", "htext", h.text));
    if (TV) fitTv();
    if (!TV) {
      var badge = $("ho-badge");
      var unseen = S.handouts.filter(function (x) { return !S.seenH[x.hid]; }).length;
      badge.textContent = String(unseen);
      badge.classList.toggle("hidden", unseen === 0);
      renderHandouts();
    }
  }

  function closeHandout() {
    S.openH = "";
    S.openSig = "";
    stopTvScroll();
    var root = $("handout");
    root.classList.add("hidden");
    clear(root);
  }

  // The TV has no input: a caption leaves the picture at least half the screen, a long text gets smaller (down to
  // TV_FONT_MIN) until it fits, and what still does not fit scrolls slowly by itself, pausing at both ends.
  var TV_FONT_MAX = 28, TV_FONT_MIN = 16, TV_PAUSE_MS = 4000, TV_SCROLL_PX_S = 24;
  function fitTv() {
    stopTvScroll();
    var body = document.querySelector("#handout .hbody");
    if (!body) return;
    var text = body.querySelector(".htext"), img = body.querySelector(".himg");
    var over = function () { return body.scrollHeight - body.clientHeight > 1; };
    if (img && text) {
      img.style.maxHeight = "";
      var extra = body.scrollHeight - body.clientHeight;
      if (extra > 0) img.style.maxHeight = Math.max(body.clientHeight * 0.5, img.getBoundingClientRect().height - extra) + "px";
    }
    if (text) {
      text.style.fontSize = TV_FONT_MAX + "px";
      if (over()) {
        var lo = TV_FONT_MIN, hi = TV_FONT_MAX;
        while (hi - lo > 1) {
          var mid = (lo + hi) >> 1;
          text.style.fontSize = mid + "px";
          if (over()) hi = mid; else lo = mid;
        }
        text.style.fontSize = lo + "px";
      }
    }
    if (over()) startTvScroll(body);
  }

  function startTvScroll(body) {
    var t0 = Date.now();
    S.tvScroll = setInterval(function () {
      if (!body.isConnected) { stopTvScroll(); return; }
      var max = body.scrollHeight - body.clientHeight, t = Date.now() - t0, run = max / TV_SCROLL_PX_S * 1000;
      if (t < TV_PAUSE_MS) body.scrollTop = 0;
      else if (t < TV_PAUSE_MS + run) body.scrollTop = (t - TV_PAUSE_MS) / 1000 * TV_SCROLL_PX_S;
      else if (t < 2 * TV_PAUSE_MS + run) body.scrollTop = max;
      else t0 = Date.now();
    }, 50);
  }

  function stopTvScroll() {
    if (S.tvScroll) clearInterval(S.tvScroll);
    S.tvScroll = 0;
  }

  // The initiative strip sits above the turn bar, however many rows the bar takes; the toasts above both.
  function stripRoom() {
    if (TV) return;
    var stripEl = $("init-strip"), barEl = $("turnbar");
    var strip = !stripEl.classList.contains("hidden");
    var bar = !barEl.classList.contains("hidden");
    stripEl.style.bottom = bar && barEl.offsetHeight > 0 ? (barEl.offsetHeight + 18) + "px" : "";
    document.body.classList.toggle("strip-on", S.tab === "map" && strip);
    document.body.classList.toggle("bar-on", S.tab === "map" && bar);
    var top = $("tabs").getBoundingClientRect().top;
    if (S.tab === "map") {
      if (bar) top = Math.min(top, barEl.getBoundingClientRect().top);
      if (strip) top = Math.min(top, stripEl.getBoundingClientRect().top);
      if (!$("aimbar").classList.contains("hidden")) top = Math.min(top, $("aimbar").getBoundingClientRect().top);
    }
    if (top > 0) document.body.style.setProperty("--toast-bottom", Math.round(window.innerHeight - top + 8) + "px");
  }
  window.addEventListener("resize", function () { stripRoom(); });

  // A phone without a link: the characters on the map that have no phone yet; the DM allows one.
  function renderLobby(m) {
    var box = $("lobby");
    clear(box);
    box.classList.remove("hidden");
    var panel = add(box, el("div", "box"));
    add(panel, el("h2", "", "Who do you play?"));
    if (m.denied) add(panel, el("p", "warn", "The DM said no to that one. Ask the DM, or pick another."));
    if (m.gone) add(panel, el("p", "warn", "That character's own phone joined meanwhile. Ask the DM, or pick another."));
    if (S.claimed) {
      add(panel, el("p", "", "Waiting for the DM to let this phone play " + S.claimed + "…"));
      return;
    }
    var list = m.seats || [];
    if (!list.length) {
      add(panel, el("p", "muted", "Every character here already has a phone. Ask the DM for your link or QR code."));
      return;
    }
    add(panel, el("p", "muted", "Pick your character; the DM confirms it on the laptop."));
    list.forEach(function (s) {
      // Names repeat ("Elf Cleric"): the token and the player tell them apart.
      var b = add(panel, button("ghost pick", null, function () {
        S.claimed = s.name;
        act({ t: "claim", seat: s.id, cb: function (a) {
          if (!a.ok) { S.claimed = ""; renderLobby(S.lobby || m); }
          return false;
        } });
        renderLobby(m);
      }));
      var img = add(b, el("img"));
      img.alt = "";
      if (s.creature) img.src = "/token/" + encodeURIComponent(s.creature);
      else img.classList.add("hidden");
      var t = add(b, el("div", "grow"));
      add(t, el("div", "nm", s.name));
      if (s.player) add(t, el("div", "pl", "Player: " + s.player));
    });
  }
  function hideLobby() { $("lobby").classList.add("hidden"); S.claimed = ""; }

  // The DM allowed this phone: the key is the link from now on (a bookmark keeps it).
  function paired(m) {
    if (!m.k) return;
    store.set("itp.k", m.k);
    try { history.replaceState(null, "", "/play#k=" + m.k); } catch (e) { /* older browsers */ }
    toast("You play " + (m.seat && m.seat.name ? m.seat.name : "your character") + " now.", "good");
    S.token = m.k;
    hideLobby();
  }

  var meta = document.querySelector("meta[name=app-version]");
  var App = window.App = {
    version: meta ? meta.getAttribute("content") : "", overlay: overlay, hideOverlay: hideOverlay,
    S: S, TV: TV, on: on, emit: emit, act: act, toast: toast, vibrate: vibrate, el: el, add: add, clear: clear, signed: signed,
    button: button, card: card, segment: segment, syncSegment: syncSegment, openSheet: openSheet, closeSheet: closeSheet,
    whenStill: whenStill, sheetKind: sheetKind, openRoll: openRoll, advHint: advHint, advNote: advNote, condInfo: condInfo, character: character, sheet: sheet, policy: policy,
    abilityName: abilityName, ordinal: ordinal, board: board, renderMapUi: renderMapUi, renderHeader: renderHeader,
    showTab: showTab, mySeat: mySeat, stripRoom: stripRoom, renderSheet: null, $: $
  };

  $("btn-msg").addEventListener("click", function () { emit("messages"); });

  function start() {
    if (TV) {
      document.title = "Table view · Interactive Tabletop";
      window.addEventListener("resize", function () { if (S.openH) fitTv(); });
    }
    renderSheet();
    buildDice();
    renderMapUi();
    renderHeader();
    connect();
  }
  // After sheet.js, actions.js and photo.js registered their parts.
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start);
  else setTimeout(start, 0);
})();
