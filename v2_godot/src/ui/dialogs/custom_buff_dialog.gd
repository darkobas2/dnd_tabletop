class_name CustomBuffDialog
extends ConfirmationDialog

## A temporary bonus the DM types for a creature (✨ Buffs → ＋ Temporary bonus…): a name, AC +/-, a bonus to attack rolls
## and saves ("+1", "1d4", "-2"), extra damage on its hits, for some rounds or until taken off. Stored as a Buffs.CUSTOM
## entry, so every roll counts it like a spell's buff.

var encounter: EncounterState = null
var creature_id := ""
var name_edit: LineEdit
var ac_spin: SpinBox
var attack_edit: LineEdit
var save_edit: LineEdit
var damage_edit: LineEdit
var type_edit: LineEdit
var rounds_spin: SpinBox
var error_label: Label


func _init() -> void:
	name = "CustomBuffDialog"
	theme = ThemeBuilder.create_theme()
	title = "✨ Temporary bonus"
	ok_button_text = "Add"
	dialog_hide_on_ok = false
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	var box := VBoxContainer.new()
	add_child(box)
	box.add_child(grid)
	name_edit = _line(grid, "Name", "e.g. Ring of Protection, Inspired")
	grid.add_child(SheetUI.dim("AC"))
	ac_spin = SheetUI.spin(-10, 10, 72, "Added to its AC (negative lowers it)")
	grid.add_child(ac_spin)
	attack_edit = _line(grid, "Attack rolls", "+1, 1d4, -2 (empty = none)")
	save_edit = _line(grid, "Saving throws", "+1, 1d4, -2 (empty = none)")
	damage_edit = _line(grid, "Damage on its hits", "+2, 1d6 (empty = none)")
	type_edit = _line(grid, "Damage type", "fire, radiant … (optional)")
	grid.add_child(SheetUI.dim("Rounds"))
	rounds_spin = SheetUI.spin(0, 1000, 72, "How many rounds it lasts (0 = until it is taken off)")
	grid.add_child(rounds_spin)
	error_label = Label.new()
	error_label.add_theme_color_override("font_color", ThemeBuilder.DANGER)
	box.add_child(error_label)
	get_ok_button().pressed.connect(_on_ok)
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


func open_for(enc: EncounterState, c: CreatureState) -> bool:
	if enc == null or c == null:
		return false
	encounter = enc
	creature_id = c.id
	title = "✨ Temporary bonus for %s" % c.name
	return true


## The rule entered (Buffs.custom_rule).
func rule() -> Dictionary:
	return Buffs.custom_rule(int(ac_spin.value), attack_edit.text, save_edit.text, damage_edit.text, type_edit.text)


## "" when it can be added, else what is wrong.
func validate() -> String:
	for pair: Array in [[attack_edit, "attack rolls"], [save_edit, "saving throws"], [damage_edit, "damage"]]:
		var t := (pair[0] as LineEdit).text.strip_edges()
		if t != "" and Buffs._signed(t) == "" and t.replace(" ", "") not in ["0", "+0", "-0"]:
			return "Not a number or dice for %s: %s" % [pair[1], t]
	if rule()["text"] == "no change":
		return "Enter at least one bonus (AC, attack rolls, saves or damage)."
	return ""


## Adds it (true), or shows what is wrong.
func add() -> bool:
	var why := validate()
	error_label.text = why
	if why != "":
		return false
	var c := encounter.get_creature(creature_id)
	if c == null:
		return false
	var info := {"name": name_edit.text.strip_edges() if name_edit.text.strip_edges() != "" else "Bonus", "rule": rule(),
		"cast_id": CreatureState.generate_uuid().left(8)}
	var n := int(rounds_spin.value)
	if n > 0:
		if encounter.initiative.in_combat:
			info["ends_round"] = encounter.initiative.round_number + n
		else:
			info["rounds_left"] = n
	Buffs.add(encounter, c, Buffs.CUSTOM, info)
	return true


func _on_ok() -> void:
	if add():
		hide()


func _line(grid: GridContainer, label: String, placeholder: String) -> LineEdit:
	grid.add_child(SheetUI.dim(label))
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.custom_minimum_size = Vector2(240, 0)
	grid.add_child(e)
	return e
