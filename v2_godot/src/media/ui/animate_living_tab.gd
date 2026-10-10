class_name AnimateLivingTab
extends HBoxContainer
## The "Living map (free)" tab: one control per LivingMapSettings key, a live preview, the detected coverage, reset
## and save (to the adventure config's maps[<file>].living; settings_saved lets a running tabletop apply it).

signal settings_saved(overrides: Dictionary)

var preview: LivingPreview
var project_root := ""

var _map_path := ""
var _adventure_dir := ""
var _overrides := {}
var _auto := {}
var _rows := {}          # key -> {control, value_label, label}
var _enabled: CheckBox
var _coverage_label: Label
var _status: Label
var _note: Label
var _building := false


func _init() -> void:
	add_theme_constant_override("separation", 16)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 1.25
	left.add_theme_constant_override("separation", 8)
	add_child(left)
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"InsetPanel"
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(frame)
	preview = LivingPreview.new()
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.analyzed.connect(_on_analyzed)
	preview.preview_failed.connect(func(e: String) -> void: _coverage_label.text = "Preview unavailable: " + e)
	frame.add_child(preview)
	_coverage_label = _label("Analysing the map…", &"DimLabel", 300.0)
	left.add_child(_coverage_label)
	_note = _label("", &"DimLabel", 300.0)
	left.add_child(_note)
	var info := _label("Runs on your graphics card while you play: free, offline, and the grid never moves. Press L at the table to switch it on or off.", &"DimLabel", 300.0)
	left.add_child(info)

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 6)
	add_child(right)
	_enabled = CheckBox.new()
	_enabled.text = "Living map on for this map"
	_enabled.tooltip_text = "Whether the tabletop starts this map with the living map switched on (hotkey L)."
	_enabled.toggled.connect(_on_value.bind("enabled"))
	right.add_child(_enabled)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(scroll)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	scroll.add_child(grid)
	for row in LivingMapSettings.describe():
		if row.key != "enabled":
			_add_row(grid, row)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	right.add_child(buttons)
	var reset := Button.new()
	reset.text = "Reset to automatic"
	reset.tooltip_text = "Forget this map's custom values; use what the analysis suggests."
	reset.pressed.connect(reset_to_auto)
	buttons.add_child(reset)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(spacer)
	var save := Button.new()
	save.name = "SaveButton"
	save.text = "Save for this map"
	save.theme_type_variation = &"AccentButton"
	save.pressed.connect(save_settings)
	buttons.add_child(save)
	_status = _label("", &"DimLabel", 280.0)
	right.add_child(_status)


## Loads the map's saved overrides and starts the preview.
func setup(map_path: String, cols: int, is_video: bool, poster_path: String) -> void:
	_map_path = map_path
	_adventure_dir = AdventureConfigPatch.adventure_dir_for(map_path, project_root)
	var entry := AdventureConfigPatch.get_map_entry(_adventure_dir, map_path.get_file())
	_overrides = LivingMapSettings.sanitize(entry.get("living", {}) if entry.get("living") is Dictionary else {}, true)
	_auto = {}
	_status.text = ""
	_coverage_label.text = "Analysing the map…"
	_note.text = "This map is already a video: the shader layers are off, weather, fog, clouds and lights still apply." if is_video else ""
	_refresh_controls()
	preview.set_source(map_path, cols, is_video, poster_path)


## Effective: schema defaults <- automatic values <- this map's overrides.
func get_settings() -> Dictionary:
	var s := LivingMapSettings.defaults()
	for k in _auto:
		if k != "enabled":
			s[k] = _auto[k]
	for k in _overrides:
		s[k] = _overrides[k]
	s["enabled"] = bool(_overrides.get("enabled", false))
	return s


func get_overrides() -> Dictionary:
	return _overrides.duplicate(true)


## As if the DM had moved the control (tests, tools).
func set_value(key: String, value: Variant) -> void:
	var clean := LivingMapSettings.sanitize({key: value}, false)
	if clean.has(key):
		_overrides[key] = clean[key]
	_refresh_controls()
	preview.apply_settings(get_settings())


func reset_to_auto() -> void:
	var keep := _overrides.has("enabled")
	var on := bool(_overrides.get("enabled", false))
	_overrides.clear()
	if keep:
		_overrides["enabled"] = on
	_refresh_controls()
	preview.apply_settings(get_settings())
	_status.text = "Using the automatic values (not saved yet)."


## Writes maps[<file>].living and emits settings_saved; returns AdventureConfigPatch's {ok, error, path}.
func save_settings() -> Dictionary:
	var clean := LivingMapSettings.sanitize(_overrides, true)
	var r := AdventureConfigPatch.set_map_entry(_adventure_dir, _map_path.get_file(), {"living": clean})
	if r.ok:
		_status.text = "Saved for %s." % _map_path.get_file()
		_status.add_theme_color_override("font_color", MediaUiTheme.OK)
		settings_saved.emit(clean.duplicate(true))
	else:
		_status.text = "Could not save: %s" % r.error
		_status.add_theme_color_override("font_color", MediaUiTheme.DANGER)
	return r


func _add_row(grid: GridContainer, row: Dictionary) -> void:
	var key := String(row.key)
	var label := _label(String(row.label), &"")
	label.tooltip_text = String(row.help)
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	grid.add_child(label)
	var value_label := _label("", &"DimLabel")
	value_label.custom_minimum_size.x = 44
	var control: Control
	match int(row.type):
		TYPE_FLOAT:
			var sl := HSlider.new()
			sl.min_value = float(row.min)
			sl.max_value = float(row.max)
			sl.step = 5.0 if key == "wind_dir" else 0.05
			sl.custom_minimum_size = Vector2(150, 20)
			sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			sl.value_changed.connect(_on_value.bind(key))
			control = sl
		TYPE_INT:
			var sp := SpinBox.new()
			sp.min_value = float(row.min)
			sp.max_value = float(row.max)
			sp.step = 1
			sp.value_changed.connect(func(v: float) -> void: _on_value(int(v), key))
			control = sp
		TYPE_BOOL:
			var cb := CheckBox.new()
			cb.toggled.connect(_on_value.bind(key))
			control = cb
		TYPE_STRING:
			var ob := OptionButton.new()
			for opt in row.options:
				ob.add_item(String(opt).capitalize())
				ob.set_item_metadata(ob.item_count - 1, opt)
			ob.item_selected.connect(func(i: int) -> void: _on_value(ob.get_item_metadata(i), key))
			control = ob
	control.tooltip_text = String(row.help)
	grid.add_child(control)
	grid.add_child(value_label)
	_rows[key] = {"control": control, "value_label": value_label, "label": label}


func _on_value(value: Variant, key: String) -> void:
	if _building:
		return
	var clean := LivingMapSettings.sanitize({key: value}, false)
	if not clean.has(key):
		return
	_overrides[key] = clean[key]
	_status.text = ""
	if _rows.has(key):
		_refresh_row(key, get_settings())
	preview.apply_settings(get_settings())


func _refresh_controls() -> void:
	_building = true
	var s := get_settings()
	_enabled.button_pressed = bool(s.enabled)
	for key in _rows:
		_refresh_row(key, s)
	_building = false


func _refresh_row(key: String, s: Dictionary) -> void:
	var row: Dictionary = _rows[key]
	var v: Variant = s.get(key)
	var was := _building
	_building = true
	var c: Control = row.control
	if c is HSlider:
		(c as HSlider).set_value_no_signal(float(v))
		row.value_label.text = ("%d°" % roundi(float(v))) if key == "wind_dir" else ("%.2f" % float(v))
	elif c is SpinBox:
		(c as SpinBox).set_value_no_signal(float(v))
		row.value_label.text = ""
	elif c is CheckBox:
		(c as CheckBox).set_pressed_no_signal(bool(v))
		row.value_label.text = ""
	elif c is OptionButton:
		var ob := c as OptionButton
		for i in ob.item_count:
			if ob.get_item_metadata(i) == v:
				ob.select(i)
		row.value_label.text = ""
	_building = was
	var custom := _overrides.has(key)
	(row.label as Label).add_theme_color_override("font_color", MediaUiTheme.GOLD_HOVER if custom else MediaUiTheme.TEXT)
	(row.label as Label).tooltip_text = String(LivingMapSettings.SCHEMA[key][5]) + ("\n(custom value for this map)" if custom else "\n(automatic)")


func _on_analyzed(coverage: Dictionary, auto_settings: Dictionary) -> void:
	_auto = auto_settings
	_coverage_label.text = "Detected: water %s · fire %s · foliage %s · arcane glow %s" % [
		_pct(coverage.get("water", 0.0)), _pct(coverage.get("fire", 0.0)), _pct(coverage.get("foliage", 0.0)),
		_pct(coverage.get("glow", 0.0))]
	_refresh_controls()
	preview.apply_settings(get_settings())


static func _pct(v: Variant) -> String:
	var f := float(v) * 100.0
	return "%.1f%%" % f if f < 10.0 else "%d%%" % roundi(f)


## A wrapped label needs a minimum width, or it collapses into a column of single characters.
static func _label(text: String, variation: StringName, wrap_width: float = 0.0) -> Label:
	var l := Label.new()
	l.text = text
	if wrap_width > 0.0:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = wrap_width
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if variation != &"":
		l.theme_type_variation = variation
	return l
