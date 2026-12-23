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
	check(p.contains("Vines cover the steps.") and p.contains("## DM notes (secret)\nThe werewolf is Mavren."), "read-aloud texts, notes marked secret")
	check(p.contains("Goal (milestone): Reach the temple") and p.contains("# The table now\n{\"creatures\":[]}"), "the goal and the table")
	check(not DmPrompt.build("en", {}, {}).contains("# The campaign"), "no campaign: no campaign section")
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


func _until(cond: Callable, frames: int = 600) -> void:
	for _i in frames:
		if cond.call():
			return
		await process_frame
