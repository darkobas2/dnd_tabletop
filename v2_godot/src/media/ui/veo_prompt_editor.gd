class_name VeoPromptEditor
extends VBoxContainer
## The Veo tab's prompt: automatic from the map analysis or V1's classic template, an editable text with a live token
## estimate; the DM's edits are kept until Reset or a source/preset change.

signal changed

var _cols := 20
var _rows := 20
var _aspect := "16:9"
var _coverage := {}
var _real_fire: Variant = null
var _token_limit := VeoCatalog.FALLBACK_TOKEN_LIMIT
var _dirty := false
var _setting := false

var _source: OptionButton
var _classic_box: VBoxContainer
var _classic_full: CheckBox
var _presets := {}          # scene/time/weather/style -> OptionButton
var _elements := {}         # V1 element label -> CheckBox
var _extra: LineEdit
var _text: TextEdit
var _tokens: Label
var _reset: Button
var _copy: Button


func _init() -> void:
	add_theme_constant_override("separation", 8)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	add_child(head)
	head.add_child(_label("Prompt", &"HeaderLabel"))
	_source = OptionButton.new()
	_source.add_item("Automatic (from the map analysis)")
	_source.add_item("Classic V1 template")
	_source.item_selected.connect(func(_i: int) -> void:
		_classic_box.visible = _source.selected == 1
		rebuild())
	head.add_child(_source)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	_tokens = _label("", &"DimLabel")
	head.add_child(_tokens)
	_reset = Button.new()
	_reset.text = "Reset prompt"
	_reset.tooltip_text = "Discard your edits and rebuild the prompt from the settings."
	_reset.pressed.connect(rebuild)
	head.add_child(_reset)
	_copy = Button.new()
	_copy.text = "Copy"
	_copy.tooltip_text = "Copy the prompt to the clipboard, e.g. for the Veo web app or Flow (V1's workflow); the clip\ncan then be imported below."
	_copy.pressed.connect(copy_prompt)
	head.add_child(_copy)
	_build_classic()
	_text = TextEdit.new()
	_text.custom_minimum_size = Vector2(0, 96)
	_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_text.text_changed.connect(func() -> void:
		if not _setting:
			_dirty = true
		_update_tokens()
		changed.emit())
	add_child(_text)


func setup(cols: int, rows: int, classic: bool) -> void:
	_cols = cols
	_rows = rows
	_coverage = {}
	_real_fire = null
	_source.select(1 if classic else 0)
	_classic_box.visible = classic
	reset_classic_presets()
	rebuild()


## The classic template mentions the grid; rows may only become known once the map is decoded.
func set_grid(cols: int, rows: int) -> void:
	if cols == _cols and rows == _rows:
		return
	_cols = cols
	_rows = rows
	if not _dirty and _source.selected == 1:
		rebuild()


## V1's "Copy to clipboard".
func copy_prompt() -> void:
	DisplayServer.clipboard_set(get_prompt())
	_copy.text = "Copied"
	_copy.disabled = true
	if is_inside_tree():
		await get_tree().create_timer(1.2).timeout
	if is_instance_valid(_copy):
		_copy.text = "Copy"
		_copy.disabled = false


## Changes the automatic prompt and the classic element defaults unless the DM edited the text.
func set_analysis(coverage: Dictionary, real_fire: Variant) -> void:
	_coverage = coverage.duplicate()
	_real_fire = real_fire
	if not _dirty:
		reset_classic_presets()
		rebuild()


func set_aspect(aspect: String) -> void:
	if aspect != _aspect:
		_aspect = aspect
		if not _dirty and _source.selected == 1:
			rebuild()


func set_token_limit(limit: int) -> void:
	_token_limit = limit
	_update_tokens()


func set_editable(on: bool) -> void:
	_text.editable = on
	_source.disabled = not on
	_reset.disabled = not on
	for c in _presets.values() + _elements.values() + [_classic_full]:
		(c as BaseButton).disabled = not on
	_extra.editable = on


func set_classic(on: bool) -> void:
	_source.select(1 if on else 0)
	_classic_box.visible = on
	rebuild()


func is_classic() -> bool:
	return _source.selected == 1


## V1's complete text (too long for the API) instead of the compact template.
func set_full_v1(on: bool) -> void:
	_classic_full.set_pressed_no_signal(on)
	if _source.selected == 1:
		rebuild()


func get_prompt() -> String:
	return _text.text.strip_edges()


## "auto", "classic" or "custom" (edited).
func get_source() -> String:
	return "custom" if _dirty else ("classic" if _source.selected == 1 else "auto")


func get_grid() -> Vector2i:
	return Vector2i(_cols, _rows)


func get_tokens() -> int:
	return VeoPrompts.estimate_tokens(get_prompt())


func get_token_limit() -> int:
	return _token_limit


## As if the DM had typed it (e.g. the prompt of a running generation).
func show_text(t: String) -> void:
	_setting = true
	_text.text = t
	_setting = false
	_dirty = true
	_update_tokens()


## From the current source and presets; drops the DM's edits.
func rebuild() -> void:
	_dirty = false
	var t: String
	if _source.selected == 1:
		var o := _classic_options()
		t = VeoPrompts.build_classic_prompt(o) if _classic_full.button_pressed else VeoPrompts.build_classic_compact(o)
	else:
		t = VeoPrompts.build_auto_prompt(_coverage, _real_fire)
	_setting = true
	_text.text = t
	_setting = false
	_update_tokens()
	changed.emit()


## V1's defaults, with the animated elements pre-selected from the analysis.
func reset_classic_presets() -> void:
	var d := VeoPrompts.default_classic_options(_coverage, _real_fire, _cols, _rows, _aspect)
	for k in _presets:
		var ob: OptionButton = _presets[k]
		for i in ob.item_count:
			if ob.get_item_text(i) == String(d.get(k, "")):
				ob.select(i)
	for k in _elements:
		(_elements[k] as CheckBox).set_pressed_no_signal(k in d.elements)
	_extra.text = ""


func _build_classic() -> void:
	_classic_box = VBoxContainer.new()
	_classic_box.visible = false
	add_child(_classic_box)
	var presets := HFlowContainer.new()
	presets.add_theme_constant_override("h_separation", 8)
	presets.add_theme_constant_override("v_separation", 6)
	_classic_box.add_child(presets)
	for pair in [["scene", "Scene", VeoPrompts.SCENE_PRESETS], ["time", "Time of day", VeoPrompts.TIME_OF_DAY],
			["weather", "Weather", VeoPrompts.WEATHER], ["style", "Art style", VeoPrompts.ART_STYLES]]:
		presets.add_child(_label(String(pair[1]), &"DimLabel"))
		var ob := OptionButton.new()
		if pair[0] != "weather":
			ob.add_item(VeoPrompts.FROM_IMAGE)
		for k in (pair[2] as Dictionary):
			ob.add_item(String(k))
		ob.item_selected.connect(func(_i: int) -> void: _on_classic_changed())
		presets.add_child(ob)
		_presets[pair[0]] = ob
	var els := HFlowContainer.new()
	els.add_theme_constant_override("h_separation", 4)
	_classic_box.add_child(els)
	for pair in VeoPrompts.ANIMATED_ELEMENTS:
		var cb := CheckBox.new()
		cb.text = String(pair[0])
		cb.tooltip_text = String(pair[1])
		cb.toggled.connect(func(_on: bool) -> void: _on_classic_changed())
		els.add_child(cb)
		_elements[pair[0]] = cb
	var extra_row := HBoxContainer.new()
	extra_row.add_theme_constant_override("separation", 8)
	_classic_box.add_child(extra_row)
	extra_row.add_child(_label("Extra direction", &"DimLabel"))
	_extra = LineEdit.new()
	_extra.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_extra.placeholder_text = "e.g. autumn colour palette, embers drifting from the forge"
	_extra.text_changed.connect(func(_t: String) -> void: _on_classic_changed())
	extra_row.add_child(_extra)
	_classic_full = CheckBox.new()
	_classic_full.text = "Full V1 text"
	_classic_full.tooltip_text = "V1's complete template (about 1,500 tokens). Too long for the Veo API, which accepts about 480;\nonly for copying into another tool."
	_classic_full.toggled.connect(func(_on: bool) -> void: _on_classic_changed())
	extra_row.add_child(_classic_full)


func _on_classic_changed() -> void:
	if _source.selected == 1:
		rebuild()


func _classic_options() -> Dictionary:
	var elements: Array[String] = []
	for k in _elements:
		if (_elements[k] as CheckBox).button_pressed:
			elements.append(String(k))
	var o := {"elements": elements, "aspect": _aspect, "grid_w": _cols, "grid_h": _rows, "extra": _extra.text}
	for k in _presets:
		var ob: OptionButton = _presets[k]
		o[k] = ob.get_item_text(ob.selected) if ob.selected >= 0 else ""
	return o


func _update_tokens() -> void:
	var n := get_tokens()
	_tokens.text = "≈ %d of %d tokens" % [n, _token_limit]
	_tokens.add_theme_color_override("font_color", MediaUiTheme.DANGER if n > _token_limit else MediaUiTheme.TEXT_DIM)


static func _label(text: String, variation: StringName) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = variation
	return l
