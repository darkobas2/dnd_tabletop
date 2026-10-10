class_name LivingParticles
extends RefCounted
## GPUParticles2D emitters of the living map: weather over the whole map, embers from fire, fireflies over foliage.
## Sizes and speeds are in grid cells. Long-lived weather spawns over the map plus the distance it travels upwind, so
## it is as dense at the edges as in the middle.

## Visible particles per grid cell at weather_density 1.0.
const DENSITY := {"rain": 1.2, "snow": 1.6, "ash": 0.7, "embers": 0.15, "fireflies": 0.05}
## Fire embers per cell of detected fire, fireflies per cell of detected foliage.
const EMBERS_PER_FIRE_CELL := 4.0
const FIREFLIES_PER_FOLIAGE_CELL := 0.15
const MAX_PER_EMITTER := 4000

## Depth layers, far first: [share of the particles, size min, size max (cells), fall (cells/s), parallax, sway
## (cells), alpha, lifetime (s)]. Nearer layers are bigger, brighter and faster.
const SNOW_LAYERS := [
	[0.45, 0.07, 0.1, 0.7, 0.7, 0.12, 0.55, 5.0],
	[0.35, 0.12, 0.18, 1.0, 1.0, 0.2, 0.85, 4.5],
	[0.2, 0.22, 0.32, 1.45, 1.45, 0.3, 0.95, 3.5],
]
const ASH_LAYERS := [
	[0.6, 0.14, 0.2, 0.3, 0.75, 0.25, 0.7, 7.0],
	[0.4, 0.22, 0.34, 0.45, 1.2, 0.4, 0.9, 6.0],
]
const SNOW_DRIFT := 1.5    ## times the wind: light flakes ride it
const ASH_DRIFT := 1.2
const EMBER_RISE := 1.1    ## cells/s "up" the screen (top-down convention)
const EMBER_DRIFT := 0.8

static var _flake_tex: Texture2D
static var _glow_tex: Texture2D
static var _firefly_tex: Texture2D
static var _ash_tex: Texture2D
static var _streak_tex: Texture2D


## Weather emitters, drawn in order. [param wind] in cells/s; [param cells] = visible grid cells.
static func weather(kind: String, map_size: Vector2, cell: float, cells: float, wind: Vector2,
		density: float) -> Array[GPUParticles2D]:
	var out: Array[GPUParticles2D] = []
	var per_cell: float = DENSITY.get(kind, 0.0) * density
	match kind:
		"rain":
			out.append(_rain(map_size, cell, cells * per_cell, wind))
		"snow":
			for l in SNOW_LAYERS:
				out.append(_falling(map_size, cell, cells * per_cell * l[0], wind * SNOW_DRIFT, l, false))
		"ash":
			for l in ASH_LAYERS:
				out.append(_falling(map_size, cell, cells * per_cell * l[0], wind * ASH_DRIFT, l, true))
		"embers":
			var p := _embers(cell, cells * per_cell, wind, 2.6)
			_cover(p, map_size, _ember_velocity(wind, cell) * p.lifetime)
			out.append(p)
		"fireflies":
			var p := _fireflies(cell, cells * per_cell)
			_cover(p, map_size, Vector2.ZERO)
			out.append(p)
	return out


## Sparks rising from [param points] (map px) of detected fire covering [param fire_cells] cells.
static func fire_embers(points: PackedVector2Array, fire_cells: float, cell: float, wind: Vector2) -> GPUParticles2D:
	var p := _embers(cell, clampf(fire_cells * EMBERS_PER_FIRE_CELL, 16.0, 400.0), wind, 1.8)
	set_points(p.process_material, points)
	return p


## Fireflies wandering over [param points] (map px) of detected foliage covering [param foliage_cells] cells.
static func foliage_fireflies(points: PackedVector2Array, foliage_cells: float, cell: float) -> GPUParticles2D:
	var p := _fireflies(cell, clampf(foliage_cells * FIREFLIES_PER_FOLIAGE_CELL, 10.0, 120.0))
	set_points(p.process_material, points)
	return p


## ParticleProcessMaterial.turbulence_noise_scale for noise features [param feature_px] wide: the material turns the
## 0..10 slider into a per-pixel frequency of 4 * (s / 10)^0.25 - 4, far too fine for map pixels below ~9.9.
static func turbulence_scale_for(feature_px: float) -> float:
	var f := 1.0 / maxf(feature_px, 1.0)
	return pow((4.0 - f) / 4.0, 4.0) * 10.0


static func set_points(m: ParticleProcessMaterial, pts: PackedVector2Array) -> void:
	var w := mini(pts.size(), 1024)
	var h := int(ceil(pts.size() / float(w)))
	var padded := PackedVector2Array(pts)
	padded.resize(w * h)
	var bytes := padded.to_byte_array()
	var img: Image
	if bytes.size() == w * h * 8:   # float32 pairs == RGF
		img = Image.create_from_data(w, h, false, Image.FORMAT_RGF, bytes)
	else:   # double-precision engine build
		img = Image.create_empty(w, h, false, Image.FORMAT_RGF)
		for i in pts.size():
			img.set_pixel(i % w, floori(i / float(w)), Color(pts[i].x, pts[i].y, 0.0))
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_POINTS
	m.emission_point_texture = ImageTexture.create_from_image(img)
	m.emission_point_count = pts.size()


static func _rain(map_size: Vector2, cell: float, count: float, wind: Vector2) -> GPUParticles2D:
	var life := 0.3
	var p := _emitter(clampi(int(count), 150, MAX_PER_EMITTER), life, _get_streak_tex())
	var m: ParticleProcessMaterial = p.process_material
	var wdir := wind / LivingMapLayer.BASE_WIND_CELLS
	var dir := (Vector2(0.0, 1.0) + wdir * 0.25).normalized()   # falls "down the screen"
	var speed := cell * 18.0
	var travel := dir * speed * life
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	# Spawn box shifted and shrunk by the travel, so most streaks end inside the map.
	m.emission_box_extents = Vector3(maxf(map_size.x - absf(travel.x), cell) * 0.5,
		maxf(map_size.y - absf(travel.y), cell) * 0.5, 0.0)
	p.position = map_size * 0.5 - travel * 0.5
	m.direction = Vector3(dir.x, dir.y, 0.0)
	m.spread = 3.0
	m.initial_velocity_min = speed * 0.85
	m.initial_velocity_max = speed
	m.particle_flag_align_y = true
	var sc := cell * 0.9 / 48.0   # streak ~0.9 cell long
	m.scale_min = sc * 0.7
	m.scale_max = sc
	m.color_ramp = ramp([[0.0, Color(1, 1, 1, 0)], [0.25, Color(1, 1, 1, 0.8)], [1.0, Color(1, 1, 1, 0)]])
	return p


## One depth layer of snow or ash: falls down the screen, drifts with [param drift] (cells/s), sways sideways.
static func _falling(map_size: Vector2, cell: float, count: float, drift: Vector2, l: Array, ash: bool) -> GPUParticles2D:
	var depth: float = l[4]
	var vel := (Vector2(0.0, float(l[3])) + drift * depth) * cell
	var life: float = l[7]
	var p := _emitter(1, life, _get_ash_tex() if ash else _get_flake_tex())
	var m: ParticleProcessMaterial = p.process_material
	var area := _cover(p, map_size, vel * life)
	p.amount = clampi(int(count * area), 12, MAX_PER_EMITTER)
	_drift(m, vel, 0.2, 6.0)
	_sway(m, vel, float(l[5]) * cell, 2, life)
	m.lifetime_randomness = 0.25
	var tex_px := 64.0 * 0.6 if not ash else 32.0 * 0.72   # visible part of the texture
	m.scale_min = float(l[1]) * cell / tex_px
	m.scale_max = float(l[2]) * cell / tex_px
	var a: float = l[6]
	if ash:
		m.angle_min = 0.0
		m.angle_max = 360.0
		m.angular_velocity_min = -150.0
		m.angular_velocity_max = 150.0
		m.scale_curve = _tumble_curve(3.0)
		m.color_initial_ramp = ramp([[0.0, Color(0.28, 0.25, 0.23)], [0.5, Color(0.5, 0.47, 0.44)],
			[1.0, Color(0.66, 0.63, 0.6)]])   # grey-brown, one shade per flake
		m.color_ramp = ramp([[0.0, Color(1, 1, 1, 0.0)], [0.1, Color(1, 1, 1, a)], [0.85, Color(1, 1, 1, a)],
			[1.0, Color(1, 1, 1, 0.0)]])
	else:
		var tint := Color(1.0, 1.0, 1.0).lerp(Color(0.82, 0.88, 1.0), clampf(1.0 - depth, 0.0, 1.0))
		m.color_ramp = ramp([[0.0, Color(tint, 0.0)], [0.12, Color(tint, a)], [0.8, Color(tint, a)],
			[1.0, Color(tint, 0.0)]])
	return p


## Rising, flickering sparks with a slight spiral; brightest when born, shrinking as they cool.
static func _embers(cell: float, count: float, wind: Vector2, life: float) -> GPUParticles2D:
	var p := _emitter(clampi(int(count), 12, MAX_PER_EMITTER), life, _get_glow_tex())
	var m: ParticleProcessMaterial = p.process_material
	var vel := _ember_velocity(wind, cell)
	_drift(m, vel, 0.45, 22.0)
	m.gravity = Vector3(0.0, -0.3 * cell, 0.0)   # buoyancy keeps them climbing
	_sway(m, vel, 0.15 * cell, 1, life)
	m.lifetime_randomness = 0.5
	m.scale_min = 0.35 * cell / 64.0   # glow texture width: halo included
	m.scale_max = 0.6 * cell / 64.0
	m.scale_curve = _curve_tex([[0.0, 0.7], [0.12, 1.0], [1.0, 0.35]])
	m.color_ramp = ramp([[0.0, Color(1.0, 0.95, 0.7, 0.0)], [0.06, Color(1.0, 0.9, 0.55, 1.0)],
		[0.35, Color(1.0, 0.6, 0.18, 0.95)], [0.75, Color(0.95, 0.3, 0.06, 0.6)], [1.0, Color(0.5, 0.1, 0.02, 0.0)]])
	return p


static func _ember_velocity(wind: Vector2, cell: float) -> Vector2:
	return (Vector2(0.0, -EMBER_RISE) + wind * EMBER_DRIFT) * cell


## Fireflies drift along a slowly changing flow field (turbulence), capped to a lazy speed; the canvas shader blinks them.
static func _fireflies(cell: float, count: float) -> GPUParticles2D:
	var p := _emitter(clampi(int(count), 6, MAX_PER_EMITTER), 9.0, _get_firefly_tex())
	var m: ParticleProcessMaterial = p.process_material
	m.direction = Vector3(1.0, 0.0, 0.0)
	m.spread = 180.0
	m.initial_velocity_min = 0.15 * cell
	m.initial_velocity_max = 0.4 * cell
	m.turbulence_enabled = true
	m.turbulence_noise_scale = turbulence_scale_for(2.5 * cell)
	m.turbulence_noise_speed_random = 0.35
	m.turbulence_influence_min = 0.03
	m.turbulence_influence_max = 0.08
	m.velocity_limit_curve = _curve_tex([[0.0, 0.45 * cell], [1.0, 0.45 * cell]], 0.45 * cell)
	m.lifetime_randomness = 0.3
	m.scale_min = 0.6 * cell / 64.0
	m.scale_max = 0.9 * cell / 64.0
	var on := Color(0.78, 1.0, 0.38)
	m.color_ramp = ramp([[0.0, Color(on, 0.0)], [0.1, on], [0.9, on], [1.0, Color(on, 0.0)]])
	return p


static func _emitter(amount: int, life: float, tex: Texture2D) -> GPUParticles2D:
	var p := GPUParticles2D.new()
	p.amount = maxi(1, amount)
	p.lifetime = life
	p.texture = tex
	p.preprocess = life   # start "already running"
	p.local_coords = true
	var m := ParticleProcessMaterial.new()
	m.particle_flag_disable_z = true
	m.gravity = Vector3.ZERO
	p.process_material = m
	return p


## Emission box over the map extended upwind by [param travel] px; returns box area / map area.
static func _cover(p: GPUParticles2D, map_size: Vector2, travel: Vector2) -> float:
	var m: ParticleProcessMaterial = p.process_material
	var size := map_size + travel.abs()
	p.position = map_size * 0.5 - travel * 0.5
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	m.emission_box_extents = Vector3(size.x * 0.5, size.y * 0.5, 0.0)
	return size.x * size.y / maxf(1.0, map_size.x * map_size.y)


## Base motion: [param vel] px/s, speed varying by ±[param vary], direction by ±[param spread_deg].
static func _drift(m: ParticleProcessMaterial, vel: Vector2, vary: float, spread_deg: float) -> void:
	var d := vel.normalized() if vel.length() > 0.001 else Vector2.DOWN
	m.direction = Vector3(d.x, d.y, 0.0)
	m.spread = spread_deg
	m.initial_velocity_min = vel.length() * (1.0 - vary)
	m.initial_velocity_max = vel.length() * (1.0 + vary)


## Sideways sway of about [param amp_px] with [param cycles] whole periods per lifetime: a directional velocity, so it
## adds to the drift, and its zero mean returns every particle to its line.
static func _sway(m: ParticleProcessMaterial, vel: Vector2, amp_px: float, cycles: int, life: float) -> void:
	if amp_px <= 0.0:
		return
	var v := amp_px * TAU * cycles / life   # velocity amplitude for a displacement of amp_px
	m.directional_velocity_min = v * 0.5
	m.directional_velocity_max = v * 1.3
	var side := Vector2(-vel.y, vel.x).normalized() if vel.length() > 0.001 else Vector2.RIGHT
	var t := CurveXYZTexture.new()
	t.curve_x = _wave(cycles, side.x)
	t.curve_y = _wave(cycles, side.y)
	t.curve_z = _wave(0, 0.0)
	m.directional_velocity_curve = t


## cos(TAU * cycles * x) * k on 0..1.
static func _wave(cycles: int, k: float) -> Curve:
	var c := Curve.new()
	c.min_value = -1.0
	c.max_value = 1.0
	var n := maxi(2, cycles * 8 + 1)
	var w := TAU * cycles
	for i in n:
		var x := i / float(n - 1)
		var slope := -k * w * sin(w * x)
		c.add_point(Vector2(x, k * cos(w * x)), slope, slope)
	return c


## Width of a tumbling flake: |cos| flips [param flips] times per life; height constant.
static func _tumble_curve(flips: float) -> CurveXYZTexture:
	var cx := Curve.new()
	var n := ceili(flips * 8.0) + 1
	for i in n:
		var x := i / float(n - 1)
		cx.add_point(Vector2(x, 0.3 + 0.7 * absf(cos(PI * flips * x))))
	var one := Curve.new()
	one.add_point(Vector2(0.0, 1.0))
	one.add_point(Vector2(1.0, 1.0))
	var t := CurveXYZTexture.new()
	t.curve_x = cx
	t.curve_y = one
	t.curve_z = one
	return t


static func _curve_tex(points: Array, max_value: float = 1.0) -> CurveTexture:
	var c := Curve.new()
	c.max_value = max_value
	for pt in points:
		c.add_point(Vector2(pt[0], pt[1]))
	var t := CurveTexture.new()
	t.curve = c
	return t


static func ramp(stops: Array) -> GradientTexture1D:
	var g := Gradient.new()
	var offsets := PackedFloat32Array()
	var colors := PackedColorArray()
	for s in stops:
		offsets.append(s[0])
		colors.append(s[1])
	g.offsets = offsets
	g.colors = colors
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


## Soft round flake: gaussian falloff, the visible disc is ~60% of the 64 px texture.
static func _get_flake_tex() -> Texture2D:
	if _flake_tex == null:
		_flake_tex = _radial_tex(64, func(r: float) -> float: return exp(-r * r / (2.0 * 0.17 * 0.17)))
	return _flake_tex


## Bright core with a wide soft halo (additive embers and fireflies).
static func _get_glow_tex() -> Texture2D:
	if _glow_tex == null:
		_glow_tex = _radial_tex(64, func(r: float) -> float:
			return minf(1.0, exp(-r * r / (2.0 * 0.07 * 0.07)) + 0.38 * exp(-r * r / (2.0 * 0.19 * 0.19))))
	return _glow_tex


## Small hot core in a wide soft glow.
static func _get_firefly_tex() -> Texture2D:
	if _firefly_tex == null:
		_firefly_tex = _radial_tex(64, func(r: float) -> float:
			return minf(1.0, exp(-r * r / (2.0 * 0.045 * 0.045)) + 0.5 * exp(-r * r / (2.0 * 0.16 * 0.16))))
	return _firefly_tex


## Irregular ash flake with a ragged outline and a lighter rim.
static func _get_ash_tex() -> Texture2D:
	if _ash_tex == null:
		var s := 32
		var img := Image.create_empty(s, s, false, Image.FORMAT_RGBA8)
		for y in s:
			for x in s:
				var d := (Vector2(x, y) + Vector2(0.5, 0.5)) / s - Vector2(0.5, 0.5)
				var a := d.angle()
				var rim := 0.36 + 0.06 * sin(a * 3.0 + 0.7) + 0.04 * sin(a * 5.0 + 2.1) + 0.025 * sin(a * 11.0)
				var r := d.length() / rim
				var alpha := clampf((1.0 - r) * 6.0, 0.0, 1.0)
				img.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha * (0.75 + 0.25 * r)))
		_ash_tex = ImageTexture.create_from_image(img)
	return _ash_tex


static func _get_streak_tex() -> Texture2D:
	if _streak_tex == null:
		var img := Image.create_empty(6, 48, false, Image.FORMAT_RGBA8)
		for y in 48:
			var a := pow(float(y) / 47.0, 1.5)   # faint tail -> bright head (moving down)
			for x in 6:
				var edge := 1.0 if x in [2, 3] else (0.45 if x in [1, 4] else 0.0)
				img.set_pixel(x, y, Color(0.85, 0.9, 1.0, a * edge))
		_streak_tex = ImageTexture.create_from_image(img)
	return _streak_tex


static func _radial_tex(size: int, falloff: Callable) -> Texture2D:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var r := (Vector2(x, y) + Vector2(0.5, 0.5)).distance_to(Vector2(size, size) * 0.5) / size
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, clampf(falloff.call(r), 0.0, 1.0)))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
