class_name LivingMapLayer
extends Node2D
## The procedural living map under MapLayer: the map shader, particles clipped to the map and flickering fire
## lights; coordinates are map pixels. Nothing processes when nothing animates.

const MAP_SHADER := preload("res://src/media/living/living_map.gdshader")
const PARTICLE_SHADER := preload("res://src/media/living/living_particles.gdshader")
const GLOW_PARTICLE_SHADER := preload("res://src/media/living/living_particles_glow.gdshader")
const TIME_WRAP_S := 36000.0
const BASE_WIND_CELLS := 0.47   ## cells/s at wind = 1.0
const LIGHT_TEX_SIZE := 128
const MIN_LIGHT_WEIGHT := 4.0   ## hotspots weaker than this (or than 10% of the strongest) get no light
## Glow-shader animation per particle slot: [flicker, blink].
const GLOW_ANIM := {"embers": [0.6, 0.0], "fireflies": [0.0, 1.0]}

static var _noise_tex: Texture2D
static var _blank_mask: Texture2D
static var _light_tex: Texture2D

## false = CPUParticles2D (no sway or turbulence) for drivers with broken GPU particles.
var use_gpu_particles := true
## Absolute z_index; with tokens at z 6 the defaults put embers under them and rain over them.
var ground_z := 5
var weather_z := 7

var _sprite: Sprite2D
var _map_size := Vector2.ONE
var _grid := Vector2(20.0, 20.0)
var _settings := LivingMapSettings.defaults()
var _derived := LivingMapAnalyzer.empty_derived()
var _analysis_rev := 0
var _mask_tex: Texture2D
var _material: ShaderMaterial
var _nodes := {}   # "weather" / "embers" / "fireflies" -> Node2D holding the emitters
var _sigs := {}    # component -> the inputs it was built from (rebuilt only on change)
var _lights: Array[PointLight2D] = []
var _light_base: Array[float] = []
var _light_phase: Array[float] = []
var _energy_scale := 1.0
var _epoch_ms := 0
var _flicker := FastNoiseLite.new()


## The shared noise texture (LivingMapAnalyzer.prepare builds the Image off-thread).
static func set_noise_image(img: Image) -> void:
	if img != null and not img.is_empty():
		_noise_tex = ImageTexture.create_from_image(img)


static func has_noise() -> bool:
	return _noise_tex != null


func setup(sprite: Sprite2D, map_size: Vector2, grid: Vector2) -> void:
	_sprite = sprite
	_map_size = map_size
	_grid = grid
	_epoch_ms = Time.get_ticks_msec()
	set_notify_transform(true)


func set_grid(grid: Vector2) -> void:
	if grid == _grid:
		return
	_grid = grid
	_rebuild()


## [param derived] = LivingMapAnalyzer.derive() output; [param mask] null = no mask effects.
func set_analysis(derived: Dictionary, mask: Image) -> void:
	_derived = LivingMapAnalyzer.empty_derived()
	_derived.merge(derived, true)
	_mask_tex = null
	if mask != null and not mask.is_empty():
		var mip: Image = mask.duplicate()
		mip.generate_mipmaps()   # the shader's blurred lookups (fire and glow halos)
		_mask_tex = ImageTexture.create_from_image(mip)
	_analysis_rev += 1
	if _material:
		_material.set_shader_parameter("mask_tex", _mask_tex if _mask_tex else _get_blank_mask())
	_rebuild()


## Rebuilds only the parts whose inputs changed.
func apply_settings(s: Dictionary) -> void:
	_settings = LivingMapSettings.defaults()
	_settings.merge(LivingMapSettings.sanitize(s, false), true)
	_rebuild()


## e.g. 2.5 while fog-of-war darkness is on.
func set_energy_scale(f: float) -> void:
	_energy_scale = maxf(0.0, f)
	for i in _lights.size():
		_lights[i].energy = _light_base[i] * _energy_scale


## Wraps every 10 h.
func get_anim_time() -> float:
	return fmod((Time.get_ticks_msec() - _epoch_ms) / 1000.0, TIME_WRAP_S)


## Unix time at which the clock was 0, so other views can animate in phase.
func get_epoch_unix() -> float:
	return Time.get_unix_time_from_system() - (Time.get_ticks_msec() - _epoch_ms) / 1000.0


## {material, particles: {slot: amount}, lights, processing}.
func get_stats() -> Dictionary:
	var parts := {}
	for slot in _nodes:
		var n := 0
		for e in _emitters(slot):
			n += int(e.get("amount"))
		parts[slot] = n
	return {"material": _material != null and _sprite != null and _sprite.material == _material,
		"particles": parts, "lights": _lights.size(), "processing": is_processing()}


## The particle nodes of [param slot] ("weather", "embers", "fireflies"), drawn in this order.
func get_emitters(slot: String) -> Array[Node2D]:
	return _emitters(slot)


## Removes the material from the sprite; the node itself is freed by MapLayer.
func teardown() -> void:
	if _sprite and is_instance_valid(_sprite) and _material and _sprite.material == _material:
		_sprite.material = null


func _enter_tree() -> void:
	_update_clip()


func _exit_tree() -> void:
	teardown()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED:
		_update_clip()


func _process(_delta: float) -> void:
	var t := get_anim_time()
	if _material and _sprite and _sprite.material == _material:
		_material.set_shader_parameter("anim_time", t)
	for i in _lights.size():
		var n := _flicker.get_noise_1d(t * 60.0 + _light_phase[i])   # -1..1
		_lights[i].energy = _light_base[i] * _energy_scale * (0.8 + 0.25 * n)


func _rebuild() -> void:
	if _sprite == null:
		return
	_update_material()
	var s := _settings
	var weather := String(s.weather)
	var wsig := [weather, s.weather_density, s.wind, s.wind_dir, _map_size, _grid, use_gpu_particles]
	if wsig != _sigs.get("weather"):
		_sigs["weather"] = wsig
		var list: Array[GPUParticles2D] = []
		if weather != "none":
			list = LivingParticles.weather(weather, _map_size, _cell_px(), _grid.x * _grid.y, _wind_cells(),
				float(s.weather_density))
		_replace("weather", _group(list, weather in ["embers", "fireflies"], weather_z, PackedVector2Array(), weather))
	var area := float(_derived.point_cells)
	var fire_pts: PackedVector2Array = _derived.fire_points
	var want_embers := bool(s.embers) and fire_pts.size() > 0
	var esig := [want_embers, _analysis_rev, _map_size, _grid, s.wind, s.wind_dir, use_gpu_particles]
	if esig != _sigs.get("embers"):
		_sigs["embers"] = esig
		var e: Array[GPUParticles2D] = []
		if want_embers:
			e.append(LivingParticles.fire_embers(fire_pts, fire_pts.size() * area, _cell_px(), _wind_cells()))
		_replace("embers", _group(e, true, ground_z, fire_pts, "embers"))
	var fol_pts: PackedVector2Array = _derived.foliage_points
	var want_flies := bool(s.fireflies) and fol_pts.size() > 0
	var fsig := [want_flies, _analysis_rev, _map_size, _grid, use_gpu_particles]
	if fsig != _sigs.get("fireflies"):
		_sigs["fireflies"] = fsig
		var f: Array[GPUParticles2D] = []
		if want_flies:
			f.append(LivingParticles.foliage_fireflies(fol_pts, fol_pts.size() * area, _cell_px()))
		_replace("fireflies", _group(f, true, ground_z, fol_pts, "fireflies"))
	_update_lights()
	_update_clip()
	set_process((_material != null and _sprite.material == _material) or not _lights.is_empty())


func _update_material() -> void:
	var s := _settings
	var intensity := float(s.intensity)
	var active := _noise_tex != null and intensity > 0.0 and (float(s.water) > 0.0 or float(s.fire) > 0.0 \
		or float(s.foliage) > 0.0 or float(s.glow) > 0.0 or float(s.clouds) > 0.0 or float(s.fog) > 0.0)
	if not active:
		teardown()
		return
	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = MAP_SHADER
		_material.set_shader_parameter("noise_tex", _noise_tex)
		_material.set_shader_parameter("mask_tex", _mask_tex if _mask_tex else _get_blank_mask())
	_material.set_shader_parameter("grid_cells", _grid)
	_material.set_shader_parameter("master_strength", intensity)
	_material.set_shader_parameter("water_strength", float(s.water))
	_material.set_shader_parameter("water_flow", _derived.water_flow)
	_material.set_shader_parameter("fire_strength", float(s.fire))
	_material.set_shader_parameter("foliage_strength", float(s.foliage))
	_material.set_shader_parameter("glow_strength", float(s.glow))
	_material.set_shader_parameter("cloud_strength", float(s.clouds))
	_material.set_shader_parameter("fog_strength", float(s.fog))
	_material.set_shader_parameter("wind", _wind_cells())
	_material.set_shader_parameter("anim_time", get_anim_time())
	if _sprite.material != _material:
		_sprite.material = _material


func _update_lights() -> void:
	var s := _settings
	var want := int(s.max_lights) if bool(s.lights) else 0
	var lsig := [want, float(s.light_energy), _analysis_rev, _map_size, _grid]
	if lsig == _sigs.get("lights"):
		return
	_sigs["lights"] = lsig
	for l in _lights:
		l.queue_free()
	_lights.clear()
	_light_base.clear()
	_light_phase.clear()
	var hs: Array = _derived.hotspots   # strongest first
	var cell := _cell_px()
	# Weak hotspots (small orange details) get no light.
	var min_weight := maxf(MIN_LIGHT_WEIGHT, float(hs[0].weight) * 0.1) if not hs.is_empty() else 0.0
	for i in mini(want, hs.size()):
		var h: Dictionary = hs[i]
		if float(h.weight) < min_weight:
			break
		var l := PointLight2D.new()
		l.texture = _get_light_tex()
		l.position = h.pos
		var radius: float = cell * 2.0 + float(h.radius) * 1.5
		l.texture_scale = radius * 2.0 / float(LIGHT_TEX_SIZE)
		l.color = Color(1.0, 0.62, 0.3)
		l.blend_mode = Light2D.BLEND_MODE_ADD
		var e := clampf(0.15 + float(h.weight) * 0.01, 0.15, 0.45) * float(s.light_energy)
		l.energy = e * _energy_scale
		add_child(l)
		_lights.append(l)
		_light_base.append(e)
		_light_phase.append(i * 37.0)


func _replace(slot: String, node: Node2D) -> void:
	var old: Node = _nodes.get(slot)
	if old and is_instance_valid(old):
		old.queue_free()
	_nodes.erase(slot)
	if node:
		add_child(node)
		_nodes[slot] = node


## The emitters under one node at absolute [param z], sharing one clipping material; null when empty.
func _group(list: Array[GPUParticles2D], glow: bool, z: int, points: PackedVector2Array, anim: String) -> Node2D:
	if list.is_empty():
		return null
	var sm := ShaderMaterial.new()
	sm.shader = GLOW_PARTICLE_SHADER if glow else PARTICLE_SHADER
	if glow:
		var a: Array = GLOW_ANIM.get(anim, [0.0, 0.0])
		sm.set_shader_parameter("flicker", a[0])
		sm.set_shader_parameter("blink", a[1])
	var root := Node2D.new()
	root.z_as_relative = false
	root.z_index = z
	for p in list:
		var node := _finish(p, points)
		node.material = sm
		root.add_child(node)
	return root


func _finish(p: GPUParticles2D, points: PackedVector2Array) -> Node2D:
	p.visibility_rect = Rect2(-p.position, _map_size).grow(_cell_px() * 2.0)
	if use_gpu_particles:
		return p
	var c := CPUParticles2D.new()
	c.convert_from_particles(p)
	if points.size() > 0:
		c.emission_shape = CPUParticles2D.EMISSION_SHAPE_POINTS
		c.emission_points = points
	c.position = p.position
	c.preprocess = p.preprocess
	c.local_coords = true
	p.free()
	return c


func _emitters(slot: String) -> Array[Node2D]:
	var out: Array[Node2D] = []
	var root: Node = _nodes.get(slot)
	if root and is_instance_valid(root):
		for c in root.get_children():
			if c is GPUParticles2D or c is CPUParticles2D:
				out.append(c)
	return out


func _update_clip() -> void:
	if not is_inside_tree():
		return
	var r := get_global_transform() * Rect2(Vector2.ZERO, _map_size)
	var v := Vector4(r.position.x, r.position.y, r.size.x, r.size.y)
	for slot in _nodes:
		for n in _emitters(slot):
			if n.material is ShaderMaterial:
				(n.material as ShaderMaterial).set_shader_parameter("clip_rect", v)


func _cell_px() -> float:
	return _map_size.x / maxf(1.0, _grid.x)


func _wind_cells() -> Vector2:
	return Vector2.from_angle(deg_to_rad(float(_settings.wind_dir))) * BASE_WIND_CELLS * float(_settings.wind)


static func _get_light_tex() -> Texture2D:
	if _light_tex == null:
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		var t := GradientTexture2D.new()
		t.gradient = g
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(1.0, 0.5)
		t.width = LIGHT_TEX_SIZE
		t.height = LIGHT_TEX_SIZE
		_light_tex = t
	return _light_tex


static func _get_blank_mask() -> Texture2D:
	if _blank_mask == null:
		_blank_mask = ImageTexture.create_from_image(Image.create_empty(1, 1, false, Image.FORMAT_RGBA8))
	return _blank_mask
