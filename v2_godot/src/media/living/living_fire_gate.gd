class_name LivingFireGate
extends RefCounted
## Whether fire-coloured pixels look emissive (the living map's fire layer): near an incandescent core, or in a
## bright textured lava field. Flat painted objects (red mushroom caps, a picnic blanket, carpets, sand) do not.
## Thresholds are smoothstep ranges calibrated on the map library.

## Core: a 3x3 patch near full brightness (V) with an intense warm colour (chroma = V*S), found on the map at twice
## the mask size where a torch's core is still a few pixels; painted fills stay below.
const CORE_V := Vector2(0.86, 0.93)
const CORE_CHROMA := Vector2(0.48, 0.58)
## Flame ring (mask texels 2..4 around a core): the core must not be redder than its saturated warm pixels (hue
## degrees). A core without such a ring (a candle on a dark table) passes.
const RING_IN := 1
const RING_OUT := 4
const RING_HUE := Vector2(-2.0, 3.0)
const RING_PRESENCE := Vector2(0.04, 0.08)
## Texels around a core that count as its fire.
const SPREAD := 2
## Lava: a 5x5 warm field that is bright, saturated and textured (brightness spread), unlike a flat fill.
const LAVA_V := Vector2(0.85, 0.92)
const LAVA_S := Vector2(0.5, 0.62)
const LAVA_STD := Vector2(0.035, 0.07)


## 0..1 per texel of [param img] (RGB8). [param fine]: the same map at twice the size (resized when it is not). With
## [param fire] (fire colour per texel) cores are only searched where they can light some fire colour.
static func gate(img: Image, fine: Image, fire: PackedFloat32Array = PackedFloat32Array()) -> PackedFloat32Array:
	var w := img.get_width()
	var h := img.get_height()
	var n := w * h
	var f := fine
	if f.get_width() != w * 2 or f.get_height() != h * 2 or f.get_format() != Image.FORMAT_RGB8:
		f = fine.duplicate()
		f.convert(Image.FORMAT_RGB8)
		f.resize(w * 2, h * 2, Image.INTERPOLATE_BILINEAR)
	var px := img.get_data()
	var val := _zeros(n)
	var val2 := _zeros(n)
	var sat := _zeros(n)
	var warmth := _zeros(n)
	var flame := _zeros(n)
	var flame_hue := _zeros(n)
	var has_fire := _zeros(n)
	for i in n:
		if fire.size() != n or fire[i] > 0.0:
			has_fire[i] = 1.0
		var o := i * 3
		var r: int = px[o]
		var g: int = px[o + 1]
		var b: int = px[o + 2]
		var mx := maxi(r, maxi(g, b))
		var d := mx - mini(r, mini(g, b))
		var v := mx / 255.0
		val[i] = v
		val2[i] = v * v
		if d == 0:
			continue
		sat[i] = float(d) / mx
		var hw := _wrapped_hue(r, g, b, mx, d)
		warmth[i] = smoothstep(-35.0, -20.0, hw) * (1.0 - smoothstep(55.0, 68.0, hw))
		if hw > -35.0 and hw < 65.0 and mx >= 115 and d * 20 >= mx * 9: # S >= 0.45, V >= 0.45
			flame[i] = 1.0
			flame_hue[i] = hw
	var out := _lava(val, val2, sat, warmth, w, h)
	var t_flame := _sat(flame, w, h)
	var t_flame_hue := _sat(flame_hue, w, h)
	var t_fire := _sat(has_fire, w, h)
	var fpx := f.get_data()
	var core_v := int(CORE_V.x * 255.0)
	var core_c := int(CORE_CHROMA.x * 127.5)
	for y in h:
		for x in w:
			if _box(t_fire, w, h, x, y, SPREAD) <= 0.0:
				continue # no fire colour this core could light
			var best := 0.0
			var ring := Vector2(-1.0, 0.0)
			for fy in range(y * 2, y * 2 + 2):
				for fx in range(x * 2, x * 2 + 2):
					var c := _core(fpx, w * 2, h * 2, fx, fy, core_v, core_c)
					if c.x <= best:
						continue
					if ring.x < 0.0:
						ring = _ring(t_flame, t_flame_hue, w, h, x, y)
					var t := smoothstep(RING_PRESENCE.x, RING_PRESENCE.y, ring.x)
					best = maxf(best, c.x * ((1.0 - t) + t * smoothstep(RING_HUE.x, RING_HUE.y, c.y - ring.y)))
			if best <= 0.0:
				continue
			for yy in range(maxi(0, y - SPREAD), mini(h, y + SPREAD + 1)):
				for xx in range(maxi(0, x - SPREAD), mini(w, x + SPREAD + 1)):
					var j := yy * w + xx
					if best > out[j]:
						out[j] = best
	return out


## (strength before the ring test, mean warm hue of its 3x3 patch) of fine pixel (fx, fy); x = 0: not a core.
static func _core(px: PackedByteArray, fw: int, fh: int, fx: int, fy: int, core_v: int, core_c: int) -> Vector2:
	var o := (fy * fw + fx) * 3
	var r: int = px[o]
	var g: int = px[o + 1]
	var b: int = px[o + 2]
	var mx := maxi(r, maxi(g, b))
	var d := mx - mini(r, mini(g, b))
	if mx <= core_v or d <= core_c:
		return Vector2.ZERO
	var hc := _wrapped_hue(r, g, b, mx, d)
	var warmth := smoothstep(-35.0, -20.0, hc) * (1.0 - smoothstep(55.0, 68.0, hc))
	if warmth <= 0.0:
		return Vector2.ZERO
	var sum_v := 0
	var sum_c := 0
	var warm_n := 0
	var warm_hue := 0.0
	var n := 0
	for yy in range(maxi(0, fy - 1), mini(fh, fy + 2)):
		for xx in range(maxi(0, fx - 1), mini(fw, fx + 2)):
			var q := (yy * fw + xx) * 3
			var nr: int = px[q]
			var ng: int = px[q + 1]
			var nb: int = px[q + 2]
			var nmx := maxi(nr, maxi(ng, nb))
			var nd := nmx - mini(nr, mini(ng, nb))
			sum_v += nmx
			sum_c += nd
			n += 1
			if nd > 0 and nd * 5 >= nmx: # S >= 0.2
				var nh := _wrapped_hue(nr, ng, nb, nmx, nd)
				if nh > -35.0 and nh < 65.0:
					warm_n += 1
					warm_hue += nh
	var vb := sum_v / (255.0 * n)
	var cb := sum_c / (255.0 * n)
	if vb <= CORE_V.x or cb <= CORE_CHROMA.x:
		return Vector2.ZERO
	return Vector2(smoothstep(CORE_V.x, CORE_V.y, vb) * smoothstep(CORE_CHROMA.x, CORE_CHROMA.y, cb) * warmth,
		warm_hue / maxf(warm_n, 1.0))


## (share of flame texels, their mean hue) in the ring RING_IN..RING_OUT around texel (x, y), clamped to the image.
static func _ring(t_flame: PackedFloat64Array, t_hue: PackedFloat64Array, w: int, h: int, x: int, y: int) -> Vector2:
	var n := _box(t_flame, w, h, x, y, RING_OUT) - _box(t_flame, w, h, x, y, RING_IN)
	var hs := _box(t_hue, w, h, x, y, RING_OUT) - _box(t_hue, w, h, x, y, RING_IN)
	var area := (mini(w, x + RING_OUT + 1) - maxi(0, x - RING_OUT)) * (mini(h, y + RING_OUT + 1) - maxi(0, y - RING_OUT)) \
		- (mini(w, x + RING_IN + 1) - maxi(0, x - RING_IN)) * (mini(h, y + RING_IN + 1) - maxi(0, y - RING_IN))
	return Vector2(n / maxf(area, 1.0), hs / maxf(n, 0.001))


## Bright, saturated, textured warm fields (lava), 0..1 per texel, from per-texel V, V^2, S and warm-hue membership.
static func _lava(val: PackedFloat32Array, val2: PackedFloat32Array, sat: PackedFloat32Array,
		warmth: PackedFloat32Array, w: int, h: int) -> PackedFloat32Array:
	var t_val := _sat(val, w, h)
	var t_val2 := _sat(val2, w, h)
	var t_sat := _sat(sat, w, h)
	var out := _zeros(w * h)
	for y in h:
		var rows := mini(h, y + 3) - maxi(0, y - 2)
		for x in w:
			var i := y * w + x
			if warmth[i] <= 0.0 or val[i] < 0.6:
				continue
			var a := float((mini(w, x + 3) - maxi(0, x - 2)) * rows)
			var vm := _box(t_val, w, h, x, y, 2) / a
			if vm <= LAVA_V.x:
				continue
			var spread := sqrt(maxf(_box(t_val2, w, h, x, y, 2) / a - vm * vm, 0.0))
			out[i] = smoothstep(LAVA_V.x, LAVA_V.y, vm) * smoothstep(LAVA_S.x, LAVA_S.y, _box(t_sat, w, h, x, y, 2) / a) \
				* smoothstep(LAVA_STD.x, LAVA_STD.y, spread) * warmth[i]
	return out


## Sum of the (2r + 1)^2 box around (x, y), clamped to the image, from a summed-area table.
static func _box(t: PackedFloat64Array, w: int, h: int, x: int, y: int, r: int) -> float:
	var w1 := w + 1
	var x0 := maxi(0, x - r)
	var x1 := mini(w, x + r + 1)
	var y0 := maxi(0, y - r) * w1
	var y1 := mini(h, y + r + 1) * w1
	return t[y1 + x1] - t[y0 + x1] - t[y1 + x0] + t[y0 + x0]


## HSV hue in degrees of a colour (any channel scale, [param mx] its max, [param d] max - min) with the reds just
## below 360 continued below 0, so warm hues are one range (-60..300); 0 for greys.
static func _wrapped_hue(r: float, g: float, b: float, mx: float, d: float) -> float:
	if d <= 0.0:
		return 0.0
	if mx == r:
		return (g - b) / d * 60.0
	if mx == g:
		return ((b - r) / d + 2.0) * 60.0
	return ((r - g) / d + 4.0) * 60.0


static func _zeros(n: int) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	a.resize(n)
	a.fill(0.0)
	return a


## Summed-area table with a leading zero row and column, (w + 1) x (h + 1).
static func _sat(a: PackedFloat32Array, w: int, h: int) -> PackedFloat64Array:
	var w1 := w + 1
	var t := PackedFloat64Array()
	t.resize(w1 * (h + 1))
	t.fill(0.0)
	for y in h:
		var row := 0.0
		var o := y * w
		var p := (y + 1) * w1
		for x in w:
			row += a[o + x]
			t[p + x + 1] = t[p - w1 + x + 1] + row
	return t
