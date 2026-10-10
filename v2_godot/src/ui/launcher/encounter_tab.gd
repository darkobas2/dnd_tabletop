class_name EncounterTab
extends VBoxContainer

## The Encounter tab: the saved creatures of the selected map folder (kept as they are) and
## the "add at launch" rows (monsters, then the party) from the adventure config.

signal roster_edited()
## A monster row with creatures saved on the map was removed (the launcher offers to remove them too).
signal saved_row_removed(row: Dictionary)

var clear_btn: Button
var roster_empty_lbl: Label
var saved_panel: PanelContainer
var saved_text: RichTextLabel
var rows_box: VBoxContainer

var _saved_title: Label
var _rows_title: Label
var _thumbs: ThumbnailLoader = null
var _familiars: Array[AssetScanner.TokenInfo] = []
var _familiars_changed := false
var _row_nodes: Dictionary = {} # token_path -> Array[RosterRow]
var _roster: AdventureRoster = null


func _init() -> void:
	add_theme_constant_override("separation", 10)
	saved_panel = PanelContainer.new()
	saved_panel.theme_type_variation = &"LauncherInset"
	add_child(saved_panel)
	var saved_box := VBoxContainer.new()
	saved_box.add_theme_constant_override("separation", 4)
	saved_panel.add_child(saved_box)
	_saved_title = Label.new()
	_saved_title.theme_type_variation = &"LauncherHeading"
	saved_box.add_child(_saved_title)
	saved_text = RichTextLabel.new()
	saved_text.bbcode_enabled = true
	saved_text.fit_content = true
	saved_text.scroll_active = false
	saved_text.selection_enabled = false
	saved_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	saved_box.add_child(saved_text)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	add_child(head)
	_rows_title = Label.new()
	_rows_title.theme_type_variation = &"LauncherHeading"
	_rows_title.text = "Add at launch"
	head.add_child(_rows_title)
	var hint := Label.new()
	hint.theme_type_variation = &"LauncherDim"
	hint.text = "Pick monsters and party members from the tabs. Rows reuse saved creatures of the same token first and add the rest as new."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(hint)
	clear_btn = Button.new()
	clear_btn.text = "Clear rows"
	clear_btn.tooltip_text = "Remove every row: the launch adds no creatures.\nSaved creatures of the map folder are kept (\"Start fresh\" removes them)."
	clear_btn.focus_mode = Control.FOCUS_NONE
	head.add_child(clear_btn)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	rows_box = VBoxContainer.new()
	rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows_box.add_theme_constant_override("separation", 6)
	scroll.add_child(rows_box)
	roster_empty_lbl = Label.new()
	roster_empty_lbl.theme_type_variation = &"LauncherDim"
	roster_empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows_box.add_child(roster_empty_lbl)


func setup(thumbs: ThumbnailLoader) -> void:
	_thumbs = thumbs
	_thumbs.thumb_ready.connect(_on_thumb_ready)


## Summon tokens offered as familiars on party rows (applied at the next rebuild).
func set_familiars(familiars: Array[AssetScanner.TokenInfo]) -> void:
	for i in maxi(familiars.size(), _familiars.size()):
		if i >= familiars.size() or i >= _familiars.size() or familiars[i].path != _familiars[i].path:
			_familiars_changed = true
			break
	_familiars = familiars


## Refresh after the map or the rows changed: rows that are unchanged keep their widgets (only
## the saved-count badges and Qty floors move); anything else rebuilds.
func refresh(roster: AdventureRoster, folder_name: String) -> void:
	if _roster == roster and not _familiars_changed and _same_rows(roster):
		refresh_saved(folder_name)
	else:
		rebuild(roster, folder_name)


func _same_rows(roster: AdventureRoster) -> bool:
	var nodes: Array[RosterRow] = []
	for c in rows_box.get_children():
		if c is RosterRow:
			nodes.append(c)
	if nodes.size() != roster.rows.size():
		return false
	for i in nodes.size():
		var row: Dictionary = roster.rows[i]
		if not is_same(nodes[i].row, row) or nodes[i].art_path != row["art_path"] or nodes[i].token_path != row["token_path"]:
			return false
	return true


## Full rebuild of the row widgets (load, add, remove); edits never rebuild.
func rebuild(roster: AdventureRoster, folder_name: String) -> void:
	_roster = roster
	_familiars_changed = false
	for c in rows_box.get_children():
		if c != roster_empty_lbl:
			rows_box.remove_child(c)
			c.queue_free()
	_row_nodes.clear()
	var paths := PackedStringArray()
	var section := ""
	for row in roster.rows:
		if row["kind"] != section:
			section = row["kind"]
			var l := Label.new()
			l.theme_type_variation = &"LauncherDim"
			l.text = "Monsters" if section == "token" else "Party"
			rows_box.add_child(l)
		var node := RosterRow.new(row, _familiars)
		node.changed.connect(func(_r: Dictionary) -> void: roster_edited.emit())
		node.removed.connect(_on_row_removed)
		rows_box.add_child(node)
		var path: String = row["art_path"]
		if path != "":
			if not _row_nodes.has(path):
				_row_nodes[path] = []
			(_row_nodes[path] as Array).append(node)
			if not paths.has(path):
				paths.append(path)
	rows_box.move_child(roster_empty_lbl, rows_box.get_child_count() - 1)
	roster_empty_lbl.visible = roster.rows.is_empty()
	refresh_saved(folder_name)
	if not paths.is_empty():
		_thumbs.request(paths)


## Saved-creature summary and per-row badges (after the map folder changed).
func refresh_saved(folder_name: String) -> void:
	if _roster == null:
		return
	var n := _roster.saved.size()
	if folder_name == "":
		_saved_title.text = "Saved creatures"
		saved_text.text = "[color=#94a3b8]Select a map to see what its folder holds.[/color]"
	elif n == 0:
		_saved_title.text = "Saved creatures: none in %s" % folder_name
		saved_text.text = "[color=#94a3b8]The table starts with the rows below only.[/color]"
	else:
		_saved_title.text = "Saved creatures: %d in %s (kept exactly as they are)" % [n, folder_name]
		var parts := PackedStringArray()
		for c in _roster.saved:
			var color := "#60a5fa" if c.is_player else "#f87171"
			var state := "%d/%d" % [c.hp, c.hp_max]
			if not c.conditions.is_empty():
				state += " · " + ", ".join(c.conditions)
			parts.append("[color=%s]%s[/color] [color=#64748b]%s[/color]" % [color, _bb(c.name), _bb(state)])
		saved_text.text = "   ".join(parts)
	if _roster.rows.is_empty():
		roster_empty_lbl.text = ("No rows: the %d saved creature%s open as they are. " % [n, "" if n == 1 else "s"] if n > 0 else "No creatures yet. ") \
			+ "Click monsters or party members in the tabs above to add rows."
	for path: Variant in _row_nodes:
		for node: RosterRow in _row_nodes[path]:
			node.refresh_saved()


## Names come from config files: brackets must not be read as bbcode.
static func _bb(s: String) -> String:
	return s.replace("[", "\u0001").replace("]", "[rb]").replace("\u0001", "[lb]")


func _on_row_removed(row: Dictionary) -> void:
	if _roster == null:
		return
	_roster.remove_row(row)
	for path: Variant in _row_nodes.keys():
		var nodes: Array = _row_nodes[path]
		for node: RosterRow in nodes.duplicate():
			if node.row == row:
				nodes.erase(node)
				rows_box.remove_child(node)
				node.queue_free()
		if nodes.is_empty():
			_row_nodes.erase(path)
	_remove_empty_sections()
	roster_empty_lbl.visible = _roster.rows.is_empty()
	roster_edited.emit()
	if row["kind"] != "party" and int(row["saved"]) > 0:
		saved_row_removed.emit(row)


func _remove_empty_sections() -> void:
	var children := rows_box.get_children()
	for i in children.size():
		var c: Node = children[i]
		if c is Label and c != roster_empty_lbl:
			var next: Node = children[i + 1] if i + 1 < children.size() else null
			if next == null or not (next is RosterRow):
				rows_box.remove_child(c)
				c.queue_free()


func _on_thumb_ready(path: String, tex: Texture2D) -> void:
	for node: RosterRow in _row_nodes.get(path, []):
		if is_instance_valid(node):
			node.set_thumbnail(tex)
