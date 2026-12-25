"use strict";
// Attacks from the phone: "⚔ Attack" in the turn bar on the player's turn (and the sheet's Attacks card) first asks for a
// tap on the target on the map (rings: green in reach, amber long range, red out of reach), then the sheet picks the
// attack (one that reaches), Advantage or Disadvantage and optionally the real dice; its list of targets stays. The table rolls against the target's AC; everyone sees hit or miss, the DM applies the
// damage (or it lands at once, as the DM set it).
(function () {
  var A = window.App;
  if (!A) return;
  var S = A.S, el = A.el, add = A.add, clear = A.clear, button = A.button, card = A.card;
  var FEET = 5;
  // adv is preselected from the situation until the player picks it (touched).
  var pick = { key: "", target: "", adv: "", touched: false };
  var targeting = false;

  function attacks() { return A.sheet().attacks || []; }
  function allowed() { return (A.policy().attacks || "off") !== "off"; }

  function canAttack() {
    var me = S.me, c = A.character();
    return !A.TV && !!me && me.on_map && !me.locked && !!c && c.hp > 0 && allowed() && attacks().length > 0;
  }
  A.canAttack = canAttack;

  function myCreature() {
    var id = S.me ? S.me.creature_id : null;
    var list = (S.state && S.state.creatures) || [];
    for (var i = 0; i < list.length; i++) if (list[i].id === id) return list[i];
    return null;
  }

  function cells(c) {
    var n = Math.max(1, Math.round(c.footprint || 1)), p = c.position || [0, 0], out = [];
    for (var x = 0; x < n; x++) for (var y = 0; y < n; y++) out.push([p[0] + x, p[1] + y]);
    return out;
  }

  // Feet between the nearest squares (diagonals 5 ft, as reach counts them).
  function distance(a, b) {
    var best = 1e9;
    cells(a).forEach(function (p) {
      cells(b).forEach(function (q) { best = Math.min(best, Math.max(Math.abs(p[0] - q[0]), Math.abs(p[1] - q[1]))); });
    });
    return best * FEET;
  }

  function reachOf(o, d) {
    if (o.kind === "melee") {
      var r = Math.max(FEET, o.reach || FEET);
      return d <= r ? "" : "out of reach (" + r + " ft)";
    }
    var rg = o.range || [];
    if (!rg.length) return "";
    var far = rg[rg.length - 1];
    if (d > far) return "out of range (" + far + " ft)";
    if (d > rg[0]) return "long range: Disadvantage";
    return "";
  }

  function friendly(c) { return !!(c && (c.is_player || c.summoned_by || c.ally)); }
  // spells.js picks a spell's targets the same way
  A.myCreature = myCreature;
  A.creatureDistance = distance;
  A.friendly = friendly;

  function openAttack(key) {
    if (!canAttack()) return;
    var list = attacks();
    if (typeof key === "string" && key) pick.key = key;
    pick.touched = false;
    if (!list.some(function (o) { return o.key === pick.key; })) pick.key = list[0].key;
    if (myCreature() && A.board) startTarget();
    else render();
  }
  A.openAttack = openAttack;

  // The attack that best reaches [d] ft: the first at normal range, else the first at long range, else null.
  function bestReaching(d) {
    var list = attacks(), far = null;
    for (var i = 0; i < list.length; i++) {
      var w = reachOf(list[i], d);
      if (w === "") return list[i];
      if (!far && w.indexOf("long") === 0) far = list[i];
    }
    return far;
  }

  // The map picks the target: a tap on a creature opens the sheet on it.
  function startTarget() {
    var me = myCreature();
    if (!me) { render(); return; }
    if (A.stopAim) A.stopAim();
    A.closeSheet();
    A.showTab("map");
    targeting = true;
    document.body.classList.add("aim-on");
    A.board.target = {
      from: me.id,
      status: function (c) {
        var d = distance(me, c), o = bestReaching(d), why = o ? reachOf(o, d) : "x";
        return { ok: why === "", far: why.indexOf("long") === 0, label: d + " ft" };
      },
      onPick: pickOnMap
    };
    A.board.dirty = true;
    renderBar();
  }

  function stopTarget() {
    if (!targeting) return;
    targeting = false;
    A.board.target = null;
    A.board.dirty = true;
    document.body.classList.remove("aim-on");
    A.$("aimbar").classList.add("hidden");
    A.renderMapUi();
  }

  function pickOnMap(c) {
    var me = myCreature();
    if (!c || !me || c.id === me.id) return;
    pick.target = c.id;
    pick.touched = false;
    var d = distance(me, c);
    var cur = attacks().filter(function (o) { return o.key === pick.key; })[0];
    var best = bestReaching(d);
    // keep the chosen attack when it reaches at normal range
    if (best && !(cur && reachOf(cur, d) === "")) pick.key = best.key;
    stopTarget();
    render();
  }

  function renderBar() {
    var bar = A.$("aimbar");
    clear(bar);
    bar.classList.remove("hidden");
    var head = add(bar, el("div", "aimhead"));
    add(head, el("span", "nm", "⚔ Tap who you attack"));
    add(bar, el("div", "aimhelp", "Green: in reach · amber: long range · red: out of reach. Two fingers move the map."));
    var row = add(bar, el("div", "row"));
    add(row, button("ghost grow", "☰ Pick from a list", function () { stopTarget(); render(); }));
    add(row, button("ghost", "Cancel", stopTarget));
    A.stripRoom();
  }

  if (window.Board) {
    window.Board.prototype.drawTarget = function (g) {
      var tg = this.target;
      if (!tg) return;
      var ctx = this.ctx, self = this, list = (this.snap && this.snap.creatures) || [];
      list.forEach(function (c) {
        var n = Math.max(1, Math.round(c.footprint || 1)), pos = self.posOf(c);
        var cx = g.ox + (pos[0] + n / 2) * g.cell, cy = g.oy + (pos[1] + n / 2) * g.cell, r = g.cell * 0.55 * n;
        ctx.save();
        ctx.beginPath();
        ctx.arc(cx, cy, r, 0, Math.PI * 2);
        if (c.id === tg.from) {
          ctx.lineWidth = 2 / self.cam.z;
          ctx.setLineDash([6 / self.cam.z, 4 / self.cam.z]);
          ctx.strokeStyle = "#ffffff";
          ctx.stroke();
          ctx.restore();
          return;
        }
        var st = tg.status(c);
        ctx.lineWidth = 3 / self.cam.z;
        ctx.strokeStyle = st.ok ? "#4ade80" : (st.far ? "#fbbf24" : "#f87171");
        ctx.stroke();
        var fs = Math.max(10 / self.cam.z, g.cell * 0.22), pad = 3 / self.cam.z;
        ctx.font = "700 " + fs + "px system-ui, sans-serif";
        ctx.textAlign = "center";
        var w = ctx.measureText(st.label).width + 2 * pad, y = cy + r + fs + pad;
        ctx.fillStyle = "rgba(15,15,25,0.82)";
        ctx.fillRect(cx - w / 2, y - fs - pad / 2, w, fs + 1.5 * pad);
        ctx.fillStyle = ctx.strokeStyle;
        ctx.fillText(st.label, cx, y);
        ctx.restore();
      });
    };
  }

  A.on("tab", function (name) { if (name !== "map") stopTarget(); });
  A.on("me", function () { if (targeting && !canAttack()) stopTarget(); });

  // ✋ main hand, 🤚 off hand (what the character holds comes first)
  A.handMark = function (o) { return o.hand === "main" ? "✋ " : o.hand === "off" ? "🤚 " : ""; };

  function render() {
    var panel = A.openSheet("⚔ Attack", "attack");
    var me = myCreature();
    var c1 = card(panel, "With");
    attacks().forEach(function (o) {
      var b = add(c1, button("rowbtn spellrow" + (o.key === pick.key ? " on" : ""), null, function () { pick.key = o.key; render(); }));
      add(b, el("span", "lbl", (o.key === pick.key ? "● " : "") + A.handMark(o) + o.name));
      add(b, el("span", "src", o.summary + (o.note ? " · " + o.note : "")));
    });
    var o = attacks().filter(function (x) { return x.key === pick.key; })[0];
    if (!o) return;
    var c2 = card(panel, o.kind === "save" ? "Who must save" : "Target");
    if (me && A.board) add(c2, button("ghost", "🎯 Pick on the map", startTarget)).style.marginBottom = "6px";
    var others = ((S.state && S.state.creatures) || []).filter(function (c) { return !me || c.id !== me.id; });
    if (me) others.sort(function (a, b) {
      var d = distance(me, a) - distance(me, b);
      return d !== 0 ? d : (friendly(a) ? 1 : 0) - (friendly(b) ? 1 : 0);
    });
    if (!others.length) add(c2, el("p", "muted", "Nobody else is on the map."));
    if (!others.some(function (c) { return c.id === pick.target; })) {
      var first = others.filter(function (c) { return !friendly(c) && (!me || !reachOf(o, distance(me, c)) || reachOf(o, distance(me, c)).indexOf("long") === 0); })[0];
      pick.target = first ? first.id : "";
    }
    others.forEach(function (c) {
      var d = me ? distance(me, c) : 0;
      var why = me ? reachOf(o, d) : "";
      var out = why !== "" && why.indexOf("long") !== 0;
      var b = add(c2, button("rowbtn spellrow" + (out ? " dim" : "") + (c.id === pick.target ? " on" : ""), null, function () {
        pick.target = c.id;
        pick.touched = false;
        render();
      }));
      add(b, el("span", "lbl", (c.id === pick.target ? "● " : "") + c.name + (friendly(c) ? " (ally)" : "")));
      add(b, el("span", "src", d + " ft" + (why ? " · " + why : "")));
    });
    if (o.kind !== "save") {
      var c3 = card(panel, "Roll");
      var tgt = others.filter(function (c) { return c.id === pick.target; })[0];
      var dt = me && tgt ? distance(me, tgt) : 0;
      var hint = A.advHint("attack", "", { target: tgt, dist: dt, long: !!(me && tgt) && reachOf(o, dt).indexOf("long") === 0 });
      if (!pick.touched) pick.adv = hint.mode;
      A.segment(c3, [["", "Normal"], ["adv", "▲ Advantage"], ["dis", "▼ Disadvantage"]], pick.adv, function (v) { pick.adv = v; pick.touched = true; });
      add(c3, el("p", "muted", hint.why.length ? A.advNote(hint) + " The table checks it again when it rolls."
        : "The table adds what your conditions and the range give (Prone, Poisoned, long range…)."));
    }
    var go = add(panel, button("primary", "⚔ Attack!", function () { send({}); }));
    go.style.width = "100%";
    go.style.marginTop = "10px";
    var phys = add(panel, el("div", "row"));
    var d20 = add(phys, el("input", "grow"));
    d20.type = "number"; d20.inputMode = "numeric"; d20.min = "1"; d20.max = "20";
    d20.placeholder = o.kind === "save" ? "Damage dice (no bonus)" : "Real d20 (kept die)";
    var dmg = null;
    if (o.kind !== "save") {
      dmg = add(phys, el("input", "grow"));
      dmg.type = "number"; dmg.inputMode = "numeric"; dmg.min = "0"; dmg.max = "999";
      dmg.placeholder = "Damage dice (no bonus)";
    }
    add(phys, button("ghost", "Send", function () {
      var extra = {};
      var v = parseInt(d20.value, 10);
      if (o.kind === "save") {
        if (!(v >= 0)) { A.toast("Type the damage your dice show.", "warn"); return; }
        extra.damage = v;
      } else {
        if (!(v >= 1 && v <= 20)) { A.toast("Type the number the d20 shows (1–20).", "warn"); return; }
        extra.d20 = v;
        var w = parseInt(dmg.value, 10);
        if (w >= 0) extra.damage = w;
      }
      send(extra);
    }));
  }

  function send(extra) {
    if (!pick.target) { A.toast("Pick a target.", "warn"); return; }
    var msg = { t: "attack", key: pick.key, target: pick.target, adv: pick.adv, cb: function (a) {
      if (a.ok) {
        A.toast(a.text + (a.waiting ? " — the DM confirms it" : ""), a.crit ? "good" : (a.hit || a.waiting ? "" : "warn"), 6000);
        A.vibrate(a.hit ? [40, 40, 40] : 40);
      }
      return false;
    } };
    for (var k in extra) msg[k] = extra[k];
    A.act(msg);
    A.closeSheet();
  }

  // Everyone else hears about it; the attacker's own answer comes with the ack.
  A.on("event", function (ev, fresh) {
    if (ev.kind !== "attack" || !fresh) return;
    if (ev.by && ev.by.seat === A.mySeat()) return;
    A.toast("⚔ " + ev.text, ev.crit ? "good" : "", A.TV ? 6000 : 4000);
  });
})();
