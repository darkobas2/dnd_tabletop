class_name CampaignSummary
extends RefCounted

## What an encounter's combat log says happened since the run began: rounds, the defeated foes, the PCs and the allies
## who went down.


## [param entries]: combat log entries {t, type, text, data (an ally's death and removal lines carry ally)};
## [param creatures]: {id, name, is_player, hp, conditions, summoned_by, ally} as the map holds them now. {rounds,
## defeated: [names], pcs_downed: [names], allies_down: [names], text}. Allies and summons are never defeated foes.
static func build(entries: Array, creatures: Array, since: float = 0.0) -> Dictionary:
	var by_id := {}
	var summons := {} # summoned now, or by a "summon" line of the log (also one removed since)
	var allies := {}
	for c: Variant in creatures:
		if typeof(c) == TYPE_DICTIONARY:
			var cid := Coerce.to_str((c as Dictionary).get("id"), "")
			by_id[cid] = c
			if Coerce.to_str((c as Dictionary).get("summoned_by"), "") != "":
				summons[cid] = true
			if Coerce.to_bool((c as Dictionary).get(CreatureState.ALLY_KEY), false) and not _is_player(by_id, cid):
				allies[cid] = true
	var rounds := 0
	var died := {}   # id -> name (in order)
	var downed := {} # player id -> name
	for e: Variant in entries:
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = e
		var data: Dictionary = entry["data"] if typeof(entry.get("data")) == TYPE_DICTIONARY else {}
		if Coerce.to_bool(data.get(TableHistory.UNDONE), false):
			continue
		var id := Coerce.to_str(data.get("id"), "")
		if Coerce.to_str(entry.get("type"), "") == "summon" and id != "":
			summons[id] = true
		if Coerce.to_bool(data.get(CreatureState.ALLY_KEY), false) and id != "" and not _is_player(by_id, id):
			allies[id] = true # also one removed since
		if Coerce.to_float(entry.get("t"), 0.0) < since:
			continue
		var text := Coerce.to_str(entry.get("text"), "")
		match Coerce.to_str(entry.get("type"), ""):
			"turn":
				rounds = maxi(rounds, Coerce.to_int(data.get("round"), 0))
			"death":
				if text.ends_with(" has died!"):
					died[id if id != "" else text] = text.trim_suffix(" has died!")
			"condition":
				if text.ends_with(" gained Unconscious") and _is_player(by_id, id):
					downed[id] = text.trim_suffix(" gained Unconscious")
	var defeated := PackedStringArray()
	var down := PackedStringArray()
	var allies_down := PackedStringArray()
	for id: String in died:
		if summons.has(id):
			continue
		if _is_player(by_id, id):
			downed[id] = died[id]
		elif allies.has(id):
			allies_down.append(_name(by_id, id, died[id]))
		else:
			defeated.append(_name(by_id, id, died[id]))
	for c: Variant in creatures: # down now without a log line (HP set by hand, the classic app)
		if typeof(c) != TYPE_DICTIONARY:
			continue
		var cd: Dictionary = c
		var id := Coerce.to_str(cd.get("id"), "")
		var conds: Array = cd["conditions"] if typeof(cd.get("conditions")) == TYPE_ARRAY else []
		var out := Coerce.to_int(cd.get("hp"), 1) <= 0 or conds.has("Dead")
		if not out or died.has(id):
			continue
		if Coerce.to_bool(cd.get("is_player"), false):
			downed[id] = Coerce.to_str(cd.get("name"), "")
		elif allies.has(id):
			allies_down.append(Coerce.to_str(cd.get("name"), ""))
		elif Coerce.to_str(cd.get("summoned_by"), "") == "":
			defeated.append(Coerce.to_str(cd.get("name"), ""))
	for id: String in downed:
		down.append(_name(by_id, id, downed[id]))
	return {"rounds": rounds, "defeated": defeated, "pcs_downed": down, "allies_down": allies_down,
		"text": line(rounds, defeated, down, allies_down)}


## "4 rounds · defeated: Goblin 1, Goblin 2 · down: Mira · allies down: Teo" (the parts that apply).
static func line(rounds: int, defeated: PackedStringArray, downed: PackedStringArray,
		allies_down: PackedStringArray = PackedStringArray()) -> String:
	var parts := PackedStringArray()
	if rounds > 0:
		parts.append("%d round%s" % [rounds, "" if rounds == 1 else "s"])
	if not defeated.is_empty():
		parts.append("defeated: " + ", ".join(defeated))
	if not downed.is_empty():
		parts.append("down: " + ", ".join(downed))
	if not allies_down.is_empty():
		parts.append("allies down: " + ", ".join(allies_down))
	return " · ".join(parts) if not parts.is_empty() else "no fighting logged"


## A live creature as build() reads it.
static func creature_dict(c: CreatureState) -> Dictionary:
	return {"id": c.id, "name": c.name, "is_player": c.is_player, "hp": c.hp, "conditions": Array(c.conditions),
		"summoned_by": c.summoned_by, CreatureState.ALLY_KEY: c.is_ally()}


static func _is_player(by_id: Dictionary, id: String) -> bool:
	return by_id.has(id) and Coerce.to_bool((by_id[id] as Dictionary).get("is_player"), false)


static func _name(by_id: Dictionary, id: String, fallback: String) -> String:
	if by_id.has(id):
		var n := Coerce.to_str((by_id[id] as Dictionary).get("name"), "")
		if n != "":
			return n
	return fallback
