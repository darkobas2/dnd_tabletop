"use strict";
// The Spells tab: save DC and spell attack, slots, the concentration, prepared spells to change, and the character's
// spells by level with their text from the SRD catalog (/app/data/spells.json; the DM's own spells come with the
// sheet). Casting picks the slot (upcasting too) and goes to the DM; a spell with an area is aimed on the map first,
// and only the caster and the DM see it until the DM accepts it; a spell aimed at creatures (the sheet's "target")
// has them picked from a list or on the map, and the table rolls their saves or the spell attacks.
(function () {
  var A = window.App;
  if (!A || A.TV) return;
  var S = A.S, el = A.el, add = A.add, clear = A.clear, button = A.button, card = A.card, signed = A.signed;
  var DAMAGE_COLORS = { fire: "#ff5a1f", cold: "#7dd3fc", lightning: "#60a5fa", thunder: "#a5b4fc", acid: "#a3e635",
    poison: "#65a30d", necrotic: "#7e22ce", radiant: "#fde047", force: "#c084fc", psychic: "#f472b6", bludgeoning: "#a8a29e",
    piercing: "#d6d3d1", slashing: "#e7e5e4" };
  var SCHOOL_COLORS = { evocation: "#fb923c", conjuration: "#facc15", abjuration: "#38bdf8", enchantment: "#f472b6",
    illusion: "#a78bfa", necromancy: "#6d28d9", transmutation: "#4ade80", divination: "#e2e8f0" };
  var KIND_TAGS = { always: "always prepared", spellbook: "in the spellbook, not prepared", ritual: "ritual only",
    arcanum: "Mystic Arcanum", extra: "Magical Secrets" };
  var SP = window.__spells = { catalog: null, loading: false, failed: false, aim: null, open: "", prep: "",
    targets: { spell: "", ids: [] }, picking: null };

  function pol(key) { return A.policy()[key] || "off"; }
  function locked() { return !!(S.me && S.me.locked); }
  function onMap() { return !!(S.me && S.me.on_map); }

  function loadCatalog() {
    if (SP.catalog || SP.loading || SP.failed) return;
    SP.loading = true;
    fetch("/app/data/spells.json?v=" + encodeURIComponent(A.version)).then(function (r) { return r.json(); }).then(function (c) {
      var by = {};
      Object.keys(c.spells || {}).forEach(function (rs) {
        by[rs] = {};
        (c.spells[rs] || []).forEach(function (sp) { by[rs][sp.id] = sp; });
      });
      SP.catalog = { by: by, attribution: c.attribution || {}, notice: c.notice || "" };
      SP.loading = false;
      render();
      if (SP.open && A.sheetKind() === "spell") openSpell(SP.open);
    }).catch(function () { SP.loading = false; SP.failed = true; render(); });
  }

  // A spell's record: the DM's own one from the sheet, else the SRD catalog's (null while it loads).
  function spellOf(id) {
    var sh = A.sheet();
    if (sh.custom_spells && sh.custom_spells[id]) {
      var own = sh.custom_spells[id];
      own.id = id;
      return own;
    }
    var cat = SP.catalog && SP.catalog.by[sh.ruleset || "srd-5.2.1"];
    return cat ? cat[id] || null : null;
  }
  A.spellOf = function (id) { loadCatalog(); return spellOf(id); };

  function entryOf(id) {
    var list = A.sheet().spells || [];
    for (var i = 0; i < list.length; i++) if (list[i].id === id) return list[i];
    return null;
  }

  // SpellMath.area_of: spheres and cylinders are circles, squares cubes, walls lines with their width.
  function areaOf(sp) {
    var a = sp && sp.area;
    if (!a) return null;
    var out = { radius: Math.max(1, Math.round((a.size_ft || 5) / 5)), width: 1, size: a.size_ft || 5, kind: a.shape,
      self: sp.range_ft === 0 || String(sp.range || "").indexOf("Self") === 0 };
    if (a.shape === "cube" || a.shape === "square") out.shape = "cube";
    else if (a.shape === "cone") out.shape = "cone";
    else if (a.shape === "line" || a.shape === "wall") { out.shape = "line"; out.width = Math.max(1, Math.ceil((a.width_ft || 5) / 5)); }
    else if (a.shape === "emanation") out.shape = "emanation";
    else out.shape = "circle";
    return out;
  }

  function colorOf(sp) {
    var rolls = sp.rolls || [];
    for (var i = 0; i < rolls.length; i++) {
      var types = rolls[i].types || [];
      for (var k = 0; k < types.length; k++) if (DAMAGE_COLORS[types[k]]) return DAMAGE_COLORS[types[k]];
    }
    return SCHOOL_COLORS[sp.school] || "#ff4500";
  }

  // An area the phone places itself (an emanation or a sphere from the caster sits on the caster).
  function aimed(area) { return !!area && area.shape !== "emanation" && !(area.self && area.shape === "circle"); }

  // The player's casts waiting for the DM that spend the same as [kind] / [level]: a slot of that level, a pact slot,
  // that level's Mystic Arcanum.
  function waitingFor(kind, level) {
    return (S.me && S.me.pending || []).filter(function (p) {
      var o = p.kind === "cast" && p.option;
      return !!o && o.kind === kind && (kind === "pact" || o.level === level);
    }).length;
  }

  // A slot to cast with: what is left once the waiting casts have theirs.
  function slotOption(kind, level, left, name) {
    var w = waitingFor(kind, level), free = Math.max(0, left - w);
    var label = kind === "arcanum" ? name + (left <= 0 ? " (used)" : (w ? " (waiting)" : "")) :
      name + " (" + free + " left" + (w ? " · " + w + " waiting" : "") + ")";
    return { kind: kind, level: level, left: free, waiting: w, label: label };
  }

  // How the character can cast [sp] now ([entry]: its ready-spell entry): {kind, level, left (-1 unlimited), waiting, label}.
  function castOptions(sp, entry) {
    var sh = A.sheet(), lvl = sp.level || 0, out = [];
    if (lvl === 0) return [{ kind: "cantrip", level: 0, left: -1, label: "Cantrip" }];
    if (entry.kind !== "ritual") {
      (sh.slots || []).forEach(function (s) {
        if (s.level >= lvl) out.push(slotOption("slot", s.level, s.max - s.used, A.ordinal(s.level)));
      });
      var p = sh.pact || {};
      if (p.count > 0 && p.level >= lvl) out.push(slotOption("pact", p.level, p.count - p.used, "Pact " + A.ordinal(p.level)));
      if (entry.kind === "arcanum") {
        (sh.arcanum || []).forEach(function (x) {
          if (x.level === lvl) out.push(slotOption("arcanum", lvl, x.used ? 0 : 1, "Mystic Arcanum"));
        });
      }
    }
    if (sp.ritual) out.push({ kind: "ritual", level: lvl, left: -1, label: "Ritual (no slot)" });
    return out;
  }

  function render() {
    var sh = A.sheet();
    var has = (sh.casting || []).length > 0 || (sh.spells || []).length > 0;
    A.$("tab-spells").classList.toggle("hidden", !has);
    if (!has && S.tab === "spells") A.showTab("sheet");
    if (!has || S.tab !== "spells") return;
    loadCatalog();
    var root = A.$("spells"), pane = A.$("pane-spells"), top = pane.scrollTop;
    clear(root);
    castingCard(root, sh);
    concentration(root, sh);
    waiting(root);
    slotsCard(root, sh);
    (sh.prepare || []).forEach(function (pr) { preparedCard(root, pr); });
    spellList(root, sh);
    footer(root, sh);
    pane.scrollTop = top;
  }
  A.renderSpells = render;

  function castingCard(root, sh) {
    var c = card(root, "Spellcasting");
    (sh.casting || []).forEach(function (cs) {
      var r = add(c, el("div", "kv"));
      add(r, el("span", "k", cs.name + " · " + A.abilityName(cs.ability)));
      add(r, el("span", "", "Save DC " + cs.dc));
      var b = add(c, button("rowbtn", null, function () { A.openRoll("Spell attack", { kind: "attack", key: cs.class }, cs.attack); }));
      add(b, el("span", "lbl", "Spell attack — tap to roll"));
      add(b, el("span", "val", signed(cs.attack)));
    });
  }

  function concentration(root, sh) {
    var info = sh.concentration_info || {};
    if (!info.name) return;
    var box = add(root, el("div", "concbar"));
    var t = add(box, el("div", "grow"));
    add(t, el("div", "what", "🔮 Concentrating on " + info.name));
    var st = S.state, left = null;
    if (typeof info.rounds_left === "number") left = info.rounds_left;
    else if (typeof info.ends_round === "number" && st && st.combat_started) left = Math.max(0, info.ends_round - (st.round_number || 0));
    add(t, el("div", "how", left === null ? "Taking damage calls for a Constitution save." :
      timeLeft(left) + " left · damage calls for a Constitution save"));
    if (onMap() && pol("conditions") !== "off" && !locked()) {
      add(box, button("ghost small", "End", function () { A.act({ t: "condition", name: "Concentrating", on: false }); }));
    }
  }

  function waiting(root) {
    (S.me && S.me.pending || []).filter(function (p) { return p.kind === "cast" || p.kind === "prepare"; }).forEach(function (p) {
      var chip = add(root, el("div", "waitchip"));
      add(chip, el("span", "grow", "⏳ " + p.what + " — waiting for the DM"));
      if (p.area) add(chip, button("x", "◎", function () { A.showTab("map"); A.board.centerOnCell(p.area.center); }));
      add(chip, button("x", "✕", function () { A.act({ t: "cancel", pid: p.pid }); }));
    });
  }

  function slotsCard(root, sh) {
    var rows = (sh.slots || []).length + (sh.pact && sh.pact.count > 0 ? 1 : 0) + (sh.arcanum || []).length;
    if (!rows) return;
    var c = card(root, "Spell slots");
    var tap = pol("resources") !== "off" && !locked();
    (sh.slots || []).forEach(function (s) {
      pipRow(c, A.ordinal(s.level) + " level", s.max, s.used, waitingFor("slot", s.level), tap ? function () { A.openUse("slot:" + s.level, A.ordinal(s.level) + "-level spell slots", s.max, s.used); } : null);
    });
    var p = sh.pact;
    if (p && p.count > 0) pipRow(c, "Pact (" + A.ordinal(p.level) + ")", p.count, p.used, waitingFor("pact", p.level), tap ? function () { A.openUse("pact", "Pact slots", p.count, p.used); } : null);
    (sh.arcanum || []).forEach(function (x) { pipRow(c, "Mystic Arcanum " + A.ordinal(x.level), 1, x.used ? 1 : 0, waitingFor("arcanum", x.level), null); });
  }

  // Pips: what is left, then the ones waiting casts will spend (dashed), then the spent ones.
  function pipRow(parent, label, max, used, waiting, onTap) {
    var r = add(parent, onTap ? button("kv use", null, onTap) : el("div", "kv"));
    add(r, el("span", "k", label));
    var pips = add(r, el("span", "pips"));
    var left = Math.max(0, max - used), wait = Math.min(waiting || 0, left);
    for (var i = 0; i < max; i++) add(pips, el("span", "pip" + (i < left - wait ? " full" : (i < left ? " wait" : ""))));
    pips.title = (left - wait) + " of " + max + " left" + (wait ? ", " + wait + " waiting for the DM" : "");
  }

  function preparedCard(root, pr) {
    var c = add(root, el("div", "card prepcard"));
    var row = add(c, el("div", "row"));
    var t = add(row, el("div", "grow"));
    add(t, el("div", "what", "📖 " + pr.label + ": " + (pr.prepared || []).length + " of " + pr.count + " prepared"));
    add(t, el("div", "how", pr.from === "spellbook" ? "From your spellbook, usually after a Long Rest." : "From your class's list, usually after a Long Rest."));
    if (pol("prepared") !== "off" && !locked()) add(row, button("ghost small", "Change", function () { openPrepared(pr.class); }));
  }

  function spellList(root, sh) {
    var by = {};
    (sh.spells || []).forEach(function (s) { (by[s.level] = by[s.level] || []).push(s); });
    var levels = Object.keys(by).map(Number).sort(function (a, b) { return a - b; });
    if (!levels.length) { add(card(root), el("p", "muted", "No spells recorded yet: the DM fills them in on the laptop.")); return; }
    levels.forEach(function (lv) {
      var c = card(root, lv === 0 ? "Cantrips" : A.ordinal(lv) + " level");
      var slot = (sh.slots || []).filter(function (s) { return s.level === lv; })[0];
      if (slot) {
        var w = waitingFor("slot", lv), free = Math.max(0, slot.max - slot.used - w);
        add(c.querySelector("h3"), el("span", "lvleft", " · " + free + " of " + slot.max + " slots left" + (w ? " · " + w + " waiting" : "")));
      }
      by[lv].forEach(function (s) {
        var sp = spellOf(s.id);
        var b = add(c, button("rowbtn spellrow" + (s.kind === "spellbook" ? " dim" : ""), null, function () { openSpell(s.id); }));
        b.dataset.spell = s.id;
        add(b, el("span", "lbl", s.name));
        var tags = [];
        if (sp && sp.concentration) tags.push("C");
        if (sp && sp.ritual) tags.push("R");
        if (sp && sp.area) tags.push("🎯");
        add(b, el("span", "tags", tags.join(" ")));
        if (KIND_TAGS[s.kind]) add(b, el("span", "src", KIND_TAGS[s.kind]));
      });
    });
  }

  function footer(root, sh) {
    var cat = SP.catalog;
    var f = add(root, el("div", "attrib"));
    if (SP.failed) { add(f, el("p", "muted", "The spell texts could not be loaded; reload the page to try again.")); return; }
    if (!cat) { add(f, el("p", "muted", "Loading the spell texts…")); return; }
    add(f, el("p", "", cat.attribution[sh.ruleset || "srd-5.2.1"] || ""));
    if (cat.notice) add(f, el("p", "", cat.notice));
  }

  // A spell's text, how to cast it and the Cast (or Aim) button.
  function openSpell(id) {
    var entry = entryOf(id);
    var sp = spellOf(id);
    SP.open = id;
    var panel = A.openSheet(entry ? entry.name : id, "spell");
    if (!sp) {
      add(panel, el("p", "muted", SP.failed ? "The spell text could not be loaded." : "Loading the spell…"));
      loadCatalog();
      return;
    }
    var comps = (sp.components || []).join(", ") + (sp.material ? " (" + sp.material + ")" : "");
    var dur = typeof sp.duration === "string" ? sp.duration : (sp.duration && sp.duration.text) || "";
    add(panel, el("div", "spellmeta", [capital(sp.level ? A.ordinal(sp.level) + "-level " + (sp.school || "") : (sp.school || "") + " cantrip"),
      capital(String(sp.cast || "").replace("_", " ")), sp.range, dur, comps].filter(Boolean).join(" · ")));
    var bits = [];
    if (sp.concentration) bits.push("Concentration");
    if (sp.ritual) bits.push("Ritual");
    if (sp.save) bits.push(sp.save.ability + " save" + (sp.save.success === "half" ? ", half on a success" : ""));
    if (sp.attack) bits.push(sp.attack + " spell attack");
    var area = areaOf(sp);
    if (area) bits.push(area.size + "-ft " + area.kind);
    if (bits.length) add(panel, el("div", "spellinfo", bits.join(" · ")));
    var text = add(panel, el("div", "spelltext text", String(sp.text || "").replace(/\*\*/g, "")));
    if (sp.higher) add(text, el("p", "higher", String(sp.higher).replace(/\*\*/g, "")));
    if (!entry || entry.kind === "spellbook") {
      add(panel, el("p", "muted", "Not prepared: prepare it to cast it."));
      return;
    }
    if (pol("cast") === "off" || locked()) {
      add(panel, el("p", "muted", locked() ? "The DM has paused your phone." : "The DM casts your spells for now."));
      return;
    }
    var opts = castOptions(sp, entry);
    var pick = null;
    opts.forEach(function (o) { if (!pick && o.left !== 0 && (entry.kind !== "ritual" || o.kind === "ritual")) pick = o; });
    if (!pick) pick = opts[0];
    var warn = add(panel, el("div", "warn"));
    var go = null;
    var tg = entry.target && onMap() && A.myCreature && A.myCreature() ? entry.target : null;
    if (SP.targets.spell !== id) SP.targets = { spell: id, ids: [] };
    var tbox = null;
    var refresh = function () {
      var w = [];
      if (pick && pick.left === 0) w.push("No " + (pick.kind === "arcanum" ? "Mystic Arcanum" : A.ordinal(pick.level) + "-level slot") + " left" +
        (pick.waiting ? ": your casts waiting for the DM use them." : "."));
      var conc = (A.sheet().concentration_info || {}).name;
      if (sp.concentration && conc) w.push("Ends your concentration on " + conc + ".");
      if (area && !onMap()) w.push("Your character is not on this map: the area is not placed.");
      var count = tg ? countAt(tg, sp, pick) : 0;
      if (tg && tbox) drawTargets(tbox, sp, tg, count, refresh);
      var n = SP.targets.ids.length;
      if (tg && n > count) w.push("At this level " + sp.name + " targets " + count + ": pick fewer.");
      warn.textContent = w.join(" ");
      if (go) go.disabled = !pick || pick.left === 0 || (!!tg && (n === 0 || n > count));
    };
    add(panel, el("div", "caption", "Cast with"));
    if (opts.length > 1) {
      var seg = A.segment(panel, opts.map(function (o, i) { return [String(i), o.label]; }), String(opts.indexOf(pick)), function (v) {
        pick = opts[Number(v)];
        refresh();
      });
      seg.classList.add("wrap");
    } else if (pick) {
      add(panel, el("div", "castwith", pick.label));
    }
    if (tg) tbox = add(panel, el("div", ""));
    var aim = area && onMap() && aimed(area);
    var label = aim ? "🎯 Aim on the map" : (area && area.shape === "emanation" && onMap() ? "✨ Cast it around you" : "✨ Cast " + sp.name);
    go = add(panel, button("primary wide", label, function () {
      if (!pick) return;
      if (aim) { A.closeSheet(); startAim(sp, entry, pick, area); return; }
      send(sp, pick, null, tg ? SP.targets.ids.slice() : null);
      A.closeSheet();
    }));
    add(panel, el("p", "muted", aim ? "You place it; the DM sees where and accepts it." :
      (tg ? "The table rolls " + (tg.kind === "save" ? "the saves" : "the spell attack") + " now. " : "") +
      (pol("cast") === "apply" ? "Cast at once; the DM can undo it." : "The DM confirms it; the slot is spent then.")));
    refresh();
  }
  A.openSpell = openSpell;

  function capital(t) { return t ? t.charAt(0).toUpperCase() + t.slice(1) : t; }

  // "8 rounds", "10 minutes", "1 hour" (1 round = 6 seconds).
  function timeLeft(rounds) {
    if (rounds < 10 || rounds % 10 !== 0) return rounds + " round" + (rounds === 1 ? "" : "s");
    var min = rounds / 10;
    if (min >= 60 && min % 60 === 0) return min / 60 + " hour" + (min === 60 ? "" : "s");
    return min + " minute" + (min === 1 ? "" : "s");
  }

  function send(sp, pick, area, targets) {
    var msg = { t: "cast", spell: sp.id, option: { kind: pick.kind, level: pick.level } };
    if (area) msg.area = area;
    if (targets) msg.targets = targets;
    msg.cb = function (a) {
      if (a.ok) {
        stopAim();
        if (targets) SP.targets = { spell: "", ids: [] };
        var what = a.text ? a.text : sp.name + ".";
        A.toast(a.pid ? "Sent to the DM: " + what : "Cast: " + what, a.pid ? "" : "good", a.text ? 6000 : undefined);
      }
      return false;
    };
    A.act(msg);
  }

  // Creatures [sp] targets when cast with [pick] (the sheet's counts per slot level from the spell's own).
  function countAt(tg, sp, pick) {
    var c = tg.counts || [1], i = Math.max(0, (pick ? pick.level : sp.level || 0) - (sp.level || 0));
    return c[Math.min(i, c.length - 1)] || 1;
  }

  // Everyone else on the map, nearest first (allies after foes at the same distance); the dead left out.
  function others() {
    var me = A.myCreature();
    var list = ((S.state && S.state.creatures) || []).filter(function (c) {
      return (!me || c.id !== me.id) && (c.conditions || []).indexOf("Dead") < 0;
    });
    if (me) list.sort(function (a, b) {
      var d = A.creatureDistance(me, a) - A.creatureDistance(me, b);
      return d !== 0 ? d : (A.friendly(a) ? 1 : 0) - (A.friendly(b) ? 1 : 0);
    });
    return list;
  }

  // A tap picks or drops a target: one at a time for a single-target spell, up to [count] otherwise.
  function toggleTarget(id, count) {
    var ids = SP.targets.ids, i = ids.indexOf(id);
    if (i >= 0) ids.splice(i, 1);
    else if (count === 1) SP.targets.ids = [id];
    else if (ids.length < count) ids.push(id);
    else A.toast("Up to " + count + " at this level: drop one first.", "warn");
  }

  function drawTargets(box, sp, tg, count, changed) {
    clear(box);
    var me = A.myCreature(), list = others();
    SP.targets.ids = SP.targets.ids.filter(function (id) { return list.some(function (c) { return c.id === id; }); });
    var c = card(box, (tg.kind === "save" ? "Who must save" : "Target") + " — " + (count > 1 ? "up to " + count + ", " : "") + tg.range_ft + " ft");
    if (A.board) add(c, button("ghost", "🎯 Pick on the map", function () { startPick(sp, tg, count); })).style.marginBottom = "6px";
    if (!list.length) add(c, el("p", "muted", "Nobody else is on the map."));
    list.forEach(function (o) {
      var d = me ? A.creatureDistance(me, o) : 0, far = d > tg.range_ft, on = SP.targets.ids.indexOf(o.id) >= 0;
      var b = add(c, button("rowbtn spellrow" + (far ? " dim" : "") + (on ? " on" : ""), null, function () {
        toggleTarget(o.id, count);
        changed();
      }));
      b.dataset.target = o.id;
      add(b, el("span", "lbl", (on ? "✓ " : "") + o.name + (A.friendly(o) ? " (ally)" : "")));
      add(b, el("span", "src", d + " ft" + (far ? " · out of range" : "")));
    });
  }

  // Taps on the map pick the targets (rings: green in range, red out of it; ✓ on a picked one); Done goes back.
  function startPick(sp, tg, count) {
    var me = A.myCreature();
    if (!me || !A.board) return;
    if (SP.aim) stopAim();
    A.closeSheet();
    A.showTab("map");
    SP.picking = { sp: sp, tg: tg, count: count };
    document.body.classList.add("aim-on");
    A.board.target = {
      from: me.id,
      status: function (c) {
        var d = A.creatureDistance(me, c);
        return { ok: d <= tg.range_ft, far: false, label: (SP.targets.ids.indexOf(c.id) >= 0 ? "✓ " : "") + d + " ft" };
      },
      onPick: function (c) {
        if (!c || c.id === me.id) return;
        toggleTarget(c.id, count);
        A.board.dirty = true;
        if (count === 1) { stopPick(true); return; }
        pickBar();
      }
    };
    A.board.dirty = true;
    pickBar();
  }

  function pickBar() {
    var st = SP.picking, bar = A.$("aimbar");
    if (!st) return;
    clear(bar);
    bar.classList.remove("hidden");
    var head = add(bar, el("div", "aimhead"));
    add(head, el("span", "nm", "🎯 " + st.sp.name + ": tap " + (st.count > 1 ? "up to " + st.count + " creatures" : "who it targets")));
    add(head, el("span", "muted", SP.targets.ids.length + " picked"));
    add(bar, el("div", "aimhelp", "Green: in range (" + st.tg.range_ft + " ft) · red: out of range. Two fingers move the map."));
    var row = add(bar, el("div", "row"));
    add(row, button("primary grow", "Done", function () { stopPick(true); }));
    add(row, button("ghost", "Cancel", function () { stopPick(false); }));
    A.stripRoom();
  }

  function stopPick(reopen) {
    var st = SP.picking;
    if (!st) return;
    SP.picking = null;
    A.board.target = null;
    A.board.dirty = true;
    document.body.classList.remove("aim-on");
    A.$("aimbar").classList.add("hidden");
    A.renderMapUi();
    if (reopen) openSpell(st.sp.id);
  }

  // The template on the map: a finger moves it (or turns a cone or line from the caster); the bar sends it to the DM.
  function startAim(sp, entry, pick, area) {
    var me = S.me, n = me.footprint || 1;
    var caster = [me.position[0] + n / 2, me.position[1] + n / 2];
    var a = { shape: area.shape, radius: area.radius, width: area.width, rotation: 0, color: colorOf(sp), footprint: 1,
      origin: caster, moves: true, turns: false, label: sp.name };
    if (area.self && (area.shape === "cone" || area.shape === "line")) {
      a.center = caster.slice();
      a.moves = false;
      a.turns = true;
    } else if (area.self) {
      a.center = window.Board.snap(a.shape, a.radius, caster[0] + n / 2 + a.radius / 2, caster[1]);
    } else {
      var c = A.board.viewCenter();
      a.center = window.Board.snap(a.shape, a.radius, c[0], c[1]);
    }
    SP.aim = { sp: sp, entry: entry, pick: pick, area: area, a: a };
    A.showTab("map");
    document.body.classList.add("aim-on");
    A.board.setAim(a, function () { renderAimBar(); });
    renderAimBar();
  }

  function stopAim() {
    if (!SP.aim) return;
    SP.aim = null;
    A.board.setAim(null, null);
    document.body.classList.remove("aim-on");
    A.$("aimbar").classList.add("hidden");
    A.renderMapUi();
  }
  A.stopAim = stopAim;

  // Feet from the caster's space to [p] with the table's diagonal rule (PlayerSpells.distance_ft).
  function distanceFt(p) {
    var me = S.me, n = me.footprint || 1, x0 = me.position[0], y0 = me.position[1];
    var dx = Math.ceil(Math.max(0, x0 - p[0], p[0] - (x0 + n)) - 0.001);
    var dy = Math.ceil(Math.max(0, y0 - p[1], p[1] - (y0 + n)) - 0.001);
    if (me.diagonal === "5") return 5 * Math.max(dx, dy);
    return 5 * (Math.max(dx, dy) + Math.floor(Math.min(dx, dy) / 2));
  }

  function touches(a) {
    var me = S.me, n = me.footprint || 1, h = a.shape === "cube" ? a.radius / 2 : a.radius;
    var gx = Math.max(0, me.position[0] - (a.center[0] + h), (a.center[0] - h) - (me.position[0] + n));
    var gy = Math.max(0, me.position[1] - (a.center[1] + h), (a.center[1] - h) - (me.position[1] + n));
    return gx < 0.01 && gy < 0.01;
  }

  function renderAimBar() {
    var bar = A.$("aimbar");
    clear(bar);
    var st = SP.aim;
    if (!st) { bar.classList.add("hidden"); return; }
    bar.classList.remove("hidden");
    var a = st.a, sp = st.sp;
    var problem = "", info = "";
    if (st.area.self && a.moves && !touches(a)) problem = "It must start next to you.";
    else if (!st.area.self && typeof sp.range_ft === "number") {
      var ft = distanceFt(a.center);
      if (ft > sp.range_ft) problem = "Out of range: " + ft + " ft; the range is " + sp.range_ft + " ft.";
      else info = ft + " ft away";
    }
    a.bad = !!problem;
    var hit = A.board.inside(a), inside = hit.length;
    var friends = hit.filter(function (c) { return window.Board.friendly(c); }).length;
    var head = add(bar, el("div", "aimhead"));
    add(head, el("span", "nm", "🎯 " + sp.name + " · " + (st.pick.level ? A.ordinal(st.pick.level) + " level" : "cantrip")));
    add(head, el("span", "muted", inside + " creature" + (inside === 1 ? "" : "s") + " inside" +
      (friends ? " (" + friends + " on your side)" : "") + (info ? " · " + info : "")));
    add(bar, el("div", problem ? "aimhelp bad" : "aimhelp", problem || (a.turns ? "Drag or tap to turn it (15° steps); two fingers move the map."
      : "Drag to move it, or tap where it goes; two fingers move the map.")));
    var row = add(bar, el("div", "row"));
    var go = add(row, button("primary grow", "Send to the DM", function () {
      send(sp, st.pick, { center: a.center.slice(), rotation: a.rotation });
    }));
    go.disabled = !!problem;
    add(row, button("ghost", "Cancel", stopAim));
    A.stripRoom();
  }

  // Prepared spells of a class: tap to prepare or unprepare (the server checks the list and the count); a change
  // waiting for the DM shows ⏳ and waits. The list keeps its place when it is drawn again.
  function openPrepared(cls) {
    var pr = (A.sheet().prepare || []).filter(function (x) { return x.class === cls; })[0];
    var old = SP.prep === cls && A.sheetKind() === "prepared" ? document.querySelector("#rollsheet .preplist") : null;
    var top = old ? old.scrollTop : 0;
    SP.prep = cls;
    if (!pr) { A.closeSheet(); return; }
    var waits = {}, adding = 0;
    (S.me && S.me.pending || []).forEach(function (p) {
      if (p.kind !== "prepare" || p.class !== cls) return;
      waits[p.spell] = p;
      if (p.on) adding++;
    });
    var panel = A.openSheet("📖 " + pr.label + " — prepared spells", "prepared");
    var count = add(panel, el("p", "muted", (pr.prepared || []).length + " of " + pr.count + " prepared" +
      (Object.keys(waits).length ? " · " + Object.keys(waits).length + " waiting" : "") +
      (pol("prepared") === "approve" ? " · the DM confirms each change" : " · the DM can undo a change")));
    count.id = "prep-count";
    var list = add(panel, el("div", "preplist"));
    var by = {};
    (pr.options || []).forEach(function (id) {
      var sp = spellOf(id), lv = sp ? sp.level : 0;
      (by[lv] = by[lv] || []).push({ id: id, name: sp ? sp.name : id, sp: sp });
    });
    Object.keys(by).map(Number).sort(function (a, b) { return a - b; }).forEach(function (lv) {
      add(list, el("div", "spell-lv", A.ordinal(lv) + " level"));
      by[lv].forEach(function (o) {
        var on = (pr.prepared || []).indexOf(o.id) >= 0, wait = waits[o.id];
        var full = !on && !wait && (pr.prepared || []).length + adding >= pr.count;
        var b = add(list, button("prepbtn" + (on ? " on" : "") + (wait ? " wait" : ""), (wait ? "⏳ " : (on ? "✓ " : "")) + o.name, function () {
          if (full) { A.toast("You have prepared " + pr.count + ": unprepare one first.", "warn"); return; }
          A.act({ t: "prepare", class: cls, spell: o.id, on: !on });
          b.disabled = true;
        }));
        b.dataset.spell = o.id;
        if (wait) { b.disabled = true; b.title = (wait.on ? "Prepared" : "Unprepared") + " once the DM confirms it"; }
        if (full) b.classList.add("full");
      });
    });
    list.scrollTop = top;
  }

  A.on("me", function () {
    A.whenStill("spells", render);
    A.whenStill("prepared", function () { if (A.sheetKind() === "prepared" && SP.prep) openPrepared(SP.prep); });
    // The player's own areas waiting for the DM, drawn dashed (D28: nobody else sees them).
    var ghosts = (S.me && S.me.pending || []).filter(function (p) { return p.kind === "cast" && p.area && p.aimed; }).map(function (p) {
      return { area: p.area, label: "⏳ " + p.what.replace(/^casts /, "") };
    });
    A.board.setGhosts(ghosts);
    if (SP.aim && (!S.me || !S.me.on_map)) stopAim();
  });
  A.on("tab", function (name) {
    if (name === "spells") render();
    if (name !== "map" && SP.aim) stopAim();
    if (name !== "map" && SP.picking) stopPick(false);
  });
  A.on("welcome", function () { render(); });
  A.on("reset", function () {
    stopAim();
    stopPick(false);
    SP.prep = "";
    A.board.setGhosts([]);
  });
  A.on("ack", function (a, m) {
    if (m.t === "prepare" && !a.ok && A.sheetKind() === "prepared") openPrepared(m.class);
  });
})();
