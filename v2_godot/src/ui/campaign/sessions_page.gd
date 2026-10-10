class_name SessionsPage
extends ProgressPage

## The campaign's game sessions: start / end, the list, and the chosen session's attendance, recap, notes and timeline.

## Shows a dialog (the window's one-at-a-time slot).
var show_dialog: Callable

var status_label: Label
var start_btn: Button
var end_btn: Button
var tree: Tree
var detail: VBoxContainer
var present_box: GridContainer
var recap_edit: TextEdit
var notes_edit: TextEdit
var timeline_list: ItemList
var file_label: Label
## The session shown on the right (0 = none).
var shown := 0
## character id -> CheckBox of the shown session's attendance
var checks: Dictionary = {}

var _filling := false


func _init() -> void:
	super()
	name = "Sessions"
	var top := SheetUI.hbox(self, 8)
	status_label = Label.new()
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_label.theme_type_variation = &"HeaderLabel"
	top.add_child(status_label)
	start_btn = button(top, "▶ Start session…", "Who is playing today; the session's timeline starts", open_start, &"AccentButton")
	end_btn = button(top, "■ End session…", "The recap and notes of the running session", open_end, &"AccentButton")
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	tree = make_tree(PackedStringArray(["Session", "Present", "Encounters"]))
	tree.custom_minimum_size = Vector2(330, 0)
	tree.size_flags_stretch_ratio = 0.55
	tree.set_column_custom_minimum_width(1, 70)
	tree.set_column_custom_minimum_width(2, 80)
	tree.item_selected.connect(func() -> void:
		var it := tree.get_selected()
		if it != null:
			show_session(int(it.get_metadata(0))))
	split.add_child(tree)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(scroll)
	detail = SheetUI.vbox(scroll, 6)
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading(detail, "Present")
	present_box = GridContainer.new()
	present_box.columns = 2
	present_box.add_theme_constant_override("h_separation", 16)
	detail.add_child(present_box)
	var rh := SheetUI.hbox(detail, 6)
	heading(rh, "Recap")
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rh.add_child(sp)
	button(rh, "↻ Draft", "Replace the recap with one made from the session's timeline", draft_recap)
	recap_edit = text_edit("What happened (the next session's \"Previously…\")", 110)
	recap_edit.text_changed.connect(func() -> void:
		if not _filling:
			queue_save("recap", _save_text.bind(shown, "recap", recap_edit)))
	detail.add_child(recap_edit)
	heading(detail, "Notes")
	notes_edit = text_edit("Your notes for this session", 90)
	notes_edit.text_changed.connect(func() -> void:
		if not _filling:
			queue_save("notes", _save_text.bind(shown, "notes_text", notes_edit)))
	detail.add_child(notes_edit)
	heading(detail, "Timeline")
	timeline_list = ItemList.new()
	timeline_list.custom_minimum_size = Vector2(0, 150)
	timeline_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail.add_child(timeline_list)
	var fr := SheetUI.hbox(detail, 6)
	file_label = Label.new()
	file_label.theme_type_variation = &"DimLabel"
	file_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	file_label.clip_text = true
	fr.add_child(file_label)
	button(fr, "📂 Open the file", "Open the session's Markdown file", func() -> void:
		var s := CampaignSessions.by_number(progress, shown)
		if not s.is_empty():
			OS.shell_open(SessionFile.path_of(dir, s)))


func refresh() -> void:
	var run := CampaignSessions.running(progress)
	var names := CampaignTracker.party_names(dir)
	if run.is_empty():
		var last := CampaignSessions.last(progress)
		status_label.text = "No session running" + (" · last: session %d, %s" % [int(last["n"]), last.get("date", "")] if not last.is_empty() else "")
	else:
		status_label.text = "Session %d running since %s · %d present" % [int(run["n"]), SessionFile.started_at(run),
			CampaignSessions.present_of(run).size()]
	start_btn.visible = run.is_empty()
	end_btn.visible = not run.is_empty()
	var keep := shown
	tree.clear()
	var root := tree.create_item()
	var all := CampaignSessions.list(progress)
	all.reverse()
	for s: Dictionary in all:
		var it := tree.create_item(root)
		var n := int(s["n"])
		it.set_text(0, "%s %d · %s" % ["▶" if CampaignSessions.is_running(s) else "■", n, s.get("date", "")])
		it.set_text(1, str(CampaignSessions.present_of(s).size()))
		it.set_text(2, str((s["encounters"] as Array).size() if typeof(s.get("encounters")) == TYPE_ARRAY else 0))
		it.set_metadata(0, n)
		it.set_tooltip_text(1, CampaignSessions.present_text(s, names))
	if keep == 0 and not all.is_empty():
		keep = int(all[0]["n"])
	show_session(keep)


## Shows session [param n] on the right (its file's hand-edited notes and recap included).
func show_session(n: int) -> void:
	flush_pending()
	shown = n
	var s := CampaignTracker.session(dir, n) if n > 0 else {}
	detail.visible = not s.is_empty()
	if s.is_empty():
		return
	_filling = true
	SheetUI.clear(present_box)
	checks.clear()
	var names := CampaignTracker.party_names(dir)
	var present := CampaignSessions.present_of(s)
	for id in present:
		if not names.has(id):
			names[id] = id
	for id: String in names:
		var c := CheckBox.new()
		c.text = str(names[id])
		c.button_pressed = present.has(id)
		c.focus_mode = Control.FOCUS_NONE
		c.toggled.connect(func(_on: bool) -> void: _save_present(n))
		present_box.add_child(c)
		checks[id] = c
	recap_edit.text = Coerce.to_str(s.get("recap"), "")
	notes_edit.text = Coerce.to_str(s.get("notes_text"), "")
	timeline_list.clear()
	for e: Dictionary in CampaignSessions.timeline(s):
		var kind := Coerce.to_str(e.get("kind"), "note")
		timeline_list.add_item("%s  %s %s" % [SessionFile.clock(Coerce.to_float(e.get("t"), 0.0), false, e.get("tz")),
			CampaignSessions.ICONS.get(kind, "·"), Coerce.to_str(e.get("text"), "")], null, false)
	file_label.text = "📄 " + SessionFile.path_of(dir, s).trim_prefix(dir + "/")
	file_label.tooltip_text = SessionFile.path_of(dir, s)
	_filling = false
	var root := tree.get_root()
	if root != null:
		for it in root.get_children():
			if int(it.get_metadata(0)) == n and not it.is_selected(0):
				it.select(0)


func draft_recap() -> void:
	var s := CampaignTracker.session(dir, shown)
	if not s.is_empty():
		recap_edit.text = CampaignSessions.recap_draft(s, CampaignTracker.party_names(dir))
		queue_save("recap", _save_text.bind(shown, "recap", recap_edit))


func open_start() -> void:
	var d := SessionDialog.new()
	d.setup_start(dir)
	d.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	d.done.connect(func(_k: StringName, n: int) -> void:
		shown = n
		reload()
		changed.emit())
	show_dialog.call(d)


func open_end() -> void:
	flush_pending()
	var d := SessionDialog.new()
	d.setup_end(dir)
	d.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	d.done.connect(func(_k: StringName, n: int) -> void:
		shown = n
		reload()
		changed.emit())
	show_dialog.call(d)


func _save_text(n: int, key: String, edit: TextEdit) -> void:
	if n <= 0 or not is_instance_valid(edit):
		return
	var err := CampaignTracker.set_session(dir, n, {key: edit.text.strip_edges()})
	if err != OK:
		message.emit("Not saved: " + CampaignTracker.last_error, &"error")
		return
	progress = CampaignTracker.progress(dir)


func _save_present(n: int) -> void:
	if _filling:
		return
	var ids := PackedStringArray()
	for id: String in checks:
		if (checks[id] as CheckBox).button_pressed:
			ids.append(id)
	if CampaignTracker.set_session(dir, n, {"present": Array(ids)}) != OK:
		message.emit("Not saved: " + CampaignTracker.last_error, &"error")
		return
	progress = CampaignTracker.progress(dir)
	refresh()
