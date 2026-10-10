class_name SpellPicker
extends VBoxContainer

## A searchable list of spells with checkboxes (the level-up's spell choices, the Spells editor): name, level and school,
## the text on hover, "2 of 2" chosen. Picking more than the count is allowed with a warning (decision D6).

signal changed(ids: PackedStringArray)

var db: RulesDB
var count := 0
## The count is a minimum (a Wizard's spellbook), not a limit.
var at_least := false
var tree: Tree
var search: LineEdit
var counter: Label
var chosen_label: Label

var _ids: PackedStringArray = []
var _chosen: PackedStringArray = []


func _init() -> void:
	add_theme_constant_override("separation", 4)
	var top := SheetUI.hbox(self, 8)
	search = LineEdit.new()
	search.placeholder_text = "Search spells"
	search.clear_button_enabled = true
	search.custom_minimum_size = Vector2(200, 0)
	search.text_changed.connect(func(_t: String) -> void: _fill())
	top.add_child(search)
	counter = Label.new()
	counter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	counter.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top.add_child(counter)
	tree = Tree.new()
	tree.columns = 3
	tree.hide_root = true
	tree.select_mode = Tree.SELECT_ROW
	tree.column_titles_visible = false
	tree.set_column_expand(0, true)
	tree.set_column_expand(1, false)
	tree.set_column_custom_minimum_width(1, 70)
	tree.set_column_expand(2, false)
	tree.set_column_custom_minimum_width(2, 120)
	tree.custom_minimum_size = Vector2(380, 150)
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.item_edited.connect(_on_edited)
	add_child(tree)
	chosen_label = Label.new()
	chosen_label.theme_type_variation = &"DimLabel"
	chosen_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	chosen_label.custom_minimum_size = Vector2(360, 0)
	add_child(chosen_label)


## [param ids] in the order given (callers sort them); [param picked] are ticked.
func setup(p_db: RulesDB, ids: PackedStringArray, p_count: int, picked: PackedStringArray = PackedStringArray()) -> void:
	db = p_db
	_ids = ids
	count = p_count
	_chosen = picked.duplicate()
	# A list of cantrips needs no level column: the names get the room.
	var levels := Array(ids).any(func(sid: String) -> bool: return int(db.spell(sid).get("level", 0)) > 0)
	if not levels and not ids.is_empty():
		tree.columns = 2
		tree.set_column_expand(1, false)
		tree.set_column_custom_minimum_width(1, 120)
	_fill()


func chosen() -> PackedStringArray:
	return _chosen.duplicate()


## Another list to pick from (the chosen ones stay).
func set_ids(ids: PackedStringArray) -> void:
	_ids = ids
	_fill()


## Ticks exactly [param ids] (tests, presets).
func set_chosen(ids: PackedStringArray) -> void:
	_chosen = ids.duplicate()
	_fill()
	changed.emit(chosen())


func _fill() -> void:
	tree.clear()
	var root := tree.create_item()
	var needle := search.text.strip_edges().to_lower()
	for sid in _ids:
		var sp := db.spell(sid)
		var title := str(sp.get("name", sid))
		if needle != "" and not title.to_lower().contains(needle) and not sid in _chosen:
			continue
		var it := tree.create_item(root)
		it.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
		it.set_editable(0, true)
		it.set_checked(0, sid in _chosen)
		it.set_text(0, title)
		it.set_metadata(0, sid)
		var lvl := int(sp.get("level", 0))
		if tree.columns == 3:
			it.set_text(1, "cantrip" if lvl == 0 else SpellMath.ordinal(lvl))
		var tags := PackedStringArray([str(sp.get("school", "")).capitalize()])
		if Coerce.to_bool(sp.get("concentration"), false):
			tags.append("C")
		if Coerce.to_bool(sp.get("ritual"), false):
			tags.append("R")
		it.set_text(tree.columns - 1, " · ".join(tags))
		for col in tree.columns:
			it.set_custom_color(col, ThemeBuilder.TEXT if col == 0 else ThemeBuilder.TEXT_DIM)
		it.set_tooltip_text(0, SheetSpellsTab.spell_hint(sp, sid))
	_update_counter()


func _on_edited() -> void:
	var it := tree.get_edited()
	if it == null:
		return
	var sid := str(it.get_metadata(0))
	if it.is_checked(0) and not sid in _chosen:
		_chosen.append(sid)
	elif not it.is_checked(0) and sid in _chosen:
		_chosen.remove_at(_chosen.find(sid))
	_update_counter()
	changed.emit(chosen())


func _update_counter() -> void:
	counter.text = ("%d (at least %d)" if at_least else "%d of %d chosen") % [_chosen.size(), count]
	var names := PackedStringArray()
	for sid in _chosen:
		names.append(str(db.spell(sid).get("name", sid)) if db != null else sid)
	chosen_label.text = "Chosen: " + ", ".join(names) if not names.is_empty() else ""
	var col := ThemeBuilder.OK if _chosen.size() == count or (at_least and _chosen.size() > count) \
		else (ThemeBuilder.WARN if _chosen.size() > count else ThemeBuilder.TEXT_DIM)
	counter.add_theme_color_override("font_color", col)
