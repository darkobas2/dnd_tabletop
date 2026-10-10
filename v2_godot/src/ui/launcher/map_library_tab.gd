class_name MapLibraryTab
extends HBoxContainer

## The map library: category filter + search over a card grid (async thumbnails; posters for
## animated maps) next to the MapDetailPanel of the selected map.

signal map_picked(info: AssetScanner.MapInfo)

const ALL_CATEGORIES := "All categories"

var detail: MapDetailPanel
var category_option: OptionButton
var search: LineEdit
var count_label: Label
var cards: Dictionary = {} # map path -> LibraryCard
var selected_path: String = ""

var _scanner: AssetScanner = null
var _thumbs: ThumbnailLoader = null
var _media: MediaService = null
var _grid: HFlowContainer
var _scroll: ScrollContainer
var _group := ButtonGroup.new()
var _source_of: Dictionary = {}  # map path -> thumbnail source file
var _paths_of_source: Dictionary = {} # source file -> [map paths]
var _empty: Label


func _init() -> void:
	add_theme_constant_override("separation", 14)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 8)
	add_child(left)
	var filters := HBoxContainer.new()
	filters.add_theme_constant_override("separation", 8)
	left.add_child(filters)
	category_option = OptionButton.new()
	category_option.custom_minimum_size = Vector2(190, 0)
	category_option.item_selected.connect(func(_i: int) -> void: _apply_filter())
	filters.add_child(category_option)
	search = LineEdit.new()
	search.placeholder_text = "Search maps…"
	search.clear_button_enabled = true
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search.text_changed.connect(func(_t: String) -> void: _apply_filter())
	filters.add_child(search)
	count_label = Label.new()
	count_label.theme_type_variation = &"LauncherDim"
	filters.add_child(count_label)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(_scroll)
	_grid = HFlowContainer.new()
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 10)
	_grid.add_theme_constant_override("v_separation", 10)
	_scroll.add_child(_grid)
	_empty = Label.new()
	_empty.theme_type_variation = &"LauncherDim"
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.visible = false
	left.add_child(_empty)
	detail = MapDetailPanel.new()
	add_child(detail)


func setup(thumbs: ThumbnailLoader, media: MediaService) -> void:
	_thumbs = thumbs
	_media = media
	_thumbs.thumb_ready.connect(_on_thumb_ready)
	if _media != null:
		_media.poster_ready.connect(_on_poster_ready)


## Rebuilds the cards from [param scanner] (thumbnails are requested afterwards).
func populate(scanner: AssetScanner) -> void:
	_scanner = scanner
	var keep_category := category_option.get_item_text(category_option.selected) if category_option.selected >= 0 else ALL_CATEGORIES
	category_option.clear()
	category_option.add_item(ALL_CATEGORIES)
	for c in scanner.categories:
		category_option.add_item(c)
	for i in category_option.item_count:
		if category_option.get_item_text(i) == keep_category:
			category_option.select(i)
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	cards.clear()
	_source_of.clear()
	_paths_of_source.clear()
	var sources := PackedStringArray()
	for m in scanner.maps:
		var card := LibraryCard.new(m.path, m.stem(), MapDetailPanel.THUMB_SIZE, "%s · %d×%d" % [m.category, m.width_squares, m.height_squares])
		card.button_group = _group
		card.tooltip_text = "%s / %s" % [m.category, m.filename]
		if m.is_video:
			card.set_badge("GIF" if m.kind == MediaFiles.KIND_GIF else "ANIM", "Animated map: plays on the table")
		card.pressed.connect(_on_card_pressed.bind(m))
		_grid.add_child(card)
		cards[m.path] = card
		var src := _thumb_source(m)
		if src != "":
			_source_of[m.path] = src
			if not _paths_of_source.has(src):
				_paths_of_source[src] = []
				sources.append(src)
			(_paths_of_source[src] as Array).append(m.path)
		elif m.is_video and _media != null:
			_media.request_poster(m.path)
	if selected_path != "" and cards.has(selected_path):
		(cards[selected_path] as LibraryCard).set_pressed_no_signal(true)
	_apply_filter()
	if not sources.is_empty():
		_thumbs.request(sources)
	_empty.text = "No maps found. Put JPG/PNG/MP4/WEBM files into map_library/<Category>/." if scanner.maps.is_empty() else ""


## Marks the card of [param path] (no signal) and scrolls to it once the layout has settled.
func select_path(path: String) -> void:
	selected_path = path
	for p: Variant in cards:
		(cards[p] as LibraryCard).set_pressed_no_signal(p == path)
	if cards.has(path):
		_scroll_to_path.call_deferred(path)


## Looked up at call time: a rescan may have replaced the cards in the meantime.
func _scroll_to_path(path: String) -> void:
	var card: LibraryCard = cards.get(path)
	if card != null and is_instance_valid(card) and card.visible and card.is_inside_tree():
		_scroll.ensure_control_visible(card)


func set_card_dims(path: String, dims: Vector2i) -> void:
	if cards.has(path) and _scanner != null:
		var m := _scanner.find_map(path)
		if m != null:
			(cards[path] as LibraryCard).set_sub_text("%s · %d×%d" % [m.category, dims.x, dims.y])


func _on_card_pressed(m: AssetScanner.MapInfo) -> void:
	selected_path = m.path
	(cards[m.path] as LibraryCard).set_pressed_no_signal(true)
	map_picked.emit(m)


func _apply_filter() -> void:
	var cat := category_option.get_item_text(category_option.selected) if category_option.selected >= 0 else ALL_CATEGORIES
	var query := search.text.strip_edges().to_lower()
	var shown := 0
	if _scanner != null:
		for m in _scanner.maps:
			var ok := (cat == ALL_CATEGORIES or m.category == cat) and (query == "" or m.stem().to_lower().contains(query))
			(cards[m.path] as LibraryCard).visible = ok
			if ok:
				shown += 1
	count_label.text = "%d map%s" % [shown, "" if shown == 1 else "s"]
	_empty.visible = shown == 0
	if shown == 0 and _scanner != null and not _scanner.maps.is_empty():
		_empty.text = "No map matches the filter."


## Still image: the file itself. Animated: the sidecar poster, else the media poster cache.
func _thumb_source(m: AssetScanner.MapInfo) -> String:
	if not m.is_video:
		return m.path
	if m.poster_path != "":
		return m.poster_path
	return _media.get_poster_path(m.path) if _media != null else ""


func _on_thumb_ready(source: String, tex: Texture2D) -> void:
	for p: Variant in _paths_of_source.get(source, []):
		if cards.has(p):
			(cards[p] as LibraryCard).set_thumbnail(tex)


## A poster was created for an animated map without sidecar: thumbnail it like a still.
func _on_poster_ready(path: String, _tex: Texture2D) -> void:
	if not cards.has(path) or _source_of.has(path):
		return
	var src := _media.get_poster_path(path)
	if src == "":
		return
	_source_of[path] = src
	if not _paths_of_source.has(src):
		_paths_of_source[src] = []
	(_paths_of_source[src] as Array).append(path)
	_thumbs.request_one(src)
