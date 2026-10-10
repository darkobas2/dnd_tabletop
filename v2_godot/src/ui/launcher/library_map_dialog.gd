class_name LibraryMapDialog
extends ConfirmationDialog

## Picks a map_library map (searchable, with thumbnails) as a stand-in for a campaign encounter.

signal picked(map: AssetScanner.MapInfo)

const THUMB_PX := 72

var search: LineEdit
var list: ItemList
var maps: Array[AssetScanner.MapInfo] = []

var _thumbs: ThumbnailLoader
var _shown: Array[AssetScanner.MapInfo] = []


func _init() -> void:
	title = "🗺 A library map as a stand-in"
	ok_button_text = "Use this map"
	exclusive = true
	min_size = Vector2i(640, 520)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)
	var hint := Label.new()
	hint.text = "A copy goes into the encounter's folder with the library's grid; the library stays as it is."
	hint.theme_type_variation = &"LauncherDim"
	box.add_child(hint)
	search = LineEdit.new()
	search.placeholder_text = "Search maps…"
	search.clear_button_enabled = true
	search.text_changed.connect(func(_t: String) -> void: _fill())
	box.add_child(search)
	list = ItemList.new()
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.fixed_icon_size = Vector2i(THUMB_PX, 48)
	list.item_activated.connect(func(_i: int) -> void: _on_ok())
	list.item_selected.connect(func(_i: int) -> void: get_ok_button().disabled = false)
	box.add_child(list)
	_thumbs = ThumbnailLoader.new(THUMB_PX * 2)
	add_child(_thumbs)
	_thumbs.thumb_ready.connect(_on_thumb)
	get_ok_button().disabled = true
	confirmed.connect(_on_ok)
	visibility_changed.connect(func() -> void:
		if visible:
			search.grab_focus.call_deferred()
		else:
			queue_free())


func open_with(scanner: AssetScanner) -> void:
	maps.clear()
	for m in scanner.maps:
		maps.append(m)
	_fill()


func _fill() -> void:
	list.clear()
	_shown.clear()
	var q := search.text.strip_edges().to_lower()
	var paths := PackedStringArray()
	for m in maps:
		var label := "%s / %s" % [m.category, m.stem()]
		if q != "" and not label.to_lower().contains(q):
			continue
		var i := list.add_item(label)
		list.set_item_tooltip(i, m.path)
		_shown.append(m)
		var src := m.poster_path if m.is_video else m.path
		var tex := _thumbs.get_cached(src) if src != "" else null
		if tex != null:
			list.set_item_icon(i, tex)
		elif src != "":
			paths.append(src)
	if not paths.is_empty():
		_thumbs.request(paths)
	get_ok_button().disabled = list.get_selected_items().is_empty()


func _on_thumb(path: String, tex: Texture2D) -> void:
	for i in _shown.size():
		var m := _shown[i]
		if (m.poster_path if m.is_video else m.path) == path and tex != null:
			list.set_item_icon(i, tex)


func _on_ok() -> void:
	var sel := list.get_selected_items()
	if sel.is_empty():
		return
	var m := _shown[sel[0]]
	hide()
	picked.emit(m)
