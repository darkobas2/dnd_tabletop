class_name WallSuggestPanel
extends PanelContainer

## "Suggest walls…" for both tables: a worker-thread proposal previewed on the table, Accept = one paint_walls.

## Cells proposed and not walls yet (Array[Vector2i]); empty when cleared.
signal preview_changed(cells: Array)
## The proposal was painted: [param count] cells added.
signal accepted(count: int)
signal closed()

const WIDTH := 330.0
## Autowrap labels need a width of their own, or a container sizes them at 0 px (one letter per line).
const TEXT_WIDTH := WIDTH - 26.0
const DEFAULT_SENSITIVITY := 0.625 # WallSuggester's default threshold 0.5
## Map type choices, in WallSuggester.MAP_TYPES order.
const MAP_TYPE_LABELS: PackedStringArray = ["Auto", "Dungeon / interior", "Outdoor"]

var slider: HSlider
var fill_check: CheckBox
var map_type_option: OptionButton
var accept_btn: Button
var cancel_btn: Button
var count_label: Label
var status_label: Label
## WallSuggester's result for the current options ({} until it arrives).
var result: Dictionary = {}

var _image: Image = null
var _task: int = -1
var _pending_rerun: bool = false
var _proposed: Array[Vector2i] = []
## The grid the running / shown analysis was made for (the detector or a calibration may change it meanwhile).
var _grid_key: String = ""


func _init() -> void:
	name = "WallSuggestPanel"
	visible = false
	custom_minimum_size = Vector2(WIDTH, 0)
	var sb := ThemeBuilder.box(Color(ThemeBuilder.SURFACE, 0.96), Color("#38bdf8"), 8, 12, 10)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 8
	add_theme_stylebox_override("panel", sb)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)
	var title := Label.new()
	title.text = "🧱 Suggest walls"
	title.theme_type_variation = &"HeaderLabel"
	box.add_child(title)
	status_label = Label.new()
	status_label.theme_type_variation = &"DimLabel"
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size = Vector2(TEXT_WIDTH, 0)
	box.add_child(status_label)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	var l := Label.new()
	l.text = "Sensitivity"
	l.tooltip_text = "Left: only the surest cells (the boundary of the flat void around rooms). Right: also fainter strokes, shorter wall lines and less certain rocks."
	row.add_child(l)
	slider = HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.01
	slider.value = DEFAULT_SENSITIVITY
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.focus_mode = Control.FOCUS_NONE
	slider.value_changed.connect(func(_v: float) -> void: _reselect())
	row.add_child(slider)
	var type_row := HBoxContainer.new()
	type_row.add_theme_constant_override("separation", 8)
	box.add_child(type_row)
	var tl := Label.new()
	tl.text = "Map type"
	type_row.add_child(tl)
	map_type_option = OptionButton.new()
	for label in MAP_TYPE_LABELS:
		map_type_option.add_item(label)
	map_type_option.select(0)
	map_type_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_type_option.focus_mode = Control.FOCUS_NONE
	map_type_option.tooltip_text = "Dungeon: walls along the dark void around rooms and thick ink strokes. Outdoor: building walls, " \
		+ "big rocks, cliffs and houses on natural maps. Auto: outdoor when there is no void and the map is mostly natural."
	map_type_option.item_selected.connect(func(_i: int) -> void: _rerun())
	type_row.add_child(map_type_option)
	fill_check = CheckBox.new()
	fill_check.text = "Fill void (the whole outside becomes wall)"
	fill_check.tooltip_text = "Also mark every cell of the flat fill outside the rooms, not just its boundary"
	fill_check.focus_mode = Control.FOCUS_NONE
	fill_check.toggled.connect(func(_on: bool) -> void: _rerun())
	box.add_child(fill_check)
	count_label = Label.new()
	count_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	count_label.custom_minimum_size = Vector2(TEXT_WIDTH, 0)
	box.add_child(count_label)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	box.add_child(actions)
	accept_btn = Button.new()
	accept_btn.text = "Accept"
	accept_btn.theme_type_variation = &"AccentButton"
	accept_btn.tooltip_text = "Add the proposed cells to the map's walls (one log entry, saved)"
	accept_btn.focus_mode = Control.FOCUS_NONE
	accept_btn.disabled = true
	accept_btn.pressed.connect(accept)
	actions.add_child(accept_btn)
	cancel_btn = Button.new()
	cancel_btn.text = "Cancel"
	cancel_btn.tooltip_text = "Close without changing any wall (Esc)"
	cancel_btn.focus_mode = Control.FOCUS_NONE
	cancel_btn.pressed.connect(close)
	actions.add_child(cancel_btn)


## Starts the analysis of the open map and shows the panel.
func open() -> void:
	result = {}
	_image = null
	_proposed = []
	# Filling the void walls off the whole outside; never carry it (or a forced map type) over to the next map.
	fill_check.set_pressed_no_signal(false)
	map_type_option.select(0)
	visible = true
	_watch_geometry(true)
	_set_count()
	_start()


func is_open() -> bool:
	return visible


## Hides the panel and clears the preview; nothing is painted.
func close() -> void:
	_task = -1 # a late result is dropped
	_pending_rerun = false
	_watch_geometry(false)
	visible = false
	result = {}
	_image = null
	if not _proposed.is_empty():
		_proposed = []
		preview_changed.emit([])
	closed.emit()


func sensitivity() -> float:
	return slider.value


func set_sensitivity(v: float) -> void:
	slider.value = clampf(v, 0.0, 1.0) # value_changed re-selects


func threshold() -> float:
	return WallSuggestJob.threshold_for(slider.value)


## "auto", "dungeon" or "outdoor" (WallSuggester's map_type).
func map_type() -> String:
	return WallSuggester.MAP_TYPES[clampi(map_type_option.selected, 0, WallSuggester.MAP_TYPES.size() - 1)]


func set_map_type(kind: String) -> void:
	var i := WallSuggester.MAP_TYPES.find(kind)
	if i >= 0 and i != map_type_option.selected:
		map_type_option.select(i)
		_rerun()


## The proposal at the current sensitivity, without the cells that are walls already.
func proposed_cells() -> Array[Vector2i]:
	return _proposed.duplicate()


func is_running() -> bool:
	return _task >= 0


## Paints the proposal through the encounter: exactly one paint_walls (one log line, one walls_changed).
func accept() -> void:
	var enc := Session.encounter
	if enc == null or _proposed.is_empty():
		return
	var cells := _proposed.duplicate()
	var n := enc.paint_walls(cells, true)
	close()
	accepted.emit(n)


## A finished WallSuggester result (also the tests' way in): kept for re-thresholding.
func apply_result(res: Dictionary) -> void:
	_task = -1
	if Session.encounter != null and res.has("scores"):
		_grid_key = _key_of(Session.encounter.geometry)
	if not bool(res.get("ok", true)) or not res.has("scores"):
		result = {}
		status_label.text = "Walls could not be suggested: " + str(res.get("error", "no result"))
		_proposed = []
		preview_changed.emit([])
		_set_count()
		return
	result = res
	_image = res.get("image")
	status_label.text = str(res.get("notes", ""))
	_reselect()
	if _pending_rerun:
		_pending_rerun = false
		_rerun()


func _start() -> void:
	var enc := Session.encounter
	if enc == null or enc.geometry.map_px.x <= 0.0:
		apply_result({"ok": false, "error": "the map is still loading"})
		return
	var image := MapCalibration.analysis_image(Session.map_path)
	if image == "":
		apply_result({"ok": false, "error": "no image to analyse (an animated map needs a poster)"})
		return
	var media := MediaService.get_instance()
	if media == null:
		apply_result({"ok": false, "error": "no media service"})
		return
	var geo := enc.geometry
	_grid_key = _key_of(geo)
	status_label.text = "Analysing the map…"
	accept_btn.disabled = true
	var work := WallSuggestJob.run.bind(image, geo.cell_px, geo.origin, geo.cols, geo.rows, geo.map_px,
		{"threshold": threshold(), "fill_void": fill_check.button_pressed, "map_type": map_type()}, _image)
	var id := media.run_async(work, _on_result)
	_task = id


func _on_result(res: Variant) -> void:
	if _task < 0 or not visible:
		return # closed meanwhile
	var enc := Session.encounter
	if _pending_rerun or (enc != null and _key_of(enc.geometry) != _grid_key):
		# the grid moved while the analysis ran: its cells would land on the wrong squares
		_pending_rerun = false
		_task = -1
		if typeof(res) == TYPE_DICTIONARY and (res as Dictionary).get("image") is Image:
			_image = res["image"]
		_start()
		return
	apply_result(res if typeof(res) == TYPE_DICTIONARY else {"ok": false, "error": "no result"})


static func _key_of(geo: GridGeometry) -> String:
	return "%.4f|%.3f|%.3f|%d|%d" % [geo.cell_px, geo.origin.x, geo.origin.y, geo.cols, geo.rows]


## While open, a grid change (the detector's late answer, a calibration) redoes the proposal on the new grid.
func _watch_geometry(on: bool) -> void:
	var enc := Session.encounter
	if enc == null:
		return
	var connected := enc.geometry_changed.is_connected(_on_geometry_changed)
	if on and not connected:
		enc.geometry_changed.connect(_on_geometry_changed)
	elif not on and connected:
		enc.geometry_changed.disconnect(_on_geometry_changed)


func _on_geometry_changed(geo: GridGeometry) -> void:
	if visible and _key_of(geo) != _grid_key:
		_rerun()


func _exit_tree() -> void:
	_watch_geometry(false)


## "Fill void" and the map type change the scores: run the analysis again on the cached image (one at a time).
func _rerun() -> void:
	if not visible:
		return
	if _task >= 0:
		_pending_rerun = true
		return
	_start()


func _reselect() -> void:
	var enc := Session.encounter
	if result.is_empty() or enc == null:
		_set_count()
		return
	var cells := WallSuggester.select(result["scores"], int(result["cols"]), int(result["rows"]), threshold())
	var mine: Array[Vector2i] = []
	var known := 0
	for c in cells:
		if enc.has_wall(c):
			known += 1
		else:
			mine.append(c)
	_proposed = mine
	_set_count(cells.size(), known)
	preview_changed.emit(_proposed.duplicate())


func _set_count(total: int = 0, known: int = 0) -> void:
	if result.is_empty():
		count_label.text = "No proposal yet." if _task < 0 else ""
	elif total == 0:
		count_label.text = "Nothing found at this sensitivity — move the slider right for more."
	else:
		count_label.text = "%d cell%s proposed%s" % [_proposed.size(), "" if _proposed.size() == 1 else "s",
			" (%d already walls)" % known if known > 0 else ""]
	accept_btn.disabled = _proposed.is_empty()
	accept_btn.text = "Accept %d cells" % _proposed.size() if not _proposed.is_empty() else "Accept"
