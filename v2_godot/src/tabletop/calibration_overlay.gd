class_name CalibrationOverlay
extends Node2D

## The grid-calibration tool's drawing: the rectangle the DM drags over N × M cells (with those cells
## marked) and the lattice it would give, over the whole map in gold. Draw-only.

const RECT_FILL := Color(0.99, 0.80, 0.30, 0.10)
const RECT_EDGE := Color(0.99, 0.80, 0.30, 0.95)
const CELL_LINE := Color(0.99, 0.80, 0.30, 0.45)
const LATTICE := Color(0.99, 0.80, 0.30, 0.55)
const LABEL_BG := Color(0.06, 0.06, 0.1, 0.85)

var geometry: GridGeometry = GridGeometry.new()
## The dragged rectangle in map pixels (no area = none).
var rect: Rect2 = Rect2()
## Cells the rectangle is meant to cover.
var counts: Vector2i = Vector2i(5, 3)
## The lattice previewed (MapCalibration keys); {} = none.
var candidate: Dictionary = {}
var view_scale: float = 1.0
var is_active: bool = false


func set_geometry(geo: GridGeometry) -> void:
	geometry = geo
	queue_redraw()


func set_view_scale(s: float) -> void:
	view_scale = s
	queue_redraw()


func set_rect(r: Rect2) -> void:
	rect = r
	queue_redraw()


func set_counts(n: Vector2i) -> void:
	counts = Vector2i(maxi(1, n.x), maxi(1, n.y))
	queue_redraw()


func set_candidate(cal: Dictionary) -> void:
	candidate = cal
	queue_redraw()


func clear() -> void:
	rect = Rect2()
	candidate = {}
	is_active = false
	queue_redraw()


func _draw() -> void:
	if not is_active:
		return
	var map := geometry.map_rect()
	if not candidate.is_empty():
		var cell := float(candidate["cell_px"])
		var o: Vector2 = candidate["origin"]
		var n_cols := int(candidate["cols"])
		var n_rows := int(candidate["rows"])
		if cell >= 2.0 and n_cols * n_rows <= 40000:
			var x0 := maxf(0.0, o.x)
			var x1 := minf(map.size.x, o.x + n_cols * cell)
			var y0 := maxf(0.0, o.y)
			var y1 := minf(map.size.y, o.y + n_rows * cell)
			var w := 1.5 * view_scale
			for i in n_cols + 1:
				var x := o.x + i * cell
				if x >= -0.5 and x <= map.size.x + 0.5:
					draw_line(Vector2(x, y0), Vector2(x, y1), LATTICE, w)
			for j in n_rows + 1:
				var y := o.y + j * cell
				if y >= -0.5 and y <= map.size.y + 0.5:
					draw_line(Vector2(x0, y), Vector2(x1, y), LATTICE, w)
	if rect.size.x < 1.0 or rect.size.y < 1.0:
		return
	var r := rect.abs()
	draw_rect(r, RECT_FILL, true)
	var cw := r.size.x / counts.x
	var ch := r.size.y / counts.y
	for i in range(1, counts.x):
		draw_line(Vector2(r.position.x + i * cw, r.position.y), Vector2(r.position.x + i * cw, r.end.y), CELL_LINE, view_scale)
	for j in range(1, counts.y):
		draw_line(Vector2(r.position.x, r.position.y + j * ch), Vector2(r.end.x, r.position.y + j * ch), CELL_LINE, view_scale)
	draw_rect(r, RECT_EDGE, false, 2.0 * view_scale)
	var hs := 4.0 * view_scale
	for corner in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
		draw_rect(Rect2(corner - Vector2(hs, hs), Vector2(hs, hs) * 2.0), RECT_EDGE, true)
	var text := "%d × %d cells · %.1f × %.1f px per cell" % [counts.x, counts.y, cw, ch]
	var font := ThemeBuilder.app_font()
	var fs := 13
	var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs) * view_scale
	var at := Vector2(r.position.x, r.position.y - 8.0 * view_scale - size.y)
	if at.y < map.position.y:
		at.y = r.end.y + 8.0 * view_scale
	draw_rect(Rect2(at - Vector2(6, 3) * view_scale, size + Vector2(12, 6) * view_scale), LABEL_BG, true)
	draw_set_transform(at + Vector2(0.0, size.y * 0.78), 0.0, Vector2(view_scale, view_scale))
	draw_string(font, Vector2.ZERO, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, RECT_EDGE)
	draw_set_transform(Vector2.ZERO)
