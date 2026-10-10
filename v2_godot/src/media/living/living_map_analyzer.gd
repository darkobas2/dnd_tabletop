class_name LivingMapAnalyzer
extends RefCounted
## Colour analysis of a battle map for the living map: an RGBA8 mask (R water, G fire, B foliage, A arcane glow)
## cached per map in user://living_maps (never beside the map: the scanner would list a PNG there), plus grid-dependent
## fire hotspots and particle points. Pure CPU and thread-safe: run prepare() through Media.run_async.

const ALGO_VERSION := 2
const DEFAULT_LONG_SIDE := 256
const DEFAULT_CACHE_DIR := "user://living_maps"
const NOISE_SIZE := 256
const NOISE_FILE := "noise_v2.png"
const MAX_HOTSPOTS := 32
const MAX_POINTS := 4000
const DEFAULT_FLOW := Vector2(0.1, 0.04)   ## cells/s when there is too little water to tell
const POND_FLOW := 0.08    ## cells/s drift of round water bodies
const RIVER_FLOW := 0.4    ## cells/s along clearly elongated water (rivers, streams)


## Worker entry point: {ok, error, cached, mask, coverage, derived, noise?, ms}. [param src_path] "" = no image yet
## (a video map without a poster); [param cache_dir] must be absolute (globalize on the main thread).
static func prepare(src_path: String, cache_dir: String, map_size: Vector2, grid: Vector2, want_noise: bool) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var out := {"ok": true, "error": "", "cached": false, "mask": null, "coverage": {}, "derived": empty_derived()}
	if want_noise:
		out["noise"] = load_or_make_noise(cache_dir)
	if src_path.is_empty():
		return out
	var key := cache_key(src_path)
	var cached := load_cached(cache_dir, key)
	var mask: Image
	if cached.get("ok", false):
		mask = cached.mask
		out.coverage = cached.coverage
		out.cached = true
	else:
		var r := MediaFiles.load_image_file(src_path)
		if not r.ok:
			out.ok = false
			out.error = r.error
			return out
		var c := classify(r.image)
		mask = c.mask
		out.coverage = c.coverage
		save_cached(cache_dir, key, mask, c.coverage)
	out.mask = mask
	out.derived = derive(mask, map_size, grid)
	out["ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	return out


static func cache_key(src_path: String) -> String:
	return ("%s|%d|%d|v%d|%d" % [src_path, FileAccess.get_modified_time(src_path), FileAccess.get_size(src_path),
		ALGO_VERSION, DEFAULT_LONG_SIDE]).md5_text()


## point_cells = grid cells each emission point stands for; water_flow in cells/s.
static func empty_derived() -> Dictionary:
	return {"hotspots": [], "fire_points": PackedVector2Array(), "foliage_points": PackedVector2Array(),
		"water_points": PackedVector2Array(), "point_cells": 0.0, "water_flow": DEFAULT_FLOW}


## Soft HSV memberships, no hard thresholds; fire also needs an emissive look (LivingFireGate): {mask, mask_size,
## coverage, ms}.
static func classify(src: Image, long_side: int = DEFAULT_LONG_SIDE) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var img: Image = src.duplicate()
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGB8)
	var k := float(long_side) / float(maxi(img.get_width(), img.get_height()))
	var w := maxi(1, roundi(img.get_width() * k))
	var h := maxi(1, roundi(img.get_height() * k))
	# 2x2 box downsample, then one bilinear step: no aliasing on 6k+ maps. The fire gate also gets the map at twice
	# that size, where a torch's bright core is still a few pixels.
	while img.get_width() >= w * 4 and img.get_height() >= h * 4:
		img.shrink_x2()
	var fine: Image = img.duplicate()
	fine.resize(w * 2, h * 2, Image.INTERPOLATE_BILINEAR)
	while img.get_width() >= w * 2 and img.get_height() >= h * 2:
		img.shrink_x2()
	img.resize(w, h, Image.INTERPOLATE_BILINEAR)

	var px := img.get_data()
	var n := w * h
	var out := PackedByteArray()
	out.resize(n * 4)
	var glow_b := PackedByteArray()
	glow_b.resize(n)
	var fire_raw := PackedFloat32Array()
	fire_raw.resize(n)
	var cov_w := 0.0
	var cov_f := 0.0
	var cov_l := 0.0
	var cov_g := 0.0
	for i in n:
		var o := i * 3
		var r: float = px[o] / 255.0
		var g: float = px[o + 1] / 255.0
		var b: float = px[o + 2] / 255.0
		var mx := maxf(r, maxf(g, b))
		var d := mx - minf(r, minf(g, b))
		var v := mx
		var s := 0.0 if mx <= 0.0 else d / mx
		var hue := 0.0
		if d > 0.00001:
			if mx == r:
				hue = fposmod((g - b) / d, 6.0)
			elif mx == g:
				hue = (b - r) / d + 2.0
			else:
				hue = (r - g) / d + 4.0
			hue *= 60.0
		var water := smoothstep(150.0, 165.0, hue) * (1.0 - smoothstep(240.0, 255.0, hue)) \
			* smoothstep(0.10, 0.20, s) * smoothstep(0.28, 0.42, v)
		# Dark, very saturated blue is navy floors or shaded foliage, not water.
		water *= 1.0 - smoothstep(0.45, 0.65, s) * (1.0 - smoothstep(0.35, 0.50, v))
		var fire_hue := maxf(1.0 - smoothstep(38.0, 55.0, hue), smoothstep(335.0, 350.0, hue))
		var fire := fire_hue * smoothstep(0.45, 0.65, s) * smoothstep(0.62, 0.80, v)
		var fol := smoothstep(62.0, 78.0, hue) * (1.0 - smoothstep(150.0, 165.0, hue)) \
			* smoothstep(0.15, 0.28, s) * smoothstep(0.08, 0.18, v)
		fol *= 1.0 - water
		var glow := (1.0 - fire_hue) * smoothstep(0.35, 0.55, s) * smoothstep(0.85, 0.97, v)
		# White foam/rapids join the water in pass 2, only next to water.
		var foam := (1.0 - smoothstep(0.10, 0.22, s)) * smoothstep(0.72, 0.88, v)
		var q := i * 4
		out[q] = int(water * 255.0)
		fire_raw[i] = fire
		out[q + 2] = int(fol * 255.0)
		out[q + 3] = int(foam * 255.0)   # foam for now; replaced by glow below
		glow_b[i] = int(glow * 255.0)
		cov_w += water
		cov_l += fol
		cov_g += glow
	var gate := LivingFireGate.gate(img, fine, fire_raw)
	for i in n:
		var f := fire_raw[i] * gate[i]
		out[i * 4 + 1] = int(f * 255.0)
		cov_f += f

	# Pass 2: a blurred copy (resize down/up = cheap blur) for the foam adjacency; alpha becomes glow.
	var blur := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, out)
	blur.resize(maxi(1, int(w / 4.0)), maxi(1, int(h / 4.0)), Image.INTERPOLATE_BILINEAR)
	blur.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var bd := blur.get_data()
	for i in n:
		var q := i * 4
		var near_water := smoothstep(0.08, 0.30, bd[q] / 255.0)
		out[q] = maxi(out[q], int(out[q + 3] * near_water))
		out[q + 3] = glow_b[i]
	var mask := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, out)
	# Soften the edges (1/2 down + up) for smooth shorelines under bilinear sampling.
	mask.resize(maxi(1, int(w / 2.0)), maxi(1, int(h / 2.0)), Image.INTERPOLATE_BILINEAR)
	mask.resize(w, h, Image.INTERPOLATE_BILINEAR)
	return {"mask": mask, "mask_size": Vector2i(w, h),
		"coverage": {"water": cov_w / n, "fire": cov_f / n, "foliage": cov_l / n, "glow": cov_g / n},
		"ms": (Time.get_ticks_usec() - t0) / 1000.0}


## Grid-dependent data in map pixels: fire hotspots ({pos, weight, radius} per ~3x3-cell tile, strongest first),
## stratified emission points and the water flow.
static func derive(mask: Image, map_size: Vector2, grid: Vector2) -> Dictionary:
	var res := empty_derived()
	if mask == null or mask.is_empty() or map_size.x <= 0.0 or map_size.y <= 0.0:
		return res
	var w := mask.get_width()
	var h := mask.get_height()
	var md := mask.get_data()
	var tile_px := maxi(2, roundi(3.0 * float(w) / maxf(1.0, grid.x)))
	var sx := map_size.x / float(w)
	var sy := map_size.y / float(h)
	var hotspots: Array[Dictionary] = []
	var ty := 0
	while ty < h:
		var tx := 0
		while tx < w:
			var sum := 0.0
			var cx := 0.0
			var cy := 0.0
			for y in range(ty, mini(ty + tile_px, h)):
				for x in range(tx, mini(tx + tile_px, w)):
					var f := md[(y * w + x) * 4 + 1] / 255.0
					if f > 0.25:
						sum += f
						cx += f * x
						cy += f * y
			if sum >= 2.0:   # about two fully lit mask texels
				hotspots.append({"pos": Vector2((cx / sum + 0.5) * sx, (cy / sum + 0.5) * sy), "weight": sum,
					"radius": sqrt(sum / PI) * sx})
			tx += tile_px
		ty += tile_px
	hotspots.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.weight > b.weight)
	if hotspots.size() > MAX_HOTSPOTS:
		hotspots.resize(MAX_HOTSPOTS)
	var fire_pts := PackedVector2Array()
	var fol_pts := PackedVector2Array()
	var water_pts := PackedVector2Array()
	var step := maxi(1, roundi(sqrt(float(w * h) / float(MAX_POINTS))))
	for y in range(0, h, step):
		for x in range(0, w, step):
			var q := (y * w + x) * 4
			var p := Vector2((x + 0.5) * sx, (y + 0.5) * sy)
			if md[q + 1] > 128:
				fire_pts.append(p)
			if md[q + 2] > 160:
				fol_pts.append(p)
			if md[q] > 160:
				water_pts.append(p)
	res.hotspots = hotspots
	res.fire_points = fire_pts
	res.foliage_points = fol_pts
	res.water_points = water_pts
	var cell_px := map_size.x / maxf(1.0, grid.x)
	res.point_cells = step * sx * step * sy / (cell_px * cell_px)
	res.water_flow = water_flow(water_pts, cell_px)
	return res


## Rivers flow along their length: the long axis of the water points' spread, faster the more elongated (cells/s).
static func water_flow(pts: PackedVector2Array, cell_px: float) -> Vector2:
	if pts.size() < 24:
		return DEFAULT_FLOW
	var mean := Vector2.ZERO
	for p in pts:
		mean += p
	mean /= pts.size()
	var cxx := 0.0
	var cyy := 0.0
	var cxy := 0.0
	for p in pts:
		var d := p - mean
		cxx += d.x * d.x
		cyy += d.y * d.y
		cxy += d.x * d.y
	var half := (cxx - cyy) * 0.5
	var root := sqrt(half * half + cxy * cxy)
	var big := (cxx + cyy) * 0.5 + root
	var small := maxf((cxx + cyy) * 0.5 - root, 1e-6 * cell_px * cell_px)
	var axis := Vector2.from_angle(0.5 * atan2(2.0 * cxy, cxx - cyy))
	if axis.dot(Vector2(1.0, 1.25)) < 0.0:   # either way along the axis: pick right / down
		axis = -axis
	var river := clampf((sqrt(big / small) - 1.8) / 2.5, 0.0, 1.0)
	return axis * lerpf(POND_FLOW, RIVER_FLOW, river)


## {ok, mask, coverage}; {ok: false} when missing or unreadable.
static func load_cached(cache_dir: String, key: String) -> Dictionary:
	var png := cache_dir.path_join(key + ".png")
	var js := cache_dir.path_join(key + ".json")
	if not FileAccess.file_exists(png) or not FileAccess.file_exists(js):
		return {"ok": false}
	var meta: Variant = JSON.parse_string(FileAccess.get_file_as_string(js))
	if not meta is Dictionary or int(meta.get("version", 0)) != ALGO_VERSION:
		return {"ok": false}
	var mask := Image.load_from_file(png)
	if mask == null or mask.is_empty():
		return {"ok": false}
	if mask.get_format() != Image.FORMAT_RGBA8:
		mask.convert(Image.FORMAT_RGBA8)
	return {"ok": true, "mask": mask, "coverage": meta.get("coverage", {})}


static func save_cached(cache_dir: String, key: String, mask: Image, coverage: Dictionary) -> void:
	if DirAccess.make_dir_recursive_absolute(cache_dir) != OK:
		return
	var png := cache_dir.path_join(key + ".png")
	var js := cache_dir.path_join(key + ".json")
	if mask.save_png(png + ".tmp") != OK:
		return
	DirAccess.rename_absolute(png + ".tmp", png)
	var f := FileAccess.open(js + ".tmp", FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"version": ALGO_VERSION, "coverage": coverage,
		"mask_size": [mask.get_width(), mask.get_height()]}, "\t", true, true))
	f.close()
	DirAccess.rename_absolute(js + ".tmp", js)


## The shared tileable noise (make_noise_image), cached; mipmapped for the shader.
static func load_or_make_noise(cache_dir: String) -> Image:
	var p := cache_dir.path_join(NOISE_FILE)
	if FileAccess.file_exists(p):
		var img := Image.load_from_file(p)
		if img != null and img.get_width() == NOISE_SIZE and img.get_height() == NOISE_SIZE:
			if img.get_format() != Image.FORMAT_RGBA8:
				img.convert(Image.FORMAT_RGBA8)
			img.generate_mipmaps()
			return img
	var made := make_noise_image(NOISE_SIZE)
	if DirAccess.make_dir_recursive_absolute(cache_dir) == OK:
		var plain: Image = made.duplicate()
		plain.clear_mipmaps()
		if plain.save_png(p + ".tmp") == OK:
			DirAccess.rename_absolute(p + ".tmp", p)
	return made


## Built on periodic lattices, so it tiles without the seams of blended noise: R 4-octave gradient fbm (4 cycles per
## tile), G and B 2-octave gradient noise (8 cycles), A cellular F2-F1 (8x8 cells). Takes ~0.4 s; cached.
static func make_noise_image(size: int = NOISE_SIZE) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var chans: Array[PackedByteArray] = [_periodic_fbm(size, 4, 4, rng), _periodic_fbm(size, 8, 2, rng),
		_periodic_fbm(size, 8, 2, rng), _periodic_cells(size, 8, rng)]
	var out := PackedByteArray()
	out.resize(size * size * 4)
	for c in 4:
		var ch := chans[c]
		for p in size * size:
			out[p * 4 + c] = ch[p]
	var nimg := Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, out)
	nimg.generate_mipmaps()
	return nimg


## Gradient-noise fbm whose octave o repeats every base * 2^o lattice cells across the tile; bytes, mean 128.
static func _periodic_fbm(size: int, base: int, octaves: int, rng: RandomNumberGenerator) -> PackedByteArray:
	var acc := PackedFloat32Array()
	acc.resize(size * size)
	var amp := 1.0
	for o in octaves:
		var period := base << o
		var gx := PackedFloat32Array()
		var gy := PackedFloat32Array()
		gx.resize(period * period)
		gy.resize(period * period)
		for i in period * period:
			var ang := rng.randf() * TAU
			gx[i] = cos(ang)
			gy[i] = sin(ang)
		var k := float(period) / size
		var c0 := PackedInt32Array()
		var c1 := PackedInt32Array()
		var fr := PackedFloat32Array()
		var fd := PackedFloat32Array()
		c0.resize(size)
		c1.resize(size)
		fr.resize(size)
		fd.resize(size)
		for x in size:
			var px := (x + 0.5) * k
			var xi := int(px)
			c0[x] = xi % period
			c1[x] = (xi + 1) % period
			fr[x] = px - xi
			fd[x] = fr[x] * fr[x] * fr[x] * (fr[x] * (fr[x] * 6.0 - 15.0) + 10.0)
		for y in size:
			var y0 := c0[y] * period
			var y1 := c1[y] * period
			var fy := fr[y]
			var uy := fd[y]
			var row := y * size
			for x in size:
				var x0 := c0[x]
				var x1 := c1[x]
				var fx := fr[x]
				var n00 := gx[y0 + x0] * fx + gy[y0 + x0] * fy
				var n10 := gx[y0 + x1] * (fx - 1.0) + gy[y0 + x1] * fy
				var n01 := gx[y1 + x0] * fx + gy[y1 + x0] * (fy - 1.0)
				var n11 := gx[y1 + x1] * (fx - 1.0) + gy[y1 + x1] * (fy - 1.0)
				var ux := fd[x]
				var a := n00 + ux * (n10 - n00)
				acc[row + x] += amp * (a + uy * (n01 + ux * (n11 - n01) - a))
		amp *= 0.5
	return _to_bytes(acc, 128.0, 44.0)


## Cellular F2-F1 with one jittered point per lattice cell, wrapped across the tile edges; bytes, mean 64.
static func _periodic_cells(size: int, n: int, rng: RandomNumberGenerator) -> PackedByteArray:
	var pts := PackedVector2Array()
	for j in n:
		for i in n:
			pts.append(Vector2(i + rng.randf(), j + rng.randf()))
	var k := float(n) / size
	var vals := PackedFloat32Array()
	vals.resize(size * size)
	for y in size:
		var py := (y + 0.5) * k
		var cy := int(py)
		for x in size:
			var px := (x + 0.5) * k
			var cx := int(px)
			var f1 := 9.0
			var f2 := 9.0
			for dy in range(-1, 2):
				var iy := cy + dy
				var wy := posmod(iy, n)
				for dx in range(-1, 2):
					var ix := cx + dx
					var wx := posmod(ix, n)
					var q := pts[wy * n + wx]
					var ddx := q.x + (ix - wx) - px
					var ddy := q.y + (iy - wy) - py
					var d := sqrt(ddx * ddx + ddy * ddy)
					if d < f1:
						f2 = f1
						f1 = d
					elif d < f2:
						f2 = d
			vals[y * size + x] = f2 - f1
	var mean := 0.0
	for v in vals:
		mean += v
	mean /= vals.size()
	var out := PackedByteArray()
	out.resize(vals.size())
	for i in vals.size():
		out[i] = clampi(roundi(vals[i] / mean * 64.0), 0, 255)
	return out


static func _to_bytes(vals: PackedFloat32Array, mid: float, sd_bytes: float) -> PackedByteArray:
	var mean := 0.0
	for v in vals:
		mean += v
	mean /= vals.size()
	var var_sum := 0.0
	for v in vals:
		var_sum += (v - mean) * (v - mean)
	var sd := maxf(sqrt(var_sum / vals.size()), 1e-6)
	var out := PackedByteArray()
	out.resize(vals.size())
	for i in vals.size():
		out[i] = clampi(roundi(mid + (vals[i] - mean) / sd * sd_bytes), 0, 255)
	return out
