class_name HiddenLayer
extends Node2D

## The DM's cover on the 2D table (EncounterState.hidden): covered cells dimmed with a violet edge (the players see them
## black), and the cover tool's stroke and hover.

const COVER_FILL := Color(0.03, 0.02, 0.08, 0.62)
const COVER_EDGE := Color(0.65, 0.55, 1.0, 0.55)
const PAINT_FILL := Color(0.30, 0.20, 0.65, 0.55)
const REVEAL_FILL := Color(1.0, 0.85, 0.30, 0.30)
const REVEAL_EDGE := Color(1.0, 0.85, 0.30, 0.95)
const HOVER_EDGE := Color(1.0, 1.0, 1.0, 0.75)

var geometry: GridGeometry = GridGeometry.new()
## EncounterState.hidden (shared dictionary, read-only here).
var cells: Dictionary = {}
var painting: bool = false
var hover_cell: Vector2i = Vector2i(-1, -1)
var stroke_cells: Dictionary = {}
var stroke_on: bool = true
## World units per screen pixel (1 / camera zoom): edges keep their on-screen width.
var view_scale: float = 1.0


func setup(geo: GridGeometry, p_cells: Dictionary) -> void:
	geometry = geo
	cells = p_cells
	queue_redraw()


func set_painting(on: bool) -> void:
	painting = on
	if not on:
		hover_cell = Vector2i(-1, -1)
		stroke_cells = {}
	queue_redraw()


func set_hover(cell: Vector2i) -> void:
	if cell != hover_cell:
		hover_cell = cell
		queue_redraw()


func set_stroke(p_cells: Dictionary, on: bool) -> void:
	stroke_cells = p_cells
	stroke_on = on
	queue_redraw()


func clear_stroke() -> void:
	stroke_cells = {}
	queue_redraw()


func set_view_scale(s: float) -> void:
	if not is_equal_approx(s, view_scale):
		view_scale = s
		if not cells.is_empty():
			queue_redraw()


func _draw() -> void:
	var geo := geometry
	# one rectangle per run of a row: no seams, no double blending
	for run in runs(cells):
		draw_rect(geo.cell_rect(run[0]).merge(geo.cell_rect(run[1])), COVER_FILL, true)
	var w := 1.5 * view_scale
	for cell: Vector2i in cells:
		var r := geo.cell_rect(cell)
		for side: Array in [[Vector2i.UP, r.position, Vector2(r.end.x, r.position.y)],
				[Vector2i.DOWN, Vector2(r.position.x, r.end.y), r.end],
				[Vector2i.LEFT, r.position, Vector2(r.position.x, r.end.y)],
				[Vector2i.RIGHT, Vector2(r.end.x, r.position.y), r.end]]:
			if not cells.has(cell + (side[0] as Vector2i)):
				draw_line(side[1], side[2], COVER_EDGE, w)
	for cell: Vector2i in stroke_cells:
		var r := geo.cell_rect(cell)
		if stroke_on:
			draw_rect(r, PAINT_FILL, true)
		else:
			draw_rect(r, REVEAL_FILL, true)
			draw_rect(r, REVEAL_EDGE, false, w)
	if painting and hover_cell.x >= 0 and geo.in_bounds(hover_cell):
		draw_rect(geo.cell_rect(hover_cell), HOVER_EDGE, false, w)


## [[first, last], ...]: the horizontal runs of [param p_cells], row by row.
static func runs(p_cells: Dictionary) -> Array:
	var rows := {}
	for cell: Vector2i in p_cells:
		if not rows.has(cell.y):
			rows[cell.y] = []
		(rows[cell.y] as Array).append(cell.x)
	var out := []
	for y: int in rows:
		var xs: Array = rows[y]
		xs.sort()
		var start: int = xs[0]
		var prev: int = start
		for i in range(1, xs.size() + 1):
			var x: int = xs[i] if i < xs.size() else -2
			if x != prev + 1:
				out.append([Vector2i(start, y), Vector2i(prev, y)])
				start = x
			prev = x
	return out
