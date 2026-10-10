class_name WallSuggester
extends RefCounted
## Proposes wall cells from a battlemap image for the DM to review (thread-safe statics: Image in, plain data out).
# Dungeons: void boundaries (score 1.0) and thick ink strokes (< 1); outdoor maps add wall lines and rocks / houses.

const DEFAULTS := {
	"threshold": 0.5,       # stroke score that seeds a wall run (void evidence always scores 1.0)
	"low_ratio": 0.6,       # runs grow into 4-neighbours scoring >= threshold * low_ratio
	"min_run": 3,           # smaller stroke runs are dropped
	"drop_blobs": true,     # stroke runs that fit in 2x2 cells are furniture
	"fill_void": false,     # also mark every interior void cell
	"dark_abs": 0.32,       # ink: every channel below this (0..1) ...
	"dark_ratio": 0.55,     # ... and luma below dark_ratio * the local background luma
	"green_reject": true,   # dark but clearly green pixels are foliage, not ink
	"thick_sat": 0.30,      # thick-ink fraction of a cell that saturates the stroke score
	"target_cell": 40.0,    # analysis resolution: about this many pixels per cell (never upscaled)
	"max_pixels": 500000,
	"void_l": 0.38,         # void seed blocks: mean luma below this (0..1) ...
	"void_v": 0.45,         # ... and max channel below this (deep water is brighter)
	"void_sat": 0.40,       # void fills are desaturated (black, grey, navy); a flat blue floor is not void
	"void_tol": 30,         # |dR|+|dG|+|dB| to the void colour for a pixel to count as void
	"void_tight": 16,       # tight distance for the uniformity test
	"void_uniform": 0.5,    # interior void pixels near the void colour (rejects wild gradients)
	"void_seedy": 0.55,     # interior void blocks that must be flat seeds (painted floors fail)
	"void_pocket": 0.015,   # enclosed void pockets up to this fraction of the image count; bigger flat
	                        # interior fills (rugs, pools) do not; the void itself must touch the border
	"void_cell": 0.85,      # void fraction of a cell from which it is void (not a wall)
	"void_edge": 0.12,      # void fraction from which a cell contains the boundary (a wall)
	"map_type": "auto",     # "dungeon", "outdoor", or "auto": outdoor when no void is found on a green map
	"outdoor_green": 0.1,   # share of grass/foliage pixels from which "auto" looks for outdoor walls ...
	"blob_green": 0.2,      # ... and for rocks and houses
	"outdoor_cell": 16.0,   # outdoor analysis resolution, px per cell (never upscaled)
	"outdoor_pixels": 600000,
}
const MAP_TYPES: PackedStringArray = ["auto", "dungeon", "outdoor"]
const BLOCK := 8                 # px lattice of the void seed blocks (grid independent)
const BLOCK_PX := BLOCK * BLOCK
const FLAT_MIN := 60             # of 64 block pixels within +-2 luma of the block mean
const CANDIDATES := 2            # void colour clusters tried, largest first
const FRAME_BLOCKS := 2          # a void region within this many blocks of the image edge touches it
const CERTAIN := 0.999           # void-derived cells score 1.0; stroke scores stay below


## Returns {cells: Array[Vector2i], scores: PackedFloat32Array (row-major, cols*rows), threshold, notes, ms}.
static func suggest(img: Image, cell_px: float, offset_px: Vector2, cols: int, rows: int, params := {}) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var p := DEFAULTS.duplicate()
	p.merge(params, true)
	var threshold := float(p["threshold"])
	var n := cols * rows
	var scores := PackedFloat32Array()
	scores.resize(n)
	if img == null or img.is_empty() or cols < 1 or rows < 1 or cell_px <= 0.0:
		var none: Array[Vector2i] = []
		return {"cells": none, "scores": scores, "threshold": threshold, "notes": "no image", "ms": 0.0}
	var f := _features(img, cell_px, offset_px, cols, rows, p)
	var counts: PackedInt32Array = f["count"]
	var thick: PackedInt32Array = f["thick"]
	var voidc: PackedInt32Array = f["void"]
	var cp: float = f["cell_work"]
	var full := cp * cp
	var is_void := PackedByteArray()
	is_void.resize(n)
	var is_edge := PackedByteArray()
	is_edge.resize(n)
	var thick_sat := float(p["thick_sat"])
	var void_cell := float(p["void_cell"])
	var void_edge := float(p["void_edge"])
	var fill_void: bool = p["fill_void"]
	var n_edge := 0
	var n_stroke := 0
	for i in n:
		var c := counts[i]
		if c <= 0:
			continue
		var covered := float(c) / full
		var vf := float(voidc[i]) / float(c)
		if vf >= void_cell and covered > 0.5:
			is_void[i] = 1
			scores[i] = 1.0 if fill_void else 0.0
		elif vf >= void_edge and covered > 0.3:
			is_edge[i] = 1
			scores[i] = 1.0
			n_edge += 1
		elif covered >= 0.3:
			scores[i] = minf(float(thick[i]) / float(c) / thick_sat, 0.98)
	# void cells beside plain floor (the boundary runs along a cell edge)
	for i in n:
		if is_void[i] == 0 or scores[i] >= 1.0:
			continue
		var x := i % cols
		@warning_ignore("integer_division")
		var y := i / cols
		if _plain(x - 1, y, cols, rows, is_void, is_edge) or _plain(x + 1, y, cols, rows, is_void, is_edge) \
				or _plain(x, y - 1, cols, rows, is_void, is_edge) or _plain(x, y + 1, cols, rows, is_void, is_edge):
			scores[i] = 1.0
			n_edge += 1
	var kind := str(p["map_type"])
	var outdoor := {}
	if kind == "outdoor" or (kind == "auto" and f["void_color"] == null):
		outdoor = _outdoor(img, cell_px, offset_px, cols, rows, p, kind == "outdoor")
	var lines: PackedFloat32Array = outdoor.get("lines", PackedFloat32Array())
	var blobs: PackedFloat32Array = outdoor.get("blobs", PackedFloat32Array())
	for i in n:
		if scores[i] >= CERTAIN:
			continue
		if not lines.is_empty():
			scores[i] = maxf(scores[i], lines[i])
		if not blobs.is_empty():
			scores[i] = maxf(scores[i], blobs[i])
	var cells := select(scores, cols, rows, threshold, p)
	var n_line := 0
	var n_blob := 0
	for cell in cells:
		var i := cell.y * cols + cell.x
		if scores[i] >= CERTAIN:
			continue
		if not blobs.is_empty() and blobs[i] > 0.0 and blobs[i] >= scores[i]:
			n_blob += 1
		elif not lines.is_empty() and lines[i] > 0.0 and lines[i] >= scores[i]:
			n_line += 1
		else:
			n_stroke += 1
	var used: bool = outdoor.get("used", false)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var notes: String
	if f["void_color"] != null:
		var vc: Color = f["void_color"]
		notes = "void colour (%d,%d,%d): %d boundary cells; %d stroke cells" % [vc.r8, vc.g8, vc.b8, n_edge, n_stroke]
		if used:
			notes += "; outdoor: %d wall-line cells, %d rock/house cells" % [n_line, n_blob]
	elif used:
		notes = "no flat void background found; outdoor map: %d wall-line cells, %d rock/house cells; %d stroke cells" \
			% [n_line, n_blob, n_stroke]
	else:
		notes = "no flat void background found; %d stroke cells" % n_stroke
	return {"cells": cells, "scores": scores, "threshold": threshold, "notes": "%s; %.0f ms" % [notes, ms], "ms": ms,
		"map_type": "outdoor" if used else "dungeon"}


## Outdoor evidence on its own (smaller) analysis image: {used, greenness, lines, blobs}; "auto" skips maps
## with little grass or foliage (interiors, caves, space), rocks / houses need a natural map even when forced.
static func _outdoor(img: Image, cell_px: float, offset_px: Vector2, cols: int, rows: int, p: Dictionary,
		forced: bool) -> Dictionary:
	var work := _scaled(img, cell_px, float(p["outdoor_cell"]), int(p["outdoor_pixels"]))
	var green := _greenness(work)
	var out := {"used": false, "greenness": green}
	if not forced and green < float(p["outdoor_green"]):
		return out
	var s := float(work.get_width()) / img.get_width()
	out["used"] = true
	out["lines"] = WallLineDetector.detect(work, s, cell_px, offset_px, cols, rows, p)["scores"]
	# also when forced: on interiors the outlined floors of small rooms would pass for rocks
	if green >= float(p["blob_green"]):
		out["blobs"] = ObstacleBlobDetector.detect(work, s, cell_px, offset_px, cols, rows, p)["scores"]
	return out


## RGB8 copy at about [param target] px per cell (never upscaled, at most [param max_pixels]).
static func _scaled(src: Image, cell_px: float, target: float, max_pixels: int) -> Image:
	var work: Image = src.duplicate()
	if work.is_compressed():
		work.decompress()
	if work.get_format() != Image.FORMAT_RGB8:
		work.convert(Image.FORMAT_RGB8)
	var sw := work.get_width()
	var sh := work.get_height()
	var scale := minf(1.0, minf(target / cell_px, sqrt(float(max_pixels) / float(sw * sh))))
	if scale < 1.0:
		var tw := maxi(1, roundi(sw * scale))
		var th := maxi(1, roundi(sh * scale))
		while work.get_width() >= tw * 2 and work.get_height() >= th * 2:
			work.shrink_x2()
		work.resize(tw, th, Image.INTERPOLATE_BILINEAR)
	return work


## Share of grass / foliage pixels (green hues, not dull, not dark).
static func _greenness(work: Image) -> float:
	var small: Image = work.duplicate()
	var tw := mini(160, small.get_width())
	var th := maxi(1, roundi(small.get_height() * float(tw) / small.get_width()))
	while small.get_width() >= tw * 2 and small.get_height() >= th * 2:
		small.shrink_x2()
	small.resize(tw, th, Image.INTERPOLATE_BILINEAR)
	var d := small.get_data()
	var green := 0
	for i in tw * th:
		var c := Color8(d[i * 3], d[i * 3 + 1], d[i * 3 + 2])
		var hue := c.h * 360.0
		if hue >= 55.0 and hue <= 170.0 and c.s >= 0.2 and c.v >= 0.2:
			green += 1
	return float(green) / (tw * th)


## Cells for a threshold from suggest()'s scores (cheap: re-run while a sensitivity slider moves).
## Seeds are cells >= threshold; runs grow through 4-neighbours >= threshold * low_ratio. Runs without a
## void-derived (1.0) cell are dropped when smaller than min_run or, with drop_blobs, when they fit in 2x2.
static func select(scores: PackedFloat32Array, cols: int, rows: int, threshold: float, params := {}) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var n := cols * rows
	if scores.size() != n or n <= 0:
		return out
	var low := threshold * float(params.get("low_ratio", DEFAULTS["low_ratio"]))
	var min_run := int(params.get("min_run", DEFAULTS["min_run"]))
	var drop_blobs: bool = params.get("drop_blobs", DEFAULTS["drop_blobs"])
	var keep := PackedByteArray()
	keep.resize(n)
	var seen := PackedByteArray()
	seen.resize(n)
	var comp := PackedInt32Array()
	var queue := PackedInt32Array()
	for start in n:
		if scores[start] >= CERTAIN:
			keep[start] = 1
		if seen[start] == 1 or scores[start] < low:
			continue
		comp.clear()
		queue.clear()
		queue.append(start)
		seen[start] = 1
		var has_hi := false
		var has_certain := false
		var min_x := cols
		var max_x := -1
		var min_y := rows
		var max_y := -1
		var head := 0
		while head < queue.size():
			var i := queue[head]
			head += 1
			comp.append(i)
			var s := scores[i]
			if s >= threshold:
				has_hi = true
			if s >= CERTAIN:
				has_certain = true
			var x := i % cols
			@warning_ignore("integer_division")
			var y := i / cols
			min_x = mini(min_x, x)
			max_x = maxi(max_x, x)
			min_y = mini(min_y, y)
			max_y = maxi(max_y, y)
			for d in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
				var nx: int = x + d.x
				var ny: int = y + d.y
				if nx < 0 or ny < 0 or nx >= cols or ny >= rows:
					continue
				var j := ny * cols + nx
				if seen[j] == 0 and scores[j] >= low:
					seen[j] = 1
					queue.append(j)
		if not has_hi:
			continue
		if not has_certain:
			if comp.size() < min_run:
				continue
			if drop_blobs and max_x - min_x < 2 and max_y - min_y < 2:
				continue
		for i in comp:
			keep[i] = 1
	for i in n:
		if keep[i] == 1:
			@warning_ignore("integer_division")
			out.append(Vector2i(i % cols, i / cols))
	return out


## Colour quantised to 12-level bins (seed blocks of one fill share a key).
static func _cluster_key(r: int, g: int, b: int) -> int:
	return (int((r + 6) / 12.0) * 64 + int((g + 6) / 12.0)) * 64 + int((b + 6) / 12.0)


static func _plain(x: int, y: int, cols: int, rows: int, is_void: PackedByteArray, is_edge: PackedByteArray) -> bool:
	if x < 0 or y < 0 or x >= cols or y >= rows:
		return false
	var i := y * cols + x
	return is_void[i] == 0 and is_edge[i] == 0


## Per-cell pixel counts {count, thick, void} plus {cell_work, void_color}, at the analysis scale.
static func _features(src: Image, cell_px: float, offset_px: Vector2, cols: int, rows: int, p: Dictionary) -> Dictionary:
	var work: Image = src.duplicate()
	if work.is_compressed():
		work.decompress()
	if work.get_format() != Image.FORMAT_RGB8:
		work.convert(Image.FORMAT_RGB8)
	var sw := work.get_width()
	var sh := work.get_height()
	var scale := minf(1.0, minf(float(p["target_cell"]) / cell_px, sqrt(float(p["max_pixels"]) / float(sw * sh))))
	if scale < 1.0:
		var tw := maxi(1, roundi(sw * scale))
		var th := maxi(1, roundi(sh * scale))
		while work.get_width() >= tw * 2 and work.get_height() >= th * 2:
			work.shrink_x2()
		work.resize(tw, th, Image.INTERPOLATE_BILINEAR)
	var w := work.get_width()
	var h := work.get_height()
	var sx := float(w) / float(sw)
	var sy := float(h) / float(sh)
	var cpx := cell_px * sx
	var cpy := cell_px * sy
	var rgb := work.get_data()
	var lum: Image = work.duplicate()
	lum.convert(Image.FORMAT_L8)
	var ld := lum.get_data()
	# local background: box means at ~cell/2 (powers of two via shrink_x2), bilinear back up
	var bg: Image = lum.duplicate()
	var n_shrink := maxi(1, roundi(log(maxf(2.0, cpx * 0.5)) / log(2.0)))
	for _k in n_shrink:
		if bg.get_width() < 2 or bg.get_height() < 2:
			break
		bg.shrink_x2()
	bg.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var bd := bg.get_data()
	# 8x8 block means (exact box average); blocks that could be void seeds
	var bw := w >> 3
	var bh := h >> 3
	var n_blk := bw * bh
	var blk_l := PackedByteArray()
	var blk_rgb := PackedByteArray()
	var cand := PackedByteArray()
	cand.resize(maxi(1, n_blk))
	if n_blk > 0:
		var bl: Image = lum.duplicate()
		var brgb: Image = work.duplicate()
		for _k in 3:
			bl.shrink_x2()
			brgb.shrink_x2()
		blk_l = bl.get_data()
		blk_rgb = brgb.get_data()
		var void_l := int(float(p["void_l"]) * 255.0)
		var void_v := int(float(p["void_v"]) * 255.0)
		var void_sat := int(float(p["void_sat"]) * 100.0)
		for b in n_blk:
			if blk_l[b] >= void_l:
				continue
			var o := b * 3
			var mx := maxi(blk_rgb[o], maxi(blk_rgb[o + 1], blk_rgb[o + 2]))
			var mn := mini(blk_rgb[o], mini(blk_rgb[o + 1], blk_rgb[o + 2]))
			if mx < void_v and (mx - mn) * 100 <= void_sat * mx:
				cand[b] = 1
	var flat_n := PackedInt32Array()
	flat_n.resize(maxi(1, n_blk))
	var dark := PackedByteArray()
	dark.resize(w * h)
	var dark_cap := int(float(p["dark_abs"]) * 255.0)
	var ratio_pct := int(float(p["dark_ratio"]) * 100.0)
	var green_reject: bool = p["green_reject"]
	# pass A: ink mask; flatness of the candidate blocks
	for y in h:
		var row := y * w
		var brow := (y >> 3) * bw
		var in_by := (y >> 3) < bh
		for bxi in bw + 1:
			var b := brow + bxi
			var flat_ok := in_by and bxi < bw and cand[b] == 1
			var bmean := blk_l[b] if flat_ok else 0
			var x1 := mini(w, (bxi + 1) << 3)
			for x in range(bxi << 3, x1):
				var i := row + x
				var l := ld[i]
				if flat_ok and absi(l - bmean) <= 2:
					flat_n[b] += 1
				if l < dark_cap and l * 100 < bd[i] * ratio_pct:
					var o := i * 3
					var r := rgb[o]
					var g := rgb[o + 1]
					var bb := rgb[o + 2]
					var mx := maxi(r, maxi(g, bb))
					if mx >= dark_cap:
						continue
					if green_reject:
						var mn := mini(r, mini(g, bb))
						if g * 100 > r * 115 and g * 100 > bb * 115 and (mx - mn) * 4 > mx:
							continue
					dark[i] = 1
	# void: flat dark seed blocks -> dominant colour -> connected, uniform region
	var void_px := PackedByteArray()
	var near_blk := PackedByteArray()
	var void_color: Variant = null
	if n_blk > 0:
		var seeds := PackedByteArray()
		seeds.resize(n_blk)
		var clusters := {}
		var n_seed := 0
		for b in n_blk:
			if cand[b] == 0 or flat_n[b] < FLAT_MIN:
				continue
			seeds[b] = 1
			n_seed += 1
			var o := b * 3
			var key := _cluster_key(blk_rgb[o], blk_rgb[o + 1], blk_rgb[o + 2])
			clusters[key] = int(clusters.get(key, 0)) + 1
		var min_seed := maxi(12, int(0.01 * n_blk))
		if n_seed >= min_seed:
			var keys := clusters.keys()
			keys.sort_custom(func(a: Variant, b: Variant) -> bool: return int(clusters[a]) > int(clusters[b]))
			for k in mini(CANDIDATES, keys.size()):
				var key: int = keys[k]
				if int(clusters[key]) < min_seed:
					break
				var vr := _void_region(key, seeds, blk_rgb, rgb, w, h, bw, bh, p)
				if vr["ok"]:
					void_px = vr["void_px"]
					near_blk = vr["near"]
					void_color = vr["color"]
					break
	# pass C: plus-shaped erosion of the ink, per-cell counts
	var cx_of := PackedInt32Array()
	cx_of.resize(w)
	var col_n := PackedInt32Array()
	col_n.resize(cols)
	for x in w:
		var c := floori((float(x) + 0.5 - offset_px.x * sx) / cpx)
		cx_of[x] = c if c >= 0 and c < cols else -1
		if c >= 0 and c < cols:
			col_n[c] += 1
	var cy_of := PackedInt32Array()
	cy_of.resize(h)
	var row_n := PackedInt32Array()
	row_n.resize(rows)
	for y in h:
		var c := floori((float(y) + 0.5 - offset_px.y * sy) / cpy)
		cy_of[y] = c if c >= 0 and c < rows else -1
		if c >= 0 and c < rows:
			row_n[c] += 1
	var n := cols * rows
	var count := PackedInt32Array()
	count.resize(n)
	for c in n:
		@warning_ignore("integer_division")
		count[c] = col_n[c % cols] * row_n[c / cols]
	var thick := PackedInt32Array()
	thick.resize(n)
	var voidc := PackedInt32Array()
	voidc.resize(n)
	var has_void := not void_px.is_empty()
	for y in h:
		var cy := cy_of[y]
		if cy < 0:
			continue
		var row := y * w
		var brow := (y >> 3) * bw
		var in_by := (y >> 3) < bh
		var crow := cy * cols
		for bxi in bw + 1:
			var near_ok := has_void and in_by and bxi < bw and near_blk[brow + bxi] == 1
			var x1 := mini(w, (bxi + 1) << 3)
			for x in range(bxi << 3, x1):
				var cx := cx_of[x]
				if cx < 0:
					continue
				var c := crow + cx
				var i := row + x
				if dark[i] == 1:
					# pixels outside the image count as dark (a wall may run along the border)
					if (x == 0 or dark[i - 1] == 1) and (x == w - 1 or dark[i + 1] == 1) \
							and (y == 0 or dark[i - w] == 1) and (y == h - 1 or dark[i + w] == 1):
						thick[c] += 1
				if near_ok and void_px[i] == 1:
					voidc[c] += 1
	return {"count": count, "thick": thick, "void": voidc, "cell_work": cpx, "void_color": void_color}


## Tries one void colour cluster: blocks near that colour, flood-filled from the flat seeds of the cluster.
## Accepted when the region reaches the image border and its interior is a flat fill (painted floors fail).
## Returns {ok, void_px (pixels near the colour, inside or beside the region), near (those blocks), color}.
static func _void_region(key: int, seeds: PackedByteArray, blk_rgb: PackedByteArray, rgb: PackedByteArray,
		w: int, h: int, bw: int, bh: int, p: Dictionary) -> Dictionary:
	var n_blk := bw * bh
	var sum := Vector3.ZERO
	var cnt := 0
	for b in n_blk:
		if seeds[b] == 0:
			continue
		var o := b * 3
		if _cluster_key(blk_rgb[o], blk_rgb[o + 1], blk_rgb[o + 2]) == key:
			sum += Vector3(blk_rgb[o], blk_rgb[o + 1], blk_rgb[o + 2])
			cnt += 1
	if cnt == 0:
		return {"ok": false}
	var cr := roundi(sum.x / cnt)
	var cg := roundi(sum.y / cnt)
	var cb := roundi(sum.z / cnt)
	var tol := int(p["void_tol"])
	var tight := int(p["void_tight"])
	var passable := PackedByteArray()
	passable.resize(n_blk)
	for b in n_blk:
		var o := b * 3
		if absi(blk_rgb[o] - cr) + absi(blk_rgb[o + 1] - cg) + absi(blk_rgb[o + 2] - cb) < tol:
			passable[b] = 1
	# flood from the cluster's seeds through blocks of the void colour, one component at a time
	var comp_of := PackedInt32Array()
	comp_of.resize(n_blk)
	comp_of.fill(-1)
	var comp_ok := PackedByteArray()
	var queue := PackedInt32Array()
	var any_border := false
	var max_pocket := float(p["void_pocket"]) * n_blk
	for s0 in n_blk:
		if comp_of[s0] >= 0 or seeds[s0] == 0 or passable[s0] == 0:
			continue
		var cid := comp_ok.size()
		comp_ok.append(0)
		queue.clear()
		queue.append(s0)
		comp_of[s0] = cid
		var head := 0
		var touches := false
		while head < queue.size():
			var b := queue[head]
			head += 1
			var bx := b % bw
			@warning_ignore("integer_division")
			var by := b / bw
			# many maps carry a thin frame (white margin + black line): the void starts one block in
			if bx < FRAME_BLOCKS or by < FRAME_BLOCKS or bx >= bw - FRAME_BLOCKS or by >= bh - FRAME_BLOCKS:
				touches = true
			for d in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
				var nx: int = bx + d.x
				var ny: int = by + d.y
				if nx < 0 or ny < 0 or nx >= bw or ny >= bh:
					continue
				var j := ny * bw + nx
				if comp_of[j] < 0 and passable[j] == 1:
					comp_of[j] = cid
					queue.append(j)
		if touches or float(queue.size()) <= max_pocket:
			comp_ok[cid] = 1
			any_border = any_border or touches
	if not any_border:
		return {"ok": false}
	var flooded := PackedByteArray()
	flooded.resize(n_blk)
	for b in n_blk:
		if comp_of[b] >= 0 and comp_ok[comp_of[b]] == 1:
			flooded[b] = 1
	# interior blocks (4 neighbours flooded too) must mostly be flat seeds; near = region + 8-neighbours
	var near := PackedByteArray()
	near.resize(n_blk)
	var inner := PackedByteArray()
	inner.resize(n_blk)
	var n_inner := 0
	var seed_inner := 0
	for b in n_blk:
		var bx := b % bw
		@warning_ignore("integer_division")
		var by := b / bw
		var any_near := false
		var all_in := flooded[b] == 1
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var nx := bx + dx
				var ny := by + dy
				var inside := nx >= 0 and ny >= 0 and nx < bw and ny < bh
				var fl := inside and flooded[ny * bw + nx] == 1
				if fl:
					any_near = true
				if absi(dx) + absi(dy) == 1 and inside and not fl:
					all_in = false
		if any_near:
			near[b] = 1
		if all_in:
			inner[b] = 1
			n_inner += 1
			seed_inner += seeds[b]
	if n_inner < 4 or float(seed_inner) / n_inner < float(p["void_seedy"]):
		return {"ok": false}
	# pass B (near blocks only): pixels of the void colour; tight pixels of the interior for the uniformity test
	var void_px := PackedByteArray()
	void_px.resize(w * h)
	var tight_n := 0
	for by in bh:
		var brow := by * bw
		for bx in bw:
			var b := brow + bx
			if near[b] == 0:
				continue
			var is_inner := inner[b] == 1
			for yy in BLOCK:
				var row := ((by << 3) + yy) * w
				for xx in BLOCK:
					var i := row + (bx << 3) + xx
					var o := i * 3
					var d := absi(rgb[o] - cr) + absi(rgb[o + 1] - cg) + absi(rgb[o + 2] - cb)
					if d >= tol:
						continue
					void_px[i] = 1
					if is_inner and d < tight:
						tight_n += 1
	if float(tight_n) / float(n_inner * BLOCK_PX) < float(p["void_uniform"]):
		return {"ok": false}
	return {"ok": true, "void_px": void_px, "near": near, "color": Color8(cr, cg, cb)}
