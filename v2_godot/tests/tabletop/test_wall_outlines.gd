extends "res://tests/lib/assertions.gd"

## WallLayer's merged outlines: one closed loop per run edge (holes included), straight runs merged, corner-touching
## cells kept apart, loops clockwise on screen around the walls, world positions on the grid, and the
## display switches (walls hidden while playing, shown by the walls tool).
## Run: godot --headless --path . -s res://tests/tabletop/test_wall_outlines.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_shapes()
	_test_random_sets()
	_test_layer()
	finish()


func _cells(list: Array) -> Dictionary:
	var out := {}
	for c: Vector2i in list:
		out[c] = true
	return out


## Twice the signed area (shoelace, screen axes): positive = clockwise on screen.
func _area2(loop: PackedVector2Array) -> float:
	var a := 0.0
	for i in loop.size():
		a += loop[i].cross(loop[(i + 1) % loop.size()])
	return a


func _sizes(loops: Array[PackedVector2Array]) -> Array[int]:
	var out: Array[int] = []
	for l in loops:
		out.append(l.size())
	out.sort()
	return out


func _test_shapes() -> void:
	section("outline shapes")
	check(WallLayer.trace_outlines({}).is_empty(), "no walls: no loop")
	var one := WallLayer.trace_outlines(_cells([Vector2i(2, 3)]))
	check(one.size() == 1 and one[0].size() == 4 and is_equal_approx(_area2(one[0]), 2.0), "a single cell: a clockwise square")
	var corners := {}
	for p in one[0]:
		corners[Vector2i(p)] = true
	check(corners.has(Vector2i(2, 3)) and corners.has(Vector2i(3, 4)), "...on its own corners")
	var run := WallLayer.trace_outlines(_cells([Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 0)]))
	check(run.size() == 1 and run[0].size() == 4 and is_equal_approx(_area2(run[0]), 8.0), "a straight run of 4: one rectangle, no inner corners")
	var ell := WallLayer.trace_outlines(_cells([Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1)]))
	check(ell.size() == 1 and ell[0].size() == 6, "an L of 3: one outline of 6 corners")
	var ring_cells := []
	for y in 3:
		for x in 3:
			if not (x == 1 and y == 1):
				ring_cells.append(Vector2i(x, y))
	var ring := WallLayer.trace_outlines(_cells(ring_cells))
	var areas: Array[float] = []
	for l in ring:
		areas.append(_area2(l) * 0.5)
	areas.sort()
	check(ring.size() == 2 and _sizes(ring) == [4, 4] and areas == [-1.0, 9.0], "a ring: outer edge and hole (areas %s)" % str(areas))
	var diag := WallLayer.trace_outlines(_cells([Vector2i(0, 0), Vector2i(1, 1)]))
	check(diag.size() == 2 and _sizes(diag) == [4, 4], "cells touching at a corner keep two separate squares")
	var checker := []
	for y in 4:
		for x in 4:
			if (x + y) % 2 == 0:
				checker.append(Vector2i(x, y))
	var cl := WallLayer.trace_outlines(_cells(checker))
	check(cl.size() == 8 and _sizes(cl).count(4) == 8, "a checkerboard: one square per cell (%d loops)" % cl.size())


func _test_random_sets() -> void:
	section("outline invariants on random wall sets")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var ok_area := true
	var ok_closed := true
	for k in 30:
		var cells := {}
		for i in rng.randi_range(1, 60):
			cells[Vector2i(rng.randi_range(0, 9), rng.randi_range(0, 9))] = true
		var total := 0.0
		for l in WallLayer.trace_outlines(cells):
			total += _area2(l) * 0.5
			for i in l.size():
				var a := l[i]
				var b := l[(i + 1) % l.size()]
				# axis-aligned unit-lattice edges only
				ok_closed = ok_closed and (is_equal_approx(a.x, b.x) or is_equal_approx(a.y, b.y)) and a != b
		ok_area = ok_area and is_equal_approx(total, float(cells.size()))
	check(ok_area, "the signed loop areas add up to the cell count (30 random sets)")
	check(ok_closed, "every loop edge is a horizontal or vertical grid line")


func _test_layer() -> void:
	section("wall layer")
	var layer := WallLayer.new()
	var geo := GridGeometry.calibrated(40.0, Vector2(10, 5), 20, 14, Vector2(810, 565))
	var walls := _cells([Vector2i(1, 1), Vector2i(2, 1)])
	layer.setup(geo, walls)
	var loops := layer.outline_loops()
	var xs: Array[float] = []
	var ys: Array[float] = []
	for p in loops[0]:
		xs.append(p.x)
		ys.append(p.y)
	check(loops.size() == 1 and xs.min() == 50.0 and xs.max() == 130.0 and ys.min() == 45.0 and ys.max() == 85.0,
		"outlines in map pixels on the calibrated grid (x %s..%s, y %s..%s)" % [xs.min(), xs.max(), ys.min(), ys.max()])
	walls[Vector2i(3, 1)] = true
	check(layer.outline_loops()[0].size() == 4 and (layer.outline_loops()[0] as PackedVector2Array).has(Vector2(170, 45)),
		"a wall added to the shared dictionary is picked up on the next draw")
	layer.set_walls_visible(false)
	check(not layer.walls_visible, "hidden while playing")
	layer.set_painting(true)
	check(layer.painting and not layer.walls_visible, "the walls tool draws them regardless (painting style)")
	layer.set_view_scale(0.5)
	check(is_equal_approx(layer.view_scale, 0.5), "view scale kept for the on-screen outline width")
	layer.set_view_scale(0.0)
	check(is_equal_approx(layer.view_scale, 0.5), "a zero view scale is ignored")
	layer.free()
