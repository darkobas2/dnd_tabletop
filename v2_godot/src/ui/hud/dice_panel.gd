class_name DicePanel
extends VBoxContainer

## Dice tab: quick dice, adv/dis, modifier, free expression, big result, history; every roll is logged.

const QUICK := [
	["d4", "1d4"], ["d6", "1d6"], ["d8", "1d8"], ["d10", "1d10"],
	["d12", "1d12"], ["d20", "1d20"], ["d100", "1d100"], ["2d6", "2d6"],
]
const HISTORY_MAX := 50

var encounter: EncounterState = null
var expr_edit: LineEdit
var result_label: Label
var detail_label: Label
var error_label: Label
var adv_button: Button
var dis_button: Button
var modifier_spin: SpinBox
var history_view: RichTextLabel
## "", "adv" or "dis"
var adv_mode: String = ""
## Newest first: [{expr, total, details, tag}]
var history: Array[Dictionary] = []
## The last successful roll (null before the first).
var last_result: DiceRoller.RollResult = null


func _init() -> void:
	add_theme_constant_override("separation", 6)
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 4)
	add_child(grid)
	for q: Array in QUICK:
		var b := Button.new()
		b.text = q[0]
		b.tooltip_text = "Roll %s (+ modifier, with advantage/disadvantage when set)" % q[1]
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(quick_roll.bind(str(q[1])))
		grid.add_child(b)
	var mods := HBoxContainer.new()
	mods.add_theme_constant_override("separation", 4)
	add_child(mods)
	var group := ButtonGroup.new()
	group.allow_unpress = true
	adv_button = _mode_button(mods, "Adv", "Advantage: d20s become 2d20 keep highest", group, "adv")
	dis_button = _mode_button(mods, "Dis", "Disadvantage: d20s become 2d20 keep lowest", group, "dis")
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mods.add_child(spacer)
	var mod_lbl := Label.new()
	mod_lbl.text = "Mod"
	mod_lbl.theme_type_variation = &"DimLabel"
	mods.add_child(mod_lbl)
	modifier_spin = SpinBox.new()
	modifier_spin.min_value = -20
	modifier_spin.max_value = 20
	modifier_spin.rounded = true
	modifier_spin.custom_minimum_size = Vector2(76, 0)
	modifier_spin.tooltip_text = "Added to the quick dice (e.g. +5 → 1d20+5)"
	modifier_spin.select_all_on_focus = true
	mods.add_child(modifier_spin)
	modifier_spin.get_line_edit().text_submitted.connect(func(_t: String) -> void:
		modifier_spin.get_line_edit().release_focus()) # Enter hands the keyboard back to the table
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	add_child(row)
	expr_edit = LineEdit.new()
	expr_edit.placeholder_text = "e.g. 2d6+3, 1d20adv+5, 4d6kh3"
	expr_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	expr_edit.text_submitted.connect(_on_submitted)
	row.add_child(expr_edit)
	var roll_btn := Button.new()
	roll_btn.text = "Roll"
	roll_btn.theme_type_variation = &"PrimaryButton"
	roll_btn.focus_mode = Control.FOCUS_NONE
	roll_btn.pressed.connect(func() -> void: _on_submitted(expr_edit.text))
	row.add_child(roll_btn)
	error_label = Label.new()
	error_label.add_theme_color_override("font_color", ThemeBuilder.DANGER)
	error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_label.visible = false
	add_child(error_label)
	var result_box := PanelContainer.new()
	result_box.theme_type_variation = &"InsetPanel"
	add_child(result_box)
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 0)
	result_box.add_child(rv)
	result_label = Label.new()
	result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	result_label.add_theme_font_size_override("font_size", 30)
	result_label.add_theme_color_override("font_color", ThemeBuilder.GOLD)
	result_label.text = "—"
	rv.add_child(result_label)
	detail_label = Label.new()
	detail_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_label.theme_type_variation = &"DimLabel"
	detail_label.text = "Roll something"
	rv.add_child(detail_label)
	var hist_head := HBoxContainer.new()
	add_child(hist_head)
	var hist_lbl := Label.new()
	hist_lbl.text = "History"
	hist_lbl.theme_type_variation = &"FaintLabel"
	hist_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hist_head.add_child(hist_lbl)
	var clear_btn := Button.new()
	clear_btn.text = "Clear"
	clear_btn.tooltip_text = "Clear the roll history (the combat log keeps every roll)"
	clear_btn.theme_type_variation = &"FlatButton"
	clear_btn.focus_mode = Control.FOCUS_NONE
	clear_btn.pressed.connect(clear_history)
	hist_head.add_child(clear_btn)
	history_view = RichTextLabel.new()
	history_view.theme_type_variation = &"LogText"
	history_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	history_view.custom_minimum_size = Vector2(0, 60)
	history_view.bbcode_enabled = false
	history_view.focus_mode = Control.FOCUS_NONE
	history_view.selection_enabled = true
	add_child(history_view)


func _mode_button(parent: Control, text: String, tip: String, group: ButtonGroup, mode: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.toggle_mode = true
	b.button_group = group
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(48, 0)
	b.toggled.connect(func(on: bool) -> void:
		if on:
			adv_mode = mode
		elif adv_mode == mode:
			adv_mode = "")
	parent.add_child(b)
	return b


func bind_encounter(enc: EncounterState) -> void:
	encounter = enc


## Sets the advantage mode ("", "adv", "dis") and the toggle buttons.
func set_adv_mode(mode: String) -> void:
	adv_mode = mode if mode in ["adv", "dis"] else ""
	adv_button.set_pressed_no_signal(adv_mode == "adv")
	dis_button.set_pressed_no_signal(adv_mode == "dis")


## The expression a quick button rolls: base + modifier, then advantage/disadvantage.
func quick_expression(base: String) -> String:
	var expr := base
	var mod := int(modifier_spin.value)
	if mod != 0:
		expr += "%+d" % mod
	return _with_mode(expr)


func quick_roll(base: String) -> DiceRoller.RollResult:
	return roll(quick_expression(base), false)


## Advantage/disadvantage only touches plain 1d20 terms (attacks, checks, saves); damage dice
## such as 8d6 roll as typed.
func _with_mode(expr: String) -> String:
	if adv_mode == "":
		return expr
	var p := DiceRoller.parse(expr)
	if not p["ok"]:
		return expr
	for t: Dictionary in p["terms"]:
		if t["kind"] == "dice" and int(t["count"]) == 1 and int(t["sides"]) == 20 and str(t["keep"]) == "":
			return DiceRoller.with_advantage(expr, adv_mode)
	return expr


## Rolls [param expr] (logged when an encounter is bound). Returns the result (check .ok()).
## [param apply_mode]: rewrite d20s for the current advantage/disadvantage toggle first.
func roll(expr: String, apply_mode: bool = true) -> DiceRoller.RollResult:
	var final_expr := _with_mode(expr) if apply_mode else expr
	var res: DiceRoller.RollResult
	if encounter != null:
		res = encounter.roll_dice(final_expr, "DM")
	else:
		res = DiceRoller.roll(final_expr, null, "DM")
	if not res.ok():
		error_label.text = "Error: %s" % res.error
		error_label.visible = true
		return res
	error_label.visible = false
	last_result = res
	result_label.text = str(res.total)
	var col := ThemeBuilder.GOLD
	if res.is_crit:
		col = ThemeBuilder.OK
	elif res.is_fumble:
		col = ThemeBuilder.DANGER
	result_label.add_theme_color_override("font_color", col)
	var tag := "CRIT!" if res.is_crit else ("FUMBLE" if res.is_fumble else "")
	detail_label.text = res.breakdown + ("  " + tag if tag != "" else "")
	history.insert(0, {"expr": res.canonical, "total": res.total, "details": res.details, "tag": tag})
	if history.size() > HISTORY_MAX:
		history.resize(HISTORY_MAX)
	_render_history()
	return res


func clear_history() -> void:
	history.clear()
	_render_history()


func _render_history() -> void:
	history_view.clear()
	for h in history:
		history_view.push_color(ThemeBuilder.TEXT)
		history_view.add_text(str(h["expr"]))
		history_view.pop()
		history_view.add_text(" = ")
		history_view.push_color(ThemeBuilder.OK if h["tag"] == "CRIT!" else (ThemeBuilder.DANGER if h["tag"] == "FUMBLE" else ThemeBuilder.GOLD))
		history_view.add_text(str(h["total"]))
		history_view.pop()
		history_view.push_color(ThemeBuilder.TEXT_FAINT)
		history_view.add_text("   " + str(h["details"]))
		history_view.pop()
		if h["tag"] != "":
			history_view.push_color(ThemeBuilder.OK if h["tag"] == "CRIT!" else ThemeBuilder.DANGER)
			history_view.add_text("  " + str(h["tag"]))
			history_view.pop()
		history_view.newline()


func _on_submitted(text: String) -> void:
	var expr := text.strip_edges()
	if expr == "":
		return
	var res := roll(expr)
	if res.ok():
		expr_edit.select_all()
		expr_edit.release_focus() # the table's hotkeys (Space = next turn) work again
	else:
		expr_edit.grab_focus()
		expr_edit.select_all() # the next keystroke replaces the bad expression
