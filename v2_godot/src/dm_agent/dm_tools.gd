class_name DmTools
extends RefCounted

## What the AI DM can see and do at the table, on one EncounterState: the tool declarations sent to the model, a line
## for the DM to approve, and run(). Every change goes through EncounterState (logged, saved); creature changes and
## reveals come back with an undo.

## Run at once: they only read.
const READ := ["look_at_table", "read_log", "creature_details", "look_up_rule"]
## Run at once when the DM lets safe actions go ahead: they change nothing on the map.
const SAFE := ["narrate", "roll_dice", "ask_roll", "monster_saves", "monster_checks", "whisper", "show_read_aloud", "remember"]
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
## (creature, text) -> sent to its player's phone.
var whisper_phone: Callable = func(_c: CreatureState, _text: String) -> bool: return false
## (read-aloud index) -> shown on the phones and the TV.
var show_text: Callable = func(_i: int) -> bool: return false
## (read-aloud index) -> its text, word for word ("" = no such text).
var read_aloud_text: Callable = func(_i: int) -> String: return ""
## (text) -> spoken aloud at the table (false while the AI DM's speech is off).
var speak_text: Callable = func(_t: String) -> bool: return false
## (read-aloud index): it has been read out or shown, the prompt marks it.
var read_done: Callable = func(_i: int) -> void: pass
## The campaign's next encounter's title ("" = none: outside a campaign, or the last one).
var next_title: Callable = func() -> String: return ""
## (summary) -> {ok, error}: ends this scene or encounter for now and opens the next one (the table goes back to the
## launcher, which runs it). Only after the DM's ✓.
var next_encounter: Callable = func(_summary: String) -> Dictionary: return {"ok": false, "error": "Not in a campaign."}
## (line) -> written into the campaign's notebook; false = no campaign to keep it in.
var remember_note: Callable = func(_line: String) -> bool: return false
## creature -> who the character is, for the prompt ({name, who, player, skills, languages, spells, slots, gear, backstory}; {} = unknown).
var character_info: Callable = func(_c: CreatureState) -> Dictionary: return {}
var rules: DmRules
var _answers := PackedStringArray()


func _init(p_enc: EncounterState = null) -> void:
	enc = p_enc
	if enc != null:
		enc.log.entry_added.connect(_on_log)
		rules = DmRules.new(enc)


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
			+ "rolls real dice and the DM tells you the result). Only the characters who actually do it: the one who "
			+ "acts, or the one the party chose; everyone only when each of them does it (a group check, a save).",
			{"creature_ids": {"type": "ARRAY", "items": {"type": "STRING"}, "description": "The players' creature ids"},
				"kind": {"type": "STRING", "enum": ["skill", "ability", "save"], "description": "Skill check, plain ability check or saving throw"},
				"key": _p("STRING", "The skill (perception, stealth, sleight-of-hand, ...) or the ability (STR, DEX, CON, INT, WIS, CHA)"),
				"dc": _p("INTEGER", "The DC (0 = none)"),
				"secret": _p("BOOLEAN", "Only the DM sees the result (a hidden check)")},
			["creature_ids", "kind", "key"]),
		_decl("creature_details", "A creature's stat block: abilities, saves, skills, senses, traits, actions and its attacks "
			+ "with their bonus, reach and damage. Look before you run a monster's turn.", {"creature_id": id_p}, ["creature_id"]),
		_decl("look_up_rule", "The rules text for a spell, a condition, a class feature, a feat, a weapon or a core rule "
			+ "(surprise, cover, grapple, opportunity attack, resting, ...), from the table's SRD.",
			{"query": _p("STRING", "The name to look up, e.g. Fireball, Grappled, Sneak Attack, Surprise")}, ["query"]),
		_decl("monster_attack", "A monster's attack roll against a target: the game rolls to hit against the target's AC "
			+ "(Advantage, Disadvantage and cover from the situation), the damage after resistances, and deals it. "
			+ "count 0 = its Multiattack count.",
			{"attacker_id": id_p, "target_id": id_p, "attack": _p("STRING", "The attack's name from creature_details"),
				"count": _p("INTEGER", "How many attacks (0 = its Multiattack)"),
				"mode": {"type": "STRING", "enum": ["situation", "advantage", "disadvantage"],
					"description": "situation (default): from the conditions and range; or force one"}},
			["attacker_id", "target_id", "attack"]),
		_decl("save_attack", "A monster's save action (a breath, a poison spray): the damage is rolled once, monsters "
			+ "roll their saves and take it now; the players are returned with the DC and their damage if they fail or "
			+ "succeed: ask them with ask_roll, then deal it with damage.",
			{"attacker_id": id_p, "attack": _p("STRING", "The save action's name"),
				"target_ids": {"type": "ARRAY", "items": {"type": "STRING"}, "description": "Every creature in the area"}},
			["attacker_id", "attack", "target_ids"]),
		_decl("monster_saves", "Saving throws of monsters or NPCs against a DC (their stat block's bonus).",
			{"creature_ids": {"type": "ARRAY", "items": {"type": "STRING"}, "description": "Monsters' ids"},
				"ability": {"type": "STRING", "enum": ["STR", "DEX", "CON", "INT", "WIS", "CHA"], "description": "The save"},
				"dc": _p("INTEGER", "The DC")}, ["creature_ids", "ability", "dc"]),
		_decl("monster_checks", "Skill or ability checks of monsters or NPCs, rolled secretly with their stat block: "
			+ "Stealth for an ambush (compare with the characters' passive Perception), Perception to spot the party, "
			+ "Athletics to grapple, Insight against a lie.",
			{"creature_ids": {"type": "ARRAY", "items": {"type": "STRING"}, "description": "Monsters' ids"},
				"check": _p("STRING", "A skill (stealth, perception, athletics, insight, ...) or an ability (STR, DEX, ...)")},
			["creature_ids", "check"]),
		_decl("add_monster", "Bring SRD monsters onto the map (reinforcements, a wandering monster) near a cell.",
			{"monster": _p("STRING", "The SRD monster's name (Goblin, Wolf, Skeleton, ...)"), "col": _p("INTEGER", "Column"),
				"row": _p("INTEGER", "Row"), "count": _p("INTEGER", "How many (1-12)"),
				"hidden": _p("BOOLEAN", "Hidden from the players until shown")}, ["monster", "col", "row"]),
		_decl("remove_creature", "Take a creature off the map (it fled, it was only an illusion).", {"creature_id": id_p}, ["creature_id"]),
		_decl("place_effect", "Put a spell's or a hazard's area on the map: fog, fire, darkness, an area spell.",
			{"name": _p("STRING", "What it is"), "shape": {"type": "STRING", "enum": ["circle", "cube", "cone", "line"], "description": "Shape"},
				"col": _p("INTEGER", "Column of its center (cone, line: its origin)"), "row": _p("INTEGER", "Row"),
				"size_ft": _p("INTEGER", "Radius of a circle, side of a cube, length of a cone or line, in feet"),
				"direction_deg": _p("INTEGER", "Cone, line: 0 = east, 90 = south")}, ["name", "shape", "col", "row", "size_ft"]),
		_decl("remove_effect", "Take an area off the map.", {"effect_id": _p("STRING", "An effect id from look_at_table")}, ["effect_id"]),
		_decl("set_temp_hp", "Give a creature temporary hit points.", {"creature_id": id_p, "amount": _p("INTEGER", "Temporary HP")},
			["creature_id", "amount"]),
		_decl("whisper", "A private message to one player's phone (what only their character notices, a secret).",
			{"creature_id": id_p, "text": _p("STRING", "The message")}, ["creature_id", "text"]),
		_decl("remember", "Write one line into your notebook, which you see in every later answer and session: a promise, "
			+ "an NPC you invented, what the party learned, a consequence to come. The players never see it.",
			{"text": _p("STRING", "One short line, with names")}, ["text"]),
		_decl("show_read_aloud", "Read one of the encounter's read-aloud texts to the table word for word: it is spoken "
			+ "aloud in your voice and shown on the players' phones and the TV. Do not narrate the same text yourself.",
			{"index": _p("INTEGER", "Its number in the campaign section, from 0")}, ["index"]),
		_decl("move_creature", "Move a creature (its top-left cell) to a cell along a path around walls and others. In "
			+ "combat no further than its speed (twice with dash). Use for NPCs and monsters, not the players' characters.",
			{"creature_id": id_p, "col": _p("INTEGER", "Column, from 0"), "row": _p("INTEGER", "Row, from 0"),
				"dash": _p("BOOLEAN", "It takes the Dash action")},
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
		_decl("go_to_next_encounter", "The party has reached the campaign's next encounter (named in the prompt): close "
			+ "this scene or encounter and open the next one's map. Only when the story really gets there; the DM approves it.",
			{"summary": _p("STRING", "One line for the DM's log: what happened here")}),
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
		"go_to_next_encounter":
			var t: String = next_title.call()
			return "➡ On to %s" % (t if t != "" else "the next encounter")
		"creature_details": return "📖 Reads %s's stat block" % who
		"monster_attack": return "⚔ %s attacks %s: %s%s" % [_name_of(str(args.get("attacker_id", ""))), _name_of(str(args.get("target_id", ""))),
			args.get("attack", ""), " ×%d" % int(args.get("count", 0)) if int(args.get("count", 0)) > 1 else ""]
		"save_attack": return "💥 %s: %s on %s" % [_name_of(str(args.get("attacker_id", ""))), args.get("attack", ""),
			", ".join((_ids_of(args, "target_ids") as Array).map(func(i: String) -> String: return _name_of(i)))]
		"monster_saves": return "🎲 %s save DC %d: %s" % [args.get("ability", ""), int(args.get("dc", 0)),
			", ".join(_ids(args).map(func(i: String) -> String: return _name_of(i)))]
		"monster_checks": return "🎲 %s: %s" % [str(args.get("check", "")).capitalize(),
			", ".join(_ids(args).map(func(i: String) -> String: return _name_of(i)))]
		"add_monster": return "＋ %d × %s at (%d, %d)%s" % [maxi(1, int(args.get("count", 1))), args.get("monster", ""),
			int(args.get("col", 0)), int(args.get("row", 0)), ", hidden" if Coerce.to_bool(args.get("hidden"), false) else ""]
		"remove_creature": return "✕ Remove %s" % who
		"place_effect": return "◎ %s (%s, %d ft) at (%d, %d)" % [args.get("name", ""), args.get("shape", ""), int(args.get("size_ft", 0)),
			int(args.get("col", 0)), int(args.get("row", 0))]
		"remove_effect": return "✕ Remove the area %s" % _effect_name(str(args.get("effect_id", "")))
		"set_temp_hp": return "🛡 %d temporary HP for %s" % [int(args.get("amount", 0)), who]
		"whisper": return "🤫 To %s: %s" % [who, args.get("text", "")]
		"remember": return "📝 Notes: %s" % args.get("text", "")
		"show_read_aloud": return "📖 Read out read-aloud text %d" % int(args.get("index", 0))
		"look_up_rule": return "📖 Looks up %s" % args.get("query", "")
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
			var why := _path_problem(c, cell, Coerce.to_bool(args.get("dash"), false))
			if why != "":
				return why
			return "" if enc.move_creature(c.id, cell) else "Cannot move %s to (%d, %d): off the map or already there." % [c.name, cell.x, cell.y])
		"creature_details":
			var c := enc.get_creature(str(args.get("creature_id", "")))
			if c == null:
				return _err("No creature with id %s." % args.get("creature_id", ""))
			var d := rules.details(c)
			if d.is_empty():
				d = {"name": c.name, "ac": c.ac, "hp": "%d/%d" % [c.hp, c.hp_max], "speed_ft": c.speed,
					"note": "No stat block: a player's character or a custom creature."}
				if c.is_player:
					d.merge(player_info.call(c))
			return _ok(d)
		"look_up_rule":
			var found := rules.look_up(str(args.get("query", "")))
			return _ok({"found": found}) if not found.is_empty() else _err("Nothing called %s in the rules." % args.get("query", ""))
		"monster_attack": return _monster_attack(args)
		"save_attack": return _save_attack(args)
		"monster_saves":
			var list := []
			for id: String in _ids(args):
				var c := enc.get_creature(id)
				if c == null or c.is_player:
					return _err("%s is not a monster: ask players with ask_roll." % _name_of(id))
				list.append(c)
			return _ok({"saves": rules.saves(list, str(args.get("ability", "")).to_upper(), int(args.get("dc", 10)))})
		"monster_checks":
			var list := []
			for id: String in _ids(args):
				var c := enc.get_creature(id)
				if c == null or c.is_player:
					return _err("%s is not a monster: ask players with ask_roll." % _name_of(id))
				list.append(c)
			var check := str(args.get("check", ""))
			var k := check.strip_edges().to_lower().replace(" ", "-")
			if not (k in RulesDB.load_ruleset().skill_ids() or ABILITIES.has(k)):
				return _err("Unknown check %s." % check)
			return _ok({"checks": rules.checks(list, check)})
		"add_monster":
			var r := rules.add_monster(str(args.get("monster", "")), Vector2i(int(args.get("col", 0)), int(args.get("row", 0))),
				maxi(1, int(args.get("count", 1))), Coerce.to_bool(args.get("hidden"), false))
			if not r["ok"]:
				return _err(str(r["error"]))
			var ids: Array = r["ids"]
			var undo := func() -> void:
				for id: String in ids:
					enc.remove_creature(id)
			return {"ok": true, "result": {"added": r["names"], "ids": ids}, "error": "", "undo": undo}
		"remove_creature":
			var c := enc.get_creature(str(args.get("creature_id", "")))
			if c == null:
				return _err("No creature with id %s." % args.get("creature_id", ""))
			var back := c.to_dict()
			enc.remove_creature(c.id)
			return {"ok": true, "result": {"removed": c.name}, "error": "",
				"undo": func() -> void: enc.add_creature(CreatureState.from_dict(back))}
		"place_effect": return _place_effect(args)
		"remove_effect":
			var e := enc.get_effect(str(args.get("effect_id", "")))
			if e == null:
				return _err("No area with id %s." % args.get("effect_id", ""))
			var back := e.to_dict()
			enc.remove_effect(e.id)
			return {"ok": true, "result": {"removed": e.name}, "error": "",
				"undo": func() -> void: enc.add_effect(MapEffect.from_dict(back))}
		"set_temp_hp": return _creature_change(args, func(c: CreatureState) -> String:
			enc.set_temp_hp(c.id, maxi(0, int(args.get("amount", 0))))
			return "")
		"whisper":
			var c := enc.get_creature(str(args.get("creature_id", "")))
			if c == null or not c.is_player:
				return _err("Whispers go to players' characters.")
			var text := str(args.get("text", "")).strip_edges()
			if text == "":
				return _err("Nothing to whisper.")
			return _ok({"sent": true}) if whisper_phone.call(c, text) else _err("%s's player has no phone connected: tell the DM." % c.name)
		"remember":
			var line := " ".join(str(args.get("text", "")).split("\n", false)).strip_edges()
			if line == "":
				return _err("Nothing to remember.")
			return _ok({"noted": true}) if remember_note.call(line) else _err("No campaign is open: it only stays in this conversation.")
		"show_read_aloud":
			var i := int(args.get("index", 0))
			var text := str(read_aloud_text.call(i)).strip_edges()
			var shown := bool(show_text.call(i))
			if text == "" and not shown:
				return _err("There is no read-aloud text %d." % i)
			var spoken := text != "" and bool(speak_text.call(text))
			if not shown and not spoken:
				return _err(("Read-aloud %d could not reach the table (the phones are not on and speech is off): "
					+ "narrate it yourself.") % i)
			read_done.call(i)
			return _ok({"shown": shown, "spoken": spoken, "note": "The table heard it word for word. Do not repeat "
				+ "it: go on from where it ends." if spoken else "It is on the phones and the TV: read it out yourself."})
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
		"go_to_next_encounter":
			if enc.initiative.in_combat:
				return _err("Combat is still going: end it first.")
			if str(next_title.call()) == "":
				return _err("There is no next encounter in the campaign.")
			var r: Dictionary = next_encounter.call(str(args.get("summary", "")).strip_edges())
			return _ok({"opening": next_title.call()}) if r.get("ok", false) else _err(str(r.get("error", "Cannot go on.")))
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
		if Buffs.text(c) != "":
			d["buffs"] = Buffs.text(c)   # already counted in the attacks and saves rolled here
			d["ac"] = Buffs.ac(c)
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
		"covered_cells": enc.hidden.size(), "wall_cells": enc.walls.size()}
	if not enc.effects.is_empty():
		out["areas"] = enc.effects.map(func(e: MapEffect) -> Dictionary:
			var c := e.get_center()
			return {"id": e.id, "name": e.name, "shape": e.shape, "center": [snappedf(c.x, 0.5), snappedf(c.y, 0.5)],
				"size_ft": e.radius * GridGeometry.FEET_PER_CELL})
	var ini := enc.initiative
	if ini.in_combat:
		out["combat"] = {"round": ini.round_number, "turn": _name_of(ini.active_id),
			"order": ini.combatants.map(func(c: CreatureState) -> String:
				return "%s (%s)" % [c.name, str(int(c.initiative)) if c.initiative_rolled else "no roll"])}
	return out


## Who the player characters on the table are, for the prompt.
func party() -> Array:
	var out := []
	for c in enc.creatures:
		var d: Dictionary = character_info.call(c) if c.is_player else {}
		if not d.is_empty():
			out.append(d)
	return out


func recent_log(count: int) -> Array:
	var all := enc.log.get_entries().filter(func(e: Dictionary) -> bool:
		return not bool((e["data"] as Dictionary).get(TableHistory.UNDONE, false)))
	var out := []
	for e in all.slice(maxi(0, all.size() - count)):
		out.append("%s: %s" % [e.get("type", ""), e.get("text", "")])
	return out


func _monster_attack(args: Dictionary) -> Dictionary:
	var a := enc.get_creature(str(args.get("attacker_id", "")))
	var t := enc.get_creature(str(args.get("target_id", "")))
	if a == null or t == null:
		return _err("Unknown attacker or target id: call look_at_table.")
	var undo := _undo_for([t.id])
	var r := rules.attack(a, t, str(args.get("attack", "")), int(args.get("count", 0)), str(args.get("mode", "")))
	if not r["ok"]:
		return _err(str(r["error"]))
	r.erase("ok")
	r.erase("error")
	r["target"] = _brief(t)
	return {"ok": true, "result": r, "error": "", "undo": undo}


func _save_attack(args: Dictionary) -> Dictionary:
	var a := enc.get_creature(str(args.get("attacker_id", "")))
	if a == null:
		return _err("Unknown attacker id.")
	var targets := []
	for id: String in _ids_of(args, "target_ids"):
		var c := enc.get_creature(id)
		if c == null:
			return _err("Unknown target id %s." % id)
		targets.append(c)
	var undo := _undo_for(targets.map(func(c: CreatureState) -> String: return c.id))
	var r := rules.save_attack(a, targets, str(args.get("attack", "")))
	if not r["ok"]:
		return _err(str(r["error"]))
	r.erase("ok")
	r.erase("error")
	return {"ok": true, "result": r, "error": "", "undo": undo}


func _place_effect(args: Dictionary) -> Dictionary:
	var shape := str(args.get("shape", "circle"))
	if not shape in MapEffect.SHAPES:
		return _err("Unknown shape %s." % shape)
	var r := maxi(1, roundi(float(args.get("size_ft", 5)) / GridGeometry.FEET_PER_CELL))
	var at := Vector2(int(args.get("col", 0)), int(args.get("row", 0))) + Vector2(0.5, 0.5)
	var e := MapEffect.create(str(args.get("name", "Area")).strip_edges().left(60), shape, MapEffect.snapped_center(shape, r, at), r,
		"#ff4500", 0.35, "", float(args.get("direction_deg", 0)))
	if not enc.add_effect(e):
		return _err("Could not place it.")
	var id := e.id
	return {"ok": true, "result": {"effect_id": id, "creatures_inside": enc.creatures_in_effect(id).map(func(c: CreatureState) -> String: return c.name)},
		"error": "", "undo": func() -> void: enc.remove_effect(id)}


## Why [param c] cannot walk to [param cell] ("" = it can): walls and creatures in the way, and in combat its speed.
func _path_problem(c: CreatureState, cell: Vector2i, dash: bool) -> String:
	if enc.geometry == null:
		return ""
	var budget := 9999
	if enc.initiative.in_combat:
		budget = c.speed * (2 if dash else 1)
	var pf := enc.make_pathfinder(c.id)
	pf.compute(c.position, budget)
	if pf.can_end_at(cell):
		return ""
	pf.compute(c.position, 9999)
	var cost := pf.cost_to(cell) if pf.can_end_at(cell) else -1
	if cost > budget and enc.initiative.in_combat:
		return "%s cannot get there this turn: %d ft away, speed %d ft%s." % [c.name, cost, c.speed, "" if dash else " (dash doubles it)"]
	return "%s cannot get to (%d, %d): walls or other creatures are in the way, or the space is taken." % [c.name, cell.x, cell.y]


## Puts back what the given creatures were (HP, conditions, cell, ...).
func _undo_for(ids: Array) -> Callable:
	var before := {}
	for id: String in ids:
		var c := enc.get_creature(id)
		if c != null:
			before[id] = c.to_dict()
	return func() -> void:
		for id: String in before:
			if enc.get_creature(id) != null:
				var back := {}
				for k in ["hp", "hp_temp", "conditions", "is_visible", "position", "initiative", "death_saves"]:
					back[k] = before[id][k]
				enc.update_creature(id, back, &"dm")


func _effect_name(id: String) -> String:
	var e := enc.get_effect(id) if enc != null else null
	return e.name if e != null else id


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
	return _ids_of(args, "creature_ids")


static func _ids_of(args: Dictionary, key: String) -> Array:
	var v: Variant = args.get(key, [])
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
