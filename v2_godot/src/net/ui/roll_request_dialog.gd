class_name RollRequestDialog
extends AcceptDialog

## "Ask for a roll": a check or saving throw the chosen players roll on their phones (decision D24), with an optional DC
## (hidden from them unless shown) and who sees the result: everyone, only the DM, or blind (the player does not either).

## After the request went out: a line for the DM ("Asked Mira and Bram for a Perception check (DC 15).").
signal asked(text: String)

const KINDS: PackedStringArray = ["skill", "ability", "save"]
const KIND_LABELS: PackedStringArray = ["Skill check", "Ability check", "Saving throw"]
const VIS: PackedStringArray = ["public", "dm", "blind"]
const VIS_LABELS: PackedStringArray = ["Everyone sees the result", "Only I see the result", "Blind: only I see it, not even the player"]
const ABILITIES: PackedStringArray = ["STR", "DEX", "CON", "INT", "WIS", "CHA"]

## seat id -> CheckBox
var checks := {}
## seat id -> the character's name for the DM (with the player's)
var _names := {}
var kind_pick: OptionButton
var key_pick: OptionButton
var dc_spin: SpinBox
var show_dc: CheckBox
var vis_pick: OptionButton
var note_edit: LineEdit
var warn_label: Label
var _keys := PackedStringArray()


func _init() -> void:
	title = "🎲 Ask for a roll"
	ok_button_text = "Ask"
	dialog_hide_on_ok = false
	min_size = Vector2i(520, 0)
	confirmed.connect(func() -> void:
		if ask():
			hide())
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


## Every seat with a ticked box for [param preselect] (empty: those with a phone).
func setup(preselect: PackedStringArray = PackedStringArray()) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	box.add_child(PlayerViewPopup.dim_label("Who rolls"))
	var who := GridContainer.new()
	who.columns = 2
	who.add_theme_constant_override("h_separation", 18)
	box.add_child(who)
	for row: Dictionary in PlayerView.get_seat_rows():
		if row.get("missing", false):
			continue
		var c := CheckBox.new()
		var online := int(row.get("devices", 0)) > 0
		var nm := PlayerDesk.dm_name(row, str(row["name"]))
		c.text = nm + ("" if row.get("on_map", true) else "  · not on this map") + ("  📱" if online else "")
		c.tooltip_text = "Has a phone connected" if online else "No phone connected: the request waits until one is"
		c.focus_mode = Control.FOCUS_NONE
		c.button_pressed = str(row["id"]) in preselect or (preselect.is_empty() and online)
		c.toggled.connect(func(_on: bool) -> void: _validate())
		who.add_child(c)
		checks[str(row["id"])] = c
		_names[str(row["id"])] = nm
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	box.add_child(grid)
	grid.add_child(PlayerViewPopup.dim_label("Roll"))
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 6)
	grid.add_child(line)
	kind_pick = OptionButton.new()
	for t in KIND_LABELS:
		kind_pick.add_item(t)
	kind_pick.item_selected.connect(func(_i: int) -> void: _fill_keys())
	line.add_child(kind_pick)
	key_pick = OptionButton.new()
	key_pick.custom_minimum_size = Vector2(180, 0)
	line.add_child(key_pick)
	grid.add_child(PlayerViewPopup.dim_label("DC"))
	var dc_line := HBoxContainer.new()
	dc_line.add_theme_constant_override("separation", 8)
	grid.add_child(dc_line)
	dc_spin = SpinBox.new()
	dc_spin.min_value = 0
	dc_spin.max_value = 30
	dc_spin.value = 0
	dc_spin.tooltip_text = "0 = no DC; you see whether each roll beats it"
	dc_line.add_child(dc_spin)
	show_dc = CheckBox.new()
	show_dc.text = "Tell the players the DC"
	show_dc.focus_mode = Control.FOCUS_NONE
	dc_line.add_child(show_dc)
	grid.add_child(PlayerViewPopup.dim_label("Result"))
	vis_pick = OptionButton.new()
	for t in VIS_LABELS:
		vis_pick.add_item(t)
	grid.add_child(vis_pick)
	grid.add_child(PlayerViewPopup.dim_label("Note"))
	note_edit = LineEdit.new()
	note_edit.max_length = PlayerDesk.MAX_NOTE
	note_edit.placeholder_text = "e.g. to spot the ambush (the players see it)"
	grid.add_child(note_edit)
	warn_label = Label.new()
	warn_label.add_theme_color_override("font_color", PlayerViewPopup.COLOR_GOLD)
	box.add_child(warn_label)
	_fill_keys()
	_validate()


## Sends the request; false (with the reason shown) when nobody is chosen.
func ask() -> bool:
	var ids := chosen()
	if ids.is_empty():
		_validate()
		return false
	var spec := {"kind": KINDS[kind_pick.selected], "key": _keys[key_pick.selected], "dc": int(dc_spin.value),
		"vis": VIS[vis_pick.selected], "show_dc": show_dc.button_pressed, "note": note_edit.text}
	var rids: PackedStringArray = PlayerView.requests.request_roll(ids, spec)
	if rids.is_empty():
		warn_label.text = "Nothing was asked."
		return false
	var names := PackedStringArray()
	for id in ids:
		names.append(str(_names[id]))
	var what := PlayerDesk.request_label(str(spec["kind"]), str(spec["key"])) + (" check" if spec["kind"] == "skill" else "")
	asked.emit("Asked %s for %s%s." % [" and ".join(names) if names.size() <= 2 else ", ".join(names), _article(what) + what,
		" (DC %d)" % int(spec["dc"]) if int(spec["dc"]) > 0 else ""])
	return true


## The ticked seats.
func chosen() -> PackedStringArray:
	var out := PackedStringArray()
	for id: String in checks:
		if (checks[id] as CheckBox).button_pressed:
			out.append(id)
	return out


## Picks the check: [param kind] skill | ability | save, [param key] a skill id or an ability.
func select(kind: String, key: String) -> void:
	kind_pick.select(maxi(0, KINDS.find(kind)))
	_fill_keys()
	key_pick.select(maxi(0, _keys.find(key)))


func _fill_keys() -> void:
	key_pick.clear()
	_keys.clear()
	if KINDS[kind_pick.selected] == "skill":
		var db := RulesDB.load_ruleset()
		for sid in db.skill_ids():
			_keys.append(sid)
			key_pick.add_item(db.skill_name(sid))
	else:
		for ab in ABILITIES:
			_keys.append(ab)
			key_pick.add_item(PlayerActions.ABILITY_NAMES[ab])
	var perception := _keys.find("perception")
	key_pick.select(perception if perception >= 0 else 0)


func _validate() -> void:
	get_ok_button().disabled = chosen().is_empty()
	warn_label.text = "Tick at least one player." if chosen().is_empty() else ""


static func _article(label: String) -> String:
	return "an " if label.left(1) in ["A", "E", "I", "O", "U"] else "a "
