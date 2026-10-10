class_name ObstacleBlobDetector
extends RefCounted
## Outlined obstacles of natural maps (boulders, outcrops, mushroom houses) as wall-cell scores; thread-safe.
# Smooth one-colour regions that are compact, ink-outlined all around and neither terrain- nor ground-coloured.

const DEFAULTS := {
	"blob_per_cell": 3,          # samples per cell side
	"blob_smooth": 10.0,         # mean |luma - blurred luma| of a smooth sample
	"blob_step": 14.0,           # colour step between neighbouring samples of one region (L1, opponent colours)
	"blob_min_cells": 2.0,
	"blob_max_cells": 60.0,
	"blob_fill": 0.45,           # of the bounding box
	"blob_aspect": 3.0,
	"blob_solidity": 0.7,        # of the convex hull
	"blob_ink": 90,              # outline ink: luma below this ...
	"blob_ink_ratio": 0.7,       # ... and below this share of the local mean
	"blob_ink_min": 0.12,        # ink share of a rim sample
	"blob_outline": 0.75,        # share of the 16 directions around the region whose rim holds ink
	"blob_ground": 0.12,         # regions above this share of the samples are ground ...
	"blob_ground_de": 18.0,      # ... and so are blobs this close to their colour
	"blob_l_min": 45.0,
	"blob_l_max": 235.0,
}
const SECTORS := 16
const SCORE_MIN := 0.55
const SCORE_MAX := 0.95
const NEIGHBOURS: Array[Vector2i] = [Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 0), Vector2i(-1, 0)]


## [param work]: RGB8 analysis image ([param s] times the map size); [param cell_px] / [param offset_px] in map
## pixels. Returns {scores (row-major, 0 or 0.55..0.95), regions: number of accepted obstacles}.
static func detect(work: Image, s: float, cell_px: float, offset_px: Vector2, cols: int, rows: int, params := {}) -> Dictionary:
	var p := DEFAULTS.duplicate()
	p.merge(params, true)
	var scores := PackedFloat32Array()
	scores.resize(cols * rows)
	var w := work.get_width()
	var h := work.get_height()
	var cp := cell_px * s
	var spc := maxi(1, int(p["blob_per_cell"]))
	var sw := roundi(w / cp * spc)
	var sh := roundi(h / cp * spc)
	if w < 4 or h < 4 or sw < 3 or sh < 3:
		return {"scores": scores, "regions": 0}
	var smp := _samples(work, w, h, sw, sh, cp, p)
	var col: PackedFloat32Array = smp["col"]
	var smooth: PackedByteArray = smp["smooth"]
	var ink: PackedFloat32Array = smp["ink"]
	var mean_rgb: PackedFloat32Array = smp["rgb"]
	var regions := _grow(col, smooth, sw, sh, float(p["blob_step"]))
	var total := sw * sh
	var ground: Array[Vector3] = []
	for r: Dictionary in regions:
		if (r["members"] as PackedInt32Array).size() >= float(p["blob_ground"]) * total:
			ground.append(r["mean"])
	var mark := PackedFloat32Array()
	mark.resize(total)
	var per_cell := float(spc * spc)
	var accepted := 0
	for r: Dictionary in regions:
		var score := _judge(r, mean_rgb, ink, sw, sh, per_cell, ground, p)
		if score <= 0.0:
			continue
		accepted += 1
		for i in _hull_cover(r["members"], sw, sh):
			mark[i] = maxf(mark[i], score)
	# a cell is an obstacle when half its samples are
	var cnt := PackedInt32Array()
	cnt.resize(cols * rows)
	var best := PackedFloat32Array()
	best.resize(cols * rows)
	var sx := float(w) / sw
	var sy := float(h) / sh
	for yy in sh:
		for xx in sw:
			var m := mark[yy * sw + xx]
			if m <= 0.0:
				continue
			var cx := floori(((xx + 0.5) * sx - offset_px.x * s) / cp)
			var cy := floori(((yy + 0.5) * sy - offset_px.y * s) / cp)
			if cx < 0 or cy < 0 or cx >= cols or cy >= rows:
				continue
			cnt[cy * cols + cx] += 1
			best[cy * cols + cx] = maxf(best[cy * cols + cx], m)
	for i in cols * rows:
		if cnt[i] >= 0.5 * per_cell:
			scores[i] = best[i]
	return {"scores": scores, "regions": accepted}


## Per sample: mean colour (RGB and opponent: luma, red-green, yellow-blue), smooth flag (little fine
## texture) and the share of outline ink.
static func _samples(work: Image, w: int, h: int, sw: int, sh: int, cp: float, p: Dictionary) -> Dictionary:
	var limg: Image = work.duplicate()
	limg.convert(Image.FORMAT_L8)
	var lum := limg.get_data()
	var blur: Image = limg.duplicate()
	blur.shrink_x2()
	blur.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var bd := blur.get_data()
	var bg: Image = limg.duplicate()
	for _k in maxi(1, roundi(log(maxf(2.0, cp * 0.6)) / log(2.0))):
		if bg.get_width() < 2 or bg.get_height() < 2:
			break
		bg.shrink_x2()
	bg.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var gd := bg.get_data()
	var n := sw * sh
	var hp := PackedInt32Array()
	hp.resize(n)
	var inks := PackedInt32Array()
	inks.resize(n)
	var col_of := PackedInt32Array()
	col_of.resize(w)
	var col_w := PackedInt32Array()
	col_w.resize(sw)
	for x in w:
		col_of[x] = mini(sw - 1, int(float(x) * sw / w))
		col_w[col_of[x]] += 1
	var row_h := PackedInt32Array()
	row_h.resize(sh)
	var ink_abs := int(p["blob_ink"])
	var ink_pct := int(float(p["blob_ink_ratio"]) * 100.0)
	for y in h:
		var sy := mini(sh - 1, int(float(y) * sh / h))
		row_h[sy] += 1
		var srow := sy * sw
		var row := y * w
		for x in w:
			var i := row + x
			var k := srow + col_of[x]
			var l := lum[i]
			var dl := l - bd[i]
			hp[k] += dl if dl >= 0 else -dl
			if l < ink_abs and l * 100 < gd[i] * ink_pct:
				inks[k] += 1
	var small: Image = work.duplicate()
	small.resize(sw, sh, Image.INTERPOLATE_LANCZOS)
	var sd := small.get_data()
	var col := PackedFloat32Array()
	col.resize(n * 3)
	var mean_rgb := PackedFloat32Array()
	mean_rgb.resize(n * 3)
	var smooth := PackedByteArray()
	smooth.resize(n)
	var ink := PackedFloat32Array()
	ink.resize(n)
	var smooth_max := float(p["blob_smooth"])
	for k in n:
		@warning_ignore("integer_division")
		var c := maxi(1, col_w[k % sw] * row_h[k / sw])
		var r := float(sd[k * 3])
		var g := float(sd[k * 3 + 1])
		var b := float(sd[k * 3 + 2])
		mean_rgb[k * 3] = r
		mean_rgb[k * 3 + 1] = g
		mean_rgb[k * 3 + 2] = b
		col[k * 3] = 0.299 * r + 0.587 * g + 0.114 * b
		col[k * 3 + 1] = (r - g) * 0.5
		col[k * 3 + 2] = (r + g) * 0.25 - b * 0.5
		smooth[k] = 1 if float(hp[k]) / c < smooth_max else 0
		ink[k] = float(inks[k]) / c
	return {"col": col, "rgb": mean_rgb, "smooth": smooth, "ink": ink}


## Regions of smooth samples whose colour changes little from neighbour to neighbour and stays near the mean.
static func _grow(col: PackedFloat32Array, smooth: PackedByteArray, sw: int, sh: int, step: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var lab := PackedInt32Array()
	lab.resize(sw * sh)
	lab.fill(-1)
	var queue := PackedInt32Array()
	for start in sw * sh:
		if lab[start] >= 0 or smooth[start] == 0:
			continue
		var rid := out.size()
		queue.clear()
		queue.append(start)
		lab[start] = rid
		var acc := Vector3(col[start * 3], col[start * 3 + 1], col[start * 3 + 2])
		var head := 0
		while head < queue.size():
			var i := queue[head]
			head += 1
			var x := i % sw
			@warning_ignore("integer_division")
			var y := i / sw
			var ci := Vector3(col[i * 3], col[i * 3 + 1], col[i * 3 + 2])
			for d in NEIGHBOURS:
				var nx := x + d.x
				var ny := y + d.y
				if nx < 0 or ny < 0 or nx >= sw or ny >= sh:
					continue
				var j := ny * sw + nx
				if lab[j] >= 0 or smooth[j] == 0:
					continue
				var cj := Vector3(col[j * 3], col[j * 3 + 1], col[j * 3 + 2])
				var mean := acc / queue.size()
				if _l1(cj - ci) < step and _l1(cj - mean) < step * 2.0:
					lab[j] = rid
					queue.append(j)
					acc += cj
		out.append({"members": queue.duplicate(), "mean": acc / queue.size()})
	return out


## The region's obstacle score (0 = not an obstacle).
static func _judge(r: Dictionary, rgb: PackedFloat32Array, ink: PackedFloat32Array, sw: int, sh: int, per_cell: float,
		ground: Array[Vector3], p: Dictionary) -> float:
	var members: PackedInt32Array = r["members"]
	var n := members.size()
	var area := n / per_cell
	if area < float(p["blob_min_cells"]) or area > float(p["blob_max_cells"]):
		return 0.0
	var x0 := sw
	var x1 := -1
	var y0 := sh
	var y1 := -1
	var cx := 0.0
	var cy := 0.0
	for i in members:
		var x := i % sw
		@warning_ignore("integer_division")
		var y := i / sw
		x0 = mini(x0, x)
		x1 = maxi(x1, x)
		y0 = mini(y0, y)
		y1 = maxi(y1, y)
		cx += x
		cy += y
	cx /= n
	cy /= n
	var bw := x1 - x0 + 1
	var bh := y1 - y0 + 1
	if n < float(p["blob_fill"]) * bw * bh or maxi(bw, bh) > float(p["blob_aspect"]) * mini(bw, bh):
		return 0.0
	var mean: Vector3 = r["mean"]
	if mean.x < float(p["blob_l_min"]) or mean.x > float(p["blob_l_max"]):
		return 0.0
	var sum := Vector3.ZERO
	for i in members:
		sum += Vector3(rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2])
	sum /= n * 255.0
	if _terrain(Color(sum.x, sum.y, sum.z)):
		return 0.0
	for g in ground:
		if _l1(mean - g) < float(p["blob_ground_de"]):
			return 0.0
	# rim: samples within 2 of the region (8-neighbourhood) outside it; directions with ink on the rim
	var inside := {}
	for i in members:
		inside[i] = true
	var present := PackedByteArray()
	present.resize(SECTORS)
	var inked := PackedByteArray()
	inked.resize(SECTORS)
	var ink_min := float(p["blob_ink_min"])
	for y in range(maxi(0, y0 - 2), mini(sh, y1 + 3)):
		for x in range(maxi(0, x0 - 2), mini(sw, x1 + 3)):
			var j := y * sw + x
			if inside.has(j) or not _near(inside, x, y, sw, sh):
				continue
			var sec := int((atan2(y - cy, x - cx) + PI) / TAU * SECTORS) % SECTORS
			present[sec] = 1
			if ink[j] >= ink_min:
				inked[sec] = 1
	var n_present := 0
	var n_inked := 0
	for k in SECTORS:
		n_present += present[k]
		n_inked += inked[k]
	var cover := float(n_inked) / maxi(1, n_present)
	var outline := float(p["blob_outline"])
	if cover < outline:
		return 0.0
	var pts := PackedVector2Array()
	for i in members:
		@warning_ignore("integer_division")
		pts.append(Vector2(i % sw, i / sw))
	if n / _hull_area(pts) < float(p["blob_solidity"]):
		return 0.0
	return lerpf(SCORE_MIN, SCORE_MAX, clampf((cover - outline) / maxf(0.01, 1.0 - outline), 0.0, 1.0))


static func _near(inside: Dictionary, x: int, y: int, sw: int, sh: int) -> bool:
	for dy in range(-2, 3):
		var ny := y + dy
		if ny < 0 or ny >= sh:
			continue
		for dx in range(-2, 3):
			var nx := x + dx
			if nx >= 0 and nx < sw and inside.has(ny * sw + nx):
				return true
	return false


## Sample count of the convex hull (area plus half the perimeter, as the samples on its edge count).
static func _hull_area(pts: PackedVector2Array) -> float:
	var hull := Geometry2D.convex_hull(pts)
	var area := 0.0
	var perim := 0.0
	for k in range(hull.size() - 1):
		area += hull[k].cross(hull[k + 1])
		perim += hull[k].distance_to(hull[k + 1])
	return maxf(1.0, absf(area) * 0.5 + perim * 0.5 + 1.0)


## Grass, foliage, sand and water: what the ground of a natural map is made of.
static func _terrain(c: Color) -> bool:
	var hue := c.h * 360.0
	return (c.s > 0.18 and hue >= 28.0 and hue <= 250.0) or (c.s > 0.08 and hue >= 60.0 and hue <= 250.0)


## The samples inside the region's convex hull: rocks and caps are convex, and the spots, highlights and
## facet lines that broke the region up belong to them.
static func _hull_cover(members: PackedInt32Array, sw: int, sh: int) -> PackedInt32Array:
	var pts := PackedVector2Array()
	var x0 := sw
	var x1 := -1
	var y0 := sh
	var y1 := -1
	for i in members:
		var x := i % sw
		@warning_ignore("integer_division")
		var y := i / sw
		pts.append(Vector2(x, y))
		x0 = mini(x0, x)
		x1 = maxi(x1, x)
		y0 = mini(y0, y)
		y1 = maxi(y1, y)
	var hull := Geometry2D.convex_hull(pts)
	var grown := Geometry2D.offset_polygon(hull, 0.5)
	var out := members.duplicate()
	if grown.is_empty():
		return out
	var poly: PackedVector2Array = grown[0]
	var inside := {}
	for i in members:
		inside[i] = true
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var k := y * sw + x
			if not inside.has(k) and Geometry2D.is_point_in_polygon(Vector2(x, y), poly):
				out.append(k)
	return out


static func _l1(v: Vector3) -> float:
	return absf(v.x) + absf(v.y) + absf(v.z)
