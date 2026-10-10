class_name LivingMapPopover
extends PopupPanel

## Quick living-map settings (docs/MEDIA.md schema), emitted as merge patches; slider drags are coalesced.

signal settings_changed(patch: Dictionary)
signal toggle_requested()
signal more_requested()

const DEBOUNCE_S := 0.3
const SLIDER_KEYS: PackedStringArray = ["intensity", "water", "fire", "foliage", "glow", "clouds", "fog", "wind", "wind_dir", "weather_density", "light_energy"]
const CHECK_KEYS: PackedStringArray = ["embers", "fireflies", "lights"]

var enabled_switch: CheckButton
var weather_option: OptionButton
var max_lights_spin: SpinBox
## key -> HSlider
var sliders: Dictionary = {}
## key -> CheckBox
var checks: Dictionary = {}
var _value_labels: Dictionary = {}
var _pending: Dictionary = {}
var _timer: Timer
var _loading: bool = false


func _init() -> void:
	name = "LivingPopover"
	theme = ThemeBuilder.create_theme()
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = DEBOUNCE_S
	_timer.timeout.connect(_flush)
	add_child(_timer)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(420, 0)
	box.add_theme_constant_override("separation", 6)
	add_child(box)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	box.add_child(head)
	enabled_switch = CheckButton.new()
	enabled_switch.text = "✨ Living map"
	enabled_switch.tooltip_text = "Animate the map: water, fire, foliage, glow, weather (L)"
	enabled_switch.focus_mode = Control.FOCUS_NONE
	enabled_switch.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	enabled_switch.toggled.connect(func(_on: bool) -> void:
		if not _loading:
			toggle_requested.emit())
	head.add_child(enabled_switch)
	var more := Button.new()
	more.text = "Full settings…"
	more.tooltip_text = "Preview, automatic detection, Veo video generation"
	more.theme_type_variation = &"FlatButton"
	more.focus_mode = Control.FOCUS_NONE
	more.pressed.connect(func() -> void: more_requested.emit())
	head.add_child(more)
	var schema := {}
	for row in LivingMapSettings.describe():
		schema[row["key"]] = row
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 2)
	box.add_child(grid)
	for key in ["intensity", "water", "fire", "foliage", "glow", "clouds", "fog", "wind", "wind_dir"]:
		_add_slider(grid, schema[key])
	var wrow := HBoxContainer.new()
	wrow.add_theme_constant_override("separation", 8)
	box.add_child(wrow)
	var wl := Label.new()
	wl.text = "Weather"
	wl.theme_type_variation = &"DimLabel"
	wl.tooltip_text = schema["weather"]["help"]
	wrow.add_child(wl)
	weather_option = OptionButton.new()
	weather_option.focus_mode = Control.FOCUS_NONE
	for w in LivingMapSettings.WEATHER_TYPES:
		weather_option.add_item(w.capitalize())
	weather_option.item_selected.connect(func(i: int) -> void:
		if not _loading:
			_emit_now({"weather": LivingMapSettings.WEATHER_TYPES[i]}))
	wrow.add_child(weather_option)
	var dgrid := GridContainer.new()
	dgrid.columns = 3
	dgrid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dgrid.add_theme_constant_override("h_separation", 8)
	wrow.add_child(dgrid)
	_add_slider(dgrid, schema["weather_density"], "Density")
	var crow := HBoxContainer.new()
	crow.add_theme_constant_override("separation", 10)
	box.add_child(crow)
	for key in CHECK_KEYS:
		var cb := CheckBox.new()
		cb.text = schema[key]["label"]
		cb.tooltip_text = schema[key]["help"]
		cb.focus_mode = Control.FOCUS_NONE
		cb.toggled.connect(func(on: bool) -> void:
			if not _loading:
				_emit_now({key: on}))
		crow.add_child(cb)
		checks[key] = cb
	var lrow := GridContainer.new()
	lrow.columns = 5
	lrow.add_theme_constant_override("h_separation", 8)
	box.add_child(lrow)
	var ml := Label.new()
	ml.text = "Max lights"
	ml.theme_type_variation = &"DimLabel"
	ml.tooltip_text = schema["max_lights"]["help"]
	lrow.add_child(ml)
	max_lights_spin = SpinBox.new()
	max_lights_spin.min_value = schema["max_lights"]["min"]
	max_lights_spin.max_value = schema["max_lights"]["max"]
	max_lights_spin.rounded = true
	max_lights_spin.custom_minimum_size = Vector2(70, 0)
	max_lights_spin.value_changed.connect(func(v: float) -> void:
		if not _loading:
			_emit_now({"max_lights": int(v)}))
	lrow.add_child(max_lights_spin)
	_add_slider(lrow, schema["light_energy"], "Strength")
	set_settings(LivingMapSettings.defaults())


func _add_slider(grid: GridContainer, row: Dictionary, label_text: String = "") -> void:
	var key: String = row["key"]
	var lbl := Label.new()
	lbl.text = label_text if label_text != "" else str(row["label"])
	lbl.theme_type_variation = &"DimLabel"
	lbl.tooltip_text = row["help"]
	grid.add_child(lbl)
	var s := HSlider.new()
	s.min_value = row["min"]
	s.max_value = row["max"]
	s.step = 1.0 if key == "wind_dir" else 0.01
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size = Vector2(120, 0)
	s.focus_mode = Control.FOCUS_NONE
	s.tooltip_text = row["help"]
	s.value_changed.connect(_on_slider.bind(key))
	s.drag_ended.connect(func(_changed: bool) -> void: _flush())
	grid.add_child(s)
	var v := Label.new()
	v.custom_minimum_size = Vector2(38, 0)
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	grid.add_child(v)
	sliders[key] = s
	_value_labels[key] = v
	_show_value(key, float(row["default"]))


func _show_value(key: String, v: float) -> void:
	var lbl: Label = _value_labels[key]
	lbl.text = "%d°" % roundi(v) if key == "wind_dir" else "%.2f" % v


func _on_slider(v: float, key: String) -> void:
	_show_value(key, v)
	if _loading:
		return
	_pending[key] = v
	_timer.start()


func _emit_now(patch: Dictionary) -> void:
	_pending.merge(patch, true)
	_flush()


func _flush() -> void:
	_timer.stop()
	if _pending.is_empty():
		return
	var patch := _pending.duplicate()
	_pending.clear()
	settings_changed.emit(patch)


## Fills the controls from effective settings (MapLayer.get_living_settings()); nothing is emitted.
func set_settings(d: Dictionary) -> void:
	_loading = true
	var s := LivingMapSettings.sanitize(d, false)
	for key: String in sliders:
		if s.has(key):
			(sliders[key] as HSlider).set_value_no_signal(float(s[key]))
			_show_value(key, float(s[key]))
	for key: String in checks:
		if s.has(key):
			(checks[key] as CheckBox).set_pressed_no_signal(bool(s[key]))
	if s.has("weather"):
		weather_option.select(maxi(0, LivingMapSettings.WEATHER_TYPES.find(str(s["weather"]))))
	if s.has("max_lights"):
		max_lights_spin.set_value_no_signal(int(s["max_lights"]))
	if s.has("enabled"):
		enabled_switch.set_pressed_no_signal(bool(s["enabled"]))
	_loading = false


func set_enabled_state(on: bool) -> void:
	enabled_switch.set_pressed_no_signal(on)


## The effective values shown by the controls.
func get_settings() -> Dictionary:
	var out := {"enabled": enabled_switch.button_pressed}
	for key: String in sliders:
		out[key] = (sliders[key] as HSlider).value
	for key: String in checks:
		out[key] = (checks[key] as CheckBox).button_pressed
	out["weather"] = LivingMapSettings.WEATHER_TYPES[maxi(0, weather_option.selected)]
	out["max_lights"] = int(max_lights_spin.value)
	return out


## Opens the popover under [param anchor], kept inside the window.
func open_below(anchor: Control) -> void:
	var r := anchor.get_global_rect()
	reset_size()
	var vp := anchor.get_viewport_rect().size
	var pos := Vector2i(int(r.position.x), int(r.end.y) + 4)
	pos.x = clampi(pos.x, 0, maxi(0, int(vp.x) - size.x))
	pos.y = clampi(pos.y, 0, maxi(0, int(vp.y) - size.y))
	position = pos
	popup()
