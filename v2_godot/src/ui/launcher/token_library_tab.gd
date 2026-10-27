class_name TokenLibraryTab
extends VBoxContainer

## Searchable card grid over a token folder (monster_tokens or player_sprites). The party
## variant adds V1's race/class filters and the party's rests and awards (party_requested, as on the Characters tab).
## Click = token_picked (the launcher adds the row); right-click on a monster = token_unpicked (one fewer).

signal token_picked(t: AssetScanner.TokenInfo)
signal token_unpicked(t: AssetScanner.TokenInfo)
## [param action]: one of CharactersTab.PARTY_ACTIONS.
signal party_requested(action: StringName)

const THUMB_SIZE := Vector2i(80, 80)
const CARD_WIDTH := 118
const CHUNK := 64
const ANY := "All"

var search: LineEdit
var count_label: Label
var race_option: OptionButton = null
var class_option: OptionButton = null
var cards: Dictionary = {} # filename -> LibraryCard

var _kind: String = "monster"
var _thumbs: ThumbnailLoader = null
var _tokens: Array[AssetScanner.TokenInfo] = []
var _pending: Array[AssetScanner.TokenInfo] = []
var _generation: int = 0
var _marks: Dictionary = {} # filename -> tooltip, applied when the card exists
var _grid: HFlowContainer
var _empty: Label
var _hint: Label


func _init(kind: String, hint: String) -> void:
	_kind = kind
	add_theme_constant_override("separation", 8)
	var filters := HBoxContainer.new()
	filters.add_theme_constant_override("separation", 8)
	add_child(filters)
	search = LineEdit.new()
	search.placeholder_text = "Search…"
	search.clear_button_enabled = true
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search.text_changed.connect(func(_t: String) -> void: _apply_filter())
	filters.add_child(search)
	if kind == "player":
		race_option = _filter_option(filters, "Race")
		class_option = _filter_option(filters, "Class")
	count_label = Label.new()
	count_label.theme_type_variation = &"LauncherDim"
	filters.add_child(count_label)
	if kind == "player":
		var party_btn := MenuButton.new()
		party_btn.text = "Party ▾"
		party_btn.flat = false
		party_btn.focus_mode = Control.FOCUS_NONE
		party_btn.tooltip_text = "Short and long rests, XP and milestones for the party's characters"
		var pm := party_btn.get_popup()
		pm.add_item("🏕 Short rest…", 0)
		pm.add_item("🛏 Long rest…", 1)
		pm.add_item("🏆 Award XP / milestone…", 2)
		pm.id_pressed.connect(func(i: int) -> void: party_requested.emit(CharactersTab.PARTY_ACTIONS[i]))
		filters.add_child(party_btn)
	_hint = Label.new()
	_hint.theme_type_variation = &"LauncherDim"
	_hint.text = hint
	add_child(_hint)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	_grid = HFlowContainer.new()
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 8)
	_grid.add_theme_constant_override("v_separation", 8)
	scroll.add_child(_grid)
	_empty = Label.new()
	_empty.theme_type_variation = &"LauncherDim"
	_empty.visible = false
	add_child(_empty)


func _filter_option(parent: Control, what: String) -> OptionButton:
	var o := OptionButton.new()
	o.custom_minimum_size = Vector2(150, 0)
	o.tooltip_text = what
	o.add_item("%s: %s" % [what, ANY])
	o.item_selected.connect(func(_i: int) -> void: _apply_filter())
	parent.add_child(o)
	return o


func setup(thumbs: ThumbnailLoader) -> void:
	_thumbs = thumbs
	_thumbs.thumb_ready.connect(_on_thumb_ready)


## Rebuilds the cards; a long list (301 party sprites) is built CHUNK cards per frame so the
## launcher opens at once. is_populated() tells when every card exists.
func populate(tokens: Array[AssetScanner.TokenInfo]) -> void:
	_tokens = tokens
	_pending = tokens.duplicate()
	_generation += 1
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	cards.clear()
	if race_option != null:
		var files := PackedStringArray()
		for t in tokens:
			files.append(t.filename)
		_fill_option(race_option, "Race", PartyCatalog.races(files))
		_fill_option(class_option, "Class", PartyCatalog.classes(files))
	if _tokens.is_empty():
		_empty.text = "No images in %s/." % ("player_sprites" if _kind == "player" else "monster_tokens")
		_empty.visible = true
	_build_chunk(_generation)


func is_populated() -> bool:
	return _pending.is_empty()


func _build_chunk(generation: int) -> void:
	if generation != _generation:
		return
	var n := mini(CHUNK, _pending.size()) if is_inside_tree() else _pending.size()
	var paths := PackedStringArray()
	for i in n:
		var t := _pending[i]
		var variant := 1
		if _kind == "player":
			variant = int(PartyCatalog.parse(t.filename)["variant"])
		var card := LibraryCard.new(t.filename, t.name, THUMB_SIZE, ("variant %d" % variant) if variant > 1 else "", CARD_WIDTH)
		card.toggle_mode = false
		card.tooltip_text = "%s\nClick to add %s" % [t.filename, "to the party" if _kind == "player" else "to the encounter"]
		card.pressed.connect(func() -> void: token_picked.emit(t))
		if _kind == "monster":
			card.tooltip_text += "\nRight-click to remove one"
			card.gui_input.connect(func(e: InputEvent) -> void:
				var mb := e as InputEventMouseButton
				if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
					card.accept_event()
					token_unpicked.emit(t))
		if _marks.has(t.filename):
			card.set_marked(true, _marks[t.filename])
		_grid.add_child(card)
		cards[t.filename] = card
		paths.append(t.path)
	_pending = _pending.slice(n)
	_apply_filter()
	if not paths.is_empty():
		_thumbs.request(paths)
	if not _pending.is_empty():
		get_tree().process_frame.connect(_build_chunk.bind(generation), CONNECT_ONE_SHOT)


## Check mark on the card whose token is in the roster/party (kept for cards not built yet).
func set_marked(filename: String, on: bool, tip: String = "") -> void:
	if on:
		_marks[filename] = tip
	else:
		_marks.erase(filename)
	if cards.has(filename):
		(cards[filename] as LibraryCard).set_marked(on, tip)


func clear_marks() -> void:
	_marks.clear()
	for f: Variant in cards:
		(cards[f] as LibraryCard).set_marked(false)


func _fill_option(o: OptionButton, what: String, values: PackedStringArray) -> void:
	var keep := o.get_item_text(o.selected) if o.selected >= 0 else ""
	o.clear()
	o.add_item("%s: %s" % [what, ANY])
	for v in values:
		o.add_item(v)
	for i in o.item_count:
		if o.get_item_text(i) == keep:
			o.select(i)


func _apply_filter() -> void:
	var query := search.text.strip_edges().to_lower()
	var race := race_option.get_item_text(race_option.selected) if race_option != null and race_option.selected > 0 else ""
	var klass := class_option.get_item_text(class_option.selected) if class_option != null and class_option.selected > 0 else ""
	var shown := 0
	for t in _tokens:
		var ok := query == "" or t.name.to_lower().contains(query) or t.filename.to_lower().contains(query)
		if ok and (race != "" or klass != ""):
			ok = PartyCatalog.matches(t.filename, race, klass)
		if cards.has(t.filename):
			(cards[t.filename] as LibraryCard).visible = ok
		if ok:
			shown += 1
	count_label.text = "%d of %d" % [shown, _tokens.size()]
	_empty.visible = shown == 0 and not _tokens.is_empty()
	if _empty.visible:
		_empty.text = "Nothing matches the filter."


func _on_thumb_ready(path: String, tex: Texture2D) -> void:
	var file := path.get_file()
	if cards.has(file) and _owns(path):
		(cards[file] as LibraryCard).set_thumbnail(tex)


func _owns(path: String) -> bool:
	for t in _tokens:
		if t.path == path:
			return true
	return false
