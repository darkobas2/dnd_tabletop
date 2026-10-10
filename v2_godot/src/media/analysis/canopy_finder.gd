class_name CanopyFinder
extends RefCounted
## Tree canopies on a battle map and the trees planted on them: deterministic, pure CPU, thread-safe.
# Canopy: a green blob >= MIN_RADIUS cells round, dark and textured or strongly textured (not lawn, bush, bank, ink).

enum { CONIFER, DECIDUOUS, SHRUB }

const PX_PER_CELL := 8.0
const MAX_PIXELS := 200000
## Crown radius in cells: smaller blobs are bushes; bigger masses are filled with several trees.
const MIN_RADIUS := 0.8
const MAX_RADIUS := 2.4
## Neighbouring crowns may overlap by 15 %.
const SPACING := 0.85
const MAX_TREES := 300
## Trunks keep this far (cells) from walls, creatures and the board edge.
const TRUNK_CLEAR := 0.35
## Share of flat dark pixels (a dungeon's void) above which the map is an interior: no trees.
const VOID_SHARE := 0.2
const BIG_WATER_CELLS := 3.0
const BANK_CELLS := 0.75
const OPEN_CELLS := 0.35
const HOLE_CELLS := 3.0
const CACHE_SIZE := 4

static var _cache: Dictionary = {}
static var _cache_order: PackedStringArray = []
static var _mutex := Mutex.new()


## Worker entry: plants trees for the grid of [param map_px] (the table's native map size) from [param image_path]
## (the map or an animated map's poster): {ok, error, analysis, trees}.
static func run(image_path: String, map_px: Vector2, cell_px: float, origin: Vector2, cols: int, rows: int,
		blocked: Dictionary, tree_seed: int) -> Dictionary:
	var an := analyze_file(image_path, map_px, cell_px)
	var k: float = an.get("k", 1.0)
	return {"ok": an.get("ok", false), "error": an.get("error", ""), "analysis": an,
		"trees": place(an, cell_px * k, origin * k, cols, rows, blocked, tree_seed)}


## analyze() of a decoded file (kept for the last few maps) plus k = decoded px per map px, or {ok: false, error}.
static func analyze_file(image_path: String, map_px: Vector2, cell_px: float) -> Dictionary:
	var key := "%s|%d|%d|%.3f|%s" % [image_path, FileAccess.get_modified_time(image_path),
		FileAccess.get_size(image_path), cell_px, str(map_px)]
	var an := _cached(key)
	if not an.is_empty():
		return an
	var r := MediaFiles.load_image_file(image_path)
	if not r["ok"]:
		return {"ok": false, "error": str(r["error"])}
	var img: Image = r["image"]
	var k := float(img.get_width()) / map_px.x if map_px.x > 0.0 else 1.0
	an = analyze(img, cell_px * k, true)
	an["k"] = k
	an["error"] = ""
	_store(key, an)
	return an


## Seed of a map's trees: its file name, so every machine plants the same forest.
static func seed_for(map_path: String) -> int:
	return map_path.get_file().hash()


## The canopy mask of [param src] at PX_PER_CELL px per cell ([param cell_px] in src pixels; [param consume]: src
## may be scaled in place): {ok, w, h, scale (working px per src px), mask, dist (cells to the canopy edge), rgb,
## interior, canopy_share, ms}.
static func analyze(src: Image, cell_px: float, consume: bool = false) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	if src == null or src.is_empty() or cell_px <= 0.0:
		return {"ok": false}
	var src_w := src.get_width()
	var work := _scaled(src if consume else src.duplicate() as Image, cell_px)
	var w := work.get_width()
	var h := work.get_height()
	var n := w * h
	var s := float(w) / float(src_w)
	var pc := cell_px * s
	var rgb := work.get_data()
	var lum := PackedFloat32Array()
	var lum2 := PackedFloat32Array()
	var g1 := PackedFloat32Array()
	var g2 := PackedFloat32Array()
	var wat := PackedFloat32Array()
	for arr: PackedFloat32Array in [lum, lum2, g1, g2, wat]:
		arr.resize(n)
	for i in n:
		var o := i * 3
		var r := rgb[o] / 255.0
		var g := rgb[o + 1] / 255.0
		var b := rgb[o + 2] / 255.0
		var mx := maxf(r, maxf(g, b))
		var d := mx - minf(r, minf(g, b))
		var sat := 0.0 if mx <= 0.0 else d / mx
		var hue := 0.0
		if d > 0.00001:
			if mx == r:
				hue = fposmod((g - b) / d, 6.0)
			elif mx == g:
				hue = (b - r) / d + 2.0
			else:
				hue = (r - g) / d + 4.0
			hue *= 60.0
		var l := 0.299 * r + 0.587 * g + 0.114 * b
		lum[i] = l
		lum2[i] = l * l
		# the living map's water membership: dark saturated blue is shaded foliage, not water
		var wm := smoothstep(150.0, 165.0, hue) * (1.0 - smoothstep(240.0, 255.0, hue)) \
			* smoothstep(0.10, 0.20, sat) * smoothstep(0.28, 0.42, mx)
		wat[i] = wm * (1.0 - smoothstep(0.45, 0.65, sat) * (1.0 - smoothstep(0.35, 0.50, mx)))
		var not_blue := 1.0 - smoothstep(190.0, 210.0, hue)
		var warm := smoothstep(48.0, 62.0, hue)
		# foliage is painted in cooler greens than grass; warm greens count only when deeply shaded
		var cool := smoothstep(78.0, 95.0, hue) * not_blue
		var warm_dark := warm * (1.0 - smoothstep(78.0, 95.0, hue)) * (1.0 - smoothstep(0.22, 0.32, l))
		g1[i] = maxf(cool, warm_dark) * smoothstep(0.12, 0.22, sat) * smoothstep(0.05, 0.10, l)
		g2[i] = warm * not_blue * smoothstep(0.15, 0.25, sat)
	var r1 := maxi(1, roundi(pc / 8.0))
	var r2 := maxi(1, roundi(pc / 4.0))
	var r3 := maxi(1, roundi(pc * 3.0 / 8.0))
	var m1 := _box(lum, w, h, r1)
	var m2 := _box(lum2, w, h, r1)
	var sd := PackedFloat32Array()
	sd.resize(n)
	for i in n:
		sd[i] = sqrt(maxf(m2[i] - m1[i] * m1[i], 0.0))
	var tex := _box(sd, w, h, r2)
	var lm := _box(lum, w, h, r2)
	var b1 := _box(g1, w, h, r2)
	var b2 := _box(g2, w, h, r2)
	var tex3 := _box(sd, w, h, r3)
	var lm3 := _box(lum, w, h, r3)
	var flat_dark := 0
	for i in n:
		if tex3[i] < 0.012 and lm3[i] < 0.3:
			flat_dark += 1
	var water := _threshold(_box(wat, w, h, r1), 0.5)
	var banks := _banks(water, w, h, pc)
	var mask := PackedByteArray()
	mask.resize(n)
	for i in n:
		if water[i] == 1 or banks[i] == 1:
			continue
		var c1 := b1[i] * (1.0 - smoothstep(0.50, 0.62, lm[i])) * smoothstep(0.03, 0.05, tex[i])
		var c2 := b2[i] * smoothstep(0.07, 0.095, tex[i])
		if maxf(c1, c2) > 0.5:
			mask[i] = 1
	var rad := OPEN_CELLS * pc
	mask = _dilate(_erode(mask, w, h, rad), w, h, rad)
	mask = _erode(_dilate(mask, w, h, rad), w, h, rad)
	_fill_holes(mask, w, h, HOLE_CELLS * pc * pc)
	var dist := _distance(mask, w, h, 1, false) # crowns stay on the map
	var share := 0
	for i in n:
		dist[i] /= pc
		share += mask[i]
	return {"ok": true, "w": w, "h": h, "scale": s, "mask": mask, "dist": dist, "rgb": rgb,
		"interior": float(flat_dark) / n > VOID_SHARE, "canopy_share": float(share) / n,
		"ms": (Time.get_ticks_usec() - t0) / 1000.0}


## Trees on [param an] (analyze()) for a grid in the analysed image's pixels, largest canopies first: a round canopy
## gets one tree at its centre, a forest is filled with crowns that keep SPACING. Trunks stay off [param blocked]
## cells (Vector2i -> true: walls). Entries: {pos (cells), radius, species, color (sRGB), yaw, tall}.
static func place(an: Dictionary, cell_px: float, origin: Vector2, cols: int, rows: int, blocked: Dictionary,
		tree_seed: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not an.get("ok", false) or an.get("interior", false) or cell_px <= 0.0:
		return out
	var w: int = an["w"]
	var h: int = an["h"]
	var s: float = an["scale"]
	var dist: PackedFloat32Array = an["dist"]
	var rng := RandomNumberGenerator.new()
	rng.seed = tree_seed
	const STEP := 0.05
	var nb := ceili((MAX_RADIUS + 1.0 - MIN_RADIUS) / STEP) + 1
	var buckets: Array[PackedInt32Array] = []
	buckets.resize(nb)
	for y in range(0, h, 2):
		for x in range(0, w, 2):
			var i := y * w + x
			if dist[i] >= MIN_RADIUS:
				var key := minf(dist[i], MAX_RADIUS) + rng.randf() * 0.4
				buckets[clampi(int((key - MIN_RADIUS) / STEP), 0, nb - 1)].append(i)
	var hash_cell := MAX_RADIUS * 2.0
	var near := {}
	for b in range(nb - 1, -1, -1):
		var cand := buckets[b]
		for j in range(cand.size() - 1, 0, -1):
			var k := rng.randi_range(0, j)
			var tmp := cand[j]
			cand[j] = cand[k]
			cand[k] = tmp
		for i in cand:
			var r := minf(dist[i], MAX_RADIUS) * rng.randf_range(0.85, 1.0)
			var x := i % w
			@warning_ignore("integer_division")
			var y := i / w
			var c := (Vector2((x + 0.5) / s, (y + 0.5) / s) - origin) / cell_px
			if c.x < TRUNK_CLEAR or c.y < TRUNK_CLEAR or c.x > cols - TRUNK_CLEAR or c.y > rows - TRUNK_CLEAR:
				continue
			if _blocked_near(blocked, c, TRUNK_CLEAR) or _crowded(out, near, c, r, hash_cell):
				continue
			var hc := Vector2i(floori(c.x / hash_cell), floori(c.y / hash_cell))
			var ids: PackedInt32Array = near.get(hc, PackedInt32Array())
			ids.append(out.size())
			near[hc] = ids
			out.append({"pos": c, "radius": r})
			if out.size() >= MAX_TREES:
				break
		if out.size() >= MAX_TREES:
			break
	for t in out:
		_dress(t, an, cell_px, origin, tree_seed)
	return out


## Colour under the crown (its lit half: ink lines and shade would make the tree too dark), species and the
## per-tree variation, seeded by the tree's place so it keeps its look when a wall elsewhere moves other trees.
static func _dress(t: Dictionary, an: Dictionary, cell_px: float, origin: Vector2, tree_seed: int) -> void:
	var w: int = an["w"]
	var h: int = an["h"]
	var s: float = an["scale"]
	var rgb: PackedByteArray = an["rgb"]
	var mask: PackedByteArray = an["mask"]
	var c: Vector2 = t["pos"]
	var r: float = t["radius"]
	var rng := RandomNumberGenerator.new()
	rng.seed = ("%d|%d|%d" % [tree_seed, roundi(c.x * 100.0), roundi(c.y * 100.0)]).hash()
	var px := (c * cell_px + origin) * s
	var pr := r * cell_px * s
	var lums := PackedFloat32Array()
	var idx := PackedInt32Array()
	for y in range(maxi(0, floori(px.y - pr)), mini(h, ceili(px.y + pr) + 1), 2):
		for x in range(maxi(0, floori(px.x - pr)), mini(w, ceili(px.x + pr) + 1), 2):
			var i := y * w + x
			if mask[i] == 1 and Vector2(x + 0.5, y + 0.5).distance_squared_to(px) <= pr * pr:
				idx.append(i)
				lums.append(0.299 * rgb[i * 3] + 0.587 * rgb[i * 3 + 1] + 0.114 * rgb[i * 3 + 2])
	var col := Color(0.25, 0.42, 0.24)
	if not idx.is_empty():
		var sorted := lums.duplicate()
		sorted.sort()
		var median := sorted[floori(sorted.size() * 0.5)]
		var sum := Vector3.ZERO
		var count := 0
		for k in idx.size():
			if lums[k] >= median:
				var i := idx[k]
				sum += Vector3(rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2])
				count += 1
		sum /= 255.0 * count
		col = Color(sum.x, sum.y, sum.z)
	col = Color.from_hsv(col.h + rng.randf_range(-0.012, 0.012), clampf(col.s * 1.1, 0.0, 1.0),
		clampf(col.v * rng.randf_range(0.94, 1.1), 0.08, 0.95))
	var cool := smoothstep(0.26, 0.36, col.h) * (1.0 - smoothstep(0.52, 0.58, col.h)) * (1.0 - smoothstep(0.35, 0.6, col.v))
	var species := DECIDUOUS
	if r < 1.0 and rng.randf() < 0.55:
		species = SHRUB
	elif rng.randf() < (0.12 + 0.33 * cool) * (1.0 - 0.7 * smoothstep(1.5, 2.3, r)): # the biggest crowns are broadleaf
		species = CONIFER
	t["species"] = species
	t["color"] = col
	t["yaw"] = rng.randf() * TAU
	t["tall"] = rng.randf_range(0.88, 1.12)


static func _blocked_near(blocked: Dictionary, c: Vector2, rad: float) -> bool:
	if blocked.is_empty():
		return false
	for y in range(floori(c.y - rad), floori(c.y + rad) + 1):
		for x in range(floori(c.x - rad), floori(c.x + rad) + 1):
			if blocked.has(Vector2i(x, y)):
				return true
	return false


static func _crowded(trees: Array[Dictionary], near: Dictionary, c: Vector2, r: float, hash_cell: float) -> bool:
	var hc := Vector2i(floori(c.x / hash_cell), floori(c.y / hash_cell))
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var bucket: Variant = near.get(hc + Vector2i(dx, dy))
			if bucket == null:
				continue
			for k in (bucket as PackedInt32Array):
				var o: Dictionary = trees[k]
				var lim := (r + float(o["radius"])) * SPACING
				if c.distance_squared_to(o["pos"]) < lim * lim:
					return true
	return false


## [param work] as RGB8 at about PX_PER_CELL px per cell (never upscaled, at most MAX_PIXELS).
static func _scaled(work: Image, cell_px: float) -> Image:
	if work.is_compressed():
		work.decompress()
	if work.get_format() != Image.FORMAT_RGB8:
		work.convert(Image.FORMAT_RGB8)
	var sw := work.get_width()
	var sh := work.get_height()
	var scale := minf(1.0, minf(PX_PER_CELL / cell_px, sqrt(float(MAX_PIXELS) / float(sw * sh))))
	if scale < 1.0:
		var tw := maxi(1, roundi(sw * scale))
		var th := maxi(1, roundi(sh * scale))
		while work.get_width() >= tw * 2 and work.get_height() >= th * 2:
			work.shrink_x2()
		work.resize(tw, th, Image.INTERPOLATE_BILINEAR)
	return work


## Mean over a (2r+1)² window (the part inside the image).
static func _box(src: PackedFloat32Array, w: int, h: int, r: int) -> PackedFloat32Array:
	var tmp := PackedFloat32Array()
	tmp.resize(w * h)
	for y in h:
		var row := y * w
		var acc := 0.0
		for x in mini(r, w - 1) + 1:
			acc += src[row + x]
		for x in w:
			tmp[row + x] = acc / (mini(x + r, w - 1) - maxi(x - r, 0) + 1)
			if x + r + 1 < w:
				acc += src[row + x + r + 1]
			if x - r >= 0:
				acc -= src[row + x - r]
	var out := PackedFloat32Array()
	out.resize(w * h)
	for x in w:
		var acc := 0.0
		for y in mini(r, h - 1) + 1:
			acc += tmp[y * w + x]
		for y in h:
			out[y * w + x] = acc / (mini(y + r, h - 1) - maxi(y - r, 0) + 1)
			if y + r + 1 < h:
				acc += tmp[(y + r + 1) * w + x]
			if y - r >= 0:
				acc -= tmp[(y - r) * w + x]
	return out


static func _threshold(src: PackedFloat32Array, t: float) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(src.size())
	for i in src.size():
		if src[i] > t:
			out[i] = 1
	return out


## Land within BANK_CELLS of a big water body (its shaded banks look like dark foliage).
static func _banks(water: PackedByteArray, w: int, h: int, pc: float) -> PackedByteArray:
	var big := PackedByteArray()
	big.resize(w * h)
	var seen := PackedByteArray()
	seen.resize(w * h)
	var any := false
	for start in w * h:
		if water[start] == 1 and seen[start] == 0:
			var members := _flood(water, w, h, start, seen)
			if members.size() >= BIG_WATER_CELLS * pc * pc:
				any = true
				for i in members:
					big[i] = 1
	return _dilate(big, w, h, BANK_CELLS * pc) if any else big


## Gaps smaller than [param max_px] inside the mask (a trunk, a sunlit patch of leaves) become canopy.
static func _fill_holes(m: PackedByteArray, w: int, h: int, max_px: float) -> void:
	var seen := PackedByteArray()
	seen.resize(w * h)
	for start in w * h:
		if m[start] == 0 and seen[start] == 0:
			var members := _flood(m, w, h, start, seen)
			if members.size() < max_px:
				for i in members:
					m[i] = 1


## The 4-connected region of [param m]'s value at [param start] (marked in [param seen]).
static func _flood(m: PackedByteArray, w: int, h: int, start: int, seen: PackedByteArray) -> PackedInt32Array:
	var v := m[start]
	var members := PackedInt32Array([start])
	seen[start] = 1
	var head := 0
	while head < members.size():
		var i := members[head]
		head += 1
		var x := i % w
		if x > 0 and m[i - 1] == v and seen[i - 1] == 0:
			seen[i - 1] = 1
			members.append(i - 1)
		if x < w - 1 and m[i + 1] == v and seen[i + 1] == 0:
			seen[i + 1] = 1
			members.append(i + 1)
		if i >= w and m[i - w] == v and seen[i - w] == 0:
			seen[i - w] = 1
			members.append(i - w)
		if i + w < w * h and m[i + w] == v and seen[i + w] == 0:
			seen[i + w] = 1
			members.append(i + w)
	return members


static func _erode(m: PackedByteArray, w: int, h: int, r: float) -> PackedByteArray:
	var d := _distance(m, w, h, 1)
	var out := PackedByteArray()
	out.resize(m.size())
	for i in m.size():
		if d[i] > r:
			out[i] = 1
	return out


static func _dilate(m: PackedByteArray, w: int, h: int, r: float) -> PackedByteArray:
	var d := _distance(m, w, h, 0)
	var out := PackedByteArray()
	out.resize(m.size())
	for i in m.size():
		if m[i] == 1 or d[i] <= r:
			out[i] = 1
	return out


## Chamfer (1, √2) distance in px from each pixel equal to [param fg] to the nearest pixel that is not (0 for
## those); beyond the image counts as [param fg] unless [param edge_fg] is false.
static func _distance(m: PackedByteArray, w: int, h: int, fg: int, edge_fg: bool = true) -> PackedFloat32Array:
	const BIG := 1e9
	const DIAG := 1.41421356
	var d := PackedFloat32Array()
	d.resize(w * h)
	for y in h:
		for x in w:
			var i := y * w + x
			if m[i] != fg:
				d[i] = 0.0
			elif not edge_fg and (x == 0 or y == 0 or x == w - 1 or y == h - 1):
				d[i] = 1.0
			else:
				d[i] = BIG
	for y in h:
		var row := y * w
		for x in w:
			var i := row + x
			var v := d[i]
			if v == 0.0:
				continue
			if x > 0:
				v = minf(v, d[i - 1] + 1.0)
			if y > 0:
				v = minf(v, d[i - w] + 1.0)
				if x > 0:
					v = minf(v, d[i - w - 1] + DIAG)
				if x < w - 1:
					v = minf(v, d[i - w + 1] + DIAG)
			d[i] = v
	for y in range(h - 1, -1, -1):
		var row := y * w
		for x in range(w - 1, -1, -1):
			var i := row + x
			var v := d[i]
			if v == 0.0:
				continue
			if x < w - 1:
				v = minf(v, d[i + 1] + 1.0)
			if y < h - 1:
				v = minf(v, d[i + w] + 1.0)
				if x < w - 1:
					v = minf(v, d[i + w + 1] + DIAG)
				if x > 0:
					v = minf(v, d[i + w - 1] + DIAG)
			d[i] = v
	return d


static func _cached(key: String) -> Dictionary:
	_mutex.lock()
	var an: Dictionary = _cache.get(key, {})
	_mutex.unlock()
	return an


static func _store(key: String, an: Dictionary) -> void:
	_mutex.lock()
	_cache[key] = an
	_cache_order.append(key)
	while _cache_order.size() > CACHE_SIZE:
		_cache.erase(_cache_order[0])
		_cache_order.remove_at(0)
	_mutex.unlock()
