"use strict";
// The player's table actions: the turn bar (Attack in a fight; End turn, Ready, Delay; initiative and death saves when they are due), the
// DM's roll requests in the bar under the header, messages with the DM, and pings (a long press on the map).
(function () {
  var A = window.App;
  if (!A) return;
  var S = A.S, el = A.el, add = A.add, clear = A.clear, button = A.button;
  var MAX_MESSAGES = 40;
  // They take no actions, so they cannot ready or delay one.
  var INCAPACITATING = ["Incapacitated", "Paralyzed", "Petrified", "Stunned", "Unconscious"];
  var flash = "";
  var reqOpen = false;

  // Pings are for everyone, the TV too.
  A.on("event", function (ev, fresh) {
    if (ev.kind === "ping") {
      if (fresh) A.board.ping(ev.cell, ev.by ? ev.by.name : "", ev.by && ev.by.seat === A.mySeat());
      return;
    }
    if (A.TV) return;
    if (ev.kind === "roll_request" && fresh) {
      // The bar under the header shows it (and flashes); a toast only while a sheet or the photo covers the bar.
      flash = ev.rid || "";
      if (document.body.classList.contains("sheet-on") || document.body.classList.contains("photo-on"))
        A.toast("🎲 The DM asks: " + ev.label + (typeof ev.dc === "number" ? " (DC " + ev.dc + ")" : ""), "warn", 6000);
      A.vibrate([40, 40, 40]);
    } else if (ev.kind === "proposal" && fresh) {
      A.toast(ev.text || "", ev.status === "approved" ? "good" : "warn", 5000);
    } else if (ev.kind === "whisper") {
      S.messages.push({ from: ev.from, text: ev.text, mine: !!ev.mine, seq: ev.seq });
      if (S.messages.length > MAX_MESSAGES) S.messages.shift();
      var reading = A.sheetKind() === "messages";
      if (fresh && !ev.mine) {
        if (!reading) {
          A.toast("✉ " + ev.from + ": " + ev.text, "", 7000, openMessages);
          S.unread += 1;
        }
        A.vibrate(40);
      }
      if (reading) openMessages();
      badge();
    }
  });

  A.on("longpress", function (cell) {
    if (!S.me || S.me.locked) return;
    A.act({ t: "ping", cell: cell });
  });

  A.on("me", function () { renderBar(); renderTurnBar(); });
  A.on("state", function () { renderTurnBar(); });
  A.on("mapui", function () { renderTurnBar(); });
  A.on("welcome", function () { renderBar(); badge(); });
  A.on("messages", function () { openMessages(); });

  // The bar under the header: the DM's open roll requests; several fold into the newest and "＋N more".
  function renderBar() {
    var bar = A.$("reqbar");
    clear(bar);
    if (A.TV || !S.me) { bar.classList.add("hidden"); return; }
    var reqs = S.me.requests || [];
    if (reqs.length < 2) reqOpen = false;
    (reqOpen ? reqs : reqs.slice(-1)).forEach(function (q) {
      var row = add(bar, el("div", "req" + (q.rid === flash ? " new" : "")));
      var t = add(row, el("div", "grow"));
      add(t, el("div", "what", "🎲 The DM asks: " + q.label + (typeof q.dc === "number" ? " (DC " + q.dc + ")" : "")));
      var how = { public: "everyone sees the result", dm: "only the DM sees the result", blind: "blind: only the DM sees the result" }[q.vis];
      add(t, el("div", "how", [q.note, how].filter(Boolean).join(" · ")));
      add(row, button("primary small", "Roll", function () { answer(q); }));
    });
    if (reqs.length > 1) {
      add(bar, button("more", reqOpen ? "▴ Fewer" : "＋" + (reqs.length - 1) + " more ▾", function () {
        reqOpen = !reqOpen;
        renderBar();
      }));
    }
    if (reqs.some(function (q) { return q.rid === flash; })) flash = "";
    bar.classList.toggle("hidden", reqs.length === 0);
  }

  function answer(q) {
    var sh = A.sheet();
    var mod = 0;
    var title = q.label;
    if (q.kind === "skill") (sh.skills || []).forEach(function (s) { if (s.id === q.key) mod = s.bonus; });
    if (q.kind === "ability" || q.kind === "save") (sh.abilities || []).forEach(function (a) { if (a.id === q.key) mod = q.kind === "save" ? a.save : a.mod; });
    A.openRoll(title, { kind: q.kind, key: q.key }, mod, { rid: q.rid, vis: q.vis, note: q.note });
  }

  // On the map: what the player can do now (End turn, Ready, Delay on the own turn; initiative and the death save when
  // due). A character down or incapacitated only rolls its death save and ends its turn.
  function renderTurnBar() {
    var bar = A.$("turnbar");
    clear(bar);
    var me = S.me, st = S.state, c = A.character();
    var show = false;
    if (!A.TV && me && c && !me.locked) {
      if (c.initiative && c.initiative.pending) {
        add(bar, button("primary", "🎲 Roll initiative", function () { A.openInitiative(); }));
        show = true;
      }
      if (me.death_save === "due") {
        add(bar, button("primary", "💀 Death save", function () { A.openDeathSave(); }));
        show = true;
      }
      // Off their turn (an opportunity attack) the sheet's Attacks card still opens it.
      if (st && st.combat_started && me.my_turn && A.canAttack && A.canAttack()) {
        add(bar, button("primary", "⚔ Attack", function () { A.openAttack(); }));
        show = true;
      }
      if (st && st.combat_started && me.my_turn && A.policy().turn !== "off") {
        add(bar, button("primary", "End turn", endTurn));
        var down = c.hp <= 0 || (c.conditions || []).some(function (x) { return INCAPACITATING.indexOf(x) >= 0; });
        if (!down) {
          add(bar, button("ghost", "Ready…", openReady));
          add(bar, button("ghost", "Delay", function () {
            A.act({ t: "end_turn", delay: true, cb: function (a) { if (a.ok) A.toast("You delay; the DM knows.", ""); return false; } });
          }));
        }
        show = true;
      }
    }
    bar.classList.toggle("hidden", !show);
    A.stripRoom();
  }

  function endTurn() {
    A.act({ t: "end_turn" });
  }

  function openReady() {
    var panel = A.openSheet("Ready an action", "ready");
    add(panel, el("p", "muted", "Your turn ends now; when it happens, you act. The DM sees what you wrote."));
    var inp = add(panel, el("input", ""));
    inp.type = "text";
    inp.maxLength = 120;
    inp.placeholder = "When … I …  (e.g. a goblin comes through the door, I shoot it)";
    var go = add(panel, button("primary", "Ready it and end my turn", function () {
      var text = inp.value.trim();
      if (!text) { A.toast("Say what you ready.", "warn"); return; }
      A.act({ t: "end_turn", ready: text });
      A.closeSheet();
    }));
    go.style.width = "100%";
    go.style.marginTop = "10px";
    setTimeout(function () { inp.focus(); }, 50);
  }

  // Messages with the DM: only the DM reads the player's, only this phone the DM's answers. Opened again when one
  // arrives: what the player is typing stays.
  function openMessages() {
    var old = A.sheetKind() === "messages" ? document.querySelector("#rollsheet textarea") : null;
    var draft = old ? old.value : "";
    var typing = !!old && document.activeElement === old;
    var panel = A.openSheet("✉ Messages with the DM", "messages");
    S.unread = 0;
    badge();
    var list = add(panel, el("div", "msgs"));
    if (!S.messages.length) add(list, el("div", "muted", "Only the DM reads what you send here; nobody else at the table sees it."));
    S.messages.forEach(function (m) {
      var b = add(list, el("div", "msg" + (m.mine ? " mine" : "")));
      add(b, el("div", "from", m.mine ? "You" : m.from));
      add(b, el("div", "text", m.text));
    });
    var ta = add(panel, el("textarea", "notes short"));
    ta.maxLength = 500;
    ta.rows = 3;
    ta.placeholder = "A message only the DM sees";
    ta.value = draft;
    if (typing) ta.focus();
    // Cleared at once: the echo of the message re-opens this sheet before the answer comes.
    var send = add(panel, button("primary", "Send to the DM", function () {
      var text = ta.value.trim();
      if (!text) return;
      ta.value = "";
      A.act({ t: "whisper", text: text, cb: function (a) {
        var box = document.querySelector("#rollsheet textarea");
        if (!a.ok && box && !box.value) box.value = text;
        return false;
      } });
    }));
    send.style.width = "100%";
    send.style.marginTop = "8px";
    list.scrollTop = list.scrollHeight;
  }

  function badge() {
    var b = A.$("btn-msg");
    b.textContent = S.unread > 0 ? "✉ " + S.unread : "✉";
    b.classList.toggle("unread", S.unread > 0);
  }
})();
