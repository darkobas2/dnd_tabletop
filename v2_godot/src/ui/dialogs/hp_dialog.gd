class_name HpDialog
extends ConfirmationDialog

## Damage / Heal / Set HP / Temp HP for one or more creatures; the amount may be a dice expression.

## [param summary]: one line for a toast, e.g. "Goblin 3 takes 9 damage (0/10 HP)".
signal applied(mode: StringName, summary: String)
signal message(text: String, kind: StringName)

const MODES: Array[StringName] = [&"damage", &"heal", &"set", &"temp"]
const MODE_LABELS := {&"damage": "🗡 Damage", &"heal": "💚 Heal", &"set": "🎯 Set HP", &"temp": "🛡 Temp HP"}
const MODE_TITLES := {&"damage": "Damage", &"heal": "Heal", &"set": "Set HP", &"temp": "Temporary HP"}
const QUICK_AMOUNTS := [1, 5, 10, 20]
## V1's input limit; also caps dice totals.
const MAX_AMOUNT := 9999

var encounter: EncounterState = null
var creature_ids: Array[String] = []
var hp_mode: StringName = &"damage"

var targets_label: Label
var amount_edit: LineEdit
var roll_button: Button
var crit_check: CheckBox
var roll_label: Label
var error_label: Label
var preview: RichTextLabel
var mode_buttons: Dictionary = {}

var _rolled: DiceRoller.RollResult = null
var _rolled_for: String = ""


func _init() -> void:
	name = "HpDialog"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	ok_button_text = "Apply"
	min_size = Vector2i(440, 0)
	_build()
	confirmed.connect(_on_confirmed)
	visibility_changed.connect(func() -> void:
		if visible:
			_focus_amount.call_deferred() # the window is only focusable once shown
		else:
			queue_free())


func _focus_amount() -> void:
	if not is_inside_tree(): # closed again before the deferred call ran
		return
	amount_edit.grab_focus()
	amount_edit.select_all()


## [param p_mode]: &"damage", &"heal", &"set" or &"temp".
func setup(enc: EncounterState, ids: Array, p_mode: StringName) -> void:
	encounter = enc
	creature_ids.clear()
	for id: Variant in ids:
		if enc != null and enc.get_creature(str(id)) != null:
			creature_ids.append(str(id))
	_set_mode(p_mode if p_mode in MODES else &"damage")


func _build() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	targets_label = Label.new()
	targets_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	targets_label.custom_minimum_size = Vector2(400, 0)
	box.add_child(targets_label)
	var modes := HBoxContainer.new()
	modes.add_theme_constant_override("separation", 4)
	box.add_child(modes)
	var group := ButtonGroup.new()
	for m: StringName in MODES:
		var b := Button.new()
		b.text = MODE_LABELS[m]
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(_set_mode.bind(m))
		modes.add_child(b)
		mode_buttons[m] = b
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)
	var lbl := Label.new()
	lbl.text = "Amount"
	row.add_child(lbl)
	amount_edit = LineEdit.new()
	amount_edit.placeholder_text = "e.g. 8 or 2d6+3"
	amount_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	amount_edit.text_changed.connect(_on_amount_changed)
	row.add_child(amount_edit)
	register_text_enter(amount_edit)
	roll_button = Button.new()
	roll_button.text = "🎲 Roll"
	roll_button.tooltip_text = "Roll the dice expression now (logged)"
	roll_button.focus_mode = Control.FOCUS_NONE
	roll_button.pressed.connect(_on_roll_pressed)
	row.add_child(roll_button)
	var quick := HBoxContainer.new()
	quick.add_theme_constant_override("separation", 4)
	box.add_child(quick)
	var q_lbl := Label.new()
	q_lbl.text = "Quick"
	q_lbl.theme_type_variation = &"DimLabel"
	quick.add_child(q_lbl)
	for n: int in QUICK_AMOUNTS:
		var b := Button.new()
		b.text = str(n)
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(44, 0)
		b.pressed.connect(func() -> void:
			amount_edit.text = str(n)
			_on_amount_changed(amount_edit.text))
		quick.add_child(b)
	crit_check = CheckBox.new()
	crit_check.text = "Critical hit (a creature at 0 HP fails two death saves)"
	crit_check.custom_minimum_size = Vector2(400, 0)
	crit_check.focus_mode = Control.FOCUS_NONE
	crit_check.toggled.connect(func(_on: bool) -> void: _refresh())
	box.add_child(crit_check)
	roll_label = Label.new()
	roll_label.theme_type_variation = &"DimLabel"
	roll_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	roll_label.custom_minimum_size = Vector2(400, 0) # autowrap labels need a width, or the dialog grows to the screen
	box.add_child(roll_label)
	error_label = Label.new()
	error_label.add_theme_color_override("font_color", ThemeBuilder.DANGER)
	error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_label.custom_minimum_size = Vector2(400, 0)
	box.add_child(error_label)
	preview = RichTextLabel.new()
	preview.theme_type_variation = &"LogText"
	preview.bbcode_enabled = true
	preview.fit_content = true
	preview.scroll_active = false
	preview.focus_mode = Control.FOCUS_NONE
	preview.custom_minimum_size = Vector2(400, 40)
	box.add_child(preview)


func _set_mode(m: StringName) -> void:
	hp_mode = m
	(mode_buttons[m] as Button).set_pressed_no_signal(true)
	title = "%s — %s" % [MODE_TITLES[m], _targets_short()]
	crit_check.visible = m == &"damage"
	var single := encounter.get_creature(creature_ids[0]) if creature_ids.size() == 1 and encounter != null else null
	match m:
		&"set":
			amount_edit.placeholder_text = "new HP"
			if single != null:
				amount_edit.text = str(single.hp)
		&"temp":
			amount_edit.placeholder_text = "temporary HP"
			if single != null:
				amount_edit.text = str(single.hp_temp)
		_:
			amount_edit.placeholder_text = "e.g. 8 or 2d6+3"
			if amount_edit.text.is_valid_int() and single != null and (amount_edit.text == str(single.hp) or amount_edit.text == str(single.hp_temp)):
				amount_edit.text = ""
	_update_targets()
	_on_amount_changed(amount_edit.text)
	if amount_edit.is_inside_tree():
		_focus_amount()


func _targets_short() -> String:
	if encounter == null or creature_ids.is_empty():
		return "no creature"
	if creature_ids.size() == 1:
		var c := encounter.get_creature(creature_ids[0])
		return c.name if c != null else "no creature"
	return "%d creatures" % creature_ids.size()


func _update_targets() -> void:
	var parts := PackedStringArray()
	for id in creature_ids:
		var c := encounter.get_creature(id)
		if c != null:
			parts.append("%s (%d/%d HP%s)" % [c.name, c.hp, c.hp_max, " +%d temp" % c.hp_temp if c.hp_temp > 0 else ""])
	targets_label.text = ", ".join(parts) if not parts.is_empty() else "No creature selected."


func _on_amount_changed(_text: String) -> void:
	if amount_edit.text.strip_edges() != _rolled_for:
		_rolled = null
	_refresh()


## The amount as typed: {ok, value (int or -1), expr, error, dice: bool}.
func parse_amount() -> Dictionary:
	var text := amount_edit.text.strip_edges()
	if text == "":
		return {"ok": false, "value": -1, "expr": "", "error": "Enter a number or a dice expression (e.g. 8d6).", "dice": false}
	if text.is_valid_int():
		var v := text.to_int()
		if v < 0:
			return {"ok": false, "value": -1, "expr": "", "error": "The amount cannot be negative.", "dice": false}
		if v > MAX_AMOUNT or text.length() > 9:
			return {"ok": false, "value": -1, "expr": "", "error": "The amount cannot exceed %d." % MAX_AMOUNT, "dice": false}
		return {"ok": true, "value": v, "expr": "", "error": "", "dice": false}
	var p := DiceRoller.parse(text)
	if not p["ok"]:
		return {"ok": false, "value": -1, "expr": text, "error": "Not a number or dice expression: %s" % p["error"], "dice": true}
	if _rolled != null and _rolled_for == text:
		return {"ok": true, "value": clampi(_rolled.total, 0, MAX_AMOUNT), "expr": text, "error": "", "dice": true}
	return {"ok": true, "value": -1, "expr": text, "error": "", "dice": true}


func _on_roll_pressed() -> void:
	var text := amount_edit.text.strip_edges()
	var p := parse_amount()
	if not p["ok"]:
		_refresh()
		return
	if not p["dice"]:
		return
	_rolled = encounter.roll_dice(text, "DM") if encounter != null else DiceRoller.roll(text)
	_rolled_for = text
	_refresh()


func _refresh() -> void:
	var p := parse_amount()
	error_label.text = p["error"]
	error_label.visible = p["error"] != ""
	roll_button.disabled = not p["dice"] or not p["ok"]
	if p["dice"] and _rolled != null:
		roll_label.text = "%s = %d   %s%s" % [_rolled.expression, _rolled.total, _rolled.details,
			"  CRIT!" if _rolled.is_crit else ("  FUMBLE" if _rolled.is_fumble else "")]
	elif p["dice"] and p["ok"]:
		var b := DiceRoller.bounds(p["expr"])
		roll_label.text = "%s: %d–%d — rolled when applied (or press Roll)" % [p["expr"], b.x, b.y]
	else:
		roll_label.text = ""
	roll_label.visible = roll_label.text != ""
	var can_apply: bool = p["ok"] and not creature_ids.is_empty() and (p["value"] != 0 or hp_mode in [&"set", &"temp"])
	get_ok_button().disabled = not can_apply
	_update_preview(p)


func _update_preview(p: Dictionary) -> void:
	preview.clear()
	if encounter == null or creature_ids.is_empty():
		return
	var amount: int = p["value"]
	for id in creature_ids:
		var c := encounter.get_creature(id)
		if c == null:
			continue
		var name_hex := ThemeBuilder.PC_COLOR.to_html(false) if c.is_player else ThemeBuilder.NPC_COLOR.to_html(false)
		preview.push_color(Color.html(name_hex))
		preview.add_text(c.name)
		preview.pop()
		preview.add_text(": ")
		if not p["ok"] or amount < 0:
			preview.push_color(ThemeBuilder.TEXT_FAINT)
			preview.add_text("%d/%d HP" % [c.hp, c.hp_max])
			preview.pop()
			preview.newline()
			continue
		var probe := c.duplicate_state()
		var res := {}
		match hp_mode:
			&"damage": res = probe.apply_damage(amount, crit_check.button_pressed)
			&"heal": res = probe.apply_healing(amount)
			&"set": res = probe.set_hp(amount)
			&"temp": probe.set_temp_hp(amount)
		var after_hex := ThemeBuilder.hp_color(probe.hp, probe.hp_max).to_html(false)
		preview.add_text("%d → " % c.hp)
		preview.push_color(Color.html(after_hex))
		preview.add_text("%d/%d HP" % [probe.hp, probe.hp_max])
		preview.pop()
		if probe.hp_temp != c.hp_temp or probe.hp_temp > 0:
			preview.push_color(ThemeBuilder.INFO)
			preview.add_text("  temp %d → %d" % [c.hp_temp, probe.hp_temp])
			preview.pop()
		var notes := PackedStringArray()
		if str(res.get("blocked", "")) == "dead":
			notes.append("dead — cannot be healed")
		if hp_mode == &"set" and c.is_dead() and amount > 0:
			notes.append("stays Dead — remove the condition to revive")
		for cond: Variant in res.get("conditions_added", []):
			notes.append("+%s" % cond)
		for cond: Variant in res.get("conditions_removed", []):
			notes.append("−%s" % cond)
		if int(res.get("death_save_failures", 0)) > 0:
			notes.append("+%d death save failure%s" % [int(res["death_save_failures"]), "" if int(res["death_save_failures"]) == 1 else "s"])
		if bool(res.get("died", false)):
			notes.append("dies")
		if int(res.get("concentration_dc", 0)) > 0:
			notes.append("concentration DC %d" % int(res["concentration_dc"]))
		if not notes.is_empty():
			preview.push_color(ThemeBuilder.WARN)
			preview.add_text("   " + ", ".join(notes))
			preview.pop()
		preview.newline()


## Applies the amount to every target through the encounter. Returns the toast summary ("" when
## nothing was applied).
func apply() -> String:
	var p := parse_amount()
	if not p["ok"] or encounter == null:
		return ""
	var amount: int = p["value"]
	if amount < 0:
		var expr: String = p["expr"]
		_rolled = encounter.roll_dice(expr, "DM")
		_rolled_for = expr
		if not _rolled.ok():
			return ""
		amount = clampi(_rolled.total, 0, MAX_AMOUNT)
	var lines := PackedStringArray()
	for id in creature_ids:
		var c := encounter.get_creature(id)
		if c == null:
			continue
		match hp_mode:
			&"damage":
				if amount > 0 and not encounter.damage(id, amount, crit_check.button_pressed).is_empty():
					lines.append("%s takes %d damage (%d/%d HP)" % [c.name, amount, c.hp, c.hp_max])
			&"heal":
				if amount > 0:
					var r := encounter.heal(id, amount)
					if str(r.get("blocked", "")) == "dead":
						message.emit("%s is dead and cannot be healed." % c.name, &"warning")
					elif not r.is_empty():
						lines.append("%s healed for %d (%d/%d HP)" % [c.name, amount, c.hp, c.hp_max])
			&"set":
				if not encounter.set_hp(id, amount).is_empty():
					lines.append("%s HP set to %d/%d" % [c.name, c.hp, c.hp_max])
			&"temp":
				if encounter.set_temp_hp(id, amount):
					lines.append("%s temp HP set to %d" % [c.name, c.hp_temp])
	var summary := "; ".join(lines) if lines.size() <= 2 else "%s … (%d creatures)" % [lines[0], lines.size()]
	if summary != "":
		applied.emit(hp_mode, summary)
	return summary


func _on_confirmed() -> void:
	apply()
