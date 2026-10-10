class_name RulerOverlay
extends Node2D

## Ruler tool: the measured cell path between two cells and its length in feet under the table's
## diagonal rule (5-10-5 or 5). The label keeps a constant screen size (view_scale = 1 / zoom).

const PATH_FILL := Color(0.95, 0.85, 0.35, 0.28)
const START_FILL := Color(0.30, 0.65, 1.0, 0.45)
const END_FILL := Color(0.95, 0.85, 0.35, 0.55)
const LINE := Color(1.0, 0.95, 0.75, 0.95)

var geometry: GridGeometry = GridGeometry.new()
var rule: TabletopPathfinder.DiagonalRule = TabletopPathfinder.DiagonalRule.FIVE_TEN_FIVE
var start_cell: Vector2i = Vector2i.ZERO
var end_cell: Vector2i = Vector2i.ZERO
var distance_ft: int = 0
var is_active: bool = false
var view_scale: float = 1.0


func begin(cell: Vector2i, geo: GridGeometry, p_rule: TabletopPathfinder.DiagonalRule) -> void:
	geometry = geo
	rule = p_rule
	start_cell = cell
	is_active = true
	update_end(cell)


func update_end(cell: Vector2i) -> void:
	end_cell = cell
	distance_ft = TabletopPathfinder.distance_ft(start_cell, end_cell, rule)
	queue_redraw()


func clear() -> void:
	is_active = false
	queue_redraw()


func set_view_scale(s: float) -> void:
	view_scale = s
	if is_active:
		queue_redraw()


## Cells from start to end: the diagonal steps first, then the straight remainder.
func path_cells() -> Array[Vector2i]:
	var out: Array[Vector2i] = [start_cell]
	var c := start_cell
	var d := end_cell - start_cell
	var step := Vector2i(signi(d.x), signi(d.y))
	for i in mini(absi(d.x), absi(d.y)):
		c += step
		out.append(c)
	var straight := Vector2i(step.x, 0) if absi(d.x) > absi(d.y) else Vector2i(0, step.y)
	for i in absi(absi(d.x) - absi(d.y)):
		c += straight
		out.append(c)
	return out


func label_text() -> String:
	var squares := maxi(absi(end_cell.x - start_cell.x), absi(end_cell.y - start_cell.y))
	return "%d ft  (%d sq)" % [distance_ft, squares]


func _draw() -> void:
	if not is_active:
		return
	var geo := geometry
	for cell in path_cells():
		draw_rect(geo.cell_rect(cell), PATH_FILL, true)
	draw_rect(geo.cell_rect(start_cell), START_FILL, true)
	draw_rect(geo.cell_rect(end_cell), END_FILL, true)
	var a := geo.cell_center(start_cell)
	var b := geo.cell_center(end_cell)
	draw_line(a, b, Color(0, 0, 0, 0.5), 4.0 * view_scale)
	draw_line(a, b, LINE, 2.0 * view_scale)
	draw_circle(a, 4.0 * view_scale, LINE)
	draw_circle(b, 4.0 * view_scale, LINE)
	# Label beside the end cell, in screen pixels.
	var text := label_text()
	var font := ThemeDB.fallback_font
	var font_size := 13
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var pad := Vector2(9.0, 6.0)
	var box := Rect2(Vector2(geo.cell_px * 0.6 / view_scale, -sz.y - 8.0), sz + pad * 2.0)
	draw_set_transform(b, 0.0, Vector2(view_scale, view_scale))
	draw_rect(box, Color(0.08, 0.09, 0.13, 0.94), true)
	draw_rect(box, LINE, false, 1.5)
	draw_string(font, box.position + Vector2(pad.x, pad.y + sz.y * 0.75), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)
	draw_set_transform(Vector2.ZERO)
