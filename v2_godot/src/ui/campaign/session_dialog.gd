class_name SessionDialog
extends ConfirmationDialog

## Starts a game session (who plays, the date, the last recap) or ends the running one (its recap and notes).

signal done(kind: StringName, n: int)
signal message(text: String, kind: StringName)

const START := &"start"
const END := &"end"

var kind: StringName = START
var dir := ""
var number := 0
## character id -> CheckBox
var checks: Dictionary = {}
var date_edit: LineEdit
var recap_edit: TextEdit
var notes_edit: TextEdit
var info_label: Label

var _box: VBoxContainer


func _init() -> void:
	name = "SessionDialog"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	min_size = Vector2i(620, 0)
	# A failed save keeps the dialog and what was typed.
	dialog_hide_on_ok = false
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 8)
	add_child(_box)
	confirmed.connect(func() -> void:
		if apply() == OK:
			hide())
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


## Who is there (the party, ticked from the phones: SessionAttendance), today's date, the in-game date and the last
## session's recap.
func setup_start(p_dir: String) -> void:
	dir = p_dir
	kind = START
	var p := CampaignTracker.progress(dir)
	number = CampaignSessions.next_number(p)
	title = "▶ Start session %d" % number
	ok_button_text = "Start session"
	var row := SheetUI.hbox(_box, 8)
	row.add_child(SheetUI.dim("Date"))
	date_edit = ProgressPage.line_edit("YYYY-MM-DD", 140)
	date_edit.text = Time.get_date_string_from_system()
	row.add_child(date_edit)
	var cal: Variant = p.get("calendar")
	row.add_child(SheetUI.dim("In game: " + (CampaignCalendar.format(cal) if CampaignCalendar.is_set(cal) else "no date set")))
	ProgressPage.heading(_box, "Who is playing")
	var names := CampaignTracker.party_names(dir)
	if names.is_empty():
		ProgressPage.faint(_box, "The campaign has no party yet: add characters under Party.")
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 18)
	_box.add_child(grid)
	var phones := SessionAttendance.phones(PackedStringArray(names.keys()))
	var ticked := SessionAttendance.default_present(phones)
	for id: String in names:
		var c := CheckBox.new()
		c.text = str(names[id]) + {SessionAttendance.HERE: "  📱", SessionAttendance.AWAY: "  📱 not connected"}.get(phones[id], "")
		c.button_pressed = ticked.has(id)
		c.focus_mode = Control.FOCUS_NONE
		grid.add_child(c)
		checks[id] = c
	if phones.values().has(SessionAttendance.HERE):
		ProgressPage.faint(_box, "📱 From the phones: a player whose phone has not been connected for two hours starts unticked.")
	var prev := CampaignSessions.last_recap(p)
	if not prev.is_empty():
		ProgressPage.heading(_box, "Previously (session %d)" % int(prev["n"]))
		var l := ProgressPage.faint(_box, Coerce.to_str(prev.get("recap"), "").strip_edges())
		l.custom_minimum_size = Vector2(580, 0)
		l.max_lines_visible = 8
	info_label = ProgressPage.faint(_box, "The session's timeline, notes and recap go to %s." % CampaignSessions.FOLDER.path_join(
		CampaignSessions.file_name(number, date_edit.text)))


## The running session's recap (a draft from its timeline when empty) and notes.
func setup_end(p_dir: String) -> void:
	dir = p_dir
	kind = END
	var s := CampaignTracker.session(dir)
	number = Coerce.to_int(s.get("n"), 0)
	title = "■ End session %d" % number
	ok_button_text = "End session"
	var names := CampaignTracker.party_names(dir)
	info_label = ProgressPage.faint(_box, "Started %s · present: %s" % [SessionFile.started_at(s),
		CampaignSessions.present_text(s, names)])
	var head := SheetUI.hbox(_box, 8)
	ProgressPage.heading(head, "Recap")
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	ProgressPage.button(head, "↻ Draft from the timeline", "Replace the recap with one made from what happened this session",
		func() -> void: recap_edit.text = CampaignSessions.recap_draft(CampaignTracker.session(dir), names))
	recap_edit = ProgressPage.text_edit("What happened, for next time's \"Previously…\"", 160)
	var recap := Coerce.to_str(s.get("recap"), "")
	recap_edit.text = recap if recap.strip_edges() != "" else CampaignSessions.recap_draft(s, names)
	_box.add_child(recap_edit)
	ProgressPage.heading(_box, "Notes")
	notes_edit = ProgressPage.text_edit("Loose ends, rulings, what to prepare", 100)
	notes_edit.text = Coerce.to_str(s.get("notes_text"), "")
	_box.add_child(notes_edit)


func present_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for id: String in checks:
		if (checks[id] as CheckBox).button_pressed:
			out.append(id)
	return out


func apply() -> Error:
	var err: Error
	if kind == START:
		err = CampaignTracker.start_session(dir, present_ids(), date_edit.text.strip_edges())
	else:
		err = CampaignTracker.end_session(dir, recap_edit.text.strip_edges(), notes_edit.text.strip_edges())
	if err != OK:
		message.emit("Session not %s: %s" % ["started" if kind == START else "ended", CampaignTracker.last_error], &"error")
		return err
	if kind == START:
		SessionAttendance.settle(dir)
		SessionAttendance.watch()
	var n := number if kind == END else int(CampaignSessions.running(CampaignTracker.progress(dir)).get("n", number))
	message.emit("Session %d %s" % [n, "started" if kind == START else "ended: its file is %s" % SessionFile.path_of(dir,
		CampaignSessions.by_number(CampaignTracker.progress(dir), n)).get_file()], &"success")
	done.emit(kind, n)
	return OK
