class_name XpAwardDialog
extends ConfirmationDialog

## Experience for the characters who took part, split equally, or a milestone level (decision D16). Each line shows the
## XP against the edition's next threshold and whether a level up becomes available; applied through CharacterSync.

signal awarded(lines: PackedStringArray)
signal message(text: String, kind: StringName)

const XP := &"xp"
const MILESTONE := &"milestone"

var sync: CharacterSync = null
var award_kind: StringName = XP
var xp_button: Button
var milestone_button: Button
var amount_spin: SpinBox
var share_label: Label
var amount_row: HBoxContainer
## Why the award is due (an encounter's milestone); hidden when empty.
var note_label: Label
## One per character: {character_id, name, check: CheckBox, info: Label}.
var rows: Array[Dictionary] = []

var _list: VBoxContainer


func _init() -> void:
	name = "XpAwardDialog"
	theme = ThemeBuilder.create_theme()
	title = "🏆 Award XP or a milestone"
	ok_button_text = "Award"
	exclusive = true
	min_size = Vector2i(640, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	note_label = SheetUI.dim("", 610)
	note_label.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	note_label.visible = false
	box.add_child(note_label)
	var kinds := SheetUI.hbox(box, 4)
	var group := ButtonGroup.new()
	xp_button = _kind_button(kinds, "⭐ Experience points", group, XP)
	milestone_button = _kind_button(kinds, "🏁 Milestone: one level", group, MILESTONE)
	amount_row = SheetUI.hbox(box, 8)
	amount_row.add_child(SheetUI.dim("Total XP"))
	amount_spin = SheetUI.spin(0, 999999, 110, "XP of the encounter (defeated monsters, goals); split equally")
	amount_spin.value_changed.connect(func(_v: float) -> void: _refresh())
	amount_row.add_child(amount_spin)
	share_label = SheetUI.dim("")
	amount_row.add_child(share_label)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(610, 220)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(scroll)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 4)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list)
	confirmed.connect(func() -> void: apply())
	visibility_changed.connect(func() -> void:
		if visible:
			_focus_amount.call_deferred()
		else:
			queue_free())


func _kind_button(parent: Control, text: String, group: ButtonGroup, kind: StringName) -> Button:
	var b := Button.new()
	b.text = text
	b.toggle_mode = true
	b.button_group = group
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(func() -> void: set_kind(kind))
	parent.add_child(b)
	return b


func _focus_amount() -> void:
	if is_inside_tree() and amount_row.visible:
		amount_spin.get_line_edit().grab_focus()
		amount_spin.get_line_edit().select_all()


## The characters [param ids]; [param chosen] (empty = all) are ticked: the ones who took part.
func setup(p_sync: CharacterSync, ids: PackedStringArray, chosen: PackedStringArray = PackedStringArray()) -> void:
	sync = p_sync if p_sync != null else CharacterSync.new()
	for id in ids:
		var rec := sync.live_record(id)
		if rec.is_empty():
			continue
		var row := SheetUI.hbox(_list, 8)
		var check := CheckBox.new()
		check.text = Coerce.to_str(rec.get("name"), id)
		check.focus_mode = Control.FOCUS_NONE
		check.custom_minimum_size = Vector2(170, 0)
		check.button_pressed = chosen.is_empty() or id in chosen
		check.toggled.connect(func(_on: bool) -> void: _refresh())
		row.add_child(check)
		var info := SheetUI.dim("", 420)
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(info)
		rows.append({"character_id": id, "name": check.text, "check": check, "info": info})
	if rows.is_empty():
		_list.add_child(SheetUI.dim("No character to award."))
	var any_xp := rows.any(func(r: Dictionary) -> bool:
		return Advancement.mode_of(sync.live_record(str(r["character_id"]))) == "xp")
	set_kind(XP if any_xp or rows.is_empty() else MILESTONE)


func set_note(text: String) -> void:
	note_label.text = text
	note_label.visible = text != ""


func set_kind(kind: StringName) -> void:
	award_kind = MILESTONE if kind == MILESTONE else XP
	xp_button.set_pressed_no_signal(award_kind == XP)
	milestone_button.set_pressed_no_signal(award_kind == MILESTONE)
	amount_row.visible = award_kind == XP
	_refresh()


func chosen_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for r in rows:
		if (r["check"] as CheckBox).button_pressed:
			out.append(str(r["character_id"]))
	return out


## XP each chosen character gets.
func share() -> int:
	return int(Advancement.split(int(amount_spin.value), chosen_ids().size())["each"])


func _refresh() -> void:
	var n := chosen_ids().size()
	var split := Advancement.split(int(amount_spin.value), n)
	share_label.text = "%s XP each for %d character%s%s" % [Advancement.format_xp(int(split["each"])), n, "" if n == 1 else "s",
		" (%d left over)" % int(split["remainder"]) if int(split["remainder"]) > 0 and n > 0 else ""]
	for r in rows:
		var rec := sync.live_record(str(r["character_id"]))
		var on := (r["check"] as CheckBox).button_pressed
		(r["info"] as Label).text = _line(rec, int(split["each"]) if on else 0, on)
		(r["info"] as Label).add_theme_color_override("font_color", ThemeBuilder.TEXT_DIM if on else ThemeBuilder.TEXT_FAINT)
	get_ok_button().disabled = n == 0 or (award_kind == XP and int(amount_spin.value) <= 0)


## "Level 3 · 900 → 1,200 / 2,700 XP · ▲ Level 4 available".
func _line(rec: Dictionary, each: int, on: bool) -> String:
	var m := CharacterModel.new(rec)
	var after := rec
	if on and award_kind == XP:
		after = Advancement.award_xp(rec, m, each)
	elif on:
		after = Advancement.grant_milestone(rec, m)
	var st := Advancement.status(after, m)
	var parts := PackedStringArray(["Level %d" % m.total_level()])
	if award_kind == XP or Advancement.xp_of(rec) > 0:
		var xp := Advancement.format_xp(Advancement.xp_of(rec))
		if on and award_kind == XP:
			xp += " → " + Advancement.format_xp(int(st["xp"]))
		parts.append("%s%s XP" % [xp, " / " + Advancement.format_xp(int(st["next"])) if int(st["next"]) > 0 else ""])
	var avail := Advancement.available_text(after, m)
	if avail != "":
		parts.append("▲ " + avail)
	return " · ".join(parts)


## Gives every ticked character its share or a milestone; returns the log lines.
func apply() -> PackedStringArray:
	var lines := PackedStringArray()
	var each := share()
	for r in rows:
		if not (r["check"] as CheckBox).button_pressed:
			continue
		var id := str(r["character_id"])
		var rec := sync.live_record(id)
		var m := CharacterModel.new(rec)
		var text := ""
		var change: Callable
		if award_kind == XP:
			var after := Advancement.award_xp(rec, m, each)
			text = "%s gains %s XP (%s)" % [r["name"], Advancement.format_xp(each), Advancement.format_xp(Advancement.xp_of(after))]
			var avail := Advancement.available_text(after, m)
			if avail != "":
				text += ": " + avail.to_lower()
			change = func(x: Dictionary) -> Dictionary: return Advancement.award_xp(x, CharacterModel.new(x), each)
		else:
			var avail := Advancement.available_text(Advancement.grant_milestone(rec, m), m)
			var what := ": " + avail.to_lower() if avail != "" else " (already at the highest level)"
			text = "%s reaches a milestone%s" % [r["name"], what]
			change = func(x: Dictionary) -> Dictionary: return Advancement.grant_milestone(x, CharacterModel.new(x))
		var err := sync.edit(id, change, text, "info")
		if err == OK:
			lines.append(text)
		else:
			message.emit("%s: not saved: %s" % [r["name"], sync.last_error], &"error")
	awarded.emit(lines)
	return lines
