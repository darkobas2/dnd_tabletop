class_name AttackDialog
extends ConfirmationDialog

## One creature attacks: an attack of its stat block or character (or a typed one), a target sorted by distance with
## reach and range shown, Advantage / Disadvantage preset from conditions and range (the reasons listed), cover, the
## Multiattack count; the d20s against AC and the damage (critical dice, the target's resistances) are rolled here and
## applied through EncounterState.damage with one log line. A save action (a breath weapon, Sacred Flame) rolls each
## chosen creature's save instead, half or nothing on a success. Apply rolls first when nothing was rolled yet.
## Real dice: ask_label says who rolls what ("Ask Ana (Mira) to roll d20+5 to hit ..."); the d20s they rolled
## (d20_edit) and their damage dice total (raw_spin, before the target's defenses) replace the rolls here, and each
## save row takes a typed total.

## [param attacker] attacked with [param option] (a weapon not in hand is drawn).
signal attacked(attacker: CreatureState, option: Dictionary)
signal resolved(summary: String)
signal message(text: String, kind: StringName)

const WIDTH := 760
const MODES := ["", "adv", "dis"]
const COVERS := ["", "half", "three-quarters"]

var encounter: EncounterState = null
var attacker: CreatureState = null
var ruleset := RulesDB.DEFAULT_RULESET
var rng: RandomNumberGenerator = null
## func(c: CreatureState) -> Dictionary: the character record of a creature ({} when it is none).
var record_of: Callable
var options: Array[Dictionary] = []

var header: Label
var attack_option: OptionButton
var summary_label: Label
var custom_box: HBoxContainer
var custom_bonus: SpinBox
var custom_dice: LineEdit
var custom_type: LineEdit
var target_box: HBoxContainer
var target_option: OptionButton
var save_box: VBoxContainer
var save_rows_box: VBoxContainer
var dc_spin: SpinBox
var mode_option: OptionButton
var cover_option: OptionButton
var count_spin: SpinBox
var reasons_label: Label
var results_label: Label
var total_spin: SpinBox
var defense_label: Label
## What to tell the players to roll (real dice), "" hides it.
var ask_label: Label
## The natural d20s rolled at the table, one per attack ("17, 4"); empty = rolled here.
var d20_edit: LineEdit
## The players' damage dice total before resistances (0 = rolled here).
var raw_spin: SpinBox

## Attack rolls: [{roll, dmg, after}]; save actions: creature id -> {save, amount}.
var results: Array[Dictionary] = []
var save_results: Dictionary = {}
var save_damage: Dictionary = {}
var _targets: Array[CreatureState] = []
var _save_rows: Array[Dictionary] = []   # {id, check: CheckBox, result: Label, typed: SpinBox}
var _situation: Dictionary = {}
var _rolled := false


func _init() -> void:
	name = "AttackDialog"
	theme = ThemeBuilder.create_theme()
	title = "⚔ Attack"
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


## [param target_id] preselects the target. False when [param who] is not on [param enc].
func open_for(enc: EncounterState, who: CreatureState, target_id: String = "", p_ruleset: String = "",
		p_record_of: Callable = Callable()) -> bool:
	if enc == null or who == null:
		return false
	encounter = enc
	attacker = who
	record_of = p_record_of
	if p_ruleset != "":
		ruleset = p_ruleset
	options = attacks_of(who, _record(who), ruleset)
	title = "⚔ %s attacks" % who.name
	attack_option.clear()
	for o in options:
		attack_option.add_item("%s  (%s)" % [o["name"], AttackMath.summary(o)])
	attack_option.add_item("✏ Other attack (type its bonus and damage)")
	_targets.clear()
	for c in enc.creatures:
		if c != who and not c.is_dead():
			_targets.append(c)
	_targets.sort_custom(func(a: CreatureState, b: CreatureState) -> bool:
		var da := AttackMath.distance_ft(who, a)
		var dbb := AttackMath.distance_ft(who, b)
		if da != dbb:
			return da < dbb
		# foes first at the same distance
		return not AttackMath.same_side(who, a) and AttackMath.same_side(who, b))
	var pick := 0
	for i in _targets.size():
		if _targets[i].id == target_id:
			pick = i
	var first := first_reaching(options, who, enc.get_creature(target_id)) if target_id != "" else 0
	_fill_targets()
	if not _targets.is_empty():
		target_option.select(pick)
	attack_option.select(first if not options.is_empty() else 0)
	_on_attack_changed()
	return true


## A creature's attacks: its character's, else its stat block's.
static func attacks_of(c: CreatureState, rec: Dictionary, p_ruleset: String) -> Array[Dictionary]:
	if not rec.is_empty():
		return AttackMath.character_attacks(CharacterModel.new(rec))
	return AttackMath.monster_attacks(AttackMath.monster_of(c, p_ruleset))


func current() -> Dictionary:
	var i := attack_option.selected
	if i >= 0 and i < options.size():
		return options[i]
	return AttackMath.custom(int(custom_bonus.value), custom_dice.text.strip_edges(), custom_type.text.strip_edges().to_lower())


func target() -> CreatureState:
	var i := target_option.selected
	return _targets[i] if i >= 0 and i < _targets.size() else null


func select_attack(key: String) -> bool:
	for i in options.size():
		if str(options[i]["key"]) == key or str(options[i]["name"]) == key:
			attack_option.select(i)
			_on_attack_changed()
			return true
	return false


func select_target(creature_id: String) -> bool:
	for i in _targets.size():
		if _targets[i].id == creature_id:
			target_option.select(i)
			_on_target_changed()
			return true
	return false


func set_save_targets(ids: Array) -> void:
	for row in _save_rows:
		(row["check"] as CheckBox).button_pressed = row["id"] in ids
	_clear_results()


func mode() -> String:
	return MODES[maxi(0, mode_option.selected)]


## Rolls the attack(s) or the saves; {ok, text}.
func roll() -> Dictionary:
	var o := current()
	if o["source"] == "custom" and not DiceRoller.is_valid(str(o["damage"][0]["dice"])):
		message.emit("Not a dice expression: %s" % o["damage"][0]["dice"], &"warning")
		return {"ok": false, "text": ""}
	return _roll_saves(o) if str(o.get("kind")) == "save" else _roll_attacks(o)


func _roll_attacks(o: Dictionary) -> Dictionary:
	var t := target()
	if t == null:
		return {"ok": false, "text": "No target."}
	results.clear()
	var rec := _record(attacker)
	var penalty := 0
	var crit_min := 20
	if not rec.is_empty():
		var m := CharacterModel.new(rec)
		penalty = int(m.exhaustion_effects().get("d20_penalty", 0))
		crit_min = AttackMath.crit_range(m)
	var cover := int(AttackMath.COVER[COVERS[maxi(0, cover_option.selected)]])
	var lines := PackedStringArray()
	var sum := 0
	var d20s := parse_d20s(d20_edit.text)
	for i in int(count_spin.value):
		var d20: int = d20s[i] if i < d20s.size() else 0
		var r := AttackMath.roll_attack(o, Buffs.ac(t, ruleset), mode(), rng, cover, penalty, d20, bool(_situation.get("auto_crit", false)),
			crit_min, Buffs.attack_dice(attacker))
		var dmg := {}
		var after := {"total": 0, "notes": []}
		if r["hit"]:
			dmg = AttackMath.roll_damage(Buffs.with_damage(o, attacker, t), r["crit"], rng, "advantage" if mode() == "adv" else "")
			after = AttackMath.after_defenses(t, dmg["parts"], ruleset)
			sum += int(after["total"])
		results.append({"roll": r, "dmg": dmg, "after": after})
		var line := "%s%s" % ["%d. " % (i + 1) if int(count_spin.value) > 1 else "", AttackMath.result_text(o, t.name, r, dmg, int(after["total"]) if r["hit"] else -1)]
		line += "   [%s%s]" % [r["breakdown"], " · " + ", ".join(dmg["parts"].map(func(p: Dictionary) -> String: return p["breakdown"])) if r["hit"] else ""]
		if not (after["notes"] as Array).is_empty():
			line += "  (%s)" % ", ".join(after["notes"])
		lines.append(line)
	results_label.text = "\n".join(lines)
	total_spin.set_value_no_signal(sum)
	defense_label.text = "damage to %s" % t.name
	_rolled = true
	if raw_spin.value > 0:
		_apply_raw()
	return {"ok": true, "text": results_label.text}


## The natural d20s in [param text] ("17, 4" / "17 4"): numbers 1..20 only.
static func parse_d20s(text: String) -> Array[int]:
	var out: Array[int] = []
	for bit in text.replace(",", " ").split(" ", false):
		if bit.is_valid_int() and int(bit) >= 1 and int(bit) <= 20:
			out.append(int(bit))
	return out


## The players' damage total (raw_spin, their dice before defenses) shared out over the hits' damage types by the
## rolled proportions, then the target's resistances: the damage to apply.
func _apply_raw() -> void:
	var t := target()
	if t == null or results.is_empty() or str(current().get("kind")) == "save":
		return
	var raw := int(raw_spin.value)
	var rolled := 0
	for r in results:
		if r["roll"]["hit"]:
			rolled += int(r["dmg"].get("total", 0))
	if raw <= 0 or rolled <= 0:
		return
	var sum := 0
	var notes: Array = []
	for r in results:
		if not r["roll"]["hit"]:
			continue
		var parts: Array = []
		for p: Dictionary in r["dmg"]["parts"]:
			parts.append({"type": p.get("type", ""), "total": roundi(int(p["total"]) * float(raw) / rolled)})
		var after := AttackMath.after_defenses(t, parts, ruleset)
		sum += int(after["total"])
		for n: Variant in after["notes"]:
			if not n in notes:
				notes.append(n)
	total_spin.set_value_no_signal(sum)
	defense_label.text = "their %d → %d to %s%s" % [raw, sum, t.name, " (%s)" % ", ".join(notes) if not notes.is_empty() else ""]


func _roll_saves(o: Dictionary) -> Dictionary:
	save_results.clear()
	var dmg := AttackMath.roll_damage(o, false, rng)
	save_damage = dmg
	var sv: Dictionary = o["save"]
	var dc := int(dc_spin.value)
	var lines := PackedStringArray()
	for row in _save_rows:
		var lab: Label = row["result"]
		if not (row["check"] as CheckBox).button_pressed:
			lab.text = ""
			continue
		var c := encounter.get_creature(str(row["id"]))
		if c == null:
			continue
		var magic := str(o.get("spell", "")) != "" and AttackMath.has_trait(c, "Magic Resistance", ruleset)
		var s := AttackMath.roll_save(c, str(sv["ability"]), dc, _record(c), rng, magic)
		var typed := int((row["typed"] as SpinBox).value)
		if typed > 0 and not bool(s["auto_fail"]):
			s = {"d20": 0, "total": typed, "saved": typed >= dc, "bonus": s["bonus"], "auto_fail": false, "typed": true}
		var full := AttackMath.after_defenses(c, dmg["parts"], ruleset)
		var amount := int(full["total"])
		if bool(s["saved"]):
			amount = floori(amount / 2.0) if bool(sv.get("half", false)) else 0
		save_results[c.id] = {"save": s, "amount": amount}
		var how := "fails (paralyzed or the like)" if bool(s["auto_fail"]) else ("saves" if s["saved"] else "fails") + " %d%s" % [int(s["total"]),
			" (their roll)" if s.get("typed", false) else ("" if s["bonus"] != null else " (d20 only: bonus unknown)")]
		if magic and not s.get("typed", false):
			how += " (Magic Resistance: Advantage)"
		lab.text = "%s → %d" % [how, amount]
		lines.append("%s %s (%d)" % [c.name, how, amount])
	results_label.text = "%s: %d %s" % [o["name"], int(dmg["total"]), ", ".join(dmg["parts"].map(func(p: Dictionary) -> String:
		return "%s %s" % [p["breakdown"], p["type"]]))]
	total_spin.set_value_no_signal(int(dmg["total"]))
	defense_label.text = "rolled once for everyone"
	_rolled = true
	return {"ok": true, "text": "\n".join(lines)}


## Applies the rolls (rolling first when nothing was rolled); the log line, also emitted with resolved.
func apply() -> String:
	var o := current()
	if not _rolled and not bool(roll().get("ok", false)):
		return ""
	var summary := ""
	if str(o.get("kind")) == "save":
		summary = _apply_saves(o)
	else:
		summary = _apply_attacks(o)
	if summary != "":
		resolved.emit(summary)
	return summary


func _apply_attacks(o: Dictionary) -> String:
	var t := target()
	if t == null:
		return ""
	var parts := PackedStringArray()
	var any_crit := false
	for r in results:
		var roll_r: Dictionary = r["roll"]
		any_crit = any_crit or bool(roll_r["crit"])
		parts.append(AttackMath.result_text(o, t.name, roll_r, r["dmg"], int(r["after"]["total"]) if roll_r["hit"] else -1))
	var total := int(total_spin.value)
	var types := []
	for r in results:
		if r["roll"]["hit"]:
			for p: Dictionary in r["dmg"].get("parts", []):
				types.append(str(p.get("type", "")))
	var fort := AttackMath.fortitude(t, total, types, any_crit, ruleset, rng)
	if str(fort["text"]) != "":
		parts.append(str(fort["text"]))
	total = int(fort["amount"])
	var summary := "%s: %s" % [attacker.name, "; ".join(parts)]
	encounter.log_event("attack", summary, {"id": attacker.id, "target": t.id, "attack": o["name"], "damage": total,
		"missile": AttackMath.missile(o), "count": results.size(), "bonus_action": bool(o.get("bonus_action", false))})
	if total > 0:
		encounter.damage(t.id, total, any_crit)
	attacked.emit(attacker, o)
	return summary


func _apply_saves(o: Dictionary) -> String:
	var parts := PackedStringArray()
	var rolled := int(save_damage.get("total", 0))
	var typed := int(total_spin.value)
	for id: String in save_results:
		var c := encounter.get_creature(id)
		if c == null:
			continue
		var s: Dictionary = save_results[id]
		var amount := int(s["amount"])
		if typed != rolled and rolled > 0:
			amount = roundi(amount * float(typed) / rolled) # the DM changed the total
		parts.append("%s %s (%d)" % [c.name, "saves" if s["save"]["saved"] else "fails", amount])
	var summary := "%s: %s DC %d %s save — %s" % [attacker.name, o["name"], int(dc_spin.value), o["save"]["ability"],
		", ".join(parts) if not parts.is_empty() else "no creature"]
	encounter.log_event("attack", summary, {"id": attacker.id, "attack": o["name"], "bonus_action": bool(o.get("bonus_action", false))})
	var types: Array = (save_damage.get("parts", []) as Array).map(func(p: Dictionary) -> String: return str(p.get("type", "")))
	for id: String in save_results:
		var amount := int(save_results[id]["amount"])
		if typed != rolled and rolled > 0:
			amount = roundi(amount * float(typed) / rolled)
		var fort := AttackMath.fortitude(encounter.get_creature(id), amount, types, false, ruleset, rng)
		if bool(fort["applies"]):
			encounter.log_event("dice", "%s: %s" % [encounter.get_creature(id).name, fort["text"]], {"id": id})
		amount = int(fort["amount"])
		if amount > 0:
			encounter.damage(id, amount)
	return summary


func _record(c: CreatureState) -> Dictionary:
	if c == null or not record_of.is_valid():
		return {}
	var r: Variant = record_of.call(c)
	return r if typeof(r) == TYPE_DICTIONARY else {}


func _on_attack_changed() -> void:
	var o := current()
	var is_save := str(o.get("kind")) == "save"
	custom_box.visible = attack_option.selected >= options.size()
	target_box.visible = not is_save
	save_box.visible = is_save
	count_spin.get_parent().visible = not is_save
	mode_option.get_parent().visible = not is_save
	count_spin.set_value_no_signal(maxi(1, int(o.get("count", 1))))
	var bits := PackedStringArray([AttackMath.summary(o)])
	if int(o.get("recharge", 0)) > 0:
		bits.append("recharge %d–6" % int(o["recharge"]) if int(o["recharge"]) < 6 else "recharge 6")
	if str(o.get("mastery", "")) != "":
		bits.append("mastery %s: %s" % [o["mastery"], AttackMath.MASTERY.get(o["mastery"], "")])
	if str(o.get("note", "")) != "":
		bits.append(str(o["note"]))
	summary_label.text = " · ".join(bits)
	if is_save:
		dc_spin.set_value_no_signal(int(o["save"].get("dc", 10)))
		_fill_save_rows(o)
	_fill_targets()
	_on_target_changed()


func _fill_targets() -> void:
	var keep := target_option.selected
	target_option.clear()
	var o := current()
	for c in _targets:
		var d := AttackMath.distance_ft(attacker, c)
		var rr := AttackMath.in_range(o, d)
		var tag := "" if rr["ok"] and not rr["long"] else "  — %s" % rr["why"]
		var shown_ac := Buffs.ac(c, ruleset)
		target_option.add_item("%s · %d ft · AC %d%s%s%s" % [c.name, d, shown_ac, " (%s)" % Buffs.names(c) if shown_ac != c.ac else "",
			"" if c.is_visible else " (hidden)", tag])
	if keep >= 0 and keep < _targets.size():
		target_option.select(keep)


func _fill_save_rows(o: Dictionary) -> void:
	SheetUI.clear(save_rows_box)
	_save_rows.clear()
	var rows := save_rows_box
	var reach := AttackMath.range_feet("%d ft" % int((o.get("area", {}) as Dictionary).get("size_ft", 0)))
	var r: Array = o.get("range", [])
	if not r.is_empty():
		reach = maxi(reach, int(r[r.size() - 1]))
	var pre := target()
	for c in _targets:
		var row := SheetUI.hbox(rows, 8)
		var cb := CheckBox.new()
		var d := AttackMath.distance_ft(attacker, c)
		cb.text = "%s · %d ft" % [c.name, d]
		var traits := AttackMath.trait_names(c, ruleset)
		cb.tooltip_text = ("Traits: " + ", ".join(traits)) if not traits.is_empty() else ""
		cb.custom_minimum_size = Vector2(300, 0)
		cb.focus_mode = Control.FOCUS_NONE
		# foes within the area's size (or the range) start ticked; the DM fixes the shape
		cb.button_pressed = (pre != null and c == pre) or (not AttackMath.same_side(attacker, c) and reach > 0 and d <= reach)
		cb.toggled.connect(func(_on: bool) -> void: _clear_results())
		row.add_child(cb)
		var typed := SheetUI.spin(0, 60, 64, "The save total rolled at the table (0 = roll it here)")
		typed.value_changed.connect(func(_v: float) -> void: _clear_results())
		row.add_child(typed)
		var res := SheetUI.dim("")
		row.add_child(res)
		_save_rows.append({"id": c.id, "check": cb, "result": res, "typed": typed})
		cb.toggled.connect(func(_on: bool) -> void: _update_ask())


func _on_target_changed() -> void:
	var t := target()
	var r := read_target(encounter, attacker, t, current(), _exhaustion())
	_situation = r["situation"]
	var cover: String = r["cover"]
	var notes: PackedStringArray = r["notes"]
	var turns := TurnEconomy.for_encounter(encounter)
	if turns != null:
		for w in turns.attack_warnings(attacker.id, current()):
			notes.append("⚠ " + w)
	if Buffs.text(attacker) != "":
		notes.append("✨ %s: %s" % [attacker.name, Buffs.text(attacker)])
	if t != null and Buffs.text(t) != "":
		notes.append("✨ %s: %s" % [t.name, Buffs.text(t)])
	var traits := AttackMath.trait_names(t, ruleset) if t != null else PackedStringArray()
	if not traits.is_empty():
		notes.append("📜 %s: %s" % [t.name, ", ".join(traits)])
	reasons_label.text = "   ".join(notes)
	mode_option.select(MODES.find(str(_situation.get("mode", ""))))
	cover_option.select(maxi(0, COVERS.find(cover if cover != "total" else "three-quarters")))
	_clear_results()
	_update_ask()


## "Ana (Mira)" for a character with a player, else the character's name.
func who_rolls(c: CreatureState) -> String:
	var player := Coerce.to_str(_record(c).get("player"), "").strip_edges()
	return "%s (%s)" % [player, c.name] if player != "" else c.name


## What the DM tells the table to roll with real dice: the attacking player character's attack and damage, or the
## players' saves against a save action; "" when no player rolls.
func ask_text() -> String:
	var o := current()
	if o.is_empty() or attacker == null:
		return ""
	if str(o.get("kind")) == "save":
		var who := PackedStringArray()
		for row in _save_rows:
			var c := encounter.get_creature(str(row["id"])) if encounter != null else null
			if c != null and c.is_player and (row["check"] as CheckBox).button_pressed:
				who.append(who_rolls(c))
		if who.is_empty():
			return ""
		return "🎲 Ask %s for a %s saving throw, DC %d. Type each total in its row (0 = roll here)." % [
			" and ".join(who) if who.size() < 3 else ", ".join(who), SaveRolls.ABILITY_NAMES.get(str(o["save"].get("ability", "")), str(o["save"].get("ability", ""))), int(dc_spin.value)]
	if not attacker.is_player:
		return ""
	var bonus := int(o.get("bonus", 0)) - int(_exhaustion().get("d20_penalty", 0))
	var how := ""
	match mode():
		"adv": how = " with Advantage (two d20s, keep the higher)"
		"dis": how = " with Disadvantage (two d20s, keep the lower)"
	var dmg := PackedStringArray()
	for p: Dictionary in Buffs.with_damage(o, attacker, target()).get("damage", []):
		if str(p.get("cond", "")) == "":
			dmg.append(("%s %s" % [p.get("dice", ""), p.get("type", "")]).strip_edges())
	var times := int(count_spin.value)
	var buff := Buffs.attack_dice(attacker)
	if buff != "":
		how += " %s (%s)" % [buff, Buffs.names(attacker)]
	return "🎲 Ask %s to roll d20%s to hit%s%s; on a hit %s (a 20 is a critical hit: roll the damage dice twice). Type the d20%s and their damage below." % [
		who_rolls(attacker), "%+d" % bonus if bonus != 0 else "", how, ", %d times" % times if times > 1 else "",
		" + ".join(dmg) if not dmg.is_empty() else "the damage", "s" if times > 1 else ""]


func _update_ask() -> void:
	if ask_label == null:
		return
	ask_label.text = ask_text()
	ask_label.visible = ask_label.text != ""


## What the table knows about [param who] attacking [param t] with [param o]: {situation, cover, in_range, notes}
## (notes: ⚠ range / total cover / blocked, ▲ / ▼ reasons, 🛡 cover).
static func read_target(enc: EncounterState, who: CreatureState, t: CreatureState, o: Dictionary, exh: Dictionary) -> Dictionary:
	var out := {"situation": {}, "cover": "", "in_range": {"ok": true, "long": false, "why": ""}, "notes": PackedStringArray()}
	if t == null or who == null:
		return out
	var is_save := str(o.get("kind")) == "save"
	var sit := AttackMath.situation(who, t, o, AttackMath.foes_of(enc, who) if enc != null else [], exh,
		enc.effects if enc != null else [])
	var cover := AttackMath.cover_between(who, t, enc.walls, enc.creatures) if enc != null and not is_save else ""
	var notes := PackedStringArray()
	if str(sit.get("blocked", "")) != "":
		notes.append("⚠ " + str(sit["blocked"]))
	var rr := AttackMath.in_range(o, AttackMath.distance_ft(who, t))
	out["in_range"] = rr
	if not rr["ok"]:
		notes.append("⚠ " + str(rr["why"]))
	for a: Variant in sit.get("adv", []):
		notes.append("▲ " + str(a))
	for d: Variant in sit.get("dis", []):
		notes.append("▼ " + str(d))
	if bool(sit.get("auto_crit", false)):
		notes.append("✶ a hit is a critical hit")
	if cover == "total":
		notes.append("⚠ total cover: %s cannot be targeted directly" % t.name)
	elif cover != "":
		notes.append("🛡 %s cover" % cover)
	out["situation"] = sit
	out["cover"] = cover
	out["notes"] = notes
	return out


## The attack of [param opts] that reaches [param t] (normal range before long range), else 0.
static func first_reaching(opts: Array[Dictionary], who: CreatureState, t: CreatureState) -> int:
	if t == null:
		return 0
	return maxi(0, AttackMath.best_reaching(opts, AttackMath.distance_ft(who, t)))


func _exhaustion() -> Dictionary:
	var rec := _record(attacker)
	return CharacterModel.new(rec).exhaustion_effects() if not rec.is_empty() else {}


func _clear_results() -> void:
	_rolled = false
	results.clear()
	save_results.clear()
	if results_label != null:
		results_label.text = ""
		total_spin.set_value_no_signal(0)
		defense_label.text = ""
	for row in _save_rows:
		(row["result"] as Label).text = ""


func _build() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	header = Label.new()
	header.visible = false
	box.add_child(header)
	var arow := SheetUI.hbox(box, 8)
	arow.add_child(SheetUI.dim("Attack"))
	attack_option = OptionButton.new()
	attack_option.custom_minimum_size = Vector2(520, 0)
	attack_option.fit_to_longest_item = false
	attack_option.item_selected.connect(func(_i: int) -> void: _on_attack_changed())
	arow.add_child(attack_option)
	summary_label = SheetUI.dim("", 700)
	box.add_child(summary_label)
	custom_box = SheetUI.hbox(box, 6)
	custom_box.add_child(SheetUI.dim("To hit"))
	custom_bonus = SheetUI.spin(-5, 30, 64, "The attack bonus")
	custom_bonus.value = 4
	custom_box.add_child(custom_bonus)
	custom_box.add_child(SheetUI.dim("Damage"))
	custom_dice = LineEdit.new()
	custom_dice.text = "1d6+2"
	custom_dice.custom_minimum_size = Vector2(110, 0)
	custom_box.add_child(custom_dice)
	custom_type = LineEdit.new()
	custom_type.placeholder_text = "slashing"
	custom_type.custom_minimum_size = Vector2(110, 0)
	custom_box.add_child(custom_type)
	custom_box.visible = false
	target_box = SheetUI.hbox(box, 8)
	target_box.add_child(SheetUI.dim("Target"))
	target_option = OptionButton.new()
	target_option.custom_minimum_size = Vector2(520, 0)
	target_option.fit_to_longest_item = false
	target_option.item_selected.connect(func(_i: int) -> void: _on_target_changed())
	target_box.add_child(target_option)
	save_box = SheetUI.vbox(box, 4)
	var dcrow := SheetUI.hbox(save_box, 6)
	dcrow.add_child(SheetUI.dim("Save DC"))
	dc_spin = SheetUI.spin(1, 30, 64, "The save's DC")
	dc_spin.value_changed.connect(func(_v: float) -> void: _clear_results())
	dcrow.add_child(dc_spin)
	dcrow.add_child(SheetUI.dim("Tick the creatures it reaches"))
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(700, 150)
	save_box.add_child(scroll)
	save_rows_box = VBoxContainer.new()
	save_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(save_rows_box)
	save_box.visible = false
	var mrow := SheetUI.hbox(box, 8)
	var mwrap := SheetUI.hbox(mrow, 6)
	mode_option = OptionButton.new()
	for t in ["Normal roll", "Advantage", "Disadvantage"]:
		mode_option.add_item(t)
	mode_option.item_selected.connect(func(_i: int) -> void: _clear_results())
	mwrap.add_child(mode_option)
	cover_option = OptionButton.new()
	for t in ["No cover", "Half cover (+2 AC)", "Three-quarters cover (+5 AC)"]:
		cover_option.add_item(t)
	cover_option.item_selected.connect(func(_i: int) -> void: _clear_results())
	mwrap.add_child(cover_option)
	var cwrap := SheetUI.hbox(mrow, 4)
	cwrap.add_child(SheetUI.dim("Attacks"))
	count_spin = SheetUI.spin(1, 10, 56, "How many times (Multiattack, Extra Attack)")
	count_spin.value_changed.connect(func(_v: float) -> void: _clear_results())
	cwrap.add_child(count_spin)
	reasons_label = SheetUI.dim("", 700)
	box.add_child(reasons_label)
	ask_label = SheetUI.dim("", 720)
	ask_label.add_theme_color_override("font_color", ThemeBuilder.GOLD)
	ask_label.visible = false
	box.add_child(ask_label)
	var drow := SheetUI.hbox(box, 6)
	drow.add_child(SheetUI.dim("Real dice: d20"))
	d20_edit = LineEdit.new()
	d20_edit.placeholder_text = "e.g. 17, 4"
	d20_edit.tooltip_text = "The number on each d20 rolled at the table, one per attack (with Advantage the one kept); the bonus is added here. Empty = roll here."
	d20_edit.custom_minimum_size = Vector2(110, 0)
	d20_edit.text_changed.connect(func(_t: String) -> void: _clear_results())
	drow.add_child(d20_edit)
	drow.add_child(SheetUI.dim("their damage"))
	raw_spin = SheetUI.spin(0, 999, 72, "The damage dice total rolled at the table, before resistances (0 = roll here); the target's resistances and immunities are applied")
	raw_spin.value_changed.connect(func(_v: float) -> void: _apply_raw())
	drow.add_child(raw_spin)
	count_spin.value_changed.connect(func(_v: float) -> void: _update_ask())
	mode_option.item_selected.connect(func(_i: int) -> void: _update_ask())
	dc_spin.value_changed.connect(func(_v: float) -> void: _update_ask())
	var rrow := SheetUI.hbox(box, 8)
	var roll_btn := Button.new()
	roll_btn.text = "🎲 Roll"
	roll_btn.focus_mode = Control.FOCUS_NONE
	roll_btn.pressed.connect(func() -> void: roll())
	rrow.add_child(roll_btn)
	rrow.add_child(SheetUI.dim("Damage"))
	total_spin = SheetUI.spin(0, 9999, 80, "The damage to apply (rolled here, or typed from real dice)")
	rrow.add_child(total_spin)
	defense_label = SheetUI.dim("")
	rrow.add_child(defense_label)
	results_label = SheetUI.dim("", 720)
	results_label.add_theme_color_override("font_color", ThemeBuilder.TEXT)
	box.add_child(results_label)
