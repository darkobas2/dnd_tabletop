class_name CreatureEditorDialog
extends ConfirmationDialog

## Creature editor (every V1 field + size, initiative, conditions, death saves, token picker);
## also "Add creature here" with an auto-numbered name.

signal saved(creature_id: String, changed_keys: PackedStringArray)
signal added(creature: CreatureState)

const NO_CELL := Vector2i(-1, -1)
const DEFAULT_NAME := "New Creature"

var encounter: EncounterState = null
## "" while adding a new creature.
var creature_id: String = ""
var add_cell: Vector2i = NO_CELL

var name_edit: LineEdit
var player_check: CheckBox
var visible_check: CheckBox
var hp_spin: SpinBox
var hp_max_spin: SpinBox
var temp_spin: SpinBox
var ac_spin: SpinBox
var speed_spin: SpinBox
var init_mod_spin: SpinBox
var init_edit: LineEdit
var size_option: OptionButton
var scale_spin: SpinBox
var success_spin: SpinBox
var failure_spin: SpinBox
var notes_edit: TextEdit
var token_picker: TokenPicker
var token_preview: TextureRect
var token_label: Label
## condition name -> CheckBox
var condition_checks: Dictionary = {}
var extra_conditions_label: Label

var _name_auto: bool = true
var _original_conditions: Array[String] = []


func _init() -> void:
	name = "CreatureEditorDialog"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	ok_button_text = "Save"
	min_size = Vector2i(940, 0) # the height wraps the content (no outer scroll bar)
	_build()
	confirmed.connect(func() -> void: apply())
	visibility_changed.connect(func() -> void:
		if visible:
			_focus_name.call_deferred()
		else:
			queue_free())


func _focus_name() -> void:
	if not is_inside_tree():
		return
	name_edit.grab_focus()
	name_edit.caret_column = name_edit.text.length()


func setup_edit(enc: EncounterState, id: String) -> void:
	encounter = enc
	creature_id = id
	add_cell = NO_CELL
	var c := enc.get_creature(id)
	title = "Edit creature — %s" % c.name
	ok_button_text = "Save"
	_name_auto = false
	_load(c)


## [param defaults]: V1 keys overriding the new-creature defaults (name, hp, token_path, …).
func setup_add(enc: EncounterState, cell: Vector2i, defaults: Dictionary = {}) -> void:
	encounter = enc
	creature_id = ""
	add_cell = cell
	title = "Add creature at (%d, %d)" % [cell.x, cell.y] if cell != NO_CELL else "Add creature"
	ok_button_text = "Add"
	var c := CreatureState.create(DEFAULT_NAME, 10, 10)
	c.apply_fields(defaults)
	_name_auto = c.name == DEFAULT_NAME
	_load(c)
	if _name_auto and c.token_path != "":
		name_edit.text = _numbered_name(NameUtils.extract_creature_name(c.token_path.get_file()))


func _build() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(columns)
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(430, 0)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 6)
	columns.add_child(left)
	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(440, 0)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 6)
	columns.add_child(right)
	_build_stats(left)
	_build_conditions(left)
	_build_token(right)
	_header(box, "Notes")
	notes_edit = TextEdit.new()
	notes_edit.placeholder_text = "Notes…"
	notes_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	notes_edit.custom_minimum_size = Vector2(0, 64)
	box.add_child(notes_edit)


func _build_stats(parent: VBoxContainer) -> void:
	_header(parent, "Stats")
	var r1 := _row(parent)
	_label(r1, "Name")
	name_edit = LineEdit.new()
	name_edit.placeholder_text = "Creature name"
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.text_changed.connect(func(_t: String) -> void: _name_auto = false)
	register_text_enter(name_edit)
	r1.add_child(name_edit)
	var r2 := _row(parent)
	player_check = _check(r2, "Player character", "PCs have blue bases, roll their own initiative and make death saves at 0 HP")
	visible_check = _check(r2, "Visible to players", "Hidden creatures are dimmed for the DM and absent from the player view")
	var r3 := _row(parent)
	_label(r3, "HP")
	hp_spin = _spin(r3, 0, 9999, "", "Current hit points")
	_label(r3, "/")
	hp_max_spin = _spin(r3, 1, 9999, "", "Maximum hit points")
	_label(r3, "   Temp")
	temp_spin = _spin(r3, 0, 999, "", "Temporary hit points (absorbed before real HP)")
	var r4 := _row(parent)
	_label(r4, "AC")
	ac_spin = _spin(r4, 0, 30, "", "Armor class")
	_label(r4, "   Speed")
	speed_spin = _spin(r4, 0, 200, " ft", "Walking speed in feet (movement range)")
	_label(r4, "   Init mod")
	init_mod_spin = _spin(r4, -10, 20, "", "Initiative modifier (added to 1d20)")
	var r5 := _row(parent)
	_label(r5, "Initiative")
	init_edit = LineEdit.new()
	init_edit.placeholder_text = "not rolled"
	init_edit.custom_minimum_size = Vector2(88, 0)
	init_edit.tooltip_text = "Initiative value (empty = not rolled yet)"
	register_text_enter(init_edit)
	r5.add_child(init_edit)
	_label(r5, "   Size")
	size_option = OptionButton.new()
	size_option.focus_mode = Control.FOCUS_NONE
	for s in CreatureState.SIZES:
		size_option.add_item(s)
	size_option.tooltip_text = "Size category: Large = 2×2 cells, Huge = 3×3, Gargantuan = 4×4"
	r5.add_child(size_option)
	_label(r5, "   Token")
	scale_spin = _spin(r5, 20, 400, "%", "Token art scale") # step 1: saving must not round a saved 123 % to 125 %
	var r6 := _row(parent)
	_label(r6, "Death saves")
	_label(r6, "  ✓")
	success_spin = _spin(r6, 0, 3, "", "Successful death saves (3 = stable)")
	_label(r6, "  ✗")
	failure_spin = _spin(r6, 0, 3, "", "Failed death saves (3 = dead)")


func _build_conditions(parent: VBoxContainer) -> void:
	_header(parent, "Conditions")
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 2)
	parent.add_child(grid)
	for info in ConditionCatalog.all():
		var cb := CheckBox.new()
		cb.text = "%s %s" % [info["glyph"], info["name"]]
		cb.tooltip_text = info["description"]
		cb.focus_mode = Control.FOCUS_NONE
		cb.add_theme_color_override("font_color", (info["color"] as Color).lightened(0.35))
		cb.add_theme_color_override("font_hover_color", (info["color"] as Color).lightened(0.55))
		cb.add_theme_color_override("font_pressed_color", (info["color"] as Color).lightened(0.35))
		cb.add_theme_color_override("font_hover_pressed_color", (info["color"] as Color).lightened(0.55))
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(cb)
		condition_checks[info["name"]] = cb
	extra_conditions_label = Label.new()
	extra_conditions_label.theme_type_variation = &"DimLabel"
	extra_conditions_label.visible = false
	parent.add_child(extra_conditions_label)


func _build_token(parent: VBoxContainer) -> void:
	_header(parent, "Token")
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	parent.add_child(row)
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"InsetPanel"
	row.add_child(frame)
	token_preview = TextureRect.new()
	token_preview.custom_minimum_size = Vector2(64, 64)
	token_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	token_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	frame.add_child(token_preview)
	token_label = Label.new()
	token_label.theme_type_variation = &"DimLabel"
	token_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	token_label.custom_minimum_size = Vector2(200, 0)
	token_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	token_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(token_label)
	token_picker = TokenPicker.new()
	token_picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
	token_picker.list.custom_minimum_size = Vector2(0, 250)
	token_picker.token_selected.connect(_on_token_selected)
	token_picker.loader.thumb_ready.connect(func(path: String, tex: Texture2D) -> void:
		if path == token_picker.selected_path:
			_show_token(path, tex))
	parent.add_child(token_picker)


func _header(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"HeaderLabel"
	parent.add_child(l)


func _row(parent: Control) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	parent.add_child(h)
	return h


func _label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"DimLabel"
	parent.add_child(l)
	return l


func _spin(parent: Control, lo: int, hi: int, suffix: String, tip: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 1
	s.rounded = true
	s.suffix = suffix
	s.tooltip_text = tip
	s.select_all_on_focus = true
	s.custom_minimum_size = Vector2(84, 0)
	register_text_enter(s.get_line_edit())
	parent.add_child(s)
	return s


func _check(parent: Control, text: String, tip: String) -> CheckBox:
	var cb := CheckBox.new()
	cb.text = text
	cb.tooltip_text = tip
	cb.focus_mode = Control.FOCUS_NONE
	parent.add_child(cb)
	return cb


func _load(c: CreatureState) -> void:
	name_edit.text = c.name
	player_check.button_pressed = c.is_player
	visible_check.button_pressed = c.is_visible
	hp_max_spin.value = c.hp_max
	hp_spin.value = c.hp
	temp_spin.value = c.hp_temp
	ac_spin.value = c.ac
	speed_spin.value = c.speed
	init_mod_spin.value = c.initiative_modifier
	init_edit.text = _fmt_init(c) if c.initiative_rolled else ""
	size_option.select(maxi(0, Array(CreatureState.SIZES).find(c.size_category)))
	scale_spin.value = roundi(c.token_scale * 100.0)
	success_spin.value = int(c.death_saves.get("successes", 0))
	failure_spin.value = int(c.death_saves.get("failures", 0))
	notes_edit.text = c.notes
	_original_conditions = c.conditions.duplicate()
	var extra := PackedStringArray()
	for cond in c.conditions:
		if condition_checks.has(cond):
			(condition_checks[cond] as CheckBox).button_pressed = true
		else:
			extra.append(cond)
	extra_conditions_label.visible = not extra.is_empty()
	extra_conditions_label.text = "Also: " + ", ".join(extra)
	token_picker.setup(c.token_path)
	_show_token(c.token_path, token_picker.loader.get_cached(c.token_path))


static func _fmt_init(c: CreatureState) -> String:
	return str(int(roundf(c.initiative))) if is_equal_approx(c.initiative, roundf(c.initiative)) else str(snappedf(c.initiative, 0.01))


func _show_token(path: String, tex: Texture2D) -> void:
	token_preview.texture = tex
	token_label.text = path.get_file() if path != "" else "No token image (a plain base is drawn)"


func _on_token_selected(path: String) -> void:
	_show_token(path, token_picker.loader.get_cached(path))
	if _name_auto and path != "":
		name_edit.text = _numbered_name(NameUtils.extract_creature_name(path.get_file()))


## "Goblin" when free, else the first free "Goblin N" (N ≥ 2), like the launcher's numbering.
func _numbered_name(base: String) -> String:
	if encounter == null:
		return base
	var taken := {}
	for c in encounter.creatures:
		taken[c.name] = true
	if not taken.has(base):
		return base
	var n := 2
	while taken.has(NameUtils.numbered(base, n - 1, 2)):
		n += 1
	return NameUtils.numbered(base, n - 1, 2)


## The V1 field dictionary described by the controls.
func get_fields() -> Dictionary:
	var conds: Array = []
	for cond in _original_conditions: # keep the order: the first condition tints the token
		if not condition_checks.has(cond) or (condition_checks[cond] as CheckBox).button_pressed:
			conds.append(cond)
	for cond: String in condition_checks:
		if (condition_checks[cond] as CheckBox).button_pressed and not conds.has(cond):
			conds.append(cond)
	var init_text := init_edit.text.strip_edges()
	var initiative: Variant = null
	if init_text.is_valid_float():
		initiative = init_text.to_float()
	var name_text := name_edit.text.strip_edges()
	return {
		"name": name_text if name_text != "" else "Unnamed",
		"hp": int(hp_spin.value), "hp_max": int(hp_max_spin.value), "hp_temp": int(temp_spin.value),
		"ac": int(ac_spin.value), "speed": int(speed_spin.value),
		"conditions": conds, "initiative": initiative, "initiative_modifier": int(init_mod_spin.value),
		"is_visible": visible_check.button_pressed, "is_player": player_check.button_pressed,
		"size_category": CreatureState.SIZES[size_option.selected] if size_option.selected >= 0 else "Medium",
		"token_path": token_picker.get_selected_path(), "token_scale": scale_spin.value / 100.0,
		"notes": notes_edit.text,
		"death_saves": {"successes": int(success_spin.value), "failures": int(failure_spin.value)},
	}


## What Save/Add does. Returns the edited/created creature id ("" when nothing happened).
func apply() -> String:
	if encounter == null:
		return ""
	var fields := get_fields()
	if creature_id != "":
		if encounter.get_creature(creature_id) == null:
			return ""
		var keys := encounter.update_creature(creature_id, fields)
		saved.emit(creature_id, keys)
		return creature_id
	var c := CreatureState.create(str(fields["name"]), int(fields["hp"]), int(fields["hp_max"]))
	c.apply_fields(fields)
	if add_cell != NO_CELL:
		c.position = encounter.geometry.clamp_cell(add_cell, c.get_footprint())
	if not encounter.add_creature(c):
		return ""
	added.emit(c)
	return c.id
