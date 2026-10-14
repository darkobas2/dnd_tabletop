class_name GridOverlay
extends Node2D

## Square tactical grid: the geometry's cols x rows lattice from its origin, clipped to the map. Draw-only.

@export var grid_color: Color = Color(1.0, 1.0, 1.0, 0.22)
@export var show_grid: bool = false

var geometry: GridGeometry = GridGeometry.new()


func setup(geo: GridGeometry) -> void:
	geometry = geo
	queue_redraw()


func set_grid_visible(on: bool) -> void:
	show_grid = on
	queue_redraw()


func _draw() -> void:
	if not show_grid:
		return
	var g := geometry
	if g.cell_px <= 0.0:
		return
	var grid := g.grid_rect()
	var x0 := maxf(0.0, grid.position.x)
	var x1 := minf(g.map_px.x, grid.end.x)
	var y0 := maxf(0.0, grid.position.y)
	var y1 := minf(g.map_px.y, grid.end.y)
	for i in range(g.cols + 1):
		var x := grid.position.x + i * g.cell_px
		if x >= -0.5 and x <= g.map_px.x + 0.5:
			draw_line(Vector2(x, y0), Vector2(x, y1), grid_color, 1.0)
	for j in range(g.rows + 1):
		var y := grid.position.y + j * g.cell_px
		if y >= -0.5 and y <= g.map_px.y + 0.5:
			draw_line(Vector2(x0, y), Vector2(x1, y), grid_color, 1.0)
