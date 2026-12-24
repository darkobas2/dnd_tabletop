class_name CharacterEditDialog
extends ConfirmationDialog

## The basics of one character: name, player, rules, species, class and level, max HP, AC and sprite. Choices outside
## the ruleset go in as custom ids (decision D5). The launcher writes them (CharacterRecord.with_basics).

signal saved(character_id: String, basics: Dictionary)

const CUSTOM := "__custom__"

var name_edit: LineEdit
var player_edit: LineEdit
var ruleset_option: OptionButton
var species_option: OptionButton
var species_custom: LineEdit
var lineage_option: OptionButton
var class_option: OptionButton
var class_custom: LineEdit
var level_spin: SpinBox
var hp_spin: SpinBox
var hp_auto: CheckBox
var ac_spin: SpinBox
var ac_auto: CheckBox
var sprite_label: Label
## Another character's sprite (also an AI token) only as the character's own copy (PortraitFiles.copy_token on save).
var copy_check: CheckBox
var picker: TokenPicker
var error_label: Label

var record: Dictionary = {}
var _basics: Dictionary = {}
var _taken: Dictionary = {} # sprite file -> name of the character using it
var _sprites_dir := ""
var _sprite := ""


func _init() -> void:
	title = "Edit character"
	ok_button_text = "Save"
	exclusive = true
	dialog_hide_on_ok = false
	min_size = Vector2i(860, 0)
	_build()
	confirmed.connect(_on_ok)
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


## [param taken]: sprite file -> name of another character using it; [param sprites_dir]: BASE/player_sprites.
func open_for(rec: Dictionary, taken: Dictionary, sprites_dir: String) -> void:
	record = rec
	_taken = taken
	_sprites_dir = sprites_dir
	var model := CharacterModel.new(rec)
	_basics = CharacterRecord.basics(rec, model)
	title = "Edit character — %s" % _basics["name"]
	name_edit.text = _basics["name"]
	player_edit.text = _basics["player"]
	ruleset_option.clear()
	var rulesets := RulesDB.available()
	if not str(_basics["ruleset"]) in rulesets:
		rulesets.append(str(_basics["ruleset"]))
	for rid in rulesets:
		ruleset_option.add_item(CharactersTab.ruleset_label(rid))
		ruleset_option.set_item_metadata(ruleset_option.item_count - 1, rid)
		if rid == _basics["ruleset"]:
			ruleset_option.select(ruleset_option.item_count - 1)
	_fill_pickers(str(_basics["species"]), str(_basics["lineage"]), str(_basics["class"]))
	level_spin.value = int(_basics["level"])
	var locked: bool = _basics["level_locked"]
	class_option.disabled = locked
	class_custom.editable = not locked
	level_spin.editable = not locked
	for c: Control in [class_option, class_custom, level_spin]:
		c.tooltip_text = "The level log decides the class and level (level-ups)" if locked else ""
	_set_number(hp_spin, hp_auto, int(_basics["hp_max"]), model.hp_max())
	_set_number(ac_spin, ac_auto, int(_basics["ac"]), model.armor_class())
	_sprite = str(_basics["sprite"])
	picker.setup(sprites_dir.path_join(_sprite) if _sprite != "" else "", sprites_dir.get_base_dir(), "player_sprites")
	_update_sprite_label()
	error_label.text = ""
	popup_centered(Vector2i(860, 700))


## The basics as entered (CharacterRecord.with_basics keys); class and level only when no level log decides them.
func current_basics() -> Dictionary:
	var b := {"name": name_edit.text.strip_edges(), "player": player_edit.text.strip_edges(),
		"ruleset": str(ruleset_option.get_item_metadata(ruleset_option.selected)),
		"species": _picked(species_option, species_custom), "lineage": "",
		"hp_max": -1 if hp_auto.button_pressed else int(hp_spin.value),
		"ac": -1 if ac_auto.button_pressed else int(ac_spin.value), "sprite": _sprite}
	if _taken.has(_sprite) and copy_check.button_pressed:
		b["copy_of"] = _sprite
	if lineage_option.visible and lineage_option.selected > 0:
		b["lineage"] = str(lineage_option.get_item_metadata(lineage_option.selected))
	if not bool(_basics.get("level_locked", false)):
		b["class"] = _picked(class_option, class_custom)
		b["level"] = int(level_spin.value)
	return b


## "" when the basics can be saved, else what is wrong.
func validate() -> String:
	var b := current_basics()
	if b["name"] == "":
		return "A character needs a name."
	if b["sprite"] == "":
		return "Choose a sprite from player_sprites."
	if _taken.has(b["sprite"]) and not b.has("copy_of"):
		return "%s is %s's sprite: every character has its own (tick \"Use a copy\" to give this one its own copy)." % [b["sprite"], _taken[b["sprite"]]]
	return ""


func _on_ok() -> void:
	var err := validate()
	error_label.text = err
	if err != "":
		return
	saved.emit(str(record.get("id", "")), current_basics())
	hide()


func _build() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	box.add_child(grid)
	name_edit = _line(grid, "Name", "Character name")
	player_edit = _line(grid, "Player", "Who plays this character")
	ruleset_option = OptionButton.new()
	ruleset_option.item_selected.connect(func(_i: int) -> void:
		_fill_pickers(_picked(species_option, species_custom), "", _picked(class_option, class_custom)))
	_row(grid, "Rules", ruleset_option)
	var sp := HBoxContainer.new()
	species_option = OptionButton.new()
	species_option.item_selected.connect(func(_i: int) -> void: _on_species_changed(""))
	sp.add_child(species_option)
	species_custom = _custom_edit(sp, "Species id, e.g. aasimar")
	lineage_option = OptionButton.new()
	sp.add_child(lineage_option)
	_row(grid, "Species", sp)
	var cl := HBoxContainer.new()
	class_option = OptionButton.new()
	class_option.item_selected.connect(func(_i: int) -> void: class_custom.visible = _is_custom(class_option))
	cl.add_child(class_option)
	class_custom = _custom_edit(cl, "Class id, e.g. artificer")
	_row(grid, "Class", cl)
	var lv := HBoxContainer.new()
	level_spin = _spin(1, 20)
	lv.add_child(level_spin)
	_row(grid, "Level", lv)
	var hp := HBoxContainer.new()
	hp_spin = _spin(1, 999)
	hp.add_child(hp_spin)
	hp_auto = _auto_check(hp, hp_spin, "Max HP from the class levels and Constitution")
	_row(grid, "Max HP", hp)
	var ac := HBoxContainer.new()
	ac_spin = _spin(0, 30)
	ac.add_child(ac_spin)
	ac_auto = _auto_check(ac, ac_spin, "10 + DEX (or Unarmored Defense); armor is not modelled, so worn armor needs the number")
	_row(grid, "AC", ac)
	sprite_label = Label.new()
	sprite_label.theme_type_variation = &"LauncherDim"
	sprite_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(sprite_label)
	copy_check = CheckBox.new()
	copy_check.text = "Use a copy (this character gets its own pc_ file of the same art, with its 3D figure)"
	copy_check.focus_mode = Control.FOCUS_NONE
	copy_check.visible = false
	copy_check.toggled.connect(func(_on: bool) -> void: _update_sprite_label())
	box.add_child(copy_check)
	picker = TokenPicker.new()
	picker.custom_minimum_size = Vector2(0, 300)
	picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
	picker.token_selected.connect(func(path: String) -> void:
		_sprite = path.get_file() if path.get_base_dir() == _sprites_dir else ""
		_update_sprite_label())
	box.add_child(picker)
	error_label = Label.new()
	error_label.add_theme_color_override("font_color", LauncherStyle.DANGER)
	error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(error_label)


## Species and class pickers for the chosen ruleset; ids it does not know are kept as custom entries.
func _fill_pickers(species: String, lineage: String, klass: String) -> void:
	var db := RulesDB.load_ruleset(str(ruleset_option.get_item_metadata(ruleset_option.selected)))
	species_option.clear()
	species_option.add_item("—")
	species_option.set_item_metadata(0, "")
	for sid in db.species_ids():
		species_option.add_item(str(db.species_record(sid).get("name", sid)))
		species_option.set_item_metadata(species_option.item_count - 1, sid)
	_add_custom(species_option, species_custom, species)
	_on_species_changed(lineage)
	class_option.clear()
	class_option.add_item("—")
	class_option.set_item_metadata(0, "")
	for cid in db.class_ids():
		class_option.add_item(CharacterRecord.class_label(cid, db))
		class_option.set_item_metadata(class_option.item_count - 1, cid)
	_add_custom(class_option, class_custom, klass)


## Appends "Custom…" and selects [param id] (the custom entry when the list lacks it).
func _add_custom(option: OptionButton, edit: LineEdit, id: String) -> void:
	option.add_item("Custom…")
	option.set_item_metadata(option.item_count - 1, CUSTOM)
	option.select(0)
	var found := false
	for i in option.item_count:
		if str(option.get_item_metadata(i)) == id:
			option.select(i)
			found = true
	if not found and id != "":
		option.select(option.item_count - 1)
		edit.text = id
	edit.visible = _is_custom(option)


func _on_species_changed(lineage: String) -> void:
	species_custom.visible = _is_custom(species_option)
	lineage_option.clear()
	var sid := _picked(species_option, species_custom)
	var db := RulesDB.load_ruleset(str(ruleset_option.get_item_metadata(ruleset_option.selected)))
	var lineages: Array = db.species_record(sid).get("lineages", [])
	lineage_option.visible = not lineages.is_empty()
	if lineages.is_empty():
		return
	lineage_option.add_item(str(db.species_record(sid).get("lineage_choice", "Lineage")) + ": —")
	for l: Dictionary in lineages:
		lineage_option.add_item(str(l.get("name", l.get("id", ""))))
		lineage_option.set_item_metadata(lineage_option.item_count - 1, str(l.get("id", "")))
		if str(l.get("id", "")) == lineage:
			lineage_option.select(lineage_option.item_count - 1)


func _picked(option: OptionButton, edit: LineEdit) -> String:
	if option.selected < 0:
		return ""
	if _is_custom(option):
		return CharacterRecord.slug(edit.text)
	return str(option.get_item_metadata(option.selected))


static func _is_custom(option: OptionButton) -> bool:
	return option.selected >= 0 and str(option.get_item_metadata(option.selected)) == CUSTOM


## [param entered] -1 = from the rules ([param derived] is shown).
static func _set_number(spin: SpinBox, auto: CheckBox, entered: int, derived: int) -> void:
	auto.button_pressed = entered < 0
	spin.value = derived if entered < 0 else entered
	spin.editable = entered >= 0


func _update_sprite_label() -> void:
	copy_check.visible = _taken.has(_sprite)
	if not copy_check.visible:
		copy_check.set_pressed_no_signal(false)
	if _sprite == "":
		sprite_label.text = "Sprite: choose one from player_sprites"
	elif _taken.has(_sprite) and copy_check.button_pressed:
		sprite_label.text = "Sprite: a copy of %s's %s%s" % [_taken[_sprite], _sprite,
			" (an AI token: its portrait and the player's consent come along; use it only for that player's characters)" if PortraitFiles.is_token_file(_sprite) else ""]
	elif _taken.has(_sprite):
		sprite_label.text = "Sprite: %s (already %s's)" % [_sprite, _taken[_sprite]]
	else:
		sprite_label.text = "Sprite: %s" % _sprite


func _line(grid: GridContainer, label: String, placeholder: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.custom_minimum_size = Vector2(240, 0)
	_row(grid, label, e)
	return e


func _row(grid: GridContainer, label: String, field: Control) -> void:
	var l := Label.new()
	l.text = label
	l.theme_type_variation = &"LauncherDim"
	grid.add_child(l)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(field)


func _custom_edit(parent: Control, placeholder: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.custom_minimum_size = Vector2(150, 0)
	e.visible = false
	parent.add_child(e)
	return e


func _spin(lo: int, hi: int) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.select_all_on_focus = true
	s.custom_minimum_size = Vector2(90, 0)
	return s


func _auto_check(parent: Control, spin: SpinBox, tip: String) -> CheckBox:
	var c := CheckBox.new()
	c.text = "From the rules"
	c.tooltip_text = tip
	c.toggled.connect(func(on: bool) -> void: spin.editable = not on)
	parent.add_child(c)
	return c
