class_name RestDialog
extends ConfirmationDialog

## The party's Short or Long Rest, per edition: who rests, the Hit Point Dice each one spends (rolled here — logged at
## the table — or typed in from physical dice), the slot recovery features a Short Rest allows (Arcane Recovery, …) and
## what comes back. Time passes on the table: spells that run out end, and the rest ends Concentration where it should.
## Applied through CharacterSync, one log line each.

signal rested(lines: PackedStringArray)
signal message(text: String, kind: StringName)

const SHORT := &"short"
const LONG := &"long"
## Recovery features the Short Rest dialog offers (Magical Cunning works without a rest; pact slots come back anyway).
const RECOVERY_KINDS: PackedStringArray = ["slots", "sorcery_points"]

var rest_kind: StringName = SHORT
var sync: CharacterSync = null
## Spells at the table (null away from it): what runs out during the rest ends there.
var tracker: SpellTracker = null
## One per character: {character_id, name, check: CheckBox, info: Label, force: bool, prepare: Button,
## dice: {die: {spin: SpinBox, edit: LineEdit, values: Array[int], size: int}},
## recover: {resource id: {kind, budget, spins: {slot level: SpinBox} | spin: SpinBox}}}.
var rows: Array[Dictionary] = []
var intro: Label

var _list: VBoxContainer
var _scroll: ScrollContainer


func _init() -> void:
	name = "RestDialog"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	min_size = Vector2i(720, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	intro = SheetUI.dim("", 680)
	box.add_child(intro)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.custom_minimum_size = Vector2(690, 160)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 6)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_list)
	confirmed.connect(func() -> void: apply())
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


## The party's rows as tall as the window allows; more rows scroll.
func _ready() -> void:
	var view := get_tree().root.get_visible_rect().size
	var want := 8.0
	for row in rows:
		want += (row["panel"] as Control).get_combined_minimum_size().y + 6.0
	_scroll.custom_minimum_size.y = clampf(want, 160.0, maxf(160.0, view.y - 72.0 - 190.0))


## [param kind] SHORT or LONG for the characters [param ids] (live through [param p_sync] when on the open table);
## [param chosen] (empty = all) are ticked; [param p_tracker]: the table's spells.
func setup(kind: StringName, p_sync: CharacterSync, ids: PackedStringArray,
		chosen: PackedStringArray = PackedStringArray(), p_tracker: SpellTracker = null) -> void:
	rest_kind = LONG if kind == LONG else SHORT
	sync = p_sync if p_sync != null else CharacterSync.new()
	tracker = p_tracker
	title = "🛏 Long Rest" if rest_kind == LONG else "🏕 Short Rest"
	ok_button_text = "Rest"
	if rest_kind == SHORT:
		intro.text = "1 hour. Each character may spend Hit Point Dice: each heals its roll + CON modifier (2024: at " \
			+ "least 1, and a Short Rest needs 1 HP). Roll here (logged) or type the values of physical dice. Short-rest " \
			+ "features and Warlock pact slots come back; spell slots and Hit Point Dice do not. Spells with an hour or " \
			+ "less left end."
	else:
		intro.text = "8 hours. HP to full, temporary HP gone, spell and pact slots and limited-use features back, " \
			+ "Exhaustion −1, Hit Point Dice back (2024: all; 2014: half the total). Concentration ends. A character at " \
			+ "0 HP gains nothing."
	for id in ids:
		var rec := sync.live_record(id)
		if not rec.is_empty():
			_add_row(id, rec, chosen.is_empty() or id in chosen)
	if rows.is_empty():
		_list.add_child(SheetUI.dim("No character to rest."))
	_refresh_ok()


func _add_row(id: String, rec: Dictionary, ticked: bool) -> void:
	var model := CharacterModel.new(rec)
	var who := Coerce.to_str(rec.get("name"), id)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"InsetPanel"
	_list.add_child(panel)
	var box := SheetUI.vbox(panel, 4)
	var head := SheetUI.hbox(box, 8)
	var check := CheckBox.new()
	check.text = who
	check.focus_mode = Control.FOCUS_NONE
	head.add_child(check)
	var pic := TextureRect.new()
	pic.custom_minimum_size = Vector2(28, 28)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pic.texture = SheetUI.portrait_of(rec)
	head.add_child(pic)
	var st := SheetUI.dict(rec.get("state"))
	var hp := Coerce.to_int(st.get("hp"), model.effective_hp_max())
	var facts := SheetUI.dim("%s · %d/%d HP%s" % [CharacterRecord.classes_label(model), hp, model.effective_hp_max(),
		" · Exhaustion %d" % model.exhaustion() if model.exhaustion() > 0 else ""])
	facts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(facts)
	var row := {"character_id": id, "name": who, "check": check, "force": false, "dice": {}, "recover": {}, "panel": panel}
	var dead := PartyRest.is_dead(rec)
	# A Long Rest needs 1 HP (and a 2024 Short Rest): those rows start unticked; ticking one is the DM's override (D6).
	row["force"] = not dead and (hp <= 0 if rest_kind == LONG else PartyRest.short_rest_blocked(rec))
	check.button_pressed = ticked and not dead and not bool(row["force"])
	check.disabled = dead
	if bool(row["force"]):
		check.tooltip_text = "At 0 HP a %s Rest gives nothing; tick it to rest anyway (as if at 1 HP)" % (
			"Long" if rest_kind == LONG else "Short")
	if rest_kind == SHORT and not dead:
		var left := model.hit_dice_remaining()
		var dice: Array = left.keys()
		dice.sort_custom(func(a: String, b: String) -> bool: return a.trim_prefix("d").to_int() > b.trim_prefix("d").to_int())
		for die: String in dice:
			if int(left[die]) <= 0:
				continue
			row["dice"][die] = _dice_line(box, row, die, int(left[die]), model)
		if (row["dice"] as Dictionary).is_empty():
			box.add_child(SheetUI.dim("No Hit Point Dice left."))
		for opt in RestRules.recovery_options(model):
			if str(opt["kind"]) in RECOVERY_KINDS:
				_recovery_line(box, row, opt, rec)
	if rest_kind == LONG and not dead and SpellLists.prepares_after_long_rest(model):
		var prep := Button.new()
		prep.text = "📖 Prepared spells…"
		prep.theme_type_variation = &"FlatButton"
		prep.focus_mode = Control.FOCUS_NONE
		prep.tooltip_text = "After the rest: change the prepared spells (the Spells editor)"
		prep.pressed.connect(func() -> void: open_spells(row))
		head.add_child(prep)
		row["prepare"] = prep
	row["info"] = SheetUI.dim("", 640)
	box.add_child(row["info"])
	check.toggled.connect(func(_on: bool) -> void:
		_update_row(row)
		_refresh_ok())
	rows.append(row)
	_update_row(row)


func _dice_line(parent: Control, row: Dictionary, die: String, left: int, model: CharacterModel) -> Dictionary:
	var line := SheetUI.hbox(parent, 6)
	line.add_child(SheetUI.value_label(die, 14))
	line.add_child(SheetUI.dim("%d left · spend" % left))
	var spin := SheetUI.spin(0, left, 60, "Hit Point Dice to spend")
	line.add_child(spin)
	line.add_child(SheetUI.dim("rolls"))
	var edit := LineEdit.new()
	edit.placeholder_text = "e.g. 5, 3"
	edit.tooltip_text = "Physical dice: type the values; or press 🎲 to roll them here (logged at the table)"
	edit.custom_minimum_size = Vector2(110, 0)
	line.add_child(edit)
	var btn := Button.new()
	btn.text = "🎲 Roll"
	btn.focus_mode = Control.FOCUS_NONE
	line.add_child(btn)
	line.add_child(SheetUI.dim("+%d CON each" % model.ability_mod("CON") if model.ability_mod("CON") >= 0 else
		"%d CON each" % model.ability_mod("CON")))
	var entry := {"spin": spin, "edit": edit, "values": [] as Array[int], "size": die.trim_prefix("d").to_int()}
	spin.value_changed.connect(func(_v: float) -> void:
		(entry["values"] as Array[int]).clear()
		edit.text = ""
		_update_row(row))
	edit.text_changed.connect(func(t: String) -> void:
		var vals := PartyRest.parse_rolls(t, int(entry["size"]))
		entry["values"] = vals
		if not vals.is_empty():
			spin.set_value_no_signal(mini(vals.size(), left))
		_update_row(row))
	btn.pressed.connect(func() -> void:
		if int(spin.value) <= 0:
			spin.value = 1
		roll_dice(row, die)
		_update_row(row))
	return entry


## Arcane Recovery / Natural Recovery: spent slots of levels up to 5 within the budget; Sorcerous Restoration: points.
func _recovery_line(parent: Control, row: Dictionary, opt: Dictionary, rec: Dictionary) -> void:
	var line := SheetUI.hbox(parent, 6)
	var label := SheetUI.dim("")
	line.add_child(label)
	var entry := {"kind": str(opt["kind"]), "budget": int(opt["budget"]), "spins": {}}
	var st := SheetUI.dict(rec.get("state"))
	if entry["kind"] == "slots":
		label.text = "🔮 %s (slot levels up to %d, none above %s):" % [opt["name"], int(opt["budget"]),
			SpellMath.ordinal(int(opt["max_slot_level"]))]
		var used := CharacterEdits.nine(st.get("slots_used"))
		for lvl in range(1, int(opt["max_slot_level"]) + 1):
			if int(used[lvl - 1]) <= 0 or lvl > int(opt["budget"]):
				continue
			line.add_child(SheetUI.dim(SpellMath.ordinal(lvl)))
			var spin := SheetUI.spin(0, mini(int(used[lvl - 1]), floori(float(opt["budget"]) / lvl)), 56,
				"%s-level slots to recover" % SpellMath.ordinal(lvl))
			spin.value_changed.connect(func(_v: float) -> void: _update_row(row))
			line.add_child(spin)
			entry["spins"][lvl] = spin
		if (entry["spins"] as Dictionary).is_empty():
			line.add_child(SheetUI.dim("no spent slot to recover"))
	else:
		var spent := Coerce.to_int(SheetUI.dict(st.get("resources_used")).get("sorcery-points"), 0)
		label.text = "🔮 %s: Sorcery Points back (up to %d)" % [opt["name"], int(opt["budget"])]
		var spin := SheetUI.spin(0, mini(spent, int(opt["budget"])), 56, "Sorcery Points to regain")
		spin.value_changed.connect(func(_v: float) -> void: _update_row(row))
		line.add_child(spin)
		entry["spin"] = spin
	row["recover"][str(opt["id"])] = entry


## The recovery features [param row] uses: [{id, pick}] (PartyRest.short_rest).
func recover_of(row: Dictionary) -> Array:
	var out: Array = []
	for rid: String in row["recover"]:
		var entry: Dictionary = row["recover"][rid]
		if entry["kind"] == "slots":
			var levels: Array = []
			for lvl: int in entry["spins"]:
				for _i in int((entry["spins"][lvl] as SpinBox).value):
					levels.append(lvl)
			if not levels.is_empty():
				out.append({"id": rid, "pick": levels})
		elif entry.has("spin") and int((entry["spin"] as SpinBox).value) > 0:
			out.append({"id": rid, "pick": int((entry["spin"] as SpinBox).value)})
	return out


## Rolls the dice [param die] of [param row] (logged at the table) and shows the values.
func roll_dice(row: Dictionary, die: String) -> void:
	var entry: Dictionary = row["dice"][die]
	var count := int((entry["spin"] as SpinBox).value)
	var vals := PartyRest.roll_hit_dice(die, count, _roller("%s (Hit Point Dice)" % row["name"]))
	entry["values"] = vals
	(entry["edit"] as LineEdit).text = ", ".join(PackedStringArray(vals.map(func(v: int) -> String: return str(v))))


## The Spells editor for [param row]'s character, prepared spells first (it is written at once, before the rest).
func open_spells(row: Dictionary) -> SpellsEditorDialog:
	var d := SpellsEditorDialog.new()
	if not d.open_for(str(row["character_id"]), sync, "prepared"):
		d.queue_free()
		message.emit("Cannot edit the spells: %s" % d.last_error, &"error")
		return null
	d.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	d.saved.connect(func(text: String) -> void: message.emit(text, &"success"))
	add_child(d)
	d.popup_centered()
	return d


func _roller(who: String) -> Callable:
	if sync != null and sync.encounter != null:
		var enc := sync.encounter
		return func(expr: String) -> DiceRoller.RollResult: return enc.roll_dice(expr, who)
	return Callable()


## The dice [param row] spends: [{die, roll}]. Dice not rolled yet are rolled now when [param roll_missing], else
## left out.
func spend_of(row: Dictionary, roll_missing: bool) -> Array:
	var out: Array = []
	for die: String in row["dice"]:
		var entry: Dictionary = row["dice"][die]
		var count := int((entry["spin"] as SpinBox).value)
		if count <= 0:
			continue
		if (entry["values"] as Array).size() != count:
			if not roll_missing:
				continue
			roll_dice(row, die)
		for v: int in entry["values"]:
			out.append({"die": die, "roll": v})
	return out


## Dice chosen but not rolled (or typed) yet.
func _pending_dice(row: Dictionary) -> int:
	var n := 0
	for die: String in row["dice"]:
		var entry: Dictionary = row["dice"][die]
		if (entry["values"] as Array).size() != int((entry["spin"] as SpinBox).value):
			n += int((entry["spin"] as SpinBox).value)
	return n


func _update_row(row: Dictionary) -> void:
	var info: Label = row["info"]
	var rec := sync.live_record(str(row["character_id"]))
	if rec.is_empty():
		info.text = ""
		return
	var kind := "Long" if rest_kind == LONG else "Short"
	if not (row["check"] as CheckBox).button_pressed:
		info.text = "Does not rest." if not PartyRest.is_dead(rec) else "Dead: no rest."
		info.add_theme_color_override("font_color", ThemeBuilder.TEXT_FAINT)
		if bool(row["force"]):
			info.text = "At 0 HP a %s Rest gives nothing — tick to rest anyway (as if at 1 HP)." % kind
			info.add_theme_color_override("font_color", ThemeBuilder.WARN)
		return
	info.add_theme_color_override("font_color", ThemeBuilder.TEXT_DIM)
	var lead := "Rests anyway (0 HP): " if bool(row["force"]) else ""
	if rest_kind == LONG:
		var r := PartyRest.long_rest(rec, null, bool(row["force"]))
		info.text = lead + str(r["text"]).trim_prefix(str(row["name"]) + ": ")
		return
	var spend := spend_of(row, false)
	var res := PartyRest.short_rest(rec, spend, null, bool(row["force"]), recover_of(row))
	var parts := str(res["text"]).split("; ")
	var waiting := _pending_dice(row)
	if waiting > 0 and spend.is_empty():
		parts[0] = "%s spends %d Hit Point %s (rolled when you rest)" % [row["name"], waiting, "Die" if waiting == 1 else "Dice"]
	elif waiting > 0:
		parts.insert(1, "%d more rolled when you rest" % waiting)
	info.text = lead + "; ".join(parts)
	var warn := _recovery_warnings(row, rec)
	if warn != "":
		info.text += "\n⚠ " + warn
		info.add_theme_color_override("font_color", ThemeBuilder.WARN)


## What the chosen recoveries break (over the budget): those are left out.
func _recovery_warnings(row: Dictionary, rec: Dictionary) -> String:
	var out := PackedStringArray()
	var model := CharacterModel.new(rec)
	for rc: Dictionary in recover_of(row):
		var r := RestRules.recover(model, str(rc["id"]), rc["pick"])
		if not r["ok"]:
			out.append("%s: %s" % [model.resource(str(rc["id"])).get("name", rc["id"]), ", ".join(r["warnings"])])
	return "; ".join(out)


func _refresh_ok() -> void:
	get_ok_button().disabled = not rows.any(func(r: Dictionary) -> bool:
		return (r["check"] as CheckBox).button_pressed and not (r["check"] as CheckBox).disabled)


## Rests every ticked character; returns the log lines.
func apply() -> PackedStringArray:
	var lines := PackedStringArray()
	var resting := PackedStringArray()
	for row in rows:
		var check: CheckBox = row["check"]
		if check.button_pressed and not check.disabled:
			resting.append(str(row["character_id"]))
	if tracker != null and tracker.encounter != null and not resting.is_empty():
		tracker.pass_time(PartyRest.LONG_ROUNDS if rest_kind == LONG else PartyRest.SHORT_ROUNDS, resting, rest_kind == LONG)
	for row in rows:
		var id := str(row["character_id"])
		if not id in resting:
			continue
		var rec := sync.live_record(id)
		if rec.is_empty():
			continue
		var force := bool(row["force"])
		var text := ""
		var err := OK
		if rest_kind == SHORT:
			var spend := spend_of(row, true)
			var back := recover_of(row)
			text = "Short Rest — " + str(PartyRest.short_rest(rec, spend, null, force, back)["text"])
			err = sync.edit(id, func(r: Dictionary) -> Dictionary: return PartyRest.short_rest(r, spend, null, force, back)["record"],
				text, "healing")
		else:
			text = "Long Rest — " + str(PartyRest.long_rest(rec, null, force)["text"])
			err = sync.edit(id, func(r: Dictionary) -> Dictionary: return PartyRest.long_rest(r, null, force)["record"], text,
				"healing")
		if err == OK:
			lines.append(text)
		else:
			message.emit("%s did not rest: %s" % [row["name"], sync.last_error], &"error")
	rested.emit(lines)
	return lines
