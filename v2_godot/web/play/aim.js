"use strict";
// Aiming a spell's area on the board (spells.js): the template follows a finger or turns around the caster in 15° steps,
// the creatures inside are ringed (the party's side — characters, their summons, allies — in blue), and the player's own
// areas waiting for the DM are drawn dashed (D28: nobody else sees them). The 5e template rules and the snapping are the
// table's (MapEffect).
(function () {
  var Board = window.Board;
  if (!Board) return;

  function footprint(c) { return Math.max(1, Math.round(c.footprint || 1)); }

  // A player character, a summon or an ally: never one of the foes.
  Board.friendly = function (c) { return !!(c && (c.is_player || c.summoned_by || c.ally)); };

  // The point (in cells) in the middle of the view.
  Board.prototype.viewCenter = function () {
    var g = this.grid(), mp = this.toMap(this.w / 2, this.h / 2);
    return [(mp.x - g.ox) / g.cell, (mp.y - g.oy) / g.cell];
  };

  // Brings the point [p] (cells) to the middle of the view, zoomed in at least as far as centerOn() does.
  Board.prototype.centerOnCell = function (p) {
    if (!p || p.length !== 2) return;
    var g = this.grid();
    var z = Math.max(this.cam.z, Math.max(0.05, Math.min(4, 46 / g.cell)));
    this.cam.z = z;
    this.cam.x = this.w / 2 - (g.ox + p[0] * g.cell) * z;
    this.cam.y = this.h / 2 - (g.oy + p[1] * g.cell) * z;
    this.clampView();
    this.userView();
  };

  // Aiming: [a] (see this.aim) follows the finger — moved by the finger's way ([am] the gesture) or put under a tap —,
  // or turns around its origin (a cone or line from the caster) in 15° steps.
  Board.prototype.setAim = function (a, onChange) {
    this.aim = a || null;
    this.onAim = onChange || null;
    this.aiming = null;
    this.dirty = true;
  };

  Board.prototype.aimAt = function (mp, am) {
    var a = this.aim;
    if (!a) return;
    var g = this.grid();
    var x = (mp.x - g.ox) / g.cell, y = (mp.y - g.oy) / g.cell;
    if (a.turns) {
      var dx = x - a.origin[0], dy = y - a.origin[1];
      if (Math.hypot(dx, dy) < 0.05) return;
      var deg = Math.round(Math.atan2(dy, dx) * 180 / Math.PI / 15) * 15;
      a.rotation = ((deg % 360) + 360) % 360;
    } else if (a.moves) {
      if (am) { x = am.c0[0] + (mp.x - am.mx) / g.cell; y = am.c0[1] + (mp.y - am.my) / g.cell; }
      x = Math.max(0, Math.min(g.gw, x));
      y = Math.max(0, Math.min(g.gh, y));
      a.center = Board.snap(a.shape, a.radius, x, y);
    }
    this.dirty = true;
    if (this.onAim) this.onAim(a);
  };

  Board.prototype.setGhosts = function (list) {
    this.ghosts = list || [];
    this.dirty = true;
  };

  // The creatures with a square inside [a] (an emanation leaves out the one it surrounds).
  Board.prototype.inside = function (a) {
    var out = [], list = (this.snap && this.snap.creatures) || [];
    for (var i = 0; i < list.length; i++) {
      var c = list[i], n = footprint(c), pos = this.posOf(c), hit = false;
      if (a.shape === "emanation" && a.anchor === c.id) continue;
      for (var gx = 0; gx < n && !hit; gx++) {
        for (var gy = 0; gy < n && !hit; gy++) hit = Board.contains(a, pos[0] + gx + 0.5, pos[1] + gy + 0.5);
      }
      if (hit) out.push(c);
    }
    return out;
  };

  // The 5e template rule (MapEffect.contains_point): a point in cells is inside [a].
  Board.contains = function (a, px, py) {
    var dx = px - a.center[0], dy = py - a.center[1], r = a.radius, eps = 1e-4;
    var ang = (a.rotation || 0) * Math.PI / 180, ux = Math.cos(ang), uy = Math.sin(ang);
    var along = dx * ux + dy * uy, across = ux * dy - uy * dx;
    switch (a.shape) {
      case "cube":
        var h = r / 2;
        return dx >= -h - eps && dx < h - eps && dy >= -h - eps && dy < h - eps;
      case "cone":
        return along > eps && along <= r + eps && Math.abs(across) <= along * 0.5 + eps;
      case "line":
        var hw = Math.max(1, a.width || 1) / 2;
        return along > eps && along <= r + eps && across > -hw + eps && across <= hw + eps;
      case "emanation":
        var hs = Math.max(1, a.footprint || 1) / 2;
        return Math.hypot(Math.max(Math.abs(dx) - hs, 0), Math.max(Math.abs(dy) - hs, 0)) <= r + eps;
    }
    return Math.hypot(dx, dy) <= r + eps;
  };

  // MapEffect.snapped_center: odd cubes on cell centres, the rest on grid intersections.
  Board.snap = function (shape, r, x, y) {
    if (shape === "cube" && r % 2 === 1) return [Math.round(x - 0.5) + 0.5, Math.round(y - 0.5) + 0.5];
    if (shape === "emanation") return [x, y];
    return [Math.round(x), Math.round(y)];
  };

  // The outline of [a] in map pixels (EffectShapes.outline_of: a cone's far end is flat, as wide as it is long).
  Board.prototype.outline = function (a, g) {
    var cx = g.ox + a.center[0] * g.cell, cy = g.oy + a.center[1] * g.cell, r = a.radius * g.cell, pts = [];
    var ang = (a.rotation || 0) * Math.PI / 180, ux = Math.cos(ang), uy = Math.sin(ang), px = -uy, py = ux;
    if (a.shape === "cube") {
      pts = [[cx - r / 2, cy - r / 2], [cx + r / 2, cy - r / 2], [cx + r / 2, cy + r / 2], [cx - r / 2, cy + r / 2]];
    } else if (a.shape === "cone") {
      pts = [[cx, cy], [cx + ux * r + px * r / 2, cy + uy * r + py * r / 2], [cx + ux * r - px * r / 2, cy + uy * r - py * r / 2]];
    } else if (a.shape === "line") {
      var w = Math.max(1, a.width || 1) * g.cell / 2;
      pts = [[cx + px * w, cy + py * w], [cx + ux * r + px * w, cy + uy * r + py * w], [cx + ux * r - px * w, cy + uy * r - py * w],
        [cx - px * w, cy - py * w]];
    } else if (a.shape === "emanation") {
      var hs = Math.max(1, a.footprint || 1) * g.cell / 2;
      for (var k = 0; k < 4; k++) {
        var sx = k === 0 || k === 3 ? hs : -hs, sy = k === 0 || k === 1 ? hs : -hs;
        for (var i = 0; i <= 8; i++) {
          var t = (k + i / 8) * Math.PI / 2;
          pts.push([cx + sx + Math.cos(t) * r, cy + sy + Math.sin(t) * r]);
        }
      }
    } else {
      for (var j = 0; j < 48; j++) pts.push([cx + Math.cos(j / 48 * Math.PI * 2) * r, cy + Math.sin(j / 48 * Math.PI * 2) * r]);
    }
    return pts;
  };

  Board.prototype.drawArea = function (a, g, dashed, label) {
    var ctx = this.ctx, pts = this.outline(a, g);
    ctx.save();
    ctx.beginPath();
    pts.forEach(function (p, i) { if (i === 0) ctx.moveTo(p[0], p[1]); else ctx.lineTo(p[0], p[1]); });
    ctx.closePath();
    ctx.globalAlpha = dashed ? 0.16 : 0.32;
    ctx.fillStyle = a.color || "#ff4500";
    ctx.fill();
    ctx.globalAlpha = 1;
    ctx.lineWidth = (dashed ? 2 : 3) / this.cam.z;
    ctx.strokeStyle = a.bad ? "#f87171" : (dashed ? (a.color || "#ffffff") : "#ffffff");
    if (dashed) ctx.setLineDash([8 / this.cam.z, 6 / this.cam.z]);
    ctx.stroke();
    ctx.setLineDash([]);
    if (label) {
      var top = Math.min.apply(null, pts.map(function (p) { return p[1]; }));
      var mid = pts.reduce(function (s, p) { return s + p[0]; }, 0) / pts.length;
      var fs = Math.max(11 / this.cam.z, g.cell * 0.26), pad = 4 / this.cam.z, y = top - 6 / this.cam.z;
      ctx.font = "700 " + fs + "px system-ui, sans-serif";
      ctx.textAlign = "center";
      // A backing keeps the label readable over the names of the tokens under it.
      var w = ctx.measureText(label).width + 2 * pad;
      ctx.fillStyle = "rgba(15,15,25,0.82)";
      ctx.fillRect(mid - w / 2, y - fs - pad / 2, w, fs + 1.5 * pad);
      ctx.fillStyle = "#ffffff";
      ctx.fillText(label, mid, y);
    }
    ctx.restore();
  };

  Board.prototype.drawAim = function (g) {
    var self = this;
    this.ghosts.forEach(function (gh) { self.drawArea(gh.area, g, true, gh.label); });
    var a = this.aim;
    if (!a) return;
    var ctx = this.ctx;
    this.inside(a).forEach(function (c) {
      var n = footprint(c), pos = self.posOf(c);
      ctx.save();
      ctx.beginPath();
      ctx.arc(g.ox + (pos[0] + n / 2) * g.cell, g.oy + (pos[1] + n / 2) * g.cell, g.cell * 0.5 * n, 0, Math.PI * 2);
      ctx.lineWidth = 3 / self.cam.z;
      ctx.strokeStyle = Board.friendly(c) ? "#60a5fa" : "#fde047";
      ctx.stroke();
      ctx.restore();
    });
    this.drawArea(a, g, false, a.label || "");
  };
})();
