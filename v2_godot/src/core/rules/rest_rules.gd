class_name RestRules
extends RefCounted

## Short and Long Rest recovery per edition: Hit Point Dice, spell and pact slots, limited-use features and
## Exhaustion. Each call returns a new "state" dictionary; the character record is not modified.

## Spends the given Hit Point Dice ([{"die": "d8", "roll": 5}], rolled by the caller with DiceRoller): each heals
## roll + CON modifier (2024: at least 1). Restores pact slots, short-rest features ("short" all, "short_one" one
## use) and, with Tireless, one Exhaustion level. 2024: a character at 0 HP cannot start one ({ok: false}).
## {ok, state, hp_gained, spent: [{die, roll, hp}], recovered: {pact, resources: {id: n}, exhaustion}, warnings}.
static func short_rest(model: CharacterModel, spend: Array = []) -> Dictionary:
	var db := model.db
	var state := _state(model)
	var hp_max := model.effective_hp_max()
	var hp := Coerce.to_int(state.get("hp"), hp_max)
	if hp < Coerce.to_int(db.rule("short_rest_min_hp"), 0):
		return {"ok": false, "state": state, "hp_gained": 0, "spent": [], "recovered": {}, "warnings":
			PackedStringArray(["a Short Rest needs at least 1 Hit Point"])}
	var remaining := model.hit_dice_remaining()
	var used: Dictionary = (state.get("hit_dice_used", {}) as Dictionary).duplicate()
	var con := model.ability_mod("CON")
	var minimum := Coerce.to_int(db.rule("hit_die_heal_min"), 0)
	var warnings := PackedStringArray()
	var spent: Array = []
	var gained := 0
	for s: Variant in spend:
		var die := str((s as Dictionary).get("die", "")) if typeof(s) == TYPE_DICTIONARY else ""
		if int(remaining.get(die, 0)) <= 0:
			warnings.append("no %s Hit Point Die left" % die)
			continue
		var size := die.trim_prefix("d").to_int()
		var roll := clampi(Coerce.to_int(s.get("roll"), 1), 1, size)
		var heal := maxi(minimum, roll + con)
		remaining[die] = int(remaining[die]) - 1
		used[die] = Coerce.to_int(used.get(die), 0) + 1
		gained += heal
		spent.append({"die": die, "roll": roll, "hp": heal})
	var new_hp := mini(hp_max, hp + gained) if gained > 0 else hp
	state["hp"] = new_hp
	state["hit_dice_used"] = used
	var recovered := {"pact": 0, "resources": {}, "exhaustion": 0}
	if model.pact_slots()["count"] > 0 and Coerce.to_int(state.get("pact_used"), 0) > 0:
		recovered["pact"] = Coerce.to_int(state["pact_used"], 0)
		state["pact_used"] = 0
	var res_used: Dictionary = (state.get("resources_used", {}) as Dictionary).duplicate()
	for r in model.resources():
		var u := Coerce.to_int(res_used.get(r["id"]), 0)
		if u <= 0:
			continue
		match str(r["recharge"]):
			"short":
				res_used[r["id"]] = 0
				recovered["resources"][r["id"]] = u
			"short_one":
				res_used[r["id"]] = u - 1
				recovered["resources"][r["id"]] = 1
	state["resources_used"] = res_used
	var ex := Coerce.to_int(state.get("exhaustion"), 0)
	if ex > 0:
		for g in model.grants():
			if Coerce.to_int(g["grant"].get("short_rest_exhaustion"), 0) > 0:
				state["exhaustion"] = ex - 1
				recovered["exhaustion"] = 1
				break
	return {"ok": true, "state": state, "hp_gained": new_hp - hp, "spent": spent, "recovered": recovered, "warnings": warnings}


## All HP (the maximum after the rest's Exhaustion change), temp HP gone, every spell and pact slot, every limited-use
## feature, death saves reset, Exhaustion -1, Hit Point Dice back (2024: all; 2014: up to half the total, at least one,
## largest dice first). A character at 0 HP gains nothing ({ok: false}).
static func long_rest(model: CharacterModel) -> Dictionary:
	var db := model.db
	var state := _state(model)
	if Coerce.to_int(state.get("hp"), model.hp_max()) < 1:
		return {"ok": false, "state": state, "recovered": {}, "warnings": PackedStringArray(["a Long Rest needs at least 1 Hit Point"])}
	var ex := Coerce.to_int(state.get("exhaustion"), 0)
	var drop := Coerce.to_int((db.rule("exhaustion", {}) as Dictionary).get("long_rest"), 1)
	var hp_max := model.effective_hp_max(maxi(0, ex - drop))
	var recovered := {"hp": hp_max - Coerce.to_int(state.get("hp"), hp_max), "hit_dice": {},
		"slots": state.get("slots_used", []), "pact": Coerce.to_int(state.get("pact_used"), 0),
		"resources": (state.get("resources_used", {}) as Dictionary).duplicate(), "exhaustion": 0}
	state["hp"] = hp_max
	state["hp_temp"] = 0
	state["slots_used"] = [0, 0, 0, 0, 0, 0, 0, 0, 0]
	state["pact_used"] = 0
	state["arcanum_used"] = []
	state["resources_used"] = {}
	state["death_saves"] = {"successes": 0, "failures": 0}
	var used: Dictionary = (state.get("hit_dice_used", {}) as Dictionary).duplicate()
	if str(db.rule("long_rest_hit_dice", "all")) == "half":
		var total := 0
		var pool := model.hit_dice()
		for k: String in pool:
			total += int(pool[k])
		var budget := maxi(1, floori(total / 2.0))
		var dice := used.keys()
		dice.sort_custom(func(a: String, b: String) -> bool: return a.trim_prefix("d").to_int() > b.trim_prefix("d").to_int())
		for die: String in dice:
			var back := mini(Coerce.to_int(used[die], 0), budget)
			if back > 0:
				used[die] = Coerce.to_int(used[die], 0) - back
				budget -= back
				recovered["hit_dice"][die] = back
	else:
		for die: String in used:
			if Coerce.to_int(used[die], 0) > 0:
				recovered["hit_dice"][die] = Coerce.to_int(used[die], 0)
		used = {}
	for die: String in used.keys():
		if Coerce.to_int(used[die], 0) <= 0:
			used.erase(die)
	state["hit_dice_used"] = used
	if ex > 0:
		state["exhaustion"] = maxi(0, ex - drop)
		recovered["exhaustion"] = ex - int(state["exhaustion"])
	return {"ok": true, "state": state, "recovered": recovered, "warnings": PackedStringArray()}


## Short-rest recovery features still unused, with their budgets: Arcane Recovery and Natural Recovery (spell
## slot levels up to half the class level rounded up, none above level 5), Magical Cunning (2024 Warlock: up to
## half the pact slots, rounded up) and Sorcerous Restoration (2024: half the Sorcerer level in Sorcery Points).
static func recovery_options(model: CharacterModel) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r in model.resources():
		if int(r["used"]) >= int(r["max"]) and int(r["max"]) >= 0:
			continue
		var lv := model.class_level(str(r["class"]))
		match str(r["id"]):
			"arcane-recovery", "natural-recovery":
				out.append({"id": r["id"], "name": r["name"], "kind": "slots", "budget": ceili(lv / 2.0), "max_slot_level": 5})
			"magical-cunning":
				out.append({"id": r["id"], "name": r["name"], "kind": "pact", "budget": ceili(int(model.pact_slots()["count"]) / 2.0)})
			"sorcerous-restoration":
				out.append({"id": r["id"], "name": r["name"], "kind": "sorcery_points", "budget": floori(lv / 2.0)})
	return out


## Uses a slot-recovery feature on the chosen slot levels (e.g. [1, 1]); {ok, state, warnings}.
static func recover_slots(model: CharacterModel, resource_id: String, slot_levels: Array) -> Dictionary:
	return recover(model, resource_id, slot_levels)


## Uses a recovery feature (recovery_options): [param pick] = the slot levels for "slots", the number of Sorcery Points or
## pact slots for "sorcery_points" / "pact" (up to the budget and what was spent). {ok, state, warnings, text}.
static func recover(model: CharacterModel, resource_id: String, pick: Variant) -> Dictionary:
	var state := _state(model)
	var opt := {}
	for o in recovery_options(model):
		if o["id"] == resource_id:
			opt = o
	if opt.is_empty():
		return {"ok": false, "state": state, "warnings": PackedStringArray(["%s is not available" % resource_id]), "text": ""}
	if str(opt["kind"]) != "slots":
		return _recover_count(model, opt, Coerce.to_int(pick, 0))
	var slot_levels: Array = pick if typeof(pick) == TYPE_ARRAY else []
	var warnings := PackedStringArray()
	var used: Array = CharacterEdits.nine(state.get("slots_used"))
	var total := 0
	var per_level := {}
	for l: Variant in slot_levels:
		var lvl := Coerce.to_int(l, 0)
		total += lvl
		if lvl < 1 or lvl > int(opt["max_slot_level"]):
			warnings.append("slot level %d cannot be recovered" % lvl)
		else:
			per_level[lvl] = int(per_level.get(lvl, 0)) + 1
	for lvl: int in per_level:
		if Coerce.to_int(used[lvl - 1], 0) < int(per_level[lvl]):
			warnings.append("%d spent level %d slot%s, %d chosen" % [Coerce.to_int(used[lvl - 1], 0), lvl,
				"" if Coerce.to_int(used[lvl - 1], 0) == 1 else "s", per_level[lvl]])
	if total > int(opt["budget"]):
		warnings.append("%d slot levels chosen, %d allowed" % [total, opt["budget"]])
	if slot_levels.is_empty():
		warnings.append("no slot chosen")
	if not warnings.is_empty():
		return {"ok": false, "state": state, "warnings": warnings, "text": ""}
	var names := PackedStringArray()
	var sorted := slot_levels.duplicate()
	sorted.sort()
	for l: Variant in sorted:
		used[int(l) - 1] = Coerce.to_int(used[int(l) - 1], 0) - 1
		names.append(SpellMath.ordinal(int(l)))
	state["slots_used"] = used
	_spend_use(state, resource_id)
	return {"ok": true, "state": state, "warnings": warnings, "text": "%s: %s-level slot%s back" % [opt["name"],
		", ".join(names), "" if names.size() == 1 else "s"]}


## Sorcerous Restoration (Sorcery Points) and Magical Cunning (pact slots): [param n] back, within the budget.
static func _recover_count(model: CharacterModel, opt: Dictionary, n: int) -> Dictionary:
	var state := _state(model)
	var pact := str(opt["kind"]) == "pact"
	var res_used: Dictionary = state.get("resources_used", {}) if typeof(state.get("resources_used")) == TYPE_DICTIONARY else {}
	var spent := Coerce.to_int(state.get("pact_used"), 0) if pact else Coerce.to_int(res_used.get("sorcery-points"), 0)
	var warnings := PackedStringArray()
	if n < 1 or n > spent:
		warnings.append("nothing spent to recover" if spent == 0 else "%d spent, %d chosen" % [spent, n])
	elif n > int(opt["budget"]):
		warnings.append("%d chosen, %d allowed" % [n, opt["budget"]])
	if not warnings.is_empty():
		return {"ok": false, "state": state, "warnings": warnings, "text": ""}
	if pact:
		state["pact_used"] = spent - n
	else:
		res_used = res_used.duplicate()
		res_used["sorcery-points"] = spent - n
		state["resources_used"] = res_used
	_spend_use(state, str(opt["id"]))
	return {"ok": true, "state": state, "warnings": warnings, "text": "%s: %d %s back" % [opt["name"], n,
		("pact slot" if n == 1 else "pact slots") if pact else ("Sorcery Point" if n == 1 else "Sorcery Points")]}


static func _spend_use(state: Dictionary, resource_id: String) -> void:
	var res_used: Dictionary = (state.get("resources_used", {}) as Dictionary).duplicate() \
		if typeof(state.get("resources_used")) == TYPE_DICTIONARY else {}
	res_used[resource_id] = Coerce.to_int(res_used.get(resource_id), 0) + 1
	state["resources_used"] = res_used


static func _state(model: CharacterModel) -> Dictionary:
	var s: Variant = model.data.get("state")
	return (s as Dictionary).duplicate(true) if typeof(s) == TYPE_DICTIONARY else {}
