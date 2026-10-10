class_name ConcentrationPanel
extends PanelContainer

## Constitution saves to keep concentrating after damage, in the HUD's corner (the table stays usable): one row per hit,
## as they come (every hit is its own save). Roll with the creature's known bonus, or tick the result of the player's
## roll; a failure ends the Concentration through SpellTracker (its areas go too). Closing it keeps the open ones.

signal message(text: String, kind: StringName)
signal closed()

const WIDTH := 470.0

var tracker: SpellTracker = null
## One per check: {info, roll_button: Button, total: SpinBox, kept: Button, lost: Button, state: Label, done: bool}.
var rows: Array[Dictionary] = []

var _list: VBoxContainer


func _init() -> void:
	name = "ConcentrationPanel"
	visible = false
	custom_minimum_size = Vector2(WIDTH, 0)
	var sb := ThemeBuilder.box(Color(ThemeBuilder.SURFACE, 0.97), Color("#2980b9"), 8, 12, 10)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 8
	add_theme_stylebox_override("panel", sb)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)
	var head := SheetUI.hbox(box, 6)
	var title := Label.new()
	title.text = "🔮 Concentration check"
	title.theme_type_variation = &"HeaderLabel"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var close := Button.new()
	close.text = "✕"
	close.theme_type_variation = &"FlatButton"
	close.focus_mode = Control.FOCUS_NONE
	close.tooltip_text = "Close; the checks left open keep their Concentration"
	close.pressed.connect(dismiss)
	head.add_child(close)
	box.add_child(SheetUI.dim("Constitution save: DC 10 or half the damage, whichever is higher.", WIDTH - 26.0))
	_list = SheetUI.vbox(box, 6)


func setup(p_tracker: SpellTracker) -> void:
	tracker = p_tracker


func is_open() -> bool:
	return visible


## One more check (SpellTracker.concentration_check's info).
func add_check(info: Dictionary) -> void:
	var row_box := SheetUI.vbox(_list, 2)
	var spell := str(info.get("spell", ""))
	var who := Label.new()
	who.text = "%s took %d damage%s" % [info["name"], int(info["damage"]), " — concentrating on " + spell if spell != "" else ""]
	who.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	who.custom_minimum_size = Vector2(WIDTH - 26.0, 0)
	row_box.add_child(who)
	var line := SheetUI.hbox(row_box, 6)
	var b: Variant = info.get("bonus")
	var dc := Label.new()
	dc.text = "DC %d%s" % [int(info["dc"]), "  CON %s" % SheetUI.signed(int(b)) if b != null else "  CON ?"]
	dc.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	dc.custom_minimum_size = Vector2(108, 0)
	line.add_child(dc)
	var roll_button := Button.new()
	roll_button.text = "🎲 Roll"
	roll_button.focus_mode = Control.FOCUS_NONE
	roll_button.disabled = b == null
	roll_button.tooltip_text = "Roll %s (logged)" % SaveRolls.expr(int(b), bool(info.get("disadvantage", false))) if b != null \
		else "Its Constitution save bonus is unknown: tick the result"
	line.add_child(roll_button)
	var total := SheetUI.spin(0, 99, 58, "The save's total (rolled here, or the player's roll)")
	line.add_child(total)
	var kept := Button.new()
	kept.text = "✓ Kept"
	kept.focus_mode = Control.FOCUS_NONE
	line.add_child(kept)
	var lost := Button.new()
	lost.text = "✗ Lost"
	lost.theme_type_variation = &"DangerButton"
	lost.focus_mode = Control.FOCUS_NONE
	line.add_child(lost)
	var state := Label.new()
	state.custom_minimum_size = Vector2(46, 0)
	line.add_child(state)
	var row := {"info": info, "roll_button": roll_button, "total": total, "kept": kept, "lost": lost, "state": state, "done": false}
	rows.append(row)
	roll_button.pressed.connect(func() -> void: roll(row))
	kept.pressed.connect(func() -> void: decide(row, true))
	lost.pressed.connect(func() -> void: decide(row, false))
	total.value_changed.connect(func(v: float) -> void:
		if v > 0 and not row["done"]:
			var ok := int(v) >= int(info["dc"])
			state.text = "→ kept" if ok else "→ lost"
			state.add_theme_color_override("font_color", ThemeBuilder.OK if ok else ThemeBuilder.DANGER))
	visible = true
	reset_size()


## Rolls the save of [param row] (logged) and decides it.
func roll(row: Dictionary) -> int:
	var info: Dictionary = row["info"]
	var b: Variant = info.get("bonus")
	if b == null or tracker == null or tracker.encounter == null:
		return -1
	var r := tracker.encounter.roll_dice(SaveRolls.expr(int(b), bool(info.get("disadvantage", false))), str(info["name"]))
	(row["total"] as SpinBox).set_value_no_signal(r.total)
	decide(row, r.total >= int(info["dc"]))
	return r.total


## The result of [param row]: kept, or lost (the Concentration ends).
func decide(row: Dictionary, kept: bool) -> void:
	if row["done"] or tracker == null:
		return
	row["done"] = true
	var info: Dictionary = row["info"]
	var total := int((row["total"] as SpinBox).value)
	tracker.resolve_check(str(info["creature_id"]), kept, total if total > 0 else -1, int(info["dc"]))
	for k: String in ["roll_button", "kept", "lost"]:
		(row[k] as Button).disabled = true
	(row["total"] as SpinBox).editable = false
	(row["state"] as Label).text = "kept" if kept else "lost"
	(row["state"] as Label).add_theme_color_override("font_color", ThemeBuilder.OK if kept else ThemeBuilder.DANGER)
	if not kept:
		message.emit("%s loses concentration%s." % [info["name"], " on " + str(info["spell"]) if str(info.get("spell", "")) != ""
			else ""], &"warning")
	if open_count() == 0:
		_clear.call_deferred()


func open_count() -> int:
	return rows.filter(func(r: Dictionary) -> bool: return not r["done"]).size()


## Closes the panel; the checks left open keep their Concentration.
func dismiss() -> void:
	var names := PackedStringArray()
	for r in rows:
		if not r["done"]:
			names.append(str(r["info"]["name"]))
	if not names.is_empty():
		message.emit("Concentration kept for %s." % ", ".join(names), &"info")
	_clear()


func _clear() -> void:
	rows.clear()
	SheetUI.clear(_list)
	visible = false
	closed.emit()
