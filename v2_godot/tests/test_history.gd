extends "res://tests/lib/assertions.gd"

## TableHistory through the Session: every kind of change there and back (creatures, areas, walls, cover, the fight, what
## a turn spent, character files), a spell cast + placed + resolved as one step, conflicts, the log and the files.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const FOREST_MAP := "Forest/Witchs Herbgarden - 32x22.jpg"

var S: Node
var H: TableHistory
var E: EncounterState
var lib := ""
var mira := ""
var pc: CreatureState


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	S = root.get_node("Session")
	reset_sandbox()
	_setup()
	_test_every_kind()
	_test_fight()
	_test_concentration()
	_test_spell_is_one_step()
	_test_character()
	_test_character_removed()
	_test_steps_and_conflicts()
	await _test_frame()
	_test_files()
	_test_agent()
	S.end_encounter()
	check(not H.can_undo() and H.undo()["ok"] == false, "a closed table has nothing to undo")
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _setup() -> void:
	S.end_encounter()
	var base := Fixture.build(self, "history", false)
	lib = base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	var cfg: Dictionary = JsonCodec.parse(read_text(lib.path_join("Forest/config.json")))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	ConfigManager.write_json_atomic(lib.path_join("Forest/config.json"), cfg)
	var rec := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "sprite": "Elf_Cleric2.png", "species": "elf",
		"lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1}, "class": "wizard",
		"subclass": "evoker", "level": 5, "scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}},
		RulesDB.load_ruleset("srd-5.2.1"))
	rec["state"]["updated"] = CharacterStore.now_iso()
	mira = str(CharacterStore.create(rec).get("id", ""))
	S.start_encounter(lib.path_join(FOREST_MAP), Vector2i.ZERO, [], [], true)
	check(not S.history.can_undo(), "opening a map is no step")
	S.resolve_character_edits(false)
	E = S.encounter
	H = S.history
	pc = S.characters.creature_for(mira)
	check(pc != null, "Mira is on the table")
	var gob := CreatureState.create("Goblin", 7)
	gob.id = "gob"
	gob.position = Vector2i(5, 5)
	E.add_creature(gob)
	var orc := CreatureState.create("Orc", 15)
	orc.id = "orc"
	orc.position = Vector2i(8, 5)
	E.add_creature(orc)
	H.rebase()


## The whole table without what an undo may differ in: order, log, file stamps.
func _table() -> Dictionary:
	S.flush_save()
	var cs := {}
	for c in E.creatures:
		cs[c.id] = c.to_dict()
	var es := {}
	for e in E.effects:
		es[e.id] = e.to_dict()
	var rec: Dictionary = (S.characters.live_record(mira) as Dictionary).duplicate(true)
	for k: String in ["rev", "links"]:
		rec.erase(k)
	for k: String in ["updated", "from"]:
		(rec["state"] as Dictionary).erase(k)
	return {"creatures": cs, "effects": es, "walls": E.walls.duplicate(), "hidden": E.hidden.duplicate(), "combat": E.combat_state(), "order": E.initiative.combatants.map(func(c: CreatureState) -> String: return c.id),
		"turns": S.turns.spent_state(), "casts": S.spells.turn_casts(), "record": rec, "links": S.characters.links.duplicate()}


## [param act] is one step; undo gives the table before, redo the one after, undo again the one before.
func _there_and_back(what: String, act: Callable, label: String = "", expected_steps: int = 1) -> void:
	H.settle()
	var before := _table()
	var n := H.steps(100).size()
	act.call()
	H.settle()
	var after := _table()
	check(before != after, "%s: changes the table" % what)
	check_eq(H.steps(100).size() - n, expected_steps, "%s: %d step" % [what, expected_steps])
	if label != "":
		check(H.undo_label().contains(label), "%s: named \"%s\"" % [what, H.undo_label()])
	for i in expected_steps:
		var r := H.undo()
		check(r["ok"] and (r["missed"] as PackedStringArray).is_empty(), "%s: undone %s" % [what, r["missed"]])
	_same_table(before, "%s: as before" % what)
	for i in expected_steps:
		H.redo()
	_same_table(after, "%s: redone" % what)
	for i in expected_steps:
		H.undo()
	_same_table(before, "%s: undone again" % what)


func _same_table(want: Dictionary, what: String) -> void:
	var diff := deep_diff(_table(), want)
	check(diff.is_empty(), "%s%s" % [what, "" if diff.is_empty() else ": " + "; ".join(diff.slice(0, 5))])


func _test_every_kind() -> void:
	section("every kind of change")
	_there_and_back("damage", func() -> void: E.damage("orc", 4), "Orc takes 4 damage")
	_there_and_back("a kill", func() -> void: E.damage("gob", 50), "Goblin takes 50 damage")
	_there_and_back("a character down", func() -> void: E.damage(pc.id, pc.hp), "Mira takes")
	_there_and_back("temp HP", func() -> void: E.set_temp_hp("orc", 5))
	_there_and_back("a condition", func() -> void: E.set_condition("gob", "Prone", true), "Goblin gained Prone")
	_there_and_back("a buff", func() -> void: Buffs.add(E, E.get_creature("orc"), "bless", {"name": "Bless"}))
	_there_and_back("a move", func() -> void: E.move_creature("gob", Vector2i(6, 7)), "Goblin moves")
	_there_and_back("a turn of the figure", func() -> void: E.turn_creature("gob", 45.0), "Goblin turned")
	_there_and_back("hiding", func() -> void: E.set_visible("gob", false))
	_there_and_back("an edit", func() -> void: E.update_creature("gob", {"name": "Gobbo", "ac": 17, "my_key": [1]}))
	_there_and_back("adding", func() -> void: E.add_creature(CreatureState.create("Wolf", 11)), "Wolf added")
	_there_and_back("removing", func() -> void: E.remove_creature("orc"), "Orc removed")
	_there_and_back("out of the initiative", func() -> void: E.set_in_initiative("orc", false))
	_there_and_back("an initiative", func() -> void: E.set_initiative("orc", 12))
	_there_and_back("an area", func() -> void: E.add_effect(MapEffect.create("Fog", "circle", Vector2(4, 4), 3)))
	var fog := MapEffect.create("Fire", "circle", Vector2(9, 9), 2)
	E.add_effect(fog)
	_there_and_back("an area's size", func() -> void: E.update_effect(fog.id, {"radius": 5}))
	_there_and_back("an area gone", func() -> void: E.remove_effect(fog.id))
	_there_and_back("walls", func() -> void: E.paint_walls([Vector2i(1, 1), Vector2i(1, 2)], true), "2 wall cells")
	_there_and_back("a single wall", func() -> void: E.set_wall(Vector2i(3, 1), true), "1 wall cell")
	_there_and_back("cover", func() -> void: S.hidden_areas.cover_all(), "Cover:")
	S.hidden_areas.cover_all()
	_there_and_back("a move that uncovers", func() -> void: E.move_creature(pc.id, pc.position + Vector2i(6, 6)))
	S.hidden_areas.reveal_all()
	H.settle()


func _test_fight() -> void:
	section("the fight")
	E.set_initiative(pc.id, 20)
	E.set_initiative("gob", 10)
	E.set_initiative("orc", 5)
	E.set_visible("gob", false)
	E.set_visible("orc", false)
	E.set_in_initiative("orc", false)
	_there_and_back("starting", E.start_combat, "Combat started")
	E.start_combat()
	check_eq([E.get_creature("gob").is_visible, E.get_creature("orc").is_visible], [true, false],
		"a hidden monster in the initiative is shown, one outside it stays hidden")
	E.set_in_initiative("orc", true)
	check(E.get_creature("orc").is_visible, "joining the fight shows it")
	E.set_visible("orc", false)
	E.next_turn()
	E.prev_turn()
	check(not E.get_creature("orc").is_visible, "hidden by the DM during the fight: stays hidden")
	E.set_visible("orc", true)
	check_eq(E.initiative.active_id, pc.id, "Mira acts first")
	_there_and_back("a move costs movement", func() -> void: E.move_creature(pc.id, pc.position + Vector2i(1, 0)))
	_there_and_back("an attack", func() -> void:
		E.log_event("attack", "Mira hits Goblin", {"id": pc.id, "count": 1})
		E.damage("gob", 3), "Mira hits Goblin")
	_there_and_back("a miss still spends the action", func() -> void: E.log_event("attack", "Mira misses", {"id": pc.id}), "Mira misses")
	_there_and_back("a pip", func() -> void: S.turns.set_spent(pc.id, TurnEconomy.BONUS, true), "Mira's actions")
	E.move_creature(pc.id, pc.position + Vector2i(1, 0))
	var moved: int = S.turns.state_of(pc.id)["moved"]
	_there_and_back("the next turn", E.next_turn, "turn (Round 1)")
	check(moved > 0 and S.turns.state_of(pc.id)["moved"] == moved, "back on Mira's turn: her spent movement is still spent")
	_there_and_back("the acting creature removed", func() -> void: E.remove_creature(E.initiative.active_id))
	pc = S.characters.creature_for(mira) # a creature that came back is a new object
	E.next_turn()
	_there_and_back("the acting monster removed", func() -> void: E.remove_creature(E.initiative.active_id))
	var buff := {"name": "Bless", "ends_round": 2}
	Buffs.add(E, E.get_creature("orc"), "bless", buff)
	E.next_turn()
	_there_and_back("a round ends a spell", E.next_turn)
	check_eq(Buffs.list(E.get_creature("orc")).size(), 1, "the ended spell is back")
	_there_and_back("the end", E.end_combat, "Combat ended")
	E.end_combat()
	H.settle()


func _test_concentration() -> void:
	section("Concentration")
	var opt := {"kind": "slot", "level": 1}
	_there_and_back("a cast spends its slot", func() -> void:
		S.spells.cast({"character_id": mira, "spell": "detect-magic", "option": opt}), "Mira casts Detect Magic")
	S.spells.cast({"character_id": mira, "spell": "detect-magic", "option": opt})
	check(pc.has_condition("Concentrating"), "Mira concentrates")
	_there_and_back("dropping to 0 HP ends it", func() -> void: E.damage(pc.id, pc.hp))
	check(not SpellTracker.concentration_of(S.characters.record(mira)).is_empty(), "her file has the spell again")
	_there_and_back("another spell replaces it", func() -> void:
		S.spells.cast({"character_id": mira, "spell": "web", "option": {"kind": "slot", "level": 2}}))
	S.spells.end_concentration(pc.id)
	check(SpellTracker.concentration_of(S.characters.record(mira)).is_empty(), "ending it still works after the undo")
	H.settle()


func _test_spell_is_one_step() -> void:
	section("cast, placed, resolved: one step")
	_there_and_back("a Fireball on two", func() -> void:
		var r: Dictionary = S.spells.cast({"character_id": mira, "spell": "fireball", "option": {"kind": "slot", "level": 3}})
		var tag := TableHistory.cast_tag(r["info"])
		H.tag(tag)
		H.settle()
		var area: MapEffect = r["effect"]
		area.set_center(Vector2(6, 6))
		E.add_effect(area)
		H.settle()
		S.spells.apply_resolve(area.id, [{"id": "gob", "amount": 20}, {"id": "orc", "amount": 10}], "Fireball: 20", true)
		H.tag(tag, true), "Mira casts Fireball")
	H.redo()
	E.damage("orc", 1)
	H.settle()
	H.undo()
	check_eq(E.get_creature("orc").hp, 5, "what comes after the spell is its own step")
	H.undo()
	check_eq([E.get_creature("orc").hp, S.characters.record(mira)["state"]["slots_used"][2]], [15, 0], "the spell and its slot go together")


func _test_character() -> void:
	section("character files")
	_there_and_back("a resource", func() -> void:
		S.characters.edit(mira, func(r: Dictionary) -> Dictionary:
			r["state"]["resources_used"] = {"arcane-recovery": 1}
			return r, "Mira uses Arcane Recovery"), "Arcane Recovery")
	_there_and_back("a quiet edit", func() -> void:
		S.characters.edit(mira, func(r: Dictionary) -> Dictionary:
			r["notes"] = "secret"
			return r, "", "edit", true), "Mira changed")
	_there_and_back("AC typed on the token", func() -> void: E.update_creature(pc.id, {"ac": 19}))
	_there_and_back("Exhaustion lowers the speed", func() -> void: E.set_condition(pc.id, "Exhaustion", true))
	_there_and_back("a level", func() -> void:
		S.characters.edit(mira, func(r: Dictionary) -> Dictionary:
			r["classes"][0]["level"] = 6
			return r, "Mira reaches level 6"), "level 6")


func _test_character_removed() -> void:
	section("a character taken off the map")
	E.damage(pc.id, 5)
	H.settle()
	var hp := pc.hp
	var id := pc.id
	_there_and_back("removing Mira", func() -> void: E.remove_creature(id), "Mira removed")
	pc = S.characters.creature_for(mira)
	check(pc != null and pc.id == id and pc.hp == hp, "back on the map she is linked to her character")
	E.damage(id, 1)
	S.flush_save()
	check_eq(int(CharacterStore.load_record(mira)["data"]["state"]["hp"]), hp - 1, "and her file follows again")


func _test_steps_and_conflicts() -> void:
	section("steps")
	H.clear()
	E.damage("orc", 1)
	H.settle()
	E.damage("orc", 2)
	H.settle()
	E.set_condition("orc", "Prone", true)
	H.settle()
	var hp := E.get_creature("orc").hp
	check_eq(H.steps().map(func(s: Dictionary) -> int: return s["id"]).size(), 3, "three steps")
	check_eq(H.undo_to(int(H.steps()[1]["id"])), 2, "undo back to the second")
	check_eq([E.get_creature("orc").hp, E.get_creature("orc").has_condition("Prone")], [hp + 2, false], "both are gone")
	check(H.can_redo(), "they can be done again")
	E.move_creature("orc", Vector2i(9, 9))
	H.settle()
	check(not H.can_redo(), "a new change ends the redo")
	E.roll_dice("1d20")
	check_eq(H.settle(), 0, "a dice roll is no step")
	# another program changed the orc: only what still stands goes back
	E.damage("orc", 3)
	E.set_condition("orc", "Blinded", true)
	H.settle()
	E.get_creature("orc").set_hp(2)
	H.rebase()
	var r := H.undo()
	check_eq([r["missed"], E.get_creature("orc").hp, E.get_creature("orc").has_condition("Blinded")],
		[PackedStringArray(["Orc"]), 2, false], "a value changed since stays, the rest goes back")
	section("the log")
	E.set_hp("gob", 7)
	H.settle()
	E.damage("gob", 50)
	H.settle()
	H.undo()
	var log := E.log.get_entries()
	check(str(log[-1]["text"]).begins_with("Undone: Goblin takes 50 damage"), "the log says so: %s" % log[-1]["text"])
	check(not (CampaignSummary.build(log, [E.get_creature("gob").to_dict()], log[-1]["t"] - 0.5)["defeated"] as Array).has("Goblin"),
		"an undone kill is not in the summary")
	H.redo()
	check(E.get_creature("gob").is_dead(), "redone: dead")
	H.undo()


func _test_frame() -> void:
	section("one frame is one step")
	H.clear()
	E.damage("orc", 1)
	E.set_condition("orc", "Prone", false)
	E.move_creature("gob", Vector2i(12, 12))
	check(H.can_undo(), "undo is offered at once")
	await process_frame
	await process_frame
	check_eq(H.steps().size(), 1, "one step")
	S.flush_save()
	check_eq(H.steps().size(), 1, "saving makes no step")


func _test_files() -> void:
	section("the saved files")
	H.settle()
	S.flush_save()
	var path := lib.path_join("Forest/config.json")
	var before: Dictionary = JsonCodec.parse(read_text(path))["data"]
	E.remove_creature("orc")
	E.paint_walls([Vector2i(2, 9)], true)
	E.damage(pc.id, 2)
	H.settle()
	S.flush_save()
	H.undo()
	S.flush_save()
	var after: Dictionary = JsonCodec.parse(read_text(path))["data"]
	for cfg: Dictionary in [before, after]:
		cfg.erase("combat_log")
		(cfg["creatures"] as Array).sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["id"]) < str(b["id"]))
	var diff := deep_diff(after, before)
	check(diff.is_empty(), "config.json is as before %s" % "; ".join(diff.slice(0, 5)))
	check_eq(int(CharacterStore.load_record(mira)["data"]["state"]["hp"]), pc.hp, "so is the character's file")


func _test_agent() -> void:
	section("the AI DM's changes")
	H.clear()
	var agent := DmAgent.new()
	agent.tools = DmTools.new(E)
	agent.history_steps = H
	var hp := E.get_creature("orc").hp
	var entry := agent._add(&"action", "Orc takes 1", "pending")
	agent._run("damage", {"creature_id": "orc", "amount": 1}, entry)
	check_eq([H.steps().size(), E.get_creature("orc").hp], [1, hp - 1], "its action is a step")
	H.undo()
	check_eq([entry["status"], agent.can_undo(), E.get_creature("orc").hp], ["undone", false, hp], "↶ marks it undone in the panel")
	check(str(agent.history[-1]).contains("The DM undid"), "the brain hears it")
	H.redo()
	check_eq([entry["status"], agent.can_undo()], ["done", true], "↷ brings it back")
	agent.undo_last()
	check_eq([entry["status"], E.get_creature("orc").hp, H.can_redo()], ["undone", hp, true], "its own Undo is the table's")
	H.redo()
	E.move_creature("gob", Vector2i(13, 13))
	H.settle()
	agent.undo_last()
	H.settle()
	check_eq([entry["status"], E.get_creature("orc").hp, E.get_creature("gob").position], ["undone", hp, Vector2i(13, 13)],
		"also when something else came after")
	agent.free()
