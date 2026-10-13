class_name SheetCombatTab
extends ScrollContainer

## The sheet's combat part: max HP, death saves, Hit Point Dice, conditions, Exhaustion per edition, limited-use features
## with their recharge, and the entered armor class, speed and initiative.

const MAX_PIPS := 12
const EXHAUSTION_COLOR := Color("#c0763a")

var sheet: CharacterSheetDialog

var hp_max_spin: SpinBox
var hp_rules_check: CheckBox
var death_row: HBoxContainer
var success_pips: PipRow
var failure_pips: PipRow
var dice_box: VBoxContainer
var cond_grid: GridContainer
## condition name -> CheckBox (every condition but Exhaustion, which has levels)
var cond_checks: Dictionary = {}
var lasting_label: Label
var exhaustion_pips: PipRow
var exhaustion_label: Label
var resources_box: VBoxContainer
var ac_spin: SpinBox
var ac_rules_check: CheckBox
var speed_spin: SpinBox
var speed_rules_check: CheckBox
var init_spin: SpinBox
var attacks_box: VBoxContainer
var weapons_box: VBoxContainer
var add_weapon: OptionButton
var main_hand: OptionButton
var off_hand: OptionButton
var shield_label: Label

var _dice_sig := ""
var _res_sig := ""
var _atk_sig := ""


func _init(p_sheet: CharacterSheetDialog) -> void:
	sheet = p_sheet
	name = "Combat"
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 16)
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(cols)
	var left := SheetUI.vbox(cols, 6)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.custom_minimum_size = Vector2(300, 0)
	var right := SheetUI.vbox(cols, 6)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.custom_minimum_size = Vector2(300, 0)
	_build_hp(left)
	_build_dice(left)
	_build_exhaustion(left)
	_build_entered(left)
	_build_conditions(right)
	_build_resources(right)
	_build_attacks(right)


## Exhaustion's effect per edition: "−4 to D20 Tests, Speed −10 ft" (2024) or the 2014 levels so far.
static func exhaustion_text(m: CharacterModel) -> String:
	var fx := m.exhaustion_effects()
	var lvl := int(fx["level"])
	if lvl <= 0:
		return "none"
	if bool(fx.get("dead", false)):
		return "death"
	if fx.has("d20_penalty"):
		return "−%d to every D20 Test, Speed −%d ft" % [int(fx["d20_penalty"]), int(fx["speed_penalty_ft"])]
	return "; ".join(PackedStringArray(fx.get("effects", [])))


func _build_hp(parent: Control) -> void:
	SheetUI.header(parent, "Hit points")
	var row := SheetUI.hbox(parent, 6)
	row.add_child(SheetUI.dim("Max HP"))
	hp_max_spin = SheetUI.spin(1, 999, 72, "Entered maximum hit points")
	hp_max_spin.value_changed.connect(func(v: float) -> void:
		sheet.queue_commit("hp_max", _override.bind("hp_max", int(v))))
	row.add_child(hp_max_spin)
	hp_rules_check = CheckBox.new()
	hp_rules_check.text = "From the rules"
	hp_rules_check.focus_mode = Control.FOCUS_NONE
	hp_rules_check.toggled.connect(func(on: bool) -> void: _rules_toggled("hp_max", on, sheet.model.hp_max()))
	row.add_child(hp_rules_check)
	death_row = SheetUI.hbox(parent, 6)
	death_row.add_child(SheetUI.dim("Death saves  ✓"))
	success_pips = PipRow.new(3, 0, ThemeBuilder.OK)
	success_pips.tooltip_text = "Successful death saves (3 = stable)"
	success_pips.value_changed.connect(func(n: int) -> void: sheet.set_death_saves(n, failure_pips.filled))
	death_row.add_child(success_pips)
	death_row.add_child(SheetUI.dim("  ✗"))
	failure_pips = PipRow.new(3, 0, ThemeBuilder.DANGER)
	failure_pips.tooltip_text = "Failed death saves (3 = dead)"
	failure_pips.value_changed.connect(func(n: int) -> void: sheet.set_death_saves(success_pips.filled, n))
	death_row.add_child(failure_pips)


func _build_dice(parent: Control) -> void:
	var head := SheetUI.header(parent, "Hit Point Dice")
	head.tooltip_text = "Spent on a Short Rest to heal; a Long Rest gives them back (2024: all, 2014: half)"
	dice_box = SheetUI.vbox(parent, 4)


func _build_exhaustion(parent: Control) -> void:
	SheetUI.header(parent, "Exhaustion")
	var row := SheetUI.hbox(parent, 8)
	exhaustion_pips = PipRow.new(CharacterEdits.MAX_EXHAUSTION, 0, EXHAUSTION_COLOR)
	exhaustion_pips.tooltip_text = "Exhaustion level (a Long Rest removes one)"
	exhaustion_pips.value_changed.connect(func(n: int) -> void:
		sheet.commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_exhaustion(r, n),
			"%s: Exhaustion %d" % [sheet.char_name(), n], "condition"))
	row.add_child(exhaustion_pips)
	exhaustion_label = SheetUI.dim("", 260)
	exhaustion_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(exhaustion_label)


func _build_entered(parent: Control) -> void:
	var head := SheetUI.header(parent, "Armor class, speed, initiative")
	head.tooltip_text = "Armor is not modelled: enter the AC the character's armor and shield give"
	var ac := SheetUI.hbox(parent, 6)
	ac.add_child(SheetUI.dim("AC"))
	ac_spin = SheetUI.spin(0, 30, 64, "Entered armor class")
	ac_spin.value_changed.connect(func(v: float) -> void: sheet.queue_commit("ac", _override.bind("ac", int(v))))
	ac.add_child(ac_spin)
	ac_rules_check = CheckBox.new()
	ac_rules_check.focus_mode = Control.FOCUS_NONE
	ac_rules_check.toggled.connect(func(on: bool) -> void: _rules_toggled("ac", on, sheet.model.armor_class()))
	ac.add_child(ac_rules_check)
	var sp := SheetUI.hbox(parent, 6)
	sp.add_child(SheetUI.dim("Speed"))
	speed_spin = SheetUI.spin(0, 200, 64, "Entered walking speed in feet")
	speed_spin.suffix = "ft"
	speed_spin.value_changed.connect(func(v: float) -> void: sheet.queue_commit("speed", _override.bind("speed", int(v))))
	sp.add_child(speed_spin)
	speed_rules_check = CheckBox.new()
	speed_rules_check.focus_mode = Control.FOCUS_NONE
	speed_rules_check.toggled.connect(func(on: bool) -> void: _rules_toggled("speed", on, sheet.model.speed()))
	sp.add_child(speed_rules_check)
	var ini := SheetUI.hbox(parent, 6)
	ini.add_child(SheetUI.dim("Initiative bonus"))
	init_spin = SheetUI.spin(-10, 20, 64, "Added to the initiative modifier (a magic item, a feature the rules do not cover)")
	init_spin.value_changed.connect(func(v: float) -> void:
		sheet.queue_commit("initiative_bonus", _override.bind("initiative_bonus", int(v))))
	ini.add_child(init_spin)


func _build_conditions(parent: Control) -> void:
	SheetUI.header(parent, "Conditions")
	cond_grid = GridContainer.new()
	cond_grid.columns = 3
	cond_grid.add_theme_constant_override("h_separation", 4)
	cond_grid.add_theme_constant_override("v_separation", 0)
	parent.add_child(cond_grid)
	for info in ConditionCatalog.all():
		var cond: String = info["name"]
		if cond == "Exhaustion":
			continue
		var cb := CheckBox.new()
		cb.text = "%s %s" % [info["glyph"], cond]
		cb.tooltip_text = info["description"]
		cb.focus_mode = Control.FOCUS_NONE
		cb.add_theme_font_size_override("font_size", 12)
		cb.add_theme_color_override("font_color", (info["color"] as Color).lightened(0.35))
		cb.add_theme_color_override("font_pressed_color", (info["color"] as Color).lightened(0.45))
		cb.toggled.connect(func(on: bool) -> void: sheet.set_condition(cond, on))
		cond_grid.add_child(cb)
		cond_checks[cond] = cb
	lasting_label = SheetUI.dim("", 280)
	parent.add_child(lasting_label)


func _build_resources(parent: Control) -> void:
	var head := SheetUI.header(parent, "Limited-use features")
	head.tooltip_text = "Uses left; a Short or Long Rest recharges them as their chip says"
	resources_box = SheetUI.vbox(parent, 4)


func _build_attacks(parent: Control) -> void:
	var head := SheetUI.header(parent, "Attacks")
	head.tooltip_text = "What ⚔ Attack and the player's phone offer: weapons, unarmed strike, attack and save cantrips"
	var hands := SheetUI.hbox(parent, 6)
	hands.add_child(SheetUI.dim("In hand"))
	main_hand = OptionButton.new()
	main_hand.custom_minimum_size = Vector2(150, 0)
	main_hand.tooltip_text = "Main hand: its attacks come first in ⚔ Attack and on the phone"
	main_hand.item_selected.connect(func(i: int) -> void: _set_hand("main", str(main_hand.get_item_metadata(i))))
	hands.add_child(main_hand)
	off_hand = OptionButton.new()
	off_hand.custom_minimum_size = Vector2(150, 0)
	off_hand.tooltip_text = "Off hand: a shield (+2 AC) or a second light weapon (a bonus-action attack)"
	off_hand.item_selected.connect(func(i: int) -> void: _set_hand("off", str(off_hand.get_item_metadata(i))))
	hands.add_child(off_hand)
	shield_label = SheetUI.dim("")
	hands.add_child(shield_label)
	attacks_box = SheetUI.vbox(parent, 2)
	weapons_box = SheetUI.vbox(parent, 4)
	var row := SheetUI.hbox(parent, 6)
	add_weapon = OptionButton.new()
	add_weapon.custom_minimum_size = Vector2(200, 0)
	add_weapon.tooltip_text = "Add an SRD weapon to the character"
	add_weapon.item_selected.connect(func(i: int) -> void:
		if i > 0:
			_add_weapon(str(add_weapon.get_item_metadata(i)))
		add_weapon.select(0))
	row.add_child(add_weapon)


## The weapons as the record will keep them: its list, else the ones found in the equipment text.
func _weapon_list(m: CharacterModel) -> Array:
	var out: Array = []
	for w in AttackMath.weapons_of(m):
		out.append({"id": w["id"], "bonus": int(w.get("bonus", 0))})
	return out


func _set_weapons(list: Array, what: String) -> void:
	sheet.commit(func(r: Dictionary) -> Dictionary:
			var out := r.duplicate(true)
			out["weapons"] = list
			return out,
		"%s: %s" % [sheet.char_name(), what])


## Puts [param key] (a weapon key, "shield" or "") in [param hand]; a two-handed weapon empties the off hand.
func _set_hand(hand: String, key: String) -> void:
	var hold := AttackMath.wielding(sheet.model)
	if str(hold[hand]) == key:
		return
	hold[hand] = key
	if hand == "off" and key != "" and _two_handed(sheet.model, str(hold["main"])):
		hold["main"] = ""
	var what := "%s in the %s hand" % [_hand_name(sheet.model, key), hand] if key != "" else "%s hand empty" % hand
	sheet.commit(func(r: Dictionary) -> Dictionary:
			var out := r.duplicate(true)
			out["wielding"] = hold
			return out,
		"%s: %s" % [sheet.char_name(), what])


static func _two_handed(m: CharacterModel, key: String) -> bool:
	var p := key.split(":")
	return p.size() > 1 and "two-handed" in (m.db.weapon(p[1]).get("properties", []) as Array)


static func _hand_name(m: CharacterModel, key: String) -> String:
	if key == "shield":
		return "Shield"
	if key == "":
		return "—"
	var p := key.split(":")
	var nm := str(m.db.weapon(p[1] if p.size() > 1 else "").get("name", key))
	return nm if p.size() < 3 or int(p[2]) == 0 else "+%s %s" % [p[2], nm]


func _fill_hands(m: CharacterModel) -> void:
	var hold := AttackMath.wielding(m)
	var keys: Array = [""]
	for w in AttackMath.weapons_of(m):
		var k := AttackMath.weapon_key(w)
		if not k in keys:
			keys.append(k)
	for pair: Array in [[main_hand, keys, "main"], [off_hand, keys + ["shield"], "off"]]:
		var ob: OptionButton = pair[0]
		ob.clear()
		for k: String in pair[1]:
			ob.add_item(_hand_name(m, k))
			ob.set_item_metadata(ob.item_count - 1, k)
			if k == str(hold[pair[2]]):
				ob.select(ob.item_count - 1)
		ob.disabled = sheet.read_only
	var sh := m.shield_ac()
	shield_label.text = "" if sh == 0 else ("AC %d with the shield" % m.effective_ac() if sh > 0
		else "AC %d: the shield is put away" % m.effective_ac())


func _add_weapon(wid: String) -> void:
	var list := _weapon_list(sheet.model)
	list.append({"id": wid, "bonus": 0})
	_set_weapons(list, "weapon %s added" % sheet.model.db.weapon(wid).get("name", wid))


func _refresh_attacks(m: CharacterModel) -> void:
	var list := _weapon_list(m)
	var listed := typeof(sheet.record.get("weapons")) == TYPE_ARRAY
	var opts := AttackMath.character_attacks(m)
	var sig := JSON.stringify([list, listed, AttackMath.wielding(m), m.effective_ac(),
		opts.map(func(o: Dictionary) -> String: return AttackMath.summary(o) + str(o["name"]) + str(o.get("note", "")))])
	if sig == _atk_sig:
		return
	_atk_sig = sig
	_fill_hands(m)
	SheetUI.clear(attacks_box)
	for o in opts:
		var hand: String = {"main": "✋ ", "off": "🤚 "}.get(str(o.get("hand", "")), "")
		var l := SheetUI.dim("%s%s — %s%s" % [hand, o["name"], AttackMath.summary(o), " · " + str(o["note"]) if str(o.get("note", "")) != "" else ""], 330)
		if str(o.get("mastery", "")) != "":
			l.tooltip_text = "Mastery %s: %s" % [o["mastery"], AttackMath.MASTERY.get(o["mastery"], "")]
		attacks_box.add_child(l)
	SheetUI.clear(weapons_box)
	if not list.is_empty():
		weapons_box.add_child(SheetUI.caption("Weapons" + ("" if listed else " (found in the equipment text)")))
	for i in list.size():
		var w: Dictionary = list[i]
		var row := SheetUI.hbox(weapons_box, 6)
		var nm := Label.new()
		nm.text = str(m.db.weapon(str(w["id"])).get("name", w["id"]))
		nm.custom_minimum_size = Vector2(150, 0)
		row.add_child(nm)
		row.add_child(SheetUI.dim("magic +"))
		var spin := SheetUI.spin(0, 3, 56, "A +1, +2 or +3 weapon: to hit and damage")
		spin.value = int(w.get("bonus", 0))
		spin.editable = not sheet.read_only
		var idx := i
		spin.value_changed.connect(func(v: float) -> void:
			var l2 := _weapon_list(sheet.model)
			if idx < l2.size():
				l2[idx]["bonus"] = int(v)
				_set_weapons(l2, "%s is +%d" % [nm.text, int(v)]))
		row.add_child(spin)
		var rm := Button.new()
		rm.text = "✕"
		rm.tooltip_text = "Remove this weapon"
		rm.disabled = sheet.read_only
		rm.focus_mode = Control.FOCUS_NONE
		rm.pressed.connect(func() -> void:
			var l3 := _weapon_list(sheet.model)
			if idx < l3.size():
				l3.remove_at(idx)
				_set_weapons(l3, "weapon %s removed" % nm.text))
		row.add_child(rm)
	add_weapon.clear()
	add_weapon.add_item("＋ Add a weapon…")
	for wid in m.db.weapon_ids():
		add_weapon.add_item(str(m.db.weapon(wid)["name"]))
		add_weapon.set_item_metadata(add_weapon.item_count - 1, wid)
	add_weapon.disabled = sheet.read_only


func refresh() -> void:
	var m := sheet.model
	var over := SheetUI.dict(sheet.record.get("overrides"))
	_number(hp_max_spin, hp_rules_check, "hp_max", over.get("hp_max"), m.hp_max(), "From the rules")
	var hp := sheet.live_hp()
	death_row.visible = int(hp["hp"]) <= 0 or int(hp["successes"]) > 0 or int(hp["failures"]) > 0
	success_pips.set_counts(3, int(hp["successes"]))
	failure_pips.set_counts(3, int(hp["failures"]))
	_refresh_dice(m)
	exhaustion_pips.set_counts(CharacterEdits.MAX_EXHAUSTION, m.exhaustion())
	var rule := "2024: each level −2 to D20 Tests and −5 ft Speed; 6 = death" if m.db.edition == "2024" \
		else "2014: six levels, each worse; 6 = death"
	exhaustion_label.text = "Level %d: %s" % [m.exhaustion(), exhaustion_text(m)] if m.exhaustion() > 0 else rule
	_number(ac_spin, ac_rules_check, "ac", over.get("ac"), m.armor_class(), "From the rules (%d)" % _rules_ac(m))
	_number(speed_spin, speed_rules_check, "speed", over.get("speed"), m.speed(), "From the rules")
	if not sheet.has_pending("initiative_bonus"):
		init_spin.set_value_no_signal(Coerce.to_int(over.get("initiative_bonus"), 0))
	_refresh_conditions(hp)
	_refresh_resources(m)
	_refresh_attacks(m)


## An entered number with its "from the rules" box: unchecked = the spin box holds the entered value.
func _number(spin: SpinBox, check: CheckBox, key: String, entered: Variant, derived: int, label: String) -> void:
	var from_rules := Coerce.to_num(entered) == null
	check.set_pressed_no_signal(from_rules)
	check.text = label
	spin.editable = not from_rules and not sheet.read_only
	if not sheet.has_pending(key):
		spin.set_value_no_signal(derived)


## 10 + DEX or the best unarmored defense, without the entered AC.
static func _rules_ac(m: CharacterModel) -> int:
	var best := 0
	for o in m.ac_options():
		best = maxi(best, int(o["value"]))
	return best


## "From the rules" ticked: the entered number goes; unticked: the number shown now becomes the entered one.
func _rules_toggled(key: String, from_rules: bool, current: int) -> void:
	if from_rules:
		_override(key, null)
	else:
		_override(key, current)


func _override(key: String, value: Variant) -> void:
	sheet.commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_override(r, key, value))


func _refresh_dice(m: CharacterModel) -> void:
	var pool := m.hit_dice()
	var left := m.hit_dice_remaining()
	var sig := JSON.stringify(pool)
	if sig != _dice_sig:
		_dice_sig = sig
		SheetUI.clear(dice_box)
		var dice: Array = pool.keys()
		dice.sort_custom(func(a: String, b: String) -> bool: return a.trim_prefix("d").to_int() > b.trim_prefix("d").to_int())
		for die: String in dice:
			var row := SheetUI.hbox(dice_box, 8)
			var l := SheetUI.value_label(die, 15, ThemeBuilder.TEXT)
			l.custom_minimum_size = Vector2(34, 0)
			row.add_child(l)
			var total := int(pool[die])
			if total <= MAX_PIPS:
				var pips := PipRow.new(total, 0)
				pips.name = "Pips"
				pips.tooltip_text = "%s Hit Point Dice left — click to spend or give back" % die
				pips.value_changed.connect(_spend_dice.bind(die, total))
				row.add_child(pips)
			else:
				var spin := SheetUI.spin(0, total, 64, "%s Hit Point Dice left" % die)
				spin.name = "Left"
				spin.value_changed.connect(func(v: float) -> void:
					sheet.queue_commit("dice_" + die, _spend_dice.bind(int(v), die, total)))
				row.add_child(spin)
			var count := SheetUI.dim("")
			count.name = "Count"
			row.add_child(count)
			row.set_meta("die", die)
	for row in dice_box.get_children():
		if row.is_queued_for_deletion() or not row.has_meta("die"):
			continue
		var die: String = row.get_meta("die")
		var total := int(pool.get(die, 0))
		var pips := row.get_node_or_null("Pips") as PipRow
		if pips != null:
			pips.set_counts(total, int(left.get(die, 0)))
		var spin := row.get_node_or_null("Left") as SpinBox
		if spin != null and not sheet.has_pending("dice_" + die):
			spin.set_value_no_signal(int(left.get(die, 0)))
		(row.get_node("Count") as Label).text = "%d of %d left" % [int(left.get(die, 0)), total]
	if pool.is_empty() and dice_box.get_child_count() == 0:
		dice_box.add_child(SheetUI.dim("No class levels yet"))


func _spend_dice(left: int, die: String, total: int) -> void:
	var used := total - left
	sheet.commit(func(r: Dictionary) -> Dictionary:
			return CharacterEdits.with_hit_dice_used(r, die, used, CharacterModel.new(r)),
		"%s: %d of %d Hit Point Dice (%s) left" % [sheet.char_name(), left, total, die])


func _refresh_conditions(hp: Dictionary) -> void:
	var at_table := sheet.is_at_table()
	cond_grid.visible = at_table
	var conds: Array = hp["conditions"]
	for cond: String in cond_checks:
		(cond_checks[cond] as CheckBox).set_pressed_no_signal(cond in conds)
	if at_table:
		var extra := conds.filter(func(c: Variant) -> bool: return not cond_checks.has(str(c)) and str(c) != "Exhaustion")
		lasting_label.text = ("Also: " + ", ".join(PackedStringArray(extra))) if not extra.is_empty() else ""
	else:
		var lasting := "Lasting: %s." % ", ".join(PackedStringArray(conds)) if not conds.is_empty() else "No lasting condition."
		lasting_label.text = lasting + " Other conditions are set at the table (they stay on their map)."
	lasting_label.visible = lasting_label.text != ""


func _refresh_resources(m: CharacterModel) -> void:
	var list := m.resources()
	var sig := JSON.stringify(list.map(func(r: Dictionary) -> Array: return [r["id"], r["max"], r["recharge"]]))
	if sig != _res_sig:
		_res_sig = sig
		SheetUI.clear(resources_box)
		if list.is_empty():
			resources_box.add_child(SheetUI.dim("None at this level"))
		for r in list:
			resources_box.add_child(_resource_row(r, m))
	for row in resources_box.get_children():
		if row.is_queued_for_deletion() or not row.has_meta("resource"):
			continue
		var r := m.resource(str(row.get_meta("resource")))
		if r.is_empty():
			continue
		var mx := int(r["max"])
		var left := maxi(0, mx - int(r["used"]))
		var pips := row.get_node_or_null("Pips") as PipRow
		if pips != null:
			pips.set_counts(mx, left)
		var spin := row.get_node_or_null("Left") as SpinBox
		if spin != null and not sheet.has_pending("res_" + str(r["id"])):
			spin.set_value_no_signal(left)
		var count := row.get_node_or_null("Count") as Label
		if count != null:
			count.text = "%d/%d" % [left, mx] if mx >= 0 else "unlimited"


func _resource_row(r: Dictionary, m: CharacterModel) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.set_meta("resource", str(r["id"]))
	var label := Label.new()
	label.text = str(r["name"])
	label.custom_minimum_size = Vector2(140, 0)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.tooltip_text = _feature_text(m, str(r["id"]))
	row.add_child(label)
	var rid := str(r["id"])
	var mx := int(r["max"])
	if mx >= 0 and mx <= MAX_PIPS:
		var pips := PipRow.new(mx, 0, ThemeBuilder.INFO)
		pips.name = "Pips"
		pips.tooltip_text = "Uses left — click to spend or give back"
		pips.value_changed.connect(func(n: int) -> void: _use_resource(rid, str(r["name"]), mx, mx - n))
		row.add_child(pips)
	elif mx > MAX_PIPS:
		var spin := SheetUI.spin(0, mx, 70, "Uses (points) left")
		spin.name = "Left"
		spin.value_changed.connect(func(v: float) -> void:
			sheet.queue_commit("res_" + rid, _use_resource.bind(rid, str(r["name"]), mx, mx - int(v))))
		row.add_child(spin)
	var count := SheetUI.dim("")
	count.name = "Count"
	count.custom_minimum_size = Vector2(52, 0)
	row.add_child(count)
	var rule := str(r["recharge"])
	var color := ThemeBuilder.INFO if rule != "long" else ThemeBuilder.GOLD
	row.add_child(SheetUI.chip(SheetUI.recharge_text(rule).get_slice(" ·", 0), color, SheetUI.recharge_text(rule)))
	return row


func _use_resource(rid: String, label: String, mx: int, used: int) -> void:
	sheet.commit(func(r: Dictionary) -> Dictionary:
			return CharacterEdits.with_resource_used(r, rid, used, CharacterModel.new(r)),
		"%s: %s %d/%d left" % [sheet.char_name(), label, maxi(0, mx - used), mx])


## The feature text behind a resource ("wizard-arcane-recovery" for "arcane-recovery"), for its tooltip.
static func _feature_text(m: CharacterModel, rid: String) -> String:
	for cid in m.class_ids():
		for fid: String in [cid + "-" + rid, rid]:
			var f := m.db.feature(fid)
			if not f.is_empty():
				var t := str(f.get("text", ""))
				return t.left(500) + ("…" if t.length() > 500 else "")
	return ""

