class_name CampaignSessionBar
extends VBoxContainer

## The Campaign tab's session line: the session, Start / End, the in-game date and 📒 Progress….

signal message(text: String, kind: StringName)
signal changed()

## Shows a dialog (the tab's one-at-a-time window).
var show_dialog: Callable
var dir := ""
var status_label: Label
var date_label: Label
var start_btn: Button
var end_btn: Button
var progress_btn: Button


func _init() -> void:
	add_theme_constant_override("separation", 4)
	status_label = Label.new()
	status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	add_child(status_label)
	date_label = Label.new()
	date_label.theme_type_variation = &"LauncherFaint"
	date_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	add_child(date_label)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	add_child(row)
	start_btn = ProgressPage.button(row, "▶ Start session…", "Who is playing today; the session's timeline starts (sessions/NNN <date>.md)",
		open_start, &"LauncherAccent")
	end_btn = ProgressPage.button(row, "■ End session…", "The recap and notes of the running session", open_end, &"LauncherAccent")
	progress_btn = ProgressPage.button(row, "📒 Progress…", "Sessions, loot, quests, NPCs, the in-game date, flags and handouts",
		func() -> void: open_progress())
	SessionAttendance.watch()


func show_campaign(p_dir: String) -> void:
	dir = p_dir
	refresh()


func refresh() -> void:
	visible = dir != ""
	if dir == "":
		return
	var p := CampaignTracker.progress(dir)
	var run := CampaignSessions.running(p)
	if not run.is_empty():
		status_label.text = "▶ Session %d since %s · %d present" % [int(run["n"]), SessionFile.started_at(run),
			CampaignSessions.present_of(run).size()]
		status_label.add_theme_color_override("font_color", LauncherStyle.GOLD_HOVER)
	else:
		var last := CampaignSessions.last(p)
		status_label.text = "No session running" + (" · last: session %d, %s" % [int(last["n"]), str(last.get("date", ""))] if not last.is_empty() else "")
		status_label.add_theme_color_override("font_color", LauncherStyle.TEXT_DIM)
	var cal: Variant = p.get("calendar")
	date_label.text = "📅 " + (CampaignCalendar.format(cal) if CampaignCalendar.is_set(cal) else "No in-game date yet (📒 Progress → Calendar)")
	start_btn.visible = run.is_empty()
	end_btn.visible = not run.is_empty()
	var why := CampaignStore.writable_error()
	for b: Button in [start_btn, end_btn]:
		b.disabled = why != ""


func open_start() -> void:
	var d := SessionDialog.new()
	d.setup_start(dir)
	_wire(d)


func open_end() -> void:
	var d := SessionDialog.new()
	d.setup_end(dir)
	_wire(d)


func open_progress(page_id: String = "sessions") -> CampaignProgressDialog:
	var d := CampaignProgressDialog.new()
	d.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	d.changed.connect(func() -> void:
		refresh()
		changed.emit())
	show_dialog.call(d, false)
	d.open_for(dir, page_id)
	d.popup_centered()
	return d


func _wire(d: SessionDialog) -> void:
	d.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	d.done.connect(func(_k: StringName, _n: int) -> void:
		refresh()
		changed.emit())
	show_dialog.call(d)
