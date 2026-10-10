class_name TabletopPathfinder
extends RefCounted

## 5e grid movement in integer feet: binary-heap Dijkstra over (cell, diagonal parity), footprint-aware.

## FIVE_TEN_FIVE = DMG variant (every second diagonal costs 10 ft), FIVE_FEET = PHB.
enum DiagonalRule { FIVE_TEN_FIVE, FIVE_FEET }
## BLOCK_IF_BOTH = no squeezing between two orthogonally adjacent obstacles; BLOCK_IF_ANY = no corner touched at all.
enum CornerRule { BLOCK_IF_BOTH, BLOCK_IF_ANY }

const FEET_PER_SQUARE := 5
const _INF := 2147483647
const _DIRS_X: Array[int] = [1, -1, 0, 0, 1, 1, -1, -1]
const _DIRS_Y: Array[int] = [0, 0, 1, -1, 1, -1, 1, -1]

var cols: int = 0
var rows: int = 0
## Vector2i -> anything; impassable (EncounterState.walls can be passed directly).
var walls: Dictionary = {}
## Extra impassable cells (e.g. hostile creatures).
var blocked: Dictionary = {}
## Passable cells where the move may not end (other creatures).
var no_stop: Dictionary = {}
## Squares per side of the moving creature; its anchor is the top-left cell.
var footprint: int = 1
var diagonal_rule: DiagonalRule = DiagonalRule.FIVE_TEN_FIVE
var corner_rule: CornerRule = CornerRule.BLOCK_IF_BOTH

var start_cell: Vector2i = Vector2i.ZERO
var budget_ft: int = 0
var _dist := PackedInt32Array()
var _prev := PackedInt32Array()
var _fit := PackedByteArray()
var _stop_ok := PackedByteArray()
var _reach: Dictionary = {}
var _computed := false
# Grid snapshot of the last compute(), so queries stay valid when members change afterwards.
var _w := 0
var _h := 0
var _n := 1


func _init(p_cols: int = 0, p_rows: int = 0, p_walls: Dictionary = {},
		p_rule: DiagonalRule = DiagonalRule.FIVE_TEN_FIVE) -> void:
	cols = p_cols
	rows = p_rows
	walls = p_walls
	diagonal_rule = p_rule


## {anchor: cost_ft} of the cells where the move may end (the start included with 0). The start is always a
## valid origin, even off-grid or on a wall, so a token placed there can walk back. Do not modify the result.
func compute(start: Vector2i, max_ft: int) -> Dictionary:
	start_cell = start
	budget_ft = maxi(0, max_ft)
	_reach = {}
	_computed = true
	var w := maxi(0, cols)
	var h := maxi(0, rows)
	var n := clampi(footprint, 1, 8)
	_w = w
	_h = h
	_n = n
	var ncell := w * h
	_build_masks(w, h, n)
	var dist := PackedInt32Array()
	dist.resize(ncell * 2)
	dist.fill(_INF)
	var prev := PackedInt32Array()
	prev.resize(ncell * 2)
	prev.fill(-1)
	var fit := _fit
	var ax_max := w - n
	var ay_max := h - n
	var five_ten := diagonal_rule == DiagonalRule.FIVE_TEN_FIVE
	var any_corner := corner_rule == CornerRule.BLOCK_IF_ANY
	var limit := budget_ft
	var heap := PackedInt64Array()
	heap.resize(64)
	var hsize := 0
	var start_inside := start.x >= 0 and start.y >= 0 and start.x <= ax_max and start.y <= ay_max
	if start_inside:
		var s0 := (start.y * w + start.x) * 2
		dist[s0] = 0
		heap[0] = s0
		hsize = 1
	else:
		# Off-grid origin: seed its in-grid neighbours (prev = -2 means "from the start").
		for dir in 8:
			var dx: int = _DIRS_X[dir]
			var dy: int = _DIRS_Y[dir]
			var nx := start.x + dx
			var ny := start.y + dy
			if nx < 0 or ny < 0 or nx > ax_max or ny > ay_max or fit[ny * w + nx] == 0:
				continue
			var parity := 0
			if dx != 0 and dy != 0:
				var a_ok := _fit_at(start.x + dx, start.y, w, ax_max, ay_max)
				var b_ok := _fit_at(start.x, start.y + dy, w, ax_max, ay_max)
				if (any_corner and (not a_ok or not b_ok)) or (not a_ok and not b_ok):
					continue
				parity = 1 if five_ten else 0
			if FEET_PER_SQUARE > limit:
				continue
			var s := (ny * w + nx) * 2 + parity
			if FEET_PER_SQUARE < dist[s]:
				dist[s] = FEET_PER_SQUARE
				prev[s] = -2
				if hsize == heap.size():
					heap.resize(hsize * 2)
				# push (sift up)
				var key := (FEET_PER_SQUARE << 32) | s
				var i := hsize
				hsize += 1
				while i > 0:
					var parent := (i - 1) >> 1
					var pv := heap[parent]
					if pv <= key:
						break
					heap[i] = pv
					i = parent
				heap[i] = key
		if hsize == 0 and w > 0 and h > 0 and ax_max >= 0 and ay_max >= 0:
			# Farther than one cell outside: walk back to the nearest fitting anchor.
			var anchor := _nearest_fit(start, w, ax_max, ay_max)
			if anchor.x >= 0:
				var cost := maxi(FEET_PER_SQUARE, distance_ft(start, anchor, diagonal_rule))
				if cost <= limit:
					var s := (anchor.y * w + anchor.x) * 2
					dist[s] = cost
					prev[s] = -2
					heap[0] = (cost << 32) | s
					hsize = 1
	while hsize > 0:
		# pop min (sift down)
		var top := heap[0]
		hsize -= 1
		if hsize > 0:
			var last := heap[hsize]
			var i := 0
			while true:
				var l := 2 * i + 1
				if l >= hsize:
					break
				var c := l
				if l + 1 < hsize and heap[l + 1] < heap[l]:
					c = l + 1
				if heap[c] >= last:
					break
				heap[i] = heap[c]
				i = c
			heap[i] = last
		var cost := top >> 32
		var state := top & 0xFFFFFFFF
		if cost > dist[state]:
			continue
		var cell := state >> 1
		var par := state & 1
		var x := cell % w
		@warning_ignore("integer_division")
		var y := cell / w
		for dir in 8:
			var dx: int = _DIRS_X[dir]
			var dy: int = _DIRS_Y[dir]
			var nx := x + dx
			var ny := y + dy
			if nx < 0 or ny < 0 or nx > ax_max or ny > ay_max:
				continue
			var ncell_idx := ny * w + nx
			if fit[ncell_idx] == 0:
				continue
			var step := FEET_PER_SQUARE
			var npar := par
			if dx != 0 and dy != 0:
				var a_ok := fit[y * w + nx] != 0
				var b_ok := fit[ny * w + x] != 0
				if any_corner:
					if not a_ok or not b_ok:
						continue
				elif not a_ok and not b_ok:
					continue
				if five_ten:
					if par == 1:
						step = FEET_PER_SQUARE * 2
					npar = 1 - par
			var nd := cost + step
			if nd > limit:
				continue
			var ns := ncell_idx * 2 + npar
			if nd < dist[ns]:
				dist[ns] = nd
				prev[ns] = state
				if hsize == heap.size():
					heap.resize(hsize * 2)
				var key := (nd << 32) | ns
				var i := hsize
				hsize += 1
				while i > 0:
					var parent := (i - 1) >> 1
					var pv := heap[parent]
					if pv <= key:
						break
					heap[i] = pv
					i = parent
				heap[i] = key
	_dist = dist
	_prev = prev
	var stop_ok := _stop_ok
	for idx in ncell:
		var d := mini(dist[idx * 2], dist[idx * 2 + 1])
		if d <= limit and stop_ok[idx] != 0:
			@warning_ignore("integer_division")
			_reach[Vector2i(idx % w, idx / w)] = d
	_reach[start] = 0
	return _reach


## Empty before compute().
func get_reachable() -> Dictionary:
	return _reach


## Feet to [param cell] (no-stop cells included), -1 when unreachable.
func cost_to(cell: Vector2i) -> int:
	if not _computed:
		return -1
	if cell == start_cell:
		return 0
	var s := _best_state(cell)
	return -1 if s < 0 else _dist[s]


func can_end_at(cell: Vector2i) -> bool:
	return _reach.has(cell)


## [start, ..., cell], or [] when unreachable.
func path_to(cell: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if not _computed:
		return out
	if cell == start_cell:
		out.append(start_cell)
		return out
	var s := _best_state(cell)
	if s < 0:
		return out
	var w := maxi(1, _w)
	var rev: Array[Vector2i] = []
	var guard := _prev.size() + 2
	while s >= 0 and guard > 0:
		var c := s >> 1
		@warning_ignore("integer_division")
		rev.append(Vector2i(c % w, c / w))
		s = _prev[s]
		guard -= 1
	if s == -2:
		rev.append(start_cell) # an off-grid origin is not a grid state
	rev.reverse()
	return rev


## Closest end-able cell (Euclidean, ties -> cheaper), e.g. to clamp a drop.
func nearest_reachable(target: Vector2i) -> Vector2i:
	if _reach.has(target):
		return target
	var best := start_cell
	var best_d2 := INF
	var best_cost := _INF
	for c: Vector2i in _reach:
		var d2 := float((c - target).length_squared())
		var cost: int = _reach[c]
		if d2 < best_d2 or (d2 == best_d2 and cost < best_cost):
			best = c
			best_d2 = d2
			best_cost = cost
	return best


## Straight-line grid distance ignoring walls (the ruler).
static func distance_ft(a: Vector2i, b: Vector2i, rule: DiagonalRule = DiagonalRule.FIVE_TEN_FIVE) -> int:
	var dx := absi(a.x - b.x)
	var dy := absi(a.y - b.y)
	var diag := mini(dx, dy)
	var straight := maxi(dx, dy) - diag
	if rule == DiagonalRule.FIVE_FEET:
		return (diag + straight) * FEET_PER_SQUARE
	return (straight + diag + floori(diag / 2.0)) * FEET_PER_SQUARE


## Ruler waypoints; the 5-10-5 parity carries across legs.
static func path_length_ft(points: Array[Vector2i], rule: DiagonalRule = DiagonalRule.FIVE_TEN_FIVE) -> int:
	var total := 0
	var diagonals := 0
	for i in range(1, points.size()):
		var dx := absi(points[i].x - points[i - 1].x)
		var dy := absi(points[i].y - points[i - 1].y)
		var diag := mini(dx, dy)
		var straight := maxi(dx, dy) - diag
		total += straight * FEET_PER_SQUARE
		for k in diag:
			if rule == DiagonalRule.FIVE_TEN_FIVE and (diagonals + k) % 2 == 1:
				total += FEET_PER_SQUARE * 2
			else:
				total += FEET_PER_SQUARE
		diagonals += diag
	return total


func _best_state(cell: Vector2i) -> int:
	if cell.x < 0 or cell.y < 0 or cell.x > _w - _n or cell.y > _h - _n:
		return -1
	var w := _w
	var s0 := (cell.y * w + cell.x) * 2
	var d0 := _dist[s0]
	var d1 := _dist[s0 + 1]
	if d0 == _INF and d1 == _INF:
		return -1
	return s0 if d0 <= d1 else s0 + 1


## (-1, -1) when no anchor fits.
func _nearest_fit(p: Vector2i, w: int, ax_max: int, ay_max: int) -> Vector2i:
	var clamped := Vector2i(clampi(p.x, 0, ax_max), clampi(p.y, 0, ay_max))
	if _fit[clamped.y * w + clamped.x] != 0:
		return clamped
	var best := Vector2i(-1, -1)
	var best_d2 := 2147483647
	for y in range(0, ay_max + 1):
		for x in range(0, ax_max + 1):
			if _fit[y * w + x] == 0:
				continue
			var d2 := (x - p.x) * (x - p.x) + (y - p.y) * (y - p.y)
			if d2 < best_d2:
				best_d2 = d2
				best = Vector2i(x, y)
	return best


func _fit_at(x: int, y: int, w: int, ax_max: int, ay_max: int) -> bool:
	if x < 0 or y < 0 or x > ax_max or y > ay_max:
		return false
	return _fit[y * w + x] != 0


## _fit[i]: anchor i is in bounds with no obstacle under the footprint; _stop_ok[i]: it overlaps no no_stop cell.
func _build_masks(w: int, h: int, n: int) -> void:
	var ncell := w * h
	var obstacle := PackedByteArray()
	obstacle.resize(ncell)
	obstacle.fill(0)
	var nostop := PackedByteArray()
	nostop.resize(ncell)
	nostop.fill(0)
	for src: Dictionary in [walls, blocked]:
		for k: Variant in src:
			if typeof(k) == TYPE_VECTOR2I:
				var c: Vector2i = k
				if c.x >= 0 and c.y >= 0 and c.x < w and c.y < h:
					obstacle[c.y * w + c.x] = 1
	for k: Variant in no_stop:
		if typeof(k) == TYPE_VECTOR2I:
			var c: Vector2i = k
			if c.x >= 0 and c.y >= 0 and c.x < w and c.y < h:
				nostop[c.y * w + c.x] = 1
	_fit = PackedByteArray()
	_fit.resize(ncell)
	_fit.fill(0)
	_stop_ok = PackedByteArray()
	_stop_ok.resize(ncell)
	_stop_ok.fill(0)
	if n == 1:
		for i in ncell:
			_fit[i] = 1 - obstacle[i]
			_stop_ok[i] = 1 - nostop[i]
		return
	var obs_sum := _prefix(obstacle, w, h)
	var ns_sum := _prefix(nostop, w, h)
	var sw := w + 1
	for y in range(0, h - n + 1):
		for x in range(0, w - n + 1):
			var a := y * sw + x
			var b := y * sw + x + n
			var c2 := (y + n) * sw + x
			var d := (y + n) * sw + x + n
			if obs_sum[d] - obs_sum[b] - obs_sum[c2] + obs_sum[a] == 0:
				_fit[y * w + x] = 1
			if ns_sum[d] - ns_sum[b] - ns_sum[c2] + ns_sum[a] == 0:
				_stop_ok[y * w + x] = 1


static func _prefix(grid: PackedByteArray, w: int, h: int) -> PackedInt32Array:
	var sw := w + 1
	var s := PackedInt32Array()
	s.resize(sw * (h + 1))
	s.fill(0)
	for y in h:
		var row := 0
		for x in w:
			row += grid[y * w + x]
			s[(y + 1) * sw + x + 1] = s[y * sw + x + 1] + row
	return s
