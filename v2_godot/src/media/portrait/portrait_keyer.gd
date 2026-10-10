class_name PortraitKeyer
extends RefCounted
## Removes the flat key-colour background of a generated token (the model cannot draw transparency): the key colour is
## the median of the border ring, a flood fill from the ring takes the background and its cast shadows, enclosed
## key-colour holes go too, and a thin edge band is un-mixed and despilled. Image and PackedByteArray only: any thread.

const RING := 4
## Share of the ring that must match the key colour; below it the background is not flat and the keyer refuses.
const MIN_UNIFORM := 0.85
const BAND := 2
const MAX_BAND := 6
## A pixel this tinted by the key's hue (see _tint) is part of a blurred edge.
const TINT_MIN := 0.08
const DESPILL_RANGE := 8
## Beyond the edge band only a light tint is spill; a stronger one is the art's own colour.
const SPILL_MAX := 0.35
## Floor of the colour-to-alpha denominators: noise on a key channel near 0 or 255 must not read as opacity.
const DEN_MIN := 64.0
## A shadow pixel is the key colour scaled by s, off that line by at most this share of |key|.
const SHADOW_RESIDUAL := 0.10
## Enclosed key-colour regions at least this big (px) are background seen through a gap (between an arm and the body).
const MIN_HOLE := 16
const DEFAULT_TOLERANCE := 0.16
const MIN_TOLERANCE := 0.05
const MAX_TOLERANCE := 0.40


## {tolerance, shadows, holes} as the DM's re-key controls send them.
static func default_params() -> Dictionary:
	return {"tolerance": DEFAULT_TOLERANCE, "shadows": true, "holes": true}


## {ok, error, image (RGBA8, same size), key: Color, uniform, removed_share, warning}.
static func key_out(src: Image, params: Dictionary = {}) -> Dictionary:
	var hard := clampf(float(params.get("tolerance", DEFAULT_TOLERANCE)), MIN_TOLERANCE, MAX_TOLERANCE)
	var shadows := bool(params.get("shadows", true))
	var holes := bool(params.get("holes", true))
	if src == null or src.is_empty():
		return {"ok": false, "error": "There is no image to key."}
	var img: Image = src.duplicate()
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	if w < RING * 4 or h < RING * 4:
		return {"ok": false, "error": "The image is too small to key (%d×%d)." % [w, h]}
	var n := w * h
	var d := img.get_data()
	var ring := PackedInt32Array()
	var rs := PackedInt32Array()
	var gs := PackedInt32Array()
	var bs := PackedInt32Array()
	for y in h:
		for x in w:
			if x < RING or y < RING or x >= w - RING or y >= h - RING:
				var o := (y * w + x) * 4
				rs.append(d[o])
				gs.append(d[o + 1])
				bs.append(d[o + 2])
				ring.append(y * w + x)
	rs.sort()
	gs.sort()
	bs.sort()
	var m := rs.size() >> 1
	var key := Vector3(rs[m], gs[m], bs[m])
	var key_color := Color8(int(key.x), int(key.y), int(key.z))
	var near := 0
	for i in ring:
		if _c2a(d, i * 4, key) <= hard:
			near += 1
	var uniform := float(near) / maxf(1.0, ring.size())
	if uniform < MIN_UNIFORM:
		return {"ok": false, "key": key_color, "uniform": uniform,
			"error": "The background is not one flat colour (%d%% of the border matches), so it cannot be removed here. Generate the image again." % roundi(uniform * 100.0)}
	var bg := PackedByteArray()
	bg.resize(n)
	var queue := PackedInt32Array()
	queue.resize(n)
	var tail := 0
	for i in ring:
		if bg[i] == 0 and _is_bg(d, i * 4, key, hard, shadows):
			bg[i] = 1
			queue[tail] = i
			tail += 1
	var head := 0
	while head < tail:
		var p := queue[head]
		head += 1
		var x := p % w
		if x > 0 and bg[p - 1] == 0 and _is_bg(d, (p - 1) * 4, key, hard, shadows):
			bg[p - 1] = 1
			queue[tail] = p - 1
			tail += 1
		if x < w - 1 and bg[p + 1] == 0 and _is_bg(d, (p + 1) * 4, key, hard, shadows):
			bg[p + 1] = 1
			queue[tail] = p + 1
			tail += 1
		if p >= w and bg[p - w] == 0 and _is_bg(d, (p - w) * 4, key, hard, shadows):
			bg[p - w] = 1
			queue[tail] = p - w
			tail += 1
		if p + w < n and bg[p + w] == 0 and _is_bg(d, (p + w) * 4, key, hard, shadows):
			bg[p + w] = 1
			queue[tail] = p + w
			tail += 1
	if holes:
		tail = _remove_holes(d, bg, queue, tail, w, n, key, hard)
	var removed := tail
	_soften_edges(d, bg, queue, tail, w, n, key)
	for i in n:
		if bg[i] != 0:
			d[i * 4 + 3] = 0
	img.set_data(w, h, false, Image.FORMAT_RGBA8, d)
	var share := float(removed) / n
	var warning := ""
	if share > 0.97:
		warning = "Almost everything was removed: the figure may be the key colour. Lower the tolerance or generate again."
	elif share < 0.05:
		warning = "Almost nothing was removed: check the edges, or generate again."
	return {"ok": true, "error": "", "image": img, "key": key_color, "uniform": uniform, "removed_share": share,
		"warning": warning}


## Key-colour regions not connected to the border, at least MIN_HOLE px, join the background; returns the new tail.
static func _remove_holes(d: PackedByteArray, bg: PackedByteArray, queue: PackedInt32Array, tail: int, w: int, n: int,
		key: Vector3, hard: float) -> int:
	var seen := PackedByteArray()
	seen.resize(n)
	var comp := PackedInt32Array()
	for s0 in n:
		if bg[s0] != 0 or seen[s0] != 0 or _c2a(d, s0 * 4, key) > hard:
			continue
		comp.clear()
		comp.append(s0)
		seen[s0] = 1
		var ci := 0
		while ci < comp.size():
			var p := comp[ci]
			ci += 1
			var x := p % w
			for q in [p - 1 if x > 0 else -1, p + 1 if x < w - 1 else -1, p - w, p + w]:
				if q < 0 or q >= n or bg[q] != 0 or seen[q] != 0 or _c2a(d, q * 4, key) > hard:
					continue
				seen[q] = 1
				comp.append(q)
		if comp.size() >= MIN_HOLE:
			for p in comp:
				bg[p] = 1
				queue[tail] = p
				tail += 1
	return tail


## The BAND px next to the removed region, and up to MAX_BAND along pixels still tinted by the key (a soft or JPEG-blurred
## edge): alpha from the colour's distance to the key, colour un-mixed and despilled. Then the opaque pixels up to
## DESPILL_RANGE px in lose what is left of the key's tint (no green or magenta fringe).
static func _soften_edges(d: PackedByteArray, bg: PackedByteArray, queue: PackedInt32Array, tail: int, w: int, n: int,
		key: Vector3) -> void:
	var kc := key - Vector3.ONE * ((key.x + key.y + key.z) / 3.0)
	var seen := PackedByteArray()
	seen.resize(n)
	var in_band := PackedByteArray()
	in_band.resize(n)
	var frontier := queue.slice(0, tail)
	var band := PackedInt32Array()
	var near := PackedInt32Array()
	for r in DESPILL_RANGE:
		var next := PackedInt32Array()
		for p in frontier:
			var x := p % w
			var from_band := r == 0 or in_band[p] != 0
			for q in [p - 1 if x > 0 else -1, p + 1 if x < w - 1 else -1, p - w, p + w]:
				if q < 0 or q >= n or bg[q] != 0 or seen[q] != 0:
					continue
				seen[q] = 1
				next.append(q)
				if r < BAND or (r < MAX_BAND and from_band and _tint(d, q * 4, kc) > TINT_MIN):
					in_band[q] = 1
					band.append(q)
				else:
					near.append(q)
		frontier = next
	for q in band:
		var o := q * 4
		var a := _c2a(d, o, key)
		if a >= 0.995:
			_despill(d, o, kc)
			continue
		if a <= 0.02:
			d[o + 3] = 0
			continue
		for c in 3:
			d[o + c] = clampi(roundi((d[o + c] - key[c]) / a + key[c]), 0, 255)
		_despill(d, o, kc)
		d[o + 3] = roundi(d[o + 3] * a)
	for q in near:
		if _tint(d, q * 4, kc) < SPILL_MAX:
			_despill(d, q * 4, kc)


## How far the pixel's colour leans towards the key's hue (0 = not at all).
static func _tint(d: PackedByteArray, o: int, kc: Vector3) -> float:
	var f := Vector3(d[o], d[o + 1], d[o + 2])
	var fc := f - Vector3.ONE * ((f.x + f.y + f.z) / 3.0)
	return fc.dot(kc) / maxf(1.0, kc.dot(kc))


## Takes the key's hue out of the pixel's colour.
static func _despill(d: PackedByteArray, o: int, kc: Vector3) -> void:
	var spill := _tint(d, o, kc)
	if spill <= 0.0:
		return
	for c in 3:
		d[o + c] = clampi(roundi(d[o + c] - kc[c] * spill), 0, 255)


static func _is_bg(d: PackedByteArray, o: int, key: Vector3, hard: float, shadows: bool) -> bool:
	if _c2a(d, o, key) <= hard:
		return true
	if not shadows:
		return false
	var kk := key.dot(key)
	if kk < 900.0: # a near-black key has no shadow direction
		return false
	var p := Vector3(d[o], d[o + 1], d[o + 2])
	var sc := p.dot(key) / kk
	if sc < 0.15 or sc > 1.05:
		return false
	return (p - key * sc).length() <= SHADOW_RESIDUAL * sqrt(kk)


## GIMP's colour to alpha: the least opacity that explains the pixel as a colour blended over the key colour.
static func _c2a(d: PackedByteArray, o: int, key: Vector3) -> float:
	var a := 0.0
	for c in 3:
		var p := float(d[o + c])
		var k := key[c]
		if p > k:
			a = maxf(a, (p - k) / maxf(DEN_MIN, 255.0 - k))
		elif p < k:
			a = maxf(a, (k - p) / maxf(DEN_MIN, k))
	return a
