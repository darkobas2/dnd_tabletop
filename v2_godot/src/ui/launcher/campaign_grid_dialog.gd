class_name CampaignGridDialog
extends AcceptDialog

## One campaign map's grid in the Maps tab's MapDetailPanel, resolved and saved like the launcher's (campaigns/config.json).

signal grid_saved(file: String)

const PREVIEW_PX := 1024
const DIMS_SAVE_DELAY := 0.5
const MAX_SIZE := Vector2i(980, 680)

var panel: MapDetailPanel
var map_path := ""
var last_error := ""

var _info: AssetScanner.MapInfo = null
var _thumbs: ThumbnailLoader
var _media: MediaService = null
var _dims_timer: Timer
var _preview_source := ""


func _init() -> void:
	title = "📐 Grid"
	ok_button_text = "Close"
	exclusive = true
	# The panel's wrapping labels report a huge height before their first layout: the dialog keeps the size it is given.
	wrap_controls = false
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	panel = MapDetailPanel.new()
	panel.animate_btn.visible = false
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.dims_changed.connect(func(_c: int, _r: int) -> void: _dims_timer.start())
	panel.calibration_confirmed.connect(_on_confirmed)
	panel.autodetect_requested.connect(func() -> void: resolve(true))
	panel.reset_requested.connect(_on_reset)
	scroll.add_child(panel)
	_thumbs = ThumbnailLoader.new(PREVIEW_PX)
	add_child(_thumbs)
	_thumbs.thumb_ready.connect(func(path: String, tex: Texture2D) -> void:
		if path == _preview_source:
			panel.set_preview_texture(tex))
	_dims_timer = Timer.new()
	_dims_timer.one_shot = true
	_dims_timer.wait_time = DIMS_SAVE_DELAY
	_dims_timer.timeout.connect(_save_dims)
	add_child(_dims_timer)
	visibility_changed.connect(func() -> void:
		if not visible:
			if not _dims_timer.is_stopped():
				_dims_timer.stop()
				_save_dims()
			queue_free())


## Opens the dialog sized to the window.
func popup_fit() -> void:
	var view := get_tree().root.get_visible_rect().size
	popup_centered(Vector2i(mini(MAX_SIZE.x, int(view.x) - 60), mini(MAX_SIZE.y, int(view.y) - 40)))


func open_for(path: String) -> void:
	map_path = path
	_media = MediaService.get_instance()
	_info = AssetScanner.MapInfo.new()
	_info.path = path
	_info.filename = path.get_file()
	_info.category = "Campaign map"
	var sniffed := MediaFiles.sniff(path)
	_info.kind = sniffed["kind"]
	_info.is_video = _info.kind != MediaFiles.KIND_IMAGE
	if _info.is_video:
		_info.poster_path = MediaFiles.find_poster_sidecar(path)
	_info.native_px = CampaignReadiness.map_size(path)
	var entry := _entry()
	var dims := GridGeometry.resolve_dims(_info.filename, {_info.filename: entry} if not entry.is_empty() else {}, _info.native_px)
	panel.show_map(_info, dims, _info.native_px)
	title = "📐 Grid — %s" % _info.stem()
	_preview_source = _info.poster_path if _info.is_video else path
	if _preview_source != "":
		_thumbs.request_one(_preview_source)
	resolve(false)


## The grid as the table will resolve it; [param ignore_saved]: the detector's answer even over a saved calibration.
func resolve(ignore_saved: bool) -> void:
	var px := panel.native_px
	if px == Vector2.ZERO:
		panel.set_calibration({})
		return
	var file := map_path.get_file()
	var entry := _entry()
	var saved := MapCalibration.from_saved(entry, px)
	var cal := {} if ignore_saved else saved
	if cal.is_empty():
		var image := MapCalibration.analysis_image(map_path)
		var hint := MapCalibration.hint_for(file, entry)
		if image != "":
			cal = MapCalibration.cached(image, px, hint)
		if cal.is_empty():
			cal = MapCalibration.provisional(file, entry, panel.get_dims(), px)
			if image != "":
				cal["pending"] = true
				var job := MapCalibration.detect_job.bind(image, px, hint, MapCalibration.cache_dir())
				if _media != null:
					_media.run_async(job, _on_detected.bind(px))
				else:
					_on_detected.call_deferred(job.call(), px)
		cal["flagged"] = MapCalibration.override_warning(entry, file, px)
	panel.set_calibration(cal, ignore_saved and not saved.is_empty())


func _on_detected(result: Variant, px: Vector2) -> void:
	if not is_inside_tree() or panel.native_px != px or not bool(panel.calibration.get("pending", false)):
		return
	var shown := panel.calibration
	if typeof(result) != TYPE_DICTIONARY or (result as Dictionary).has("error") or (result as Dictionary).is_empty():
		shown.erase("pending")
		panel.set_calibration(shown)
		return
	var cal: Dictionary = result
	var entry := _entry()
	cal["flagged"] = MapCalibration.override_warning(entry, map_path.get_file(), px)
	panel.set_calibration(cal, not MapCalibration.from_saved(entry, px).is_empty())


func _on_confirmed(cal: Dictionary) -> void:
	if cal.is_empty() or not _save(cal):
		return
	cal["saved"] = true
	cal["flagged"] = ""
	panel.set_dims(Vector2i(int(cal["cols"]), int(cal["rows"])), false)
	panel.set_calibration(cal)
	grid_saved.emit(map_path.get_file())


## Cols/Rows typed: the DM's V1 grid, saved like the launcher's.
func _save_dims() -> void:
	var cal := panel.dm_calibration()
	if not cal.is_empty() and _save(cal):
		cal["saved"] = true
		panel.set_calibration(cal)
		grid_saved.emit(map_path.get_file())


func _on_reset(forget_saved: bool) -> void:
	if forget_saved:
		var why := CampaignStore.writable_error()
		var err := MapCalibration.clear_saved(CampaignStore.root_dir(), map_path.get_file(), panel.native_px) if why == "" else ERR_UNAUTHORIZED
		if err != OK:
			_fail(why if why != "" else ConfigManager.last_error)
			return
		var entry := _entry()
		panel.set_dims(Vector2i(Coerce.to_int(entry.get("w"), panel.get_dims().x), Coerce.to_int(entry.get("h"), panel.get_dims().y)), false)
		grid_saved.emit(map_path.get_file())
	resolve(false)


func _save(cal: Dictionary) -> bool:
	var why := CampaignStore.writable_error()
	var err := MapCalibration.save(CampaignStore.root_dir(), map_path.get_file(), cal) if why == "" else ERR_UNAUTHORIZED
	if err != OK:
		_fail(why if why != "" else ConfigManager.last_error)
		return false
	panel.set_notes("")
	return true


func _fail(text: String) -> void:
	last_error = text
	panel.set_notes("⚠ Grid not saved: " + text)


func _entry() -> Dictionary:
	return ConfigManager.get_map_entry(CampaignStore.root_dir(), map_path.get_file())
