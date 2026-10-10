class_name EndEncounterDialog
extends ConfirmationDialog

## Ends a campaign encounter: the log's summary (editable), cleared or skipped, its XP, the loot it holds, its quests, the
## milestone it reaches and notes.

## {status, summary, rounds, defeated, pcs_downed, allies_down, xp, notes, award, loot (record it), quests_done [ids],
## milestone}: award, loot and quests as ticked for that status.
signal ended(result: Dictionary)

var summary_edit: LineEdit
var cleared_button: Button
var skipped_button: Button
var xp_spin: SpinBox
var award_check: CheckBox
var milestone_label: Label
var loot_check: CheckBox
var quests_box: VBoxContainer
## Quest id -> its "Done" CheckBox.
var quest_checks: Dictionary = {}
var notes_edit: TextEdit
var facts_label: Label

var status := "cleared"
var milestone := ""
var _summary: Dictionary = {}
## "cleared" / "skipped" -> {loot, award, quests {id: ticked}}: a skipped encounter starts with no loot found, no quest
## resolved and, a ready-made one, no award; switching back brings the other status's ticks back.
var _ticks := {}


func _init() -> void:
	title = "🏁 End encounter"
	ok_button_text = "End encounter"
	exclusive = true
	min_size = Vector2i(680, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	facts_label = Label.new()
	facts_label.theme_type_variation = &"LauncherDim"
	facts_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	facts_label.custom_minimum_size = Vector2(640, 0)
	box.add_child(facts_label)
	var kinds := HBoxContainer.new()
	kinds.add_theme_constant_override("separation", 6)
	box.add_child(kinds)
	var group := ButtonGroup.new()
	cleared_button = _kind(kinds, "✔ Cleared", group, "cleared")
	skipped_button = _kind(kinds, "⤼ Skipped", group, "skipped")
	box.add_child(_caption("Summary (progress.json)"))
	summary_edit = LineEdit.new()
	summary_edit.placeholder_text = "What happened, in a line"
	box.add_child(summary_edit)
	var xp_row := HBoxContainer.new()
	xp_row.add_theme_constant_override("separation", 8)
	box.add_child(xp_row)
	xp_row.add_child(_caption("Encounter XP"))
	xp_spin = SpinBox.new()
	xp_spin.max_value = 999999
	xp_spin.custom_minimum_size = Vector2(110, 0)
	xp_spin.tooltip_text = "Defeated monsters and goals; the award splits it among the characters who took part"
	xp_row.add_child(xp_spin)
	award_check = CheckBox.new()
	award_check.text = "Award XP or a milestone to the party next"
	award_check.button_pressed = true
	xp_row.add_child(award_check)
	milestone_label = Label.new()
	milestone_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	milestone_label.custom_minimum_size = Vector2(640, 0)
	milestone_label.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	milestone_label.visible = false
	box.add_child(milestone_label)
	loot_check = CheckBox.new()
	loot_check.visible = false
	loot_check.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	loot_check.custom_minimum_size = Vector2(640, 0)
	loot_check.tooltip_text = "The loot becomes the party's in 📒 Progress → Loot (nobody has it yet: give it, or split the coins)"
	box.add_child(loot_check)
	quests_box = VBoxContainer.new()
	quests_box.add_theme_constant_override("separation", 2)
	quests_box.visible = false
	box.add_child(quests_box)
	box.add_child(_caption("Notes"))
	notes_edit = TextEdit.new()
	notes_edit.custom_minimum_size = Vector2(640, 110)
	notes_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	notes_edit.placeholder_text = "Loose ends, loot, what the party learned…"
	box.add_child(notes_edit)
	confirmed.connect(func() -> void: ended.emit(result()))
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


## [param summary]: CampaignRun.summary(); [param data]: encounter.json; [param can_award]: a party exists; [param loot]:
## CampaignRun.loot_waiting(); [param quests]: CampaignRun.open_quests(); [param advancement]: the campaign's (a
## ready-made encounter awards only at its milestones unless the campaign counts XP).
func setup(enc_title: String, summary: Dictionary, data: Dictionary, can_award: bool, loot: Array = [],
		quests: Array[Dictionary] = [], advancement: String = "milestone") -> void:
	_summary = summary
	title = "🏁 End encounter — %s" % enc_title
	summary_edit.text = str(summary.get("text", ""))
	if summary_edit.text == "no fighting logged":
		summary_edit.text = ""
	var source := "the table's whole log" if summary.get("source") == "memory" else "the log the map keeps (its last 200 lines)"
	var started := Coerce.to_float(summary.get("started"), 0.0)
	var local := int(started) + int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	facts_label.text = "From %s%s: %s" % [source,
		" since %s" % Time.get_datetime_string_from_unix_time(local, true) if started > 0.0 else "",
		str(summary.get("text", ""))]
	xp_spin.value = Coerce.to_int(data.get("xp"), 0)
	notes_edit.text = Coerce.to_str(data.get("notes"), "")
	milestone = Coerce.to_str(data.get("milestone"), "").strip_edges()
	milestone_label.text = "🏁 Milestone: " + milestone
	milestone_label.visible = milestone != ""
	var by_template := data.has(TemplateInstaller.KEY) or data.has("milestone")
	award_check.visible = can_award
	award_check.button_pressed = can_award and (not by_template or milestone != "" or advancement == "xp")
	if milestone != "" and advancement != "xp":
		award_check.text = "Award the milestone to the party next"
	var what := PackedStringArray()
	for x: Variant in loot:
		var coins := CampaignLoot.clean_coins((x as Dictionary).get("coins")) if typeof(x) == TYPE_DICTIONARY else {}
		what.append(CampaignLoot.coins_text(coins) if not coins.is_empty() else CampaignLoot.describe(x))
	loot_check.visible = not what.is_empty()
	loot_check.text = "💰 Record the loot found here: " + " · ".join(what)
	loot_check.button_pressed = true
	SheetUI.clear(quests_box)
	quest_checks.clear()
	quests_box.visible = not quests.is_empty()
	if not quests.is_empty():
		quests_box.add_child(_caption("Quests"))
	for q in quests:
		var c := CheckBox.new()
		c.text = "Done: %s" % q["title"]
		c.button_pressed = bool(q.get("ends", false))
		c.tooltip_text = "This encounter resolves it" if c.button_pressed else "Leave it open, or tick it if the party finished it here"
		quests_box.add_child(c)
		quest_checks[str(q["id"])] = c
	var skipped := _current_ticks()
	skipped["loot"] = false
	skipped["award"] = award_check.button_pressed and not by_template
	for id: String in skipped["quests"]:
		skipped["quests"][id] = false
	_ticks = {"cleared": _current_ticks(), "skipped": skipped}
	status = "cleared"
	set_status("cleared")


func set_status(s: String) -> void:
	var next := "skipped" if s == "skipped" else "cleared"
	if next != status and _ticks.has(status):
		_ticks[status] = _current_ticks()
	status = next
	cleared_button.set_pressed_no_signal(status == "cleared")
	skipped_button.set_pressed_no_signal(status == "skipped")
	if _ticks.has(status):
		_apply_ticks(_ticks[status])


func result() -> Dictionary:
	return {"status": status, "summary": summary_edit.text.strip_edges(), "rounds": int(_summary.get("rounds", 0)),
		"defeated": Array(_summary.get("defeated", PackedStringArray())), "pcs_downed": Array(_summary.get("pcs_downed", PackedStringArray())),
		"allies_down": Array(_summary.get("allies_down", PackedStringArray())),
		"xp": int(xp_spin.value), "notes": notes_edit.text, "award": award_check.visible and award_check.button_pressed,
		"loot": loot_check.visible and loot_check.button_pressed, "quests_done": done_quests(), "milestone": milestone}


func done_quests() -> PackedStringArray:
	var out := PackedStringArray()
	for id: String in quest_checks:
		if (quest_checks[id] as CheckBox).button_pressed:
			out.append(id)
	return out


func _current_ticks() -> Dictionary:
	var quests := {}
	for id: String in quest_checks:
		quests[id] = (quest_checks[id] as CheckBox).button_pressed
	return {"loot": loot_check.button_pressed, "award": award_check.button_pressed, "quests": quests}


func _apply_ticks(ticks: Dictionary) -> void:
	loot_check.button_pressed = bool(ticks.get("loot", false))
	award_check.button_pressed = bool(ticks.get("award", false))
	var quests: Dictionary = ticks.get("quests", {})
	for id: String in quest_checks:
		(quest_checks[id] as CheckBox).button_pressed = bool(quests.get(id, false))


func _kind(parent: Control, text: String, group: ButtonGroup, s: String) -> Button:
	var b := Button.new()
	b.text = text
	b.toggle_mode = true
	b.button_group = group
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(func() -> void: set_status(s))
	parent.add_child(b)
	return b


static func _caption(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"LauncherDim"
	return l
