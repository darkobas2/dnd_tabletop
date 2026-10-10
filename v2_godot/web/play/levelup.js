"use strict";
// The level-up on the phone (decision D20): the steps of the DM's level-up wizard — class (and subclass), hit points
// (the fixed value, or the table rolls the die once), the level's features and choices, spells — then the review, sent
// to the DM, who approves it or opens it in the wizard first. The table answers every step (levelup_plan) and checks
// the submission again.
(function () {
  var A = window.App;
  if (!A || A.TV) return;
  var S = A.S, el = A.el, add = A.add, clear = A.clear, button = A.button;
  var TITLES = { "class": "Class", hp: "Hit points", features: "Features", spells: "Spells", review: "Review" };
  var L = window.__levelup = { open: false, step: "class", plan: null, cls: "", sub: "", hp: "fixed", picks: {}, preset: {},
    asking: 0, loading: false, error: "", search: {}, more: false, shown: "", sending: false };

  function pol() { return A.policy().levelup || "off"; }
  function pending() { return (S.me && S.me.pending || []).filter(function (p) { return p.kind === "levelup"; })[0] || null; }

  // The Character tab's entry: the button while a level is available, or the level-up waiting for the DM.
  A.levelUpEntry = function (cardEl) {
    var sh = A.sheet(), p = pending();
    if (p) {
      var chip = add(cardEl, el("div", "waitchip"));
      add(chip, el("span", "grow", "⏳ Level " + p.level + " — waiting for the DM"));
      add(chip, button("x", "✕", function () { A.act({ t: "cancel", pid: p.pid }); }));
      return;
    }
    if (sh.levels_available > 0 && !sh.at_max && pol() !== "off" && !(S.me && S.me.locked)) {
      add(cardEl, button("primary wide", "▲ Level up to " + ((sh.level || 0) + 1) + "…", open)).id = "levelup-open";
    }
  };

  function open() {
    L.open = true;
    L.step = "class";
    L.plan = null;
    L.cls = "";
    L.sub = "";
    L.hp = "fixed";
    L.picks = {};
    L.preset = {};
    L.error = "";
    L.search = {};
    L.more = false;
    L.sending = false;
    L.asiTwo = false;
    A.closeSheet();
    A.$("levelup").classList.remove("hidden");
    document.body.classList.add("levelup-on");
    ask(false);
    render();
  }
  A.openLevelUp = open;

  function close() {
    L.open = false;
    A.$("levelup").classList.add("hidden");
    document.body.classList.remove("levelup-on");
  }

  // Asks the table what the level brings with the choices so far ([review]: with the before / after review).
  function ask(review) {
    var my = ++L.asking;
    L.loading = true;
    A.act({ t: "levelup_plan", "class": L.cls, subclass: L.sub, hp: L.hp, picks: clean(L.picks), review: !!review, cb: function (a) {
      if (my !== L.asking) return true;
      L.loading = false;
      if (a.ok && a.plan) {
        var p = a.plan;
        L.plan = p;
        L.cls = p["class"];
        if (p.subclass.needed && !L.sub && p.subclass.options.length) {
          L.sub = p.subclass.options[0].id;
          ask(review);
          return true;
        }
        if (p.hp.rolled !== null && p.hp.rolled !== undefined) L.hp = "roll";
        presets(p);
        L.error = "";
      } else if (a.code === "duplicate") {
        ask(review);
        return true;
      } else {
        L.error = a.msg || "The table did not answer.";
      }
      render();
      return true;
    } });
  }

  function presets(p) {
    p.choices.forEach(function (c) {
      if (c.preset && L.picks[c.key] === undefined) {
        L.picks[c.key] = c.preset.slice();
        L.preset[c.key] = c.preset.join(",");
      }
    });
  }

  // Only what LevelUpPlan reads: empty picks, and a list left as it was (the prepared spells), are left out.
  function clean(picks) {
    var out = {};
    Object.keys(picks).forEach(function (k) {
      var v = picks[k];
      if (v === null || v === undefined || v === "" || (Array.isArray(v) && !v.length) || (typeof v === "object" && !Array.isArray(v) && !Object.keys(v).length)) return;
      if (Array.isArray(v) && L.preset[k] === v.join(",")) return;
      out[k] = v;
    });
    return out;
  }

  function steps() {
    var out = ["class", "hp", "features"];
    if (L.plan && L.plan.choices.some(function (c) { return c.kind === "spells" || c.kind === "swap"; })) out.push("spells");
    out.push("review");
    return out;
  }

  function go(delta) {
    var list = steps(), i = Math.max(0, Math.min(list.length - 1, list.indexOf(L.step) + delta));
    L.step = list[i];
    if (L.step === "review") { L.plan.review = null; ask(true); }
    render();
  }

  function render() {
    var root = A.$("levelup");
    if (!L.open) return;
    var top = root.scrollTop;
    clear(root);
    var box = add(root, el("div", "pbox"));
    var head = add(box, el("div", "phead"));
    add(head, el("h2", "grow", "▲ Level up"));
    add(head, button("close", "✕", close));
    var p = L.plan;
    add(box, el("div", "lvsub", p ? p.name + " · level " + p.level + " → " + p.total_level + " (" + p.class_name + " " + p.class_level + ")" : "Asking the table…"));
    var chips = add(box, el("div", "stepchips"));
    steps().forEach(function (s, i) { add(chips, el("span", "stepchip" + (s === L.step ? " on" : ""), (i + 1) + " " + TITLES[s])); });
    var body = add(box, el("div", "lvbody"));
    if (L.error) add(body, el("p", "warn", L.error));
    if (!p) add(body, el("div", "spin"));
    else if (L.step === "class") classStep(body, p);
    else if (L.step === "hp") hpStep(body, p);
    else if (L.step === "features") featuresStep(body, p);
    else if (L.step === "spells") spellsStep(body, p);
    else reviewStep(body, p);
    nav(root);
    root.scrollTop = L.step === L.shown ? top : 0;
    L.shown = L.step;
  }

  function nav(root) {
    var bar = add(root, el("div", "lvnav"));
    var list = steps(), i = list.indexOf(L.step);
    var back = add(bar, button("ghost", "◀ Back", function () { go(-1); }));
    back.disabled = i <= 0;
    if (L.step === "review") {
      var send = add(bar, button("primary grow", L.sending ? "Sending…" : "Send to the DM", submit));
      send.disabled = !L.plan || !L.plan.review || L.loading || L.sending;
      send.id = "levelup-send";
    } else {
      var next = add(bar, button("primary grow", "Next ▶", function () { go(1); }));
      next.disabled = !L.plan || L.loading;
      next.id = "levelup-next";
    }
  }

  function optRow(parent, o, on, onPick) {
    var b = add(parent, button("optrow" + (on ? " on" : ""), null, onPick));
    var t = add(b, el("div", "grow"));
    add(t, el("div", "nm", (on ? "✓ " : "") + o.name));
    if (o.note) add(t, el("div", "warn small", "⚠ " + o.note));
    if (on && o.text) add(t, el("div", "text small", o.text));
    b.dataset.id = o.id;
    return b;
  }

  function classStep(body, p) {
    add(body, el("p", p.available ? "good" : "warn", p.available ? "▲ " + p.available_text : "No level is available yet."));
    var own = p.classes.filter(function (c) { return c.own; }), others = p.classes.filter(function (c) { return !c.own; });
    add(body, el("h3", "", "Class"));
    var pick = function (c) {
      return function () {
        if (c.id === L.cls) return;
        L.cls = c.id;
        L.sub = "";
        L.picks = {};
        L.hp = "fixed";
        L.plan = null;
        ask(false);
        render();
      };
    };
    var row = function (c) {
      return optRow(body, { id: c.id, name: c.name + (c.new_class ? " (new class)" : " " + (c.level - 1) + " → " + c.level),
        note: c.warnings.join("; ") }, c.id === L.cls, pick(c));
    };
    own.forEach(row);
    if (L.more || own.every(function (c) { return c.id !== L.cls; })) others.forEach(row);
    else add(body, button("ghost wide", "＋ Another class (multiclass)", function () { L.more = true; render(); }));
    if (p.subclass.needed) {
      add(body, el("h3", "", "Subclass"));
      if (!p.subclass.options.length) add(body, el("p", "muted", "No subclass in the rules: the DM writes it in."));
      p.subclass.options.forEach(function (o) {
        optRow(body, o, o.id === L.sub, function () { L.sub = o.id; L.picks = {}; ask(false); render(); });
      });
    }
    if (p.warnings.length) add(body, el("p", "warn", "⚠ " + p.warnings.join("; ")));
  }

  function hpStep(body, p) {
    var h = p.hp, con = (h.con_mod >= 0 ? "+ " : "− ") + Math.abs(h.con_mod) + " CON", extra = h.extra ? " + " + h.extra : "";
    if (h.first_level) {
      add(body, el("div", "bigchoice on", "The first level takes the hit die's maximum: " + h.die + " " + con + extra));
      return;
    }
    if (h.rolled !== null && h.rolled !== undefined) {
      add(body, el("div", "bigchoice on", "🎲 The table rolled " + h.rolled + " on " + h.roll + ": +" + (Math.max(1, h.rolled + h.con_mod) + h.extra) + " HP"));
      add(body, el("p", "muted", "Rolled once for this level; the roll stays."));
    } else {
      add(body, button("bigchoice" + (L.hp === "fixed" ? " on" : ""), "Fixed: +" + h.gain_fixed + " HP (" + h.fixed + " " + con + extra + ")",
        function () { L.hp = "fixed"; render(); })).id = "levelup-hp-fixed";
      add(body, button("bigchoice", "🎲 Roll " + h.roll + " " + con + extra, function () { L.hp = "roll"; ask(false); render(); })).id = "levelup-hp-roll";
      add(body, el("p", "muted", "The table rolls the die once, in the DM's log, and the roll stays — even if you would rather have the fixed value."));
    }
    add(body, el("p", "", "Max HP now: " + h.max_before + (h.entered ? " (set by the DM: it rises by the same amount)" : "")));
  }

  function featuresStep(body, p) {
    add(body, el("h3", "", "New features"));
    if (!p.features.length) add(body, el("p", "muted", "No new features at this level."));
    p.features.forEach(function (f) {
      var c = add(body, el("div", "feature"));
      add(c, el("div", "nm", f.name));
      var t = add(c, el("div", "text small clamp", f.text));
      t.addEventListener("click", function () { t.classList.toggle("clamp"); });
    });
    var any = false;
    p.choices.forEach(function (c) {
      if (c.kind === "spells" || c.kind === "swap") return;
      any = true;
      var blk = add(body, el("div", "choice"));
      blk.dataset.key = c.key;
      add(blk, el("h3", "", c.title));
      if (c.kind === "single") single(blk, c);
      else if (c.kind === "multi") multi(blk, c);
      else if (c.kind === "asi") asi(blk, c, c.feats || []);
      else if (c.kind === "feat") feat(blk, c);
      else add(blk, el("p", "muted", "The DM fills this one in on the laptop."));
    });
    if (!any) add(body, el("p", "muted", "No choices to make at this level."));
  }

  function single(blk, c) {
    c.options.forEach(function (o) {
      optRow(blk, o, L.picks[c.key] === o.id, function () { L.picks[c.key] = o.id; render(); });
    });
  }

  function multi(blk, c) {
    var chosen = L.picks[c.key] || [];
    add(blk, el("div", "muted", chosen.length + " of " + c.count + " chosen"));
    c.options.forEach(function (o) {
      var on = chosen.indexOf(o.id) >= 0;
      optRow(blk, o, on, function () {
        var list = (L.picks[c.key] || []).slice();
        if (on) list.splice(list.indexOf(o.id), 1);
        else if (list.length >= c.count) { A.toast("Choose " + c.count + ": take one back first.", "warn"); return; }
        else list.push(o.id);
        L.picks[c.key] = list;
        render();
      });
    });
  }

  // +2 to one score or +1 to two (an Ability Score Improvement), or a feat instead where the rules allow one.
  function asi(blk, c, feats) {
    var cur = L.picks.asi || {};
    var keys = Object.keys(cur), two = keys.length === 2 || L.asiTwo === true;
    var seg = A.segment(blk, [["one", "+2 to one score"], ["two", "+1 to two scores"]], two ? "two" : "one", function (v) {
      L.asiTwo = v === "two";
      L.picks.asi = {};
      render();
    });
    seg.classList.add("wrap");
    var grid = add(blk, el("div", "abgrid"));
    c.abilities.forEach(function (ab) {
      var on = cur[ab.id] > 0;
      var b = add(grid, button("abbtn" + (on ? " on" : ""), null, function () {
        var next = {};
        if (two) {
          var have = Object.keys(L.picks.asi || {});
          if (on) have.splice(have.indexOf(ab.id), 1);
          else { if (have.length >= 2) have.shift(); have.push(ab.id); }
          have.forEach(function (k) { next[k] = 1; });
        } else if (!on) next[ab.id] = 2;
        L.picks.asi = next;
        if (c.type === "asi") delete L.picks.feat;
        render();
      }));
      add(b, el("div", "ab", ab.id));
      add(b, el("div", "sc", ab.score + (cur[ab.id] ? " → " + (ab.score + cur[ab.id]) : "")));
      b.dataset.ab = ab.id;
    });
    if (feats.length) {
      add(blk, el("div", "caption", "…or a feat instead"));
      feats.forEach(function (o) {
        optRow(blk, o, L.picks.feat === o.id, function () { L.picks.feat = o.id; L.picks.asi = {}; render(); });
      });
    }
  }

  // 2024: the Ability Score Improvement feat or another one (an Epic Boon at 19), with the feat's own +1 — right under the
  // feat picked, so the long list needs no scrolling back.
  function feat(blk, c) {
    c.feats.forEach(function (o) {
      var on = L.picks.feat === o.id;
      optRow(blk, o, on, function () {
        L.picks.feat = o.id;
        L.picks[c.key] = o.id;
        delete L.picks.feat_increase;
        if (o.id !== "ability-score-improvement") delete L.picks.asi;
        render();
      });
      if (!on) return;
      var sub = add(blk, el("div", "subchoice"));
      if (o.id === "ability-score-improvement") asi(sub, c, []);
      else if (o.increase) featIncrease(sub, c, o);
    });
  }

  function featIncrease(sub, c, o) {
    add(sub, el("div", "caption", o.name + ": +1 to"));
    var row = add(sub, el("div", "abgrid"));
    o.increase.abilities.forEach(function (ab) {
      var on = L.picks.feat_increase && L.picks.feat_increase[ab] === 1;
      var score = (c.abilities.filter(function (x) { return x.id === ab; })[0] || {}).score;
      var b = add(row, button("abbtn" + (on ? " on" : ""), null, function () {
        var inc = {};
        inc[ab] = 1;
        inc.max = o.increase.max;
        L.picks.feat_increase = inc;
        render();
      }));
      add(b, el("div", "ab", ab));
      add(b, el("div", "sc", String(score) + (on ? " → " + (score + 1) : "")));
    });
  }

  function spellsStep(body, p) {
    p.choices.forEach(function (c) {
      if (c.kind === "spells") spellPicker(body, c, p);
      else if (c.kind === "swap") swapPicker(body, c, p);
    });
  }

  function nameOf(id, p) {
    var sp = A.spellOf ? A.spellOf(id) : null;
    if (sp) return { name: sp.name, level: sp.level || 0, school: sp.school || "", conc: !!sp.concentration, ritual: !!sp.ritual };
    return { name: (p.custom_names || {})[id] || id, level: 0, school: "", conc: false, ritual: false };
  }

  function spellPicker(body, c, p) {
    var blk = add(body, el("div", "choice"));
    blk.dataset.key = c.key;
    add(blk, el("h3", "", c.title));
    var chosen = L.picks[c.key] || [];
    add(blk, el("div", "muted", chosen.length + " of " + c.count + " chosen" + (c.optional ? " · optional" : "")));
    if (chosen.length) add(blk, el("div", "chosen", "Chosen: " + chosen.map(function (id) { return nameOf(id, p).name; }).join(", ")));
    var q = add(blk, el("input", "grow"));
    q.type = "text";
    q.placeholder = "Search spells";
    q.value = L.search[c.key] || "";
    q.addEventListener("input", function () {
      L.search[c.key] = q.value;
      var needle = q.value.trim().toLowerCase();
      Array.prototype.forEach.call(blk.querySelectorAll(".spellpick"), function (b) {
        b.classList.toggle("hidden", needle !== "" && b.dataset.name.indexOf(needle) < 0 && !b.classList.contains("on"));
      });
    });
    var needle = (L.search[c.key] || "").trim().toLowerCase();
    var ids = c.spells.slice();
    // A Wizard prepares from the spellbook: this level's new spells join the list.
    if (c.from_book) {
      p.choices.forEach(function (o) {
        if (o.type === "spellbook") (L.picks[o.key] || []).forEach(function (id) { if (ids.indexOf(id) < 0) ids.push(id); });
      });
    }
    ids.forEach(function (id) {
      var info = nameOf(id, p), on = chosen.indexOf(id) >= 0;
      var b = add(blk, button("spellpick" + (on ? " on" : ""), null, function () {
        var list = (L.picks[c.key] || []).slice();
        if (on) list.splice(list.indexOf(id), 1);
        else if (list.length >= c.count) { A.toast("Choose " + c.count + ": take one back first.", "warn"); return; }
        else list.push(id);
        L.picks[c.key] = list;
        render();
      }));
      b.dataset.id = id;
      b.dataset.name = info.name.toLowerCase();
      if (needle && b.dataset.name.indexOf(needle) < 0 && !on) b.classList.add("hidden");
      add(b, el("span", "lbl", (on ? "✓ " : "") + info.name));
      add(b, el("span", "src", [info.level ? A.ordinal(info.level) : "cantrip", info.school].filter(Boolean).join(" · ") +
        (info.conc ? " · C" : "") + (info.ritual ? " · R" : "")));
    });
  }

  function swapPicker(body, c, p) {
    var blk = add(body, el("div", "choice"));
    blk.dataset.key = c.key;
    add(blk, el("h3", "", c.title));
    var cur = L.picks[c.key] || {};
    var row = add(blk, el("div", "row"));
    var out = add(row, el("select", "grow"));
    var inn = add(row, el("select", "grow"));
    var opt = function (sel, value, text) {
      var o = add(sel, el("option", "", text));
      o.value = value;
      return o;
    };
    opt(out, "", "— keep them all —");
    c.from.forEach(function (f) { opt(out, f.id, f.name); });
    opt(inn, "", "— instead —");
    c.spells.forEach(function (id) { opt(inn, id, nameOf(id, p).name); });
    out.value = cur.out || "";
    inn.value = cur["in"] || "";
    var change = function () {
      if (out.value && inn.value) L.picks[c.key] = { out: out.value, "in": inn.value };
      else delete L.picks[c.key];
    };
    out.addEventListener("change", change);
    inn.addEventListener("change", change);
  }

  function reviewStep(body, p) {
    var rv = p.review;
    if (!rv) { add(body, el("div", "spin")); return; }
    var table = add(body, el("div", "lvtable"));
    rv.rows.forEach(function (r, i) {
      var row = add(table, el("div", "lvrow" + (i === 0 ? " head" : "") + (i > 0 && r[1] !== r[2] ? " changed" : "")));
      r.forEach(function (cell) { add(row, el("span", "", cell)); });
    });
    if (rv.picks.length) {
      add(body, el("h3", "", "Your choices"));
      var ul = add(body, el("ul", "list"));
      rv.picks.forEach(function (x) { add(ul, el("li", "", x)); });
    }
    if (rv.warnings.length) {
      var w = add(body, el("div", "lvwarn"));
      rv.warnings.forEach(function (x) { add(w, el("div", "warn", "⚠ " + x)); });
      add(w, el("div", "muted", "The DM sees these too and decides."));
    }
    add(body, el("p", "muted", "The DM approves it, or changes it on the laptop first."));
  }

  function submit() {
    if (!L.plan || L.sending) return;
    L.sending = true;
    render();
    A.act({ t: "levelup", base_rev: L.plan.rev, plan: { "class": L.cls, subclass: L.sub, hp: L.hp, picks: clean(L.picks) }, cb: function (a) {
      L.sending = false;
      if (a.ok) {
        close();
        A.toast("Sent to the DM: level " + L.plan.total_level + ".", "good");
        A.showTab("sheet");
      } else if (a.code === "stale") {
        A.toast("Your character changed meanwhile; check the level-up again.", "warn");
        L.plan.review = null;
        ask(true);
        render();
      } else {
        render();
        return false;
      }
      return true;
    } });
  }

  // Another join link in this tab: another character.
  A.on("reset", function () { if (L.open) close(); });
  A.on("me", function () {
    if (!L.open) return;
    var sh = A.sheet();
    if (pending() || !(sh.levels_available > 0) || sh.at_max) close();
  });
})();
