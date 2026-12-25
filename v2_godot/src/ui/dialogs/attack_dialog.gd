class_name AttackDialog
extends ConfirmationDialog

## One creature attacks, in two steps: 1 To hit (the d20s against AC), then 2 Damage, which shows up once something was
## hit; a save action (a breath weapon, Sacred Flame) rolls the chosen creatures' saves first. Each step has its own
## Roll button and a field for real dice: what the dice show is typed, the bonuses are added here. The button at the
## bottom says what it does ("Deal 4 to Goblin 2") and works once the numbers are there. An attack of its stat block or
## character (or a typed one), a target sorted by distance, Advantage / Disadvantage preset from conditions and range
## (the reasons listed), cover, the Multiattack count.
## open_review(): a phone's attack for the DM to check, change and confirm; nothing is applied here then (reviewed).

## [param attacker] attacked with [param option] (a weapon not in hand is drawn).
signal attacked(attacker: CreatureState, option: Dictionary)
signal resolved(summary: String)
signal message(text: String, kind: StringName)
## The DM confirmed a phone's attack ([param outcome]: PlayerAttacks' keys) or declined it ({}).
signal reviewed(outcome: Dictionary)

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
## What the players' damage dice show, without bonuses (empty = rolled here).
var raw_edit: LineEdit
var hit_title: Label
var hit_rule: Label
var hit_button: Button
var d20_box: HBoxContainer
var damage_step: PanelContainer
var damage_rule: Label
var damage_button: Button
var deal_box: HBoxContainer
var decline_button: Button

## Attack rolls: [{roll, dmg, after}]; save actions: creature id -> {save, amount}.
var results: Array[Dictionary] = []
var save_results: Dictionary = {}
var save_damage: Dictionary = {}
var _targets: Array[CreatureState] = []
var _save_rows: Array[Dictionary] = []   # {id, check: CheckBox, result: Label, typed: SpinBox}
var _situation: Dictionary = {}
var _hit_done := false
var _damage_done := false
## The phone's attack being reviewed ({} = the DM's own attack).
var _phone: Dictionary = {}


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


## A phone's attack [param a] (PlayerAttacks.check): its target, roll and damage filled in for the DM.
func open_review(enc: EncounterState, who: CreatureState, a: Dictionary, p_record_of: Callable = Callable()) -> bool:
	if not open_for(enc, who, str(a.get("target", "")), str(a.get("ruleset", "")), p_record_of):
		return false
	_phone = a
	title = "📱 %s attacks: check and confirm" % who.name
	cancel_button_text = "Later"
	decline_button = add_button("✗ Decline", true, "decline")
	custom_action.connect(func(action: StringName) -> void:
		if action == &"decline":
			hide()
			reviewed.emit({}))
	select_attack(str(a.get("key", "")))
	count_spin.set_value_no_signal(1)
	count_spin.get_parent().visible = false
	if str(a.get("kind")) == "save":
		for row in _save_rows:
			(row["check"] as CheckBox).set_pressed_no_signal(row["id"] == str(a["target"]))
			if row["id"] == str(a["target"]):
				(row["typed"] as SpinBox).set_value_no_signal(maxi(0, int(a.get("total", 0))))
	else:
		mode_option.select(maxi(0, MODES.find(str(a.get("mode", "")))))
		d20_edit.text = str(int(a.get("d20", 0)))
	raw_edit.text = str(int(a["shown"])) if int(a.get("shown", 0)) > 0 else ""
	_clear_results()
	roll_hit()
	_update_ask()
	return true


func is_review() -> bool:
	return not _phone.is_empty()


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


## Both steps at once: {ok, text}.
func roll() -> Dictionary:
	if not roll_hit():
		return {"ok": false, "text": ""}
	if needs_damage():
		roll_damage()
	return {"ok": true, "text": results_label.text}


## Step 1: the d20s against the AC, or the saves; typed ones count unless [param fresh].
func roll_hit(fresh: bool = false) -> bool:
	var o := current()
	if fresh:
		d20_edit.text = ""
		for row in _save_rows:
			(row["typed"] as SpinBox).set_value_no_signal(0)
	_clear_results()
	var ok := _roll_saves(o) if _is_save() else _roll_attacks(o)
	_hit_done = ok
	if ok and needs_damage():
		if not fresh and _phone_damage_fits():
			save_damage = _phone["dmg"]
			for r in results:
				r["dmg"] = _phone["dmg"]
			_show_damage()
		elif shown_dice() > 0:
			roll_damage()
	_refresh()
	return ok


## Step 2: the damage of the hits (or of the save action); typed dice count unless [param fresh].
func roll_damage(fresh: bool = false) -> void:
	var o := current()
	if not _hit_done or not needs_damage():
		return
	if o["source"] == "custom" and not DiceRoller.is_valid(str(o["damage"][0]["dice"])):
		message.emit("Not a dice expression: %s" % o["damage"][0]["dice"], &"warning")
		return
	if fresh:
		raw_edit.text = ""
	var shown := shown_dice()
	if _is_save():
		save_damage = AttackMath.typed_damage(o, false, shown) if shown > 0 else AttackMath.roll_damage(o, false, rng)
	else:
		var with := Buffs.with_damage(o, attacker, target())
		var hits := results.filter(func(r: Dictionary) -> bool: return r["roll"]["hit"])
		var cond := _condition()
		var shares := AttackMath.share(shown, hits.map(func(r: Dictionary) -> float:
			var sum := 0.0
			for p in AttackMath.damage_dice(with, r["roll"]["crit"], cond):
				sum += float(AttackMath.split_dice(str(p["dice"]))["average"])
			return sum))
		for i in hits.size():
			var crit: bool = hits[i]["roll"]["crit"]
			hits[i]["dmg"] = AttackMath.typed_damage(with, crit, shares[i], cond) if shown > 0 \
				else AttackMath.roll_damage(with, crit, rng, cond)
	_show_damage()
	_refresh()


## The sum typed in raw_edit, 0 when there is none.
func shown_dice() -> int:
	var text := raw_edit.text.strip_edges()
	return clampi(int(text), 0, 999) if text.is_valid_int() else 0


func _is_save() -> bool:
	return str(current().get("kind")) == "save"


func _condition() -> String:
	return "advantage" if mode() == "adv" else ""


## Something was hit, or creatures saved against an action that does damage.
func needs_damage() -> bool:
	if _is_save():
		return not (current().get("damage", []) as Array).is_empty() and not save_results.is_empty()
	return results.any(func(r: Dictionary) -> bool: return r["roll"]["hit"])


## Every number of this attack is on the screen.
func is_ready_to_apply() -> bool:
	return _hit_done and (_damage_done or not needs_damage())


## The damage the phone rolled still belongs to this attack (same attack, still the same kind of hit).
func _phone_damage_fits() -> bool:
	if _phone.is_empty() or str(current().get("key", "")) != str(_phone.get("key", "")) \
			or ((_phone.get("dmg", {}) as Dictionary).get("parts", []) as Array).is_empty() or shown_dice() != int(_phone.get("shown", 0)):
		return false
	return _is_save() or bool(results[0]["roll"]["crit"]) == bool(_phone.get("crit", false))


func _roll_attacks(o: Dictionary) -> bool:
	var t := target()
	if t == null:
		return false
	var rec := _record(attacker)
	var penalty := 0
	var crit_min := 20
	if not rec.is_empty():
		var m := CharacterModel.new(rec)
		penalty = int(m.exhaustion_effects().get("d20_penalty", 0))
		crit_min = AttackMath.crit_range(m)
	var cover := int(AttackMath.COVER[COVERS[maxi(0, cover_option.selected)]])
	var lines := PackedStringArray()
	var d20s := parse_d20s(d20_edit.text)
	for i in int(count_spin.value):
		var d20: int = d20s[i] if i < d20s.size() else 0
		var extra := Buffs.attack_dice(attacker)
		if is_review() and extra != "" and d20 == int(_phone.get("d20", 0)):
			extra = "%+d" % int(_phone.get("extra", 0)) # Bless was rolled with the phone's attack
		var x := AttackMath.roll_attack(o, Buffs.ac(t, ruleset), mode(), rng, cover, penalty, d20, bool(_situation.get("auto_crit", false)),
			crit_min, extra)
		results.append({"roll": x, "dmg": {"parts": [], "total": 0}, "after": {"total": 0, "notes": []}})
		lines.append("%s%d vs AC %d: %s   [%s]" % ["%d.  " % (i + 1) if int(count_spin.value) > 1 else "", int(x["total"]), int(x["ac"]),
			"CRITICAL HIT" if x["crit"] else ("HIT" if x["hit"] else ("miss (natural 1)" if x["fumble"] else "miss")), x["breakdown"]])
	results_label.text = "\n".join(lines)
	return true


## The damage on the screen: per hit after the target's defenses, or per creature after its save.
func _show_damage() -> void:
	_damage_done = true
	if _is_save():
		_show_save_damage()
		return
	var t := target()
	var sum := 0
	var lines := PackedStringArray()
	for r in results:
		if not r["roll"]["hit"]:
			continue
		r["after"] = AttackMath.after_defenses(t, r["dmg"]["parts"], ruleset)
		sum += int(r["after"]["total"])
		var line := _damage_text(r["dmg"])
		if int(r["after"]["total"]) != int(r["dmg"]["total"]):
			line += "  →  %d" % int(r["after"]["total"])
		if not (r["after"]["notes"] as Array).is_empty():
			line += "  (%s)" % ", ".join(r["after"]["notes"])
		lines.append(line)
	defense_label.text = "\n".join(lines)
	total_spin.set_value_no_signal(sum)


## "10 bludgeoning  [7+3]".
static func _damage_text(dmg: Dictionary) -> String:
	return " + ".join((dmg["parts"] as Array).map(func(p: Dictionary) -> String:
		return ("%d %s" % [int(p["total"]), p["type"]]).strip_edges() + "  [%s]" % p["breakdown"]))


func _show_save_damage() -> void:
	var sv: Dictionary = current()["save"]
	for row in _save_rows:
		if not save_results.has(row["id"]):
			continue
		var res: Dictionary = save_results[row["id"]]
		var amount := int(AttackMath.after_defenses(encounter.get_creature(str(row["id"])), save_damage["parts"], ruleset)["total"])
		if bool(res["save"]["saved"]):
			amount = floori(amount / 2.0) if bool(sv.get("half", false)) else 0
		res["amount"] = amount
		(row["result"] as Label).text = "%s → %d" % [res["how"], amount]
	defense_label.text = "%s, rolled once for everyone" % _damage_text(save_damage)
	total_spin.set_value_no_signal(int(save_damage["total"]))


## The natural d20s in [param text] ("17, 4" / "17 4"): numbers 1..20 only.
static func parse_d20s(text: String) -> Array[int]:
	var out: Array[int] = []
	for bit in text.replace(",", " ").split(" ", false):
		if bit.is_valid_int() and int(bit) >= 1 and int(bit) <= 20:
			out.append(int(bit))
	return out


func _roll_saves(o: Dictionary) -> bool:
	var sv: Dictionary = o["save"]
	var dc := int(dc_spin.value)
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
		var how := "fails (paralyzed or the like)" if bool(s["auto_fail"]) else ("saves" if s["saved"] else "fails") + " %d%s" % [int(s["total"]),
			(" (rolled)" if is_review() else " (their roll)") if s.get("typed", false) else ("" if s["bonus"] != null else " (d20 only: bonus unknown)")]
		if magic and not s.get("typed", false):
			how += " (Magic Resistance: Advantage)"
		save_results[c.id] = {"save": s, "amount": 0, "how": how}
		lab.text = how
	results_label.text = "" if not save_results.is_empty() else "Tick the creatures it reaches."
	return not save_results.is_empty()


## Applies what is on the screen; the log line, also emitted with resolved. A phone's attack goes back to it (reviewed).
func apply() -> String:
	var o := current()
	if not is_ready_to_apply():
		return ""
	if is_review():
		reviewed.emit(outcome())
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


## The reviewed attack as PlayerAttacks.check() writes one.
func outcome() -> Dictionary:
	var o := current()
	var out := {"key": o["key"], "name": o["name"], "kind": o["kind"], "ruleset": ruleset, "missile": AttackMath.missile(o),
		"bonus_action": bool(o.get("bonus_action", false)), "damage": int(total_spin.value) if _damage_done else 0, "warnings": PackedStringArray()}
	if _is_save():
		var id: String = save_results.keys()[0]
		var s: Dictionary = save_results[id]["save"]
		var c := encounter.get_creature(id)
		if int(total_spin.value) == int(save_damage.get("total", 0)): # else the DM typed what is dealt
			out["damage"] = int(save_results[id]["amount"])
		out.merge({"target": id, "target_name": c.name, "hit": out["damage"] > 0, "crit": false, "total": int(s["total"]),
			"d20": int(s["d20"]), "saved": bool(s["saved"]), "types": PlayerAttacks.types_of(save_damage)})
		out.merge(PlayerAttacks.save_texts(o, c.name, s, int(dc_spin.value), out["damage"], out["types"]))
		return out
	var r: Dictionary = results[0]
	var t := target()
	out.merge({"target": t.id, "target_name": t.name, "hit": r["roll"]["hit"], "crit": r["roll"]["crit"], "total": r["roll"]["total"],
		"d20": r["roll"]["d20"], "mode": mode(), "types": PlayerAttacks.types_of(r["dmg"])})
	out.merge(PlayerAttacks.attack_texts(o, t.name, r["roll"], r["dmg"], out["damage"], r["after"]["notes"], PackedStringArray()))
	return out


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
	var bits := PackedStringArray() # its numbers are in the list and in the steps
	if int(o.get("recharge", 0)) > 0:
		bits.append("recharge %d–6" % int(o["recharge"]) if int(o["recharge"]) < 6 else "recharge 6")
	if str(o.get("mastery", "")) != "":
		bits.append("mastery %s: %s" % [o["mastery"], AttackMath.MASTERY.get(o["mastery"], "")])
	if str(o.get("note", "")) != "":
		bits.append(str(o["note"]))
	summary_label.text = " · ".join(bits)
	summary_label.visible = not bits.is_empty()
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
		cb.toggled.connect(_on_save_ticked.bind(c.id))
		row.add_child(cb)
		var typed := SheetUI.spin(0, 60, 64, "The save total rolled at the table (0 = roll it here)")
		typed.value_changed.connect(func(_v: float) -> void:
			if _hit_done:
				roll_hit()) # the others keep their dice only when typed: a changed total rolls the step again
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
	_judge_again()
	_update_ask()


## "Ana (Mira)" for a character with a player, else the character's name.
func who_rolls(c: CreatureState) -> String:
	var player := Coerce.to_str(_record(c).get("player"), "").strip_edges()
	return "%s (%s)" % [player, c.name] if player != "" else c.name


## What the DM tells the table to roll with real dice: the attacking player character's attack and damage, or the
## players' saves against a save action; "" when no player rolls.
func ask_text() -> String:
	var o := current()
	if is_review():
		return "📱 From %s's phone: %s. Change what is wrong, then confirm; everyone hears the result then." % [who_rolls(attacker),
			"the dice were rolled at the table" if bool(_phone.get("manual", false)) else "the game rolled the dice"]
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
		how += " (the game adds %s, %s)" % [buff.trim_prefix("+"), Buffs.names(attacker)]
	return "🎲 Ask %s to roll d20%s to hit%s%s; on a hit %s (a 20 is a critical hit: roll the damage dice twice). Type what the dice show, without bonuses." % [
		who_rolls(attacker), "%+d" % bonus if bonus != 0 else "", how, ", %d times" % times if times > 1 else "",
		" + ".join(dmg) if not dmg.is_empty() else "the damage"]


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
	_hit_done = false
	_damage_done = false
	results.clear()
	save_results.clear()
	save_damage = {}
	if results_label != null:
		results_label.text = ""
		total_spin.set_value_no_signal(0)
		defense_label.text = ""
	for row in _save_rows:
		(row["result"] as Label).text = ""
	_refresh()


## The attack, target, mode or cover changed: typed d20s count against the new numbers at once, others are rolled anew.
func _judge_again() -> void:
	_clear_results()
	if not _is_save() and parse_d20s(d20_edit.text).size() >= int(count_spin.value):
		roll_hit()


func _on_save_ticked(on: bool, id: String) -> void:
	if on and is_review(): # a phone's attack has one target
		for row in _save_rows:
			if row["id"] != id:
				(row["check"] as CheckBox).set_pressed_no_signal(false)
	_clear_results()


## The steps, what they roll and the button at the bottom follow what is known.
func _refresh() -> void:
	if damage_step == null or attacker == null:
		return
	var o := current()
	var is_save := _is_save()
	var t := target()
	hit_title.text = "1  SAVES" if is_save else "1  TO HIT"
	hit_button.text = "🎲 Roll the saves" if is_save else "🎲 Roll to hit"
	d20_box.visible = not is_save
	if is_save:
		hit_rule.text = "%s save against DC %d, %s on a success" % [SaveRolls.ABILITY_NAMES.get(str(o["save"].get("ability", "")), ""),
			int(dc_spin.value), "half damage" if bool(o["save"].get("half", false)) else "no damage"]
	else:
		var bonus := int(o.get("bonus", 0)) - int(_exhaustion().get("d20_penalty", 0))
		var cover := int(AttackMath.COVER[COVERS[maxi(0, cover_option.selected)]])
		hit_rule.text = "d20 %s %s" % ["%+d" % bonus, "against AC %d" % (Buffs.ac(t, ruleset) + cover) if t != null else ""]
	damage_step.visible = _hit_done and needs_damage()
	if damage_step.visible:
		var crit := not is_save and results.any(func(r: Dictionary) -> bool: return r["roll"]["crit"])
		var with := o if is_save else Buffs.with_damage(o, attacker, t)
		var hits := results.filter(func(r: Dictionary) -> bool: return r["roll"]["hit"]).size()
		damage_rule.text = " + ".join(AttackMath.damage_dice(with, crit, _condition()).map(func(p: Dictionary) -> String:
			return ("%s %s" % [p["dice"], p["type"]]).strip_edges())) + (" (critical hit)" if crit else "") + (", %d hits" % hits if hits > 1 else "")
	deal_box.visible = _damage_done
	defense_label.visible = _damage_done
	var ok := get_ok_button()
	ok.disabled = not is_ready_to_apply()
	ok.text = _ok_text()


func _ok_text() -> String:
	if not _hit_done:
		return "Roll first"
	if needs_damage() and not _damage_done:
		return "Roll the damage"
	if _is_save():
		var n := save_results.size()
		return "Deal it to %d creature%s" % [n, "" if n == 1 else "s"] if needs_damage() else "Done"
	if not needs_damage():
		return "Missed: done"
	return "Deal %d to %s" % [int(total_spin.value), target().name]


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
	custom_bonus.value_changed.connect(func(_v: float) -> void: _judge_again())
	for e: LineEdit in [custom_dice, custom_type]:
		e.text_changed.connect(func(_t: String) -> void: _judge_again())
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
	mode_option.item_selected.connect(func(_i: int) -> void: _judge_again())
	mwrap.add_child(mode_option)
	cover_option = OptionButton.new()
	for t in ["No cover", "Half cover (+2 AC)", "Three-quarters cover (+5 AC)"]:
		cover_option.add_item(t)
	cover_option.item_selected.connect(func(_i: int) -> void: _judge_again())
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
	count_spin.value_changed.connect(func(_v: float) -> void: _update_ask())
	mode_option.item_selected.connect(func(_i: int) -> void: _update_ask())
	dc_spin.value_changed.connect(func(_v: float) -> void: _update_ask())

	var hit := _step(box)
	var htitle := SheetUI.hbox(hit, 12)
	hit_title = SheetUI.header(htitle, "1  TO HIT")
	hit_rule = SheetUI.dim("")
	htitle.add_child(hit_rule)
	var hrow := SheetUI.hbox(hit, 8)
	hit_button = _roll_button(hrow, func() -> void: roll_hit(true))
	d20_box = SheetUI.hbox(hrow, 6)
	d20_box.add_child(SheetUI.dim("or the d20 shows"))
	d20_edit = LineEdit.new()
	d20_edit.placeholder_text = "e.g. 17, 4"
	d20_edit.tooltip_text = "The number on each d20 rolled at the table, one per attack (with Advantage the one kept); the bonus is added here"
	d20_edit.custom_minimum_size = Vector2(110, 0)
	d20_edit.text_changed.connect(func(_t: String) -> void: _judge_again())
	d20_box.add_child(d20_edit)
	results_label = SheetUI.dim("", 700)
	results_label.add_theme_color_override("font_color", ThemeBuilder.TEXT)
	hit.add_child(results_label)

	var dmg := _step(box)
	damage_step = dmg.get_parent()
	var dtitle := SheetUI.hbox(dmg, 12)
	SheetUI.header(dtitle, "2  DAMAGE")
	damage_rule = SheetUI.dim("")
	dtitle.add_child(damage_rule)
	var drow := SheetUI.hbox(dmg, 8)
	damage_button = _roll_button(drow, func() -> void: roll_damage(true))
	damage_button.text = "🎲 Roll damage"
	drow.add_child(SheetUI.dim("or the dice show"))
	raw_edit = LineEdit.new()
	raw_edit.placeholder_text = "e.g. 11"
	raw_edit.tooltip_text = "The sum of the damage dice rolled at the table; the bonuses and the target's resistances are applied here"
	raw_edit.custom_minimum_size = Vector2(80, 0)
	raw_edit.text_changed.connect(func(_t: String) -> void:
		if shown_dice() > 0:
			roll_damage())
	drow.add_child(raw_edit)
	defense_label = SheetUI.dim("", 700)
	defense_label.add_theme_color_override("font_color", ThemeBuilder.TEXT)
	dmg.add_child(defense_label)
	deal_box = SheetUI.hbox(dmg, 8)
	deal_box.add_child(SheetUI.dim("Damage to deal"))
	total_spin = SheetUI.spin(0, 9999, 80, "Change it if something else applies")
	total_spin.value_changed.connect(func(_v: float) -> void: _refresh())
	deal_box.add_child(total_spin)


## A framed step of the attack; the box inside.
func _step(parent: Control) -> VBoxContainer:
	var p := PanelContainer.new()
	p.theme_type_variation = &"InsetPanel"
	parent.add_child(p)
	return SheetUI.vbox(p, 6)


func _roll_button(parent: Control, action: Callable) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b
