class_name CalendarPage
extends ProgressPage

## The in-game date (the DM's own months; quick steps for an hour, a long rest, a day) and the campaign's story flags.

const STEPS := [[-60, "−1 h"], [60, "+1 h"], [480, "+8 h"], [1440, "+1 day"], [10080, "+7 days"]]

var date_label: Label
var year_spin: SpinBox
var era_edit: LineEdit
var month_option: OptionButton
var day_spin: SpinBox
var hour_spin: SpinBox
var minute_spin: SpinBox
var months_edit: TextEdit
var flag_edit: LineEdit
var flags_box: VBoxContainer


func _init() -> void:
	super()
	name = "Calendar"
	date_label = Label.new()
	date_label.theme_type_variation = &"TitleLabel"
	add_child(date_label)
	var steps := SheetUI.hbox(self, 6)
	for s: Array in STEPS:
		var minutes: int = s[0]
		button(steps, str(s[1]), "Time passes: %s" % CampaignCalendar.span_text(minutes), func() -> void: advance(minutes))
	heading(self, "Set the date")
	var row := SheetUI.hbox(self, 6)
	row.add_child(SheetUI.dim("Year"))
	year_spin = SheetUI.spin(-99999, 99999, 90)
	row.add_child(year_spin)
	era_edit = line_edit("Era, e.g. DR", 80)
	era_edit.max_length = 12
	row.add_child(era_edit)
	row.add_child(SheetUI.dim("Month"))
	month_option = OptionButton.new()
	month_option.custom_minimum_size = Vector2(150, 0)
	month_option.fit_to_longest_item = false
	row.add_child(month_option)
	row.add_child(SheetUI.dim("Day"))
	day_spin = SheetUI.spin(1, CampaignCalendar.MAX_MONTH_DAYS, 64)
	row.add_child(day_spin)
	row.add_child(SheetUI.dim("Time"))
	hour_spin = SheetUI.spin(0, 23, 56)
	row.add_child(hour_spin)
	row.add_child(SheetUI.dim(":"))
	minute_spin = SheetUI.spin(0, 59, 56)
	row.add_child(minute_spin)
	button(row, "Set", "Set the in-game date", set_from_fields, &"AccentButton")
	var mrow := SheetUI.hbox(self, 10)
	mrow.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var mcol := SheetUI.vbox(mrow, 4)
	mcol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading(mcol, "Months of your calendar")
	faint(mcol, "One per line: its name and days (\"Midwinter 1\" makes a festival day). Name them as your world does.")
	months_edit = text_edit("Hammer 30\nMidwinter 1\nAlturiak 30", 120)
	months_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mcol.add_child(months_edit)
	var prow := SheetUI.hbox(mcol, 6)
	for id: String in CampaignCalendar.PRESETS:
		button(prow, str(CampaignCalendar.PRESETS[id]), "Fill in these months", func() -> void:
			months_edit.text = CampaignCalendar.months_text(CampaignCalendar.preset_months(id)))
	button(prow, "Use these months", "The calendar takes these months (the date keeps its month and day where they still exist)",
		apply_months, &"AccentButton")
	var fcol := SheetUI.vbox(mrow, 4)
	fcol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading(fcol, "🚩 Story flags")
	faint(fcol, "Yes / no facts of the story: \"The bridge is down\", \"Teo was rescued\".")
	var frow := SheetUI.hbox(fcol, 6)
	flag_edit = line_edit("A new flag")
	flag_edit.text_submitted.connect(func(_t: String) -> void: add_flag(flag_edit.text))
	frow.add_child(flag_edit)
	button(frow, "＋ Add flag", "Add it (ticked = true)", func() -> void: add_flag(flag_edit.text))
	var fscroll := ScrollContainer.new()
	fscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	fscroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	fcol.add_child(fscroll)
	flags_box = SheetUI.vbox(fscroll, 2)
	flags_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL


func refresh() -> void:
	var raw: Variant = progress.get("calendar")
	var cal := CampaignCalendar.normalized(raw)
	date_label.text = "📅 " + CampaignCalendar.format(raw)
	var p := CampaignCalendar.parts(cal)
	year_spin.set_value_no_signal(int(p["year"]))
	era_edit.text = str(p["era"])
	month_option.clear()
	for m: Dictionary in cal["months"]:
		month_option.add_item(str(m["name"]))
	month_option.select(int(p["month"]))
	day_spin.set_value_no_signal(int(p["day"]))
	hour_spin.set_value_no_signal(floori(int(p["minute"]) / 60.0))
	minute_spin.set_value_no_signal(int(p["minute"]) % 60)
	if not months_edit.has_focus():
		months_edit.text = CampaignCalendar.months_text(cal["months"])
	SheetUI.clear(flags_box)
	var flags := CampaignJournal.flags(progress.get("flags"))
	if flags.is_empty():
		faint(flags_box, "No flags yet.")
	for f: String in flags:
		var r := SheetUI.hbox(flags_box, 6)
		var c := CheckBox.new()
		c.text = f
		c.button_pressed = bool(flags[f])
		c.focus_mode = Control.FOCUS_NONE
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		c.toggled.connect(func(on: bool) -> void: set_flag(f, on))
		r.add_child(c)
		button(r, "✕", "Remove this flag", func() -> void: set_flag(f, null), &"FlatButton")


## Time passes; the running session's timeline notes the new date.
func advance(minutes: int) -> bool:
	var after := CampaignCalendar.advance(progress.get("calendar"), minutes)
	return write(func(p: Dictionary) -> Dictionary:
		p["calendar"] = after
		return p, "%s (%s)" % [CampaignCalendar.format(after), CampaignCalendar.span_text(minutes)], "calendar")


func set_from_fields() -> bool:
	var cal := CampaignCalendar.normalized(progress.get("calendar"))
	cal["era"] = era_edit.text.strip_edges()
	var after := CampaignCalendar.with_date(cal, int(year_spin.value), month_option.selected, int(day_spin.value),
		int(hour_spin.value) * 60 + int(minute_spin.value))
	return write(func(p: Dictionary) -> Dictionary:
		p["calendar"] = after
		return p, "Date set: %s" % CampaignCalendar.format(after), "calendar")


func apply_months() -> bool:
	var months := CampaignCalendar.parse_months(months_edit.text)
	if months.is_empty():
		message.emit("No months: write one per line, its name and days", &"warning")
		return false
	var after := CampaignCalendar.with_months(progress.get("calendar"), months)
	if not CampaignCalendar.is_set(progress.get("calendar")):
		after["year"] = int(year_spin.value)
	return write(func(p: Dictionary) -> Dictionary:
		p["calendar"] = after
		return p)


func add_flag(text: String) -> bool:
	var f := text.strip_edges()
	if f == "":
		return false
	flag_edit.text = ""
	return set_flag(f, true)


## [param on]: true / false, or null to remove the flag.
func set_flag(flag: String, on: Variant) -> bool:
	var line := "" if on == null else "%s: %s" % [flag, "yes" if bool(on) else "no"]
	return write(func(p: Dictionary) -> Dictionary:
		p["flags"] = CampaignJournal.with_flag(p.get("flags"), flag, on)
		return p, line, "flag")
