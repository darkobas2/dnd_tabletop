class_name MapGridPreview
extends Control

## Map preview with the grid drawn the way the tabletop draws it: the calibrated lattice when one is
## known, else V1's square cells (cell = width / cols, rows follow the image height). While editable, a
## left drag moves the lattice origin (origin_dragged, in map pixels).

## The lattice origin was dragged by [param delta_px] map pixels.
signal origin_dragged(delta_px: Vector2)

const LINE := Color(1, 1, 1, 0.35)
const EDIT_LINE := Color(0.99, 0.80, 0.30, 0.55)
const ORIGIN_MARK := Color(0.99, 0.80, 0.30, 0.95)

var texture: Texture2D = null:
	set(v):
		texture = v
		queue_redraw()
## {cell_px, origin: Vector2, cols, rows, image_px: Vector2} in the map's native pixels; {} = the V1 grid.
var calibration: Dictionary = {}:
	set(v):
		calibration = v
		queue_redraw()
var cols: int = 20:
	set(v):
		cols = maxi(1, v)
		queue_redraw()
## The DM's Rows value: drawn in amber when it differs from the rows the image really has.
var rows: int = 20:
	set(v):
		rows = maxi(1, v)
		queue_redraw()
var empty_text: String = "Select a map"
var grid_visible: bool = true:
	set(v):
		grid_visible = v
		queue_redraw()
## Drag on the image moves the calibrated lattice; the lattice is drawn in gold with its origin marked.
var editable: bool = false:
	set(v):
		editable = v
		mouse_filter = Control.MOUSE_FILTER_STOP if v else Control.MOUSE_FILTER_IGNORE
		mouse_default_cursor_shape = Control.CURSOR_MOVE if v else Control.CURSOR_ARROW
		queue_redraw()

var _dragging: bool = false


func _ready() -> void:
	custom_minimum_size = Vector2(320, 170)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


## Rectangle the map is drawn in (aspect kept, centered).
func map_rect() -> Rect2:
	if texture == null:
		return Rect2()
	var ts := texture.get_size()
	if ts.x <= 0.0 or ts.y <= 0.0:
		return Rect2()
	var k: float = minf(size.x / ts.x, size.y / ts.y)
	var draw_size := ts * k
	return Rect2((size - draw_size) * 0.5, draw_size)


## Screen pixels per map pixel of the drawn image (0 without an image).
func scale_factor() -> float:
	var r := map_rect()
	if r.size.x <= 0.0 or texture == null:
		return 0.0
	var img: Vector2 = calibration.get("image_px", Vector2.ZERO) if not calibration.is_empty() else Vector2.ZERO
	if img.x <= 0.0:
		img = texture.get_size()
	return r.size.x / img.x


## Rows the image really shows at the current cols (square cells).
func visible_rows() -> int:
	if texture == null:
		return rows
	var ts := texture.get_size()
	return GridGeometry.rows_for(cols, ts)


func _gui_input(event: InputEvent) -> void:
	if not editable or calibration.is_empty():
		return
	var mb := event as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
		_dragging = mb.pressed and map_rect().has_point(mb.position)
		accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm != null and _dragging:
		var k := scale_factor()
		if k > 0.0:
			origin_dragged.emit(mm.relative / k)
		accept_event()


func _draw() -> void:
	if texture == null:
		draw_rect(Rect2(Vector2.ZERO, size), Color("#0a0b10"))
		var font := get_theme_default_font()
		var fs := get_theme_default_font_size()
		var w := font.get_string_size(empty_text, HORIZONTAL_ALIGNMENT_CENTER, -1, fs).x
		draw_string(font, Vector2((size.x - w) * 0.5, size.y * 0.5 + fs * 0.35), empty_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, LauncherStyle.TEXT_FAINT)
		return
	var r := map_rect()
	draw_texture_rect(texture, r, false)
	if not grid_visible:
		return
	if not calibration.is_empty():
		_draw_calibrated(r)
		return
	var cell := r.size.x / cols
	if cell < 2.0:
		return
	for i in cols + 1:
		var x := r.position.x + minf(i * cell, r.size.x)
		draw_line(Vector2(x, r.position.y), Vector2(x, r.end.y), LINE, 1.0)
	var y := r.position.y
	while y <= r.end.y + 0.1:
		draw_line(Vector2(r.position.x, y), Vector2(r.end.x, y), LINE, 1.0)
		y += cell
	if rows < visible_rows():
		# The DM's Rows value ends inside the image: amber line where the grid stops.
		var ry := r.position.y + rows * cell
		draw_line(Vector2(r.position.x, ry), Vector2(r.end.x, ry), LauncherStyle.WARN, 2.0)
	draw_rect(r, Color(1, 1, 1, 0.25), false, 1.0)


## The calibrated cols x rows lattice from its origin, clipped to the image.
func _draw_calibrated(r: Rect2) -> void:
	var k := scale_factor()
	var cell := float(calibration["cell_px"]) * k
	if cell < 2.0:
		return
	var o: Vector2 = r.position + Vector2(calibration["origin"]) * k
	var n_cols := int(calibration["cols"])
	var n_rows := int(calibration["rows"])
	var line := EDIT_LINE if editable else LINE
	var x0 := maxf(r.position.x, o.x)
	var x1 := minf(r.end.x, o.x + n_cols * cell)
	var y0 := maxf(r.position.y, o.y)
	var y1 := minf(r.end.y, o.y + n_rows * cell)
	for i in n_cols + 1:
		var x := o.x + i * cell
		if x >= r.position.x - 0.5 and x <= r.end.x + 0.5:
			draw_line(Vector2(x, y0), Vector2(x, y1), line, 1.0)
	for j in n_rows + 1:
		var y := o.y + j * cell
		if y >= r.position.y - 0.5 and y <= r.end.y + 0.5:
			draw_line(Vector2(x0, y), Vector2(x1, y), line, 1.0)
	draw_rect(r, Color(1, 1, 1, 0.25), false, 1.0)
	if editable:
		# the corner of cell (0, 0): what a drag moves
		draw_circle(o, 4.0, ORIGIN_MARK)
		draw_rect(Rect2(o, Vector2(cell, cell)), ORIGIN_MARK, false, 2.0)
