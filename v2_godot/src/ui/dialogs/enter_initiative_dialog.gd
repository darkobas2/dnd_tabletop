class_name EnterInitiativeDialog
extends ConfirmationDialog

## Enter the players' own initiative rolls (or roll for them); pending PCs are highlighted.

signal applied(count: int)

var encounter: EncounterState = null
var creature_ids: Array[String] = []
## id -> {edit: LineEdit, name: Label, roll: Button, status: Label}
var rows: Dictionary = {}

## Rows shown before the list scrolls.
const MAX_VISIBLE_ROWS := 8

var _grid: GridContainer
var _scroll: ScrollContainer
var _roll_all: Button
var _hint: Label


func _init() -> void:
	name = "EnterInitiativeDialog"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	title = "Enter initiative rolls"
	ok_button_text = "Apply"
	min_size = Vector2i(460, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	_hint = Label.new()
	_hint.theme_type_variation = &"DimLabel"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.custom_minimum_size = Vector2(420, 0)
	_hint.text = "Type each player's own d20 roll (the modifier is already in the number you enter), or press 🎲 to roll 1d20 + modifier for them."
	box.add_child(_hint)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.custom_minimum_size = Vector2(420, 60)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_scroll)
	_grid = GridContainer.new()
	_grid.columns = 4
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 8)
	_grid.add_theme_constant_override("v_separation", 6)
	_scroll.add_child(_grid)
	_roll_all = Button.new()
	_roll_all.text = "🎲 Roll all pending"
	_roll_all.tooltip_text = "Roll 1d20 + modifier for every creature that still has no initiative"
	_roll_all.focus_mode = Control.FOCUS_NONE
	_roll_all.pressed.connect(roll_pending)
	box.add_child(_roll_all)
	confirmed.connect(func() -> void: apply())
	about_to_popup.connect(_fit_scroll)
	visibility_changed.connect(func() -> void:
		if visible:
			_focus_first_pending.call_deferred()
		else:
			queue_free())


## [param ids] empty = every player character in the initiative.
func setup(enc: EncounterState, ids: Array = []) -> void:
	encounter = enc
	creature_ids.clear()
	if ids.is_empty() and enc != null:
		for c in enc.initiative.combatants:
			if c.is_player:
				creature_ids.append(c.id)
	else:
		for id: Variant in ids:
			if enc != null and enc.get_creature(str(id)) != null:
				creature_ids.append(str(id))
	for child in _grid.get_children():
		child.queue_free()
	rows.clear()
	for id in creature_ids:
		_add_row(id)
	if creature_ids.size() == 1:
		title = "Initiative for %s" % enc.get_creature(creature_ids[0]).name
	_update_rows()
	_fit_scroll()
	if visible:
		_focus_first_pending.call_deferred()


## The list shows every row up to MAX_VISIBLE_ROWS at a glance and scrolls beyond that.
func _fit_scroll() -> void:
	var n := creature_ids.size()
	if n == 0:
		return
	var grid_h := _grid.get_combined_minimum_size().y
	var h := grid_h if n <= MAX_VISIBLE_ROWS else grid_h / n * MAX_VISIBLE_ROWS
	_scroll.custom_minimum_size = Vector2(420, ceilf(h) + 2.0)


func _add_row(id: String) -> void:
	var c := encounter.get_creature(id)
	var name_lbl := Label.new()
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.clip_text = true
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_grid.add_child(name_lbl)
	var mod_lbl := Label.new()
	mod_lbl.theme_type_variation = &"DimLabel"
	mod_lbl.text = "%+d" % c.initiative_modifier
	mod_lbl.tooltip_text = "Initiative modifier"
	_grid.add_child(mod_lbl)
	var edit := LineEdit.new()
	edit.custom_minimum_size = Vector2(72, 0)
	edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	edit.placeholder_text = "—"
	edit.select_all_on_focus = true
	edit.text_changed.connect(func(_t: String) -> void: _update_rows())
	register_text_enter(edit)
	_grid.add_child(edit)
	var roll := Button.new()
	roll.text = "🎲"
	roll.tooltip_text = "Roll 1d20 %+d for %s (applied at once)" % [c.initiative_modifier, c.name]
	roll.focus_mode = Control.FOCUS_NONE
	roll.pressed.connect(roll_for.bind(id))
	_grid.add_child(roll)
	rows[id] = {"edit": edit, "name": name_lbl, "roll": roll, "mod": mod_lbl}


func _update_rows() -> void:
	var pending := 0
	for id in creature_ids:
		var c := encounter.get_creature(id)
		var row: Dictionary = rows.get(id, {})
		if c == null or row.is_empty():
			continue
		var typed: String = (row["edit"] as LineEdit).text.strip_edges()
		var is_pending := not c.initiative_rolled and typed == ""
		if is_pending:
			pending += 1
		var name_lbl: Label = row["name"]
		name_lbl.text = c.name + ("  (needs a roll)" if is_pending else "")
		name_lbl.add_theme_color_override("font_color", ThemeBuilder.WARN if is_pending else
			(ThemeBuilder.PC_COLOR if c.is_player else ThemeBuilder.NPC_COLOR))
		var edit: LineEdit = row["edit"]
		if typed == "" and c.initiative_rolled and not edit.has_focus():
			edit.placeholder_text = _fmt(c.initiative)
		elif typed == "":
			edit.placeholder_text = "—"
	_roll_all.disabled = pending == 0
	_roll_all.text = "🎲 Roll all pending (%d)" % pending if pending > 0 else "🎲 Roll all pending"


func _focus_first_pending() -> void:
	if not is_inside_tree():
		return
	for id in creature_ids:
		var c := encounter.get_creature(id)
		if c != null and not c.initiative_rolled and rows.has(id):
			(rows[id]["edit"] as LineEdit).grab_focus()
			return
	if not creature_ids.is_empty() and rows.has(creature_ids[0]):
		(rows[creature_ids[0]]["edit"] as LineEdit).grab_focus()


static func _fmt(v: float) -> String:
	return str(int(roundf(v))) if is_equal_approx(v, roundf(v)) else str(snappedf(v, 0.01))


## Rolls 1d20 + modifier for one creature through the encounter (logged) and shows the result.
func roll_for(id: String) -> void:
	if encounter == null or not rows.has(id):
		return
	var res := encounter.roll_initiative(id)
	if res != null and res.ok():
		(rows[id]["edit"] as LineEdit).text = str(res.total)
		(rows[id]["roll"] as Button).tooltip_text = "Rolled %s = %d" % [res.canonical, res.total]
	_update_rows()


func roll_pending() -> void:
	for id in creature_ids:
		var c := encounter.get_creature(id)
		if c != null and not c.initiative_rolled and (rows[id]["edit"] as LineEdit).text.strip_edges() == "":
			roll_for(id)


## Applies every typed value that differs from the creature's current one. Returns the count.
func apply() -> int:
	if encounter == null:
		return 0
	var n := 0
	for id in creature_ids:
		var c := encounter.get_creature(id)
		if c == null or not rows.has(id):
			continue
		var text: String = (rows[id]["edit"] as LineEdit).text.strip_edges()
		if text == "" or not text.is_valid_float():
			continue
		var v := text.to_float()
		if c.initiative_rolled and is_equal_approx(c.initiative, v):
			continue
		encounter.set_initiative(id, v)
		n += 1
	applied.emit(n)
	return n
