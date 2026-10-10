class_name CampaignImportDialog
extends ConfirmationDialog

## The review of a map folder before CampaignImport.run(): one row per encounter with its chapter and detected grid.

signal import_requested(groups: Array, options: Dictionary)

const MAX_SIZE := Vector2i(1180, 680)
const THUMB_PX := 64
enum Col { USE, TITLE, CHAPTER, FILES, GRID }

var tree: Tree
var kind_option: OptionButton
var code_edit: LineEdit
var summary_label: Label
var source_label: Label
## CampaignImport.scan_folder() groups, each with "cal", "state" ("pending" | "done"), "override" (cols × rows typed).
var groups: Array = []
## Chapter choices: [{label, folder (existing) | title (new)}].
var chapters: Array[Dictionary] = []
var scan: Dictionary = {}

var _items: Array[TreeItem] = []
var _thumbs: ThumbnailLoader
var _queue: Array[int] = []
var _running := -1
var _media: MediaService = null


func _init() -> void:
	title = "📥 Import maps"
	ok_button_text = "Import"
	exclusive = true
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	source_label = Label.new()
	source_label.theme_type_variation = &"LauncherDim"
	source_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	box.add_child(source_label)
	var opts := HBoxContainer.new()
	opts.add_theme_constant_override("separation", 10)
	box.add_child(opts)
	var kl := Label.new()
	kl.text = "These images are"
	kl.theme_type_variation = &"LauncherDim"
	opts.add_child(kl)
	kind_option = OptionButton.new()
	for k: String in CampaignImport.KINDS:
		kind_option.add_item(str((CampaignImport.KINDS[k] as Dictionary)["label"]))
		kind_option.set_item_metadata(kind_option.item_count - 1, k)
	kind_option.tooltip_text = "A pack or book you own stays private: never shared, never sent to Google (Animate with Veo is refused)"
	opts.add_child(kind_option)
	var cl := Label.new()
	cl.text = "File names start with"
	cl.theme_type_variation = &"LauncherDim"
	opts.add_child(cl)
	code_edit = LineEdit.new()
	code_edit.max_length = 6
	code_edit.custom_minimum_size = Vector2(80, 0)
	code_edit.placeholder_text = "CODE"
	code_edit.tooltip_text = "Map files become \"CODE 1.2 Title.jpg\": names must be unique across campaigns/"
	opts.add_child(code_edit)
	tree = Tree.new()
	tree.columns = 5
	tree.column_titles_visible = true
	tree.hide_root = true
	tree.select_mode = Tree.SELECT_ROW
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.custom_minimum_size = Vector2(0, 240)
	for c in [[Col.USE, "", 0, false], [Col.TITLE, "Encounter", 3, true], [Col.CHAPTER, "Chapter", 2, true],
			[Col.FILES, "Files", 3, true], [Col.GRID, "Grid (type 30x20 to correct)", 2, true]]:
		tree.set_column_title(c[0], c[1])
		tree.set_column_title_alignment(c[0], HORIZONTAL_ALIGNMENT_LEFT)
		tree.set_column_expand(c[0], c[3])
		if c[3]:
			tree.set_column_expand_ratio(c[0], c[2])
	tree.set_column_custom_minimum_width(Col.USE, THUMB_PX + 44)
	tree.item_edited.connect(_on_item_edited)
	box.add_child(tree)
	summary_label = Label.new()
	summary_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	summary_label.mouse_filter = Control.MOUSE_FILTER_PASS
	summary_label.theme_type_variation = &"LauncherDim"
	box.add_child(summary_label)
	_thumbs = ThumbnailLoader.new(THUMB_PX)
	add_child(_thumbs)
	_thumbs.thumb_ready.connect(_on_thumb)
	confirmed.connect(_on_ok)
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


## Reads [param src_dir] for [param campaign] (CampaignScanner.scan()); new groups go into [param default_chapter]
## (a chapter folder) when their names give no chapter. Returns the folder's error ("" when it can be imported).
func open_for(campaign: Dictionary, src_dir: String, default_chapter: String = "") -> String:
	_media = MediaService.get_instance()
	scan = CampaignImport.scan_folder(src_dir)
	source_label.text = "From %s" % src_dir
	source_label.tooltip_text = src_dir
	code_edit.text = str(campaign.get("code", ""))
	var src: Variant = (campaign.get("data", {}) as Dictionary).get("source")
	var src_kind := Coerce.to_str((src as Dictionary).get("kind"), "map-pack") if typeof(src) == TYPE_DICTIONARY else "map-pack"
	_select_kind({"owned-book": "scan", "owned-pdf": "scan", "homebrew": "own"}.get(src_kind, "map-pack"))
	if str(scan["error"]) != "":
		return str(scan["error"])
	groups = scan["groups"]
	_build_chapters(campaign, default_chapter)
	_fill()
	for i in groups.size():
		_queue.append(i)
	_next_detection()
	_refresh_summary()
	return ""


## The dialog sized to the window.
func popup_fit() -> void:
	var view := get_tree().root.get_visible_rect().size
	min_size = Vector2i(mini(MAX_SIZE.x, int(view.x) - 40), mini(MAX_SIZE.y, int(view.y) - 60))
	popup_centered(min_size)


func is_analysing() -> bool:
	return _running >= 0 or not _queue.is_empty()


## The chosen rows as CampaignImport.run() groups (chapter_folder or chapter_title, title, cal).
func chosen_groups() -> Array:
	var out := []
	for i in groups.size():
		var item := _items[i]
		if not item.is_checked(Col.USE):
			continue
		var g: Dictionary = (groups[i] as Dictionary).duplicate()
		g.erase("chapter_title") # the scan's guess; the row's choice follows
		g["title"] = item.get_text(Col.TITLE).strip_edges()
		var ch: Dictionary = chapters[clampi(int(item.get_range(Col.CHAPTER)), 0, chapters.size() - 1)]
		if ch.has("folder"):
			g["chapter_folder"] = ch["folder"]
		else:
			g["chapter_title"] = ch["title"]
		var cal: Dictionary = g.get("cal", {})
		if cal.is_empty() or not (cal.get("source") == "detected" or cal.get("source") == "dm"):
			g.erase("cal")
		out.append(g)
	return out


func options() -> Dictionary:
	return {"kind": str(kind_option.get_selected_metadata()), "code": CampaignStore.safe_name(code_edit.text).replace(" ", "").to_upper()}


func _select_kind(k: String) -> void:
	for i in kind_option.item_count:
		if str(kind_option.get_item_metadata(i)) == k:
			kind_option.select(i)


func _build_chapters(campaign: Dictionary, default_chapter: String) -> void:
	chapters.clear()
	var by_title := {}
	for ch: Dictionary in campaign.get("chapters", []):
		chapters.append({"label": _label(str(ch["folder"])), "folder": ch["folder"], "match": str(ch["title"]).to_lower(),
			"number": CampaignStore.folder_number(str(ch["folder"]))})
		by_title[str(ch["title"]).to_lower()] = chapters.size() - 1
	for ch: Dictionary in scan.get("chapters", []):
		var t := str(ch["title"])
		if t == "" or by_title.has(t.to_lower()):
			continue
		var same_number := -1 # "Chapter 2" of the file names is the campaign's chapter 02
		for i in chapters.size():
			if int(ch["number"]) >= 0 and chapters[i].has("folder") and int(chapters[i]["number"]) == int(ch["number"]):
				same_number = i
		if same_number >= 0:
			by_title[t.to_lower()] = same_number
		else:
			chapters.append({"label": _label("%s (new)" % t), "title": t, "match": t.to_lower(), "number": -1})
			by_title[t.to_lower()] = chapters.size() - 1
	var fallback := -1
	for i in chapters.size():
		if chapters[i].get("folder", "") == default_chapter and default_chapter != "":
			fallback = i
	if fallback < 0:
		if not by_title.has("chapter 1"):
			chapters.append({"label": _label("Chapter 1 (new)"), "title": "Chapter 1", "match": "chapter 1", "number": -1})
			by_title["chapter 1"] = chapters.size() - 1
		fallback = by_title["chapter 1"]
	for g: Dictionary in groups:
		var t := str(g["chapter_title"]).to_lower()
		var pick := fallback
		if t != "" and by_title.has(t):
			pick = by_title[t]
		elif int(g["chapter_number"]) >= 0:
			for i in chapters.size():
				if int(chapters[i]["number"]) == int(g["chapter_number"]):
					pick = i
		g["chapter_index"] = pick


func _fill() -> void:
	tree.clear()
	_items.clear()
	var root := tree.create_item()
	var labels := PackedStringArray()
	for ch in chapters:
		labels.append(str(ch["label"]))
	var paths := PackedStringArray()
	for g: Dictionary in groups:
		g["cal"] = {}
		g["state"] = "pending"
		g["override"] = Vector2i.ZERO
		var item := tree.create_item(root)
		item.set_cell_mode(Col.USE, TreeItem.CELL_MODE_CHECK)
		item.set_checked(Col.USE, true)
		item.set_editable(Col.USE, true)
		item.set_icon_max_width(Col.USE, THUMB_PX)
		item.set_text(Col.TITLE, str(g["title"]))
		item.set_editable(Col.TITLE, true)
		item.set_cell_mode(Col.CHAPTER, TreeItem.CELL_MODE_RANGE)
		item.set_text(Col.CHAPTER, ",".join(labels))
		item.set_range_config(Col.CHAPTER, 0, maxi(0, labels.size() - 1), 1)
		item.set_range(Col.CHAPTER, int(g["chapter_index"]))
		item.set_editable(Col.CHAPTER, true)
		item.set_text(Col.FILES, files_text(g))
		item.set_tooltip_text(Col.FILES, "\n".join(Array(g["files"]).map(func(p: String) -> String: return p.get_file())))
		item.set_editable(Col.GRID, true)
		_items.append(item)
		paths.append(str(g["main"]))
		_show_grid(_items.size() - 1)
	_thumbs.request(paths)


## "640 × 448 px · + gridded, player version" (the file names are the tooltip).
static func files_text(g: Dictionary) -> String:
	var px: Vector2i = g["px"]
	var extra := PackedStringArray()
	for v: Dictionary in g.get("variants", []):
		extra.append(str(v["label"]) if str(v["label"]) != "" else "variant")
	if str(g.get("player", "")) != "":
		extra.append("player version")
	var text := "%d × %d px" % [px.x, px.y]
	if not extra.is_empty():
		text += " · + " + ", ".join(extra)
	if g.get("large", false):
		text += " · ⚠ very large"
	return text


static func grid_text(g: Dictionary) -> String:
	if g.get("state") == "pending":
		return "analysing…"
	var cal: Dictionary = g.get("cal", {})
	if cal.is_empty():
		return "?"
	var dims := "%d × %d" % [int(cal["cols"]), int(cal["rows"])]
	match str(cal.get("source", "")):
		"detected":
			return "%s · detected %d%%" % [dims, roundi(float(cal.get("confidence", 0.0)) * 100.0)]
		"dm":
			return "%s · yours" % dims
		"filename", "filename_rotated":
			return "%s · file name (no printed grid)" % dims
	return "%s · no printed grid: set it later" % dims


func _show_grid(i: int) -> void:
	var g: Dictionary = groups[i]
	var item := _items[i]
	item.set_text(Col.GRID, grid_text(g))
	var cal: Dictionary = g.get("cal", {})
	var good: bool = cal.get("source") == "detected" or cal.get("source") == "dm"
	item.set_custom_color(Col.GRID, LauncherStyle.SUCCESS if good else (LauncherStyle.TEXT_DIM if g.get("state") == "pending" else LauncherStyle.WARN))
	item.set_tooltip_text(Col.GRID, MapCalibration.describe(cal) if not cal.is_empty() else "")


func _next_detection() -> void:
	if _running >= 0 or _queue.is_empty():
		_refresh_summary()
		return
	_running = _queue.pop_front()
	var g: Dictionary = groups[_running]
	var src := CampaignImport.detection_source(g)
	var hint := CampaignImport.hint_for(g, g.get("override", Vector2i.ZERO))
	var job := MapCalibration.detect_job.bind(str(src["image"]), Vector2(src["px"]), hint, MapCalibration.cache_dir())
	if _media != null:
		_media.run_async(job, _on_detected.bind(_running))
	else:
		_on_detected(job.call(), _running)


func _on_detected(result: Variant, i: int) -> void:
	_running = -1
	if i < groups.size():
		var g: Dictionary = groups[i]
		var cal: Dictionary = result if typeof(result) == TYPE_DICTIONARY and not (result as Dictionary).has("error") else {}
		var typed: Vector2i = g.get("override", Vector2i.ZERO)
		if typed != Vector2i.ZERO and (cal.get("source") != "detected" or Vector2i(int(cal["cols"]), int(cal["rows"])) != typed):
			cal = MapCalibration.from_dims(typed.x, typed.y, Vector2(g["px"]), "dm", 1.0) # the DM's own count wins
		if cal.is_empty():
			cal = MapCalibration.from_dims(GridGeometry.DEFAULT_COLS, GridGeometry.rows_for(GridGeometry.DEFAULT_COLS, Vector2(g["px"])),
				Vector2(g["px"]), "aspect", 0.1)
		g["cal"] = cal
		g["state"] = "done"
		_show_grid(i)
	_next_detection()


func _on_item_edited() -> void:
	var item := tree.get_edited()
	var i := _items.find(item)
	if i < 0:
		return
	if tree.get_edited_column() == Col.GRID:
		set_grid_text(i, item.get_text(Col.GRID))
	_refresh_summary()


## The DM's "30x20" for row [param i]: the detector runs again with that count; its grid, else the typed one, is kept.
func set_grid_text(i: int, text: String) -> void:
	var m := RegEx.create_from_string("(\\d+)\\s*[x×X*]\\s*(\\d+)").search(text)
	var g: Dictionary = groups[i]
	if m != null and m.get_string(1).to_int() > 0 and m.get_string(2).to_int() > 0:
		g["override"] = Vector2i(m.get_string(1).to_int(), m.get_string(2).to_int())
		g["state"] = "pending"
		_queue.append(i)
		_next_detection()
	_show_grid(i)
	_refresh_summary()


func _refresh_summary() -> void:
	var picked := chosen_groups()
	var files := 0
	var chapter_set := {}
	for g: Dictionary in picked:
		files += (g["files"] as Array).size()
		chapter_set[str(g.get("chapter_folder", g.get("chapter_title", "")))] = true
	var parts := PackedStringArray(["%d image%s → %d encounter%s in %d chapter%s" % [files, "" if files == 1 else "s",
		picked.size(), "" if picked.size() == 1 else "s", chapter_set.size(), "" if chapter_set.size() == 1 else "s"]])
	var skipped: Array = scan.get("skipped", [])
	if not skipped.is_empty():
		parts.append("skipped: " + ", ".join(skipped.map(func(s: Dictionary) -> String: return "%s (%s)" % [s["file"], s["why"]])))
	if is_analysing():
		var done := groups.filter(func(g: Dictionary) -> bool: return g.get("state") == "done").size()
		parts.append("analysing the grids (%d / %d)…" % [done, groups.size()])
	summary_label.text = " · ".join(parts)
	summary_label.tooltip_text = "\n".join(parts)
	get_ok_button().disabled = picked.is_empty() or is_analysing()
	ok_button_text = "Import %d encounter%s" % [picked.size(), "" if picked.size() == 1 else "s"]


func _on_ok() -> void:
	if is_analysing():
		return
	import_requested.emit(chosen_groups(), options())


func _on_thumb(path: String, tex: Texture2D) -> void:
	for i in groups.size():
		if str((groups[i] as Dictionary)["main"]) == path and tex != null:
			_items[i].set_icon(Col.USE, tex)


## The Chapter cell shows the option row [param i]'s range points at, read from the "a,b,c" text as Tree reads it.
func chapter_shown(i: int) -> String:
	var item := _items[i]
	var choices := item.get_text(Col.CHAPTER).split(",")
	for j in choices.size():
		var parts := choices[j].split(":")
		var id := parts[1].to_int() if parts.size() > 1 and parts[1] != "" else j
		if id == int(item.get_range(Col.CHAPTER)):
			return parts[0]
	return "(Other)"


## An option of the Chapter cell: Tree splits its options at "," and reads "name:id" (so "New: X" would be id 0).
static func _label(text: String) -> String:
	return " ".join(text.replace(",", " ").replace(":", " ").split(" ", false))
