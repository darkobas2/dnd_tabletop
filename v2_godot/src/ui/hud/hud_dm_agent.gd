class_name HudDmAgent
extends RefCounted

## The HUD's 🤖 AI DM: the top-bar button and the DmAgentPanel on the table's left (both tables; it takes the Story
## panel's place while open). The agent works on Session.encounter with the campaign of the open map.

const SETTING_LANGUAGE := "dm_agent_language"
const SETTING_MODEL := "dm_agent_model"
const SETTING_SPEAK := "dm_agent_speak"
const SETTING_VOICE := "dm_agent_voice"

var hud: TabletopHUD
var agent: DmAgent
var panel: DmAgentPanel
var button: Button
var audio: DmAudio
var voice: DmVoice
var _to_speak: PackedStringArray = []
var _speaking := false


func _init(p_hud: TabletopHUD) -> void:
	hud = p_hud
	agent = DmAgent.new()
	var brain := DmBrainGemini.new()
	brain.model = str(Session.get_setting(SETTING_MODEL, DmBrainGemini.DEFAULT_MODEL))
	agent.add_child(brain)
	agent.brain = brain
	agent.tools = make_tools(Session.encounter)
	agent.campaign_provider = campaign
	panel = DmAgentPanel.new(agent)
	panel.visible = false
	panel.set_language(str(Session.get_setting(SETTING_LANGUAGE, "en")))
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


func detach() -> void:
	if Session.encounter_started.is_connected(_on_encounter_started):
		Session.encounter_started.disconnect(_on_encounter_started)
	agent.stop()
	if audio.is_recording():
		audio.stop_recording()
	audio.stop_speaking()


## 🎤: start listening, or stop and send what the table said.
func _on_talk(start: bool) -> void:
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


## Narration goes to the speakers one line after another while 🔊 is on.
func _on_said(text: String) -> void:
	if not panel.speak_check.button_pressed:
		return
	_to_speak.append(text)
	if _speaking:
		return
	_speaking = true
	while not _to_speak.is_empty():
		var line := _to_speak[0]
		_to_speak.remove_at(0)
		var r := await voice.speak(line)
		if not r["ok"]:
			panel.status_label.text = "🔊 " + str(r["error"])
			break
		audio.play_pcm(r["pcm"], int(r["rate"]))
	_speaking = false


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
		return out
	t.ask_phone = func(c: CreatureState, spec: Dictionary) -> String:
		var seat := _seat_of(c)
		if seat == "":
			return ""
		var ids := PlayerView.hub.desk.request_roll(PackedStringArray([seat]), spec)
		return ids[0] if not ids.is_empty() else ""
	t.whisper_phone = func(c: CreatureState, text: String) -> bool:
		var seat := _seat_of(c)
		return seat != "" and PlayerView.hub.desk.whisper_to(seat, text)
	t.show_text = func(index: int) -> bool:
		var ctx := StoryPanel.context_for(Session.map_path, "")
		var enc_dir := str(ctx.get("enc_dir", ""))
		if enc_dir == "" or not HandoutShow.server_running():
			return false
		var e := CampaignStore.load_encounter(enc_dir)
		var texts: Array = (e["data"] as Dictionary).get("read_aloud", []) if e["ok"] else []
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
			out["encounter"] = e["data"]
		out["chapter"] = CampaignStore.folder_title(enc_dir.get_base_dir().get_file())
	return out


func _on_encounter_started(enc: EncounterState) -> void:
	agent.stop()
	agent.tools = make_tools(enc)
