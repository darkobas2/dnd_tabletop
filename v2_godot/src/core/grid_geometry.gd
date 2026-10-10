class_name GridGeometry
extends RefCounted

## Square cells over the map image. The V1 grid starts at the image corner with cell = width / cols and
## rows = the rows visible; a calibrated grid (printed grid, DM measurement) has its own cell size and an
## origin, the pixel corner of cell (0, 0), up to half a cell outside the image. Cells are Vector2i(col, row).

const FEET_PER_CELL := 5
const DEFAULT_COLS := 20
## Until the map's native size is known.
const PLACEHOLDER_CELL_PX := 64.0

static var _wxh_re: RegEx = null

var cols: int = DEFAULT_COLS
var rows: int = DEFAULT_COLS
var cell_px: float = PLACEHOLDER_CELL_PX
## Pixel corner of cell (0, 0); ZERO for the V1 grid.
var origin: Vector2 = Vector2.ZERO
var map_px: Vector2 = Vector2(DEFAULT_COLS * PLACEHOLDER_CELL_PX, DEFAULT_COLS * PLACEHOLDER_CELL_PX)


## A zero size builds a square placeholder of [param p_cols] cells.
func _init(p_cols: int = DEFAULT_COLS, p_map_px: Vector2 = Vector2.ZERO) -> void:
	setup(p_cols, p_map_px)


## V1 grid: cell = width / cols from the image corner, rows = the rows the image shows.
func setup(p_cols: int, p_map_px: Vector2) -> void:
	cols = maxi(1, p_cols)
	if p_map_px.x <= 0.0 or p_map_px.y <= 0.0:
		p_map_px = Vector2(cols, cols) * PLACEHOLDER_CELL_PX
	map_px = p_map_px
	cell_px = map_px.x / float(cols)
	origin = Vector2.ZERO
	rows = maxi(1, roundi(map_px.y / cell_px))


## Calibrated grid: [param p_origin] is the pixel corner of cell (0, 0); cols/rows come from the caller.
func setup_calibrated(p_cell_px: float, p_origin: Vector2, p_cols: int, p_rows: int, p_map_px: Vector2) -> void:
	map_px = p_map_px if p_map_px.x > 0.0 and p_map_px.y > 0.0 else Vector2(maxi(1, p_cols), maxi(1, p_rows)) * PLACEHOLDER_CELL_PX
	cell_px = p_cell_px if p_cell_px > 0.0 and is_finite(p_cell_px) else map_px.x / float(maxi(1, p_cols))
	origin = p_origin if p_origin.is_finite() else Vector2.ZERO
	cols = maxi(1, p_cols)
	rows = maxi(1, p_rows)


static func calibrated(p_cell_px: float, p_origin: Vector2, p_cols: int, p_rows: int, p_map_px: Vector2) -> GridGeometry:
	var g := GridGeometry.new()
	g.setup_calibrated(p_cell_px, p_origin, p_cols, p_rows, p_map_px)
	return g


static func placeholder(dims: Vector2i) -> GridGeometry:
	var g := GridGeometry.new(dims.x, Vector2(maxi(1, dims.x), maxi(1, dims.y)) * PLACEHOLDER_CELL_PX)
	return g


## True when the grid is not V1's width / cols lattice from the image corner.
func is_calibrated() -> bool:
	return origin != Vector2.ZERO or not is_equal_approx(cell_px * cols, map_px.x)


func equals(other: GridGeometry) -> bool:
	return other != null and cols == other.cols and rows == other.rows and map_px == other.map_px \
		and is_equal_approx(cell_px, other.cell_px) and origin.is_equal_approx(other.origin)


func size_cells() -> Vector2i:
	return Vector2i(cols, rows)


## The image.
func map_rect() -> Rect2:
	return Rect2(Vector2.ZERO, map_px)


## The cols x rows lattice (may stick out of the image by less than half a cell).
func grid_rect() -> Rect2:
	return Rect2(origin, Vector2(cols, rows) * cell_px)


func cell_origin(cell: Vector2i) -> Vector2:
	return origin + Vector2(cell) * cell_px


func cell_center(cell: Vector2i) -> Vector2:
	return origin + (Vector2(cell) + Vector2(0.5, 0.5)) * cell_px


## [param n] x [param n] footprint anchored at [param cell].
func cell_rect(cell: Vector2i, n: int = 1) -> Rect2:
	return Rect2(cell_origin(cell), Vector2(n, n) * cell_px)


func footprint_center(cell: Vector2i, n: int = 1) -> Vector2:
	return origin + (Vector2(cell) + Vector2(n, n) * 0.5) * cell_px


## Floor, not clamped.
func world_to_cell(p: Vector2) -> Vector2i:
	var c := (p - origin) / cell_px
	return Vector2i(floori(c.x), floori(c.y))


## Continuous: (2.5, 3.5) is the center of cell (2, 3), (3.0, 4.0) a grid intersection.
func world_to_cells(p: Vector2) -> Vector2:
	return (p - origin) / cell_px


func cells_to_world(c: Vector2) -> Vector2:
	return origin + c * cell_px


## Footprint anchor whose center follows [param p] (token drops).
func world_to_anchor(p: Vector2, n: int = 1) -> Vector2i:
	var c := (p - origin) / cell_px - Vector2(n, n) * 0.5
	return Vector2i(roundi(c.x), roundi(c.y))


## Keeps the whole [param n]-square footprint inside the grid.
func clamp_cell(cell: Vector2i, n: int = 1) -> Vector2i:
	return Vector2i(clampi(cell.x, 0, maxi(0, cols - n)), clampi(cell.y, 0, maxi(0, rows - n)))


func in_bounds(cell: Vector2i, n: int = 1) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x + n <= cols and cell.y + n <= rows


func cells_to_px(cells: float) -> float:
	return cells * cell_px


func px_to_cells(px: float) -> float:
	return px / cell_px


func feet_to_px(feet: float) -> float:
	return feet / FEET_PER_CELL * cell_px


func duplicate_geometry() -> GridGeometry:
	return GridGeometry.calibrated(cell_px, origin, cols, rows, map_px)


## V1 priority: 1. adventure maps[file_name] with a valid "w" (rows from the aspect without "h"; an empty
## entry is ignored like V1's `if cfg:`), 2. "(\d+)x(\d+)" in the file name, 3. 20 columns and rows from
## the image aspect (20 when unknown).
static func resolve_dims(file_name: String, adventure_maps: Dictionary, img_px: Vector2) -> Vector2i:
	var entry: Variant = adventure_maps.get(file_name)
	if typeof(entry) == TYPE_DICTIONARY and not (entry as Dictionary).is_empty():
		var w := _positive_int((entry as Dictionary).get("w"))
		if w >= 1:
			var h := _positive_int((entry as Dictionary).get("h"))
			return Vector2i(w, h if h >= 1 else rows_for(w, img_px))
	var fd := filename_dims(file_name)
	if fd != Vector2i.ZERO:
		return fd
	return Vector2i(DEFAULT_COLS, rows_for(DEFAULT_COLS, img_px))


## V1's "(\d+)x(\d+)" file-name rule (lower-case x, at most 4 digits); ZERO when absent.
static func filename_dims(file_name: String) -> Vector2i:
	if _wxh_re == null:
		_wxh_re = RegEx.new()
		_wxh_re.compile("(\\d+)\\s*x\\s*(\\d+)")
	var m := _wxh_re.search(file_name)
	if m != null and m.get_string(1).length() <= 4 and m.get_string(2).length() <= 4:
		var fw := m.get_string(1).to_int()
		var fh := m.get_string(2).to_int()
		if fw >= 1 and fh >= 1:
			return Vector2i(fw, fh)
	return Vector2i.ZERO


## = p_cols when the image size is unknown.
static func rows_for(p_cols: int, img_px: Vector2) -> int:
	if img_px.x <= 0.0 or img_px.y <= 0.0:
		return maxi(1, p_cols)
	return maxi(1, roundi(p_cols * img_px.y / img_px.x))


static func _positive_int(v: Variant) -> int:
	if typeof(v) == TYPE_INT:
		return v
	if typeof(v) == TYPE_FLOAT and is_finite(float(v)):
		return roundi(float(v))
	return 0
