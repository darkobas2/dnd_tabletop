class_name RosterRow
extends PanelContainer

## One "add at launch" row: a monster row (Qty, HP, AC, Size %, PC) or a party row (Lvl, HP,
## AC, Size %, Familiar). Edits go straight into the row dictionary (V1 fields) and emit
## changed; nothing is rebuilt while typing. A character's row shows its name, level, HP and AC read-only.

signal changed(row: Dictionary)
signal removed(row: Dictionary)

const ICON_PX := 44
const NAME_TIP := "Name of new copies (\"Goblin\" becomes \"Goblin 1\", \"Goblin 2\", … when Qty > 1)"

var row: Dictionary
var qty_spin: SpinBox = null
var saved_label: Label
var name_edit: LineEdit
## Paths the widgets were built for (a changed image means a rebuild).
var art_path: String
var token_path: String
var _icon: TextureRect
var _hp_spin: SpinBox
var _ac_spin: SpinBox
var _size_spin: SpinBox
var _lvl_spin: SpinBox = null
var _pc_check: CheckBox = null
var _fam_option: OptionButton = null


func _init(p_row: Dictionary, familiars: Array[AssetScanner.TokenInfo]) -> void:
	row = p_row
	art_path = row["art_path"]
	token_path = row["token_path"]
	theme_type_variation = &"LauncherRow"
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	_icon = TextureRect.new()
	_icon.custom_minimum_size = Vector2(ICON_PX, ICON_PX)
	_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_icon.tooltip_text = row["file"] if row["token_path"] != "" else "Token image not found: %s (this row is not launched)" % row["file"]
	box.add_child(_icon)
	name_edit = LineEdit.new()
	name_edit.text = row["name"]
	name_edit.placeholder_text = "Creature name"
	name_edit.custom_minimum_size = Vector2(170, 0)
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.size_flags_stretch_ratio = 2.0
	name_edit.tooltip_text = NAME_TIP
	name_edit.text_changed.connect(func(t: String) -> void: _edit("name", t))
	box.add_child(name_edit)
	if row["kind"] == "party":
		_lvl_spin = _spin(box, "Lvl", 1, 20, int(row["level"]), 64, "Level (kept for the character sheet)")
		_lvl_spin.value_changed.connect(func(v: float) -> void: _edit("level", int(v)))
	else:
		qty_spin = _spin(box, "Qty", 1, 50, maxi(int(row["count"]), int(row["saved"])), 68,
			"Creatures with this token. Saved ones are reused first; the rest are added as new.")
		qty_spin.value_changed.connect(func(v: float) -> void: _edit("count", int(v)))
	_hp_spin = _spin(box, "HP", 1, 9999, int(row["hp"]), 76, "HP and max HP of new copies (saved creatures keep theirs)")
	_hp_spin.value_changed.connect(func(v: float) -> void: _edit("hp", int(v)))
	_ac_spin = _spin(box, "AC", 0, 30, int(row["ac"]), 64, "Armor class of new copies")
	_ac_spin.value_changed.connect(func(v: float) -> void: _edit("ac", int(v)))
	_size_spin = _spin(box, "Size", 20, 400, int(row["size"]), 84, "Token size in % of a cell (200 % = Large, 300 % = Huge)")
	_size_spin.suffix = "%"
	_size_spin.step = 5
	_size_spin.value_changed.connect(func(v: float) -> void:
		row["size_set"] = true
		_edit("size", int(v)))
	if row["kind"] == "party":
		_fam_option = OptionButton.new()
		_fam_option.custom_minimum_size = Vector2(150, 0)
		_fam_option.tooltip_text = "Familiar: a summon token linked to this character (1 HP, AC 11, half size)"
		_fam_option.add_item("No familiar")
		_fam_option.set_item_metadata(0, "")
		for f in familiars:
			_fam_option.add_item(f.name)
			_fam_option.set_item_metadata(_fam_option.item_count - 1, f.path)
		_fam_option.item_selected.connect(func(i: int) -> void: _edit("familiar", str(_fam_option.get_item_metadata(i))))
		box.add_child(_fam_option)
	else:
		_pc_check = CheckBox.new()
		_pc_check.text = "PC"
		_pc_check.tooltip_text = "Player character: blue base, shown with exact HP in the player view"
		_pc_check.toggled.connect(func(on: bool) -> void: _edit("is_player", on))
		box.add_child(_pc_check)
	saved_label = Label.new()
	saved_label.theme_type_variation = &"LauncherDim"
	saved_label.custom_minimum_size = Vector2(90, 0)
	saved_label.mouse_filter = Control.MOUSE_FILTER_STOP
	box.add_child(saved_label)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(spacer)
	var del := Button.new()
	del.icon = LauncherStyle.icon(&"cross", 12)
	del.theme_type_variation = &"LauncherGhost"
	del.focus_mode = Control.FOCUS_NONE
	del.tooltip_text = "Remove this row (saved creatures on the map are kept)"
	del.pressed.connect(func() -> void: removed.emit(row))
	box.add_child(del)
	refresh_saved()


func set_thumbnail(tex: Texture2D) -> void:
	_icon.texture = tex


## Widgets from the row (the model may have been changed without the widgets, e.g. a library click
## raising the Qty), then the saved-count badge and the Qty floor (never below the saved creatures).
func refresh_saved() -> void:
	if name_edit.text != str(row["name"]):
		name_edit.text = str(row["name"])
	var character := str(row.get("character_id", "")) != ""
	for field: Control in [name_edit, _hp_spin, _ac_spin, _lvl_spin]:
		if field != null:
			field.set("editable", not character)
	name_edit.tooltip_text = ("%s is a character: name, level, HP and AC come from the Characters tab" % str(row["name"])) \
		if character else NAME_TIP
	_hp_spin.set_value_no_signal(int(row["hp"]))
	_ac_spin.set_value_no_signal(int(row["ac"]))
	_size_spin.set_value_no_signal(int(row["size"]))
	if _lvl_spin != null:
		_lvl_spin.set_value_no_signal(int(row["level"]))
	if _pc_check != null:
		_pc_check.set_pressed_no_signal(bool(row["is_player"]))
	if _fam_option != null:
		for i in _fam_option.item_count:
			if str(_fam_option.get_item_metadata(i)) == str(row["familiar"]):
				_fam_option.select(i)
				break
	var n := int(row["saved"])
	if row["token_path"] == "":
		saved_label.text = "no image!"
		saved_label.tooltip_text = "Token image not found: this row is kept but not launched"
		saved_label.add_theme_color_override("font_color", LauncherStyle.WARN)
	elif n > 0:
		saved_label.text = "%d saved" % n
		saved_label.tooltip_text = "%d saved creature%s use this token and open as they are.\nName/HP/AC/PC apply to new copies only." % [n, "" if n == 1 else "s"]
		saved_label.add_theme_color_override("font_color", LauncherStyle.INFO)
	else:
		saved_label.text = "new"
		saved_label.tooltip_text = "Created at launch"
		saved_label.add_theme_color_override("font_color", LauncherStyle.TEXT_FAINT)
	if qty_spin != null:
		qty_spin.min_value = maxi(1, n)
		qty_spin.set_value_no_signal(maxi(int(row["count"]), int(qty_spin.min_value)))


func _spin(parent: Control, label: String, lo: int, hi: int, value: int, width: int, tip: String) -> SpinBox:
	var l := Label.new()
	l.theme_type_variation = &"LauncherDim"
	l.text = label
	parent.add_child(l)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.value = clampi(value, lo, hi)
	s.custom_minimum_size = Vector2(width, 0)
	s.select_all_on_focus = true
	s.tooltip_text = tip
	parent.add_child(s)
	return s


func _edit(key: String, value: Variant) -> void:
	row[key] = value
	changed.emit(row)
