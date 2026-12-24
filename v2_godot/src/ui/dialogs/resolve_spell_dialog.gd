class_name ResolveSpellDialog
extends ConfirmationDialog

## Resolving a spell's area (decision D19): one damage or healing roll with the dice of the level it was cast at; each
## creature inside saves — rolled with its known bonus, typed, or ticked by the DM — and takes half on a success where the
## spell says so (none where it negates). Applied through EncounterState.damage / heal (logged), with one summary line;
## an instantaneous spell's area can go afterwards. The damage of each creature goes through its stat block's
## resistances, immunities and vulnerabilities (AttackMath.after_defenses, the spell's damage type), and ask_label says
## which players roll the save ("Ask Ana (Mira) for a Dexterity saving throw, DC 15").

signal resolved(summary: String)
signal message(text: String, kind: StringName)

const WIDTH := 900

var encounter: EncounterState = null
var tracker: SpellTracker = null
var effect: MapEffect = null
var db: RulesDB = null
## The spell's rules record and the effect's spell details.
var spell: Dictionary = {}
var info: Dictionary = {}
var header: Label
var dc_box: HBoxContainer
var dc_spin: SpinBox
var save_label: Label
var rolls_box: VBoxContainer
var expr_edit: LineEdit
var total_spin: SpinBox
var roll_label: Label
## One per creature: {id, name, check: CheckBox, bonus: LineEdit, roll: SpinBox, roll_button: Button, saved: CheckButton,
## result: Label}.
var rows: Array[Dictionary] = []
var condition_option: OptionButton
var remove_check: CheckBox
## What to tell the players to roll (real dice), "" hides it.
var ask_label: Label

var _roll_checks: Array[CheckBox] = []
var _list: VBoxContainer
var _scroll: ScrollContainer
var _known_bonus: Dictionary = {} # creature id -> int (typed this session)


func _init() -> void:
	name = "ResolveSpellDialog"
	theme = ThemeBuilder.create_theme()
	title = "⚡ Resolve"
	ok_button_text = "Apply"
	exclusive = true
	_build()
	confirmed.connect(func() -> void: apply())
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


func _ready() -> void:
	var view := get_tree().root.get_visible_rect().size
	min_size = Vector2i(mini(WIDTH, int(view.x) - 40), 0)
	# Tall enough for the creatures inside on a 720-line window; more rows scroll.
	_scroll.custom_minimum_size.y = clampf(rows.size() * 44.0 + 8.0, 96.0, maxf(96.0, view.y - 420.0))


## The spell of [param e] on [param enc]: its details, or an SRD spell of the same name in [param ruleset]. False when the
## effect is no spell.
func open_for(enc: EncounterState, e: MapEffect, p_tracker: SpellTracker, ruleset: String,
		known_bonus: Dictionary = {}) -> bool:
	encounter = enc
	effect = e
	tracker = p_tracker
	_known_bonus = known_bonus
	info = e.spell()
	db = RulesDB.load_ruleset(str(info.get("ruleset", ruleset)))
	spell = db.spell(str(info.get("id", ""))) if info.has("id") else spell_by_name(db, e.name)
	if spell.is_empty():
		return false
	var base := int(spell.get("level", 0))
	var lvl := maxi(base, Coerce.to_int(info.get("level"), base))
	title = "⚡ Resolve %s" % spell.get("name", e.name)
	var by := str(info.get("caster_name", ""))
	header.text = "%s · %s%s" % [spell.get("name", e.name), "cantrip" if lvl == 0 else "cast at %s level" % SpellMath.ordinal(lvl),
		" by %s" % by if by != "" else ""]
	var save := _save()
	dc_spin.value = Coerce.to_int(info.get("dc"), 13)
	dc_box.visible = not save.is_empty()
	save_label.text = "" if save.is_empty() else "%s save · %s" % [SaveRolls.ability_name(str(save.get("ability", ""))),
		"half damage on a success" if str(save.get("success", "")) == "half" else "no effect on a success"]
	_fill_rolls(lvl)
	for c in enc.creatures_in_effect(e.id):
		_add_row(c)
	if rows.is_empty():
		_list.add_child(SheetUI.dim("No creature stands in the area."))
	remove_check.button_pressed = SpellMath.duration_rounds(spell) == 0
	_refresh()
	return true


## The SRD spell named like a catalog effect ("Fireball"), else {}.
static func spell_by_name(p_db: RulesDB, effect_name: String) -> Dictionary:
	return p_db.spell(CharacterRecord.slug(effect_name.get_slice(" (", 0)))


func is_heal() -> bool:
	for i in _chosen_rolls():
		if str((spell["rolls"] as Array)[i].get("kind", "")) == "heal":
			return true
	return false


## Rolls the chosen dice once (logged at the table).
func roll_damage() -> int:
	var expr := expr_edit.text.strip_edges()
	if not DiceRoller.is_valid(expr):
		message.emit("Not a dice expression: %s" % expr, &"warning")
		return -1
	var who := str(info.get("caster_name", ""))
	var r := encounter.roll_dice(expr, "%s (%s)" % [spell.get("name", ""), who] if who != "" else str(spell.get("name", "")))
	total_spin.value = r.total
	roll_label.text = r.breakdown
	_refresh()
	return r.total


## Rolls the save of row [param i] when its bonus is known (or typed).
func roll_save(i: int) -> int:
	var row := rows[i]
	var b: Variant = _bonus_of(row)
	if b == null:
		return -1
	var expr := SaveRolls.expr(int(b), bool(row.get("disadvantage", false)))
	var c := encounter.get_creature(str(row["id"]))
	var ability := str(_save().get("ability", "DEX"))
	if (bool(row.get("magic_resistance", false)) or Buffs.save_advantage(c, ability)) and not bool(row.get("disadvantage", false)):
		expr = expr.replace("1d20", "2d20kh1")
	expr += Buffs.save_dice(c, ability)
	var r := encounter.roll_dice(expr, str(row["name"]))
	(row["roll"] as SpinBox).value = r.total
	(row["saved"] as CheckButton).button_pressed = r.total >= int(dc_spin.value)
	_refresh()
	return r.total


## Every save whose bonus is known.
func roll_all_saves() -> void:
	for i in rows.size():
		if (rows[i]["check"] as CheckBox).button_pressed and _bonus_of(rows[i]) != null:
			roll_save(i)


func apply() -> int:
	var total := int(total_spin.value)
	var heal := is_heal()
	var save := _save()
	var out: Array = []
	var parts := PackedStringArray()
	var cond := str(condition_option.get_item_metadata(condition_option.selected)) if condition_option.selected > 0 else ""
	for row in rows:
		if not (row["check"] as CheckBox).button_pressed:
			continue
		var saved: Variant = null
		if not save.is_empty() and not heal:
			saved = (row["saved"] as CheckButton).button_pressed
		var amount := total if heal else SpellMath.damage_after_save(total, saved == true, str(save.get("success", "none")))
		if not heal:
			amount = int(defended(row, amount)["total"])
			var fort := AttackMath.fortitude(encounter.get_creature(str(row["id"])), amount, Array(damage_types()), false,
				db.id if db != null else RulesDB.DEFAULT_RULESET)
			if bool(fort["applies"]):
				parts.append("%s: %s" % [row["name"], fort["text"]])
			amount = int(fort["amount"])
		out.append({"id": row["id"], "amount": amount, "heal": heal, "condition": cond if saved == false else ""})
		var roll := int((row["roll"] as SpinBox).value)
		var how := ""
		if saved != null:
			how = ("saved" if saved else "failed") + (" %d" % roll if roll > 0 else "")
		parts.append("%s %s(%d)" % [row["name"], how + " " if how != "" else "", amount])
	var types := PackedStringArray()
	for i in _chosen_rolls():
		for t: Variant in ((spell["rolls"] as Array)[i].get("types", [])):
			types.append(str(t))
	var lvl := Coerce.to_int(info.get("level"), int(spell.get("level", 0)))
	var summary := "%s (%s): %d %s%s — %s" % [spell.get("name", ""), "cantrip" if lvl == 0 else SpellMath.ordinal(lvl) + " level", total,
		"healing" if heal else " ".join(types) + (" damage" if not types.is_empty() else "damage"),
		", %s DC %d" % [save.get("ability", ""), int(dc_spin.value)] if not save.is_empty() and not heal else "",
		", ".join(parts) if not parts.is_empty() else "no creature"]
	var n := tracker.apply_resolve(effect.id, out, summary, remove_check.button_pressed) if tracker != null else 0
	resolved.emit(summary)
	return n


## Bonuses typed this session for creatures without a known one (the HUD keeps them for the next resolve).
func typed_bonuses() -> Dictionary:
	var out := _known_bonus.duplicate()
	for row in rows:
		var t := (row["bonus"] as LineEdit).text.strip_edges()
		if t.is_valid_int() and not bool(row.get("known", false)):
			out[row["id"]] = t.to_int()
	return out


func _build() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	header = Label.new()
	header.add_theme_font_size_override("font_size", 17)
	header.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	box.add_child(header)
	var save_row := SheetUI.hbox(box, 8)
	save_label = SheetUI.dim("")
	save_row.add_child(save_label)
	dc_box = SheetUI.hbox(save_row, 4)
	dc_box.add_child(SheetUI.dim("DC"))
	dc_spin = SheetUI.spin(1, 30, 64, "The caster's spell save DC")
	dc_spin.value_changed.connect(func(_v: float) -> void: _refresh())
	dc_box.add_child(dc_spin)
	rolls_box = SheetUI.vbox(box, 2)
	var dmg := SheetUI.hbox(box, 8)
	expr_edit = LineEdit.new()
	expr_edit.custom_minimum_size = Vector2(160, 0)
	expr_edit.tooltip_text = "The dice rolled once for every creature (change them for a special case)"
	dmg.add_child(expr_edit)
	var roll_btn := Button.new()
	roll_btn.text = "🎲 Roll"
	roll_btn.focus_mode = Control.FOCUS_NONE
	roll_btn.pressed.connect(func() -> void: roll_damage())
	dmg.add_child(roll_btn)
	dmg.add_child(SheetUI.dim("="))
	total_spin = SheetUI.spin(0, 9999, 80, "The total (rolled here, or typed from real dice)")
	total_spin.value_changed.connect(func(_v: float) -> void: _refresh())
	dmg.add_child(total_spin)
	roll_label = SheetUI.dim("")
	dmg.add_child(roll_label)
	ask_label = SheetUI.dim("", 860)
	ask_label.add_theme_color_override("font_color", ThemeBuilder.GOLD)
	ask_label.visible = false
	box.add_child(ask_label)
	var head := SheetUI.hbox(box, 8)
	SheetUI.header(head, "Creatures in the area")
	var all_btn := Button.new()
	all_btn.text = "🎲 Roll all known saves"
	all_btn.focus_mode = Control.FOCUS_NONE
	all_btn.pressed.connect(roll_all_saves)
	head.add_child(all_btn)
	var cols := SheetUI.hbox(box, 8)
	for spec: Array in [["Creature", 254], ["Save bonus", 56], ["", 28], ["Save roll", 64], ["", 90], ["Result", 120]]:
		var l := SheetUI.caption(str(spec[0]))
		l.custom_minimum_size = Vector2(float(spec[1]), 0)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if spec[0] == "Creature" else HORIZONTAL_ALIGNMENT_CENTER
		cols.add_child(l)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.custom_minimum_size = Vector2(760, 96)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 4)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_list)
	var tail := SheetUI.hbox(box, 8)
	tail.add_child(SheetUI.dim("On a failed save add"))
	condition_option = OptionButton.new()
	condition_option.add_item("— nothing —")
	for c in ConditionCatalog.names():
		if not c in ["Dead", "Stable", "Concentrating", "Exhaustion"]:
			condition_option.add_item(c)
			condition_option.set_item_metadata(condition_option.item_count - 1, c)
	tail.add_child(condition_option)
	remove_check = CheckBox.new()
	remove_check.text = "Remove the area afterwards"
	remove_check.focus_mode = Control.FOCUS_NONE
	tail.add_child(remove_check)


func _fill_rolls(lvl: int) -> void:
	SheetUI.clear(rolls_box)
	_roll_checks.clear()
	var rolls: Array = spell.get("rolls", []) if typeof(spell.get("rolls")) == TYPE_ARRAY else []
	var chosen := SpellMath.default_rolls(spell)
	for i in rolls.size():
		var roll: Dictionary = rolls[i]
		if not str(roll.get("kind", "")) in ["damage", "heal"]:
			if str(roll.get("kind", "")) == "pool":
				rolls_box.add_child(SheetUI.dim("%s — no damage: roll it with the dice and apply it by hand" %
					SpellMath.roll_label(roll, _dice(roll, lvl))))
			continue
		var cb := CheckBox.new()
		cb.focus_mode = Control.FOCUS_NONE
		cb.text = SpellMath.roll_label(roll, _dice(roll, lvl))
		cb.set_meta("index", i)
		cb.button_pressed = i in chosen
		cb.toggled.connect(func(_on: bool) -> void: _refresh_expr(lvl))
		rolls_box.add_child(cb)
		_roll_checks.append(cb)
	if _roll_checks.is_empty():
		rolls_box.add_child(SheetUI.dim("No damage or healing in the rules data: type the total, or apply only the saves."))
	_refresh_expr(lvl)


func _dice(roll: Dictionary, lvl: int) -> String:
	return SpellMath.dice_at(roll, int(spell.get("level", 0)), lvl, Coerce.to_int(info.get("char_level"), 1),
		db.rule("cantrip_scaling_levels", [5, 11, 17]), Coerce.to_int(info.get("mod"), 0))


func _chosen_rolls() -> Array[int]:
	var out: Array[int] = []
	for cb in _roll_checks:
		if cb.button_pressed:
			out.append(int(cb.get_meta("index")))
	return out


func _refresh_expr(lvl: int) -> void:
	var parts := PackedStringArray()
	for i in _chosen_rolls():
		parts.append(_dice((spell["rolls"] as Array)[i], lvl))
	expr_edit.text = "+".join(parts) if not parts.is_empty() else ""
	var b := DiceRoller.bounds(expr_edit.text) if expr_edit.text != "" else Vector2i.ZERO
	total_spin.value = roundi((b.x + b.y) / 2.0)
	roll_label.text = "average %d (%d–%d)" % [roundi((b.x + b.y) / 2.0), b.x, b.y] if expr_edit.text != "" else ""
	_refresh()


func _save() -> Dictionary:
	return spell.get("save", {}) if typeof(spell.get("save")) == TYPE_DICTIONARY else {}


func _add_row(c: CreatureState) -> void:
	var save := _save()
	var ability := str(save.get("ability", "DEX"))
	var cid := tracker.sync.character_of(c.id) if tracker != null and tracker.sync != null else ""
	var rec := tracker.sync.live_record(cid) if cid != "" else {}
	var known: Variant = SaveRolls.bonus(c, ability, rec)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"RowPanel"
	_list.add_child(panel)
	var line := SheetUI.hbox(panel, 8)
	var check := CheckBox.new()
	check.text = "%s (%d/%d HP)" % [c.name, c.hp, c.hp_max]
	check.button_pressed = not c.is_dead() and not spared(c)
	check.focus_mode = Control.FOCUS_NONE
	check.custom_minimum_size = Vector2(230, 0)
	check.add_theme_color_override("font_color", ThemeBuilder.PC_COLOR if _party_side(c) else ThemeBuilder.NPC_COLOR)
	check.toggled.connect(func(_on: bool) -> void: _refresh())
	var traits := AttackMath.trait_names(c, db.id if db != null else RulesDB.DEFAULT_RULESET)
	if not traits.is_empty():
		check.tooltip_text = "Traits: " + ", ".join(traits)
	if "Magic Resistance" in traits:
		check.text += " · Magic Resistance"
	if Buffs.names(c) != "":
		check.text += " · " + Buffs.names(c)
		check.tooltip_text = (check.tooltip_text + "\n" if check.tooltip_text != "" else "") + "Buffs: " + Buffs.text(c)
	line.add_child(check)
	var bonus := LineEdit.new()
	bonus.custom_minimum_size = Vector2(56, 0)
	bonus.placeholder_text = "?"
	var source := " (from its stat block)" if rec.is_empty() and MonsterFields.save_bonus(c, ability) != null \
		else " (from the character)"
	bonus.tooltip_text = "%s save bonus%s" % [ability, source if known != null else
		": unknown — type it to roll, or tick the result"]
	if known != null:
		bonus.text = SheetUI.signed(int(known))
		bonus.editable = false
	elif _known_bonus.has(c.id):
		bonus.text = SheetUI.signed(int(_known_bonus[c.id]))
	line.add_child(bonus)
	var roll_button := Button.new()
	roll_button.text = "🎲"
	roll_button.focus_mode = Control.FOCUS_NONE
	roll_button.tooltip_text = "Roll the save"
	line.add_child(roll_button)
	var roll := SheetUI.spin(0, 99, 64, "The save's total (rolled here or typed)")
	line.add_child(roll)
	var saved := CheckButton.new()
	saved.text = "Saved"
	saved.focus_mode = Control.FOCUS_NONE
	saved.toggled.connect(func(_on: bool) -> void: _refresh())
	line.add_child(saved)
	var result := Label.new()
	result.custom_minimum_size = Vector2(120, 0)
	result.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	line.add_child(result)
	var i := rows.size()
	rows.append({"id": c.id, "name": c.name, "check": check, "bonus": bonus, "roll": roll, "roll_button": roll_button,
		"saved": saved, "result": result, "known": known != null, "disadvantage": SaveRolls.has_disadvantage(rec),
		"magic_resistance": AttackMath.has_trait(c, "Magic Resistance", db.id if db != null else RulesDB.DEFAULT_RULESET),
		"pc": c.is_player, "who": ("%s (%s)" % [Coerce.to_str(rec.get("player"), "").strip_edges(), c.name])
			if Coerce.to_str(rec.get("player"), "").strip_edges() != "" else c.name})
	roll_button.pressed.connect(func() -> void: roll_save(i))
	roll.value_changed.connect(func(v: float) -> void:
		if v > 0:
			saved.set_pressed_no_signal(int(v) >= int(dc_spin.value))
		_refresh())
	bonus.text_changed.connect(func(_t: String) -> void: _refresh())
	var no_save := save.is_empty()
	for w: Control in [bonus, roll_button, roll, saved]:
		w.visible = not no_save


## True when the caster may leave [param c] out of a damaging spell ("designate creatures to be unaffected", "each creature
## of your choice"): the caster's side starts unticked (the party's — player characters and allies — when nobody cast it).
func spared(c: CreatureState) -> bool:
	if is_heal() or not _rx_choice().search(str(spell.get("text", ""))):
		return false
	var caster := encounter.get_creature(str(info.get("caster", ""))) if str(info.get("caster", "")) != "" else null
	return _party_side(c) == (_party_side(caster) if caster != null else true)


static func _party_side(c: CreatureState) -> bool:
	return c.is_player or c.is_ally()


static func _rx_choice() -> RegEx:
	return RegEx.create_from_string("(?i)designate[^.]*unaffected|creatures? of your choice")


## The spell's damage types (of the rolls chosen).
func damage_types() -> PackedStringArray:
	var out := PackedStringArray()
	for i in _chosen_rolls():
		for t: Variant in ((spell["rolls"] as Array)[i].get("types", [])):
			if not str(t).to_lower() in out:
				out.append(str(t).to_lower())
	return out


## [param amount] of the spell's damage after row [param row]'s creature's defenses: {total, notes}; one damage type
## takes it all, several share it evenly.
func defended(row: Dictionary, amount: int) -> Dictionary:
	var c := encounter.get_creature(str(row["id"])) if encounter != null else null
	var types := damage_types()
	if c == null or amount <= 0:
		return {"total": amount, "notes": []}
	var parts: Array = []
	if types.is_empty():
		parts.append({"type": "", "total": amount})
	for i in types.size():
		parts.append({"type": types[i], "total": amount / types.size() + (amount % types.size() if i == 0 else 0)})
	return AttackMath.after_defenses(c, parts, db.id if db != null else RulesDB.DEFAULT_RULESET)


## What the DM tells the table: the player characters ticked in the area roll the save with real dice.
func ask_text() -> String:
	var save := _save()
	if save.is_empty() or is_heal():
		return ""
	var who := PackedStringArray()
	for row in rows:
		if bool(row.get("pc", false)) and (row["check"] as CheckBox).button_pressed:
			who.append(str(row["who"]))
	if who.is_empty():
		return ""
	return "🎲 Ask %s for a %s saving throw, DC %d, and type each total in its row." % [
		" and ".join(who) if who.size() < 3 else ", ".join(who), SaveRolls.ability_name(str(save.get("ability", ""))), int(dc_spin.value)]


func _update_ask() -> void:
	if ask_label != null:
		ask_label.text = ask_text()
		ask_label.visible = ask_label.text != ""


func _bonus_of(row: Dictionary) -> Variant:
	var t := (row["bonus"] as LineEdit).text.strip_edges().replace("+", "")
	if t.is_valid_int():
		return t.to_int()
	return null


func _refresh() -> void:
	var total := int(total_spin.value)
	var heal := is_heal()
	var save := _save()
	for row in rows:
		var on := (row["check"] as CheckBox).button_pressed
		(row["roll_button"] as Button).disabled = not on or _bonus_of(row) == null
		if heal:
			(row["result"] as Label).text = "+%d HP" % total if on else "—"
			(row["result"] as Label).add_theme_color_override("font_color", ThemeBuilder.OK)
			continue
		var amount := SpellMath.damage_after_save(total, (row["saved"] as CheckButton).button_pressed and not save.is_empty(),
			str(save.get("success", "none")))
		var after := defended(row, amount)
		amount = int(after["total"])
		(row["result"] as Label).text = ("%d damage%s" % [amount, " (%s)" % ", ".join(after["notes"]) if not (after["notes"] as Array).is_empty() else ""]) if on else "—"
		(row["result"] as Label).add_theme_color_override("font_color", ThemeBuilder.DANGER if amount > 0 and on else ThemeBuilder.TEXT_DIM)
	_update_ask()
	get_ok_button().text = "Heal" if heal else ("Apply damage" if total > 0 or not _chosen_rolls().is_empty() else "Apply")
