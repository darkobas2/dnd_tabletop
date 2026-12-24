class_name LauncherUI
extends Control

## The launcher: map library, encounter rows (V1 adventure config "tokens"/"player_sprites"), monster and
## party pickers, the characters, and the launch into the 2D/3D table (launch semantics: docs/ARCHITECTURE.md §14.5).

const ROSTER_SAVE_DELAY := 0.6
const DIMS_SAVE_DELAY := 0.5
const STATUS_SECONDS := 6.0
const PREVIEW_PX := 1024
const PREVIEW_CACHE_MAX := 10
const DEFAULT_TIP := "Pick a map, add rows, launch. Esc on the table returns here; everything is saved."
const CAMPAIGN_TIP := "Pick an encounter, check its list, Run. Esc on the table returns here; End encounter when it is over."
const AI_MAP_LEAVE := "An AI map is still being made (a paid call). Leaving the launcher now loses the picture, and Google may still bill it."

var scanner: AssetScanner
var selected_map: AssetScanner.MapInfo = null
var roster_model := AdventureRoster.new()
var adventure_dir: String = ""

var tab_container: TabContainer
var map_tab: MapLibraryTab
var encounter_tab: EncounterTab
var monster_tab: TokenLibraryTab
var party_tab: PartyTab
## The stock player sprites, folded under the Characters tab.
var sprite_library: TokenLibraryTab
var characters_tab: CharactersTab
var campaign_tab: CampaignTab
## The character files (CharacterStore.list()) as last read.
var characters: Array[Dictionary] = []
var character_dialog: CharacterEditDialog = null
## The open character sheet, rest, award or new-character dialog (one at a time).
var party_dialog: Window = null
var launch_btn: Button
var launch_3d_btn: Button
var fresh_btn: Button
var restore_btn: Button
var status_label: Label
var selection_label: Label
## AnimateMapDialog, created on first use (its script tree is loaded then, not at startup).
var animate_dialog: AcceptDialog = null

## The rows (kind "token"/"party"); see AdventureRoster.
var roster: Array[Dictionary]:
	get:
		return roster_model.rows
var saved_count: int:
	get:
		return roster_model.saved.size()
var saved_names: PackedStringArray:
	get:
		return roster_model.saved_names()
var width_spin: SpinBox:
	get:
		return map_tab.detail.cols_spin
var height_spin: SpinBox:
	get:
		return map_tab.detail.rows_spin
var category_option: OptionButton:
	get:
		return map_tab.category_option
var clear_btn: Button:
	get:
		return encounter_tab.clear_btn
var roster_empty_lbl: Label:
	get:
		return encounter_tab.roster_empty_lbl

var _map_thumbs: ThumbnailLoader
var _preview_thumbs: ThumbnailLoader
var _token_thumbs: ThumbnailLoader
var _media: MediaService = null
var _roster_timer: Timer
var _dims_timer: Timer
var _status_timer: Timer
var _preview_source: String = ""
var _confirm: ConfirmationDialog = null
var _roster_save_warned := false
var _busy_retries := 0
## Cols/Rows edited but not written yet: {map: MapInfo, dims: Vector2i} (the map may change before the timer fires).
var _pending_dims: Dictionary = {}
var _selected_load_error: String = ""
var _prewarmed_video: String = ""
var _missing_warned: int = 0
var _preview_count: int = 0


func _ready() -> void:
	theme = LauncherStyle.build()
	_media = MediaService.get_instance()
	_map_thumbs = ThumbnailLoader.new(MapDetailPanel.THUMB_SIZE.x)
	_preview_thumbs = ThumbnailLoader.new(PREVIEW_PX)
	_token_thumbs = ThumbnailLoader.new(TokenLibraryTab.THUMB_SIZE.x)
	for l in [_map_thumbs, _preview_thumbs, _token_thumbs]:
		add_child(l)
	_preview_thumbs.thumb_ready.connect(_on_preview_ready)
	if _media != null:
		_media.poster_ready.connect(_on_poster_ready)
		_media.video_info_ready.connect(_on_video_info)
		_media.tools_detected.connect(_on_tools_detected)
	_roster_timer = _timer(ROSTER_SAVE_DELAY, _save_roster)
	_dims_timer = _timer(DIMS_SAVE_DELAY, _save_dims)
	_status_timer = _timer(STATUS_SECONDS, func() -> void: show_status(_tip(), &"tip"))
	_build_ui()
	PortraitJobs.prune() # player photos older than 24 h go even when no token dialog is opened
	rescan(false)
	if not _restore_last_map():
		_refresh_roster_ui()
	if campaign_tab.wants_focus():
		tab_container.current_tab = campaign_tab.get_index()
	if not CampaignTab.pending_run.is_empty():
		_run_pending.call_deferred()


func _exit_tree() -> void:
	if _roster_timer != null and _dims_timer != null:
		_flush_pending_saves()


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = LauncherStyle.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	var glow := TextureRect.new()
	var grad := GradientTexture2D.new()
	grad.gradient = Gradient.new()
	grad.gradient.set_color(0, LauncherStyle.BG_TOP)
	grad.gradient.set_color(1, LauncherStyle.BG)
	grad.fill_from = Vector2(0.5, 0.0)
	grad.fill_to = Vector2(0.5, 1.0)
	glow.texture = grad
	glow.set_anchors_preset(Control.PRESET_FULL_RECT)
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(glow)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	margin.add_child(column)
	_build_header(column)
	tab_container = TabContainer.new()
	tab_container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(tab_container)
	map_tab = MapLibraryTab.new()
	map_tab.name = "Maps"
	map_tab.setup(_map_thumbs, _media)
	map_tab.map_picked.connect(select_map)
	map_tab.detail.dims_changed.connect(_on_dims_changed)
	map_tab.detail.calibration_confirmed.connect(_on_calibration_confirmed)
	map_tab.detail.autodetect_requested.connect(_autodetect_calibration)
	map_tab.detail.reset_requested.connect(_reset_calibration)
	map_tab.detail.animate_requested.connect(_open_animate_dialog)
	tab_container.add_child(map_tab)
	encounter_tab = EncounterTab.new()
	encounter_tab.name = "Encounter"
	encounter_tab.setup(_token_thumbs)
	encounter_tab.roster_edited.connect(_on_roster_edited)
	encounter_tab.saved_row_removed.connect(_offer_remove_saved)
	encounter_tab.clear_btn.pressed.connect(_clear_rows)
	tab_container.add_child(encounter_tab)
	monster_tab = TokenLibraryTab.new("monster", "Click a monster to add a row to the Encounter tab (a second click raises its Qty).")
	monster_tab.name = "Monsters"
	monster_tab.setup(_token_thumbs)
	monster_tab.token_picked.connect(_add_monster)
	monster_tab.token_unpicked.connect(_remove_monster)
	tab_container.add_child(monster_tab)
	party_tab = PartyTab.new()
	party_tab.name = "Party"
	party_tab.setup(_token_thumbs)
	party_tab.remove_requested.connect(_remove_party_row)
	party_tab.sheet_requested.connect(open_character_sheet)
	party_tab.party_requested.connect(open_party_action)
	tab_container.add_child(party_tab)
	sprite_library = TokenLibraryTab.new("player", "Click a sprite to add it to this map's party. Each can be added once.")
	sprite_library.setup(_token_thumbs)
	sprite_library.token_picked.connect(_add_party_member)
	sprite_library.figure_message.connect(show_status)
	characters_tab = CharactersTab.new()
	characters_tab.name = "Characters"
	characters_tab.setup(_token_thumbs)
	characters_tab.adopt_requested.connect(_confirm_adopt)
	characters_tab.edit_requested.connect(open_character_editor)
	characters_tab.sheet_requested.connect(open_character_sheet)
	characters_tab.new_requested.connect(open_new_character)
	characters_tab.portrait_requested.connect(open_portrait)
	characters_tab.add_to_party_requested.connect(_add_character_to_party)
	characters_tab.set_library(sprite_library)
	tab_container.add_child(characters_tab)
	campaign_tab = CampaignTab.new()
	campaign_tab.name = "Campaign"
	campaign_tab.message.connect(show_status)
	campaign_tab.run_requested.connect(_run_campaign_encounter)
	campaign_tab.characters_changed.connect(_on_campaign_characters_changed)
	campaign_tab.sheet_requested.connect(open_character_sheet)
	campaign_tab.spells_requested.connect(open_spells_editor)
	campaign_tab.selection_changed.connect(_update_selection_label)
	campaign_tab.selection_changed.connect(_refresh_restore_button)
	tab_container.add_child(campaign_tab)
	tab_container.tab_changed.connect(_on_tab_changed)
	tab_container.set_tab_title(0, "🗺 Maps")
	tab_container.set_tab_title(1, "🛡 Encounter")
	tab_container.set_tab_title(2, "👹 Monsters")
	tab_container.set_tab_title(3, "🧝 Party")
	tab_container.set_tab_title(4, "📜 Characters")
	tab_container.set_tab_title(5, "🏰 Campaign")
	_build_bottom_bar(column)


func _build_header(column: Control) -> void:
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 16)
	column.add_child(bar)
	var title := Label.new()
	title.theme_type_variation = &"LauncherTitle"
	title.text = "🐉 " + Session.APP_TITLE
	bar.add_child(title)
	selection_label = Label.new()
	selection_label.theme_type_variation = &"LauncherDim"
	selection_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	selection_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	selection_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bar.add_child(selection_label)
	var rescan_btn := Button.new()
	rescan_btn.text = "Rescan"
	rescan_btn.tooltip_text = "Re-read map_library and the token folders"
	rescan_btn.focus_mode = Control.FOCUS_NONE
	rescan_btn.pressed.connect(func() -> void:
		rescan()
		show_status("Library rescanned: %d maps, %d tokens" % [scanner.maps.size(), scanner.tokens.size()], &"info"))
	bar.add_child(rescan_btn)
	var gen_btn := Button.new()
	gen_btn.text = "🏰 New random dungeon"
	gen_btn.tooltip_text = "Make a random dungeon level (rooms, corridors, doors, furniture, braziers) in map_library/Generated:\na map for the 2D table that the 3D table builds with real walls, floors and props"
	gen_btn.focus_mode = Control.FOCUS_NONE
	gen_btn.pressed.connect(generate_dungeon)
	bar.add_child(gen_btn)
	var cave_btn := Button.new()
	cave_btn.text = "🪨 New random cave"
	cave_btn.tooltip_text = "Make a random cave (winding passages, chambers, pools, rubble, a campfire) in map_library/Generated"
	cave_btn.focus_mode = Control.FOCUS_NONE
	cave_btn.pressed.connect(generate_dungeon.bind(-1, Vector2i(30, 22), true))
	bar.add_child(cave_btn)
	var key_btn := Button.new()
	key_btn.text = "🔑 API key"
	key_btn.tooltip_text = "Your Gemini API key for AI portraits, stand-in tokens and animated maps"
	key_btn.focus_mode = Control.FOCUS_NONE
	key_btn.pressed.connect(func() -> void:
		var d := ApiKeyDialog.new()
		d.message.connect(show_status)
		add_child(d)
		d.popup_centered())
	bar.add_child(key_btn)


const GENERATED_CATEGORY := "Generated"


func _build_bottom_bar(column: Control) -> void:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"LauncherBar"
	column.add_child(panel)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 10)
	panel.add_child(bar)
	status_label = Label.new()
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status_label.max_lines_visible = 2
	bar.add_child(status_label)
	show_status(DEFAULT_TIP, &"tip")
	restore_btn = Button.new()
	restore_btn.text = "Restore unsaved changes…"
	restore_btn.tooltip_text = "An emergency copy of unsaved changes exists for this map folder (a save failed when the table was left)."
	restore_btn.visible = false
	restore_btn.pressed.connect(_confirm_restore_recovery)
	bar.add_child(restore_btn)
	fresh_btn = Button.new()
	fresh_btn.text = "Start fresh…"
	fresh_btn.theme_type_variation = &"LauncherDanger"
	fresh_btn.tooltip_text = "Remove EVERY saved creature of this map folder (config.json.bak-<time> is written first)\nand open the table with the rows as brand new creatures. Asks for confirmation."
	fresh_btn.pressed.connect(_confirm_start_fresh)
	bar.add_child(fresh_btn)
	launch_btn = Button.new()
	launch_btn.theme_type_variation = &"LauncherAccent"
	launch_btn.custom_minimum_size = Vector2(250, 44)
	launch_btn.add_theme_font_size_override("font_size", 16)
	launch_btn.pressed.connect(_launch_tabletop)
	bar.add_child(launch_btn)
	launch_3d_btn = Button.new()
	launch_3d_btn.text = "🎲 Launch 3D"
	launch_3d_btn.custom_minimum_size = Vector2(0, 44)
	launch_3d_btn.tooltip_text = "Open the same encounter on the 3D table"
	launch_3d_btn.pressed.connect(_launch_tabletop_3d)
	bar.add_child(launch_3d_btn)


func _timer(delay: float, on_timeout: Callable) -> Timer:
	var t := Timer.new()
	t.one_shot = true
	t.wait_time = delay
	t.timeout.connect(on_timeout)
	add_child(t)
	return t


## Re-reads the asset tree; keeps the selection when its map still exists.
func rescan(refresh_rows: bool = true) -> void:
	_flush_pending_saves() # the rows are re-read from the file below
	scanner = AssetScanner.new()
	scanner.scan_all()
	adventure_dir = scanner.library_dir()
	map_tab.populate(scanner)
	monster_tab.populate(scanner.tokens_in("monster"))
	sprite_library.populate(scanner.tokens_in("player"))
	encounter_tab.set_familiars(scanner.tokens_in("summon"))
	_load_roster()
	_load_characters()
	if refresh_rows:
		campaign_tab.refresh()
	if scanner.adventure_error != "":
		show_status("map_library/config.json cannot be read — grid sizes fall back to the file names: " + scanner.adventure_error, &"error")
	if selected_map != null:
		var again := scanner.find_map(selected_map.path)
		if again != null:
			select_map(again)
			return
		selected_map = null
	if refresh_rows:
		_refresh_roster_ui()
	_update_selection_label()


## Selects a map: preview, grid dims, the folder's saved creatures.
func select_map(m: AssetScanner.MapInfo) -> void:
	_flush_pending_saves() # a Cols/Rows edit of the previous map must not land on this one
	selected_map = m
	var adv_dir := ConfigManager.adventure_dir_for(m.path)
	if adv_dir != adventure_dir:
		adventure_dir = adv_dir
		_load_roster()
	map_tab.select_path(m.path)
	var px := _native_size(m)
	var dims := scanner.resolve_dims(m.filename, px)
	m.width_squares = dims.x
	m.height_squares = dims.y
	map_tab.set_card_dims(m.path, dims)
	map_tab.detail.show_map(m, dims, px)
	_resolve_calibration(m, px)
	_request_preview(m)
	_prewarm_video(m)
	var enc := ConfigManager.load_encounter(m.path.get_base_dir())
	_selected_load_error = enc.load_error
	_refresh_notes()
	roster_model.set_saved(enc.creatures, scanner)
	_refresh_roster_ui()
	_update_selection_label()
	Session.set_setting("launcher_last_map", m.path)


## Warnings under the preview: unreadable configs, ffmpeg missing for an animated map.
func _refresh_notes() -> void:
	if selected_map == null:
		return
	var notes := PackedStringArray()
	if _selected_load_error != "":
		notes.append("⚠ config.json cannot be read — the table opens READ-ONLY: " + _selected_load_error)
	if scanner.adventure_error != "":
		notes.append("⚠ map_library/config.json cannot be read: grid sizes fall back to the file names.")
	if _needs_ffmpeg(selected_map) and _media.is_tools_ready() and not _media.has_ffmpeg():
		notes.append("⚠ " + _media.get_tools_error())
	map_tab.detail.set_notes("\n".join(notes))


func _on_tools_detected(_ffmpeg_ok: bool, _error: String) -> void:
	_refresh_notes()


func _needs_ffmpeg(m: AssetScanner.MapInfo) -> bool:
	return m != null and m.is_video and m.kind != MediaFiles.KIND_OGV and _media != null


## Starts the Theora conversion of a selected video map so the table opens with it ready; the
## previous map's conversion is abandoned (a queued one is dropped, a running one is cached).
func _prewarm_video(m: AssetScanner.MapInfo) -> void:
	var want := m.path if _needs_ffmpeg(m) else ""
	if want == _prewarmed_video or _media == null:
		return
	if _prewarmed_video != "":
		_media.abandon(_prewarmed_video)
	_prewarmed_video = want
	if want != "":
		_media.request_playable(want)


func select_map_path(path: String) -> bool:
	var m := scanner.find_map(path)
	if m == null:
		return false
	select_map(m)
	return true


## A new random dungeon level (or [param cave]) in map_library/Generated, selected; [param seed_value] < 0 picks one.
func generate_dungeon(seed_value: int = -1, size: Vector2i = Vector2i(30, 22), cave := false) -> String:
	if seed_value < 0:
		seed_value = randi() % 100000
	var dir := scanner.library_dir().path_join(GENERATED_CATEGORY)
	var level := DungeonGen.generate_cave(size.x, size.y, seed_value) if cave else DungeonGen.generate(size.x, size.y, seed_value)
	var made := LevelMap.create(dir, ("Cave %d" if cave else "Dungeon %d") % seed_value, level)
	if not made["ok"]:
		show_status("The level could not be made: " + str(made["error"]), &"error")
		return ""
	rescan()
	select_map_file(GENERATED_CATEGORY, str(made["path"]).get_file())
	var rendering := _render_level(seed_value, size, cave)
	show_status("Made %s — add monsters and the party, then 🎲 Launch 3D.%s" % [str(made["path"]).get_file().get_basename(),
		" A Blender render replaces its picture in about 10 minutes (Rescan)." if rendering else ""], &"info")
	return made["path"]


## Starts tools/render/render_level.sh for the level in the background when Blender's bpy is set up (the DM's own
## machine, not an exported build); its render replaces the flat picture.
func _render_level(seed_value: int, size: Vector2i, cave: bool) -> bool:
	if OS.has_feature("template") or OS.has_environment(ConfigManager.ASSETS_READONLY_ENV):
		return false
	var bpy := OS.get_environment("DND_BPY") if OS.has_environment("DND_BPY") \
		else OS.get_environment("HOME").path_join(".local/share/dnd_rig/venv_rig/bin/python")
	var script := ProjectSettings.globalize_path("res://tools/render/render_level.sh")
	if not FileAccess.file_exists(bpy) or not FileAccess.file_exists(script):
		return false
	var args := PackedStringArray([script, str(seed_value), "%dx%d" % [size.x, size.y]])
	if cave:
		args.append("--cave")
	return OS.create_process("bash", args) > 0


func select_map_file(category: String, file: String) -> bool:
	for m in scanner.maps:
		if m.category == category and m.filename == file:
			select_map(m)
			return true
	return false


func _restore_last_map() -> bool:
	var last := str(Session.get_setting("launcher_last_map", ""))
	if last == "":
		last = str(Session.get_setting("last_map_path"))
	return last != "" and select_map_path(last)


## Pixel size: the scanner's header read (stills, GIF, MP4), else the media service (webm etc.
## arrive through video_info_ready), else the poster's size.
func _native_size(m: AssetScanner.MapInfo) -> Vector2:
	if m.native_px != Vector2.ZERO:
		return m.native_px
	if _media != null:
		var info := _media.get_video_info(m.path)
		if info.get("ok", false):
			return Vector2(float(info["width"]), float(info["height"]))
		if m.is_video:
			_media.request_video_info(m.path)
	if m.poster_path != "":
		var ps := ImageHeader.read_size(m.poster_path)
		if ps != Vector2i.ZERO:
			return Vector2(ps)
	return Vector2.ZERO


func _request_preview(m: AssetScanner.MapInfo) -> void:
	_preview_source = m.path if not m.is_video else m.poster_path
	if _preview_source == "" and _media != null:
		_preview_source = _media.get_poster_path(m.path)
		if _preview_source == "":
			_media.request_poster(m.path)
			return
	if _preview_count >= PREVIEW_CACHE_MAX and not _preview_thumbs.is_loading():
		# The loader keeps every 1024 px preview in VRAM: start a fresh one now and then (its disk cache stays).
		_preview_thumbs.queue_free()
		_preview_thumbs = ThumbnailLoader.new(PREVIEW_PX)
		add_child(_preview_thumbs)
		_preview_thumbs.thumb_ready.connect(_on_preview_ready)
		_preview_count = 0
	_preview_count += 1
	_preview_thumbs.request_one(_preview_source)


func _on_preview_ready(source: String, tex: Texture2D) -> void:
	if source == _preview_source and selected_map != null:
		map_tab.detail.set_preview_texture(tex)


func _on_poster_ready(path: String, _tex: Texture2D) -> void:
	if selected_map != null and path == selected_map.path and _preview_source == "":
		_request_preview(selected_map)


## ffprobe result for a video map without header info: the rows follow the real aspect unless the
## DM already edited the grid.
func _on_video_info(path: String, info: Dictionary) -> void:
	if selected_map == null or path != selected_map.path or not info.get("ok", false):
		return
	var px := Vector2(float(info["width"]), float(info["height"]))
	map_tab.detail.set_native_size(px)
	var untouched := map_tab.detail.get_dims() == Vector2i(selected_map.width_squares, selected_map.height_squares)
	if untouched and scanner.adventure_maps.get(selected_map.filename) == null:
		var dims := scanner.resolve_dims(selected_map.filename, px)
		selected_map.width_squares = dims.x
		selected_map.height_squares = dims.y
		map_tab.set_card_dims(selected_map.path, dims)
		map_tab.detail.set_dims(dims, false)
		_update_selection_label()
	if untouched:
		_resolve_calibration(selected_map, px)


## The grid the table will use for [param m]: the saved calibration, else the cached detection, else V1's
## grid now and the detector on a worker thread (the panel is updated when it finishes). [param ignore_saved]
## = the panel's Auto-detect: the detector's answer even when a calibration is saved.
func _resolve_calibration(m: AssetScanner.MapInfo, px: Vector2, ignore_saved: bool = false) -> void:
	if px == Vector2.ZERO:
		map_tab.detail.set_calibration({})
		return
	var entry: Dictionary = _map_entry(m.filename)
	var saved := MapCalibration.from_saved(entry, px)
	var cal := {} if ignore_saved else saved
	if cal.is_empty():
		var image := MapCalibration.analysis_image(m.path) if ignore_saved or bool(Session.get_setting("grid_autodetect")) else ""
		var hint := MapCalibration.hint_for(m.filename, entry)
		if image != "":
			cal = MapCalibration.cached(image, px, hint)
		if cal.is_empty():
			cal = MapCalibration.provisional(m.filename, entry, Vector2i(m.width_squares, m.height_squares), px)
			if image != "" and _media != null:
				cal["pending"] = true
				_media.run_async(MapCalibration.detect_job.bind(image, px, hint, MapCalibration.cache_dir()),
					_on_calibration_ready.bind(m.path, px))
		cal["flagged"] = MapCalibration.override_warning(entry, m.filename, px)
	map_tab.detail.set_calibration(cal, ignore_saved and not saved.is_empty())


func _on_calibration_ready(result: Variant, path: String, px: Vector2) -> void:
	if selected_map == null or selected_map.path != path or typeof(result) != TYPE_DICTIONARY:
		return
	var cal: Dictionary = result
	var shown := map_tab.detail.calibration
	if not bool(shown.get("pending", false)):
		return # the DM edited the grid meanwhile
	if cal.has("error") or cal.is_empty():
		shown.erase("pending")
		map_tab.detail.set_calibration(shown)
		return
	var entry := _map_entry(selected_map.filename)
	cal["flagged"] = MapCalibration.override_warning(entry, selected_map.filename, px)
	# the detector only runs over a saved calibration when Auto-detect asked for it
	map_tab.detail.set_calibration(cal, not MapCalibration.from_saved(entry, px).is_empty())


func _map_entry(file: String) -> Dictionary:
	var e: Variant = scanner.adventure_maps.get(file)
	return e if typeof(e) == TYPE_DICTIONARY else {}


## The panel's Auto-detect: the detector's grid for the selected map (nothing is written until it is saved).
func _autodetect_calibration() -> void:
	if selected_map != null:
		_resolve_calibration(selected_map, map_tab.detail.native_px, true)


## The panel's Reset: back to the resolved grid; [param forget_saved] first removes the saved calibration
## (w/h return to the file name) so the detector or V1's rules decide again.
func _reset_calibration(forget_saved: bool) -> void:
	if selected_map == null:
		return
	var m := selected_map
	var px := map_tab.detail.native_px
	if forget_saved:
		_flush_pending_saves()
		var adv_dir := ConfigManager.adventure_dir_for(m.path)
		var err := MapCalibration.clear_saved(adv_dir, m.filename, px)
		if err != OK:
			show_status("Saved grid not removed: " + ConfigManager.last_error, &"error")
			return
		var entry := ConfigManager.get_map_entry(adv_dir, m.filename)
		if not entry.is_empty():
			scanner.adventure_maps[m.filename] = entry
			var dims := Vector2i(Coerce.to_int(entry.get("w"), m.width_squares), Coerce.to_int(entry.get("h"), m.height_squares))
			m.width_squares = dims.x
			m.height_squares = dims.y
			map_tab.set_card_dims(m.path, dims)
			map_tab.detail.set_dims(dims, false)
			_update_selection_label()
		show_status("Saved grid removed for %s — the printed grid or the file name decides again." % m.stem(), &"info")
	_resolve_calibration(m, px)


## "Keep this grid": the shown calibration becomes maps[file].scan_data.v2_grid, w/h follow for V1.
func _on_calibration_confirmed(cal: Dictionary) -> void:
	if selected_map == null or cal.is_empty():
		return
	_flush_pending_saves()
	var m := selected_map
	var err := MapCalibration.save(ConfigManager.adventure_dir_for(m.path), m.filename, cal)
	if err != OK:
		show_status("Grid not saved: " + ConfigManager.last_error, &"error")
		return
	var dims := Vector2i(int(cal["cols"]), int(cal["rows"]))
	_remember_dims(m, dims, cal)
	map_tab.detail.set_dims(dims, false)
	cal["saved"] = true
	cal["flagged"] = ""
	map_tab.detail.set_calibration(cal)
	_update_selection_label()
	show_status("Grid saved for %s: %s" % [m.stem(), MapCalibration.describe(cal)], &"success")


## The scanner's copy of maps[file] and the card follow a saved grid.
func _remember_dims(m: AssetScanner.MapInfo, dims: Vector2i, cal: Dictionary) -> void:
	m.width_squares = dims.x
	m.height_squares = dims.y
	var entry := _map_entry(m.filename)
	entry["w"] = dims.x
	entry["h"] = dims.y
	if not cal.is_empty():
		var scan: Dictionary = (entry["scan_data"] as Dictionary).duplicate(true) if typeof(entry.get("scan_data")) == TYPE_DICTIONARY else {}
		scan[MapCalibration.KEY] = MapCalibration.to_saved(cal)
		entry["scan_data"] = scan
	scanner.adventure_maps[m.filename] = entry
	map_tab.set_card_dims(m.path, dims)


func _on_dims_changed(cols: int, rows: int) -> void:
	if selected_map == null:
		return
	if not _pending_dims.is_empty() and _pending_dims["map"] != selected_map:
		_save_dims()
	_pending_dims = {"map": selected_map, "dims": Vector2i(cols, rows), "px": map_tab.detail.native_px}
	_dims_timer.start()


## Writes the edited Cols/Rows into the adventure config maps[file]: w/h (V1 calibration; scale and the
## rest of scan_data are kept) plus, when the image size is known, the same grid as scan_data.v2_grid.
func _save_dims() -> void:
	if _pending_dims.is_empty():
		return
	var m: AssetScanner.MapInfo = _pending_dims["map"]
	var dims: Vector2i = _pending_dims["dims"]
	var px: Vector2 = _pending_dims.get("px", Vector2.ZERO)
	var cal := MapCalibration.from_dims(dims.x, dims.y, px, "dm", 1.0) if px != Vector2.ZERO else {}
	var adv_dir := ConfigManager.adventure_dir_for(m.path)
	var err := MapCalibration.save(adv_dir, m.filename, cal) if not cal.is_empty() else \
		ConfigManager.set_map_entry(adv_dir, m.filename, {"w": dims.x, "h": dims.y}, {"scale": 1.0, "scan_data": {}})
	if err == ERR_BUSY and _retry_later(_dims_timer):
		return
	_pending_dims = {}
	if err != OK:
		show_status("Grid size not saved: " + ConfigManager.last_error, &"error")
		return
	_busy_retries = 0
	_remember_dims(m, dims, cal)
	if m == selected_map:
		if not cal.is_empty() and map_tab.detail.calibration.get("source") == "dm":
			cal["saved"] = true
			map_tab.detail.set_calibration(cal)
		_update_selection_label()


func _update_selection_label() -> void:
	if _on_campaign_tab():
		selection_label.text = campaign_tab.selection_text()
		return
	if selected_map == null:
		selection_label.text = "No map selected — pick one in the Maps tab"
		return
	var d := map_tab.detail.get_dims()
	selection_label.text = "%s / %s  ·  %d × %d" % [selected_map.category, selected_map.stem(), d.x, d.y]


func _load_roster() -> void:
	var cfg := ConfigManager.load_adventure(adventure_dir)
	var saved: Array[CreatureState] = roster_model.saved
	roster_model.load(cfg, scanner, saved)


## Re-reads the character files: the Characters tab and the party rows follow them.
func _load_characters() -> void:
	characters = CharacterStore.list()
	_refresh_characters_tab()


func _refresh_characters_tab() -> void:
	if roster_model.apply_characters(characters, scanner):
		_roster_timer.start()
	var adoptable := roster_model.party_rows().filter(func(r: Dictionary) -> bool: return not r.has("character_id")).size()
	characters_tab.populate(characters, adoptable, _sprite_path, CharacterStore.last_errors)
	tab_container.set_tab_title(4, "📜 Characters (%d)" % characters.size() if not characters.is_empty() else "📜 Characters")


func _sprite_path(file: String) -> String:
	var t := scanner.find_token(file, "player") if scanner != null else null
	return t.path if t != null else ""


## Refreshes the row widgets (rebuilt only when the rows changed), badges and the launch buttons.
func _refresh_roster_ui() -> void:
	roster_model.set_saved(roster_model.saved, scanner)
	if roster_model.apply_characters(characters, scanner):
		_roster_timer.start()
	var folder := selected_map.path.get_base_dir().get_file() if selected_map != null else ""
	encounter_tab.refresh(roster_model, folder)
	_refresh_marks()
	_update_launch_label()
	_refresh_restore_button()


func _refresh_restore_button() -> void:
	if restore_btn == null:
		return
	var folder := _restore_folder()
	restore_btn.visible = folder != "" and not RecoveryStore.list_unsaved(folder).is_empty()


## The folder whose emergency copies the Restore button offers: the Campaign tab's encounter, else the selected map's.
func _restore_folder() -> String:
	if _on_campaign_tab():
		return str(campaign_tab.encounter.get("path", ""))
	return selected_map.path.get_base_dir() if selected_map != null else ""


func _refresh_marks() -> void:
	sprite_library.clear_marks()
	monster_tab.clear_marks()
	var party := roster_model.party_rows()
	party_tab.populate(party)
	tab_container.set_tab_title(3, "🧝 Party (%d)" % party.size() if not party.is_empty() else "🧝 Party")
	var ids := PackedStringArray()
	for row in party:
		if row.has("character_id"):
			ids.append(str(row["character_id"]))
	characters_tab.set_in_party(ids)
	for row in roster_model.rows:
		if row["kind"] == "party":
			sprite_library.set_marked(row["file"], true, "In the party")
		else:
			monster_tab.set_marked(row["file"], true, "In the encounter (Qty %d)" % int(row["count"]))


func _update_launch_label() -> void:
	var n_saved := roster_model.saved.size()
	var n_new := roster_model.new_count()
	var has_map := selected_map != null
	launch_btn.disabled = not has_map
	launch_3d_btn.disabled = not has_map
	if not has_map:
		launch_btn.text = "▶ Launch 2D (select a map)"
	elif n_saved == 0 and n_new == 0:
		launch_btn.text = "▶ Launch 2D (empty table)"
	else:
		launch_btn.text = "▶ Launch 2D (%d saved + %d new)" % [n_saved, n_new]
	fresh_btn.text = "Start fresh (remove %d saved creature%s)…" % [n_saved, "" if n_saved == 1 else "s"]
	fresh_btn.disabled = n_saved == 0 or not has_map
	tab_container.set_tab_title(1, "🛡 Encounter (%d)" % roster_model.rows.size() if not roster_model.rows.is_empty() else "🛡 Encounter")
	var missing := roster_model.missing_art_rows().size()
	if missing > 0 and missing != _missing_warned: # once per change, not on every keystroke
		show_status("%d row%s without a token image will not be launched (see the Encounter tab)." % [missing, "" if missing == 1 else "s"], &"warning")
	_missing_warned = missing


func _on_roster_edited() -> void:
	roster_model.dirty = true
	_update_launch_label()
	_roster_timer.start()


func _add_monster(t: AssetScanner.TokenInfo) -> void:
	var row := roster_model.add_token(t)
	_refresh_roster_ui()
	_roster_timer.start()
	show_status("%s: Qty %d in the encounter" % [row["name"], int(row["count"])], &"success")


## Monsters tab right-click: one fewer of [param t]; a new copy first, else (asked) one saved on the map.
func _remove_monster(t: AssetScanner.TokenInfo) -> void:
	var row := roster_model.find_row(t.filename, "token")
	if not row.is_empty() and roster_model.remove_one(row):
		_refresh_roster_ui()
		_roster_timer.start()
		var left := roster_model.find_row(t.filename, "token")
		show_status("%s: Qty %d in the encounter" % [t.name, int(left["count"])] if not left.is_empty()
			else "%s removed from the encounter" % t.name, &"success")
		return
	# a row resolves to the saved creatures' own path (they may point at a folder that moved)
	var path := str(row["token_path"]) if not row.is_empty() else t.path
	var saved := roster_model.saved_with(path)
	if saved.is_empty() or selected_map == null:
		show_status("%s is not in the encounter" % t.name, &"info")
		return
	_ask("Remove from the map", "%s is saved on the map %s (%d there).\nRemove one from the map? config.json.bak-<time> is written first." % [
		saved[-1].name, selected_map.path.get_base_dir().get_file(), saved.size()], "Remove 1 from the map",
		_remove_saved.bind(path, 1))


## Encounter tab ✕ on a row whose token has creatures saved on the map.
func _offer_remove_saved(row: Dictionary) -> void:
	var n := roster_model.saved_with(str(row["token_path"])).size()
	if n == 0:
		return
	_ask("Remove from the map too?", "The row is gone, but %d %s %s still saved on the map and will open with it.\nRemove %s from the map as well? config.json.bak-<time> is written first." % [
		n, str(row["name"]), "is" if n == 1 else "are", "it" if n == 1 else "them"], "Remove %d from the map" % n,
		_remove_saved.bind(str(row["token_path"]), n))


## Removes the last [param n] saved creatures with [param token_path] from the selected map folder's config.json.
func _remove_saved(token_path: String, n: int) -> void:
	if selected_map == null:
		return
	var folder := selected_map.path.get_base_dir()
	var enc := ConfigManager.load_encounter(folder)
	if enc.load_error != "":
		show_status("Not removed: " + enc.load_error, &"error")
		return
	var ids := PackedStringArray()
	for c in enc.creatures:
		if c.token_path == token_path:
			ids.append(c.id)
	ids = ids.slice(maxi(0, ids.size() - n))
	if ids.is_empty():
		return
	if ConfigManager.write_backup(folder.path_join(ConfigManager.CONFIG_FILE)) != OK:
		show_status("Not removed: no backup could be written (%s)" % ConfigManager.last_error, &"error")
		return
	for id in ids:
		enc.remove_creature(id)
	var err := ConfigManager.save_encounter(enc)
	if err != OK:
		show_status("Not removed: " + (ConfigManager.last_error if ConfigManager.last_error != "" else error_string(err)), &"error")
		return
	roster_model.set_saved(enc.creatures, scanner)
	var row := roster_model.find_row(token_path.get_file(), "token")
	if not row.is_empty():
		# a row left at Qty 1 would make the launch create the removed creature again
		if int(row["count"]) - ids.size() <= 0:
			roster_model.remove_row(row)
		else:
			row["count"] = int(row["count"]) - ids.size()
			roster_model.dirty = true
	_refresh_roster_ui()
	_roster_timer.start()
	show_status("Removed %d from the map (backup written)" % ids.size(), &"success")


func _add_party_member(t: AssetScanner.TokenInfo) -> void:
	var row := roster_model.add_party_member(t)
	if row.is_empty():
		show_status("%s is already in the party" % t.name, &"warning")
		return
	_refresh_roster_ui()
	_refresh_characters_tab()
	_roster_timer.start()
	show_status("%s joined the party" % row["name"], &"success")


## ➕ Add to party on the Characters tab: the character's sprite joins as a party row.
func _add_character_to_party(character_id: String) -> void:
	var rec: Dictionary = {}
	for r in characters:
		if str(r["id"]) == character_id:
			rec = r
	var sprite := Coerce.to_str(rec.get("sprite"), "")
	var t := scanner.find_token(sprite, "player") if sprite != "" else null
	if t == null:
		show_status("%s has no sprite to put on the map: pick one with Edit… first" % Coerce.to_str(rec.get("name"), "The character"), &"warning")
		return
	_add_party_member(t)


## ✕ Remove on a Party card: the row goes; the character and its saved creature stay.
func _remove_party_row(file: String) -> void:
	var row := roster_model.find_row(file, "party")
	if row.is_empty():
		return
	roster_model.remove_row(row)
	_on_roster_edited()
	_refresh_roster_ui()
	show_status("%s left the party" % row["name"], &"info")


func _clear_rows() -> void:
	roster_model.clear()
	_refresh_roster_ui()
	_roster_timer.start()


## Autosave of the rows into the adventure config (V1 "tokens"/"player_sprites"), lossless.
func _save_roster() -> void:
	if not roster_model.dirty:
		return
	var err := ConfigManager.update_adventure(adventure_dir,
		{"tokens": roster_model.to_tokens(), "player_sprites": roster_model.to_player_sprites()})
	if err == ERR_BUSY and _retry_later(_roster_timer):
		return
	if err != OK:
		if not _roster_save_warned:
			show_status("Rows not saved to %s: %s" % [adventure_dir.path_join("config.json"), ConfigManager.last_error], &"error")
			_roster_save_warned = true
		return
	_busy_retries = 0
	roster_model.dirty = false


## The adventure config looked mid-write (another program): retry a few times, then report.
func _retry_later(timer: Timer) -> bool:
	_busy_retries += 1
	if _busy_retries > 5:
		_busy_retries = 0
		return false
	timer.start()
	return true


## Opens the selected map's encounter in the Session (rows only add/reuse; see the class doc).
## Returns OK, ERR_FILE_CORRUPT (opened read-only) or ERR_UNCONFIGURED (no map).
func _prepare_session() -> Error:
	if selected_map == null:
		return ERR_UNCONFIGURED
	_flush_pending_saves()
	return Session.start_encounter(selected_map.path, map_tab.detail.get_dims(),
		roster_model.launch_rows(), roster_model.launch_party(), true)


func _flush_pending_saves() -> void:
	if not _roster_timer.is_stopped():
		_roster_timer.stop()
		_save_roster()
	if not _pending_dims.is_empty():
		_dims_timer.stop()
		_save_dims()


func _launch_tabletop() -> void:
	_launch(Session.goto_tabletop_2d)


func _launch_tabletop_3d() -> void:
	_launch(Session.goto_tabletop_3d)


func _launch(go: Callable, ai_map_ok: bool = false) -> void:
	if selected_map == null:
		show_status("Select a map first", &"warning")
		return
	if not ai_map_ok and _ai_map_busy():
		_ask("AI map in progress", AI_MAP_LEAVE + "\n\nLaunch anyway?", "Launch", _launch.bind(go, true))
		return
	if animate_dialog != null and animate_dialog.call("is_busy"):
		_ask("Animation in progress", "A map animation is still being generated. Leaving the launcher stops waiting for it;\nthe job stays resumable from the Animate dialog for 2 days.\n\nLaunch anyway?", "Launch", func() -> void:
			if _prepare_session() != ERR_UNCONFIGURED:
				_go_after_character_edits(go))
		return
	if _prepare_session() != ERR_UNCONFIGURED:
		_go_after_character_edits(go)


## The Campaign tab's AI map call goes with the launcher (its picture is lost; it may still be billed).
func _ai_map_busy() -> bool:
	return campaign_tab != null and campaign_tab.ai_map_busy()


func _on_campaign_tab() -> bool:
	return campaign_tab != null and tab_container.get_current_tab_control() == campaign_tab


## The bottom bar's launch buttons belong to the map library; the Campaign tab has its own Run buttons.
func _on_tab_changed(_tab: int) -> void:
	var campaign := _on_campaign_tab()
	for b: Button in [fresh_btn, launch_btn, launch_3d_btn]:
		b.visible = not campaign
	_refresh_restore_button()
	_update_selection_label()
	if status_label.text == DEFAULT_TIP or status_label.text == CAMPAIGN_TIP:
		show_status(_tip(), &"tip")


func _tip() -> String:
	return CAMPAIGN_TIP if _on_campaign_tab() else DEFAULT_TIP


## The Campaign tab created or changed characters; a new AI token file of theirs joins the token library first.
func _on_campaign_characters_changed() -> void:
	_load_characters()
	for rec in characters:
		var sprite := Coerce.to_str(rec.get("sprite"), "")
		if PortraitFiles.is_token_file(sprite) and scanner.find_token(sprite, "player") == null \
				and FileAccess.file_exists(PortraitFiles.sprites_dir().path_join(sprite)):
			rescan(false)
			break
	_refresh_roster_ui()


## The Campaign tab's Run: the selected encounter with the campaign's party (CampaignTab.start_selected). A scene
## always opens on the 2D table.
func _run_campaign_encounter(view: StringName) -> void:
	_flush_pending_saves()
	var scene := CampaignStore.is_scene(campaign_tab.encounter.get("data", {}))
	var err := campaign_tab.start_selected()
	if err == OK or err == ERR_FILE_CORRUPT:
		_go_after_character_edits(Session.goto_tabletop_3d if view == &"3d" and not scene else Session.goto_tabletop_2d)


## The table sent the party on to the next encounter (CampaignTab.pending_run): select it and run it; when that fails
## the launcher stays, with the encounter selected and the reason in the status line.
func _run_pending() -> void:
	var run := CampaignTab.pending_run
	CampaignTab.pending_run = {}
	if run.is_empty():
		return
	tab_container.current_tab = campaign_tab.get_index()
	if str(campaign_tab.campaign.get("dir", "")) != str(run["dir"]):
		campaign_tab.select_campaign(str(run["dir"]))
	if not campaign_tab.select_encounter(str(run["id"])):
		show_status("The next encounter (%s) is not in the campaign any more." % run["id"], &"warning")
		return
	_run_campaign_encounter(StringName(run.get("view", &"2d")))


## When the classic app (V1) changed characters on this map, the DM decides first (CharacterEditsDialog).
func _go_after_character_edits(go: Callable) -> void:
	var pending: Array[Dictionary] = Session.pending_character_edits()
	if pending.is_empty():
		go.call()
		return
	var d := CharacterEditsDialog.new(pending)
	d.theme = theme
	d.decided.connect(func(take: Dictionary) -> void:
		_report_resolve(Session.resolve_character_choices(take))
		go.call())
	d.deferred.connect(go)
	add_child(d)
	d.popup_centered()


func _report_resolve(err: Error) -> void:
	if err != OK:
		show_status("Characters not saved: " + Session.last_error, &"error")


## "Start fresh": lists the saved creatures (re-read from the file now) and asks first.
func _confirm_start_fresh() -> void:
	if selected_map == null:
		return
	var folder := selected_map.path.get_base_dir()
	var enc := ConfigManager.load_encounter(folder)
	if enc.load_error != "":
		show_status("Cannot start fresh: " + enc.load_error, &"error")
		return
	var names := PackedStringArray()
	for c in enc.creatures:
		names.append(c.name)
	if names.is_empty():
		roster_model.set_saved(enc.creatures, scanner)
		_refresh_roster_ui()
		return
	var text := "This REMOVES the %d saved creature%s of %s/config.json\n(a backup config.json.bak-<time> is written first; effects, walls and the log stay)\nand opens the 2D table with the rows as brand new creatures:\n\n• %s\n\nContinue?" % [
		names.size(), "" if names.size() == 1 else "s", folder.get_file(), "\n• ".join(names)]
	_ask("Start fresh", text, "Remove %d and launch" % names.size(), _start_fresh)


func _start_fresh(ai_map_ok: bool = false) -> void:
	if selected_map == null:
		return
	if not ai_map_ok and _ai_map_busy():
		_ask("AI map in progress", AI_MAP_LEAVE + "\n\nStart fresh anyway?", "Start fresh", _start_fresh.bind(true))
		return
	_flush_pending_saves()
	var err := Session.start_fresh_encounter(selected_map.path, map_tab.detail.get_dims(),
		roster_model.launch_rows(), roster_model.launch_party())
	if err == OK or err == ERR_FILE_CORRUPT:
		_go_after_character_edits(Session.goto_tabletop_2d)
	else:
		show_status("Start fresh refused: " + Session.last_error, &"error")


## "Restore unsaved changes…": offers the newest emergency copy for the map folder (_restore_folder()).
func _confirm_restore_recovery() -> void:
	var folder := _restore_folder()
	if folder == "":
		return
	if CampaignStore.is_campaign_path(folder) and CampaignStore.writable_error() != "":
		show_status("Not restored: " + CampaignStore.writable_error(), &"error")
		return
	var files := RecoveryStore.list_unsaved(folder)
	if files.is_empty():
		_refresh_restore_button()
		return
	var newest: Dictionary = files[0]
	var when := Time.get_datetime_string_from_unix_time(int(newest["time"]), true)
	var why := str(newest["error"]).replace(ConfigManager.absolute_path(folder) + "/", "")
	var text := "Restore the unsaved changes saved on %s (%d creatures) into %s/config.json?\nThe current config.json is backed up first (config.json.bak-<time>).%s\n\nSave failure at the time: %s" % [
		when, int(newest["creatures"]), folder.get_file(),
		"\n%d older recovery file(s) exist under %s." % [files.size() - 1, RecoveryStore.dir_abs()] if files.size() > 1 else "",
		why]
	_ask("Restore unsaved changes", text, "Restore", _restore_recovery.bind(str(newest["path"]), folder))


func _restore_recovery(recovery_path: String, folder: String) -> void:
	var err := Session.restore_recovery(recovery_path, folder)
	if err != OK:
		show_status("Restore failed: " + Session.last_error, &"error")
	else:
		show_status("Unsaved changes restored into %s/config.json" % folder.get_file(), &"success")
	if CampaignStore.is_campaign_path(folder):
		campaign_tab.reload()
		_refresh_restore_button()
		return
	var enc := ConfigManager.load_encounter(folder)
	roster_model.set_saved(enc.creatures, scanner)
	_refresh_roster_ui()


## "Adopt the party": lists the party rows without a character and asks first.
func _confirm_adopt() -> void:
	_flush_pending_saves()
	var rows := CharacterStore.adoptable_rows(adventure_dir, CharacterStore.list())
	if rows.is_empty():
		_load_characters()
		show_status("Every party row already is a character", &"info")
		return
	_ask("Adopt the party", CharactersTab.adopt_text(rows), "Adopt %d" % rows.size(), _adopt)


func _adopt() -> void:
	var res := CharacterStore.adopt_party(adventure_dir)
	var made: Array = res["created"]
	_load_characters()
	_refresh_roster_ui()
	if str(res["error"]) != "":
		show_status("Adopting the party stopped after %d: %s" % [made.size(), res["error"]], &"error")
	else:
		show_status("%d character%s created" % [made.size(), "" if made.size() == 1 else "s"], &"success")


## The basics dialog for one character (sprites in use by other characters are refused).
func open_character_editor(id: String) -> void:
	var r := CharacterStore.load_record(id)
	if not r["ok"]:
		show_status("Cannot open the character: " + str(r["error"]), &"error")
		return
	var taken := {}
	for rec in characters:
		if str(rec["id"]) != id and Coerce.to_str(rec.get("sprite"), "") != "":
			taken[str(rec["sprite"])] = str(rec.get("name", rec["id"]))
	if character_dialog != null and is_instance_valid(character_dialog):
		character_dialog.queue_free()
	character_dialog = CharacterEditDialog.new()
	character_dialog.theme = theme
	character_dialog.saved.connect(_save_character)
	add_child(character_dialog)
	character_dialog.open_for(r["data"], taken, ConfigManager.get_base_dir().path_join("player_sprites"))


## Writes the basics (a rolling backup first); the party rows follow (a new sprite moves the character's row).
func _save_character(id: String, basics: Dictionary) -> void:
	var copy := {}
	if basics.has("copy_of"):
		var src := str(basics["copy_of"])
		basics.erase("copy_of")
		var own := CharacterStore.load_record(id)
		var mine: Dictionary = own["data"] if own["ok"] else {}
		var is_ai := not PortraitFiles.ai_tokens(characters, id).is_empty() and PortraitFiles.ai_tokens(characters, id).has(src)
		if is_ai and PortraitFiles.ai_token_file(mine) != "":
			show_status("%s has its own AI token: delete it first (🎨 AI token… → Delete), then take a copy of %s." % [basics.get("name", id), src], &"error")
			return
		copy = PortraitFiles.copy_token(src, id, str(basics.get("name", id)), characters)
		if not copy["ok"]:
			show_status(str(copy["error"]), &"error")
			return
		basics["sprite"] = copy["file"]
	var err := CharacterStore.backup(id)
	if err == OK:
		err = CharacterStore.modify(id, func(rec: Dictionary) -> Dictionary:
			var out := CharacterRecord.with_basics(rec, basics)
			if not (copy.get("portrait", {}) as Dictionary).is_empty():
				out["portrait"] = copy["portrait"]
			return out)
	if err != OK:
		PortraitFiles.remove_files(copy.get("files", PackedStringArray()))
		show_status("%s not saved: %s" % [basics.get("name", id), CharacterStore.last_error], &"error")
		return
	if not copy.is_empty():
		rescan(false) # its own new token file
	_load_characters()
	_refresh_roster_ui()
	characters_tab.select_id(id)
	show_status("%s saved" % basics.get("name", id), &"success")


## The character sheet away from a map: its edits go into the character file (every map picks them up).
func open_character_sheet(id: String) -> void:
	var d := CharacterSheetDialog.new()
	if not d.open_for(id, Session.characters):
		d.queue_free()
		show_status("Cannot open the character sheet: " + d.last_error, &"error")
		return
	d.message.connect(show_status)
	_show_party_dialog(d)


## The new-character picker (sprites other characters use are refused).
func open_new_character() -> void:
	var taken := {}
	for rec in characters:
		if Coerce.to_str(rec.get("sprite"), "") != "":
			taken[str(rec["sprite"])] = str(rec.get("name", rec["id"]))
	var d := NewCharacterDialog.new()
	d.theme = theme
	d.created.connect(_character_created)
	_show_party_dialog(d, false)
	d.open(taken, ConfigManager.get_base_dir().path_join("player_sprites"))


func _create_character(rec: Dictionary, join_party: bool) -> void:
	var written := CharacterStore.create(rec)
	if written.is_empty():
		show_status("%s not created: %s" % [rec.get("name", "The character"), CharacterStore.last_error], &"error")
		return
	_character_created(written, join_party)


## A character written with its token files (the wizard writes both): the party row, the lists, a caster's spells.
func _character_created(written: Dictionary, join_party: bool) -> void:
	var sprite := str(written.get("sprite", ""))
	if PortraitFiles.is_token_file(sprite) and scanner.find_token(sprite, "player") == null:
		rescan(false) # its own new token file
	if join_party:
		var t := scanner.find_token(str(written.get("sprite", "")), "player")
		if t != null and not roster_model.add_party_member(t).is_empty():
			_roster_timer.start()
	_load_characters()
	_refresh_roster_ui()
	characters_tab.select_id(str(written["id"]))
	show_status("%s created: %s" % [written.get("name", ""), CharacterRecord.classes_label(CharacterModel.new(written))], &"success")
	# A caster made without spells (the wizard picks them) picks them next.
	if not CharacterModel.new(written).spellcasting().is_empty() and SheetUI.dict(written.get("spells")).is_empty():
		open_spells_editor(str(written["id"]))


## An AI token from the player's photo for a character away from a map.
func open_portrait(id: String) -> void:
	var d := PortraitDialog.new()
	if not d.open_for(id, Session.characters):
		d.queue_free()
		show_status("Cannot make an AI token: " + d.last_error, &"error")
		return
	d.message.connect(show_status)
	d.saved.connect(func(text: String) -> void:
		rescan(false)
		characters_tab.select_id(id)
		show_status(text, &"success"))
	_show_party_dialog(d)


## The Spells editor away from a map.
func open_spells_editor(id: String) -> void:
	var d := SpellsEditorDialog.new()
	if not d.open_for(id, Session.characters):
		d.queue_free()
		show_status("Cannot edit the spells: " + d.last_error, &"error")
		return
	d.message.connect(show_status)
	d.saved.connect(func(text: String) -> void:
		_load_characters()
		show_status(text, &"success"))
	_show_party_dialog(d)


## [param action] &"short_rest", &"long_rest" or &"award" for the characters of the party rows (all when none is).
func open_party_action(action: StringName) -> void:
	var ids := PackedStringArray()
	for rec in characters:
		ids.append(str(rec["id"]))
	var chosen := PackedStringArray()
	for row in roster_model.party_rows():
		if row.has("character_id"):
			chosen.append(str(row["character_id"]))
	var d: ConfirmationDialog = null
	if action == &"award":
		var award := XpAwardDialog.new()
		award.setup(Session.characters, ids, chosen)
		award.message.connect(show_status)
		award.awarded.connect(_on_party_changed)
		d = award
	else:
		var rest := RestDialog.new()
		rest.setup(RestDialog.LONG if action == &"long_rest" else RestDialog.SHORT, Session.characters, ids, chosen)
		rest.message.connect(show_status)
		rest.rested.connect(_on_party_changed)
		d = rest
	_show_party_dialog(d)


func _on_party_changed(lines: PackedStringArray) -> void:
	_load_characters()
	if not lines.is_empty():
		show_status(lines[0] if lines.size() == 1 else "%s … (%d characters)" % [lines[0], lines.size()], &"success")


func _show_party_dialog(d: Window, popup: bool = true) -> void:
	if party_dialog != null and is_instance_valid(party_dialog):
		party_dialog.queue_free()
	d.visibility_changed.connect(func() -> void:
		if not d.visible:
			_load_characters())
	add_child(d)
	party_dialog = d
	if popup:
		d.popup_centered()


func _ask(title: String, text: String, ok_text: String, on_ok: Callable) -> void:
	if _confirm != null and is_instance_valid(_confirm):
		_confirm.queue_free()
	var d := ConfirmationDialog.new()
	d.title = title
	d.dialog_text = text
	d.dialog_autowrap = true
	d.get_label().custom_minimum_size = Vector2(560, 0)
	d.ok_button_text = ok_text
	d.theme = theme
	d.confirmed.connect(on_ok)
	d.visibility_changed.connect(func() -> void:
		if not d.visible:
			d.queue_free())
	add_child(d)
	_confirm = d
	d.popup_centered()


func _open_animate_dialog() -> void:
	if selected_map == null:
		return
	if animate_dialog == null:
		var dialog_script: GDScript = load("res://src/media/ui/animate_map_dialog.gd")
		animate_dialog = dialog_script.new()
		animate_dialog.set("project_root", scanner.base_dir)
		add_child(animate_dialog)
		animate_dialog.connect("map_imported", _on_map_generated)
		animate_dialog.connect("map_generated", _on_map_generated)
	var d := map_tab.detail.get_dims()
	animate_dialog.call("open_for_map", selected_map.path, d.x, d.y, selected_map.path.get_base_dir())


## A new animated map is in the library: list it and select it.
func _on_map_generated(path: String) -> void:
	var keep := selected_map
	selected_map = null
	rescan()
	if not select_map_path(ConfigManager.absolute_path(path)):
		if keep != null:
			select_map_path(keep.path)
		return
	tab_container.current_tab = 0
	show_status("%s is in the library and selected" % path.get_file(), &"success")


## Message in the bottom bar; kinds tip / info / success / warning / error.
func show_status(text: String, kind: StringName = &"info") -> void:
	status_label.text = text
	var color := LauncherStyle.TEXT_DIM
	match kind:
		&"success": color = LauncherStyle.SUCCESS
		&"warning": color = LauncherStyle.WARN
		&"error": color = LauncherStyle.DANGER
		&"info": color = LauncherStyle.TEXT
		&"tip": color = LauncherStyle.TEXT_FAINT
	status_label.add_theme_color_override("font_color", color)
	if kind != &"tip":
		_status_timer.start()
