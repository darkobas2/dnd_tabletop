class_name StoryPanel
extends PanelContainer

## The table's 📖 Story panel: session, in-game date, read-aloud texts, handouts and notes of the campaign.

signal message(text: String, kind: StringName)
signal closed()

const WIDTH := 400.0
const RECAP_PREFIX := HandoutShow.RECAP_PREFIX
const STEPS := [[60, "+1 h"], [480, "+8 h"], [1440, "+1 day"]]

## Shows a dialog (the HUD's one dialog slot).
var show_dialog: Callable
## Opens the XP / milestone award for the characters on the map.
var award_xp: Callable
## (text, index) -> bool: reads a read-aloud text out at the table (the AI DM's voice); unset = no 🔊 button.
var speak: Callable
## (language) after the DM picked the table's language (the AI DM speaks it too).
var language_changed: Callable
var language_pick: OptionButton
## {dir, title, enc_dir, enc_id, enc_title, from ("map" | "session" | "last")}; dir "" = no campaign.
var context: Dictionary = {}

var title_label: Label
var session_label: Label
var session_btn: Button
var date_label: Label
var players_label: Label
## Every showing on the phones and the TV, also of other encounters, each with ■.
var showing_box: ShowingNowBox
var tabs: TabContainer
var read_box: VBoxContainer
var handout_box: VBoxContainer
var enc_notes: TextEdit
var session_notes: TextEdit
var empty_label: Label
var body: VBoxContainer

var _timer: Timer
var _pending: Dictionary = {}
var _filling := false


func _init() -> void:
	name = "StoryPanel"
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(WIDTH, 0)
	var sb := ThemeBuilder.box(Color(ThemeBuilder.BG, 0.96), ThemeBuilder.BORDER, 8, 10, 8)
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	add_theme_stylebox_override("panel", sb)
	var v := SheetUI.vbox(self, 6)
	var head := SheetUI.hbox(v, 6)
	title_label = Label.new()
	title_label.theme_type_variation = &"HeaderLabel"
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.clip_text = true
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(title_label)
	language_pick = OptionButton.new()
	language_pick.tooltip_text = "The language the campaign's texts are read in (the AI DM speaks it too). Texts you rewrote stay yours."
	language_pick.visible = false
	language_pick.focus_mode = Control.FOCUS_NONE   # Space at the table never re-opens it
	language_pick.item_selected.connect(_on_language_picked)
	head.add_child(language_pick)
	ProgressPage.button(head, "✕", "Close the story panel", func() -> void:
		hide()
		closed.emit(), &"FlatButton")
	empty_label = ProgressPage.faint(v, "")
	body = SheetUI.vbox(v, 6)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var srow := SheetUI.hbox(body, 6)
	session_label = Label.new()
	session_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	session_label.clip_text = true
	session_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	srow.add_child(session_label)
	session_btn = ProgressPage.button(srow, "▶ Start…", "", _on_session_button, &"AccentButton")
	var drow := SheetUI.hbox(body, 4)
	date_label = Label.new()
	date_label.theme_type_variation = &"DimLabel"
	date_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	date_label.clip_text = true
	date_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	drow.add_child(date_label)
	for s: Array in STEPS:
		var minutes: int = s[0]
		ProgressPage.button(drow, str(s[1]), "In-game time passes: %s" % CampaignCalendar.span_text(minutes),
			func() -> void: advance(minutes), &"FlatButton")
	players_label = Label.new()
	players_label.theme_type_variation = &"DimLabel"
	players_label.clip_text = true
	players_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	body.add_child(players_label)
	showing_box = ShowingNowBox.new()
	showing_box.changed.connect(refresh)
	body.add_child(showing_box)
	tabs = TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(tabs)
	read_box = _scroll_tab("📖 Read-aloud")
	handout_box = _scroll_tab("📨 Handouts")
	var notes := SheetUI.vbox(tabs, 4)
	notes.name = "Notes"
	tabs.set_tab_title(2, "📝 Notes")
	notes.add_child(SheetUI.dim("This encounter (encounter.json)"))
	enc_notes = ProgressPage.text_edit("Your notes for this encounter", 90)
	enc_notes.size_flags_vertical = Control.SIZE_EXPAND_FILL
	enc_notes.text_changed.connect(func() -> void:
		if not _filling:
			_queue("enc", _save_encounter_notes))
	notes.add_child(enc_notes)
	notes.add_child(SheetUI.dim("This session (its sessions/ file)"))
	session_notes = ProgressPage.text_edit("Your notes for this session", 90)
	session_notes.size_flags_vertical = Control.SIZE_EXPAND_FILL
	session_notes.text_changed.connect(func() -> void:
		if not _filling:
			_queue("session", _save_session_notes))
	notes.add_child(session_notes)
	var foot := SheetUI.hbox(body, 6)
	ProgressPage.button(foot, "💰 Loot…", "What the party found here, and who has it", func() -> void: open_progress("loot"))
	ProgressPage.button(foot, "🏆 XP…", "Award XP or a milestone to the characters on the map", func() -> void:
		if award_xp.is_valid():
			award_xp.call())
	ProgressPage.button(foot, "📒 Progress…", "Sessions, loot, quests, NPCs, the calendar, flags and handouts",
		func() -> void: open_progress("sessions"))
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = ProgressPage.SAVE_DELAY
	_timer.timeout.connect(flush_pending)
	add_child(_timer, false, Node.INTERNAL_MODE_FRONT)
	visibility_changed.connect(func() -> void:
		if not visible:
			flush_pending())


func _exit_tree() -> void:
	flush_pending()


## The campaign of the map at [param map_path] (an encounter folder of campaigns/), else the campaign with a running
## session, else [param last_dir] (the launcher's last campaign).
static func context_for(map_path: String, last_dir: String) -> Dictionary:
	var out := {"dir": "", "title": "", "enc_dir": "", "enc_id": "", "enc_title": "", "from": ""}
	if not CampaignStore.is_enabled():
		return out
	var dir := CampaignScanner.campaign_dir_of(map_path) if map_path != "" else ""
	if dir != "":
		out["from"] = "map"
		var enc_dir := map_path.get_base_dir()
		var rel := enc_dir.substr(dir.length() + 1)
		if rel.count("/") == 1:
			var e := CampaignStore.load_encounter(enc_dir)
			out["enc_dir"] = enc_dir
			out["enc_id"] = rel
			out["enc_title"] = Coerce.to_str((e["data"] as Dictionary).get("title"), CampaignStore.folder_title(rel.get_file())) \
				if e["ok"] else CampaignStore.folder_title(rel.get_file())
	else:
		for c in CampaignScanner.campaigns():
			if not CampaignTracker.running(str(c["dir"])).is_empty():
				dir = str(c["dir"])
				out["from"] = "session"
				break
	if dir == "" and last_dir != "" and DirAccess.dir_exists_absolute(last_dir) and CampaignStore.is_campaign_path(last_dir.path_join("x")):
		dir = last_dir
		out["from"] = "last"
	if dir == "":
		return out
	out["dir"] = dir
	var m := CampaignStore.load_campaign(dir)
	out["title"] = Coerce.to_str((m["data"] as Dictionary).get("title"), dir.get_file()) if m["ok"] else dir.get_file()
	return out


## Re-reads everything for [param p_context] (context_for()).
func show_context(p_context: Dictionary, map_path: String) -> void:
	flush_pending()
	context = p_context
	var dir := str(context.get("dir", ""))
	body.visible = dir != ""
	empty_label.visible = dir == ""
	if dir == "":
		title_label.text = "📖 Story"
		empty_label.text = ("No campaign yet. Campaigns keep sessions, loot, quests, NPCs, the in-game date and handouts: "
			+ "make one in the launcher's Campaign tab.")
		return
	title_label.text = "📖 %s%s" % [context["title"], " · " + str(context["enc_title"]) if str(context["enc_title"]) != "" else ""]
	title_label.tooltip_text = dir
	var player := PlayerViewMedia.player_version(map_path)
	players_label.visible = player != ""
	players_label.text = "👁 Players see %s" % player.get_file()
	players_label.tooltip_text = "The phones, the TV and the shared page show this player version; you see the map itself."
	refresh()


func refresh() -> void:
	var dir := str(context.get("dir", ""))
	if dir == "":
		return
	var p := CampaignTracker.progress(dir)
	var run := CampaignSessions.running(p)
	if run.is_empty():
		session_label.text = "No session running"
		session_btn.text = "▶ Start…"
		session_btn.tooltip_text = "Start today's session: who is playing"
	else:
		session_label.text = "Session %d · since %s · %d present" % [int(run["n"]), SessionFile.started_at(run, false),
			CampaignSessions.present_of(run).size()]
		session_btn.text = "■ End…"
		session_btn.tooltip_text = "End the session: its recap and notes"
	var cal: Variant = p.get("calendar")
	date_label.text = "📅 " + (CampaignCalendar.format(cal) if CampaignCalendar.is_set(cal) else "no in-game date yet")
	_filling = true
	session_notes.editable = not run.is_empty()
	session_notes.placeholder_text = "Your notes for this session" if not run.is_empty() else "Start a session to keep notes for it"
	var s := CampaignTracker.session(dir) if not run.is_empty() else {}
	if not session_notes.has_focus():
		session_notes.text = Coerce.to_str(s.get("notes_text"), "")
	var enc_dir := str(context.get("enc_dir", ""))
	var data: Dictionary = {}
	if enc_dir != "":
		var e := CampaignStore.load_encounter(enc_dir)
		data = e["data"] if e["ok"] else {}
	enc_notes.editable = enc_dir != ""
	if not enc_notes.has_focus():
		enc_notes.text = Coerce.to_str(data.get("notes"), "")
	_filling = false
	_fill_language()
	_fill_read_aloud(data)
	_fill_handouts(p)


## In-game time passes (the running session's timeline notes the new date).
func advance(minutes: int) -> Error:
	var dir := str(context.get("dir", ""))
	var after := CampaignCalendar.advance(CampaignTracker.progress(dir).get("calendar"), minutes)
	var err := CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		p["calendar"] = after
		return p, "%s (%s)" % [CampaignCalendar.format(after), CampaignCalendar.span_text(minutes)], "calendar")
	if err != OK:
		message.emit("Date not saved: " + CampaignTracker.last_error, &"error")
	refresh()
	return err


## The read-aloud text [param index] of the open encounter, shown to [param seats] (empty = everyone).
func show_read_aloud(index: int, seats: PackedStringArray = PackedStringArray()) -> bool:
	var e := CampaignStore.load_encounter(str(context.get("enc_dir", "")))
	var texts: Array = texts_of(e["data"]) if e["ok"] else []
	if index < 0 or index >= texts.size() or typeof(texts[index]) != TYPE_DICTIONARY:
		return false
	var h := HandoutShow.read_aloud(str(context["enc_id"]), index, texts[index])
	if HandoutShow.show(str(context["dir"]), h, seats).is_empty():
		message.emit("Nothing to show (or no player view)", &"warning")
		return false
	message.emit("\"%s\" shown to %s%s" % [h["title"], HandoutShow.audience_text(seats), _off_note()], &"success")
	refresh()
	return true


func show_handout(id: String, seats: PackedStringArray = PackedStringArray()) -> bool:
	var dir := str(context.get("dir", ""))
	var h := CampaignHandouts.find(dir, id)
	if h.is_empty() or not CampaignHandouts.is_showable(dir, h):
		message.emit("This handout has nothing to show yet: write its text in 📒 Progress → Handouts", &"warning")
		return false
	if HandoutShow.show(dir, h, seats).is_empty():
		return false
	message.emit("%s shown to %s%s" % [h["title"], HandoutShow.audience_text(seats), _off_note()], &"success")
	refresh()
	return true


## The recap of the last session that ended, as a text handout ({} when there is none): "Previously…" at the table.
## [param p]: CampaignTracker.progress() (the recaps the DM edited in the session files included).
static func previously(p: Dictionary) -> Dictionary:
	var s := CampaignSessions.last_recap(p)
	if s.is_empty():
		return {}
	return {"id": "%s%d" % [RECAP_PREFIX, int(s["n"])], "title": "Previously… (session %d)" % int(s["n"]), "kind": "text",
		"text": Coerce.to_str(s.get("recap"), "").strip_edges(), "encounter": "", "session": int(s["n"])}


## The last session's recap on the phones and the TV; [param text] replaces it (kept as that session's recap).
func show_recap(seats: PackedStringArray = PackedStringArray(), text: String = "") -> bool:
	var dir := str(context.get("dir", ""))
	var h := previously(CampaignTracker.progress(dir))
	if h.is_empty():
		return false
	var edited: bool = text.strip_edges() != "" and text.strip_edges() != h["text"]
	if edited:
		h["text"] = text.strip_edges()
	if HandoutShow.show(dir, h, seats).is_empty():
		return false
	if edited and CampaignTracker.set_session(dir, int(h["session"]), {"recap": h["text"]}) != OK:
		message.emit("The recap was shown, but the change was not saved: " + CampaignTracker.last_error, &"error")
	else:
		message.emit("%s shown to %s%s" % [h["title"], HandoutShow.audience_text(seats), _off_note()], &"success")
	refresh()
	return true


## "Previously…" read first: the recap in full before it goes out, to take out what the players must not know yet.
func confirm_recap(seats: PackedStringArray = PackedStringArray()) -> ConfirmationDialog:
	var h := previously(CampaignTracker.progress(str(context.get("dir", ""))))
	if h.is_empty():
		return null
	var d := ConfirmationDialog.new()
	d.name = "RecapPreview"
	d.theme = ThemeBuilder.create_theme()
	d.title = "📨 %s" % h["title"]
	d.ok_button_text = "📨 Show to %s" % HandoutShow.audience_text(seats)
	d.exclusive = true
	d.min_size = Vector2i(600, 0)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	d.add_child(v)
	var note := ProgressPage.faint(v, "This is what the phones and the TV will show. Take out anything the players should not "
		+ "know yet: your change is kept as the session's recap.")
	note.custom_minimum_size = Vector2(560, 0) # the dialog sizes itself to the wrapped text
	var edit := ProgressPage.text_edit("", 240)
	edit.name = "RecapText"
	edit.text = h["text"]
	v.add_child(edit)
	d.confirmed.connect(func() -> void: show_recap(seats, edit.text))
	d.visibility_changed.connect(func() -> void:
		if not d.visible:
			d.queue_free())
	show_dialog.call(d)
	return d


func stop(id: String) -> void:
	HandoutShow.stop(str(context.get("dir", "")), id)
	refresh()


func open_progress(page_id: String) -> CampaignProgressDialog:
	var dir := str(context.get("dir", ""))
	if dir == "":
		return null
	flush_pending()
	var d := CampaignProgressDialog.new()
	d.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	d.changed.connect(refresh)
	d.visibility_changed.connect(func() -> void:
		if not d.visible and is_inside_tree():
			refresh())
	show_dialog.call(d)
	d.open_for(dir, page_id, str(context.get("enc_id", "")))
	return d


func open_session_dialog() -> SessionDialog:
	var dir := str(context.get("dir", ""))
	if dir == "":
		return null
	flush_pending()
	var d := SessionDialog.new()
	if CampaignTracker.running(dir).is_empty():
		d.setup_start(dir)
	else:
		d.setup_end(dir)
	d.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	d.done.connect(func(_k: StringName, _n: int) -> void: refresh())
	show_dialog.call(d)
	return d


func flush_pending() -> void:
	if _timer != null:
		_timer.stop()
	var list := _pending.values()
	_pending.clear()
	for fn: Callable in list:
		fn.call()


func _on_session_button() -> void:
	open_session_dialog()


## The language picker: shown for a campaign from a template in more than one language.
func _fill_language() -> void:
	var dir := str(context.get("dir", ""))
	var langs := CampaignLanguage.languages(dir) if dir != "" else PackedStringArray()
	language_pick.visible = not langs.is_empty()
	language_pick.clear()
	var cur := CampaignLanguage.current(dir) if not langs.is_empty() else ""
	for i in langs.size():
		language_pick.add_item(CampaignTemplate.language_name(langs[i]))
		language_pick.set_item_metadata(i, langs[i])
		if langs[i] == cur:
			language_pick.select(i)


func _on_language_picked(i: int) -> void:
	var dir := str(context.get("dir", ""))
	var lang := str(language_pick.get_item_metadata(i))
	if dir == "" or lang == CampaignLanguage.current(dir):
		return
	if CampaignLanguage.set_language(dir, lang) != OK:
		message.emit("Language not saved: " + CampaignStore.last_error, &"error")
		return
	if language_changed.is_valid():
		language_changed.call(lang)
	message.emit("The campaign is read in %s" % CampaignTemplate.language_name(lang), &"success")
	refresh()


## The read-aloud texts of the open encounter in the table's language.
func texts_of(data: Dictionary) -> Array:
	return CampaignLanguage.read_aloud(str(context.get("dir", "")), data)


func _fill_read_aloud(data: Dictionary) -> void:
	SheetUI.clear(read_box)
	var texts: Array = texts_of(data)
	if str(context.get("enc_dir", "")) == "":
		ProgressPage.faint(read_box, "This map is no campaign encounter: read-aloud texts belong to a campaign's encounters.")
		return
	if texts.is_empty():
		ProgressPage.faint(read_box, "No read-aloud texts for this encounter. Write your own in the launcher's Campaign tab "
			+ "(📖 Read-aloud…): the book stays on your table.")
		return
	for i in texts.size():
		if typeof(texts[i]) != TYPE_DICTIONARY:
			continue
		var card: Dictionary = texts[i]
		var panel := PanelContainer.new()
		panel.theme_type_variation = &"CardPanel"
		read_box.add_child(panel)
		var v := SheetUI.vbox(panel, 4)
		var t := Label.new()
		t.text = Coerce.to_str(card.get("title"), "Read-aloud")
		t.theme_type_variation = &"HeaderLabel"
		v.add_child(t)
		var text := Label.new()
		text.text = Coerce.to_str(card.get("text"), "")
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.custom_minimum_size = Vector2(WIDTH - 60, 0)
		text.add_theme_font_size_override("font_size", 14)
		v.add_child(text)
		var row := SheetUI.hbox(v, 6)
		if speak.is_valid():
			var words := text.text
			var idx := i
			ProgressPage.button(row, "🔊 Read aloud", "Read this text out at the table in the AI DM's voice, word for word",
				func() -> void:
					if not bool(speak.call(words, idx)):
						message.emit("Nothing to read", &"warning"))
		var show_btn := HandoutShowButton.new()
		show_btn.picked.connect(func(seats: PackedStringArray) -> void: show_read_aloud(i, seats))
		row.add_child(show_btn)
		var id := "%s%s:%d" % [HandoutShow.READ_ALOUD_PREFIX, context["enc_id"], i]
		var st := HandoutShow.status_of(str(context["dir"]), id)
		if st != "":
			ProgressPage.button(row, "■ Stop", st, func() -> void: stop(id))


func _fill_handouts(p: Dictionary) -> void:
	SheetUI.clear(handout_box)
	var dir := str(context.get("dir", ""))
	var list := CampaignHandouts.list(dir)
	var here := str(context.get("enc_id", ""))
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return (a["encounter"] == here) and not (b["encounter"] == here))
	var recap := previously(p)
	if not recap.is_empty():
		list.push_front(recap)
	if list.is_empty():
		ProgressPage.faint(handout_box, "No handouts yet: 📒 Progress → Handouts adds texts and pictures.")
		return
	for h: Dictionary in list:
		var row := SheetUI.hbox(handout_box, 6)
		var label := Label.new()
		label.text = "%s %s" % ["🖼" if h["kind"] == "image" else "📜", h["title"]]
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.tooltip_text = str(h["text"]).left(300)
		row.add_child(label)
		var st := HandoutShow.status_of(dir, str(h["id"]))
		if st != "":
			label.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
			label.tooltip_text = st
		var show_btn := HandoutShowButton.new("📨 ▾")
		var id := str(h["id"])
		if id.begins_with(RECAP_PREFIX):
			show_btn.picked.connect(func(seats: PackedStringArray) -> void: confirm_recap(seats))
		else:
			show_btn.picked.connect(func(seats: PackedStringArray) -> void: show_handout(id, seats))
		row.add_child(show_btn)
		if st != "":
			ProgressPage.button(row, "■", "Stop showing it (%s)" % st, func() -> void: stop(id))


func _scroll_tab(tab_title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.name = tab_title
	tabs.add_child(scroll)
	var box := SheetUI.vbox(scroll, 8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return box


func _queue(key: String, fn: Callable) -> void:
	_pending[key] = fn
	_timer.start()


func _save_encounter_notes() -> void:
	var enc_dir := str(context.get("enc_dir", ""))
	if enc_dir != "" and CampaignStore.update_encounter(enc_dir, {"notes": enc_notes.text}) != OK:
		message.emit("Notes not saved: " + CampaignStore.last_error, &"error")


func _save_session_notes() -> void:
	var dir := str(context.get("dir", ""))
	var run := CampaignTracker.running(dir)
	if run.is_empty():
		return
	if CampaignTracker.set_session(dir, int(run["n"]), {"notes_text": session_notes.text}) != OK:
		message.emit("Session notes not saved: " + CampaignTracker.last_error, &"error")


func _off_note() -> String:
	return "" if HandoutShow.server_running() else " (the player view is off: 📡 Players starts it)"
