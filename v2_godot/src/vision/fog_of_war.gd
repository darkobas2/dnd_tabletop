class_name FogOfWarManager
extends Node2D

## Fog of war for the DM: translucent darkness over the table, wall cells as light occluders and a
## vision light on every living PC / summon. In bright light it reaches the vision_radius_ft setting (60 ft by
## default); in dim or dark light (Vision) it is the creature's carried light (bright core, dim rim) plus a grey
## darkvision light. Lights are children of their tokens, so they move with them.

signal fog_toggled(enabled: bool)

const DM_DARKNESS := Color(0.40, 0.42, 0.50, 1.0)
## Deeper darkness on dim and dark maps, so what the party sees stands out (the DM still reads the map).
const DM_DARKNESS_DIM := Color(0.28, 0.29, 0.36, 1.0)
const DM_DARKNESS_DARK := Color(0.15, 0.16, 0.21, 1.0)
const LIGHT_WARM := Color(1.0, 0.97, 0.90)
const DARKVISION_GREY := Color(0.72, 0.76, 0.86)
const LIGHT_TEXTURE_PX := 256

var enabled: bool = false
var vision_radius_ft: int = 60
var cell_px: float = 64.0
## Vision.LIGHTINGS
var lighting: String = "bright"
## (CreatureState) -> int darkvision in feet; unset = the creature's own extra value.
var darkvision_of: Callable = Callable()

var _modulate: CanvasModulate
var _occluders: Node2D
var _light_texture: GradientTexture2D
var _dv_lights: Dictionary = {} # TokenItem -> PointLight2D
var _cores: Dictionary = {} # bright share (percent) -> GradientTexture2D


func _init() -> void:
	name = "FogOfWar"
	_modulate = CanvasModulate.new()
	_modulate.name = "Darkness"
	_modulate.color = DM_DARKNESS
	_modulate.visible = false
	add_child(_modulate)
	_occluders = Node2D.new()
	_occluders.name = "WallOccluders"
	add_child(_occluders)
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 1))
	grad.set_color(1, Color(1, 1, 1, 0))
	_light_texture = GradientTexture2D.new()
	_light_texture.gradient = grad
	_light_texture.fill = GradientTexture2D.FILL_RADIAL
	_light_texture.fill_from = Vector2(0.5, 0.5)
	_light_texture.fill_to = Vector2(0.5, 0.0)
	_light_texture.width = LIGHT_TEXTURE_PX
	_light_texture.height = LIGHT_TEXTURE_PX


func set_enabled(on: bool) -> void:
	if on == enabled:
		return
	enabled = on
	_modulate.visible = on
	fog_toggled.emit(on)


func set_lighting(value: String) -> void:
	lighting = value if value in Vision.LIGHTINGS else "bright"
	_modulate.color = {"dark": DM_DARKNESS_DARK, "dim": DM_DARKNESS_DIM}.get(lighting, DM_DARKNESS)


func toggle() -> void:
	set_enabled(not enabled)


## One occluder per wall cell ([param cells]: Vector2i items) on [param geo]'s grid.
func build_occluders(cells: Array, geo: GridGeometry) -> void:
	cell_px = geo.cell_px
	for child in _occluders.get_children():
		child.queue_free()
	for cell: Vector2i in cells:
		var poly := OccluderPolygon2D.new()
		var r := geo.cell_rect(cell)
		poly.polygon = PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])
		poly.cull_mode = OccluderPolygon2D.CULL_DISABLED
		var occluder := LightOccluder2D.new()
		occluder.occluder = poly
		_occluders.add_child(occluder)


## True for creatures that give the party vision: living PCs and summons.
static func has_vision(c: CreatureState) -> bool:
	return (c.is_player or c.is_summon()) and not c.is_dead()


## Gives [param token] its vision light (once) and sets its state.
func attach_light(token: TokenItem) -> void:
	if token.light == null:
		var light := PointLight2D.new()
		light.name = "VisionLight"
		light.texture = _light_texture
		light.shadow_enabled = true
		light.shadow_filter = Light2D.SHADOW_FILTER_PCF5
		light.shadow_filter_smooth = 2.0
		light.color = LIGHT_WARM
		light.energy = 0.62
		light.enabled = false
		token.light = light
		token.add_child(light)
	update_light(token)


## Enabled only while fog is on and the creature gives vision; sized by Vision.sight for the map's lighting.
func update_light(token: TokenItem) -> void:
	if token.light == null:
		return
	var c := token.creature
	var on := enabled and has_vision(c)
	var dv := int(darkvision_of.call(c)) if darkvision_of.is_valid() else Vision.creature_darkvision(c)
	var s := Vision.sight(c, lighting, dv, vision_radius_ft)
	token.light.enabled = on
	token.light.energy = float(s["sight_energy"])
	var bright := int(s["bright_ft"])
	token.light.texture = _core_texture(float(bright) / float(bright + int(s["dim_ft"]))) if bright > 0 else _light_texture
	token.light.texture_scale = _scale_for(int(s["sight_ft"]))
	var dv_light := _darkvision_light(token)
	dv_light.enabled = on and int(s["darkvision_ft"]) > 0
	dv_light.texture_scale = _scale_for(int(s["darkvision_ft"]))
	dv_light.energy = 0.95 if lighting == "dim" else 0.85


func _scale_for(feet: int) -> float:
	var radius_px := float(feet) / GridGeometry.FEET_PER_CELL * cell_px
	return maxf(0.01, radius_px / (LIGHT_TEXTURE_PX * 0.5))


func _darkvision_light(token: TokenItem) -> PointLight2D:
	var l: PointLight2D = _dv_lights.get(token)
	if l != null and is_instance_valid(l):
		return l
	l = PointLight2D.new()
	l.name = "DarkvisionLight"
	l.texture = _light_texture
	l.shadow_enabled = true
	l.shadow_filter = Light2D.SHADOW_FILTER_PCF5
	l.shadow_filter_smooth = 2.0
	l.color = DARKVISION_GREY
	l.enabled = false
	token.add_child(l)
	_dv_lights[token] = l
	token.tree_exiting.connect(func() -> void: _dv_lights.erase(token), CONNECT_ONE_SHOT)
	return l


## A light full out to [param share] of its radius (the bright part), fading over the rest (the dim part).
func _core_texture(share: float) -> GradientTexture2D:
	var key := clampi(roundi(share * 100.0), 1, 99)
	if _cores.has(key):
		return _cores[key]
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 1))
	grad.set_color(1, Color(1, 1, 1, 0))
	grad.add_point(key / 100.0, Color(1, 1, 1, 0.95))
	grad.add_point(minf(0.99, key / 100.0 + 0.04), Color(1, 1, 1, 0.5))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = LIGHT_TEXTURE_PX
	tex.height = LIGHT_TEXTURE_PX
	_cores[key] = tex
	return tex
