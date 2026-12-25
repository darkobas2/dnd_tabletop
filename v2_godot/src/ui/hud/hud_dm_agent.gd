class_name HudDmAgent
extends RefCounted

## The HUD's 🤖 AI DM: the top-bar button and the DmAgentPanel on the table's left (both tables; it takes the Story
## panel's place while open). The agent works on Session.encounter with the campaign of the open map.

const SETTING_LANGUAGE := "dm_agent_language"
const SETTING_MODEL := "dm_agent_model"
const SETTING_SPEAK := "dm_agent_speak"
const SETTING_VOICE := "dm_agent_voice"
const SETTING_MONSTERS := "dm_agent_monsters"

var hud: TabletopHUD
var agent: DmAgent
var panel: DmAgentPanel
var button: Button
var audio: DmAudio
var voice: DmVoice
var _to_speak: PackedStringArray = []
var _speaking := false
## The microphone is on or its words are being written down: a monster's turn waits, or the words would be lost.
var _hearing := false
## The DM approved go_to_next_encounter: the table leaves once the agent's answer is done and spoken.
var _leaving := false
## How long the table waits for the answer and its speech before it leaves anyway.
const LEAVE_WAIT_S := 60.0
## The conversation, carried from one table to the next by go_to_next_encounter: {dir, history, entries}.
static var _carry: Dictionary = {}
## The read-aloud texts read out or shown this session: encounter folder -> [index, ...] (the prompt marks them).
static var _read: Dictionary = {}
## What the agent is told when the next encounter opens after go_to_next_encounter.
const BEGIN_TEXT := "(The table opened %s.) Begin it: read its first read-aloud text with show_read_aloud if it has one " \
	+ "and it is not read yet, then set the scene briefly and let the players act."


func _init(p_hud: TabletopHUD) -> void:
	hud = p_hud
	agent = DmAgent.new()
	var brain := DmBrainGemini.new()
	brain.model = str(Session.get_setting(SETTING_MODEL, DmBrainGemini.DEFAULT_MODEL))
	agent.add_child(brain)
	agent.brain = brain
	agent.tools = make_tools(Session.encounter)
	_wire_next(agent.tools)
	_wire_voice(agent.tools)
	agent.history_steps = Session.history
	agent.campaign_provider = campaign
	agent.run_monsters = bool(Session.get_setting(SETTING_MONSTERS, true))
	agent.turn_ready = func() -> bool:
		return panel != null and panel.visible and not _hearing and not _leaving and DmBrainGemini.available() == ""
	panel = DmAgentPanel.new(agent)
	panel.visible = false
	panel.set_language(str(Session.get_setting(SETTING_LANGUAGE, "en")))
	var cdir := str(StoryPanel.context_for(Session.map_path, "").get("dir", ""))
	if cdir != "" and not CampaignLanguage.languages(cdir).is_empty():
		set_language(CampaignLanguage.current(cdir))
	panel.language_changed = func(lang: String) -> void: Session.set_setting(SETTING_LANGUAGE, lang)
	panel.closed.connect(func() -> void: button.set_pressed_no_signal(false))
	audio = DmAudio.new()
	agent.add_child(audio)
	voice = DmVoice.new()
	voice.model = brain.model
	voice.voice = str(Session.get_setting(SETTING_VOICE, DmVoice.DEFAULT_VOICE))
	agent.add_child(voice)
	panel.speak_check.set_pressed_no_signal(bool(Session.get_setting(SETTING_SPEAK, false)))
	panel.speak_toggled = func(on: bool) -> void:
		Session.set_setting(SETTING_SPEAK, on)
		if not on:
			_to_speak.clear()
			audio.stop_speaking()
	panel.monsters_toggled = func(on: bool) -> void: Session.set_setting(SETTING_MONSTERS, on)
	panel.talk_toggled = _on_talk
	panel.listen_level = func() -> String:
		return "Listening… %d s  %s" % [int(audio.recording_seconds()), DmAgentPanel.meter(audio.level())]
	agent.said.connect(_on_said)
	hud.root.add_child(panel)
	button = hud.top_bar.add_button(&"dm_agent", "🤖 AI DM",
		"The AI co-DM: it narrates, runs the monsters and proposes changes to the map for your ✓", toggle, true, 4)
	if hud.top_bar.more_button != null:
		hud.top_bar.box.move_child(button, hud.top_bar.more_button.get_index())
	hud.root.resized.connect(layout)
	Session.encounter_started.connect(_on_encounter_started)
	layout()
	_restore_carry()


func detach() -> void:
	if _leaving: # the DM left the table before the answer was done: the next encounter still opens, with the talk so far
		_save_carry(str((CampaignTab.pending_run.get("id", "") as String).get_file()))
	if Session.encounter_started.is_connected(_on_encounter_started):
		Session.encounter_started.disconnect(_on_encounter_started)
	agent.stop()
	if audio.is_recording():
		audio.stop_recording()
	audio.stop_speaking()


## 🎤: start listening, or stop and send what the table said.
func _on_talk(start: bool) -> void:
	_hearing = true
	await _talk(start)
	_hearing = audio.is_recording()
	agent.check_turn()


func _talk(start: bool) -> void:
	if start:
		_to_speak.clear()
		audio.stop_speaking()
		var why := audio.start_recording()
		panel.set_listening(why == "", why if why != "" else "Listening… press ■ Send when done.")
		return
	var wav := audio.stop_recording()
	panel.set_listening(false, "Writing down what was said…")
	if wav.size() <= 44 + DmAudio.RATE / 5:
		panel.set_listening(false, "Nothing was recorded.")
		return
	if DmAudio.wav_peak(wav) < DmVoice.MIN_PEAK:
		panel.set_listening(false, "The microphone heard nothing: check the input device in the system's sound settings.")
		return
	var r := await voice.transcribe(wav, agent.language)
	if not r["ok"]:
		panel.set_listening(false, str(r["error"]))
		return
	if str(r["text"]) == "":
		panel.set_listening(false, "Nobody spoke.")
		return
	panel.refresh()
	agent.send_heard(str(r["text"]))


## Narration goes to the speakers one line after another while 🔊 is on, streamed: it starts as the first words arrive.
func _on_said(text: String) -> void:
	if panel.speak_check.button_pressed:
		_say(text)


## Reads [param text] out now, even while 🔊 is off (the DM asked for it: 📖 Story's 🔊 Read aloud); false = nothing to
## read. [param index] >= 0 marks that read-aloud text of the open encounter as read.
func read_out(text: String, index: int = -1) -> bool:
	text = text.strip_edges()
	if text == "":
		return false
	if index >= 0:
		mark_read(index)
	_say(text)
	return true


## Lines are spoken in order; stopping the speech (audio.epoch) also stops the line on its way.
func _say(text: String) -> void:
	_to_speak.append(text)
	if _speaking:
		return
	_speaking = true
	while not _to_speak.is_empty():
		# Lines waiting are read as one piece: one tone across them, no restart per line.
		var line := " ".join(_to_speak)
		_to_speak.clear()
		voice.language = agent.language
		var ep := audio.epoch
		var r := await voice.speak_live(line, func(pcm: PackedByteArray, rate: int) -> bool:
			if audio.epoch != ep:
				return false
			audio.push_pcm(pcm, rate)
			return true)
		if audio.epoch == ep:
			audio.flush()
		if not r["ok"] and not r.get("cancelled", false):
			panel.status_label.text = "🔊 " + str(r["error"])
			break
	_speaking = false


## show_read_aloud on [param t] speaks the text (while 🔊 is on) and marks it read.
func _wire_voice(t: DmTools) -> void:
	t.speak_text = func(text: String) -> bool:
		if not panel.speak_check.button_pressed:
			return false
		_say(text)
		return true
	t.read_done = mark_read


## The AI DM speaks [param language] (from 📖 Story's language picker or the campaign's language); one it has no
## prompt for is ignored.
func set_language(language: String) -> void:
	if not DmPrompt.LANGUAGES.has(language) or agent.language == language:
		return
	panel.set_language(language)
	Session.set_setting(SETTING_LANGUAGE, language)


## Read-aloud text [param index] of the open encounter has been read out or shown.
static func mark_read(index: int) -> void:
	var enc_dir := str(StoryPanel.context_for(Session.map_path, "").get("enc_dir", ""))
	if enc_dir == "":
		return
	var list: Array = _read.get(enc_dir, [])
	if not index in list:
		list.append(index)
	_read[enc_dir] = list


## The read-aloud texts of [param enc_dir] read so far.
static func read_so_far(enc_dir: String) -> Array:
	return (_read.get(enc_dir, []) as Array).duplicate()


func toggle() -> void:
	set_open(not panel.visible)


func set_open(on: bool) -> void:
	if on and hud.story_ui != null and hud.story_ui.panel.visible:
		hud.story_ui.set_open(false)
	panel.visible = on
	button.set_pressed_no_signal(on)
	layout()
	if on:
		panel.input.grab_focus.call_deferred()
		agent.check_turn()


func layout() -> void:
	var h := hud.root.size.y if hud.root.size.y > 0.0 else hud.root.get_viewport_rect().size.y
	var top := TabletopHUD.TOP_BAR_HEIGHT + TabletopHUD.MARGIN
	panel.position = Vector2(TabletopHUD.MARGIN, top)
	panel.size = Vector2(DmAgentPanel.WIDTH, maxf(320.0, h - top - HudStory.BOTTOM_ROOM))


## Tools on [param enc] that know the characters' passive Perception and ask their phones for rolls.
static func make_tools(enc: EncounterState) -> DmTools:
	var t := DmTools.new(enc)
	t.player_info = func(c: CreatureState) -> Dictionary:
		var out := {"phone": _seat_of(c) != ""}
		var rec := Session.characters.record(Session.characters.character_of(c.id))
		if not rec.is_empty():
			out["passive_perception"] = CharacterModel.new(rec).passive_perception()
			if Coerce.to_str(rec.get("player"), "").strip_edges() != "":
				out["player"] = Coerce.to_str(rec.get("player"), "").strip_edges()
		return out
	t.character_info = func(c: CreatureState) -> Dictionary:
		return DmStory.character(Session.characters.record(Session.characters.character_of(c.id)))
	t.remember_note = func(line: String) -> bool:
		return DmStory.remember(str(StoryPanel.context_for(Session.map_path, "").get("dir", "")), line)
	t.ask_phone = func(c: CreatureState, spec: Dictionary) -> String:
		var seat := _seat_of(c)
		if seat == "":
			return ""
		var ids := PlayerView.hub.desk.request_roll(PackedStringArray([seat]), spec)
		return ids[0] if not ids.is_empty() else ""
	t.whisper_phone = func(c: CreatureState, text: String) -> bool:
		var seat := _seat_of(c)
		return seat != "" and PlayerView.hub.desk.whisper_to(seat, text)
	t.read_aloud_text = func(index: int) -> String:
		var ctx := StoryPanel.context_for(Session.map_path, "")
		var e := CampaignStore.load_encounter(str(ctx.get("enc_dir", "")))
		var texts: Array = CampaignLanguage.read_aloud(str(ctx.get("dir", "")), e["data"]) if e["ok"] else []
		if index < 0 or index >= texts.size() or not texts[index] is Dictionary:
			return ""
		return Coerce.to_str((texts[index] as Dictionary).get("text"), "")
	t.show_text = func(index: int) -> bool:
		var ctx := StoryPanel.context_for(Session.map_path, "")
		var enc_dir := str(ctx.get("enc_dir", ""))
		if enc_dir == "" or not HandoutShow.server_running():
			return false
		var e := CampaignStore.load_encounter(enc_dir)
		var texts: Array = CampaignLanguage.read_aloud(str(ctx["dir"]), e["data"]) if e["ok"] else []
		if index < 0 or index >= texts.size() or not texts[index] is Dictionary:
			return false
		return not HandoutShow.show(str(ctx["dir"]), HandoutShow.read_aloud(str(ctx["enc_id"]), index, texts[index])).is_empty()
	return t


## The phone seat playing [param c] while the player view runs ("" = none).
static func _seat_of(c: CreatureState) -> String:
	if not PlayerView.is_running() or PlayerView.hub == null:
		return ""
	var cid := Session.characters.character_of(c.id)
	return str(PlayerView.seats.seat_for_character(cid).get("id", "")) if cid != "" else ""


## The campaign around the open map: {dir, scan, id, current, next} ({} outside a campaign encounter).
static func _place() -> Dictionary:
	var ctx := StoryPanel.context_for(Session.map_path, "")
	if str(ctx.get("dir", "")) == "" or str(ctx.get("from", "")) != "map" or str(ctx.get("enc_id", "")) == "":
		return {}
	var scan := CampaignScanner.scan(str(ctx["dir"]))
	var id := str(ctx["enc_id"])
	return {"dir": str(ctx["dir"]), "scan": scan, "id": id, "current": CampaignScanner.find_encounter(scan, id),
		"next": CampaignRun.next_of(scan, id)}


## go_to_next_encounter on [param t]: the next encounter's title, and moving there.
func _wire_next(t: DmTools) -> void:
	t.next_title = func() -> String:
		var place := _place()
		return str((place.get("next", {}) as Dictionary).get("title", "")) if not place.is_empty() else ""
	t.next_encounter = go_to_next


## The DM approved going on: a scene is cleared (an encounter stays in progress for its End encounter… with XP and
## loot), the next encounter waits for the launcher (CampaignTab.pending_run), the conversation is carried over, and
## the table leaves once the agent's answer is done.
func go_to_next(summary: String) -> Dictionary:
	var place := _place()
	if place.is_empty() or (place["next"] as Dictionary).is_empty():
		return {"ok": false, "error": "There is no next encounter in the campaign."}
	var cur: Dictionary = place["current"]
	var nxt: Dictionary = place["next"]
	var dir := str(place["dir"])
	if not cur.is_empty() and CampaignStore.is_scene(cur["data"]):
		CampaignRun.end(dir, cur, {"status": "cleared", "summary": summary})
	elif summary != "":
		CampaignTracker.note(dir, "note", "%s: %s" % [cur.get("title", place["id"]), summary], str(place["id"]))
	var in_3d := hud.get_tree() != null and hud.get_tree().current_scene != null \
		and hud.get_tree().current_scene.scene_file_path == Session.SCENE_TABLETOP_3D
	CampaignTab.pending_run = {"dir": dir, "id": str(nxt["id"]),
		"view": &"3d" if in_3d and not CampaignStore.is_scene(nxt["data"]) else &"2d"}
	if not _leaving:
		_leaving = true
		_leave_when_done(str(nxt["title"]))
	return {"ok": true}


func _leave_when_done(title: String) -> void:
	var waited := 0.0
	var tree := hud.get_tree()
	while tree != null and (agent.busy or _speaking or audio.is_speaking()) and waited < LEAVE_WAIT_S:
		await tree.create_timer(0.25).timeout
		waited += 0.25
	if not _leaving:
		return
	_save_carry(title)
	hud.exit_requested.emit()


func _save_carry(title: String) -> void:
	_leaving = false
	_carry = {"dir": str(CampaignTab.pending_run.get("dir", "")), "history": agent.history.duplicate(true),
		"entries": agent.entries.duplicate(true), "to": title, "open": panel.visible}


## A conversation carried from the last table of the same campaign comes back, the panel open as it was.
func _restore_carry() -> void:
	if _carry.is_empty():
		return
	var c := _carry
	_carry = {}
	var ctx := StoryPanel.context_for(Session.map_path, "")
	if str(ctx.get("dir", "")) != str(c["dir"]):
		return
	agent.history = c["history"]
	agent.entries.assign(c["entries"])
	agent.entries.append({"kind": &"note", "text": "On to %s" % c["to"]})
	panel.refresh()
	if bool(c.get("open", true)):
		set_open(true)
	_begin.call_deferred(str(c["to"]))


## After go_to_next_encounter the story goes on by itself: the agent opens the new table (its first read-aloud text).
func _begin(title: String) -> void:
	var tree := hud.get_tree() if hud != null and hud.is_inside_tree() else null
	if tree == null:
		return
	await tree.process_frame
	if agent.busy or agent.brain == null or (agent.brain is DmBrainGemini and DmBrainGemini.available() != ""):
		return   # without a key the AI DM cannot answer: nothing is sent
	agent.send(BEGIN_TEXT % title)


## The open map's campaign encounter for the prompt ({} outside a campaign).
static func campaign() -> Dictionary:
	var ctx := StoryPanel.context_for(Session.map_path, "")
	if str(ctx.get("dir", "")) == "" or str(ctx.get("from", "")) != "map":
		return {}
	var out := {"title": str(ctx.get("title", ""))}
	var m := CampaignStore.load_campaign(str(ctx["dir"]))
	if m["ok"]:
		out["ruleset"] = Coerce.to_str((m["data"] as Dictionary).get("ruleset"), RulesDB.DEFAULT_RULESET)
	var enc_dir := str(ctx.get("enc_dir", ""))
	if enc_dir != "":
		var e := CampaignStore.load_encounter(enc_dir)
		if e["ok"]:
			var data: Dictionary = (e["data"] as Dictionary).duplicate()
			data["read_aloud"] = CampaignLanguage.read_aloud(str(ctx["dir"]), data)
			out["encounter"] = data
		out["chapter"] = CampaignStore.folder_title(enc_dir.get_base_dir().get_file())
		out["read"] = read_so_far(enc_dir)
		var place := _place()
		if not place.is_empty() and not (place["next"] as Dictionary).is_empty():
			out["next"] = str(place["next"]["title"])
		if not place.is_empty():
			var progress := CampaignTracker.progress(str(ctx["dir"]))
			out["adventure"] = DmStory.adventure(place["scan"], str(place["id"]), progress)
			out["goal"] = DmStory.goal(place["scan"], str(place["id"]), str(out.get("next", "")), progress)
			out["so_far"] = DmStory.so_far(place["scan"], progress, DmStory.notebook(str(ctx["dir"])))
	return out


func _on_encounter_started(enc: EncounterState) -> void:
	agent.stop()
	agent.tools = make_tools(enc)
	_wire_next(agent.tools)
	_wire_voice(agent.tools)
