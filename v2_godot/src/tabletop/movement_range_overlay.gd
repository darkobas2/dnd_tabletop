class_name MovementRangeOverlay
extends Node2D

## Where a dragged creature may move (TabletopPathfinder: 5-10-5 or PHB diagonals, walls, no corner
## cutting, footprint, occupied cells passable but not end-able), the real path to the drop cell and a
## distance badge beside the token. Shift = DM free move (ignores range and walls, stays on the grid); before combat
## every move is free (setting up the scene).

const TILE_FILL := Color(0.16, 0.75, 0.42, 0.22)
const TILE_EDGE := Color(0.16, 0.75, 0.42, 0.65)

var geometry: GridGeometry = GridGeometry.new()
var pathfinder: TabletopPathfinder = null
var footprint: int = 1
var start_cell: Vector2i = Vector2i.ZERO
var target_cell: Vector2i = Vector2i.ZERO
var speed_ft: int = 30
var free_move: bool = false
## No fight yet: creatures go anywhere on the grid.
var setup: bool = false
var is_active: bool = false
var drag_world_pos: Vector2 = Vector2.ZERO
var view_scale: float = 1.0
## The distance badge, above the other tokens (z +3) and below the dragged one.
var badge: Node2D
var _cover: Dictionary = {} # cells covered by the footprint of any reachable anchor


## Draws the badge on its own layer; the overlay owns the state.
class RangeBadge extends Node2D:
	var overlay: MovementRangeOverlay

	func _draw() -> void:
		if overlay.is_active and overlay.pathfinder != null:
			overlay.draw_badge_on(self)


func _init() -> void:
	badge = RangeBadge.new()
	badge.name = "Badge"
	badge.overlay = self
	badge.z_index = 3
	add_child(badge)


## Computes and shows the range of [param c] with [param pf] (from Session.make_pathfinder).
func show_range(c: CreatureState, pf: TabletopPathfinder, geo: GridGeometry, enc: EncounterState = null) -> void:
	geometry = geo
	pathfinder = pf
	footprint = c.get_footprint()
	start_cell = c.position
	target_cell = c.position
	speed_ft = TurnEconomy.budget_for(enc, c) # what is left of its turn in a fight
	setup = enc != null and not enc.initiative.in_combat
	pf.compute(start_cell, speed_ft)
	_cover.clear()
	for anchor: Vector2i in pf.get_reachable():
		for dy in footprint:
			for dx in footprint:
				_cover[anchor + Vector2i(dx, dy)] = true
	is_active = true
	free_move = setup
	drag_world_pos = geo.footprint_center(start_cell, footprint)
	_redraw()


## The token center moved to [param world_pos]; [param p_free_move] = Shift held.
func update_drag_pos(world_pos: Vector2, p_free_move: bool = false) -> void:
	if not is_active:
		return
	drag_world_pos = world_pos
	free_move = p_free_move or setup
	target_cell = geometry.world_to_anchor(world_pos, footprint)
	_redraw()


func hide_range() -> void:
	is_active = false
	pathfinder = null
	_cover.clear()
	_redraw()


func set_view_scale(s: float) -> void:
	view_scale = s
	if is_active:
		_redraw()


func _redraw() -> void:
	queue_redraw()
	badge.queue_redraw()


## Where a drop on [param target] lands: the target when the move may end there, else the nearest
## reachable anchor. Free move (and before combat): the target clamped onto the grid.
func get_drop_cell(target: Vector2i, p_free_move: bool = false) -> Vector2i:
	if p_free_move or setup:
		return geometry.clamp_cell(target, footprint)
	if pathfinder == null:
		return start_cell
	return pathfinder.nearest_reachable(target)


func _draw() -> void:
	if not is_active or pathfinder == null:
		return
	var geo := geometry
	if not free_move:
		for cell: Vector2i in _cover:
			var rect := geo.cell_rect(cell)
			draw_rect(rect, TILE_FILL, true)
			draw_rect(rect, TILE_EDGE, false, 1.0)
	var start_rect := geo.cell_rect(start_cell, footprint)
	draw_rect(start_rect, Color(0.2, 0.6, 1.0, 0.35), true)
	draw_rect(start_rect, Color(0.4, 0.8, 1.0, 0.85), false, 2.0)

	var cost := pathfinder.cost_to(target_cell)
	var can_end := pathfinder.can_end_at(target_cell)
	var ok := free_move or can_end
	var path_col := Color("#22c55e") if ok else Color("#ef4444")
	var p_start := geo.footprint_center(start_cell, footprint)
	var w := 3.0 * view_scale
	var shadow := Color(0, 0, 0, 0.5) # keeps the path readable over the green tiles
	if free_move or cost < 0:
		draw_dashed_line(p_start, drag_world_pos, shadow, w * 1.6, 6.0 * view_scale)
		draw_dashed_line(p_start, drag_world_pos, path_col, w * 0.8, 6.0 * view_scale)
	else:
		var pts := PackedVector2Array()
		for cell in pathfinder.path_to(target_cell):
			pts.append(geo.footprint_center(cell, footprint))
		if pts.size() >= 2:
			draw_polyline(pts, shadow, w + 3.0 * view_scale)
			draw_polyline(pts, path_col, w)
		var tail := pts[pts.size() - 1] if not pts.is_empty() else p_start
		draw_dashed_line(tail, drag_world_pos, path_col, w * 0.5, 4.0 * view_scale)
	draw_circle(p_start, 4.0 * view_scale, Color.WHITE)
	draw_rect(geo.cell_rect(target_cell, footprint), Color(path_col, 0.25), true)


func badge_text() -> String:
	var cost := pathfinder.cost_to(target_cell)
	if free_move:
		return "%s (%d ft)" % ["Before combat: anywhere" if setup else "Free move",
			TabletopPathfinder.distance_ft(start_cell, target_cell, pathfinder.diagonal_rule)]
	if cost >= 0 and pathfinder.can_end_at(target_cell):
		return "%d ft / %d ft" % [cost, speed_ft]
	if cost >= 0:
		return "Occupied (%d ft)" % cost
	return "Out of range (%d ft)" % TabletopPathfinder.distance_ft(start_cell, target_cell, pathfinder.diagonal_rule)


## Badge right of the dragged footprint, in screen pixels (never under the token).
func draw_badge_on(ci: CanvasItem) -> void:
	var ok := free_move or pathfinder.can_end_at(target_cell)
	var col := Color("#22c55e") if ok else Color("#ef4444")
	var text := badge_text()
	var font := ThemeDB.fallback_font
	var font_size := 13
	var str_sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var box := Rect2(Vector2(geometry.cell_px * footprint * 0.5 / view_scale + 8.0, -11.0), Vector2(str_sz.x + 16.0, 22.0))
	ci.draw_set_transform(drag_world_pos, 0.0, Vector2(view_scale, view_scale))
	ci.draw_rect(box, Color(0.08, 0.09, 0.13, 0.94), true)
	ci.draw_rect(box, col, false, 1.5)
	ci.draw_string(font, box.position + Vector2(8.0, 5.0 + str_sz.y * 0.75), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)
	ci.draw_set_transform(Vector2.ZERO)
