class_name WallLineDetector
extends RefCounted
## Thick dark straight lines (building walls, fences) as wall-cell scores; static and thread-safe.
# Dark mask -> chessboard distance -> centre ridges of thin-enough bands -> Hough segments -> cells crossed.

const DEFAULTS := {
	"line_dark": 40,               # wall pixels: luma (Rec. 709) below this ...
	"line_chroma": 18,             # ... and channel spread within max(this, line_chroma_k * brightest channel)
	"line_chroma_k": 0.45,
	"line_min_half": 2,            # px at the analysis scale: thinner strokes are ink, not walls
	"line_max_half": 0.55,         # cells: wider dark areas are fills or shadows, not walls
	"line_min_len": 2.0,           # cells
	"line_gap": 0.35,              # cells of ridge a segment may skip (JPEG noise)
	"line_density": 0.7,           # ridge pixels along a segment
	"line_strong_len": 3.0,        # segments this long and dense ...
	"line_strong_density": 0.75,
	"line_solo_density": 0.85,     # ... or this dense stand alone; weaker ones must touch a kept segment
	"line_link": 0.6,              # cells
	"line_one_side": 0.7,          # dropped when one side is dark along this share (the rim of a dark area)
	"line_cross_min": 0.25,        # cells of segment inside a cell where it starts to count ...
	"line_cross_full": 0.75,       # ... and where it scores fully
}
const THETAS := 90
const TOL := 1.5
const FAR := 1 << 20
const MAX_SCORE := 0.98


## [param work]: RGB8 analysis image ([param s] times the map size); [param cell_px] / [param offset_px] in map
## pixels. Returns {scores (row-major, 0..0.98), segments: Array[Vector4] (work px)}.
static func detect(work: Image, s: float, cell_px: float, offset_px: Vector2, cols: int, rows: int, params := {}) -> Dictionary:
	var p := DEFAULTS.duplicate()
	p.merge(params, true)
	var w := work.get_width()
	var h := work.get_height()
	var cp := cell_px * s
	var scores := PackedFloat32Array()
	scores.resize(cols * rows)
	var none: Array[Vector4] = []
	if w < 3 or h < 3 or cp < 2.0:
		return {"scores": scores, "segments": none}
	var lum_img: Image = work.duplicate()
	lum_img.convert(Image.FORMAT_L8)
	var dark := _dark_mask(work.get_data(), lum_img.get_data(), w, h, p)
	var dist := _chessboard(dark, w, h)
	var r_max := maxi(int(p["line_min_half"]) + 1, roundi(cp * float(p["line_max_half"])))
	var rg := _ridges(dark, dist, w, h, int(p["line_min_half"]), r_max)
	var segs := _segments(rg, dark, dist, w, h, cp, p)
	var kept := _linked(segs, cp, p)
	var lens := PackedFloat32Array()
	lens.resize(cols * rows)
	var ox := offset_px.x * s
	var oy := offset_px.y * s
	for sg in kept:
		var length := Vector2(sg.z - sg.x, sg.w - sg.y).length()
		var n := maxi(2, int(length / cp * 20.0))
		var step := length / cp / n
		for k in n:
			var t := (k + 0.5) / n
			var cx := floori((lerpf(sg.x, sg.z, t) + 0.5 - ox) / cp)
			var cy := floori((lerpf(sg.y, sg.w, t) + 0.5 - oy) / cp)
			if cx >= 0 and cy >= 0 and cx < cols and cy < rows:
				lens[cy * cols + cx] += step
	var lo := float(p["line_cross_min"])
	var span := maxf(0.01, float(p["line_cross_full"]) - lo)
	for i in cols * rows:
		if lens[i] > lo:
			scores[i] = minf((lens[i] - lo) / span, MAX_SCORE)
	return {"scores": scores, "segments": kept}


## Dark, low-saturation pixels, then a 3x3 majority vote (outside the image counts as dark).
static func _dark_mask(rgb: PackedByteArray, lum: PackedByteArray, w: int, h: int, p: Dictionary) -> PackedByteArray:
	var n := w * h
	var raw := PackedByteArray()
	raw.resize(n)
	var dark_l := int(p["line_dark"])
	var c0 := float(p["line_chroma"])
	var ck := float(p["line_chroma_k"])
	for i in n:
		if lum[i] >= dark_l:
			continue
		var o := i * 3
		var r := rgb[o]
		var g := rgb[o + 1]
		var b := rgb[o + 2]
		var mx := r if r > g else g
		if b > mx:
			mx = b
		var mn := r if r < g else g
		if b < mn:
			mn = b
		if mx - mn <= c0 or mx - mn <= ck * mx:
			raw[i] = 1
	# row sums of 3, then column sums of 3: a 3x3 count
	var hs := PackedByteArray()
	hs.resize(n)
	for y in h:
		var row := y * w
		hs[row] = 1 + raw[row] + (raw[row + 1] if w > 1 else 1)
		for x in range(1, w - 1):
			var i := row + x
			hs[i] = raw[i - 1] + raw[i] + raw[i + 1]
		if w > 1:
			hs[row + w - 1] = raw[row + w - 2] + raw[row + w - 1] + 1
	var out := PackedByteArray()
	out.resize(n)
	for y in h:
		var row := y * w
		var up := row - w if y > 0 else -1
		var dn := row + w if y < h - 1 else -1
		for x in w:
			var i := row + x
			var sum := hs[i] + (hs[up + x] if up >= 0 else 3) + (hs[dn + x] if dn >= 0 else 3)
			if sum >= 5:
				out[i] = 1
	return out


## Chessboard distance of each dark pixel to the nearest light one (0 for light pixels; outside is dark).
static func _chessboard(m: PackedByteArray, w: int, h: int) -> PackedInt32Array:
	var d := PackedInt32Array()
	d.resize(w * h)
	for i in w * h:
		d[i] = FAR if m[i] == 1 else 0
	for y in h:
		var row := y * w
		for x in w:
			var i := row + x
			if d[i] == 0:
				continue
			var v := d[i]
			if x > 0:
				v = mini(v, d[i - 1] + 1)
			if y > 0:
				v = mini(v, d[i - w] + 1)
				if x > 0:
					v = mini(v, d[i - w - 1] + 1)
				if x < w - 1:
					v = mini(v, d[i - w + 1] + 1)
			d[i] = v
	for y in range(h - 1, -1, -1):
		var row := y * w
		for x in range(w - 1, -1, -1):
			var i := row + x
			if d[i] == 0:
				continue
			var v := d[i]
			if x < w - 1:
				v = mini(v, d[i + 1] + 1)
			if y < h - 1:
				v = mini(v, d[i + w] + 1)
				if x < w - 1:
					v = mini(v, d[i + w + 1] + 1)
				if x > 0:
					v = mini(v, d[i + w - 1] + 1)
			d[i] = v
	return d


## Centre pixels of dark bands: strict local maxima of the distance across the band (horizontally or
## vertically), r_min..r_max thick and not on the rim of a wider dark area.
static func _ridges(dark: PackedByteArray, dist: PackedInt32Array, w: int, h: int, r_min: int, r_max: int) -> PackedByteArray:
	# integral image of the wide cores
	var ii := PackedInt32Array()
	ii.resize((w + 1) * (h + 1))
	var w1 := w + 1
	for y in h:
		var acc := 0
		var row := y * w
		for x in w:
			if dist[row + x] > r_max:
				acc += 1
			ii[(y + 1) * w1 + x + 1] = ii[y * w1 + x + 1] + acc
	var out := PackedByteArray()
	out.resize(w * h)
	for y in h:
		var row := y * w
		var y0 := maxi(0, y - r_max)
		var y1 := mini(h, y + r_max + 1)
		for x in w:
			var i := row + x
			var c := dist[i]
			if c < r_min or c > r_max or dark[i] == 0:
				continue
			var l := dist[i - 1] if x > 0 else 0
			var r := dist[i + 1] if x < w - 1 else 0
			var u := dist[i - w] if y > 0 else 0
			var b := dist[i + w] if y < h - 1 else 0
			var hmax := c >= l and c >= r and (c > l or c > r)
			var vmax := c >= u and c >= b and (c > u or c > b)
			if not hmax and not vmax:
				continue
			var x0 := maxi(0, x - r_max)
			var x1 := mini(w, x + r_max + 1)
			if ii[y1 * w1 + x1] - ii[y0 * w1 + x1] - ii[y1 * w1 + x0] + ii[y0 * w1 + x0] > 0:
				continue
			out[i] = 1
	return out


## Hough segments over the ridge pixels, strongest first; each run found removes its whole band from the
## vote (thick walls hold parallel ridges). Returns [{seg: Vector4 (work px), half, len (cells), density}].
static func _segments(alive: PackedByteArray, dark: PackedByteArray, dist: PackedInt32Array, w: int, h: int, cp: float,
		p: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var cs := PackedFloat32Array()
	var sn := PackedFloat32Array()
	for t in THETAS:
		cs.append(cos(PI * t / THETAS))
		sn.append(sin(PI * t / THETAS))
	var diag := ceili(sqrt(float(w * w + h * h)))
	var nr := 2 * diag + 1
	var acc := PackedInt32Array()
	acc.resize(THETAS * nr)
	for y in h:
		for x in w:
			if alive[y * w + x] == 1:
				_vote(acc, x, y, cs, sn, diag, nr, 1)
	var min_votes := int(float(p["line_min_len"]) * cp * float(p["line_density"]))
	if min_votes < 4:
		min_votes = 4
	var peaks: Array[Vector3i] = []
	for t in THETAS:
		var base := t * nr
		for r in nr:
			var v := acc[base + r]
			if v < min_votes:
				continue
			var is_max := true
			for dt in range(-1, 2):
				var tt := t + dt
				if tt < 0 or tt >= THETAS:
					continue
				for dr in range(-1, 2):
					var rr := r + dr
					if rr < 0 or rr >= nr or (dt == 0 and dr == 0):
						continue
					if acc[tt * nr + rr] > v:
						is_max = false
			if is_max:
				peaks.append(Vector3i(v, t, r))
	peaks.sort_custom(func(a: Vector3i, b: Vector3i) -> bool: return a.x > b.x)
	var gap := float(p["line_gap"]) * cp
	var mseg := float(p["line_min_len"]) * cp
	var density := float(p["line_density"])
	var one_side := float(p["line_one_side"])
	for pk in peaks:
		if acc[pk.y * nr + pk.z] < min_votes:
			continue
		var c := cs[pk.y]
		var s := sn[pk.y]
		var rho := float(pk.z - diag)
		var span := _inside(rho, c, s, w, h, diag)
		if span.y < span.x:
			continue
		var us := PackedInt32Array()
		for u in range(span.x, span.y + 1):
			var px := rho * c - u * s
			var py := rho * s + u * c
			for k in 4:
				var o := -TOL + k
				var qx := roundi(px + o * c)
				var qy := roundi(py + o * s)
				if qx >= 0 and qy >= 0 and qx < w and qy < h and alive[qy * w + qx] == 1:
					us.append(u)
					break
		if us.is_empty():
			continue
		var start := 0
		for k in range(1, us.size() + 1):
			if k < us.size() and us[k] - us[k - 1] <= gap:
				continue
			var a0 := us[start]
			var a1 := us[k - 1]
			var cnt := k - start
			start = k
			var length := float(a1 - a0 + 1)
			if length < mseg or cnt < density * length:
				continue
			var half := maxf(TOL, _median_dist(dist, w, h, rho, c, s, a0, a1) + 1.0)
			var seg := Vector4(rho * c - a0 * s, rho * s + a0 * c, rho * c - a1 * s, rho * s + a1 * c)
			if not _duplicate(seg, half, out) and not _one_side_dark(dark, w, h, rho, c, s, a0, a1, half, one_side):
				out.append({"seg": seg, "half": half, "len": length / cp, "density": cnt / length})
			# the band leaves the vote either way, so it is not proposed again at a slightly different angle
			var o := -half
			while o <= half + 0.01:
				for u in range(a0, a1 + 1):
					var qx := roundi(rho * c - u * s + o * c)
					var qy := roundi(rho * s + u * c + o * s)
					if qx >= 0 and qy >= 0 and qx < w and qy < h and alive[qy * w + qx] == 1:
						alive[qy * w + qx] = 0
						_vote(acc, qx, qy, cs, sn, diag, nr, -1)
				o += 1.0
	return out


static func _vote(acc: PackedInt32Array, x: int, y: int, cs: PackedFloat32Array, sn: PackedFloat32Array, diag: int, nr: int,
		d: int) -> void:
	for t in THETAS:
		acc[t * nr + roundi(x * cs[t] + y * sn[t]) + diag] += d


## Range of u for which the line point (rho*c - u*s, rho*s + u*c) lies inside the image.
static func _inside(rho: float, c: float, s: float, w: int, h: int, diag: int) -> Vector2i:
	var lo := float(-diag)
	var hi := float(diag)
	var x0 := rho * c
	var y0 := rho * s
	if absf(s) > 1e-6:
		var a := (x0 - (w - 1)) / s
		var b := x0 / s
		lo = maxf(lo, minf(a, b))
		hi = minf(hi, maxf(a, b))
	elif x0 < 0.0 or x0 > w - 1:
		return Vector2i(1, 0)
	if absf(c) > 1e-6:
		var a2 := -y0 / c
		var b2 := ((h - 1) - y0) / c
		lo = maxf(lo, minf(a2, b2))
		hi = minf(hi, maxf(a2, b2))
	elif y0 < 0.0 or y0 > h - 1:
		return Vector2i(1, 0)
	return Vector2i(ceili(lo), floori(hi))


static func _median_dist(dist: PackedInt32Array, w: int, h: int, rho: float, c: float, s: float, a0: int, a1: int) -> float:
	var vals := PackedInt32Array()
	for u in range(a0, a1 + 1):
		var qx := clampi(roundi(rho * c - u * s), 0, w - 1)
		var qy := clampi(roundi(rho * s + u * c), 0, h - 1)
		vals.append(dist[qy * w + qx])
	vals.sort()
	var mid := vals.size() >> 1
	return float(vals[mid]) if vals.size() % 2 == 1 else (vals[mid - 1] + vals[mid]) * 0.5


## A near-parallel segment overlapping an accepted one by more than half its length is the same wall.
static func _duplicate(seg: Vector4, half: float, accepted: Array[Dictionary]) -> bool:
	var d := Vector2(seg.z - seg.x, seg.w - seg.y)
	var length := d.length()
	if length == 0.0:
		return true
	var u := d / length
	var cos_max := cos(deg_to_rad(20.0))
	for a: Dictionary in accepted:
		var b: Vector4 = a["seg"]
		var e := Vector2(b.z - b.x, b.w - b.y)
		var m := e.length()
		if m == 0.0:
			continue
		var v := e / m
		if absf(u.dot(v)) < cos_max:
			continue
		var nrm := Vector2(-v.y, v.x)
		var origin := Vector2(b.x, b.y)
		var p0 := Vector2(seg.x, seg.y) - origin
		var p1 := Vector2(seg.z, seg.w) - origin
		if absf(((p0 + p1) * 0.5).dot(nrm)) > float(a["half"]) + half + 1.0:
			continue
		var t0 := p0.dot(v)
		var t1 := p1.dot(v)
		if minf(m, maxf(t0, t1)) - maxf(0.0, minf(t0, t1)) > 0.5 * length:
			return true
	return false


## True when one side of the band is dark along most of the segment: the rim of a dark area, not a wall.
static func _one_side_dark(dark: PackedByteArray, w: int, h: int, rho: float, c: float, s: float, a0: int, a1: int,
		half: float, share: float) -> bool:
	var dark_a := 0
	var dark_b := 0
	var n := 0
	for u in range(a0, a1 + 1, 2):
		n += 1
		var px := rho * c - u * s
		var py := rho * s + u * c
		for k in 2:
			var sgn := -1.0 if k == 0 else 1.0
			var free := false
			for o: float in [half + 1.5, half + 2.5, half + 3.5]:
				var qx := roundi(px + sgn * o * c)
				var qy := roundi(py + sgn * o * s)
				if qx >= 0 and qy >= 0 and qx < w and qy < h and dark[qy * w + qx] == 0:
					free = true
					break
			if not free:
				if k == 0:
					dark_a += 1
				else:
					dark_b += 1
	return maxi(dark_a, dark_b) >= share * n


## Strong segments stay; weaker ones only when they touch a kept one (walls meet at corners, foliage
## outlines do not line up).
static func _linked(segs: Array[Dictionary], cp: float, p: Dictionary) -> Array[Vector4]:
	var keep := PackedByteArray()
	keep.resize(segs.size())
	for i in segs.size():
		var sg := segs[i]
		var dens := float(sg["density"])
		if (float(sg["len"]) >= float(p["line_strong_len"]) and dens >= float(p["line_strong_density"])) \
				or dens >= float(p["line_solo_density"]):
			keep[i] = 1
	var reach := float(p["line_link"]) * cp
	var changed := true
	while changed:
		changed = false
		for i in segs.size():
			if keep[i] == 1:
				continue
			for j in segs.size():
				if keep[j] == 1 and _touches(segs[i]["seg"], segs[j]["seg"], reach):
					keep[i] = 1
					changed = true
					break
	var out: Array[Vector4] = []
	for i in segs.size():
		if keep[i] == 1:
			out.append(segs[i]["seg"])
	return out


static func _touches(a: Vector4, b: Vector4, reach: float) -> bool:
	var a0 := Vector2(a.x, a.y)
	var a1 := Vector2(a.z, a.w)
	var b0 := Vector2(b.x, b.y)
	var b1 := Vector2(b.z, b.w)
	return minf(minf(_seg_dist(a0, b0, b1), _seg_dist(a1, b0, b1)), minf(_seg_dist(b0, a0, a1), _seg_dist(b1, a0, a1))) <= reach


static func _seg_dist(q: Vector2, a: Vector2, b: Vector2) -> float:
	return q.distance_to(Geometry2D.get_closest_point_to_segment(q, a, b))
