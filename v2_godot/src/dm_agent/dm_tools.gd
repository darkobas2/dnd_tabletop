class_name DmTools
extends RefCounted

## What the AI DM can see and do at the table, on one EncounterState: the tool declarations sent to the model, a line
## for the DM to approve, and run(). Every change goes through EncounterState (logged, saved); creature changes and
## reveals come back with an undo.

## Run at once: they only read.
const READ := ["look_at_table", "read_log"]
## Run at once when the DM lets safe actions go ahead: they change nothing on the map.
const SAFE := ["narrate", "roll_dice", "ask_roll"]
const LOG_MAX := 40
const ABILITIES := {"str": "STR", "strength": "STR", "dex": "DEX", "dexterity": "DEX", "con": "CON", "constitution": "CON",
	"int": "INT", "intelligence": "INT", "wis": "WIS", "wisdom": "WIS", "cha": "CHA", "charisma": "CHA"}

## The players' rolls asked for have all come in: one line each ("Mira: Perception 14 vs DC 13, success").
signal rolls_in(lines: PackedStringArray)

var enc: EncounterState
## creature -> extra fields for a player character in the snapshot (passive_perception, phone) — the HUD knows them.
var player_info: Callable = func(_c: CreatureState) -> Dictionary: return {}
## (creature, {kind, key, dc, vis, show_dc, note}) -> the request id on its player's phone, "" = no phone.
var ask_phone: Callable = func(_c: CreatureState, _spec: Dictionary) -> String: return ""
## Rolls asked for on the phones and not in yet: rid -> name.
var awaiting: Dictionary = {}
var _answers := PackedStringArray()


func _init(p_enc: EncounterState = null) -> void:
	enc = p_enc
	if enc != null:
		enc.log.entry_added.connect(_on_log)


static func is_read(tool_name: String) -> bool:
	return tool_name in READ


static func is_safe(tool_name: String) -> bool:
	return tool_name in READ or tool_name in SAFE


## Gemini functionDeclarations (OpenAPI schema subset; plain enough for any provider).
static func declarations() -> Array:
	var id_p := _p("STRING", "A creature id from look_at_table")
	return [
		_decl("look_at_table", "The table now: map size, every creature (id, name, side, HP, AC, conditions, cell, hidden), "
			+ "combat (round, whose turn, order) and how much of the map is still covered.", {}),
		_decl("read_log", "The last entries of the table's log (moves, damage, rolls, turns).",
			{"count": _p("INTEGER", "How many entries (at most %d)" % LOG_MAX)}),
		_decl("narrate", "Say something to the players: description, an NPC's words, a question. Short, spoken.",
			{"text": _p("STRING", "What you say, in the table's language")}, ["text"]),
		_decl("roll_dice", "Roll dice for the DM (monsters' attacks, damage, hidden checks). Dice notation like 1d20+5, 2d6+3.",
			{"expression": _p("STRING", "Dice notation"), "reason": _p("STRING", "What the roll is for")}, ["expression"]),
		_decl("ask_roll", "Ask players to roll a check or saving throw. Those with a phone roll there and the results come "
			+ "back to you by themselves in a later message; for the others it says to ask at the table (their player "
			+ "rolls real dice and the DM tells you the result). Ask everyone who takes part at once.",
			{"creature_ids": {"type": "ARRAY", "items": {"type": "STRING"}, "description": "The players' creature ids"},
				"kind": {"type": "STRING", "enum": ["skill", "ability", "save"], "description": "Skill check, plain ability check or saving throw"},
				"key": _p("STRING", "The skill (perception, stealth, sleight-of-hand, ...) or the ability (STR, DEX, CON, INT, WIS, CHA)"),
				"dc": _p("INTEGER", "The DC (0 = none)"),
				"secret": _p("BOOLEAN", "Only the DM sees the result (a hidden check)")},
			["creature_ids", "kind", "key"]),
		_decl("move_creature", "Move a creature (its top-left cell) to a cell. Use for NPCs and monsters, not the players' characters.",
			{"creature_id": id_p, "col": _p("INTEGER", "Column, from 0"), "row": _p("INTEGER", "Row, from 0")},
			["creature_id", "col", "row"]),
		_decl("damage", "Deal damage to a creature after a hit or a failed save.",
			{"creature_id": id_p, "amount": _p("INTEGER", "Hit points of damage"), "critical": _p("BOOLEAN", "A critical hit")},
			["creature_id", "amount"]),
		_decl("heal", "Restore hit points.", {"creature_id": id_p, "amount": _p("INTEGER", "Hit points")}, ["creature_id", "amount"]),
		_decl("set_condition", "Give a creature a 5e condition or take it away (Prone, Grappled, Frightened, Poisoned, ...).",
			{"creature_id": id_p, "condition": _p("STRING", "The condition's English name"), "on": _p("BOOLEAN", "true gives, false removes")},
			["creature_id", "condition", "on"]),
		_decl("show_creature", "Show a hidden creature to the players, or hide one.",
			{"creature_id": id_p, "visible": _p("BOOLEAN", "true shows it")}, ["creature_id", "visible"]),
		_decl("reveal_area", "Uncover the covered map around a cell, as far as it can be seen (walls block).",
			{"col": _p("INTEGER", "Column"), "row": _p("INTEGER", "Row"), "radius_ft": _p("INTEGER", "How far, in feet")},
			["col", "row", "radius_ft"]),
		_decl("start_combat", "Start combat: monsters roll initiative, the players are asked for theirs.", {}),
		_decl("set_initiative", "Enter a player's initiative roll.",
			{"creature_id": id_p, "value": _p("INTEGER", "The initiative total")}, ["creature_id", "value"]),
		_decl("next_turn", "End the current turn and go to the next combatant.", {}),
		_decl("end_combat", "End combat.", {}),
	]


## One line for the DM: what the action will do.
func describe(tool_name: String, args: Dictionary) -> String:
	var who := _name_of(str(args.get("creature_id", "")))
	match tool_name:
		"narrate": return "🗣 " + str(args.get("text", ""))
		"roll_dice": return "🎲 Roll %s%s" % [args.get("expression", ""), _reason(args)]
		"ask_roll":
			var names := (_ids(args) as Array).map(func(i: String) -> String: return _name_of(i))
			var dc := int(args.get("dc", 0))
			return "🎲 Ask %s: %s%s" % [", ".join(names), _check_label(args), " (DC %d)" % dc if dc > 0 else ""]
		"move_creature": return "➜ Move %s to (%d, %d)" % [who, int(args.get("col", 0)), int(args.get("row", 0))]
		"damage": return "⚔ %d damage to %s%s" % [int(args.get("amount", 0)), who, " (critical)" if Coerce.to_bool(args.get("critical"), false) else ""]
		"heal": return "✚ Heal %s by %d" % [who, int(args.get("amount", 0))]
		"set_condition": return "%s %s: %s" % ["＋" if Coerce.to_bool(args.get("on"), true) else "－", who, args.get("condition", "")]
		"show_creature": return ("👁 Show %s to the players" if Coerce.to_bool(args.get("visible"), true) else "🙈 Hide %s") % who
		"reveal_area": return "🔦 Uncover %d ft around (%d, %d)" % [int(args.get("radius_ft", 0)), int(args.get("col", 0)), int(args.get("row", 0))]
		"start_combat": return "⚔ Start combat"
		"set_initiative": return "Initiative %d for %s" % [int(args.get("value", 0)), who]
		"next_turn": return "⏭ Next turn"
		"end_combat": return "🏁 End combat"
		"look_at_table": return "👀 Looks at the table"
		"read_log": return "📜 Reads the log"
	return "%s %s" % [tool_name, JSON.stringify(args)]


## {ok, result (Dictionary for the model), error, undo (Callable, may be empty)}
func run(tool_name: String, args: Dictionary) -> Dictionary:
	if enc == null:
		return _err("No encounter is open.")
	match tool_name:
		"look_at_table": return _ok(snapshot())
		"read_log": return _ok({"entries": recent_log(clampi(int(args.get("count", 15)), 1, LOG_MAX))})
		"narrate":
			var text := str(args.get("text", "")).strip_edges()
			return _ok({"said": true}) if text != "" else _err("Nothing to say.")
		"roll_dice":
			var r := enc.roll_dice(str(args.get("expression", "")), "AI DM")
			if r.error != "":
				return _err(r.error)
			return _ok({"total": r.total, "details": r.details, "critical": r.is_crit, "fumble": r.is_fumble})
		"ask_roll": return _ask_roll(args)
		"move_creature": return _creature_change(args, func(c: CreatureState) -> String:
			var cell := Vector2i(int(args.get("col", -1)), int(args.get("row", -1)))
			return "" if enc.move_creature(c.id, cell) else "Cannot move %s to (%d, %d): off the map or already there." % [c.name, cell.x, cell.y])
		"damage": return _creature_change(args, func(c: CreatureState) -> String:
			var n := int(args.get("amount", 0))
			if n <= 0:
				return "Damage must be more than 0."
			enc.damage(c.id, n, Coerce.to_bool(args.get("critical"), false))
			return "")
		"heal": return _creature_change(args, func(c: CreatureState) -> String:
			var n := int(args.get("amount", 0))
			if n <= 0:
				return "Healing must be more than 0."
			enc.heal(c.id, n)
			return "")
		"set_condition": return _creature_change(args, func(c: CreatureState) -> String:
			var cond := _condition(str(args.get("condition", "")))
			if cond == "":
				return "Unknown condition %s." % args.get("condition", "")
			enc.set_condition(c.id, cond, Coerce.to_bool(args.get("on"), true))
			return "")
		"show_creature": return _creature_change(args, func(c: CreatureState) -> String:
			enc.set_visible(c.id, Coerce.to_bool(args.get("visible"), true))
			return "")
		"reveal_area": return _reveal(args)
		"start_combat":
			if enc.initiative.in_combat:
				return _err("Combat is already on.")
			var missing := enc.start_combat()
			return _ok({"started": true, "players_without_initiative": missing.map(func(c: CreatureState) -> String: return c.name),
				"active": _name_of(enc.initiative.active_id)})
		"set_initiative": return _creature_change(args, func(c: CreatureState) -> String:
			enc.set_initiative(c.id, int(args.get("value", 0)))
			return "")
		"next_turn":
			if not enc.initiative.in_combat:
				return _err("Not in combat.")
			var a := enc.next_turn()
			return _ok({"active": a.name if a != null else "", "round": enc.initiative.round_number})
		"end_combat":
			if not enc.initiative.in_combat:
				return _err("Not in combat.")
			enc.end_combat()
			return _ok({"ended": true})
	return _err("Unknown action %s." % tool_name)


## The table for the model (and the prompt).
func snapshot() -> Dictionary:
	var list := []
	for c in enc.creatures:
		var d := {"id": c.id, "name": c.name, "side": "player" if c.is_player else "ally" if c.is_ally() else "foe",
			"hp": "%d/%d" % [c.hp, c.hp_max], "ac": c.ac, "speed_ft": c.speed, "cell": [c.position.x, c.position.y],
			"size": c.size_category}
		if c.hp_temp > 0:
			d["temp_hp"] = c.hp_temp
		if not c.conditions.is_empty():
			d["conditions"] = Array(c.conditions)
		if not c.is_visible:
			d["hidden_from_players"] = true
		if enc.is_covered(c):
			d["under_cover"] = true
		if not c.is_player and c.notes.strip_edges() != "":
			d["dm_notes"] = c.notes.strip_edges()
		if c.is_player:
			d.merge(player_info.call(c))
		list.append(d)
	var out := {"map_cells": [enc.dims.x, enc.dims.y], "feet_per_cell": GridGeometry.FEET_PER_CELL, "creatures": list,
		"covered_cells": enc.hidden.size()}
	var ini := enc.initiative
	if ini.in_combat:
		out["combat"] = {"round": ini.round_number, "turn": _name_of(ini.active_id),
			"order": ini.combatants.map(func(c: CreatureState) -> String:
				return "%s (%s)" % [c.name, str(int(c.initiative)) if c.initiative_rolled else "no roll"])}
	return out


func recent_log(count: int) -> Array:
	var all := enc.log.get_entries()
	var out := []
	for e in all.slice(maxi(0, all.size() - count)):
		out.append("%s: %s" % [e.get("type", ""), e.get("text", "")])
	return out


func _ask_roll(args: Dictionary) -> Dictionary:
	var kind := str(args.get("kind", "")).to_lower()
	var key := _check_key(kind, str(args.get("key", "")))
	if key == "":
		return _err("Unknown %s %s." % [kind, args.get("key", "")])
	var spec := {"kind": kind, "key": key, "dc": maxi(0, int(args.get("dc", 0))),
		"vis": "dm" if Coerce.to_bool(args.get("secret"), false) else "public", "show_dc": false}
	var asked := []
	var at_table := []
	for id: String in _ids(args):
		var c := enc.get_creature(id)
		if c == null or not c.is_player:
			return _err("%s is not a player's character: roll for monsters with roll_dice." % _name_of(id))
		var rid: String = ask_phone.call(c, spec)
		if rid != "":
			awaiting[rid] = c.name
			asked.append(c.name)
		else:
			at_table.append(c.name)
	if asked.is_empty() and at_table.is_empty():
		return _err("Nobody to ask.")
	return _ok({"asked_on_phones": asked, "ask_at_the_table": at_table,
		"note": "Wait: the results come in a later message."})


func _on_log(e: Dictionary) -> void:
	var data: Dictionary = e.get("data", {}) if e.get("data") is Dictionary else {}
	var rid := str(data.get("rid", ""))
	if rid == "" or not awaiting.has(rid):
		return
	awaiting.erase(rid)
	_answers.append(str(e.get("text", "")))
	if awaiting.is_empty():
		var lines := _answers
		_answers = PackedStringArray()
		rolls_in.emit(lines)


static func _ids(args: Dictionary) -> Array:
	var v: Variant = args.get("creature_ids", [])
	var out := []
	for x: Variant in (v if v is Array else [v]):
		out.append(str(x))
	return out


static func _check_key(kind: String, key: String) -> String:
	var k := key.strip_edges().to_lower().replace(" ", "-").replace("_", "-")
	if kind == "skill":
		return k if k in RulesDB.load_ruleset().skill_ids() else ""
	if kind in ["ability", "save"]:
		return str(ABILITIES.get(k, ""))
	return ""


static func _check_label(args: Dictionary) -> String:
	var kind := str(args.get("kind", "")).to_lower()
	var key := str(args.get("key", ""))
	match kind:
		"skill": return key.capitalize()
		"save": return "%s save" % key.to_upper()
		"ability": return "%s check" % key.to_upper()
	return key


func _creature_change(args: Dictionary, change: Callable) -> Dictionary:
	var c := enc.get_creature(str(args.get("creature_id", "")))
	if c == null:
		return _err("No creature with id %s: call look_at_table for the ids." % args.get("creature_id", ""))
	var before := c.to_dict()
	var problem: String = change.call(c)
	if problem != "":
		return _err(problem)
	var id := c.id
	var undo := func() -> void:
		if enc.get_creature(id) != null:
			var back := {}
			for k in ["hp", "hp_temp", "conditions", "is_visible", "position", "initiative", "death_saves"]:
				back[k] = before[k]
			enc.update_creature(id, back, &"dm")
	return {"ok": true, "result": {"done": true, "creature": _brief(c)}, "error": "", "undo": undo}


func _reveal(args: Dictionary) -> Dictionary:
	if enc.hidden.is_empty():
		return _err("Nothing on this map is covered.")
	var before: Array[Vector2i] = enc.get_hidden()
	var cell := Vector2i(int(args.get("col", 0)), int(args.get("row", 0)))
	var n := enc.reveal_around(cell, maxf(1.0, float(args.get("radius_ft", 30)) / GridGeometry.FEET_PER_CELL))
	var gone: Array = before.filter(func(v: Vector2i) -> bool: return not enc.is_hidden(v))
	var undo := func() -> void: enc.paint_hidden(gone, true)
	return {"ok": true, "result": {"uncovered_cells": n}, "error": "", "undo": undo}


func _brief(c: CreatureState) -> Dictionary:
	return {"name": c.name, "hp": "%d/%d" % [c.hp, c.hp_max], "cell": [c.position.x, c.position.y],
		"conditions": Array(c.conditions), "hidden_from_players": not c.is_visible}


func _name_of(id: String) -> String:
	var c := enc.get_creature(id) if enc != null and id != "" else null
	return c.name if c != null else id


static func _condition(text: String) -> String:
	var t := text.strip_edges().to_lower()
	for k: String in ConditionCatalog.names():
		if k.to_lower() == t:
			return k
	return ""


static func _reason(args: Dictionary) -> String:
	var r := str(args.get("reason", "")).strip_edges()
	return " for " + r if r != "" else ""


static func _ok(result: Dictionary) -> Dictionary:
	return {"ok": true, "result": result, "error": "", "undo": Callable()}


static func _err(text: String) -> Dictionary:
	return {"ok": false, "result": {"error": text}, "error": text, "undo": Callable()}


static func _p(type: String, description: String) -> Dictionary:
	return {"type": type, "description": description}


static func _decl(tool_name: String, description: String, props: Dictionary, required: Array = []) -> Dictionary:
	var d := {"name": tool_name, "description": description}
	if not props.is_empty():
		d["parameters"] = {"type": "OBJECT", "properties": props, "required": required}
	return d
