class_name AreaEffectItem
extends Node2D

## One MapEffect (render only): the 5e template at any rotation, its idle animation while shown to players,
## a constant-size name pill and a dashed translucent look while hidden. Sits on the effect's center / origin.

const HIDDEN_ALPHA := 0.35
const SELECT_COLOR := Color("#f59e0b")
const EMBERS := 14

var effect: MapEffect
var geometry: GridGeometry = GridGeometry.new()
var is_dragging: bool = false
var is_selected: bool = false
var name_visible: bool = true
var view_scale: float = 1.0
## Returns world rectangles (creature bases with their name pills) the name pill keeps clear of.
var blockers: Callable = Callable()

var _anim: float = 0.0
var _outline := PackedVector2Array()
var _bounds := Rect2()
var _embers: Array[Vector2] = [] # offsets from the center, in cells
var _rng := RandomNumberGenerator.new()


func _init(e: MapEffect = null) -> void:
	effect = e if e != null else MapEffect.new()
	_rng.seed = hash(effect.id)


func _ready() -> void:
	_sync()


func setup(geo: GridGeometry) -> void:
	set_geometry(geo)


func set_geometry(geo: GridGeometry) -> void:
	geometry = geo
	if not is_dragging:
		position = geometry.cells_to_world(effect.get_center())
	_sync()


## The model changed (EncounterState.effect_changed).
func refresh() -> void:
	if not is_dragging:
		position = geometry.cells_to_world(effect.get_center())
	_sync()


func set_view_scale(s: float) -> void:
	if not is_equal_approx(s, view_scale):
		view_scale = s
		queue_redraw()


func set_name_visible(on: bool) -> void:
	name_visible = on
	queue_redraw()


func set_selected(on: bool) -> void:
	if on != is_selected:
		is_selected = on
		queue_redraw()


func begin_drag() -> void:
	is_dragging = true
	z_index = 1


func end_drag() -> void:
	is_dragging = false
	z_index = 0
	queue_redraw()


## True when world point [param world_pos] is inside the template (5e rule, cell units).
func hit_test(world_pos: Vector2) -> bool:
	return is_visible_in_tree() and effect.contains_point(geometry.world_to_cells(world_pos))


func color() -> Color:
	return Color.from_string(effect.color, Color("#ff4500"))


func _sync() -> void:
	_outline = EffectShapes.outline_of(effect, geometry.cell_px)
	_bounds = EffectShapes.bounds(_outline)
	_seed_embers()
	modulate.a = 1.0 if effect.visible else HIDDEN_ALPHA
	set_process(is_inside_tree() and effect.visible and effect.animation != "")
	queue_redraw()


## Ember positions for the flicker animation: random points inside the template.
func _seed_embers() -> void:
	_embers.clear()
	if effect.animation != "flicker":
		return
	var c := effect.get_center()
	var reach := float(effect.radius) + 0.5
	var tries := 0
	while _embers.size() < EMBERS and tries < EMBERS * 20:
		tries += 1
		var off := Vector2(_rng.randf_range(-reach, reach), _rng.randf_range(-reach, reach))
		if effect.shape in ["cone", "line"]:
			off = effect.direction() * _rng.randf_range(0.2, float(effect.radius)) \
				+ Vector2(-effect.direction().y, effect.direction().x) * _rng.randf_range(-reach, reach)
		if effect.contains_point(c + off):
			_embers.append(off)


func _process(delta: float) -> void:
	_anim += delta
	queue_redraw()


func _anim_factor() -> float:
	match effect.animation:
		"pulse": return 0.80 + 0.20 * sin(_anim * 2.8)
		"flicker": return 0.82 + 0.18 * sin(_anim * 12.0) * cos(_anim * 7.1)
		"swirl": return 0.90 + 0.10 * sin(_anim * 1.5)
	return 1.0


func _draw() -> void:
	if _outline.is_empty():
		return
	var col := color()
	var a := effect.opacity * _anim_factor()
	var edge := Color(col.lightened(0.15), minf(1.0, effect.opacity + 0.35))
	if effect.shape == "circle":
		# Soft radial look (V1 gradient): three fading fills.
		var r := geometry.cells_to_px(effect.radius)
		draw_colored_polygon(_outline, Color(col, a * 0.55))
		draw_circle(Vector2.ZERO, r * 0.70, Color(col, a * 0.35))
		draw_circle(Vector2.ZERO, r * 0.35, Color(col, a * 0.25))
	else:
		draw_colored_polygon(_outline, Color(col, a))
	if effect.visible:
		_draw_animation(col, a)
	var closed := _outline.duplicate()
	closed.append(_outline[0])
	if effect.visible:
		draw_polyline(closed, edge, 2.0 * view_scale)
	else:
		for i in range(closed.size() - 1):
			draw_dashed_line(closed[i], closed[i + 1], edge, 1.5 * view_scale, 6.0 * view_scale)
	if is_selected:
		draw_polyline(closed, SELECT_COLOR, 3.5 * view_scale)
	if name_visible:
		_draw_pill()


func _draw_animation(col: Color, a: float) -> void:
	var center := EffectShapes.centroid(_outline)
	match effect.animation:
		"pulse":
			var k := fmod(_anim * 0.45, 1.0)
			var f := 0.25 + 0.75 * k
			var ring := PackedVector2Array()
			for p in _outline:
				ring.append(center + (p - center) * f)
			ring.append(ring[0])
			draw_polyline(ring, Color(col.lightened(0.4), (1.0 - k) * 0.6), 2.0 * view_scale)
		"flicker":
			var cp := geometry.cell_px
			for i in _embers.size():
				var e := _embers[i]
				var jitter := Vector2(sin(_anim * 3.1 + i), cos(_anim * 2.3 + i * 0.7)) * cp * 0.12
				var glow := 0.55 + 0.45 * sin(_anim * 6.0 + i * 1.3)
				draw_circle(e * cp + jitter, (1.5 + 1.5 * glow) * view_scale, Color(col.lightened(0.55), glow * minf(1.0, a + 0.4)))
		"swirl":
			var rad := minf(_bounds.size.x, _bounds.size.y) * 0.34
			for i in 3:
				var ang := _anim * 1.2 + i * TAU / 3.0
				draw_arc(center, rad, ang, ang + 1.1, 14, Color(col.lightened(0.45), 0.7), 2.0 * view_scale)
			draw_arc(center, rad * 0.55, -_anim * 1.8, -_anim * 1.8 + PI * 1.3, 14, Color(col.lightened(0.6), 0.5), 1.5 * view_scale)


func _draw_pill() -> void:
	var text := "%s (%d sq)" % [effect.name, effect.radius]
	var font := ThemeDB.fallback_font
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
	var pill_size := Vector2(sz.x + 12.0, sz.y + 6.0)
	var placed := _place_pill(pill_size)
	var anchor: Vector2 = placed[0]
	var pill: Rect2 = placed[1]
	draw_set_transform(anchor, 0.0, Vector2(view_scale, view_scale))
	draw_rect(pill, Color(0.06, 0.08, 0.12, 0.88), true)
	draw_rect(pill, Color(color(), 0.85), false, 1.0)
	draw_string(font, pill.position + Vector2(6.0, 3.0 + sz.y * 0.78), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.96, 0.97, 1.0))
	draw_set_transform(Vector2.ZERO)


## [anchor (local px), pill rect (screen px, relative to the anchor)]: above the template, else below,
## left or right — the first edge where no creature (with its name pill) stands. Above when all are taken.
func _place_pill(pill_size: Vector2) -> Array:
	var c := _bounds.get_center()
	var gap := 6.0
	var candidates := [
		[Vector2(c.x, _bounds.position.y), Rect2(Vector2(-pill_size.x * 0.5, -pill_size.y - gap), pill_size)],
		[Vector2(c.x, _bounds.end.y), Rect2(Vector2(-pill_size.x * 0.5, gap), pill_size)],
		[Vector2(_bounds.position.x, c.y), Rect2(Vector2(-pill_size.x - gap, -pill_size.y * 0.5), pill_size)],
		[Vector2(_bounds.end.x, c.y), Rect2(Vector2(gap, -pill_size.y * 0.5), pill_size)],
	]
	if not blockers.is_valid():
		return candidates[0]
	var rects: Array = blockers.call()
	for cand: Array in candidates:
		var world := Rect2(position + cand[0] + (cand[1] as Rect2).position * view_scale, (cand[1] as Rect2).size * view_scale)
		var free := true
		for r: Rect2 in rects:
			if r.intersects(world):
				free = false
				break
		if free:
			return cand
	return candidates[0]
