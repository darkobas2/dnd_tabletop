class_name TokenPicker
extends VBoxContainer

## Searchable thumbnail grid of every token image (monster_tokens, player_sprites, summon_tokens).

signal token_selected(path: String)

const FOLDERS := {"monster_tokens": "Monster", "player_sprites": "Player", "summon_tokens": "Summon"}
const EXTENSIONS: PackedStringArray = ["png", "webp", "jpg", "jpeg"]
const THUMB := 56
const COLUMN_W := THUMB + 44

var search_edit: LineEdit
var list: ItemList
var count_label: Label
var loader: ThumbnailLoader

## [{path, label, category}] in display order.
var entries: Array[Dictionary] = []
var selected_path: String = ""
var _index_by_path: Dictionary = {}
var _placeholder: ImageTexture


func _init() -> void:
	add_theme_constant_override("separation", 6)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	add_child(row)
	search_edit = LineEdit.new()
	search_edit.placeholder_text = "Search tokens…"
	search_edit.clear_button_enabled = true
	search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search_edit.text_changed.connect(func(_t: String) -> void: _rebuild())
	row.add_child(search_edit)
	count_label = Label.new()
	count_label.theme_type_variation = &"DimLabel"
	row.add_child(count_label)
	list = ItemList.new()
	list.icon_mode = ItemList.ICON_MODE_TOP
	list.fixed_icon_size = Vector2i(THUMB, THUMB)
	list.max_columns = 0
	list.same_column_width = true
	list.fixed_column_width = COLUMN_W
	list.max_text_lines = 2
	list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	list.add_theme_font_size_override("font_size", 12)
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.custom_minimum_size = Vector2(0, 160)
	list.focus_mode = Control.FOCUS_CLICK
	list.item_selected.connect(_on_item_selected)
	add_child(list)
	loader = ThumbnailLoader.new(THUMB)
	loader.name = "ThumbnailLoader"
	loader.thumb_ready.connect(_on_thumb_ready)
	add_child(loader)
	_placeholder = _make_placeholder()


## Scans the token folders under [param base_dir] (default: the project's asset tree) and selects
## [param current_path] (added as a custom entry when it lives elsewhere). [param only]: one of FOLDERS' keys.
func setup(current_path: String = "", base_dir: String = "", only: String = "") -> void:
	var base := base_dir if base_dir != "" else ConfigManager.get_base_dir()
	entries.clear()
	for folder: String in FOLDERS:
		if only != "" and folder != only:
			continue
		var dir := base.path_join(folder)
		var files := DirAccess.get_files_at(dir) if DirAccess.dir_exists_absolute(dir) else PackedStringArray()
		var names := Array(files).filter(func(f: String) -> bool: return f.get_extension().to_lower() in EXTENSIONS and not f.contains(".poster."))
		names.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
		for f: String in names:
			entries.append({"path": dir.path_join(f), "label": f.get_basename().replace("_", " "), "category": FOLDERS[folder]})
	selected_path = current_path
	if current_path != "" and entries.filter(func(e: Dictionary) -> bool: return e["path"] == current_path).is_empty():
		entries.append({"path": current_path, "label": current_path.get_file().get_basename().replace("_", " "), "category": "Custom"})
	_rebuild()
	var paths := PackedStringArray()
	for e in entries:
		paths.append(e["path"])
	loader.request(paths)


func get_selected_path() -> String:
	return selected_path


func select_path(path: String) -> void:
	selected_path = path
	if _index_by_path.has(path):
		list.select(_index_by_path[path])
		list.ensure_current_is_visible()
	else:
		list.deselect_all()


func _rebuild() -> void:
	list.clear()
	_index_by_path.clear()
	var needle := search_edit.text.strip_edges().to_lower()
	list.add_item("(none)", _placeholder)
	list.set_item_metadata(0, "")
	list.set_item_tooltip(0, "No token image")
	_index_by_path[""] = 0
	var shown := 0
	for e in entries:
		var label: String = e["label"]
		if needle != "" and not label.to_lower().contains(needle) and not str(e["category"]).to_lower().contains(needle):
			continue
		var tex: Texture2D = loader.get_cached(e["path"])
		var idx := list.add_item(_two_lines(label), tex if tex != null else _placeholder)
		list.set_item_metadata(idx, e["path"])
		list.set_item_tooltip(idx, "%s\n[%s] %s" % [label, e["category"], str(e["path"]).get_file()])
		_index_by_path[e["path"]] = idx
		shown += 1
	count_label.text = "%d / %d" % [shown, entries.size()] if needle != "" else str(entries.size())
	if _index_by_path.has(selected_path):
		list.select(_index_by_path[selected_path])
		list.ensure_current_is_visible.call_deferred()


## Breaks a name into at most two lines at word boundaries (ItemList itself breaks inside words);
## what does not fit the second line is trimmed with an ellipsis.
func _two_lines(label: String) -> String:
	var font := list.get_theme_font("font")
	var font_px := list.get_theme_font_size("font_size")
	var max_w := float(COLUMN_W) - 10.0
	if font == null or font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x <= max_w:
		return label
	var first := ""
	var rest := PackedStringArray()
	for word in label.split(" ", false):
		var probe := word if first == "" else first + " " + word
		if rest.is_empty() and (first == "" or font.get_string_size(probe, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x <= max_w):
			first = probe
		else:
			rest.append(word)
	return first if rest.is_empty() else first + "\n" + " ".join(rest)


func _on_item_selected(idx: int) -> void:
	selected_path = str(list.get_item_metadata(idx))
	token_selected.emit(selected_path)


func _on_thumb_ready(path: String, tex: Texture2D) -> void:
	if tex != null and _index_by_path.has(path):
		list.set_item_icon(_index_by_path[path], tex)


static func _make_placeholder() -> ImageTexture:
	var img := Image.create_empty(THUMB, THUMB, false, Image.FORMAT_RGBA8)
	img.fill(Color(ThemeBuilder.SURFACE_LIGHT, 0.9))
	for i in THUMB:
		for edge: Vector2i in [Vector2i(i, 0), Vector2i(i, THUMB - 1), Vector2i(0, i), Vector2i(THUMB - 1, i)]:
			img.set_pixelv(edge, ThemeBuilder.BORDER)
	return ImageTexture.create_from_image(img)
