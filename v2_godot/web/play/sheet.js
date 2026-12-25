"use strict";
// The Character tab: the own sheet from the table, and what this phone may change itself under the DM's policy:
// damage and healing (usually waiting for the DM's tap), temporary HP, conditions, spell slots and other uses, notes
// and equipment, death saves and initiative. The inputs live in the bottom sheet, never on the sheet itself.
(function () {
  var A = window.App;
  if (!A || A.TV) return;
  var S = A.S, el = A.el, add = A.add, clear = A.clear, button = A.button, card = A.card, signed = A.signed;
  var DM_CONDITIONS = ["Dead", "Unconscious", "Stable", "Exhaustion"];
  var MAX_TEXT = 4000;

  function pol(key) { return A.policy()[key] || "off"; }
  function allowed(key) { return pol(key) !== "off" && !(S.me && S.me.locked); }
  function onMap() { return !!(S.me && S.me.on_map); }

  // The character's attacks; a tap opens ⚔ Attack with it when the phone may attack.
  function attacksCard(c, sh) {
    sh.attacks.forEach(function (o) {
      var b = add(c, A.button("rowbtn spellrow", null, function () {
        if (A.canAttack && A.canAttack()) A.openAttack(o.key);
        else A.toast("Attacks need your character on the map, and the DM allowing them.", "warn");
      }));
      add(b, el("span", "lbl", (A.handMark ? A.handMark(o) : "") + o.name));
      add(b, el("span", "src", o.summary + (o.note ? " · " + o.note : "")));
    });
  }

  // ✋ main hand / 🤚 off hand: what the character holds (the weapons in hand come first in ⚔ Attack).
  function handsCard(c, h) {
    var can = allowed("notes");
    [["main", "✋ Main hand"], ["off", "🤚 Off hand"]].forEach(function (hd) {
      var row = add(c, el("div", "row"));
      add(row, el("span", "lbl", hd[1]));
      var sel = add(row, el("select", "grow"));
      var opts = [["", "— empty"]];
      h.weapons.forEach(function (w) { opts.push([w.key, w.name + (w.two_handed ? " (two-handed)" : "")]); });
      if (hd[0] === "off" && h.shield) opts.push(["shield", "Shield"]);
      opts.forEach(function (o) {
        var op = add(sel, el("option", null, o[1]));
        op.value = o[0];
        if (o[0] === h[hd[0]]) op.selected = true;
      });
      sel.disabled = !can;
      sel.onchange = function () {
        A.act({ t: "wield", hand: hd[0], key: sel.value });
      };
    });
  }

  A.renderSheet = function () {
    var root = A.$("sheet");
    var pane = A.$("pane-sheet");
    var top = pane.scrollTop;   // a new "me" while the player reads keeps the place
    clear(root);
    var c = A.character();
    if (!c) { add(root, el("p", "muted", S.token ? "Waiting for your character…" : "Pick your character first.")); return; }
    var sh = c.sheet || {};
    identity(root, c, sh);
    hitPoints(root, c, sh);
    stats(root, c, sh);
    var cols = add(root, el("div", "cols"));
    var left = add(cols, el("div"));
    var right = add(cols, el("div"));
    abilities(left, sh);
    skills(right, sh);
    if (sh.hands && (sh.hands.weapons.length || sh.hands.shield)) handsCard(card(root, "In hand"), sh.hands);
    if ((sh.attacks || []).length) attacksCard(card(root, "Attacks"), sh);
    if ((sh.casting || []).length || (sh.spells || []).length) spells(card(root, "Spellcasting"), sh);
    if ((sh.hit_dice || []).length || (sh.resources || []).length) uses(card(root, "Hit Point Dice and resources"), sh);
    if ((sh.features || []).length || sh.features_text) {
      var fc = card(root, "Features");
      if (sh.features_text) add(fc, el("div", "text", sh.features_text));
      var ul = add(fc, el("ul", "list"));
      (sh.features || []).forEach(function (f) {
        var li = add(ul, el("li"));
        add(li, el("div", "", f.name));
        add(li, el("div", "src", f.source));
      });
    }
    textCard(root, "equipment", "Equipment", sh.equipment || "");
    textCard(root, "player_notes", "Your notes", sh.player_notes || "");
    add(root, el("p", "muted", footer()));
    pane.scrollTop = top;
  };

  function footer() {
    if (S.me && S.me.locked) return "The DM has paused your phone: you can look, not change.";
    var parts = [];
    if (pol("hp") === "approve") parts.push("damage and healing wait for the DM's OK");
    if (pol("hp") === "off") parts.push("the DM keeps your hit points");
    parts.push("the DM can undo what you change here");
    return "Changes go to the table: " + parts.join("; ") + ".";
  }

  function identity(root, c, sh) {
    var id = card(root);
    var row = add(id, el("div", "idrow"));
    var img = add(row, el("img", "portrait"));
    img.alt = "";
    var own = S.me && S.me.creature_id && A.board.find(S.me.creature_id);
    if (sh.portrait) img.src = sh.portrait;
    else if (own && own.token_url) img.src = own.token_url;
    else img.classList.add("hidden");
    var txt = add(row, el("div", "grow"));
    add(txt, el("div", "nm", c.name));
    add(txt, el("div", "sub", [sh.species, sh.classes].filter(Boolean).join(" · ")));
    var tags = add(txt, el("div", ""));
    if (sh.player) add(tags, el("span", "badge", "Player: " + sh.player));
    if (sh.background) add(tags, el("span", "badge", sh.background));
    if (sh.level_up) add(tags, el("span", "badge gold", "▲ " + sh.level_up));
    if (S.me && S.me.hidden) add(tags, el("span", "badge red", "Hidden from the others"));
    if (A.levelUpEntry) A.levelUpEntry(id);
    if (A.photoEntry) A.photoEntry(id);
  }

  function hitPoints(root, c, sh) {
    var hp = card(root, "Hit points");
    var big = add(hp, el("div", "hpbig"));
    add(big, el("span", "cur", c.hp));
    add(big, el("span", "max", "/ " + c.hp_max));
    if (c.hp_temp > 0) add(big, el("span", "tmp", "+" + c.hp_temp + " temp"));
    var bar = add(add(hp, el("div", "hpbar")), el("div"));
    var f = c.hp_max > 0 ? Math.max(0, Math.min(1, c.hp / c.hp_max)) : 0;
    bar.style.width = (f * 100).toFixed(1) + "%";
    bar.style.background = f < 0.25 ? "var(--red)" : (f < 0.5 ? "var(--gold)" : "var(--green)");
    if (onMap() && (allowed("hp") || allowed("temp_hp"))) {
      var acts = add(hp, el("div", "acts"));
      if (allowed("hp")) {
        add(acts, button("act bad", "− Damage", function () { openNumber("damage"); }));
        add(acts, button("act good", "+ Heal", function () { openNumber("heal"); }));
      }
      if (allowed("temp_hp")) add(acts, button("act", "⛨ Temp HP", function () { openNumber("temp"); }));
    }
    // Casts, prepared spells and level-ups wait on their own tabs.
    (S.me.pending || []).filter(function (p) { return ["cast", "prepare", "levelup"].indexOf(p.kind) < 0; }).forEach(function (p) {
      var chip = add(hp, el("div", "waitchip"));
      add(chip, el("span", "grow", "⏳ " + p.what + " — waiting for the DM"));
      add(chip, button("x", "✕", function () { A.act({ t: "cancel", pid: p.pid }); }));
    });
    var conds = c.conditions || [];
    var cl = add(hp, el("div", "conds"));
    conds.forEach(function (n) {
      var info = A.condInfo(n);
      var chip = add(cl, el("span", "cond", info.glyph + " " + n));
      chip.style.borderColor = info.color;
      chip.title = info.description || "";
    });
    (c.buffs || []).forEach(function (b) {
      var chip = add(cl, el("span", "cond buff", "✨ " + b.name + (b.left ? " · " + b.left : "")));
      chip.title = b.text || "";
      chip.addEventListener("click", function () { A.toast("✨ " + b.name + ": " + (b.text || "") + (b.left ? " (" + b.left + ")" : ""), "", 4000); });
    });
    if (onMap() && allowed("conditions")) add(cl, button("cond edit", conds.length ? "✎ Conditions" : "＋ Condition", openConditions));
    if (c.hp <= 0 && c.death_saves) {
      var ds = add(hp, el("div", "row"));
      add(ds, el("span", "muted", "Death saves"));
      add(ds, el("span", "", "✓".repeat(c.death_saves.successes) + "○".repeat(Math.max(0, 3 - c.death_saves.successes))));
      add(ds, el("span", "", "✗".repeat(c.death_saves.failures) + "○".repeat(Math.max(0, 3 - c.death_saves.failures))));
      // Due on the own turn in a fight; out of a fight the DM confirms it.
      if (S.me.death_save === "due" || S.me.death_save === "ask") add(ds, button("ghost", "🎲 Death save", openDeathSave));
    }
    if (sh.exhaustion > 0) add(hp, el("div", "muted", "Exhaustion " + sh.exhaustion));
    if (sh.concentration) add(hp, el("div", "muted", "🔮 Concentrating on " + sh.concentration));
  }

  function stats(root, c, sh) {
    var grid = add(card(root), el("div", "stats"));
    var buffedAc = typeof c.ac_buffed === "number" && c.ac_buffed !== c.ac;
    var acTile = statTile(grid, buffedAc ? c.ac_buffed : c.ac, buffedAc ? "AC ✨ (" + c.ac + " + buffs)" : "AC");
    if (buffedAc) acTile.classList.add("buffed");
    statTile(grid, c.speed + " ft", "Speed");
    var pending = c.initiative && c.initiative.pending;
    var mod = c.initiative ? c.initiative.mod : sh.initiative;
    var ini = statTile(grid, pending ? "Roll!" : signed(mod), "Initiative", function () { A.openInitiative(); });
    if (pending) ini.classList.add("attn");
    statTile(grid, signed(sh.proficiency), "Proficiency");
    statTile(grid, sh.passive_perception, "Passive Perc.");
    statTile(grid, sh.level || "–", "Level");
  }

  A.openInitiative = function () {
    var c = A.character() || {};
    var sh = A.sheet();
    A.openRoll("Initiative", { kind: "initiative", key: "" }, c.initiative ? c.initiative.mod : sh.initiative,
      c.initiative && c.initiative.pending ? { note: "Your roll goes into the initiative order." } : {});
  };

  function openDeathSave() {
    var ask = S.me && S.me.death_save === "ask" || pol("death_saves") === "approve";
    A.openRoll("Death save", { kind: "death", key: "" }, 0, { note: "10 or more is a success; a 20 brings you back with 1 HP." +
      (ask ? " The DM confirms it first." : "") });
  }
  A.openDeathSave = openDeathSave;

  function abilities(parent, sh) {
    var ab = card(parent, "Abilities — tap to roll");
    var grid = add(ab, el("div", "abil"));
    (sh.abilities || []).forEach(function (a) {
      var b = add(grid, button("", null, function () { A.openRoll(A.abilityName(a.id) + " check", { kind: "ability", key: a.id }, a.mod); }));
      add(b, el("div", "ab", a.id));
      add(b, el("div", "mod", signed(a.mod)));
      add(b, el("div", "sc", a.score));
    });
    add(ab, el("h3", "", "Saving throws"));
    var sv = add(ab, el("div", "saves"));
    (sh.abilities || []).forEach(function (a) {
      var b = add(sv, button("rowbtn", null, function () { A.openRoll(A.abilityName(a.id) + " save", { kind: "save", key: a.id }, a.save); }));
      add(b, el("span", "prof" + (a.save_prof ? " on" : "")));
      add(b, el("span", "lbl", a.id));
      add(b, el("span", "val", signed(a.save)));
    });
  }

  function skills(parent, sh) {
    var sk = card(parent, "Skills");
    var list = add(sk, el("div", "skills"));
    (sh.skills || []).forEach(function (s) {
      var b = add(list, button("rowbtn", null, function () { A.openRoll(s.name, { kind: "skill", key: s.id }, s.bonus); }));
      add(b, el("span", "prof" + (s.rank >= 2 ? " ex" : (s.rank >= 1 ? " on" : ""))));
      add(b, el("span", "lbl", s.name));
      add(b, el("span", "ab", s.ability));
      add(b, el("span", "val", signed(s.bonus)));
    });
  }

  function spells(cardEl, sh) {
    (sh.casting || []).forEach(function (cs) {
      var r = add(cardEl, el("div", "kv"));
      add(r, el("span", "k", cs.name + " (" + cs.ability + ")"));
      add(r, el("span", "", "Save DC " + cs.dc));
      var b = add(cardEl, button("rowbtn", null, function () { A.openRoll("Spell attack", { kind: "attack", key: cs.class }, cs.attack); }));
      add(b, el("span", "lbl", cs.name + " spell attack"));
      add(b, el("span", "val", signed(cs.attack)));
    });
    (sh.slots || []).forEach(function (s) { useRow(cardEl, "slot:" + s.level, A.ordinal(s.level) + "-level spell slots", s.max, s.used, ""); });
    if (sh.pact && sh.pact.count > 0) useRow(cardEl, "pact", "Pact slots (" + A.ordinal(sh.pact.level) + " level)", sh.pact.count, sh.pact.used, "");
    // The spells themselves, their text and casting are on the Spells tab.
    if ((sh.spells || []).length) {
      add(cardEl, button("ghost wide", "✨ " + sh.spells.length + " spell" + (sh.spells.length === 1 ? "" : "s") + " — cast on the Spells tab ›",
        function () { A.showTab("spells"); })).id = "to-spells";
    }
  }

  function uses(cardEl, sh) {
    (sh.hit_dice || []).forEach(function (h) { useRow(cardEl, "hit_die:" + h.die, "Hit Point Dice " + h.die, h.max, h.used, ""); });
    (sh.resources || []).forEach(function (r) {
      if (r.max < 0) { kv(cardEl, r.name, "unlimited"); return; }
      useRow(cardEl, r.id, r.name, r.max, r.used, recharge(r.recharge));
    });
  }

  // A counted resource: pips for what is left; tapping it spends one or gets one back.
  function useRow(parent, key, label, max, used, extra) {
    var tap = allowed("resources");
    var r = add(parent, tap ? button("kv use", null, function () { openUse(key, label + extra, max, used); }) : el("div", "kv"));
    add(r, el("span", "k", label + extra));
    if (max <= 10) {
      var p = add(r, el("span", "pips"));
      for (var i = 0; i < max; i++) add(p, el("span", "pip" + (i < max - used ? " full" : "")));
      p.title = (max - used) + " of " + max + " left";
    } else {
      add(r, el("span", "", (max - used) + " / " + max));
    }
  }

  function kv(parent, k, v) {
    var r = add(parent, el("div", "kv"));
    add(r, el("span", "k", k));
    add(r, el("span", "", v));
  }

  function recharge(r) {
    if (r === "short") return " (short rest)";
    if (r === "long") return " (long rest)";
    if (r === "short_one") return " (1 per short rest)";
    return "";
  }

  // A text longer than the phone may save is shown in full, and only the DM edits it.
  function textCard(root, key, title, text) {
    if (!text && !allowed("notes")) return;
    var c = card(root, title);
    if (text) add(c, el("div", "text", text));
    else add(c, el("div", "muted", key === "player_notes" ? "Nothing yet. Only you and the DM see your notes." : "Nothing listed."));
    var sh = A.sheet();
    var long = (sh.too_long || []).indexOf(key) >= 0;
    if (long) add(c, el("div", "muted", "Longer than the phone can edit (" + MAX_TEXT + " characters): ask the DM to shorten it."));
    else if (allowed("notes")) {
      add(c, button("ghost edit", "✎ Edit", function () { openText(key, title, text, (sh.text_rev || {})[key] || ""); }));
    }
  }

  function statTile(parent, v, k, onClick) {
    var t = add(parent, onClick ? button("stat", null, onClick) : el("div", "stat"));
    add(t, el("div", "v", v));
    add(t, el("div", "k", k));
    return t;
  }

  // Damage, healing or temporary HP: a number, then to the DM (or straight to the table).
  function openNumber(op) {
    var c = A.character();
    if (!c) return;
    var ask = op !== "temp" ? pol("hp") === "approve" : pol("temp_hp") === "approve";
    var panel = A.openSheet({ damage: "Damage you took", heal: "Healing you got", temp: "Temporary HP" }[op], "hp");
    add(panel, el("p", "muted", op === "temp" ? "Your temporary HP from now on (they do not add up: keep the higher)." :
      (ask ? "The DM confirms it with one tap." : "Applied at once; the DM can undo it.")));
    var row = add(panel, el("div", "row"));
    var inp = add(row, el("input", "grow big"));
    inp.type = "number";
    inp.inputMode = "numeric";
    inp.min = op === "temp" ? "0" : "1";
    inp.max = "999";
    inp.placeholder = op === "temp" ? "e.g. 5" : "How much?";
    if (op === "temp") inp.value = String(c.hp_temp || 0);
    var quick = add(panel, el("div", "quick"));
    [1, 2, 5, 10].forEach(function (n) {
      add(quick, button("ghost", "+" + n, function () { inp.value = String(Math.min(999, (parseInt(inp.value, 10) || 0) + n)); }));
    });
    var go = add(panel, button("primary", op === "temp" ? "Set temporary HP" : (ask ? "Ask the DM" : "Apply"), function () {
      var v = parseInt(inp.value, 10);
      if (!(v >= (op === "temp" ? 0 : 1) && v <= 999)) { A.toast("Type a number from " + (op === "temp" ? 0 : 1) + " to 999.", "warn"); return; }
      var msg = { t: "hp", op: op, amount: v };
      if (op === "temp") msg.base = c.hp_temp || 0;
      msg.cb = function (a) {
        if (a.ok && a.pid) A.toast("Sent to the DM: " + (op === "damage" ? v + " damage" : v + " healing") + ".", "");
        if (!a.ok && a.code === "stale") { A.toast("Your temporary HP changed meanwhile; check and try again.", "warn"); return true; }
        return false;
      };
      A.act(msg);
      A.closeSheet();
    }));
    go.style.width = "100%";
    go.style.marginTop = "10px";
    setTimeout(function () { inp.focus(); }, 50);
  }

  function openConditions() {
    var c = A.character();
    if (!c) return;
    var panel = A.openSheet("Conditions", "conds");
    add(panel, el("p", "muted", pol("conditions") === "approve" ? "The DM confirms each change." :
      "Tap to switch one on or off; the DM can undo it."));
    var dmSet = { off: "Only the DM ends a condition the DM set.", approve: "Ending a condition the DM set waits for the DM." }[pol("conditions_dm")];
    if (pol("conditions") !== "approve" && dmSet) add(panel, el("p", "muted", dmSet));
    var grid = add(panel, el("div", "condgrid"));
    S.conds.forEach(function (info) {
      var on = (c.conditions || []).indexOf(info.name) >= 0;
      var dm = DM_CONDITIONS.indexOf(info.name) >= 0;
      var b = add(grid, button("condbtn" + (on ? " on" : "") + (dm ? " dm" : ""), info.glyph + " " + info.name, function () {
        if (dm) { A.toast("The DM sets " + info.name + ".", "warn"); return; }
        A.act({ t: "condition", name: info.name, on: !on });
        b.classList.toggle("on");
        b.disabled = true;
      }));
      b.style.borderColor = info.color;
      b.title = info.description || "";
    });
  }

  // A slot, Hit Point Die or limited feature: use one, or get one back.
  A.openUse = openUse;
  function openUse(key, label, max, used) {
    var panel = A.openSheet(label, "use");
    add(panel, el("p", "", (max - used) + " of " + max + " left"));
    var row = add(panel, el("div", "row"));
    var use = add(row, button("primary grow", "Use one", function () { A.act({ t: "resource", key: key, delta: -1 }); A.closeSheet(); }));
    use.disabled = used >= max;
    var back = add(row, button("ghost grow", "Get one back", function () { A.act({ t: "resource", key: key, delta: 1 }); A.closeSheet(); }));
    back.disabled = used <= 0;
    if (pol("resources") === "approve") add(panel, el("p", "muted", "The DM confirms it."));
  }

  // Notes or equipment: saved against the revision the phone showed (rev; never the whole text, which could make the
  // message too big); edited meanwhile, the other text is shown before saving over it.
  function openText(key, title, base, rev) {
    var panel = A.openSheet(title, "text");
    var ta = add(panel, el("textarea", "notes"));
    ta.value = base;
    ta.maxLength = MAX_TEXT;
    ta.rows = 8;
    var other = add(panel, el("div", "hidden"));
    var save = add(panel, button("primary", "Save", function () {
      var patch = {}, b = {};
      patch[key] = ta.value;
      b[key] = rev;
      save.disabled = true;
      save.textContent = "Saving…";
      A.act({ t: "sheet", patch: patch, base_rev: b, cb: function (a) {
        if (a.ok) { A.closeSheet(); A.toast("Saved.", "good"); return true; }
        save.disabled = false;
        save.textContent = "Save";
        if (a.code === "stale" && a.current) {
          base = a.current[key] || "";
          rev = a.current_rev ? a.current_rev[key] || "" : "";
          clear(other);
          other.className = "stale";
          add(other, el("div", "muted", "Changed meanwhile. The text there now:"));
          add(other, el("div", "text", base || "(empty)"));
          if (base.length > MAX_TEXT) {
            add(other, el("div", "warn", "It is now longer than the phone can save; ask the DM."));
            save.disabled = true;
            return true;
          }
          save.textContent = "Save mine over it";
          return true;
        }
        return false;
      } });
    }));
    save.style.width = "100%";
    save.style.marginTop = "10px";
  }

  // The open list follows the table, and a refused tap is undone.
  A.on("me", function () {
    if (A.sheetKind() === "conds") A.whenStill("conds", function () { if (A.sheetKind() === "conds") openConditions(); });
  });
  A.on("ack", function (a, m) {
    if (m.t === "condition" && !a.ok && A.sheetKind() === "conds") openConditions();
    if (a.ok && a.pid && (m.t === "condition" || m.t === "roll")) A.toast("Sent to the DM, who confirms it.", "");
  });
})();
