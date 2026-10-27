class_name PartyTab
extends VBoxContainer

## This map's party: a card per party row (the AdventureRoster's "party" rows), ✕ to take one out, double-click a
## character's card for its sheet, and the party's rests and awards. Characters join from the Characters tab.

signal remove_requested(file: String)
signal sheet_requested(character_id: String)
## [param action]: one of CharactersTab.PARTY_ACTIONS.
signal party_requested(action: StringName)

const THUMB_SIZE := Vector2i(96, 96)
const CARD_WIDTH := 132

var party_btn: MenuButton
var cards: Dictionary = {} # file -> LibraryCard
var _grid: HFlowContainer
var _empty: Label
var _thumbs: ThumbnailLoader = null
var _paths: Dictionary = {} # sprite path -> file


func _init() -> void:
	add_theme_constant_override("separation", 8)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	add_child(head)
	var hint := Label.new()
	hint.theme_type_variation = &"LauncherDim"
	hint.text = "Who plays on this map. Add characters on the 📜 Characters tab."
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(hint)
	party_btn = MenuButton.new()
	party_btn.text = "Party ▾"
	party_btn.flat = false
	party_btn.focus_mode = Control.FOCUS_NONE
	party_btn.tooltip_text = "Short and long rests, XP and milestones for the party's characters"
	var pm := party_btn.get_popup()
	pm.add_item("🏕 Short rest…", 0)
	pm.add_item("🛏 Long rest…", 1)
	pm.add_item("🏆 Award XP / milestone…", 2)
	pm.id_pressed.connect(func(i: int) -> void: party_requested.emit(CharactersTab.PARTY_ACTIONS[i]))
	head.add_child(party_btn)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	_grid = HFlowContainer.new()
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 10)
	_grid.add_theme_constant_override("v_separation", 10)
	scroll.add_child(_grid)
	_empty = Label.new()
	_empty.theme_type_variation = &"LauncherDim"
	_empty.text = "No party yet: add characters from the 📜 Characters tab."
	add_child(_empty)


func setup(thumbs: ThumbnailLoader) -> void:
	_thumbs = thumbs
	_thumbs.thumb_ready.connect(_on_thumb_ready)


## One card per party row ({file, name, token_path, level, hp, ac, character_id?}).
func populate(rows: Array[Dictionary]) -> void:
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	cards.clear()
	_paths.clear()
	var paths := PackedStringArray()
	for row in rows:
		var file := str(row["file"])
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 2)
		var sub := "Lv %d · HP %d · AC %d" % [int(row.get("level", 1)), int(row.get("hp", 0)), int(row.get("ac", 0))]
		var card := LibraryCard.new(file, str(row["name"]), THUMB_SIZE, sub, CARD_WIDTH)
		card.toggle_mode = false
		var cid := str(row.get("character_id", ""))
		card.tooltip_text = "%s\n%s" % [file, "Double-click for the character sheet" if cid != "" else "A sprite without a character"]
		if cid != "":
			card.gui_input.connect(func(e: InputEvent) -> void:
				var mb := e as InputEventMouseButton
				if mb != null and mb.double_click and mb.button_index == MOUSE_BUTTON_LEFT:
					card.accept_event()
					sheet_requested.emit(cid))
		box.add_child(card)
		var remove := Button.new()
		remove.text = "✕ Remove"
		remove.focus_mode = Control.FOCUS_NONE
		remove.tooltip_text = "Take %s out of this map's party (the character itself is kept)" % row["name"]
		remove.pressed.connect(func() -> void: remove_requested.emit(file))
		box.add_child(remove)
		_grid.add_child(box)
		cards[file] = card
		var path := str(row.get("token_path", ""))
		if path != "" and _thumbs != null:
			_paths[path] = file
			var tex := _thumbs.get_cached(path)
			if tex != null:
				card.set_thumbnail(tex)
			else:
				paths.append(path)
	if not paths.is_empty():
		_thumbs.request(paths)
	_empty.visible = rows.is_empty()


func _on_thumb_ready(path: String, tex: Texture2D) -> void:
	var file: String = _paths.get(path, "")
	if file != "" and cards.has(file):
		(cards[file] as LibraryCard).set_thumbnail(tex)
