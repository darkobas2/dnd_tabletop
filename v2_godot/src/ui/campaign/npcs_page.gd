class_name NpcsPage
extends ProgressPage

## NPCs the party met: their attitude toward the party (the 5e Friendly / Indifferent / Hostile), where they are, notes.

var name_add: LineEdit
var attitude_add: OptionButton
var tree: Tree
var detail: VBoxContainer
var name_edit: LineEdit
var attitude_option: OptionButton
var where_edit: LineEdit
var notes_edit: TextEdit
var selected := ""

var _filling := false


func _init() -> void:
	super()
	name = "NPCs"
	var add_row := SheetUI.hbox(self, 6)
	name_add = line_edit("Someone the party met, e.g. Odo Brack")
	name_add.text_submitted.connect(func(_t: String) -> void: add_npc(name_add.text, _attitude(attitude_add.selected)))
	add_row.add_child(name_add)
	attitude_add = _attitude_option()
	attitude_add.select(1)
	add_row.add_child(attitude_add)
	button(add_row, "＋ Add NPC", "Add them to the campaign's NPCs", func() -> void:
		add_npc(name_add.text, _attitude(attitude_add.selected)), &"AccentButton")
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	tree = make_tree(PackedStringArray(["NPC", "Attitude", "Where"]))
	tree.custom_minimum_size = Vector2(420, 0)
	tree.set_column_custom_minimum_width(1, 120)
	tree.set_column_custom_minimum_width(2, 170)
	tree.size_flags_stretch_ratio = 0.8
	tree.item_selected.connect(func() -> void:
		var it := tree.get_selected()
		if it != null:
			select_npc(str(it.get_metadata(0))))
	split.add_child(tree)
	detail = VBoxContainer.new()
	detail.add_theme_constant_override("separation", 6)
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(detail)
	name_edit = line_edit("Name")
	name_edit.text_changed.connect(func(_t: String) -> void:
		if not _filling:
			queue_save("fields", _save_fields.bind(selected)))
	detail.add_child(name_edit)
	var arow := SheetUI.hbox(detail, 6)
	arow.add_child(SheetUI.dim("Attitude"))
	attitude_option = _attitude_option()
	attitude_option.item_selected.connect(func(i: int) -> void:
		if not _filling:
			set_attitude(selected, _attitude(i)))
	arow.add_child(attitude_option)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	arow.add_child(sp)
	button(arow, "✕ Remove", "Remove this NPC", func() -> void: remove(selected), &"DangerButton")
	where_edit = line_edit("Where, e.g. Hollowell, the Lantern Lodge")
	where_edit.text_changed.connect(func(_t: String) -> void:
		if not _filling:
			queue_save("fields", _save_fields.bind(selected)))
	detail.add_child(where_edit)
	heading(detail, "Notes")
	notes_edit = text_edit("What they want, what they know, how the party treated them", 160)
	notes_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	notes_edit.text_changed.connect(func() -> void:
		if not _filling:
			queue_save("fields", _save_fields.bind(selected)))
	detail.add_child(notes_edit)


func refresh() -> void:
	tree.clear()
	var root := tree.create_item()
	var list := CampaignLoot.entries(progress.get("npcs"))
	for n: Dictionary in list:
		var a := CampaignJournal.attitude_of(n)
		var it := tree.create_item(root)
		it.set_text(0, Coerce.to_str(n.get("name"), "?"))
		it.set_text(1, "%s %s" % [CampaignJournal.ATTITUDE_ICONS[a], CampaignJournal.ATTITUDE_LABELS[a]])
		it.set_custom_color(1, ThemeBuilder.OK if a == "friendly" else (ThemeBuilder.DANGER if a == "hostile" else ThemeBuilder.TEXT_DIM))
		it.set_text(2, Coerce.to_str(n.get("where"), ""))
		it.set_tooltip_text(0, Coerce.to_str(n.get("notes"), ""))
		it.set_metadata(0, n["id"])
	if CampaignLoot.index_of(list, selected) < 0:
		selected = str(list[0]["id"]) if not list.is_empty() else ""
	select_npc(selected)


func select_npc(id: String) -> void:
	flush_pending()
	selected = id
	var list := CampaignLoot.entries(progress.get("npcs"))
	var i := CampaignLoot.index_of(list, id)
	detail.visible = i >= 0
	if i < 0:
		return
	_filling = true
	var n: Dictionary = list[i]
	name_edit.text = Coerce.to_str(n.get("name"), "")
	attitude_option.select(CampaignJournal.ATTITUDES.find(CampaignJournal.attitude_of(n)))
	where_edit.text = Coerce.to_str(n.get("where"), "")
	notes_edit.text = Coerce.to_str(n.get("notes"), "")
	_filling = false
	var root := tree.get_root()
	for it in (root.get_children() if root != null else []):
		if str(it.get_metadata(0)) == id and not it.is_selected(0):
			it.select(0)


func add_npc(text: String, attitude: String = "indifferent") -> bool:
	var t := text.strip_edges()
	if t == "":
		return false
	var n := CampaignJournal.new_npc(t, attitude, "", CampaignTracker.stamp(dir, here, encounter_title(here) if here != "" else ""))
	if here != "":
		n["where"] = encounter_title(here)
	if not write(func(p: Dictionary) -> Dictionary:
		var all: Array = p["npcs"] if typeof(p.get("npcs")) == TYPE_ARRAY else []
		all.append(n)
		p["npcs"] = all
		return p, CampaignJournal.npc_line({}, n), "npc"):
		return false
	name_add.text = ""
	selected = str(n["id"])
	refresh()
	return true


func set_attitude(id: String, attitude: String) -> bool:
	flush_pending()
	var list := CampaignLoot.entries(progress.get("npcs"))
	var i := CampaignLoot.index_of(list, id)
	if i < 0:
		return false
	var after: Dictionary = (list[i] as Dictionary).duplicate(true)
	after["attitude"] = attitude
	return write(func(p: Dictionary) -> Dictionary:
		p["npcs"] = QuestsPage._replaced(p.get("npcs"), id, after)
		return p, CampaignJournal.npc_line(list[i], after), "npc")


func remove(id: String) -> bool:
	if id == "":
		return false
	drop_pending()
	return write(func(p: Dictionary) -> Dictionary:
		var all: Array = p["npcs"] if typeof(p.get("npcs")) == TYPE_ARRAY else []
		p["npcs"] = all.filter(func(x: Variant) -> bool:
			return not (typeof(x) == TYPE_DICTIONARY and (x as Dictionary).get("id") == id))
		return p)


func _save_fields(id: String) -> void:
	var list := CampaignLoot.entries(progress.get("npcs"))
	var i := CampaignLoot.index_of(list, id)
	if i < 0:
		return
	var after: Dictionary = (list[i] as Dictionary).duplicate(true)
	if name_edit.text.strip_edges() != "":
		after["name"] = name_edit.text.strip_edges().left(CampaignJournal.MAX_TITLE)
	after["where"] = where_edit.text.strip_edges()
	after["notes"] = notes_edit.text
	if CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		p["npcs"] = QuestsPage._replaced(p.get("npcs"), id, after)
		return p) != OK:
		message.emit("Not saved: " + CampaignTracker.last_error, &"error")
		return
	progress = CampaignTracker.progress(dir)
	for it in tree.get_root().get_children():
		if str(it.get_metadata(0)) == id:
			it.set_text(0, str(after["name"]))
			it.set_text(2, str(after["where"]))


static func _attitude_option() -> OptionButton:
	var o := OptionButton.new()
	for a in CampaignJournal.ATTITUDES:
		o.add_item("%s %s" % [CampaignJournal.ATTITUDE_ICONS[a], CampaignJournal.ATTITUDE_LABELS[a]])
	return o


static func _attitude(i: int) -> String:
	return CampaignJournal.ATTITUDES[clampi(i, 0, CampaignJournal.ATTITUDES.size() - 1)]
