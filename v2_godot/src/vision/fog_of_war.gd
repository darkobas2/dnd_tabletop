class_name FogOfWarManager
extends Node2D

## Fog of war for the DM: translucent darkness over the table, wall cells as light occluders and a
## vision light on every living PC / summon (radius from the vision_radius_ft setting, 60 ft by
## default). Lights are children of their tokens, so they move with them.

signal fog_toggled(enabled: bool)

const DM_DARKNESS := Color(0.40, 0.42, 0.50, 1.0)
const LIGHT_TEXTURE_PX := 256

var enabled: bool = false
var vision_radius_ft: int = 60
var cell_px: float = 64.0

var _modulate: CanvasModulate
var _occluders: Node2D
var _light_texture: GradientTexture2D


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
		light.color = Color(1.0, 0.97, 0.90)
		light.energy = 0.62
		light.enabled = false
		token.light = light
		token.add_child(light)
	update_light(token)


## Enabled only while fog is on and the creature gives vision; radius = vision_radius_ft in cells.
func update_light(token: TokenItem) -> void:
	if token.light == null:
		return
	token.light.enabled = enabled and has_vision(token.creature)
	var radius_px := float(vision_radius_ft) / GridGeometry.FEET_PER_CELL * cell_px
	token.light.texture_scale = maxf(0.01, radius_px / (LIGHT_TEXTURE_PX * 0.5))
