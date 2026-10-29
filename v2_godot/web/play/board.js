"use strict";
// The map board of the player app and the TV view: draws the public state (map, grid, effects, tokens) and pings on a
// canvas, pans and zooms with fingers or a mouse, lets a player drag only their own tokens, and reports a long press
// (a ping). While a spell's area is aimed (aim.js) one finger moves or turns it. Text is drawn, never parsed.
(function () {
  var DRAG_SLOP = 7;
  var PENDING_MS = 6000;
  // Redraw intervals while something moves on its own: a video map or animated effects, and the active token's
  // pulse (a phone redrawing the whole map at 60 fps through a long fight drains its battery).
  var VIDEO_MS = 32;
  var EFFECT_MS = 32;
  var PULSE_MS = 80;
  var LONG_PRESS_MS = 550;
  var PING_MS = 3000;

  function Board(canvas, opts) {
    this.canvas = canvas;
    this.ctx = canvas.getContext("2d");
    this.opts = opts || {};
    this.snap = null;
    // Cells the DM has not revealed: "x,y" -> true, and the same as merged runs per row [[x0, x1, y], ...].
    this.hidden = {};
    this.hiddenRuns = [];
    this.mapId = null;
    this.map = null;
    this.mapLoaded = false;
    this.mapFailed = false;
    this.mapDom = false;
    this.images = {};
    this.conditions = {};
    this.cam = { x: 0, y: 0, z: 1 };
    this.userMoved = false;
    // A centerOn() made before the map's size was known (a video's metadata not loaded yet): redone once it is.
    this.recenter = null;
    this.lastRender = 0;
    this.own = {};
    this.self = null;
    this.pending = {};
    this.pointers = {};
    this.drag = null;
    this.pan = null;
    this.pinch = null;
    this.dirty = true;
    this.visible = true;
    this.pings = [];
    this.pressTimer = null;
    this.longPressed = false;
    // The area being aimed ({shape, radius, width, rotation, center, color, footprint, origin, moves, turns}) and the
    // player's own areas waiting for the DM ([{area, label}]).
    this.aim = null;
    this.onAim = null;
    this.aiming = null;
    this.ghosts = [];
    // Picking an attack's target (attack.js): {from, status(c) -> {ok, far, label}, onPick(c)}.
    this.target = null;
    this.w = 0;
    this.h = 0;
    var self = this;
    canvas.addEventListener("pointerdown", function (e) { self.onDown(e); });
    canvas.addEventListener("pointermove", function (e) { self.onMove(e); });
    canvas.addEventListener("pointerup", function (e) { self.onUp(e, false); });
    canvas.addEventListener("pointercancel", function (e) { self.onUp(e, true); });
    canvas.addEventListener("wheel", function (e) { self.onWheel(e); }, { passive: false });
    window.addEventListener("resize", function () { self.resize(); });
    // The canvas box also changes without a window resize (the TV's layout, a pane shown again).
    if (window.ResizeObserver) new ResizeObserver(function () { self.resize(); }).observe(canvas);
    this.resize();
    requestAnimationFrame(function loop() { self.frame(); requestAnimationFrame(loop); });
  }

  Board.prototype.setConditions = function (list) {
    var out = {};
    (list || []).forEach(function (c) { out[c.name] = c; });
    this.conditions = out;
    this.dirty = true;
  };

  // A new public snapshot; mapId changes when the DM opens another map.
  Board.prototype.setState = function (snap, mapId) {
    var newMap = mapId !== this.mapId || !this.snap || (this.snap.is_video_map !== snap.is_video_map);
    this.snap = snap;
    this.setHidden(snap.hidden_cells);
    var now = Date.now();
    var byId = {};
    (snap.creatures || []).forEach(function (c) { byId[c.id] = c; });
    for (var id in this.pending) {
      var p = this.pending[id];
      var c = byId[id];
      if (!c || (c.position[0] === p.cell[0] && c.position[1] === p.cell[1] && p.acked) || now - p.at > PENDING_MS) {
        delete this.pending[id];
      }
    }
    if (newMap) {
      this.mapId = mapId;
      this.userMoved = false;
      this.recenter = null;
      this.loadMap();
    }
    this.dirty = true;
  };

  Board.prototype.setHidden = function (cells) {
    var set = {}, rows = {};
    (cells || []).forEach(function (c) {
      if (!c || c.length !== 2) return;
      var x = c[0] | 0, y = c[1] | 0;
      set[x + "," + y] = true;
      (rows[y] = rows[y] || []).push(x);
    });
    var runs = [];
    Object.keys(rows).forEach(function (k) {
      var xs = rows[k].sort(function (a, b) { return a - b; }), y = +k, x0 = xs[0], x1 = xs[0];
      for (var i = 1; i < xs.length; i++) {
        if (xs[i] <= x1 + 1) { x1 = Math.max(x1, xs[i]); continue; }
        runs.push([x0, x1, y]);
        x0 = x1 = xs[i];
      }
      runs.push([x0, x1, y]);
    });
    this.hidden = set;
    this.hiddenRuns = runs;
  };

  // True when a creature of footprint [fp] at [cell] would stand on any unrevealed cell.
  Board.prototype.coversHidden = function (cell, fp) {
    for (var dx = 0; dx < fp; dx++) for (var dy = 0; dy < fp; dy++) {
      if (this.hidden[(cell[0] + dx) + "," + (cell[1] + dy)]) return true;
    }
    return false;
  };

  // Ids this page may drag, and the player's own creature (drawn even while hidden from the others).
  Board.prototype.setOwn = function (ids, self) {
    var out = {};
    (ids || []).forEach(function (id) { if (id) out[id] = true; });
    this.own = out;
    this.self = self || null;
    this.dirty = true;
  };

  // The server answers after the state that shows the move went out, so a confirmed move may already be in place.
  Board.prototype.moveAcked = function (id, ok) {
    var p = this.pending[id];
    if (!p) return;
    var c = this.find(id);
    if (!ok || (c && c.position[0] === p.cell[0] && c.position[1] === p.cell[1])) delete this.pending[id];
    else p.acked = true;
    this.dirty = true;
  };

  Board.prototype.setVisible = function (on) {
    this.visible = on;
    if (on) { this.resize(); this.dirty = true; }
  };

  Board.prototype.resize = function () {
    var r = this.canvas.getBoundingClientRect();
    if (r.width < 2 || r.height < 2) return;
    var dpr = Math.min(window.devicePixelRatio || 1, 2);
    this.w = r.width;
    this.h = r.height;
    this.canvas.width = Math.round(r.width * dpr);
    this.canvas.height = Math.round(r.height * dpr);
    this.dpr = dpr;
    if (!this.userMoved) this.fit();
    else this.clampView();
    this.dirty = true;
  };

  // After the view's size changed (a bar shown, the keyboard): the map fills it where it is bigger, else is centered.
  Board.prototype.clampView = function () {
    if (!this.snap || this.w < 2) return;
    var g = this.grid(), mw = g.mapW * this.cam.z, mh = g.mapH * this.cam.z;
    this.cam.x = mw > this.w ? Math.min(0, Math.max(this.w - mw, this.cam.x)) : (this.w - mw) / 2;
    this.cam.y = mh > this.h ? Math.min(0, Math.max(this.h - mh, this.cam.y)) : (this.h - mh) / 2;
  };

  Board.prototype.naturalW = function () {
    if (!this.map) return 0;
    return this.map.videoWidth || this.map.naturalWidth || 0;
  };
  Board.prototype.naturalH = function () {
    if (!this.map) return 0;
    return this.map.videoHeight || this.map.naturalHeight || 0;
  };

  // A video map's size comes from its metadata; until then grid() guesses.
  Board.prototype.sizeKnown = function () {
    var s = this.snap || {};
    return (s.map_width_px > 0 && s.map_height_px > 0) || this.mapLoaded || this.mapFailed || !this.mapId;
  };

  // The grid in map pixels: a calibrated grid (grid_cell_px / grid_origin_px) or width / columns from the corner.
  Board.prototype.grid = function () {
    var s = this.snap || {};
    var mapW = s.map_width_px || this.naturalW() || 800;
    var mapH = s.map_height_px || this.naturalH() || 600;
    var gw = s.map_width_sq || 20;
    var gh = s.map_height_sq || 20;
    var cell = mapW / gw, ox = 0, oy = 0;
    if (s.grid_cell_px > 0) {
      cell = s.grid_cell_px;
      if (s.grid_origin_px && s.grid_origin_px.length === 2) { ox = s.grid_origin_px[0] || 0; oy = s.grid_origin_px[1] || 0; }
    }
    return { mapW: mapW, mapH: mapH, gw: gw, gh: gh, cell: cell, ox: ox, oy: oy };
  };

  Board.prototype.fit = function () {
    if (!this.snap || this.w < 2) return;
    var g = this.grid();
    var pad = 12;
    var right = this.opts.insetRight ? this.opts.insetRight() : 0;
    var w = this.w - right;
    var z = Math.min((w - pad * 2) / g.mapW, (this.h - pad * 2) / g.mapH);
    if (!(z > 0)) return;
    this.cam.z = Math.min(z, 3);
    this.cam.x = (w - g.mapW * this.cam.z) / 2;
    this.cam.y = (this.h - g.mapH * this.cam.z) / 2;
    this.userMoved = false;
    this.recenter = null;
    this.dirty = true;
  };

  // Centers the view on a creature (the player's own by default) at a comfortable zoom.
  Board.prototype.centerOn = function (id) {
    var c = this.find(id);
    var pos = c ? c.position : (this.self && this.self.id === id ? this.self.position : null);
    if (!pos) return false;
    var g = this.grid();
    var fp = c ? footprint(c) : (this.self.footprint || 1);
    // About 46 CSS px per square: big enough for a finger, several squares around the token in view.
    var z = Math.max(0.05, Math.min(4, 46 / g.cell));
    var cx = g.ox + (pos[0] + fp / 2) * g.cell, cy = g.oy + (pos[1] + fp / 2) * g.cell;
    var mw = g.mapW * z, mh = g.mapH * z;
    this.cam.z = z;
    // Centered on the token, but the map keeps filling the screen where it is big enough to.
    this.cam.x = mw > this.w ? Math.min(0, Math.max(this.w - mw, this.w / 2 - cx * z)) : (this.w - mw) / 2;
    this.cam.y = mh > this.h ? Math.min(0, Math.max(this.h - mh, this.h / 2 - cy * z)) : (this.h - mh) / 2;
    this.userMoved = true;
    this.recenter = this.sizeKnown() ? null : id;
    this.dirty = true;
    return true;
  };

  // The finger or the wheel moved the view: no automatic fit or re-centering any more.
  Board.prototype.userView = function () {
    this.userMoved = true;
    this.recenter = null;
    this.dirty = true;
  };

  Board.prototype.find = function (id) {
    var list = (this.snap && this.snap.creatures) || [];
    for (var i = 0; i < list.length; i++) if (list[i].id === id) return list[i];
    return null;
  };

  function footprint(c) { return Math.max(1, Math.round(c.footprint || 1)); }

  Board.prototype.posOf = function (c) {
    if (this.drag && this.drag.c.id === c.id && this.drag.moved) return [this.drag.gx, this.drag.gy];
    var p = this.pending[c.id];
    return p ? p.cell : c.position;
  };

  Board.prototype.toMap = function (sx, sy) {
    return { x: (sx - this.cam.x) / this.cam.z, y: (sy - this.cam.y) / this.cam.z };
  };

  Board.prototype.hit = function (sx, sy) {
    if (!this.snap) return null;
    var mp = this.toMap(sx, sy), g = this.grid(), list = this.snap.creatures || [];
    var best = null, bestOwn = false;
    for (var i = list.length - 1; i >= 0; i--) {
      var c = list[i], pos = this.posOf(c), fp = footprint(c);
      var cx = g.ox + (pos[0] + fp / 2) * g.cell, cy = g.oy + (pos[1] + fp / 2) * g.cell;
      var r = Math.max(g.cell * 0.45 * fp, 22 / this.cam.z);
      var dx = mp.x - cx, dy = mp.y - cy;
      if (dx * dx + dy * dy <= r * r) {
        var mine = !!this.own[c.id];
        if (!best || (mine && !bestOwn)) { best = c; bestOwn = mine; }
      }
    }
    return best;
  };

  Board.prototype.local = function (e) {
    var r = this.canvas.getBoundingClientRect();
    return { x: e.clientX - r.left, y: e.clientY - r.top };
  };

  Board.prototype.onDown = function (e) {
    if (this.opts.interactive === false) return;
    var p = this.local(e);
    this.pointers[e.pointerId] = p;
    try { this.canvas.setPointerCapture(e.pointerId); } catch (err) { /* older browsers */ }
    var ids = Object.keys(this.pointers);
    this.cancelPress();
    if (ids.length === 1 && this.opts.onLongPress) {
      var self = this;
      this.longPressed = false;
      this.pressTimer = setTimeout(function () { self.longPress(p); }, LONG_PRESS_MS);
    }
    if (ids.length === 2) {
      this.drag = null;
      this.pan = null;
      this.aiming = null;
      var a = this.pointers[ids[0]], b = this.pointers[ids[1]];
      this.pinch = { d: Math.max(10, Math.hypot(b.x - a.x, b.y - a.y)), z: this.cam.z, mx: (a.x + b.x) / 2, my: (a.y + b.y) / 2,
        cx: this.cam.x, cy: this.cam.y };
      this.dirty = true;
      return;
    }
    if (ids.length > 2) return;
    if (this.aim && (this.aim.moves || this.aim.turns)) {
      this.cancelPress();
      var m0 = this.toMap(p.x, p.y);
      this.aiming = { x0: p.x, y0: p.y, mx: m0.x, my: m0.y, c0: this.aim.center.slice(), moved: false };
      return;
    }
    var c = this.hit(p.x, p.y);
    if (c && this.own[c.id] && !this.target && (!this.opts.canDrag || this.opts.canDrag(c))) {
      this.drag = { c: c, x0: p.x, y0: p.y, moved: false, gx: c.position[0], gy: c.position[1] };
    } else {
      this.pan = { x0: p.x, y0: p.y, cx: this.cam.x, cy: this.cam.y, moved: false, tapped: c };
    }
  };

  // A finger held still on the map: the cell under it (a ping); the release is then no tap.
  Board.prototype.longPress = function (p) {
    this.pressTimer = null;
    if (this.aim || this.target) return;
    var still = (this.pan && !this.pan.moved) || (this.drag && !this.drag.moved);
    if (!still || Object.keys(this.pointers).length !== 1) return;
    this.longPressed = true;
    var g = this.grid(), mp = this.toMap(p.x, p.y);
    var cell = [Math.floor((mp.x - g.ox) / g.cell), Math.floor((mp.y - g.oy) / g.cell)];
    if (cell[0] < 0 || cell[1] < 0 || cell[0] >= g.gw || cell[1] >= g.gh) return;
    this.opts.onLongPress(cell);
  };

  Board.prototype.cancelPress = function () {
    if (this.pressTimer) { clearTimeout(this.pressTimer); this.pressTimer = null; }
  };

  // A ripple on [cell] for a few seconds (the player's own in gold).
  Board.prototype.ping = function (cell, name, mine) {
    if (!cell || cell.length !== 2) return;
    this.pings.push({ cell: cell, name: String(name || ""), mine: !!mine, at: Date.now() });
    this.dirty = true;
  };

  Board.prototype.onMove = function (e) {
    if (!(e.pointerId in this.pointers)) return;
    var p = this.local(e);
    this.pointers[e.pointerId] = p;
    if (this.pinch) {
      var ids = Object.keys(this.pointers);
      if (ids.length < 2) return;
      var a = this.pointers[ids[0]], b = this.pointers[ids[1]];
      var z = Math.max(0.05, Math.min(this.pinch.z * Math.hypot(b.x - a.x, b.y - a.y) / this.pinch.d, 8));
      var mx = (a.x + b.x) / 2, my = (a.y + b.y) / 2;
      var wx = (this.pinch.mx - this.pinch.cx) / this.pinch.z, wy = (this.pinch.my - this.pinch.cy) / this.pinch.z;
      this.cam.z = z;
      this.cam.x = mx - wx * z;
      this.cam.y = my - wy * z;
      this.userView();
      return;
    }
    if (this.aiming) {
      var am = this.aiming;
      if (!am.moved && Math.hypot(p.x - am.x0, p.y - am.y0) < DRAG_SLOP) return;
      am.moved = true;
      this.aimAt(this.toMap(p.x, p.y), am);
      return;
    }
    if (this.drag) {
      var d = this.drag;
      if (!d.moved && Math.hypot(p.x - d.x0, p.y - d.y0) < DRAG_SLOP) return;
      d.moved = true;
      this.cancelPress();
      var g = this.grid(), mp = this.toMap(p.x, p.y), fp = footprint(d.c);
      d.gx = (mp.x - g.ox) / g.cell - fp / 2;
      d.gy = (mp.y - g.oy) / g.cell - fp / 2;
      this.dirty = true;
      return;
    }
    if (this.pan) {
      var pn = this.pan;
      if (!pn.moved && Math.hypot(p.x - pn.x0, p.y - pn.y0) < DRAG_SLOP) return;
      pn.moved = true;
      this.cancelPress();
      this.cam.x = pn.cx + (p.x - pn.x0);
      this.cam.y = pn.cy + (p.y - pn.y0);
      this.userView();
    }
  };

  Board.prototype.onUp = function (e, cancelled) {
    if (!(e.pointerId in this.pointers)) return;
    delete this.pointers[e.pointerId];
    this.cancelPress();
    if (this.longPressed) cancelled = true;
    if (this.pinch) {
      if (Object.keys(this.pointers).length < 2) this.pinch = null;
      return;
    }
    if (this.aiming) {
      var am = this.aiming;
      this.aiming = null;
      // A tap puts the area (or its direction) where the finger was.
      if (!am.moved && !cancelled) {
        var lp = this.local(e);
        this.aimAt(this.toMap(lp.x, lp.y), null);
      }
      return;
    }
    if (this.drag) {
      var d = this.drag;
      this.drag = null;
      if (d.moved && !cancelled) {
        var cell = [Math.round(d.gx), Math.round(d.gy)];
        if (this.coversHidden(cell, footprint(d.c))) {
          if (this.opts.onHiddenDrop) this.opts.onHiddenDrop(d.c.id, cell);
        } else if (cell[0] !== d.c.position[0] || cell[1] !== d.c.position[1]) {
          this.pending[d.c.id] = { cell: cell, at: Date.now(), acked: false };
          if (this.opts.onDrop) this.opts.onDrop(d.c.id, cell);
        }
      } else if (!d.moved && !cancelled && this.opts.onTap) {
        this.opts.onTap(d.c);
      }
      this.dirty = true;
      return;
    }
    if (this.pan) {
      var pn = this.pan;
      this.pan = null;
      if (!pn.moved && !cancelled && this.opts.onTap) this.opts.onTap(pn.tapped || null);
    }
  };

  Board.prototype.onWheel = function (e) {
    if (this.opts.interactive === false) return;
    e.preventDefault();
    var p = this.local(e);
    var f = e.deltaY < 0 ? 1.12 : 1 / 1.12;
    var z = Math.max(0.05, Math.min(this.cam.z * f, 8));
    this.cam.x = p.x - (p.x - this.cam.x) * (z / this.cam.z);
    this.cam.y = p.y - (p.y - this.cam.y) * (z / this.cam.z);
    this.cam.z = z;
    this.userView();
  };

  Board.prototype.loadMap = function () {
    var old = this.map;
    if (old && old.tagName === "VIDEO") { try { old.pause(); } catch (err) { /* already gone */ } old.removeAttribute("src"); }
    if (old && old.parentNode) old.parentNode.removeChild(old);
    this.map = null;
    this.mapLoaded = false;
    this.mapFailed = false;
    this.mapDom = false;
    if (!this.mapId) { this.dirty = true; return; }
    var self = this, url = "/map?" + encodeURIComponent(this.mapId);
    var el;
    var settle = function (ok) {
      if (self.map !== el) return;   // an older map answered after the DM opened another one
      if (ok) self.mapLoaded = true; else self.mapFailed = true;
      if (self.recenter) self.centerOn(self.recenter);
      else if (!self.userMoved) self.fit();
      self.dirty = true;
      if (self.opts.onMapReady) self.opts.onMapReady();
    };
    var done = function () { settle(true); };
    var failed = function () { settle(false); };
    if (this.snap.is_video_map) {
      el = document.createElement("video");
      el.muted = true; el.loop = true; el.autoplay = true; el.playsInline = true;
      el.setAttribute("playsinline", "");
      el.style.display = "none";
      el.addEventListener("loadedmetadata", done);
      el.addEventListener("error", failed);
      document.body.appendChild(el);
      el.src = url;
      var pr = el.play();
      if (pr && pr.catch) pr.catch(function () { /* autoplay blocked: the poster frame still draws */ });
    } else if (this.snap.is_animated_map) {
      // A canvas only draws a GIF's first frame; a DOM image behind the canvas keeps animating.
      el = document.createElement("img");
      el.id = "map-anim";
      el.onload = function () { if (self.map === el) self.mapDom = true; done(); };
      el.onerror = failed;
      el.src = url;
      this.canvas.parentNode.insertBefore(el, this.canvas);
    } else {
      el = new Image();
      el.onload = done;
      el.onerror = failed;
      el.src = url;
    }
    this.map = el;
  };

  Board.prototype.image = function (c) {
    if (!c.token_url) return null;
    var img = this.images[c.id];
    if (img && img._src === c.token_url) return img.complete && img.naturalWidth ? img : null;
    var self = this;
    img = new Image();
    img._src = c.token_url;
    img.onload = function () { self.dirty = true; };
    img.src = c.token_url;
    this.images[c.id] = img;
    return null;
  };

  // How often the board redraws by itself (ms), 0 when nothing moves.
  Board.prototype.animating = function () {
    var s = this.snap;
    if (this.pings.length) return EFFECT_MS;
    if (!s) return 0;
    if (this.aim) return PULSE_MS;
    if (s.is_video_map && this.mapLoaded) return VIDEO_MS;
    if ((s.effects || []).some(function (e) { return !!e.animation; })) return EFFECT_MS;
    if (s.combat_started && s.active_creature_id) return PULSE_MS;
    return 0;
  };

  Board.prototype.frame = function () {
    if (!this.visible) return;
    if (this.mapDom && this.map) this.placeDomMap();
    var now = performance.now(), every = this.animating();
    if (this.dirty || (every > 0 && now - this.lastRender >= every)) {
      this.dirty = false;
      this.lastRender = now;
      this.render();
    }
  };

  Board.prototype.placeDomMap = function () {
    var g = this.grid();
    this.map.style.width = g.mapW + "px";
    this.map.style.height = g.mapH + "px";
    this.map.style.transform = "translate(" + this.cam.x + "px," + this.cam.y + "px) scale(" + this.cam.z + ")";
  };

  Board.prototype.render = function () {
    var ctx = this.ctx, dpr = this.dpr || 1;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, this.w, this.h);
    if (!this.mapDom) {
      ctx.fillStyle = "#14141f";
      ctx.fillRect(0, 0, this.w, this.h);
    }
    if (!this.snap) return;
    var g = this.grid(), t = Date.now() / 1000;
    ctx.save();
    ctx.translate(this.cam.x, this.cam.y);
    ctx.scale(this.cam.z, this.cam.z);
    if (this.mapLoaded && this.map && !this.mapDom) {
      ctx.drawImage(this.map, 0, 0, g.mapW, g.mapH);
    } else if (!this.mapDom) {
      ctx.fillStyle = "#23233a";
      ctx.fillRect(0, 0, g.mapW, g.mapH);
    }
    this.drawHidden(g);
    this.drawGrid(g);
    this.drawEffects(g, t);
    this.drawTokens(g, t);
    if (this.drawAim) this.drawAim(g);
    if (this.drawTarget) this.drawTarget(g);
    this.drawPings(g);
    ctx.restore();
  };

  // Unrevealed cells as solid black over the map, one path; each run reaches ~1 screen px past its cell so no seam shows.
  Board.prototype.drawHidden = function (g) {
    var runs = this.hiddenRuns;
    if (!runs.length) return;
    var ctx = this.ctx, pad = 1 / this.cam.z;
    ctx.save();
    ctx.beginPath();
    ctx.rect(0, 0, g.mapW, g.mapH);
    ctx.clip();
    ctx.beginPath();
    for (var i = 0; i < runs.length; i++) {
      var r = runs[i];
      ctx.rect(g.ox + r[0] * g.cell - pad, g.oy + r[2] * g.cell - pad, (r[1] - r[0] + 1) * g.cell + pad * 2, g.cell + pad * 2);
    }
    ctx.fillStyle = "#000";
    ctx.fill();
    ctx.restore();
  };

  Board.prototype.drawGrid = function (g) {
    var ctx = this.ctx;
    ctx.strokeStyle = "rgba(255,255,255,0.13)";
    ctx.lineWidth = 1 / this.cam.z;
    ctx.beginPath();
    var x0 = Math.max(0, g.ox), x1 = Math.min(g.mapW, g.ox + g.gw * g.cell);
    var y0 = Math.max(0, g.oy), y1 = Math.min(g.mapH, g.oy + g.gh * g.cell);
    for (var x = 0; x <= g.gw; x++) {
      var lx = g.ox + x * g.cell;
      if (lx < -0.5 || lx > g.mapW + 0.5) continue;
      ctx.moveTo(lx, y0); ctx.lineTo(lx, y1);
    }
    for (var y = 0; y <= g.gh; y++) {
      var ly = g.oy + y * g.cell;
      if (ly < -0.5 || ly > g.mapH + 0.5) continue;
      ctx.moveTo(x0, ly); ctx.lineTo(x1, ly);
    }
    ctx.stroke();
  };

  Board.prototype.drawEffects = function (g, t) {
    var ctx = this.ctx, list = this.snap.effects || [];
    for (var i = 0; i < list.length; i++) {
      var e = list[i];
      var cx = g.ox + (e.position[0] + 0.5) * g.cell, cy = g.oy + (e.position[1] + 0.5) * g.cell;
      var r = e.radius * g.cell, a = e.opacity || 0.35;
      if (e.animation === "pulse") a *= 0.7 + 0.3 * Math.sin(t * 2.5);
      else if (e.animation === "flicker") a *= 0.65 + 0.35 * Math.sin(t * 8 + i * 3.7);
      ctx.save();
      ctx.globalAlpha = a;
      ctx.fillStyle = e.color;
      ctx.strokeStyle = e.color;
      ctx.lineWidth = 2 / this.cam.z;
      ctx.beginPath();
      if (e.shape === "cube") {
        ctx.rect(cx - r / 2, cy - r / 2, r, r);
      } else if (e.shape === "cone") {
        var ang = (e.rotation || 0) * Math.PI / 180, spread = Math.atan(0.5) * 2;
        ctx.moveTo(cx, cy);
        ctx.arc(cx, cy, r, ang - spread / 2, ang + spread / 2);
        ctx.closePath();
      } else if (e.shape === "line") {
        var la = (e.rotation || 0) * Math.PI / 180, w = (e.width || 1) * g.cell;
        ctx.translate(cx, cy);
        ctx.rotate(la);
        ctx.rect(0, -w / 2, r, w);
      } else {
        ctx.arc(cx, cy, r, 0, Math.PI * 2);
      }
      ctx.fill();
      ctx.globalAlpha = Math.min(1, a + 0.35);
      ctx.stroke();
      ctx.restore();
      if (e.name) {
        ctx.save();
        ctx.font = "600 " + Math.max(10, g.cell * 0.22) + "px system-ui, sans-serif";
        ctx.textAlign = "center";
        ctx.fillStyle = "#fff";
        ctx.shadowColor = "rgba(0,0,0,0.9)";
        ctx.shadowBlur = 3;
        ctx.fillText(String(e.name), cx, cy - Math.min(r, g.cell * 2) - 4);
        ctx.restore();
      }
    }
  };

  Board.prototype.drawTokens = function (g, t) {
    var ctx = this.ctx, s = this.snap, list = (s.creatures || []).slice();
    if (this.self && this.self.hidden && this.self.position && !this.find(this.self.id)) {
      list.push({ id: this.self.id, name: this.self.name || "", position: this.self.position, footprint: this.self.footprint,
        is_player: true, conditions: [], token_url: "", ghost: true });
    }
    var dragId = this.drag && this.drag.moved ? this.drag.c.id : null;
    list.sort(function (a, b) { return (a.id === dragId) - (b.id === dragId); });
    for (var i = 0; i < list.length; i++) {
      var c = list[i], fp = footprint(c), pos = this.posOf(c);
      var cx = g.ox + (pos[0] + fp / 2) * g.cell, cy = g.oy + (pos[1] + fp / 2) * g.cell;
      var rad = g.cell * 0.42 * (c.token_scale > 0 ? c.token_scale : fp);
      var active = s.active_creature_id && c.id === s.active_creature_id;
      var mine = !!this.own[c.id];
      var dead = (c.conditions || []).indexOf("Dead") >= 0;
      ctx.save();
      if (c.ghost) ctx.globalAlpha = 0.5;
      if (active) {
        ctx.beginPath();
        ctx.arc(cx, cy, rad + 5 / this.cam.z + 2, 0, Math.PI * 2);
        ctx.lineWidth = 3 / this.cam.z + 1;
        ctx.strokeStyle = "#4ade80";
        ctx.globalAlpha = 0.55 + 0.45 * Math.sin(t * 4);
        ctx.stroke();
        ctx.globalAlpha = c.ghost ? 0.5 : 1;
      }
      if (mine) {
        ctx.beginPath();
        ctx.arc(cx, cy, rad + 2 / this.cam.z, 0, Math.PI * 2);
        ctx.lineWidth = 2.5 / this.cam.z;
        ctx.strokeStyle = "#fbbf24";
        ctx.stroke();
      } else if (c.summoned_by) {
        ctx.beginPath();
        ctx.arc(cx, cy, rad + 2 / this.cam.z, 0, Math.PI * 2);
        ctx.lineWidth = 2 / this.cam.z;
        ctx.strokeStyle = c.summon_color || "#d2b48c";
        ctx.stroke();
      }
      var img = this.image(c);
      if (dead) ctx.filter = "grayscale(1) brightness(0.6)";
      if (img) {
        ctx.drawImage(img, cx - rad, cy - rad, rad * 2, rad * 2);
      } else {
        ctx.beginPath();
        ctx.arc(cx, cy, rad * 0.8, 0, Math.PI * 2);
        ctx.fillStyle = c.is_player || c.ally ? "#2b4a7a" : "#6b2b2b";
        ctx.fill();
        ctx.fillStyle = "#fff";
        ctx.font = "bold " + Math.max(10, rad * 0.8) + "px system-ui, sans-serif";
        ctx.textAlign = "center";
        ctx.textBaseline = "middle";
        ctx.fillText(String(c.name || "?").charAt(0).toUpperCase(), cx, cy);
        ctx.textBaseline = "alphabetic";
      }
      ctx.filter = "none";
      if (dead) {
        ctx.strokeStyle = "rgba(248,113,113,0.9)";
        ctx.lineWidth = Math.max(2, rad * 0.12);
        ctx.beginPath();
        ctx.moveTo(cx - rad * 0.5, cy - rad * 0.5); ctx.lineTo(cx + rad * 0.5, cy + rad * 0.5);
        ctx.moveTo(cx + rad * 0.5, cy - rad * 0.5); ctx.lineTo(cx - rad * 0.5, cy + rad * 0.5);
        ctx.stroke();
      }
      this.drawBadges(c, cx, cy, rad);
      this.drawLabel(c, cx, cy, rad, active, mine, g);
      ctx.restore();
    }
  };

  Board.prototype.drawBadges = function (c, cx, cy, rad) {
    var conds = (c.conditions || []).filter(function (n) { return n !== "Dead"; });
    if (!conds.length) return;
    var ctx = this.ctx, br = Math.max(7 / this.cam.z, rad * 0.24), n = Math.min(conds.length, 4);
    for (var i = 0; i < n; i++) {
      var info = this.conditions[conds[i]] || { color: "#aaaaaa", glyph: "?" };
      var a = -Math.PI / 4 + i * (Math.PI / 5);
      var bx = cx + Math.cos(a) * rad, by = cy + Math.sin(a) * rad;
      ctx.beginPath();
      ctx.arc(bx, by, br, 0, Math.PI * 2);
      ctx.fillStyle = info.color;
      ctx.fill();
      ctx.lineWidth = 1.5 / this.cam.z;
      ctx.strokeStyle = "rgba(0,0,0,0.7)";
      ctx.stroke();
      ctx.fillStyle = "#fff";
      ctx.font = "bold " + br * 1.2 + "px system-ui, sans-serif";
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      ctx.fillText(i === 3 && conds.length > 4 ? "+" + (conds.length - 3) : String(info.glyph), bx, by + br * 0.05);
      ctx.textBaseline = "alphabetic";
    }
  };

  Board.prototype.drawLabel = function (c, cx, cy, rad, active, mine, g) {
    var ctx = this.ctx;
    var fs = Math.max(11 / this.cam.z, Math.min(g.cell * 0.24, 22 / this.cam.z));
    ctx.font = (active || mine ? "700 " : "600 ") + fs + "px system-ui, sans-serif";
    ctx.textAlign = "center";
    ctx.shadowColor = "rgba(0,0,0,0.85)";
    ctx.shadowBlur = 3;
    ctx.fillStyle = active ? "#4ade80" : (mine ? "#fbbf24" : "#ffffff");
    ctx.fillText(String(c.name || ""), cx, cy - rad - 4 / this.cam.z);
    ctx.shadowBlur = 0;
    if (c.is_player && typeof c.hp === "number" && c.hp_max > 0) {
      var bw = rad * 1.7, bh = Math.max(4 / this.cam.z, g.cell * 0.07), bx = cx - bw / 2, by = cy + rad + 2 / this.cam.z;
      var f = Math.max(0, Math.min(1, c.hp / c.hp_max));
      ctx.fillStyle = "rgba(0,0,0,0.55)";
      ctx.fillRect(bx, by, bw, bh);
      ctx.fillStyle = f < 0.25 ? "#f87171" : (f < 0.5 ? "#fbbf24" : "#4ade80");
      ctx.fillRect(bx, by, bw * f, bh);
    }
  };

  Board.prototype.drawPings = function (g) {
    var now = Date.now();
    this.pings = this.pings.filter(function (p) { return now - p.at < PING_MS; });
    var ctx = this.ctx;
    for (var i = 0; i < this.pings.length; i++) {
      var p = this.pings[i], age = (now - p.at) / PING_MS;
      var cx = g.ox + (p.cell[0] + 0.5) * g.cell, cy = g.oy + (p.cell[1] + 0.5) * g.cell;
      var color = p.mine ? "251,191,36" : "96,165,250";
      for (var k = 0; k < 3; k++) {
        var f = (age * 2 + k / 3) % 1;
        ctx.beginPath();
        ctx.arc(cx, cy, g.cell * (0.25 + 1.1 * f), 0, Math.PI * 2);
        ctx.lineWidth = Math.max(2 / this.cam.z, g.cell * 0.07);
        ctx.strokeStyle = "rgba(" + color + "," + ((1 - f) * (1 - age)).toFixed(3) + ")";
        ctx.stroke();
      }
      if (p.name) {
        ctx.save();
        ctx.font = "700 " + Math.max(11 / this.cam.z, g.cell * 0.3) + "px system-ui, sans-serif";
        ctx.textAlign = "center";
        ctx.shadowColor = "rgba(0,0,0,0.9)";
        ctx.shadowBlur = 3;
        ctx.fillStyle = "rgba(255,255,255," + (1 - age).toFixed(3) + ")";
        ctx.fillText(p.name, cx, cy - g.cell * 0.8);
        ctx.restore();
      }
    }
  };

  window.Board = Board;
})();
