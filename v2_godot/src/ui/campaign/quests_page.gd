class_name QuestsPage
extends ProgressPage

## Quests: open, done or failed, with the DM's notes.

var title_edit: LineEdit
var tree: Tree
var detail: VBoxContainer
var name_edit: LineEdit
var status_option: OptionButton
var notes_edit: TextEdit
var selected := ""

var _filling := false


func _init() -> void:
	super()
	name = "Quests"
	var add_row := SheetUI.hbox(self, 6)
	title_edit = line_edit("A new quest, e.g. Find Pell's map")
	title_edit.text_submitted.connect(func(_t: String) -> void: add_quest(title_edit.text))
	add_row.add_child(title_edit)
	button(add_row, "＋ Add quest", "Add it as an open quest", func() -> void: add_quest(title_edit.text), &"AccentButton")
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	tree = make_tree(PackedStringArray(["Quest", "Status"]))
	tree.custom_minimum_size = Vector2(380, 0)
	tree.set_column_custom_minimum_width(1, 90)
	tree.size_flags_stretch_ratio = 0.8
	tree.item_selected.connect(func() -> void:
		var it := tree.get_selected()
		if it != null:
			select_quest(str(it.get_metadata(0))))
	split.add_child(tree)
	detail = VBoxContainer.new()
	detail.add_theme_constant_override("separation", 6)
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(detail)
	name_edit = line_edit("Quest title")
	name_edit.text_changed.connect(func(_t: String) -> void:
		if not _filling:
			queue_save("title", _save_fields.bind(selected)))
	detail.add_child(name_edit)
	var srow := SheetUI.hbox(detail, 6)
	srow.add_child(SheetUI.dim("Status"))
	status_option = OptionButton.new()
	for s in CampaignJournal.QUEST_STATUSES:
		status_option.add_item("%s %s" % [CampaignJournal.QUEST_ICONS[s], CampaignJournal.QUEST_LABELS[s]])
	status_option.item_selected.connect(func(i: int) -> void:
		if not _filling:
			set_status(selected, CampaignJournal.QUEST_STATUSES[i]))
	srow.add_child(status_option)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	srow.add_child(sp)
	button(srow, "✕ Remove", "Remove this quest", func() -> void: remove(selected), &"DangerButton")
	heading(detail, "Notes")
	notes_edit = text_edit("Who gave it, the reward, what the party knows", 160)
	notes_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	notes_edit.text_changed.connect(func() -> void:
		if not _filling:
			queue_save("notes", _save_fields.bind(selected)))
	detail.add_child(notes_edit)


func refresh() -> void:
	tree.clear()
	var root := tree.create_item()
	var list := CampaignLoot.entries(progress.get("quests"))
	for q: Dictionary in list:
		var st := CampaignJournal.status_of(q)
		var it := tree.create_item(root)
		it.set_text(0, "%s %s" % [CampaignJournal.QUEST_ICONS[st], Coerce.to_str(q.get("title"), "?")])
		it.set_text(1, CampaignJournal.QUEST_LABELS[st])
		it.set_custom_color(1, ThemeBuilder.WARN if st == "open" else (ThemeBuilder.OK if st == "done" else ThemeBuilder.DANGER))
		if st != "open":
			it.set_custom_color(0, ThemeBuilder.TEXT_DIM)
		it.set_tooltip_text(0, Coerce.to_str(q.get("notes"), ""))
		it.set_metadata(0, q["id"])
	if CampaignLoot.index_of(list, selected) < 0:
		selected = str(list[0]["id"]) if not list.is_empty() else ""
	select_quest(selected)


func select_quest(id: String) -> void:
	flush_pending()
	selected = id
	var list := CampaignLoot.entries(progress.get("quests"))
	var i := CampaignLoot.index_of(list, id)
	detail.visible = i >= 0
	if i < 0:
		return
	_filling = true
	var q: Dictionary = list[i]
	name_edit.text = Coerce.to_str(q.get("title"), "")
	status_option.select(CampaignJournal.QUEST_STATUSES.find(CampaignJournal.status_of(q)))
	notes_edit.text = Coerce.to_str(q.get("notes"), "")
	_filling = false
	var root := tree.get_root()
	for it in (root.get_children() if root != null else []):
		if str(it.get_metadata(0)) == id and not it.is_selected(0):
			it.select(0)


func add_quest(text: String) -> bool:
	var t := text.strip_edges()
	if t == "":
		return false
	var q := CampaignJournal.new_quest(t, "", CampaignTracker.stamp(dir, here, encounter_title(here) if here != "" else ""))
	if not write(func(p: Dictionary) -> Dictionary:
		var all: Array = p["quests"] if typeof(p.get("quests")) == TYPE_ARRAY else []
		all.append(q)
		p["quests"] = all
		return p, CampaignJournal.quest_line({}, q), "quest"):
		return false
	title_edit.text = ""
	selected = str(q["id"])
	refresh()
	return true


func set_status(id: String, status: String) -> bool:
	flush_pending()
	var list := CampaignLoot.entries(progress.get("quests"))
	var i := CampaignLoot.index_of(list, id)
	if i < 0:
		return false
	var after := CampaignJournal.with_status(list[i], status, CampaignTracker.stamp(dir))
	return write(func(p: Dictionary) -> Dictionary:
		p["quests"] = _replaced(p.get("quests"), id, after)
		return p, CampaignJournal.quest_line(list[i], after), "quest")


func remove(id: String) -> bool:
	if id == "":
		return false
	drop_pending()
	return write(func(p: Dictionary) -> Dictionary:
		var all: Array = p["quests"] if typeof(p.get("quests")) == TYPE_ARRAY else []
		p["quests"] = all.filter(func(x: Variant) -> bool:
			return not (typeof(x) == TYPE_DICTIONARY and (x as Dictionary).get("id") == id))
		return p)


func _save_fields(id: String) -> void:
	var list := CampaignLoot.entries(progress.get("quests"))
	var i := CampaignLoot.index_of(list, id)
	if i < 0:
		return
	var after: Dictionary = (list[i] as Dictionary).duplicate(true)
	after["title"] = name_edit.text.strip_edges().left(CampaignJournal.MAX_TITLE) if name_edit.text.strip_edges() != "" else after.get("title", "")
	after["notes"] = notes_edit.text
	if CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		p["quests"] = _replaced(p.get("quests"), id, after)
		return p) != OK:
		message.emit("Not saved: " + CampaignTracker.last_error, &"error")
		return
	progress = CampaignTracker.progress(dir)
	for it in tree.get_root().get_children():
		if str(it.get_metadata(0)) == id:
			it.set_text(0, "%s %s" % [CampaignJournal.QUEST_ICONS[CampaignJournal.status_of(after)], after["title"]])


## [param list] with the entry [param id] replaced by [param entry] (other items kept as they are).
static func _replaced(list: Variant, id: String, entry: Dictionary) -> Array:
	var out: Array = (list as Array).duplicate(true) if typeof(list) == TYPE_ARRAY else []
	for i in out.size():
		if typeof(out[i]) == TYPE_DICTIONARY and (out[i] as Dictionary).get("id") == id:
			out[i] = entry.duplicate(true)
	return out
