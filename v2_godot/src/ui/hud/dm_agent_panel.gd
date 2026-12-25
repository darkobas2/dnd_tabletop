class_name DmAgentPanel
extends PanelContainer

## The table's 🤖 AI DM: the conversation with the AI co-DM (DmAgent), its actions waiting for ✓ / ✕, undo, stop,
## the language it speaks and whether it may narrate and roll without asking.

signal closed()

const WIDTH := 400.0
const SHOWN := 80
const COLORS := {&"dm": ThemeBuilder.GOLD, &"say": ThemeBuilder.TEXT, &"note": ThemeBuilder.INFO,
	&"action": ThemeBuilder.TEXT_DIM, &"roll": ThemeBuilder.OK, &"heard": ThemeBuilder.GOLD, &"error": ThemeBuilder.DANGER}
const MARKS := {"pending": "⏳ ", "done": "✓ ", "rejected": "✕ ", "failed": "⚠ ", "undone": "↶ "}

var agent: DmAgent
var rows: VBoxContainer
var scroll: ScrollContainer
var input: LineEdit
var send_btn: Button
var status_label: Label
var language_option: OptionButton
var auto_check: CheckBox
var approve_all_btn: Button
var undo_btn: Button
var stop_btn: Button
var talk_btn: Button
var speak_check: CheckBox
var monsters_check: CheckBox
## Push-to-talk pressed: true = start listening, false = stop and send (the HUD records and transcribes).
var talk_toggled: Callable = func(_on: bool) -> void: pass
## While listening: the status line ("Listening… 3 s ▮▮▮▯▯").
var listen_level: Callable = func() -> String: return ""
## The 🔊 switch (the HUD speaks the narration while it is on).
var speak_toggled: Callable = func(_on: bool) -> void: pass
## The "run the monsters" switch (the HUD saves it).
var monsters_toggled: Callable = func(_on: bool) -> void: pass
## Called with the language the DM picked (the HUD saves it).
var language_changed: Callable = func(_lang: String) -> void: pass


func _init(p_agent: DmAgent) -> void:
	name = "DmAgentPanel"
	agent = p_agent
	add_child(agent)
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(WIDTH, 0)
	var sb := ThemeBuilder.box(Color(ThemeBuilder.BG, 0.96), ThemeBuilder.BORDER, 8, 10, 8)
	sb.set_border_width_all(1)
	add_theme_stylebox_override("panel", sb)
	var v := SheetUI.vbox(self, 6)
	var head := SheetUI.hbox(v, 6)
	var title := Label.new()
	title.text = "🤖 AI DM"
	title.theme_type_variation = &"HeaderLabel"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	language_option = OptionButton.new()
	language_option.focus_mode = Control.FOCUS_NONE
	language_option.tooltip_text = "The language the AI DM speaks"
	for lang: String in DmPrompt.LANGUAGES:
		language_option.add_item(CampaignTemplate.language_name(lang))
		language_option.set_item_metadata(language_option.item_count - 1, lang)
	language_option.item_selected.connect(func(i: int) -> void:
		agent.language = str(language_option.get_item_metadata(i))
		language_changed.call(agent.language))
	head.add_child(language_option)
	ProgressPage.button(head, "✕", "Close the AI DM", func() -> void:
		hide()
		closed.emit(), &"FlatButton")
	auto_check = CheckBox.new()
	auto_check.focus_mode = Control.FOCUS_NONE
	auto_check.text = "Narrate and roll without asking"
	auto_check.tooltip_text = "Off: every narration and roll waits for your ✓ too. Changes to the map always wait."
	auto_check.button_pressed = agent.auto_safe
	auto_check.toggled.connect(func(on: bool) -> void: agent.auto_safe = on)
	var opts := SheetUI.hbox(v, 6)
	opts.add_child(auto_check)
	speak_check = CheckBox.new()
	speak_check.focus_mode = Control.FOCUS_NONE
	speak_check.text = "🔊 Speak"
	speak_check.tooltip_text = "Read the AI DM's narration aloud on this computer's speakers"
	speak_check.toggled.connect(func(on: bool) -> void: speak_toggled.call(on))
	opts.add_child(speak_check)
	monsters_check = CheckBox.new()
	monsters_check.focus_mode = Control.FOCUS_NONE
	monsters_check.text = "Play the monsters' turns"
	monsters_check.tooltip_text = "When a monster's turn comes up the AI DM plays it by itself (while this panel is open). " \
		+ "Its moves and attacks still wait for your ✓."
	monsters_check.button_pressed = agent.run_monsters
	monsters_check.toggled.connect(func(on: bool) -> void:
		agent.run_monsters = on
		monsters_toggled.call(on)
		agent.check_turn())
	v.add_child(monsters_check)
	scroll = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	rows = SheetUI.vbox(scroll, 6)
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_label = ProgressPage.faint(v, "")
	var tools := SheetUI.hbox(v, 4)
	approve_all_btn = ProgressPage.button(tools, "✓ All", "Approve every waiting action", agent.approve_all, &"AccentButton")
	undo_btn = ProgressPage.button(tools, "↶ Undo", "Take back the AI DM's last change of a creature or of the cover", agent.undo_last)
	stop_btn = ProgressPage.button(tools, "■ Stop", "Stop the AI DM's turn (waiting actions are dropped)", agent.stop)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tools.add_child(spacer)
	ProgressPage.button(tools, "🗑 New", "Forget the conversation and start again", agent.clear, &"FlatButton")
	var row := SheetUI.hbox(v, 4)
	talk_btn = ProgressPage.button(row, "🎤", "Talk: press, let the table speak, press again to send what was said", func() -> void:
		talk_toggled.call(talk_btn.text == "🎤"), &"AccentButton")
	input = LineEdit.new()
	input.placeholder_text = "What happens? (\"Mira attacks the goblin: 17 to hit\")"
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.text_submitted.connect(func(_t: String) -> void: _send())
	row.add_child(input)
	send_btn = ProgressPage.button(row, "Send", "Send to the AI DM (Enter)", _send, &"AccentButton")
	agent.changed.connect(refresh)
	refresh()


func set_language(lang: String) -> void:
	agent.language = lang
	for i in language_option.item_count:
		if str(language_option.get_item_metadata(i)) == lang:
			language_option.select(i)


func refresh() -> void:
	for c in rows.get_children():
		rows.remove_child(c)
		c.queue_free()
	var shown := agent.entries.slice(maxi(0, agent.entries.size() - SHOWN))
	if shown.is_empty():
		rows.add_child(SheetUI.dim("Tell the AI DM what the players do, or ask it to start the scene. It narrates, runs the "
			+ "monsters and proposes changes to the map for your ✓.", WIDTH - 40))
	for e: Dictionary in shown:
		rows.add_child(_row(e))
	var problem := DmBrainGemini.available()
	status_label.text = problem if problem != "" else "Thinking…" if agent.busy and agent.pending.is_empty() \
		else "%d waiting for you" % agent.pending.size() if not agent.pending.is_empty() else ""
	approve_all_btn.visible = agent.pending.size() > 1
	undo_btn.disabled = not agent.can_undo()
	stop_btn.disabled = not agent.busy
	send_btn.disabled = agent.busy or problem != ""
	input.editable = not agent.busy
	talk_btn.disabled = (agent.busy and talk_btn.text == "🎤") or problem != ""
	_scroll_down.call_deferred()


func _row(e: Dictionary) -> Control:
	var kind: StringName = e["kind"]
	var box := HBoxContainer.new()
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size = Vector2(WIDTH - 110, 0)
	var prefix := "🧙 " if kind == &"dm" else "🎤 " if kind == &"heard" else "DM: " if kind == &"note" else "🎲 " if kind == &"roll" else str(MARKS.get(str(e.get("status", "")), ""))
	l.text = prefix + str(e["text"])
	l.add_theme_color_override("font_color", COLORS.get(kind, ThemeBuilder.TEXT))
	box.add_child(l)
	if str(e.get("status", "")) == "pending":
		for p: Dictionary in agent.pending:
			if p["entry"] == e:
				var key := int(p["key"])
				ProgressPage.button(box, "✓", "Do it", func() -> void: agent.approve(key), &"AccentButton")
				ProgressPage.button(box, "✕", "Don't", func() -> void: agent.reject(key))
	return box


func _send() -> void:
	var t := input.text.strip_edges()
	if t == "" or agent.busy:
		return
	input.clear()
	agent.send(t)


func _scroll_down() -> void:
	if is_inside_tree():
		scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)


## The talk button while listening (■ with the seconds) or not (🎤); [param note] goes to the status line.
func set_listening(on: bool, note: String = "") -> void:
	talk_btn.text = "■ Send" if on else "🎤"
	talk_btn.disabled = false if on else (agent.busy or DmBrainGemini.available() != "")
	if note != "":
		status_label.text = note


func _process(_delta: float) -> void:
	if visible and talk_btn.text != "🎤":
		var t: String = listen_level.call()
		if t != "":
			status_label.text = t


## A five-step level meter for [param peak] (0..1, louder speech fills more).
static func meter(peak: float) -> String:
	var n := clampi(int(ceil(sqrt(clampf(peak, 0.0, 1.0)) * 5.0)), 0, 5)
	return "▮".repeat(n) + "▯".repeat(5 - n)
