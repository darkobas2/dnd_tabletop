extends "res://tests/lib/assertions.gd"

const Mock := preload("res://tests/media/gemini_mock.gd")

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
	_test_story()
	_test_parse()
	await _test_no_key()
	await _test_agent()
	await _test_rolls()
	await _test_turns()
	_test_rules()
	await _test_voice()
	await _test_voice_stream()
	finish()


## Streamed speech: the newest TTS model, the event stream read in pieces, the gapless player, and speak_live against
## the local mock (streamed, the fallback to whole lines, an error, stopping).
func _test_voice_stream() -> void:
	section("voice: streamed speech")
	var real := [{"id": "gemini-2.5-flash-preview-tts", "methods": ["generateContent"]},
		{"id": "gemini-2.5-pro-preview-tts", "methods": ["generateContent"]}, {"id": "gemini-3.1-flash-tts-preview", "methods": ["generateContent"]},
		{"id": "gemini-3.8-flash-lite-tts", "methods": ["generateContent"]}, {"id": "gemini-3.8-flash-tts", "methods": ["generateContent"]}]
	check_eq(DmVoice.pick_tts(real), "gemini-3.8-flash-tts", "the newest flash model, not the first by name")
	check_eq(DmVoice.pick_tts(real.slice(0, 3)), "gemini-3.1-flash-tts-preview", "a newer preview beats an older one")
	check(DmVoice.tts_score("gemini-3.8-flash-tts") > DmVoice.tts_score("gemini-3.8-flash-tts-preview"), "a release before its preview")

	var sb := DmVoice.stream_body("Goblin plane nate.", "Charon", "gemini-3.8-flash-tts")
	check(sb["stream"] == true and sb["model"] == "gemini-3.8-flash-tts" and sb["input"][0]["content"][0]["text"] == "Goblin plane nate."
		and sb["generation_config"]["speech_config"][0]["voice"] == "Charon" and sb["response_format"]["mime_type"] == "audio/l16",
		"the stream is asked as raw PCM in the chosen voice")
	var a := DmVoice.parse_stream_event({"event_type": "step.delta", "delta": {"type": "audio", "sample_rate": 22050,
		"data": Marshalls.raw_to_base64(PackedByteArray([1, 2]))}})
	check(a["pcm"] == PackedByteArray([1, 2]) and a["rate"] == 22050, "an audio piece and its rate")
	check(DmVoice.parse_stream_event({"event_type": "step.delta", "delta": {"type": "text", "text": "hi"}}).is_empty(), "text pieces are skipped")
	check(str(DmVoice.parse_stream_event({"event_type": "error", "error": {"message": "boom"}}).get("error", "")).contains("boom"), "an error event")
	check(DmVoice.parse_stream_event({"event_type": "interaction.completed"}).get("done", false), "the end")

	var sp := GeminiHttp.SseParser.new()
	var got: Array[Dictionary] = []
	for piece in ["data: {\"a\"", ": 1}\r", "\n\r\ndata:{\"b\":2}\n\n: comment\nevent: x\ndata: not json\n\ndata: {\"c\":", "3}"]:
		got.append_array(sp.feed(piece.to_utf8_buffer()))
	check(got.size() == 2 and int(got[0].get("a", 0)) == 1 and int(got[1].get("b", 0)) == 2, "events split across pieces, CRLF, comments and non-JSON (%s)" % [got])
	got.append_array(sp.finish())
	check(got.size() == 3 and int(got[2].get("c", 0)) == 3, "the last event without its blank line")
	check(GeminiHttp._split_url("https://h.example/v1beta/interactions") == {"https": true, "host": "h.example", "port": 443, "path": "/v1beta/interactions"}
		and GeminiHttp._split_url("http://127.0.0.1:8123/x")["port"] == 8123 and GeminiHttp._split_url("ftp://x").is_empty(), "the address split")

	var pcm := PackedByteArray([1, 0, 2, 0, 3, 0])
	var wav := DmAudio.to_wav(PackedByteArray(), 16000, false)
	check(DmVoice.wav_pcm(PackedByteArray([1, 2, 3])).is_empty() and DmVoice.wav_pcm(wav)["pcm"].is_empty(), "not a WAV, an empty WAV")
	var w := PackedByteArray()
	w.append_array("RIFF".to_ascii_buffer()); w.append_array(PackedByteArray([0, 0, 0, 0])); w.append_array("WAVE".to_ascii_buffer())
	var fmt := PackedByteArray(); fmt.resize(24); fmt.encode_u32(0, 0x20746d66); fmt.encode_u32(4, 16); fmt.encode_u16(8, 1)
	fmt.encode_u16(10, 1); fmt.encode_u32(12, 22050)
	w.append_array(fmt)
	var lst := PackedByteArray(); lst.resize(11); lst.encode_u32(0, 0x5453494c); lst.encode_u32(4, 3)   # "LIST", odd size: padded
	w.append_array(lst); w.append(0)
	var dh := PackedByteArray(); dh.resize(8); dh.encode_u32(0, 0x61746164); dh.encode_u32(4, pcm.size())
	w.append_array(dh); w.append_array(pcm)
	var wp := DmVoice.wav_pcm(w)
	check(wp.get("pcm") == pcm and wp.get("rate") == 22050, "the PCM and rate inside a WAV, past an extra chunk (%s)" % [wp])
	var unary := DmVoice.parse_audio({"candidates": [{"content": {"parts": [{"inlineData": {"mimeType": "audio/wav",
		"data": Marshalls.raw_to_base64(w)}}]}}]})
	check(unary["ok"] and unary["pcm"] == pcm and unary["rate"] == 22050, "a whole-WAV answer (3.8 models) plays without its header")
	var f := DmAudio.pcm16_to_floats(PackedByteArray([0, 0x40, 0, 0xC0]), 24000, 24000)
	check(f.size() == 2 and is_equal_approx(f[0], 0.5) and is_equal_approx(f[1], -0.5), "PCM to samples")
	check(DmAudio.pcm16_to_floats(PackedByteArray(), 24000, 48000).is_empty() and DmAudio.pcm16_to_floats(_pcm(2400), 24000, 48000).size() == 4800,
		"another rate is resampled")
	var audio := DmAudio.new()
	root.add_child(audio)
	audio.push_pcm(_pcm(240), 24000)          # 10 ms: waits for more
	check(audio.is_speaking() and not audio._playing, "a short streamed piece waits for more before playing")
	audio.push_pcm(PackedByteArray([1]), 24000)
	audio.push_pcm(PackedByteArray([2, 3]), 24000)
	check(audio._queued() == 241 and audio._odd.size() == 1, "an odd byte waits for the next piece")
	audio.push_pcm(_pcm(int(DmAudio.PREBUFFER_S * 24000)), 24000)
	check(audio._playing, "it starts once enough is waiting")
	var ep := audio.epoch
	audio.stop_speaking()
	check(not audio.is_speaking() and audio.epoch == ep + 1, "stopping empties it and bumps the epoch")
	audio.push_pcm(_pcm(10), 24000)
	audio.flush()
	check(audio._playing, "a short whole line plays at flush()")
	audio.stop_speaking()

	var mock := Mock.new()
	if not await mock.start(self, sandbox_abs("tts_mock")):
		check(false, "the Gemini mock started")
		audio.queue_free()
		return
	var v := DmVoice.new()
	root.add_child(v)
	var pieces: Array[PackedByteArray] = []
	var on_pcm := func(pcm: PackedByteArray, rate: int) -> bool:
		check(rate == 24000, "piece at 24 kHz")
		pieces.append(pcm)
		return true
	await mock.tts_scenario("stream")
	var r := await v.speak_live("Vrata krčme se odprejo.", on_pcm)
	var reqs := await mock.tts_requests()
	check(r["ok"] and r["streamed"] and v.tts_model == "gemini-3.8-flash-tts", "streamed, on the newest model (%s, %s)" % [r, v.tts_model])
	check(pieces.size() == 3 and pieces[0] == PackedByteArray(range(0, 200)) and pieces[2].size() == 51, "every piece in order (%d)" % pieces.size())
	check(reqs.size() == 1 and reqs[0]["kind"] == "stream" and reqs[0]["voice"] == "Charon" and str(reqs[0]["text"]).ends_with(": Vrata krčme se odprejo.")
		and str(reqs[0]["text"]).begins_with("Read aloud, as a game master"), "one streamed request, the direction and the text, the voice (%s)" % [reqs])
	check(DmVoice.script("**Pozor!** 🐉 Zmaj   prihaja.", "sl") == "Read aloud in Slovenian (slovenščina), with native Slovenian pronunciation, as a game master telling a story at the table: warm, expressive and unhurried, with natural pauses; voice the characters' words with feeling: Pozor! Zmaj prihaja.",
		"in the table's language, cleaned for the ear: %s" % DmVoice.script("**Pozor!** 🐉 Zmaj   prihaja.", "sl"))

	pieces.clear()
	await mock.tts_scenario("error")
	r = await v.speak_live("x", on_pcm)
	check(not r["ok"] and str(r["error"]).contains("mock failure") and pieces.size() == 1, "an error after a piece is reported (%s)" % [r])

	pieces.clear()
	await mock.tts_scenario("slow")
	var t0 := Time.get_ticks_msec()
	r = await v.speak_live("x", func(pcm: PackedByteArray, _rate: int) -> bool:
		pieces.append(pcm)
		return false)
	check(r["ok"] and r["stopped"] and pieces.size() == 1 and Time.get_ticks_msec() - t0 < 900, "stopping hangs up after the first piece")

	pieces.clear()
	await mock.tts_scenario("error_first")
	r = await v.speak_live("Old model.", on_pcm)
	reqs = await mock.tts_requests()
	check(r["ok"] and not r["streamed"] and pieces.size() == 1 and v._no_stream and reqs.size() == 2 and reqs[1]["kind"] == "unary",
		"an error event before any audio (a 2.5 model): the whole line instead, and no more streams (%s)" % [r])
	v._no_stream = false

	pieces.clear()
	await mock.tts_scenario("unsupported")
	r = await v.speak_live("Goblin.", on_pcm)
	reqs = await mock.tts_requests()
	check(r["ok"] and not r["streamed"] and pieces.size() == 1 and pieces[0].size() == 200 + 156 + 51, "no stream: the whole line comes at once (%s)" % [r])
	check(reqs.size() == 2 and reqs[0]["kind"] == "stream" and reqs[1]["kind"] == "unary" and reqs[1]["modalities"] == ["AUDIO"],
		"asked streamed first, then whole (%s)" % [reqs])
	pieces.clear()
	await mock.tts_scenario("stream")
	r = await v.speak_live("Again.", on_pcm)
	reqs = await mock.tts_requests()
	check(r["ok"] and not r["streamed"] and reqs.size() == 1 and reqs[0]["kind"] == "unary", "after that it asks whole lines straight away")

	v._no_stream = false
	await mock.tts_scenario("slow")
	var box := {}
	var go := func() -> void:
		box["r"] = await v.speak_live("x", on_pcm)
	go.call()
	for _i in 20:
		await process_frame
	v.cancel()
	var until := Time.get_ticks_msec() + 3000
	while not box.has("r") and Time.get_ticks_msec() < until:
		await process_frame
	r = box.get("r", {"ok": true})
	check(not r["ok"] and r.get("cancelled", false), "cancel() stops a stream")
	v.queue_free()
	audio.queue_free()
	mock.stop()
	Mock.offline()
	OS.set_environment(ConfigManager.ASSETS_READONLY_ENV, "1")


static func _pcm(samples: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(samples * 2)
	return b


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

	section("tools: on to the next encounter")
	check(not DmTools.is_read("go_to_next_encounter") and not DmTools.is_safe("go_to_next_encounter"),
		"going on always waits for the DM's ✓")
	check(not t.run("go_to_next_encounter", {})["ok"], "outside a campaign there is nowhere to go")
	var went := []
	t.next_title = func() -> String: return "The Brawl"
	t.next_encounter = func(summary: String) -> Dictionary:
		went.append(summary)
		return {"ok": true}
	check_eq(t.describe("go_to_next_encounter", {}), "➡ On to The Brawl", "the DM's line names where the party goes")
	enc.start_combat()
	check(not t.run("go_to_next_encounter", {"summary": "x"})["ok"] and went.is_empty(), "not while combat goes on")
	enc.end_combat()
	var gone := t.run("go_to_next_encounter", {"summary": "They took the job."})
	check(gone["ok"] and gone["result"]["opening"] == "The Brawl" and went == ["They took the job."],
		"the move is handed over with its summary")


func _test_prompt() -> void:
	section("the prompt")
	var base := sandbox_abs("base")
	ConfigManager.base_dir_override = base
	var campaign := {"title": "X Marks", "chapter": "Ixalan",
		"encounter": {"title": "Night Terror", "read_aloud": [{"title": "Temple", "text": "Vines cover the steps."}],
			"notes": "The werewolf is Mavren.", "milestone": "Reach the temple"}}
	var p := DmPrompt.build("sl", campaign, {"creatures": []})
	check(p.contains("You are the Dungeon Master") and p.contains("Never act, roll or decide for a player character")
		and p.contains("# Steering towards the goal") and p.contains("Let the players try anything"), "the instructions")
	check(p.contains("Speak Slovenian"), "the table's language")
	check(p.contains("## Read-aloud 0: Temple\nVines cover the steps.") and p.contains("## DM notes (secret)\nThe werewolf is Mavren."), "read-aloud texts, notes marked secret")
	check(p.contains("Goal (milestone): Reach the temple") and p.contains("# The table now\n{\"creatures\":[]}"), "the goal and the table")
	check(not DmPrompt.build("en", {}, {}).contains("# The campaign"), "no campaign: no campaign section")
	var two := {"title": "X", "encounter": {"title": "Gate", "read_aloud": [{"title": "Arrival", "text": "Fog."}, {"title": "Bell", "text": "It tolls."}]},
		"read": [0]}
	var two_cs := DmPrompt.campaign_section(two)
	check(two_cs.contains("## Read-aloud 0: Arrival (already read)\nFog.") and two_cs.contains("## Read-aloud 1: Bell\nIt tolls.")
		and two_cs.contains("read it with show_read_aloud (word for word)"), "texts read so far are marked, the rest are to be read out")
	check(not DmPrompt.campaign_section({"title": "X", "encounter": {"title": "Gate"}}).contains("show_read_aloud"), "no texts: no reading hint")
	check(DmPrompt.build("en", {}, {}).contains("Never retell or shorten it"), "the instructions say to read the texts word for word")
	var cs := DmPrompt.campaign_section(campaign)
	check(cs.contains("Current encounter: Night Terror") and not cs.contains("Current scene") and not cs.contains("Next encounter"),
		"a map encounter without next: no scene, no next")
	var sp := DmPrompt.build("en", {"title": "X", "encounter": {"title": "The Road", "kind": "scene"}, "next": "The Brawl"}, {})
	check(sp.contains("Current scene: The Road") and sp.contains("not a battle map") and not sp.contains("Current encounter:"),
		"a scene is named as one: no map, no combat")
	check(sp.contains("Next encounter: The Brawl. When the story gets there"), "the next encounter, and when to go on")
	check(DmPrompt.build("en", {}, {}).contains("# Scenes and moving on"), "the instructions explain scenes")
	check(p.contains("This table plays the 2024 rules (SRD 5.2.1)") and p.contains("## Surprise and starting combat"),
		"the core rules and which rules the table plays")
	check(DmPrompt.build("en", {"ruleset": "srd-5.1"}, {}).contains("the 2014 rules (SRD 5.1)"), "a 2014 campaign says so")
	write_text(DmPrompt.own_path(), "You are a grumpy dwarf DM.")
	check(DmPrompt.build("en", {}, {}).begins_with("You are a grumpy dwarf DM."), "the DM's own instructions win")
	ConfigManager.base_dir_override = ""


func _test_story() -> void:
	section("the adventure, the goal, the party, the notebook")
	var scan := {"chapters": [{"encounters": [
		{"id": "a", "title": "Town", "data": {"notes": "Marisol lost Teo."}},
		{"id": "b", "title": "Stair", "data": {"notes": "Jaguars.", "quests": [{"id": "q1"}]}},
		{"id": "c", "title": "Heart", "data": {"notes": {"Secrets": "The Regent wakes."}, "milestone": "Level 6"}}]}]}
	var progress := {"encounters": {"a": {"status": "cleared", "summary": "They took the job."}, "b": {"status": "in_progress"}},
		"quests": [{"id": "q1", "title": "Bring Teo Home", "status": "open", "notes": "He is below.\n\nReward: jade"},
			{"id": "q2", "title": "Rubbings", "status": "open", "notes": "For Anselm."}, {"id": "q3", "title": "Old", "status": "done"}],
		"sessions": [{"n": 1, "recap": "A wet start.", "timeline": [{"kind": "note", "text": "Rue stole a boat."}, {"kind": "encounter", "text": "Stair begins"}]}]}
	var ad := DmStory.adventure(scan, "b", progress)
	check(ad.contains("## Town (done)\nMarisol lost Teo.") and ad.contains("## Stair (the party is here now)") and not ad.contains("Jaguars.")
		and ad.contains("## Heart (not played yet)\nSecrets: The Regent wakes."), "every encounter with its status and notes; the open one's stay in its section")
	check(ad.contains("Open quest: Rubbings") and not ad.contains("Open quest: Old"), "the open quests")
	var g := DmStory.goal(scan, "b", "Heart", progress)
	check(g.contains("to \"Heart\"") and g.contains("Quest: Bring Teo Home. He is below.") and not g.contains("Rubbings")
		and g.contains("Milestone ahead, at \"Heart\": Level 6"), "the goal: next, this encounter's quest, the milestone ahead")
	check(DmStory.goal(scan, "c", "", progress).contains("last encounter"), "the last encounter ends the story")
	check(DmStory.goal(scan, "nowhere", "", progress) == "", "no encounter: no goal")
	var sf := DmStory.so_far(scan, progress, PackedStringArray(["Olga hates Harl."]))
	check(sf.contains("Town: They took the job.") and sf.contains("Session 1: A wet start.") and sf.contains("Rue stole a boat.")
		and not sf.contains("Stair begins") and sf.contains("- Olga hates Harl."), "summaries, recap, notes, the notebook")
	check(DmStory.so_far({}, {}, PackedStringArray()) == "", "nothing yet: no section")

	var dir := sandbox_abs("notebook")
	DirAccess.make_dir_recursive_absolute(dir)
	write_text(dir.path_join(DmStory.NOTEBOOK), "# The AI DM's notebook\n- One\n\n- Two\n")
	check_eq(DmStory.notebook(dir), PackedStringArray(["One", "Two"]), "the notebook's lines, also after the DM edited it")
	check(DmStory.notebook(sandbox_abs("nope")).is_empty() and not DmStory.remember("", "x"), "no campaign, no notebook")

	var rue := DmStory.character({"id": "c_1", "name": "Rue", "ruleset": "srd-5.2.1", "species": {"id": "gnome", "lineage": "rock-gnome"},
		"background": {"id": "acolyte"}, "classes": [{"id": "bard", "subclass": "college-of-lore", "level": 3}],
		"abilities": {"base": {"STR": 8, "DEX": 14, "CON": 13, "INT": 14, "WIS": 10, "CHA": 16}, "increases": []},
		"proficiencies": {"skills": ["history"], "expertise": ["history"]}, "backstory": "Anselm taught her.",
		"spells": {"bard": {"cantrips": ["vicious-mockery"], "known": ["shatter"]}}, "state": {"slots_used": [1]}, "equipment": "Lute"})
	check(rue["who"] == "Rock Gnome Bard 3 (College Of Lore), background Acolyte" and str(rue["skills"]).contains("History +6")
		and rue["backstory"] == "Anselm taught her.", "who a character is: %s" % [rue])
	check(str(rue["spells"]).begins_with("Vicious Mockery, Shatter") and str(rue["slots"]).begins_with("level 1: 3 of 4, level 2: 2 of 2") and rue["gear"] == "Lute",
		"her spells, slots left and gear")
	check(DmStory.character({}).is_empty(), "no record: nothing")
	var p := DmPrompt.build("en", {"title": "X", "adventure": ad, "so_far": sf, "goal": g}, {}, [rue])
	check(p.find("# The adventure") < p.find("# The story so far") and p.find("# The story so far") < p.find("## Rue")
		and p.find("## Rue") < p.find("# The goal now\n") and p.find("# The goal now\n") < p.find("# The table now"), "all in the prompt, the goal just before the table")

	var t := DmTools.new(_encounter())
	var kept := []
	check(DmTools.is_safe("remember") and not t.run("remember", {"text": "x"})["ok"], "remember: no approval; an error without a campaign")
	t.remember_note = func(l: String) -> bool:
		kept.append(l)
		return true
	check(t.run("remember", {"text": "Olga\nowes Rue."})["ok"] and kept == ["Olga owes Rue."] and not t.run("remember", {"text": " "})["ok"], "one line each")
	t.character_info = func(c: CreatureState) -> Dictionary: return {"name": c.name}
	check_eq(t.party(), [{"name": "Mira"}], "the party: players' characters only")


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
	check(not spoken.has("Mira zastoka."), "free text after narrate in the same answer is not read out")
	check(agent.entries.any(func(e: Dictionary) -> bool: return e["kind"] == &"note" and e["text"] == "Mira zastoka."),
		"it goes to the DM as a note")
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
	check(spoken.has("Vidim."), "an answer without narrate is still read out")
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


## A monster's turn is played without the DM asking, once, and only when it may be.
func _test_turns() -> void:
	section("monsters' turns")
	var enc := _encounter()
	var ini := enc.initiative
	var brain := FakeBrain.new()
	var agent := DmAgent.new()
	root.add_child(agent)
	agent.brain = brain
	agent.turn_delay = 0.0
	agent.tools = DmTools.new(enc)
	var told := func() -> int: return agent.history.filter(func(h: Dictionary) -> bool:
		return str((h["parts"][0] as Dictionary).get("text", "")).begins_with("(It is now")).size()
	for id: String in ["mira", "gob", "boss"]:
		ini.add_combatant(enc.get_creature(id))
	ini.set_initiative(enc.get_creature("gob"), 20)
	ini.set_initiative(enc.get_creature("boss"), 15)
	enc.initiative.start_combat()
	await _frames(5)
	check_eq(told.call(), 0, "the goblin is first, but Mira has no initiative yet: it waits")
	brain.steps = [{"text": "Čaka."}]
	ini.set_initiative(enc.get_creature("mira"), 10)
	await _until(func() -> bool: return brain.steps.is_empty() and not agent.busy)
	await _frames(5)
	check_eq(told.call(), 1, "all rolled: the goblin's turn goes to the brain, once")
	check(str(agent.history[0]["parts"][0]["text"]).contains("Goblin's turn (id gob), round 1"), "it says whose turn it is")

	brain.steps = [{"calls": [{"name": "next_turn", "args": {}}]}, {"text": "Konec."}]
	agent.send("Goblin konča.")
	await _until(func() -> bool: return not agent.pending.is_empty())
	agent.approve(int(agent.pending[0]["key"]))
	await _until(func() -> bool: return told.call() == 2 and not agent.busy)
	check_eq(ini.active_id, "boss", "the brain ended the goblin's turn")
	check_eq(told.call(), 2, "and stopped there: the next monster's turn follows by itself")

	ini.next_turn()
	await _frames(5)
	check_eq(told.call(), 2, "a player's turn waits for the player")
	agent.run_monsters = false
	ini.next_turn()
	await _frames(5)
	check_eq(told.call(), 2, "switched off: the monster waits for the DM")
	agent.run_monsters = true
	agent.turn_ready = func() -> bool: return false
	await agent.check_turn()
	check_eq(told.call(), 2, "not while the table is not ready (panel closed, microphone on)")
	agent.turn_ready = func() -> bool: return true
	await agent.check_turn()
	check_eq(told.call(), 3, "it catches up afterwards")
	ini.next_turn()
	agent.stop()
	await _frames(5)
	check_eq(told.call(), 3, "a stopped turn is the DM's")
	ini.end_combat()
	await _frames(5)
	check_eq(told.call(), 3, "nothing after the fight")
	agent.queue_free()


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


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
	var spoken := []
	var marked := []
	t.read_aloud_text = func(i: int) -> String: return ["Vines cover the steps.", "The bell tolls."][i] if i in [0, 1] else ""
	t.speak_text = func(text: String) -> bool:
		spoken.append(text)
		return true
	t.read_done = func(i: int) -> void: marked.append(i)
	var ra := t.run("show_read_aloud", {"index": 1})
	check(ra["ok"] and spoken == ["The bell tolls."] and marked == [1] and not ra["result"]["shown"] and ra["result"]["spoken"]
		and str(ra["result"]["note"]).contains("Do not repeat"), "read out word for word even without the phones, and marked (%s)" % [ra])
	t.speak_text = func(_text: String) -> bool: return false
	ra = t.run("show_read_aloud", {"index": 0})
	check(ra["ok"] and ra["result"]["shown"] and not ra["result"]["spoken"] and str(ra["result"]["note"]).contains("read it out yourself"),
		"speech off: shown, and the model reads it out itself")
	ra = t.run("show_read_aloud", {"index": 1})
	check(not ra["ok"] and str(ra["error"]).begins_with("Read-aloud 1 could not") and marked == [1, 0], "neither phones nor speech: an error, not marked")
	check(not t.run("show_read_aloud", {"index": 5})["ok"], "no such text")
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
