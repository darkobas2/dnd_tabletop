class_name PartyRest
extends RefCounted

## The party's Short and Long Rests as record changes (RestRules per edition), with the Hit Point Dice rolls and a log line
## each. Unlike the classic app a Short Rest spends Hit Point Dice (never recovers them) and restores pact slots.


## A rest's length in rounds: a Short Rest 1 hour, a Long Rest 8 hours.
const SHORT_ROUNDS := 600
const LONG_ROUNDS := 4800


## Rolls [param count] Hit Point Dice of [param die] ("d8") with [param roll] (Callable(expr) -> DiceRoller.RollResult,
## e.g. EncounterState.roll_dice so the roll is logged; default DiceRoller.roll): the values in roll order.
static func roll_hit_dice(die: String, count: int, roll: Callable = Callable()) -> Array[int]:
	var out: Array[int] = []
	if count <= 0 or not die.begins_with("d") or not die.trim_prefix("d").is_valid_int():
		return out
	var expr := "%d%s" % [count, die]
	var res: DiceRoller.RollResult = roll.call(expr) if roll.is_valid() else DiceRoller.roll(expr)
	if res == null or not res.ok():
		return out
	out.assign(res.rolls)
	return out


## Typed physical-dice values ("5, 3" or "5 3"): the integers, or [] when any value is not 1..[param size].
static func parse_rolls(text: String, size: int) -> Array[int]:
	var out: Array[int] = []
	for part in text.replace(",", " ").split(" ", false):
		if not part.is_valid_int() or part.to_int() < 1 or part.to_int() > size:
			return [] as Array[int]
		out.append(part.to_int())
	return out


static func is_dead(rec: Dictionary) -> bool:
	var st := _dict(rec.get("state"))
	return "Dead" in (st.get("conditions") if typeof(st.get("conditions")) == TYPE_ARRAY else [])


## One character's Short Rest spending [param spend] ([{die, roll}]): {ok, record, result (RestRules.short_rest), text}.
## 2024: none at 0 HP unless [param force] (the DM's override, decision D6: rested as if at 1 HP); none for the dead.
## [param recover]: [{id, pick}] recovery features used at its end (RestRules.recover: Arcane Recovery's slot levels, …).
static func short_rest(rec: Dictionary, spend: Array, db: RulesDB = null, force: bool = false, recover: Array = []) -> Dictionary:
	var model := CharacterModel.new(rec, db)
	var name := _name(rec)
	if is_dead(rec):
		return {"ok": false, "record": rec, "result": {}, "text": "%s is dead and cannot rest" % name}
	if force and Coerce.to_int(_dict(rec.get("state")).get("hp"), 1) < 1:
		var lifted := rec.duplicate(true)
		lifted["state"]["hp"] = 1
		model = CharacterModel.new(lifted, db)
	var r := RestRules.short_rest(model, spend)
	if not r["ok"]:
		return {"ok": false, "record": rec, "result": r, "text": "%s has 0 HP: a Short Rest needs at least 1 HP" % name}
	var out := with_rest_state(rec, r["state"])
	var text := short_text(name, r, model)
	for rc: Variant in recover:
		if typeof(rc) != TYPE_DICTIONARY:
			continue
		var back := RestRules.recover(CharacterModel.new(out, db), str(rc.get("id", "")), rc.get("pick"))
		if back["ok"]:
			out = with_rest_state(out, back["state"])
			text += "; " + str(back["text"])
	return {"ok": true, "record": _rest_concentration(out, false), "result": r,
		"text": text + _concentration_text(rec, false)}


## True when [param rec]'s edition needs 1 HP to start a Short Rest (2024) and the character has 0.
static func short_rest_blocked(rec: Dictionary, db: RulesDB = null) -> bool:
	var model := CharacterModel.new(rec, db)
	return Coerce.to_int(_dict(rec.get("state")).get("hp"), 1) < Coerce.to_int(model.db.rule("short_rest_min_hp"), 0)


## One character's Long Rest: {ok, record, result (RestRules.long_rest), text}. No benefit at 0 HP unless [param force]
## (the DM's override, decision D6: rested as if at 1 HP); none for the dead.
static func long_rest(rec: Dictionary, db: RulesDB = null, force: bool = false) -> Dictionary:
	var model := CharacterModel.new(rec, db)
	var name := _name(rec)
	if is_dead(rec):
		return {"ok": false, "record": rec, "result": {}, "text": "%s is dead and cannot rest" % name}
	if force and Coerce.to_int(_dict(rec.get("state")).get("hp"), 1) < 1:
		var lifted := rec.duplicate(true)
		lifted["state"]["hp"] = 1
		model = CharacterModel.new(lifted, db)
	var r := RestRules.long_rest(model)
	if not r["ok"]:
		return {"ok": false, "record": rec, "result": r, "text": "%s has 0 HP: a Long Rest needs at least 1 HP" % name}
	return {"ok": true, "record": _rest_concentration(with_rest_state(rec, r["state"]), true), "result": r,
		"text": long_text(name, rec, r, model) + _concentration_text(rec, true)}


## True when [param rec]'s Concentration ends with the rest: a Long Rest always (the character sleeps), a Short Rest when
## the spell has an hour or less left.
static func rest_ends_concentration(rec: Dictionary, long: bool) -> bool:
	var conc := SpellTracker.concentration_of(rec)
	if conc.is_empty():
		return false
	if long or Coerce.to_num(conc.get("ends_round")) != null:
		return true
	return Coerce.to_num(conc.get("rounds_left")) != null and Coerce.to_int(conc["rounds_left"], 0) <= SHORT_ROUNDS


static func _rest_concentration(rec: Dictionary, long: bool) -> Dictionary:
	return SpellTracker.with_concentration(rec, {}) if rest_ends_concentration(rec, long) else rec


static func _concentration_text(rec: Dictionary, long: bool) -> String:
	if not rest_ends_concentration(rec, long):
		return ""
	return "; concentration on %s ends" % str(SpellTracker.concentration_of(rec).get("name", "a spell"))


## The rest's state in a copy of [param rec] (counts back at 0 are dropped); back above 0 HP ends Unconscious and
## Stable and resets the death saves.
static func with_rest_state(rec: Dictionary, state: Dictionary) -> Dictionary:
	var out := rec.duplicate(true)
	var before := Coerce.to_int(_dict(rec.get("state")).get("hp"), 0)
	var st := state.duplicate(true)
	for key: String in ["resources_used", "hit_dice_used"]:
		var counts := _dict(st.get(key))
		for k: Variant in counts.keys():
			if Coerce.to_int(counts[k], 0) <= 0:
				counts.erase(k)
	if Coerce.to_int(st.get("hp"), 0) > 0:
		var conds: Array = []
		for c: Variant in (st.get("conditions") if typeof(st.get("conditions")) == TYPE_ARRAY else []):
			if not str(c) in ["Unconscious", "Stable"]:
				conds.append(str(c))
		st["conditions"] = conds
		if before <= 0:
			st["death_saves"] = {"successes": 0, "failures": 0}
	out["state"] = st
	return out


## "Mira spends 2 Hit Point Dice (d6: 4, 2) and regains 8 HP (20/27); pact slots back (2); Second Wind +1".
static func short_text(name: String, r: Dictionary, model: CharacterModel) -> String:
	var parts := PackedStringArray()
	var spent: Array = r.get("spent", [])
	if spent.is_empty():
		parts.append("%s spends no Hit Point Dice" % name)
	else:
		var by_die := {}
		for s: Dictionary in spent:
			if not by_die.has(s["die"]):
				by_die[s["die"]] = []
			(by_die[s["die"]] as Array).append(str(s["roll"]))
		var dice := PackedStringArray()
		for die: String in by_die:
			dice.append("%s: %s" % [die, ", ".join(PackedStringArray(by_die[die]))])
		parts.append("%s spends %d Hit Point %s (%s) and regains %d HP (%d/%d)" % [name, spent.size(),
			"Die" if spent.size() == 1 else "Dice", "; ".join(dice), int(r["hp_gained"]), int(r["state"]["hp"]), model.effective_hp_max()])
	var rec: Dictionary = r.get("recovered", {})
	if int(rec.get("pact", 0)) > 0:
		parts.append("pact slots back (%d)" % int(rec["pact"]))
	parts.append_array(_resource_lines(rec.get("resources", {}), model))
	if int(rec.get("exhaustion", 0)) > 0:
		parts.append("Exhaustion %d → %d" % [model.exhaustion(), int(r["state"].get("exhaustion", 0))])
	return "; ".join(parts)


## "Mira: 27/27 HP; 5 Hit Point Dice back; spell slots back; Arcane Recovery back; Exhaustion 2 → 1".
static func long_text(name: String, before: Dictionary, r: Dictionary, model: CharacterModel) -> String:
	var parts := PackedStringArray(["%s: %d/%d HP" % [name, int(r["state"]["hp"]),
		model.effective_hp_max(Coerce.to_int(r["state"].get("exhaustion"), 0))]])
	var st := _dict(before.get("state"))
	if Coerce.to_int(st.get("hp_temp"), 0) > 0:
		parts.append("temporary HP gone")
	var rec: Dictionary = r.get("recovered", {})
	var dice := 0
	for die: String in rec.get("hit_dice", {}):
		dice += int(rec["hit_dice"][die])
	if dice > 0:
		parts.append("%d Hit Point %s back" % [dice, "Die" if dice == 1 else "Dice"])
	if CharacterEdits.nine(st.get("slots_used")).any(func(n: int) -> bool: return n > 0):
		parts.append("spell slots back")
	if Coerce.to_int(st.get("pact_used"), 0) > 0:
		parts.append("pact slots back")
	if typeof(st.get("arcanum_used")) == TYPE_ARRAY and not (st["arcanum_used"] as Array).is_empty():
		parts.append("Mystic Arcanum back")
	parts.append_array(_resource_lines(rec.get("resources", {}), model, true))
	if int(rec.get("exhaustion", 0)) > 0:
		parts.append("Exhaustion %d → %d" % [model.exhaustion(), int(r["state"].get("exhaustion", 0))])
	return "; ".join(parts)


static func _resource_lines(used: Dictionary, model: CharacterModel, all_back: bool = false) -> PackedStringArray:
	var out := PackedStringArray()
	for rid: String in used:
		var n := Coerce.to_int(used[rid], 0)
		if n <= 0:
			continue
		var r := model.resource(rid)
		var label := str(r.get("name", CharacterRecord.display_name(rid)))
		out.append("%s back" % label if all_back or n >= Coerce.to_int(r.get("used"), n) else "%s +%d" % [label, n])
	return out


static func _name(rec: Dictionary) -> String:
	var n := Coerce.to_str(rec.get("name"), "").strip_edges()
	return n if n != "" else str(rec.get("id", "?"))


static func _dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}
