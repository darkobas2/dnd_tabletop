class_name CharactersTab
extends VBoxContainer

## The Characters tab: the table-wide characters (BASE/_characters) with class and level, rules, sprite and advancement
## (adopt, new, sheet, edit, AI token and ➕ Add to party are answered by the launcher), and below them the folded sprite
## library (set_library: stock character art, a click adds a sprite to the party).

signal adopt_requested()
signal edit_requested(character_id: String)
signal new_requested()
signal sheet_requested(character_id: String)
signal portrait_requested(character_id: String)
signal add_to_party_requested(character_id: String)

const ICON_PX := 40
const COLUMNS: PackedStringArray = ["Name", "Player", "Class / level", "Rules", "Sprite", "Advancement"]
const PARTY_ACTIONS: Array[StringName] = [&"short_rest", &"long_rest", &"award"]

var tree: Tree
var adopt_btn: Button
var new_btn: Button
var sheet_btn: Button
var edit_btn: Button
var portrait_btn: Button
var add_btn: Button
var library_btn: Button
## Character ids in this map's party (set_in_party).
var in_party: PackedStringArray = []
var empty_lbl: Label
var note_lbl: Label
var records: Array[Dictionary] = []

var _thumbs: ThumbnailLoader = null
var _items: Dictionary = {} # sprite path -> Array[TreeItem]


func _init() -> void:
	add_theme_constant_override("separation", 8)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	add_child(head)
	var hint := Label.new()
	hint.theme_type_variation = &"LauncherDim"
	hint.text = "One file per player character, shared by every map: HP, spell slots, hit dice and lasting conditions " \
		+ "carry over from table to table."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(hint)
	adopt_btn = Button.new()
	adopt_btn.focus_mode = Control.FOCUS_NONE
	adopt_btn.tooltip_text = "Create one character per party row (Encounter tab): sprite, name, level, HP and AC are copied"
	adopt_btn.pressed.connect(func() -> void: adopt_requested.emit())
	head.add_child(adopt_btn)
	new_btn = Button.new()
	new_btn.text = "New…"
	new_btn.focus_mode = Control.FOCUS_NONE
	new_btn.tooltip_text = "The new-character wizard: species, class, background, ability scores, choices, spells and a token (a library sprite or an AI token from a photo)"
	new_btn.pressed.connect(func() -> void: new_requested.emit())
	head.add_child(new_btn)
	sheet_btn = Button.new()
	sheet_btn.text = "📜 Sheet…"
	sheet_btn.focus_mode = Control.FOCUS_NONE
	sheet_btn.tooltip_text = "The character sheet: numbers, slots, hit dice, resources, features and notes (double-click a row)"
	sheet_btn.pressed.connect(func() -> void:
		if selected_id() != "":
			sheet_requested.emit(selected_id()))
	head.add_child(sheet_btn)
	add_btn = Button.new()
	add_btn.text = "➕ Add to party"
	add_btn.focus_mode = Control.FOCUS_NONE
	add_btn.theme_type_variation = &"AccentButton"
	add_btn.pressed.connect(func() -> void:
		if selected_id() != "":
			add_to_party_requested.emit(selected_id()))
	head.add_child(add_btn)
	portrait_btn = Button.new()
	portrait_btn.text = "🎨 AI token…"
	portrait_btn.focus_mode = Control.FOCUS_NONE
	portrait_btn.tooltip_text = "A token in the player's likeness from a photo (Gemini, paid, with the player's consent)"
	portrait_btn.pressed.connect(func() -> void:
		if selected_id() != "":
			portrait_requested.emit(selected_id()))
	head.add_child(portrait_btn)
	edit_btn = Button.new()
	edit_btn.text = "Edit…"
	edit_btn.focus_mode = Control.FOCUS_NONE
	edit_btn.tooltip_text = "Name, player, rules, species, class and level, max HP, AC and sprite"
	edit_btn.pressed.connect(func() -> void:
		if selected_id() != "":
			edit_requested.emit(selected_id()))
	head.add_child(edit_btn)
	var section := Label.new()
	section.theme_type_variation = &"LauncherTitle"
	section.text = "Player characters"
	add_child(section)
	tree = Tree.new()
	tree.columns = COLUMNS.size()
	tree.column_titles_visible = true
	tree.hide_root = true
	tree.select_mode = Tree.SELECT_ROW
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for i in COLUMNS.size():
		tree.set_column_title(i, COLUMNS[i])
		tree.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
		tree.set_column_expand(i, true)
		tree.set_column_expand_ratio(i, 3 if i == 0 else 2)
	tree.item_selected.connect(_update_buttons)
	tree.item_activated.connect(func() -> void:
		if selected_id() != "":
			sheet_requested.emit(selected_id()))
	add_child(tree)
	empty_lbl = Label.new()
	empty_lbl.theme_type_variation = &"LauncherDim"
	empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	empty_lbl.text = "No characters yet. \"Adopt the party\" makes one per party row; each keeps its own sprite, " \
		+ "so the three Elf Clerics become three characters you can rename."
	add_child(empty_lbl)
	note_lbl = Label.new()
	note_lbl.theme_type_variation = &"LauncherFaint"
	note_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(note_lbl)
	library_btn = Button.new()
	library_btn.text = "▸ Sprite library: stock character art (click one to add it to the party)"
	library_btn.toggle_mode = true
	library_btn.flat = true
	library_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	library_btn.focus_mode = Control.FOCUS_NONE
	add_child(library_btn)


## [param lib] (the player sprites' TokenLibraryTab) folded under the characters; opening it gives it the room.
func set_library(lib: Control) -> void:
	lib.visible = false
	lib.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(lib)
	library_btn.toggled.connect(func(on: bool) -> void:
		lib.visible = on
		tree.size_flags_vertical = Control.SIZE_FILL if on else Control.SIZE_EXPAND_FILL
		tree.custom_minimum_size.y = 160 if on else 0
		library_btn.text = ("▾" if on else "▸") + library_btn.text.substr(1))


## Marks the characters already in this map's party (their ➕ Add to party is off).
func set_in_party(ids: PackedStringArray) -> void:
	in_party = ids
	_update_buttons()


func setup(thumbs: ThumbnailLoader) -> void:
	_thumbs = thumbs
	_thumbs.thumb_ready.connect(_on_thumb_ready)


## Rebuilds the list; [param sprite_path] maps a sprite file to its image ("" = not found), [param errors] are files
## that could not be read.
func populate(recs: Array[Dictionary], adoptable: int, sprite_path: Callable,
		errors: PackedStringArray = PackedStringArray()) -> void:
	var keep := selected_id()
	records = recs
	tree.clear()
	_items.clear()
	var root := tree.create_item()
	var paths := PackedStringArray()
	for rec in recs:
		var item := tree.create_item(root)
		var model := CharacterModel.new(rec)
		var sprite := Coerce.to_str(rec.get("sprite"), "")
		var classes := CharacterRecord.classes_label(model)
		item.set_text(0, Coerce.to_str(rec.get("name"), "") if Coerce.to_str(rec.get("name"), "") != "" else "(no name)")
		item.set_text(1, Coerce.to_str(rec.get("player"), ""))
		item.set_text(2, classes if classes != "" else "—")
		item.set_text(3, ruleset_label(model.ruleset_id()))
		item.set_text(4, sprite)
		var avail := Advancement.available_text(rec, model)
		var adv_text := "XP %s" % Advancement.format_xp(Advancement.xp_of(rec)) if Advancement.mode_of(rec) == "xp" else "Milestone"
		item.set_text(5, "▲ %s" % avail if avail != "" else adv_text)
		item.set_custom_color(5, ThemeBuilder.OK if avail != "" else ThemeBuilder.TEXT_DIM)
		item.set_tooltip_text(5, "%s · XP %s" % [adv_text if avail == "" else avail, Advancement.format_xp(Advancement.xp_of(rec))])
		item.set_metadata(0, str(rec["id"]))
		item.set_tooltip_text(0, "%s · %s" % [str(rec["id"]), CharacterRecord.species_label(rec, model.db)])
		item.set_icon_max_width(0, ICON_PX)
		var path: String = sprite_path.call(sprite) if sprite != "" else ""
		if path != "":
			if not _items.has(path):
				_items[path] = []
			(_items[path] as Array).append(item)
			var tex := _thumbs.get_cached(path) if _thumbs != null else null
			if tex != null:
				item.set_icon(0, tex)
			elif not paths.has(path):
				paths.append(path)
		if str(rec["id"]) == keep:
			item.select(0)
	if not paths.is_empty() and _thumbs != null:
		_thumbs.request(paths)
	empty_lbl.visible = recs.is_empty()
	adopt_btn.text = "Adopt the party (%d)…" % adoptable if adoptable > 0 else "Adopt the party"
	adopt_btn.disabled = adoptable == 0
	var notes := PackedStringArray(["Stored in %s (git-ignored)." % CharacterStore.root_dir()])
	for e in errors:
		notes.append("⚠ " + e)
	note_lbl.text = "\n".join(notes)
	_update_buttons()


func selected_id() -> String:
	var item := tree.get_selected()
	return str(item.get_metadata(0)) if item != null else ""


func select_id(id: String) -> void:
	var root := tree.get_root()
	if root == null:
		return
	for item in root.get_children():
		if str(item.get_metadata(0)) == id:
			item.select(0)
			tree.scroll_to_item(item)
	_update_buttons()


## The adoption question for CharacterStore.adoptable_rows() rows.
static func adopt_text(rows: Array[Dictionary]) -> String:
	var lines := PackedStringArray()
	for r in rows:
		var row_name := Coerce.to_str((r["entry"] as Dictionary).get("name"), "")
		lines.append("• %s (%s)" % [row_name if row_name != "" else NameUtils.extract_creature_name(r["file"]), r["file"]])
	return ("Creates %d character file%s in %s (git-ignored), one per party row:\n\n%s\n\n"
		+ "Name, level, HP and AC are copied; class and species are read from the sprite's file name. Rename and edit them "
		+ "afterwards; every map links a character's creature by its sprite.") % [
		rows.size(), "" if rows.size() == 1 else "s", CharacterStore.root_dir(), "\n".join(lines)]


static func ruleset_label(id: String) -> String:
	match id:
		"srd-5.2.1":
			return "2024 (SRD 5.2.1)"
		"srd-5.1":
			return "2014 (SRD 5.1)"
	return id


func _update_buttons() -> void:
	edit_btn.disabled = selected_id() == ""
	sheet_btn.disabled = selected_id() == ""
	portrait_btn.disabled = selected_id() == ""
	var joined := selected_id() != "" and selected_id() in in_party
	add_btn.disabled = selected_id() == "" or joined
	add_btn.text = "✓ In the party" if joined else "➕ Add to party"
	add_btn.tooltip_text = "Already in this map's party (Party tab)" if joined else "Add the selected character to this map's party"


func _on_thumb_ready(path: String, tex: Texture2D) -> void:
	for item: TreeItem in _items.get(path, []):
		if is_instance_valid(item) and tex != null:
			item.set_icon(0, tex)
