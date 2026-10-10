class_name EffectPlacementOverlay
extends Node2D

## Preview of an effect being placed: the template outline at its snapped position, the affected
## cells and a ring around every creature inside. While aiming a cone / line the origin is fixed
## and the direction follows the cursor.

const CELL_FILL := Color(1.0, 1.0, 1.0, 0.16)
const HIGHLIGHT := Color(1.0, 0.62, 0.15, 0.95)

var geometry: GridGeometry = GridGeometry.new()
var effect: MapEffect = null
var is_active: bool = false
var aiming: bool = false
var view_scale: float = 1.0
## ids of the creatures inside the template.
var affected_ids: PackedStringArray = PackedStringArray()
var _rings: Array[Vector3] = [] # x, y = world center; z = radius


func begin(e: MapEffect, geo: GridGeometry) -> void:
	effect = e
	geometry = geo
	is_active = true
	aiming = false
	queue_redraw()


func set_aiming(on: bool) -> void:
	aiming = on
	queue_redraw()


## Re-reads the template and marks the creatures inside it.
func update(creatures: Array) -> void:
	affected_ids = PackedStringArray()
	_rings.clear()
	if effect != null:
		for c: CreatureState in EffectShapes.creatures_in(effect, creatures):
			affected_ids.append(c.id)
			var n := c.get_footprint()
			var center := geometry.footprint_center(c.position, n)
			_rings.append(Vector3(center.x, center.y, geometry.cell_px * n * 0.58))
	queue_redraw()


func clear() -> void:
	is_active = false
	effect = null
	affected_ids = PackedStringArray()
	_rings.clear()
	queue_redraw()


func set_view_scale(s: float) -> void:
	view_scale = s
	if is_active:
		queue_redraw()


func _draw() -> void:
	if not is_active or effect == null:
		return
	var geo := geometry
	var col := Color.from_string(effect.color, Color("#ff4500"))
	for cell in EffectShapes.cells_of(effect, geo):
		draw_rect(geo.cell_rect(cell), CELL_FILL, true)
	var origin := geo.cells_to_world(effect.get_center())
	var pts := EffectShapes.outline_of(effect, geo.cell_px)
	var world_pts := PackedVector2Array()
	for p in pts:
		world_pts.append(origin + p)
	draw_colored_polygon(world_pts, Color(col, 0.30))
	world_pts.append(world_pts[0])
	draw_polyline(world_pts, Color(col.lightened(0.3), 0.95), 2.5 * view_scale)
	draw_circle(origin, 4.0 * view_scale, Color.WHITE)
	if aiming:
		var tip := origin + effect.direction() * geo.cells_to_px(effect.radius)
		draw_dashed_line(origin, tip, Color(1, 1, 1, 0.8), 1.5 * view_scale, 6.0 * view_scale)
	for r in _rings:
		draw_arc(Vector2(r.x, r.y), r.z, 0.0, TAU, 40, HIGHLIGHT, 3.0 * view_scale)
	# Size / aim readout in screen pixels above the origin.
	var text := "%s — %d sq" % [effect.name, effect.radius]
	if effect.shape in ["cone", "line"]:
		text += "  %d°" % roundi(effect.rotation)
	if not affected_ids.is_empty():
		text += "  •  %d creature%s" % [affected_ids.size(), "" if affected_ids.size() == 1 else "s"]
	var font := ThemeDB.fallback_font
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
	var box := Rect2(Vector2(-sz.x * 0.5 - 9.0, -sz.y - 30.0), sz + Vector2(18.0, 12.0))
	draw_set_transform(origin, 0.0, Vector2(view_scale, view_scale))
	draw_rect(box, Color(0.08, 0.09, 0.13, 0.94), true)
	draw_rect(box, Color(col, 0.9), false, 1.5)
	draw_string(font, box.position + Vector2(9.0, 6.0 + sz.y * 0.75), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color.WHITE)
	draw_set_transform(Vector2.ZERO)
