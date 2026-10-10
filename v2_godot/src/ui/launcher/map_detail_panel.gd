class_name MapDetailPanel
extends VBoxContainer

## The selected map: preview with the live grid, Cols/Rows editors, the grid calibration (detected, from
## the file name, saved or adjusted here: cell-size and origin nudges, an origin drag on the preview, the
## detector's other lattices, swapped cols/rows) with "Save calibration", size facts and the "✨ Animate…"
## entry point. Emits dims_changed for every Cols/Rows edit and calibration_confirmed for the save button
## (the launcher persists both); Auto-detect and Reset ask the launcher to resolve the grid again.

signal dims_changed(cols: int, rows: int)
## The DM saves the shown calibration: maps[file].scan_data.v2_grid + w/h.
signal calibration_confirmed(cal: Dictionary)
## Run the grid detector again, ignoring a saved calibration.
signal autodetect_requested()
## Back to the resolved grid; [param forget_saved] also removes the saved calibration.
signal reset_requested(forget_saved: bool)
signal animate_requested()

const THUMB_SIZE := Vector2i(160, 100)
## Nudge steps: plain / Shift / Ctrl.
const CELL_STEPS := [0.1, 1.0, 0.01]
const ORIGIN_STEPS := [1.0, 5.0, 0.1]

var preview: MapGridPreview
var cols_spin: SpinBox
var rows_spin: SpinBox
var animate_btn: Button
var aspect_btn: Button
var name_btn: Button
## "Save calibration": visible while the shown grid is not the saved one.
var keep_btn: Button
var detect_btn: Button
var other_btn: MenuButton
var swap_btn: Button
var reset_btn: Button
var cell_minus: Button
var cell_plus: Button
var cell_label: Label
var origin_label: Label
var info: AssetScanner.MapInfo = null
var native_px: Vector2 = Vector2.ZERO
## The grid the table will use (MapCalibration keys); {} until known.
var calibration: Dictionary = {}
## What the launcher resolved (saved / detected / V1); edits shown in the panel start from it.
var resolved: Dictionary = {}
var edited: bool = false

var _title: Label
var _meta: Label
var _cell_info: Label
var _grid_info: Label
var _notes: Label
var _path: Label
var _origin_buttons: Array[Button] = []
var _name_dims := Vector2i.ZERO
var _wxh_re := RegEx.create_from_string("(\\d+)\\s*x\\s*(\\d+)")


func _init() -> void:
	custom_minimum_size = Vector2(400, 0)
	add_theme_constant_override("separation", 4)
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"LauncherPreview"
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(frame)
	preview = MapGridPreview.new()
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.origin_dragged.connect(nudge_origin)
	frame.add_child(preview)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	add_child(head)
	_title = Label.new()
	_title.theme_type_variation = &"LauncherHeading"
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.text = "No map selected"
	head.add_child(_title)
	animate_btn = Button.new()
	animate_btn.text = "✨ Animate…"
	animate_btn.theme_type_variation = &"LauncherAccent"
	animate_btn.tooltip_text = "Living map (free, procedural) or a Veo AI video version of this map"
	animate_btn.disabled = true
	animate_btn.pressed.connect(func() -> void: animate_requested.emit())
	head.add_child(animate_btn)
	_meta = Label.new()
	_meta.theme_type_variation = &"LauncherDim"
	_meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_meta)
	_build_grid_row()
	_build_calibration_rows()
	_grid_info = Label.new()
	_grid_info.theme_type_variation = &"LauncherDim"
	_grid_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_grid_info)
	_cell_info = Label.new()
	_cell_info.theme_type_variation = &"LauncherFaint"
	_cell_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_cell_info)
	_notes = Label.new()
	_notes.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notes.add_theme_color_override("font_color", LauncherStyle.WARN)
	_notes.visible = false
	add_child(_notes)
	_path = Label.new()
	_path.theme_type_variation = &"LauncherFaint"
	_path.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	add_child(_path)


func _build_grid_row() -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	add_child(row)
	var l := Label.new()
	l.text = "Grid"
	row.add_child(l)
	cols_spin = _spin(row, "Columns: square cells, cell = map width / columns (V1)")
	var x := Label.new()
	x.theme_type_variation = &"LauncherDim"
	x.text = "×"
	row.add_child(x)
	rows_spin = _spin(row, "Rows: what the player view and the movement bounds use.\nAmber line in the preview = where this many rows end.")
	aspect_btn = Button.new()
	aspect_btn.text = "Rows from image"
	aspect_btn.tooltip_text = "Set Rows to what the image height gives at this many columns"
	aspect_btn.focus_mode = Control.FOCUS_NONE
	aspect_btn.pressed.connect(_use_aspect_rows)
	row.add_child(aspect_btn)
	name_btn = Button.new()
	name_btn.visible = false
	name_btn.focus_mode = Control.FOCUS_NONE
	name_btn.pressed.connect(func() -> void: set_dims(_name_dims, true))
	row.add_child(name_btn)


## Cell-size and origin nudges, swap, then Auto-detect / Other grids / Reset / Save.
func _build_calibration_rows() -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	add_child(row)
	var l := Label.new()
	l.text = "Cell"
	l.tooltip_text = "Cell size in map pixels. − / + nudge by 0.1 px (Shift: 1 px, Ctrl: 0.01 px)."
	row.add_child(l)
	cell_minus = _small_button(row, "−", "Smaller cells (0.1 px; Shift 1 px, Ctrl 0.01 px)", func() -> void: nudge_cell(-_step(CELL_STEPS)))
	cell_label = Label.new()
	cell_label.custom_minimum_size = Vector2(66, 0)
	cell_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(cell_label)
	cell_plus = _small_button(row, "+", "Larger cells (0.1 px; Shift 1 px, Ctrl 0.01 px)", func() -> void: nudge_cell(_step(CELL_STEPS)))
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(8, 0)
	row.add_child(spacer)
	var o := Label.new()
	o.text = "Origin"
	o.tooltip_text = "Where cell (0, 0) starts, in map pixels. Arrows move it by 1 px (Shift 5 px, Ctrl 0.1 px); dragging the preview moves it too."
	row.add_child(o)
	for arrow: Array in [["◀", Vector2(-1, 0)], ["▶", Vector2(1, 0)], ["▲", Vector2(0, -1)], ["▼", Vector2(0, 1)]]:
		var dir: Vector2 = arrow[1]
		_origin_buttons.append(_small_button(row, str(arrow[0]), "Move the grid origin (1 px; Shift 5 px, Ctrl 0.1 px)",
			func() -> void: nudge_origin(dir * _step(ORIGIN_STEPS))))
	origin_label = Label.new()
	origin_label.theme_type_variation = &"LauncherDim"
	origin_label.custom_minimum_size = Vector2(80, 0)
	row.add_child(origin_label)
	swap_btn = _small_button(row, "⇄", "Swap columns and rows (a portrait map shown as a landscape preview, or the other way round)", swap_dims)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	add_child(actions)
	detect_btn = Button.new()
	detect_btn.text = "Auto-detect"
	detect_btn.tooltip_text = "Look for the printed grid again (a saved calibration is kept until you save)"
	detect_btn.focus_mode = Control.FOCUS_NONE
	detect_btn.pressed.connect(func() -> void: autodetect_requested.emit())
	actions.add_child(detect_btn)
	other_btn = MenuButton.new()
	other_btn.text = "Other grids ▾"
	other_btn.tooltip_text = "Other lattices the detector found, half / double cells, the file name's grid, V1's 20 columns"
	other_btn.focus_mode = Control.FOCUS_NONE
	other_btn.flat = false
	other_btn.about_to_popup.connect(_fill_other_grids)
	other_btn.get_popup().id_pressed.connect(_on_other_grid)
	actions.add_child(other_btn)
	reset_btn = Button.new()
	reset_btn.text = "Reset"
	reset_btn.focus_mode = Control.FOCUS_NONE
	reset_btn.pressed.connect(_reset)
	actions.add_child(reset_btn)
	keep_btn = Button.new()
	keep_btn.visible = false
	keep_btn.focus_mode = Control.FOCUS_NONE
	keep_btn.theme_type_variation = &"LauncherAccent"
	keep_btn.tooltip_text = "Save this grid (cell size, origin, columns and rows) for the map; V1 gets the columns and rows"
	keep_btn.pressed.connect(func() -> void:
		if not calibration.is_empty():
			calibration_confirmed.emit(calibration.duplicate()))
	actions.add_child(keep_btn)


func _small_button(parent: Control, text: String, tip: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(28, 0)
	b.pressed.connect(action)
	parent.add_child(b)
	return b


## Plain / Shift / Ctrl step of a nudge button.
static func _step(steps: Array) -> float:
	if Input.is_key_pressed(KEY_SHIFT):
		return float(steps[1])
	if Input.is_key_pressed(KEY_CTRL):
		return float(steps[2])
	return float(steps[0])


func _spin(parent: Control, tip: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = 1
	s.max_value = 200
	s.value = 20
	s.custom_minimum_size = Vector2(78, 0)
	s.tooltip_text = tip
	s.select_all_on_focus = true
	s.value_changed.connect(_on_spin_changed)
	parent.add_child(s)
	return s


## Shows [param p_info] with grid [param dims]; the preview texture and the native size may
## arrive later (set_preview_texture / set_native_size).
func show_map(p_info: AssetScanner.MapInfo, dims: Vector2i, px: Vector2) -> void:
	info = p_info
	native_px = px
	preview.texture = null
	preview.empty_text = "Loading preview…"
	preview.cols = dims.x
	preview.rows = dims.y
	cols_spin.set_value_no_signal(dims.x)
	rows_spin.set_value_no_signal(dims.y)
	animate_btn.disabled = false
	_title.text = info.stem()
	var m := _wxh_re.search(info.filename)
	_name_dims = Vector2i(m.get_string(1).to_int(), m.get_string(2).to_int()) if m != null else Vector2i.ZERO
	_path.text = relative_path(info.path)
	set_calibration({})
	_refresh_facts()


func clear() -> void:
	info = null
	native_px = Vector2.ZERO
	preview.texture = null
	preview.empty_text = "Select a map"
	animate_btn.disabled = true
	_title.text = "No map selected"
	_meta.text = ""
	_cell_info.text = ""
	_path.text = ""
	name_btn.visible = false
	set_calibration({})
	set_notes("")


## The grid the table will use, as the launcher resolved it (saved > detected > V1): drawn on the preview
## (V1's grid while it is provisional or still being analysed), described under the controls, with
## "Save calibration" while it is not saved yet. Drops any edit shown before. [param as_edit] = the
## detector's answer requested over a saved calibration (Reset returns to the saved one).
func set_calibration(cal: Dictionary, as_edit: bool = false) -> void:
	if as_edit and not cal.is_empty():
		edited = true
	else:
		resolved = cal
		edited = false
	_show(cal)


## A grid the DM adjusted here (nudges, swap, another lattice): shown and offered for saving.
func edit_calibration(cal: Dictionary) -> void:
	if cal.is_empty():
		return
	edited = true
	_show(cal)


func _show(cal: Dictionary) -> void:
	calibration = cal
	var pending := bool(cal.get("pending", false))
	var provisional := cal.is_empty() or str(cal.get("source", "")) == "provisional"
	preview.calibration = {} if pending or provisional else cal
	preview.editable = not cal.is_empty() and not pending
	_grid_info.text = status_line(cal)
	_grid_info.tooltip_text = MapCalibration.describe(cal)
	_grid_info.visible = _grid_info.text != ""
	var color := LauncherStyle.TEXT_DIM
	if str(cal.get("flagged", "")) != "":
		color = LauncherStyle.WARN
	elif str(cal.get("source", "")) == "detected":
		color = LauncherStyle.SUCCESS
	elif edited:
		color = LauncherStyle.GOLD_HOVER
	_grid_info.add_theme_color_override("font_color", color)
	var usable := not cal.is_empty() and not pending
	for b: Button in [cell_minus, cell_plus, swap_btn] + _origin_buttons:
		b.disabled = not usable
	other_btn.disabled = not usable
	detect_btn.disabled = cal.is_empty() or pending or info == null
	detect_btn.text = "Analysing…" if pending else "Auto-detect"
	cell_label.text = "%.2f px" % float(cal["cell_px"]) if usable else "—"
	var o: Vector2 = cal.get("origin", Vector2.ZERO) if usable else Vector2.ZERO
	origin_label.text = "(%.1f, %.1f)" % [o.x, o.y] if usable else ""
	var saved := bool(cal.get("saved", false))
	reset_btn.disabled = not usable or (not edited and not saved)
	reset_btn.text = "Reset" if edited or not saved else "Forget saved grid"
	reset_btn.tooltip_text = "Drop the adjustments shown and go back to the resolved grid" if edited \
		else "Remove the saved calibration; the grid falls back to the printed grid or the file name"
	keep_btn.visible = usable and not provisional and not saved
	if keep_btn.visible:
		keep_btn.text = "Save calibration (%d×%d)" % [int(cal["cols"]), int(cal["rows"])]
	_refresh_facts()


## True when the grid shown above (the table's) is not V1's width / cols grid of the spin boxes.
func _v1_differs(dims: Vector2i) -> bool:
	if calibration.is_empty() or bool(calibration.get("pending", false)) or str(calibration.get("source", "")) == "provisional" or native_px == Vector2.ZERO:
		return false
	return int(calibration["cols"]) != dims.x or int(calibration["rows"]) != dims.y \
		or not (calibration["origin"] as Vector2).is_zero_approx() or absf(float(calibration["cell_px"]) - native_px.x / dims.x) > 0.01


## One line: kind, cell size, cols × rows, confidence; a saved size that is ignored adds its warning.
static func status_line(cal: Dictionary) -> String:
	if cal.is_empty():
		return ""
	var parts := PackedStringArray(["Grid: " + MapCalibration.kind_label(cal)])
	if bool(cal.get("saved", false)):
		parts[0] += " (saved)"
	if not cal.get("pending", false):
		parts.append("%.1f px cells" % float(cal["cell_px"]))
		parts.append("%d × %d" % [int(cal["cols"]), int(cal["rows"])])
		if str(cal.get("source", "")) == "detected":
			parts.append("%d %% sure" % roundi(float(cal.get("confidence", 0.0)) * 100.0))
	var text := " · ".join(parts)
	var flagged := str(cal.get("flagged", ""))
	return text if flagged == "" else text + "\n⚠ " + flagged


## Cell size nudged by [param delta] px (the lines through the origin stay).
func nudge_cell(delta: float) -> void:
	if calibration.is_empty() or bool(calibration.get("pending", false)):
		return
	edit_calibration(MapCalibration.nudged(calibration, delta, Vector2.ZERO))


## Origin moved by [param delta] map pixels (buttons and the preview drag).
func nudge_origin(delta: Vector2) -> void:
	if calibration.is_empty() or bool(calibration.get("pending", false)):
		return
	edit_calibration(MapCalibration.nudged(calibration, 0.0, delta))


## Columns and rows exchanged (V1 grid: cell = width / cols).
func swap_dims() -> void:
	if calibration.is_empty() or bool(calibration.get("pending", false)):
		return
	edit_calibration(MapCalibration.swapped(calibration))


## The lattice with [param cell] px cells (a detector candidate, half / double cells).
func use_cell_size(cell: float) -> void:
	if calibration.is_empty():
		return
	edit_calibration(MapCalibration.with_cell(calibration, cell))


func _reset() -> void:
	if edited:
		set_calibration(resolved)
		reset_requested.emit(false)
	elif bool(calibration.get("saved", false)):
		reset_requested.emit(true)


## The Other grids menu: the detector's candidates, half / double cells, the file name, V1's default.
func _fill_other_grids() -> void:
	var m := other_btn.get_popup()
	m.clear()
	if calibration.is_empty() or native_px == Vector2.ZERO:
		return
	var cell := float(calibration["cell_px"])
	var seen := {}
	var cands: Array = calibration.get("candidates", resolved.get("candidates", []))
	var id := 0
	for c: Variant in cands:
		if not (c is Dictionary):
			continue
		var cc := float((c as Dictionary).get("cell_px", 0.0))
		if cc < MapCalibration.MIN_CELL_PX or absf(cc - cell) < 0.05:
			continue
		var n := MapCalibration.fit_counts(cc, MapCalibration.wrap_origin(calibration["origin"], cc), native_px)
		m.add_item("Detected lattice %.2f px → %d × %d  (%d %%)" % [cc, n.x, n.y, roundi(float((c as Dictionary).get("confidence", 0.0)) * 100.0)], id)
		m.set_item_metadata(m.item_count - 1, cc)
		seen[snappedf(cc, 0.01)] = true
		id += 1
	if id > 0:
		m.add_separator()
	for f: Array in [["Half-size cells", 0.5], ["Double-size cells", 2.0]]:
		var cc: float = cell * float(f[1])
		if cc >= MapCalibration.MIN_CELL_PX and not seen.has(snappedf(cc, 0.01)):
			var n := MapCalibration.fit_counts(cc, MapCalibration.wrap_origin(calibration["origin"], cc), native_px)
			m.add_item("%s %.2f px → %d × %d" % [f[0], cc, n.x, n.y], id)
			m.set_item_metadata(m.item_count - 1, cc)
			id += 1
	m.add_separator()
	if _name_dims != Vector2i.ZERO:
		m.add_item("From the file name: %d × %d (V1 grid)" % [_name_dims.x, _name_dims.y], id)
		m.set_item_metadata(m.item_count - 1, _name_dims)
		id += 1
	var dflt := Vector2i(GridGeometry.DEFAULT_COLS, GridGeometry.rows_for(GridGeometry.DEFAULT_COLS, native_px))
	m.add_item("V1 default: %d × %d" % [dflt.x, dflt.y], id)
	m.set_item_metadata(m.item_count - 1, dflt)


func _on_other_grid(id: int) -> void:
	var m := other_btn.get_popup()
	var idx := m.get_item_index(id)
	if idx < 0:
		return
	var meta: Variant = m.get_item_metadata(idx)
	if typeof(meta) == TYPE_FLOAT:
		use_cell_size(float(meta))
	elif typeof(meta) == TYPE_VECTOR2I:
		var d: Vector2i = meta
		edit_calibration(MapCalibration.from_dims(d.x, d.y, native_px, "dm", 1.0))


func set_preview_texture(tex: Texture2D) -> void:
	preview.texture = tex
	if tex == null:
		preview.empty_text = "No preview (animated map without poster)" if info != null and info.is_video else "Image could not be read"
	elif native_px == Vector2.ZERO:
		native_px = tex.get_size()
	_refresh_facts()


func set_native_size(px: Vector2) -> void:
	native_px = px
	_refresh_facts()


## [param emit] = a DM edit: the V1 grid of these dims becomes the calibration (persisted by the launcher).
func set_dims(dims: Vector2i, emit: bool) -> void:
	cols_spin.set_value_no_signal(dims.x)
	rows_spin.set_value_no_signal(dims.y)
	preview.cols = dims.x
	preview.rows = dims.y
	_refresh_facts()
	if emit:
		set_calibration(dm_calibration())
		dims_changed.emit(dims.x, dims.y)


## The DM's Cols/Rows as a calibration (V1 grid from the corner); {} while the image size is unknown.
func dm_calibration() -> Dictionary:
	if native_px == Vector2.ZERO:
		return {}
	return MapCalibration.from_dims(int(cols_spin.value), int(rows_spin.value), native_px, "dm", 1.0)


func get_dims() -> Vector2i:
	return Vector2i(int(cols_spin.value), int(rows_spin.value))


## Warnings about the map or its config ("" hides the line).
func set_notes(text: String) -> void:
	_notes.text = text
	_notes.visible = text != ""


func _on_spin_changed(_v: float) -> void:
	preview.cols = int(cols_spin.value)
	preview.rows = int(rows_spin.value)
	_refresh_facts()
	set_calibration(dm_calibration())
	dims_changed.emit(int(cols_spin.value), int(rows_spin.value))


func _use_aspect_rows() -> void:
	if native_px == Vector2.ZERO:
		return
	set_dims(Vector2i(int(cols_spin.value), GridGeometry.rows_for(int(cols_spin.value), native_px)), true)


## "map_library/Forest/x.jpg" instead of the whole absolute path.
static func relative_path(path: String) -> String:
	var i := path.rfind("/map_library/")
	return path.substr(i + 1) if i >= 0 else path


func _refresh_facts() -> void:
	if info == null:
		return
	var parts := PackedStringArray([info.category])
	if info.is_video:
		parts.append("animated map (%s)" % info.filename.get_extension().to_lower())
	if native_px != Vector2.ZERO:
		parts.append("%d × %d px" % [int(native_px.x), int(native_px.y)])
	_meta.text = " · ".join(parts)
	var dims := get_dims()
	name_btn.visible = _name_dims != Vector2i.ZERO and _name_dims != dims
	if name_btn.visible:
		name_btn.text = "Use %d×%d from the name" % [_name_dims.x, _name_dims.y]
	aspect_btn.disabled = native_px == Vector2.ZERO
	if native_px == Vector2.ZERO:
		_cell_info.text = ""
		return
	var cell := native_px.x / dims.x
	var real_rows := GridGeometry.rows_for(dims.x, native_px)
	var text := "%.1f px per cell · the image shows %d rows" % [cell, real_rows]
	if _v1_differs(dims):
		text = "Cols/Rows as V1 reads them: " + text
	if dims.y < real_rows:
		text += "  ⚠ Rows is %d: the amber line marks where the grid ends" % dims.y
	elif dims.y > real_rows:
		text += "  ⚠ Rows is %d: %d rows lie below the image" % [dims.y, dims.y - real_rows]
	_cell_info.text = text
	_cell_info.add_theme_color_override("font_color", LauncherStyle.WARN if real_rows != dims.y else LauncherStyle.TEXT_FAINT)
