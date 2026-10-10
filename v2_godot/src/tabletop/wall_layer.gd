class_name WallLayer
extends Node2D

## Draws the encounter's walls (outlined stone runs; bold cells in the walls tool), the stroke and the suggestion.

const STONE_FILL := Color(0.50, 0.52, 0.58, 0.55)
const STONE_HATCH := Color(0.05, 0.06, 0.08, 0.42)
const OUTLINE_DARK := Color(0.05, 0.05, 0.07, 0.92)
const OUTLINE_LIGHT := Color(0.86, 0.88, 0.92, 0.80)
const OUTLINE_PX := 4.0
const OUTLINE_LIGHT_PX := 1.6
const HATCH_MIN_PX := 14.0 # cells smaller than this on screen get no hatching
const ACTIVE_FILL := Color(0.78, 0.20, 0.20, 0.58)
const ACTIVE_EDGE := Color(1.0, 0.50, 0.45, 0.95)
const PAINT_FILL := Color(0.25, 0.85, 0.45, 0.45)
const PAINT_EDGE := Color(0.45, 1.0, 0.60, 0.95)
const ERASE_FILL := Color(1.0, 0.80, 0.20, 0.35)
const ERASE_EDGE := Color(1.0, 0.85, 0.30, 0.95)
const HOVER_EDGE := Color(1.0, 1.0, 1.0, 0.75)
const SUGGEST_FILL := Color(0.25, 0.72, 1.0, 0.42)
const SUGGEST_EDGE := Color(0.60, 0.90, 1.0, 0.95)

var geometry: GridGeometry = GridGeometry.new()
## EncounterState.walls (shared dictionary, read-only here).
var walls: Dictionary = {}
var painting: bool = false
## Off: walls are not drawn while playing (the walls tool still shows them).
var walls_visible: bool = true
var hover_cell: Vector2i = Vector2i(-1, -1)
var stroke_cells: Dictionary = {}
var stroke_on: bool = true
## Cells the wall suggestion proposes (Vector2i -> true), drawn in blue over the map.
var suggestion: Dictionary = {}
## World units per screen pixel (1 / camera zoom): outlines keep their on-screen width.
var view_scale: float = 1.0

var _loops: Array[PackedVector2Array] = []
var _loops_key: int = 0
var _loops_geo: String = ""


func setup(geo: GridGeometry, p_walls: Dictionary) -> void:
	geometry = geo
	walls = p_walls
	queue_redraw()


func set_painting(on: bool) -> void:
	painting = on
	if not on:
		hover_cell = Vector2i(-1, -1)
		stroke_cells = {}
	queue_redraw()


func set_walls_visible(on: bool) -> void:
	if on != walls_visible:
		walls_visible = on
		queue_redraw()


func set_view_scale(s: float) -> void:
	if not is_equal_approx(s, view_scale) and s > 0.0:
		view_scale = s
		queue_redraw()


func set_hover(cell: Vector2i) -> void:
	if cell != hover_cell:
		hover_cell = cell
		queue_redraw()


## Preview of the stroke in progress ([param cells]: Vector2i -> true).
func set_stroke(cells: Dictionary, on: bool) -> void:
	stroke_cells = cells.duplicate()
	stroke_on = on
	queue_redraw()


func clear_stroke() -> void:
	stroke_cells = {}
	queue_redraw()


## The suggested cells ([param cells]: Array of Vector2i; empty clears the preview).
func set_suggestion(cells: Array) -> void:
	suggestion = {}
	for c: Variant in cells:
		if typeof(c) == TYPE_VECTOR2I:
			suggestion[c] = true
	queue_redraw()


## Closed outlines of the wall runs in world coordinates (one loop per outer edge or hole).
func outline_loops() -> Array[PackedVector2Array]:
	var key := walls.hash()
	var geo_key := "%s|%s|%s" % [geometry.cell_px, geometry.origin, geometry.map_px]
	if key != _loops_key or geo_key != _loops_geo:
		_loops_key = key
		_loops_geo = geo_key
		_loops = []
		for loop in WallLayer.trace_outlines(walls):
			var pts := PackedVector2Array()
			for v in loop:
				pts.append(geometry.origin + v * geometry.cell_px)
			_loops.append(pts)
	return _loops


func _draw() -> void:
	if painting:
		_draw_painting()
	elif walls_visible and not walls.is_empty():
		_draw_stone()
	for cell: Variant in suggestion:
		if walls.has(cell):
			continue
		var rect := geometry.cell_rect(cell)
		draw_rect(rect, SUGGEST_FILL, true)
		draw_rect(rect.grow(-1.0), SUGGEST_EDGE, false, 1.5)


func _draw_stone() -> void:
	var cell := geometry.cell_px
	var hatch := PackedVector2Array()
	var hatch_on := cell / maxf(view_scale, 0.0001) >= HATCH_MIN_PX
	for c: Variant in walls:
		var rect := geometry.cell_rect(c)
		draw_rect(rect, STONE_FILL, true)
		if hatch_on:
			# two diagonals per cell, continuous across neighbouring cells
			var p := rect.position
			hatch.append_array([p + Vector2(0, cell * 0.5), p + Vector2(cell * 0.5, 0)])
			hatch.append_array([p + Vector2(0, cell), p + Vector2(cell, 0)])
			hatch.append_array([p + Vector2(cell * 0.5, cell), p + Vector2(cell, cell * 0.5)])
	if not hatch.is_empty():
		draw_multiline(hatch, STONE_HATCH, 1.4 * view_scale)
	var dark_w := OUTLINE_PX * view_scale
	var light_w := OUTLINE_LIGHT_PX * view_scale
	for loop in outline_loops():
		if loop.size() < 3:
			continue
		# start and end mid-edge so the line's two ends meet on a straight piece, not at a corner
		var mid := (loop[0] + loop[1]) * 0.5
		var closed := PackedVector2Array([mid])
		for k in range(1, loop.size()):
			closed.append(loop[k])
		closed.append(loop[0])
		closed.append(mid)
		draw_polyline(closed, OUTLINE_DARK, dark_w, true)
		draw_polyline(closed, OUTLINE_LIGHT, light_w, true)


func _draw_painting() -> void:
	for cell: Variant in walls:
		if stroke_cells.has(cell) and not stroke_on:
			continue # erased by the stroke: drawn as preview below
		var rect := geometry.cell_rect(cell)
		draw_rect(rect, ACTIVE_FILL, true)
		draw_rect(rect.grow(-0.5), ACTIVE_EDGE, false, 2.0)
	for cell: Variant in stroke_cells:
		var rect := geometry.cell_rect(cell)
		if stroke_on:
			if walls.has(cell):
				continue
			draw_rect(rect, PAINT_FILL, true)
			draw_rect(rect.grow(-1.0), PAINT_EDGE, false, 2.0)
		elif walls.has(cell):
			draw_rect(rect, ERASE_FILL, true)
			draw_rect(rect.grow(-1.0), ERASE_EDGE, false, 2.0)
			draw_line(rect.position, rect.end, ERASE_EDGE, 2.0)
			draw_line(Vector2(rect.position.x, rect.end.y), Vector2(rect.end.x, rect.position.y), ERASE_EDGE, 2.0)
	if geometry.in_bounds(hover_cell):
		draw_rect(geometry.cell_rect(hover_cell).grow(-1.0), HOVER_EDGE, false, 2.0)


## Boundary loops of a set of cells (Vector2i -> any) as grid-corner points, straight runs merged.
## Each loop runs clockwise around wall (screen axes, y down); where two cells touch only at a corner the
## loops do not cross.
static func trace_outlines(cells: Dictionary) -> Array[PackedVector2Array]:
	# directed boundary edges, wall on the right: start corner -> Array of end corners
	var out_edges := {}
	for k: Variant in cells:
		if typeof(k) != TYPE_VECTOR2I:
			continue
		var c: Vector2i = k
		if not cells.has(c + Vector2i(0, -1)):
			_add_edge(out_edges, c, c + Vector2i(1, 0))
		if not cells.has(c + Vector2i(1, 0)):
			_add_edge(out_edges, c + Vector2i(1, 0), c + Vector2i(1, 1))
		if not cells.has(c + Vector2i(0, 1)):
			_add_edge(out_edges, c + Vector2i(1, 1), c + Vector2i(0, 1))
		if not cells.has(c + Vector2i(-1, 0)):
			_add_edge(out_edges, c + Vector2i(0, 1), c)
	var loops: Array[PackedVector2Array] = []
	var starts := out_edges.keys()
	starts.sort()
	for s0: Vector2i in starts:
		while not (out_edges[s0] as Array).is_empty():
			var pts: Array[Vector2i] = [s0]
			var prev := s0
			var cur: Vector2i = (out_edges[s0] as Array).pop_back()
			var guard := 0
			while cur != s0 and guard < 1000000:
				guard += 1
				pts.append(cur)
				var nexts: Array = out_edges.get(cur, [])
				if nexts.is_empty():
					break
				var nxt := _pick_turn(prev, cur, nexts)
				nexts.erase(nxt)
				prev = cur
				cur = nxt
			loops.append(_simplify(pts))
	return loops


static func _add_edge(edges: Dictionary, a: Vector2i, b: Vector2i) -> void:
	if not edges.has(a):
		edges[a] = []
	(edges[a] as Array).append(b)


## At a corner shared by two diagonal cells, turn right (towards the wall) so the loops stay separate.
static func _pick_turn(prev: Vector2i, cur: Vector2i, nexts: Array) -> Vector2i:
	if nexts.size() == 1:
		return nexts[0]
	var d_in := cur - prev
	var right := Vector2i(-d_in.y, d_in.x)
	for n: Vector2i in nexts:
		if n - cur == right:
			return n
	return nexts[0]


static func _simplify(pts: Array[Vector2i]) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := pts.size()
	for i in n:
		var a := pts[(i - 1 + n) % n]
		var b := pts[i]
		var c := pts[(i + 1) % n]
		if (b - a) != (c - b) or n <= 4:
			out.append(Vector2(b))
	return out
