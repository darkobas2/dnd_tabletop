extends "res://tests/lib/assertions.gd"

## The AI DM (Phase 1): DmTools on an encounter (the table as the model sees it, every action through EncounterState,
## undo), DmPrompt (instructions, the DM's own file, language, campaign secrets marked, the table), DmBrainGemini's
## answer parsing, and DmAgent's loop with a scripted brain: looking and narrating at once, other actions waiting for
## the DM's ✓ or ✕, the results going back to the brain, "DM:" lines kept from the players, undo and stop.


class FakeBrain:
	extends RefCounted
	var steps: Array = []
	var systems: PackedStringArray = []
	var seen: Array = []
	var cancelled := false

	func chat(system: String, contents: Array, _tools: Array) -> Dictionary:
		systems.append(system)
		seen.append(contents.duplicate(true))
		await Engine.get_main_loop().process_frame
		if steps.is_empty():
			return {"ok": true, "content": {"role": "model", "parts": [{"text": "…"}]}, "text": "…", "calls": []}
		var step: Dictionary = steps.pop_front()
		if step.has("fail"):
			return {"ok": false, "error": step["fail"]}
		var parts := []
		if step.has("text"):
			parts.append({"text": step["text"]})
		for c: Dictionary in step.get("calls", []):
			parts.append({"functionCall": c})
		return {"ok": true, "content": {"role": "model", "parts": parts}, "text": str(step.get("text", "")),
			"calls": step.get("calls", [])}

	func cancel() -> void:
		cancelled = true


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	OS.set_environment(ConfigManager.ASSETS_READONLY_ENV, "1")
	OS.unset_environment(GeminiHttp.ENV_KEY)
	_test_tools()
	_test_prompt()
	_test_parse()
	await _test_no_key()
	await _test_agent()
	await _test_rolls()
	_test_rules()
	await _test_voice()
	finish()


func _encounter() -> EncounterState:
	var enc := EncounterState.new()
	var pc := CreatureState.create("Mira", 20)
	pc.id = "mira"
	pc.is_player = true
	pc.position = Vector2i(2, 2)
	var gob := CreatureState.create("Goblin", 7)
	gob.id = "gob"
	gob.position = Vector2i(8, 2)
	gob.notes = "Flees at 3 HP."
	var boss := CreatureState.create("Hidden Boss", 30)
	boss.id = "boss"
	boss.position = Vector2i(15, 6)
	boss.is_visible = false
	enc.load_from_config({"creatures": [pc.to_dict(), gob.to_dict(), boss.to_dict()]})
	enc.dims = Vector2i(20, 10)
	enc.geometry = GridGeometry.new(20, Vector2(1000, 500))
	return enc


func _test_tools() -> void:
	section("the table and the actions")
	var enc := _encounter()
	var t := DmTools.new(enc)
	var s := t.snapshot()
	check_eq(s["map_cells"], [20, 10], "the map size in cells")
	var by_id := {}
	for c: Dictionary in s["creatures"]:
		by_id[c["id"]] = c
	check(by_id["mira"]["side"] == "player" and by_id["gob"]["side"] == "foe", "sides: player, foe")
	check(by_id["boss"].get("hidden_from_players", false) and by_id["gob"]["dm_notes"] == "Flees at 3 HP.",
		"the model knows what is hidden and the monsters' notes")
	check(not by_id["mira"].has("dm_notes"), "no notes for the players' characters")
	var names := DmTools.declarations().map(func(d: Dictionary) -> String: return d["name"])
	check("damage" in names and "reveal_area" in names and "narrate" in names, "the declarations list the actions")

	check_eq(t.describe("damage", {"creature_id": "gob", "amount": 5}), "⚔ 5 damage to Goblin", "a line for the DM")
	var r := t.run("damage", {"creature_id": "gob", "amount": 5})
	check(r["ok"] and enc.get_creature("gob").hp == 2, "damage goes through the encounter")
	check(enc.log.get_entries().back()["text"].begins_with("Goblin takes 5 damage"), "and is logged")
	(r["undo"] as Callable).call()
	check_eq(enc.get_creature("gob").hp, 7, "undo puts the HP back")
	check(not t.run("damage", {"creature_id": "nobody", "amount": 5})["ok"], "an unknown id is refused")
	check(t.run("set_condition", {"creature_id": "gob", "condition": "prone", "on": true})["ok"]
		and enc.get_creature("gob").conditions.has("Prone"), "a condition by its name in any case")
	check(not t.run("set_condition", {"creature_id": "gob", "condition": "sleepy", "on": true})["ok"], "an unknown condition is refused")
	check(t.run("move_creature", {"creature_id": "gob", "col": 9, "row": 3})["ok"] and enc.get_creature("gob").position == Vector2i(9, 3),
		"a move")
	check(not t.run("move_creature", {"creature_id": "gob", "col": 99, "row": 3})["ok"], "off the map is refused")
	check(t.run("show_creature", {"creature_id": "boss", "visible": true})["ok"] and enc.get_creature("boss").is_visible, "show a hidden creature")
	var roll := t.run("roll_dice", {"expression": "2d6+3"})
	check(roll["ok"] and int(roll["result"]["total"]) >= 5 and int(roll["result"]["total"]) <= 15, "a roll")
	check(not t.run("roll_dice", {"expression": "banana"})["ok"], "bad dice are refused")

	enc.paint_hidden(enc.all_cells(), true)
	var rv := t.run("reveal_area", {"col": 2, "row": 2, "radius_ft": 10})
	check(rv["ok"] and int(rv["result"]["uncovered_cells"]) > 0 and not enc.is_hidden(Vector2i(2, 2)), "reveal around a cell")
	(rv["undo"] as Callable).call()
	check(enc.is_hidden(Vector2i(2, 2)), "undo covers it again")

	var sc := t.run("start_combat", {})
	check(sc["ok"] and enc.initiative.in_combat and "Mira" in sc["result"]["players_without_initiative"], "combat starts; Mira still has to roll")
	check(t.snapshot().has("combat"), "the table shows the combat")
	check(t.run("set_initiative", {"creature_id": "mira", "value": 18})["ok"], "her roll entered")
	check(t.run("next_turn", {})["ok"], "next turn")
	check(t.run("end_combat", {})["ok"] and not enc.initiative.in_combat, "combat ends")
	check(not t.run("end_combat", {})["ok"], "ending it twice is refused")


func _test_prompt() -> void:
	section("the prompt")
	var base := sandbox_abs("base")
	ConfigManager.base_dir_override = base
	var campaign := {"title": "X Marks", "chapter": "Ixalan",
		"encounter": {"title": "Night Terror", "read_aloud": [{"title": "Temple", "text": "Vines cover the steps."}],
			"notes": "The werewolf is Mavren.", "milestone": "Reach the temple"}}
	var p := DmPrompt.build("sl", campaign, {"creatures": []})
	check(p.contains("co-DM") and p.contains("Never act, roll or decide for a player character"), "the instructions")
	check(p.contains("Speak Slovenian"), "the table's language")
	check(p.contains("## Read-aloud 0: Temple\nVines cover the steps.") and p.contains("## DM notes (secret)\nThe werewolf is Mavren."), "read-aloud texts, notes marked secret")
	check(p.contains("Goal (milestone): Reach the temple") and p.contains("# The table now\n{\"creatures\":[]}"), "the goal and the table")
	check(not DmPrompt.build("en", {}, {}).contains("# The campaign"), "no campaign: no campaign section")
	check(p.contains("This table plays the 2024 rules (SRD 5.2.1)") and p.contains("## Surprise and starting combat"),
		"the core rules and which rules the table plays")
	check(DmPrompt.build("en", {"ruleset": "srd-5.1"}, {}).contains("the 2014 rules (SRD 5.1)"), "a 2014 campaign says so")
	write_text(DmPrompt.own_path(), "You are a grumpy dwarf DM.")
	check(DmPrompt.build("en", {}, {}).begins_with("You are a grumpy dwarf DM."), "the DM's own instructions win")
	ConfigManager.base_dir_override = ""


func _test_parse() -> void:
	section("Gemini's answer")
	var r := DmBrainGemini.parse({"candidates": [{"content": {"role": "model", "parts": [
		{"text": "thinking…", "thought": true},
		{"text": "The goblin snarls."},
		{"functionCall": {"name": "damage", "args": {"creature_id": "mira", "amount": 4}}, "thoughtSignature": "abc"}]}}]})
	check(r["ok"] and r["text"] == "The goblin snarls.", "the text, without thoughts")
	check_eq(r["calls"], [{"name": "damage", "args": {"creature_id": "mira", "amount": 4}}], "the function call")
	check(((r["content"] as Dictionary)["parts"] as Array)[2].get("thoughtSignature") == "abc", "the content kept as sent (signatures)")
	check(not DmBrainGemini.parse({"promptFeedback": {"blockReason": "SAFETY"}})["ok"], "a blocked prompt is an error")


func _test_no_key() -> void:
	section("no key")
	var b := DmBrainGemini.new()
	root.add_child(b)
	var r: Dictionary = await b.chat("x", [], [])
	check(not r["ok"] and str(r["error"]).contains("API key"), "without a key it says so")
	b.queue_free()


func _test_agent() -> void:
	section("the loop")
	var enc := _encounter()
	var brain := FakeBrain.new()
	var agent := DmAgent.new()
	root.add_child(agent)
	agent.brain = brain
	agent.tools = DmTools.new(enc)
	agent.language = "sl"
	var spoken: PackedStringArray = []
	agent.said.connect(func(t: String) -> void: spoken.append(t))
	brain.steps = [
		{"calls": [{"name": "look_at_table", "args": {}}, {"name": "narrate", "args": {"text": "Goblin plane nate."}}]},
		{"text": "DM: Goblin ima prednost.", "calls": [{"name": "damage", "args": {"creature_id": "mira", "amount": 4}}]},
		{"text": "Mira zastoka."},
	]
	agent.send("Goblin napade Miro.")
	await _until(func() -> bool: return not agent.pending.is_empty())
	check_eq(spoken, PackedStringArray(["Goblin plane nate."]), "looking and narrating ran at once")
	check(enc.get_creature("mira").hp == 20, "the damage waits for the DM")
	check(agent.entries.any(func(e: Dictionary) -> bool: return e["kind"] == &"note" and e["text"] == "Goblin ima prednost."),
		"a DM: line is a note, not narration")
	check(not "DM: Goblin ima prednost." in spoken, "and is never spoken")
	agent.approve(int(agent.pending[0]["key"]))
	await _until(func() -> bool: return not agent.busy)
	check_eq(enc.get_creature("mira").hp, 16, "approved: the damage is dealt")
	check(spoken.has("Mira zastoka."), "the brain's answer after it")
	var responses: Array = brain.seen[1].back()["parts"]
	check(responses.size() == 2 and responses[0]["functionResponse"]["name"] == "look_at_table"
		and (responses[0]["functionResponse"]["response"] as Dictionary).has("creatures"), "the brain got the table back")
	check(brain.systems[0].contains("Speak Slovenian (slovenščina)") and brain.systems[0].contains("\"id\":\"mira\""),
		"each turn's prompt has the language and the table")
	check(brain.systems[2].contains("\"hp\":\"16/20\""), "and the table as it is now")
	check(agent.can_undo(), "the damage can be undone")
	agent.undo_last()
	check_eq(enc.get_creature("mira").hp, 20, "undone")

	section("rejected, careful mode, stop")
	brain.steps = [{"calls": [{"name": "damage", "args": {"creature_id": "gob", "amount": 3}}]}, {"text": "Prav."}]
	agent.send("Napadi goblina.")
	await _until(func() -> bool: return not agent.pending.is_empty())
	agent.reject(int(agent.pending[0]["key"]))
	await _until(func() -> bool: return not agent.busy)
	check(enc.get_creature("gob").hp == 7, "rejected: nothing happens")
	var back: Dictionary = brain.seen.back().back()["parts"][0]["functionResponse"]["response"]
	check(back.get("rejected", false), "the brain hears it was rejected")
	agent.auto_safe = false
	brain.steps = [{"calls": [{"name": "narrate", "args": {"text": "Tišina."}}]}]
	agent.send("Opiši sobo.")
	await _until(func() -> bool: return not agent.pending.is_empty())
	check(not spoken.has("Tišina."), "careful mode: narration waits too")
	agent.stop()
	await _until(func() -> bool: return not agent.busy)
	check(brain.cancelled and agent.pending.is_empty() and not spoken.has("Tišina."), "stop drops what waits")
	var tail: Dictionary = agent.history.back()
	check(tail["role"] == "user" and tail["parts"][0]["functionResponse"]["response"].get("rejected", false) == true
		or tail["parts"][0]["functionResponse"]["response"].get("cancelled", false) == true,
		"the stopped call still gets its answer (Gemini refuses a call without one)")

	section("call ids, a refused request")
	agent.auto_safe = true
	brain.steps = [{"calls": [{"name": "look_at_table", "args": {}, "id": "c-7"}]}, {"text": "Vidim."}]
	agent.send("Poglej.")
	await _until(func() -> bool: return not agent.busy)
	var fr: Dictionary = brain.seen.back().back()["parts"][0]["functionResponse"]
	check(fr.get("id") == "c-7", "the call's id comes back with its answer")
	var before := agent.history.size()
	brain.steps = [{"fail": "HTTP 400 INVALID_ARGUMENT: bad"}]
	agent.send("Še enkrat.")
	await _until(func() -> bool: return not agent.busy)
	check(agent.entries.back()["kind"] == &"error" and agent.history.size() == before + 1,
		"a refused request: the error shows, the conversation keeps only the DM's message")
	agent.queue_free()


func _test_rolls() -> void:
	section("asking the players to roll")
	var enc := _encounter()
	var teo := CreatureState.create("Teo", 12)
	teo.id = "teo"
	teo.is_player = true
	enc.add_creature(teo)
	var t := DmTools.new(enc)
	var asked := []
	t.ask_phone = func(c: CreatureState, spec: Dictionary) -> String:
		asked.append([c.id, spec])
		return "r-1" if c.id == "mira" else ""
	t.player_info = func(c: CreatureState) -> Dictionary: return {"passive_perception": 14 if c.id == "mira" else 11}
	var mira_row: Array = t.snapshot()["creatures"].filter(func(d: Dictionary) -> bool: return d["id"] == "mira")
	check(mira_row[0]["passive_perception"] == 14, "the table shows the players' passive Perception")
	check(DmTools.is_safe("ask_roll"), "asking for a roll needs no approval")
	check_eq(t.describe("ask_roll", {"creature_ids": ["mira", "teo"], "kind": "skill", "key": "perception", "dc": 13}),
		"🎲 Ask Mira, Teo: Perception (DC 13)", "its line")
	var r := t.run("ask_roll", {"creature_ids": ["mira", "teo"], "kind": "skill", "key": "Perception", "dc": 13})
	check(r["ok"] and r["result"]["asked_on_phones"] == ["Mira"] and r["result"]["ask_at_the_table"] == ["Teo"],
		"Mira is asked on her phone, Teo at the table")
	check(asked[0][1] == {"kind": "skill", "key": "perception", "dc": 13, "vis": "public", "show_dc": false}, "the request for the phone")
	check(t.run("ask_roll", {"creature_ids": ["mira"], "kind": "save", "key": "wisdom", "secret": true})["ok"]
		and asked.back()[1]["key"] == "WIS" and asked.back()[1]["vis"] == "dm", "a secret Wisdom save")
	check(not t.run("ask_roll", {"creature_ids": ["gob"], "kind": "skill", "key": "stealth"})["ok"], "monsters roll with roll_dice")
	check(not t.run("ask_roll", {"creature_ids": ["mira"], "kind": "skill", "key": "juggling"})["ok"], "an unknown skill is refused")

	var brain := FakeBrain.new()
	var agent := DmAgent.new()
	root.add_child(agent)
	agent.brain = brain
	agent.tools = t
	t.awaiting.clear()
	brain.steps = [{"calls": [{"name": "ask_roll", "args": {"creature_ids": ["mira"], "kind": "skill", "key": "perception", "dc": 13}}]},
		{"text": "Čakam."}, {"text": "Mira opazi sled."}]
	agent.send("Iščejo po sobi.")
	await _until(func() -> bool: return not agent.busy and brain.steps.size() == 1)
	check(t.awaiting.has("r-1"), "the request waits for the phone")
	enc.log_event("dice", "Mira: Perception 15 vs DC 13: success", {"rid": "r-1", "total": 15})
	await _until(func() -> bool: return brain.steps.is_empty() and not agent.busy)
	var last: Array = brain.seen.back()
	check(str(last.back()["parts"][0]["text"]).contains("Mira: Perception 15 vs DC 13: success"), "the phone's result goes to the brain by itself")
	check(agent.entries.any(func(e: Dictionary) -> bool: return e["kind"] == &"roll"), "and shows in the panel")
	agent.queue_free()


func _test_rules() -> void:
	section("stat blocks, attacks, saves, monsters, areas, moves")
	var enc := _encounter()
	var t := DmTools.new(enc)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	t.rules.rng = rng
	var d: Dictionary = t.run("creature_details", {"creature_id": "gob"})["result"]
	check(str(d.get("stat_block", "")).begins_with("Goblin") and str(d["attacks"]).contains("Scimitar"), "a goblin's stat block with its attacks")
	check(t.run("creature_details", {"creature_id": "mira"})["result"].has("note"), "a player's character: no stat block")

	check(not t.run("monster_attack", {"attacker_id": "gob", "target_id": "mira", "attack": "Scimitar"})["ok"],
		"out of reach: refused (the goblin is 6 squares away)")
	enc.move_creature("gob", Vector2i(3, 2))
	var hp0 := enc.get_creature("mira").hp
	var hit_any := false
	var r := {}
	for _i in 6:
		r = t.run("monster_attack", {"attacker_id": "gob", "target_id": "mira", "attack": "scimitar"})
		check(r["ok"], "an attack in reach rolls")
		if int(r["result"]["damage"]) > 0:
			hit_any = true
			break
	check(hit_any, "and one of them hits")
	check_eq(enc.get_creature("mira").hp, maxi(0, hp0 - int(r["result"]["damage"])), "its damage is dealt")
	check(enc.log.get_entries().any(func(e: Dictionary) -> bool: return e["type"] == "attack" and str(e["text"]).begins_with("Goblin: ") and str(e["text"]).contains("Mira")),
		"logged like the DM's attack dialog")
	(r["undo"] as Callable).call()
	check_eq(enc.get_creature("mira").hp, hp0, "undo heals it back")
	enc.set_condition("gob", "Poisoned", true)
	var poisoned := t.run("monster_attack", {"attacker_id": "gob", "target_id": "mira", "attack": "Scimitar"})
	check(str(poisoned["result"]["situation"]).contains("disadvantage"), "a poisoned goblin attacks with Disadvantage (%s)" % poisoned["result"]["situation"])
	enc.set_condition("gob", "Poisoned", false)
	check(not t.run("monster_attack", {"attacker_id": "gob", "target_id": "mira", "attack": "Fireball"})["ok"], "an attack it does not have")

	var saves: Array = t.run("monster_saves", {"creature_ids": ["gob"], "ability": "DEX", "dc": 12})["result"]["saves"]
	check(saves.size() == 1 and saves[0]["bonus_known"], "a monster's save with its stat block bonus")
	check(not t.run("monster_saves", {"creature_ids": ["mira"], "ability": "DEX", "dc": 12})["ok"], "players save with ask_roll")
	var fb: Array = t.run("look_up_rule", {"query": "fireball"})["result"]["found"]
	check(fb[0]["kind"] == "spell" and str(fb[0]["text"]).contains("Dexterity") and str(fb[0]["text"]).contains("Level 3"), "Fireball's rules text")
	var gr: Array = t.run("look_up_rule", {"query": "Grappled"})["result"]["found"]
	check(gr[0]["kind"] == "condition", "a condition")
	var su: Array = t.run("look_up_rule", {"query": "surprise"})["result"]["found"]
	check(su[0]["kind"] == "core rules" and str(su[0]["text"]).contains("passive Perception"), "a core rule: surprise")
	check(not t.run("look_up_rule", {"query": "zzzzqq"})["ok"], "nothing found: says so")
	check(DmTools.is_read("look_up_rule"), "looking up only reads")
	var st: Array = t.run("monster_checks", {"creature_ids": ["gob"], "check": "Stealth"})["result"]["checks"]
	check(st.size() == 1 and int(st[0]["bonus"]) == 6 and st[0]["stat_block"], "a goblin's Stealth with its stat block's +6")
	check(enc.log.get_entries().back()["data"].get("vis") == "dm", "rolled secretly (for the DM only)")
	var str_c: Array = t.run("monster_checks", {"creature_ids": ["gob"], "check": "STR"})["result"]["checks"]
	check(int(str_c[0]["bonus"]) == -1, "a plain Strength check: its ability modifier (-1)")
	check(not t.run("monster_checks", {"creature_ids": ["gob"], "check": "juggling"})["ok"], "an unknown check is refused")
	check(not t.run("monster_checks", {"creature_ids": ["mira"], "check": "stealth"})["ok"], "players roll with ask_roll")

	var add := t.run("add_monster", {"monster": "Wolf", "col": 10, "row": 5, "count": 2, "hidden": true})
	check(add["ok"] and add["result"]["added"] == ["Wolf 1", "Wolf 2"], "two wolves come (%s)" % [add["result"].get("added")])
	var wolves: Array = add["result"]["ids"]
	var w1 := enc.get_creature(wolves[0])
	var w2 := enc.get_creature(wolves[1])
	check(w1.position != w2.position and not w1.is_visible and w1.hp_max > 1, "on their own cells, hidden, with the stat block's HP")
	check(not t.rules.details(w1).is_empty(), "linked to their stat block")
	(add["undo"] as Callable).call()
	check(enc.get_creature(wolves[0]) == null, "undo takes them away")
	check(not t.run("add_monster", {"monster": "Snorkelwump", "col": 1, "row": 1})["ok"], "an unknown monster is refused")
	var drag := t.run("add_monster", {"monster": "Adult Black Dragon", "col": 12, "row": 1})
	check(drag["ok"], "a dragon")
	var dragon_id: String = drag["result"]["ids"][0]
	var breath := t.run("save_attack", {"attacker_id": dragon_id, "attack": "Acid Breath", "target_ids": ["gob", "mira"]})
	check(breath["ok"] and int(breath["result"]["dc"]) == 18 and breath["result"]["ability"] == "DEX", "a breath weapon with the stat block's DC 18 DEX")
	var to_roll: Array = breath["result"]["players_to_roll"]
	check(to_roll.size() == 1 and to_roll[0]["name"] == "Mira" and int(to_roll[0]["damage_if_saved"]) == int(to_roll[0]["damage_if_failed"]) / 2,
		"Mira rolls her own save; her damage either way")
	check(str(breath["result"]["text"]).contains("Goblin"), "the goblin's save is rolled")
	check(not t.run("monster_attack", {"attacker_id": dragon_id, "target_id": "mira", "attack": "Acid Breath"})["ok"], "a save action is not an attack roll")

	var rm := t.run("remove_creature", {"creature_id": "gob"})
	check(rm["ok"] and enc.get_creature("gob") == null, "a creature removed")
	(rm["undo"] as Callable).call()
	check(enc.get_creature("gob") != null, "and back")

	var fx := t.run("place_effect", {"name": "Fog Cloud", "shape": "circle", "col": 2, "row": 2, "size_ft": 10})
	check(fx["ok"] and "Mira" in fx["result"]["creatures_inside"], "an area on the map, with who is inside")
	check((t.snapshot()["areas"] as Array).size() == 1, "the table lists it")
	var fid: String = fx["result"]["effect_id"]
	var rfx := t.run("remove_effect", {"effect_id": fid})
	check(rfx["ok"] and enc.effects.is_empty(), "removed")
	(rfx["undo"] as Callable).call()
	check(enc.effects.size() == 1, "and back")
	check(not t.run("place_effect", {"name": "x", "shape": "star", "col": 1, "row": 1, "size_ft": 5})["ok"], "an unknown shape")

	check(t.run("set_temp_hp", {"creature_id": "mira", "amount": 5})["ok"] and enc.get_creature("mira").hp_temp == 5, "temporary HP")

	enc.paint_walls([Vector2i(5, 0), Vector2i(5, 1), Vector2i(5, 2), Vector2i(5, 3), Vector2i(5, 4), Vector2i(5, 5),
		Vector2i(5, 6), Vector2i(5, 7), Vector2i(5, 8), Vector2i(5, 9)], true)
	check(not t.run("move_creature", {"creature_id": "gob", "col": 7, "row": 2})["ok"], "a wall across the map: no way through")
	enc.paint_walls([Vector2i(5, 0), Vector2i(5, 1), Vector2i(5, 2), Vector2i(5, 3), Vector2i(5, 4), Vector2i(5, 5),
		Vector2i(5, 6), Vector2i(5, 7), Vector2i(5, 8), Vector2i(5, 9)], false)
	enc.start_combat()
	var far := t.run("move_creature", {"creature_id": "gob", "col": 3, "row": 9})
	check(not far["ok"] and str(far["error"]).contains("this turn"), "in combat: not further than its speed (%s)" % far["error"])
	check(t.run("move_creature", {"creature_id": "gob", "col": 3, "row": 9, "dash": true})["ok"], "with Dash it gets there")

	var sent := []
	t.whisper_phone = func(c: CreatureState, text: String) -> bool:
		sent.append([c.name, text])
		return true
	check(t.run("whisper", {"creature_id": "mira", "text": "You hear a click."})["ok"] and sent == [["Mira", "You hear a click."]], "a whisper to Mira's phone")
	check(not t.run("whisper", {"creature_id": "gob", "text": "x"})["ok"], "not to a goblin")
	t.show_text = func(i: int) -> bool: return i == 0
	check(t.run("show_read_aloud", {"index": 0})["ok"] and not t.run("show_read_aloud", {"index": 3})["ok"], "a read-aloud text on the phones")
	for n in ["creature_details"]:
		check(DmTools.is_read(n), "%s only reads" % n)
	for n in ["monster_saves", "monster_checks", "whisper", "show_read_aloud"]:
		check(DmTools.is_safe(n) and not DmTools.is_read(n), "%s needs no approval" % n)
	for n in ["monster_attack", "save_attack", "add_monster", "remove_creature", "place_effect", "remove_effect", "set_temp_hp"]:
		check(not DmTools.is_safe(n), "%s waits for the DM" % n)
	var names := DmTools.declarations().map(func(x: Dictionary) -> String: return x["name"])
	for n in ["creature_details", "look_up_rule", "monster_attack", "save_attack", "monster_saves", "monster_checks", "add_monster", "remove_creature",
			"place_effect", "remove_effect", "set_temp_hp", "whisper", "show_read_aloud"]:
		check(n in names and t.describe(n, {}) != "", "%s is declared and described" % n)


func _test_voice() -> void:
	section("voice: the recording, speech, what the table said")
	var pcm := PackedByteArray()
	pcm.resize(48000 * 2 * 2)     # one second of 48 kHz stereo
	for i in 48000:
		var v := int(sin(i * TAU * 440.0 / 48000.0) * 10000.0)
		pcm.encode_s16(i * 4, v)
		pcm.encode_s16(i * 4 + 2, v)
	var wav := DmAudio.to_wav(pcm, 48000, true)
	check(wav.size() == 44 + 16000 * 2, "one second becomes 16 kHz mono (%d bytes)" % wav.size())
	check(wav.slice(0, 4).get_string_from_ascii() == "RIFF" and wav.slice(8, 12).get_string_from_ascii() == "WAVE"
		and wav.decode_u32(24) == 16000 and wav.decode_u16(22) == 1 and wav.decode_u32(40) == 32000, "a valid WAV header")
	var peak := 0
	for i in 16000:
		peak = maxi(peak, absi(wav.decode_s16(44 + i * 2)))
	check(peak > 8000 and peak <= 10000, "the sound kept its level (peak %d)" % peak)
	check(DmAudio.to_wav(PackedByteArray(), 48000, true).size() == 44, "silence: just the header")
	var floats := PackedFloat32Array()
	floats.resize(44100)
	for i in 44100:
		floats[i] = sin(i * TAU * 440.0 / 44100.0) * 0.5
	var fw := DmAudio.floats_to_wav(floats, 44100)
	check(fw.size() == 44 + 16000 * 2 and absi(DmAudio.wav_peak(fw) - 16383) < 600, "the microphone's samples become the same WAV (peak %d)" % DmAudio.wav_peak(fw))
	check(DmAudio.wav_peak(DmAudio.floats_to_wav(PackedFloat32Array([0.0, 0.0, 0.0]), 44100)) < DmVoice.MIN_PEAK, "silence is below the threshold: not sent")
	check(DmAgentPanel.meter(0.0) == "▯▯▯▯▯" and DmAgentPanel.meter(1.0) == "▮▮▮▮▮" and DmAgentPanel.meter(0.05) == "▮▮▯▯▯", "the level meter")

	var tb := DmVoice.transcribe_body(wav, "sl")
	var parts: Array = tb["contents"][0]["parts"]
	check(str(parts[0]["text"]).contains(DmVoice.NOTHING), "it is told never to guess")
	check(str(parts[0]["text"]).contains("Slovenian") and parts[1]["inlineData"]["mimeType"] == "audio/wav"
		and Marshalls.base64_to_raw(parts[1]["inlineData"]["data"]) == wav, "the clip goes to Gemini as WAV, in the table's language")
	var sb := DmVoice.speak_body("Goblin plane nate.", "Charon")
	check(sb["generationConfig"]["responseModalities"] == ["AUDIO"]
		and sb["generationConfig"]["speechConfig"]["voiceConfig"]["prebuiltVoiceConfig"]["voiceName"] == "Charon", "speech asked in the chosen voice")
	var spoken := DmVoice.parse_audio({"candidates": [{"content": {"parts": [{"inlineData": {"mimeType": "audio/L16;codec=pcm;rate=24000",
		"data": Marshalls.raw_to_base64(PackedByteArray([1, 2, 3, 4]))}}]}}]})
	check(spoken["ok"] and spoken["rate"] == 24000 and spoken["pcm"] == PackedByteArray([1, 2, 3, 4]), "the speech's PCM and rate")
	check(not DmVoice.parse_audio({"candidates": [{"content": {"parts": [{"text": "no"}]}}]})["ok"], "no audio: an error")
	check_eq(DmVoice.pick_tts([{"id": "gemini-flash-latest", "methods": ["generateContent"]},
		{"id": "gemini-9-pro-preview-tts", "methods": ["generateContent"]}, {"id": "gemini-9-flash-preview-tts", "methods": ["generateContent"]},
		{"id": "old-tts", "methods": ["predict"]}]), "gemini-9-flash-preview-tts", "a flash text-to-speech model is picked")
	check_eq(DmVoice.pick_tts([{"id": "gemini-flash-latest", "methods": ["generateContent"]}]), "", "none: empty")
	var v := DmVoice.new()
	root.add_child(v)
	check(not (await v.speak("x"))["ok"] and not (await v.transcribe(wav, "en"))["ok"], "without a key neither runs")
	v.queue_free()
	check(ProjectSettings.get_setting("audio/driver/enable_input", false), "microphone input is on for the project")

	var audio := DmAudio.new()
	root.add_child(audio)
	audio.play_pcm(PackedByteArray([0, 0, 0, 0]), 24000)
	audio.play_pcm(PackedByteArray([0, 0, 0, 0]), 24000)
	check(audio.is_speaking(), "speech plays one line after another")
	audio.stop_speaking()
	check(not audio.is_speaking(), "and stops at once")
	check(audio.stop_recording().is_empty(), "stopping without recording gives nothing")
	audio.queue_free()
	for _i in 30:
		await process_frame

	var brain := FakeBrain.new()
	var agent := DmAgent.new()
	root.add_child(agent)
	agent.brain = brain
	agent.tools = DmTools.new(_encounter())
	brain.steps = [{"text": "Dobro."}]
	agent.send_heard("Mira odpre vrata.")
	await _until(func() -> bool: return not agent.busy)
	check(agent.entries[0]["kind"] == &"heard" and agent.history[0]["parts"][0]["text"] == "(Said at the table) Mira odpre vrata.",
		"what the table said goes to the brain marked as heard")
	check(DmPrompt.instructions().contains("(Said at the table)"), "the instructions explain it")
	agent.queue_free()


func _until(cond: Callable, frames: int = 600) -> void:
	for _i in frames:
		if cond.call():
			return
		await process_frame
