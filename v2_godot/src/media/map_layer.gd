class_name MapLayer
extends Node2D
## The battle map node: a still image or a looping video (poster first), top-left at (0,0), plus the optional
## living map. The map size never changes after map_ready, so grid, tokens, walls and fog stay aligned
## (see docs/MEDIA.md).

signal map_ready(map_px: Vector2)             ## once per load_map, deferred, with the native size
signal map_failed(error: String)              ## instead of map_ready when nothing can be shown
signal texture_changed(texture: Texture2D)    ## after map_ready, e.g. poster -> live video
signal video_status_changed(status: StringName, detail: String)   ## STATUS_*, video maps only
signal transcode_progress(frac: float)        ## 0..1 while this video's Theora cache is built
signal living_analyzed(coverage: Dictionary, auto_settings: Dictionary)

const STATUS_NONE := &""
const STATUS_PREPARING := &"preparing"       ## poster (or placeholder) shown while the Theora cache is built
const STATUS_PLAYING := &"playing"
const STATUS_UNAVAILABLE := &"unavailable"   ## the video cannot play; detail says why
const PLACEHOLDER_COLOR := Color("#0a0a14")  ## V1's video placeholder colour
const DEFAULT_COLS := 20

## Much less shimmer when zoomed out on big maps (+33% VRAM).
@export var use_mipmaps := true
@export var use_gpu_particles := true
## Absolute z_index of ground (embers/fireflies) and weather particles; tokens sit at z 6.
@export var ground_particles_z := 5
@export var weather_particles_z := 7
var living_cache_dir := LivingMapAnalyzer.DEFAULT_CACHE_DIR

var _media: MediaService
var _sprite: Sprite2D
var _path := ""
var _kind: StringName = &""
var _is_video := false
var _map_size := Vector2.ZERO
var _announced := false      # size decided, map_ready queued
var _ready_emitted := false  # map_ready delivered
var _failed := false
var _token := 0
var _video_player: VideoStreamPlayer
var _status: StringName = STATUS_NONE
var _status_detail := ""
var _poster: Texture2D
var _poster_state: StringName = &""   # "", pending, ok, failed
var _info_state: StringName = &""     # "", pending, ok, failed
var _info_size := Vector2.ZERO        # native size from the container header or ffprobe
var _video_failed := false
var _video_retried := false
var _video_frames := 0
var _playable_requested := false   # a transcode we asked Media for has not finished yet
var _errors := PackedStringArray()
var _cols := 0
var _rows := 0
var _cell_px := 0.0
var _living_enabled := false
var _living_overrides := {}
var _living_auto := {}
var _living_coverage := {}
var _living_mask: Image
var _living_derived := {}
var _living_state: StringName = &""   # "", pending, done
var _living_layer: LivingMapLayer
var _light_energy_scale := 1.0


func _init() -> void:
	_sprite = Sprite2D.new()
	_sprite.name = "MapSprite"
	_sprite.centered = false
	_sprite.visible = false
	add_child(_sprite)
	set_process(false)


func _enter_tree() -> void:
	# Re-entering after _exit_tree() abandoned a pending transcode: ask again.
	if _is_video and _video_player == null and not _video_failed and not _playable_requested and _media \
			and _path != "" and _kind != MediaFiles.KIND_OGV:
		_playable_requested = true
		_media.request_playable(_path, true)


func _exit_tree() -> void:
	_abandon_transcode()


## Absolute, res:// or user:// path. map_ready / map_failed follow later, never synchronously; the previous map's
## state (living settings included) is dropped.
func load_map(path: String) -> void:
	_reset()
	_path = MediaFiles.normalize_path(path)
	if _path.is_empty():
		_fail("No map file was given.")
		return
	var s := MediaFiles.sniff(_path)
	_kind = s.kind
	match _kind:
		MediaFiles.KIND_MISSING:
			_fail("Map file not found: %s" % _path)
		MediaFiles.KIND_IMAGE:
			_get_media().run_async(MediaFiles.prepare_map_image.bind(_path, use_mipmaps, MediaFiles.MAX_TEXTURE_SIZE),
				_on_image_prepared.bind(_token), true)
		MediaFiles.KIND_GIF:
			if int(MediaFiles.probe_gif(_path, 2).get("frames", 0)) >= 2:
				_load_video()
			else:
				_load_still_gif()
		MediaFiles.KIND_VIDEO, MediaFiles.KIND_OGV:
			_load_video()
		_:
			_fail("Unsupported map file format: '%s'." % _path.get_file())


func unload() -> void:
	_reset()


## Default: the Media autoload. Set before load_map (tests, tools).
func set_media_service(svc: MediaService) -> void:
	if svc == _media:
		return
	_abandon_transcode()
	_connect_media(false)
	_media = svc
	_connect_media(true)


func get_map_path() -> String:
	return _path


## Native size; ZERO until map_ready.
func get_map_size() -> Vector2:
	return _map_size if _ready_emitted else Vector2.ZERO


func is_video() -> bool:
	return _is_video


func is_ready() -> bool:
	return _ready_emitted


## Still image, poster or the live video texture.
func get_map_texture() -> Texture2D:
	return _sprite.texture


func get_video_status() -> StringName:
	return _status


func get_video_status_detail() -> String:
	return _status_detail


## Scales the living-map effects in cells; call after map_ready and whenever the grid changes. Without
## [param cell_px] the cell is V1's width / cols.
func set_grid_info(cols: int, rows: int, cell_px: float = 0.0) -> void:
	_cols = maxi(cols, 1)
	_rows = maxi(rows, 1)
	_cell_px = maxf(cell_px, 0.0)
	if not _announced:
		return
	if _living_layer:
		_living_layer.set_grid(_grid_cells())
	if _living_state == &"done" and _living_mask != null:
		var grid := _grid_cells()
		_get_media().run_async(LivingMapAnalyzer.derive.bind(_living_mask, _map_size, grid),
			_on_living_rederived.bind(_token, grid))


func get_grid_info() -> Vector2i:
	return Vector2i(_cols, _rows)


func set_living_enabled(on: bool) -> void:
	_living_enabled = on
	_living_overrides["enabled"] = on
	_update_living()


func is_living_enabled() -> bool:
	return _living_enabled


## Merges into this map's overrides (LivingMapSettings schema; invalid values dropped, unknown keys kept).
func set_living_settings(d: Dictionary) -> void:
	var clean := LivingMapSettings.sanitize(d, true)
	for k in clean:
		_living_overrides[k] = clean[k]
	if clean.has("enabled"):
		_living_enabled = bool(clean.enabled)
	_update_living()


## Effective: schema defaults <- auto defaults from the analysis <- overrides, plus "enabled".
func get_living_settings() -> Dictionary:
	var s := LivingMapSettings.defaults()
	for k in _living_auto:
		if k != "enabled":
			s[k] = _living_auto[k]
	for k in _living_overrides:
		s[k] = _living_overrides[k]
	s["enabled"] = _living_enabled
	return s


## Only what was set explicitly: persist this as maps[<file>].living.
func get_living_overrides() -> Dictionary:
	return _living_overrides.duplicate(true)


## {} until living_analyzed; its "enabled" means something animatable was found.
func get_living_auto_settings() -> Dictionary:
	return _living_auto.duplicate()


func get_living_coverage() -> Dictionary:
	return _living_coverage.duplicate()


## Keeps only the on/off state.
func reset_living_settings() -> void:
	var keep := _living_overrides.has("enabled")
	_living_overrides.clear()
	if keep:
		_living_overrides["enabled"] = _living_enabled
	_update_living()


## Without enabling the living map, e.g. to fill a settings panel.
func request_living_analysis() -> void:
	if _announced and _living_state == &"":
		_start_living_analysis()


## Runtime only, e.g. 2.5 while fog-of-war darkness is on.
func set_light_energy_scale(f: float) -> void:
	_light_energy_scale = f
	if _living_layer:
		_living_layer.set_energy_scale(f)


## The living-map analysis' fire hotspots ({pos (map px), weight, radius}, strongest first); [] before living_analyzed.
func get_living_hotspots() -> Array:
	return _living_derived.get("hotspots", [])


## null while disabled.
func get_living_layer() -> LivingMapLayer:
	return _living_layer


func _reset() -> void:
	_abandon_transcode()
	_token += 1
	if _video_player:
		_video_player.stop()
		_video_player.queue_free()
		_video_player = null
	_teardown_living()
	_sprite.texture = null
	_sprite.material = null
	_sprite.scale = Vector2.ONE
	_sprite.visible = false
	_path = ""
	_kind = &""
	_is_video = false
	_map_size = Vector2.ZERO
	_announced = false
	_ready_emitted = false
	_failed = false
	_status = STATUS_NONE
	_status_detail = ""
	_poster = null
	_poster_state = &""
	_info_state = &""
	_info_size = Vector2.ZERO
	_video_failed = false
	_video_retried = false
	_errors = PackedStringArray()
	_living_enabled = false
	_living_overrides = {}
	_living_auto = {}
	_living_coverage = {}
	_living_mask = null
	_living_derived = {}
	_living_state = &""
	set_process(false)
	queue_redraw()


func _get_media() -> MediaService:
	if _media == null or not is_instance_valid(_media):
		_media = MediaService.get_instance()
		_connect_media(true)
	return _media


func _connect_media(on: bool) -> void:
	if _media == null or not is_instance_valid(_media):
		return
	var pairs := [[_media.playable_ready, _on_playable_ready], [_media.playable_failed, _on_playable_failed],
		[_media.transcode_progress, _on_transcode_progress], [_media.poster_ready, _on_poster_ready],
		[_media.poster_failed, _on_poster_failed], [_media.video_info_ready, _on_video_info]]
	for pair in pairs:
		var sig: Signal = pair[0]
		if on and not sig.is_connected(pair[1]):
			sig.connect(pair[1])
		elif not on and sig.is_connected(pair[1]):
			sig.disconnect(pair[1])


func _on_image_prepared(result: Variant, token: int) -> void:
	if token != _token:
		return
	var r: Dictionary = result if result is Dictionary else {}
	if not r.get("ok", false):
		_fail("Could not load the map: %s" % r.get("error", "unknown error"))
		return
	_set_display(ImageTexture.create_from_image(r.image), use_mipmaps)
	_announce(Vector2(r.native_size))


## Single-frame GIF: its ffmpeg-extracted poster is the map (Godot has no GIF decoder).
func _load_still_gif() -> void:
	var media := _get_media()
	_poster_state = &"pending"
	var tex := media.get_poster(_path)
	if tex:
		_on_poster_ready(_path, tex)
	else:
		media.request_poster(_path)


func _load_video() -> void:
	_is_video = true
	var media := _get_media()
	_set_status(STATUS_PREPARING, "")
	_poster = media.get_poster(_path)
	if _poster:
		_poster_state = &"ok"
		_set_display(_poster, false)
	else:
		_poster_state = &"pending"
		media.request_poster(_path)
	if _kind == MediaFiles.KIND_OGV:
		_info_state = &"ok"   # the stream itself tells its size
		_start_playback(_path)
		_try_announce()
		return
	var info := media.get_video_info(_path)
	if info.get("ok", false):
		_info_state = &"ok"
		_info_size = Vector2(info.width, info.height)
	else:
		_info_state = &"pending"
		media.request_video_info(_path)
	var ogv := media.get_playable(_path)
	if ogv != "":
		_start_playback(ogv)
	else:
		_playable_requested = true
		media.request_playable(_path, true)
	_try_announce()


## Nobody here waits for the pending transcode any more (a queued one is dropped, a running one still gets cached).
func _abandon_transcode() -> void:
	if _playable_requested and _media and is_instance_valid(_media):
		_media.abandon(_path)
	_playable_requested = false


func _start_playback(ogv: String) -> void:
	if _video_player:
		return
	if not FileAccess.file_exists(ogv):
		_on_video_unreadable(ogv)
		return
	var st := VideoStreamTheora.new()
	st.file = ogv
	var vp := VideoStreamPlayer.new()
	vp.name = "MapVideo"
	vp.loop = true
	vp.visible = false   # keeps decoding while hidden; only its texture is shown, on the map sprite
	vp.volume = 0.0
	vp.stream = st
	var tex := vp.get_video_texture()
	if vp.get_stream_length() <= 0.0 or tex == null or tex.get_width() <= 0:
		vp.free()
		_on_video_unreadable(ogv)
		return
	add_child(vp)
	vp.play()
	_video_player = vp
	_video_frames = 0
	set_process(true)   # swap to the video texture once the first frame is decoded
	_try_announce()


func _on_video_unreadable(ogv: String) -> void:
	if ogv != _path and not _video_retried:
		_video_retried = true
		DirAccess.remove_absolute(ogv)   # broken cache entry: convert again once
		_playable_requested = true
		_get_media().request_playable(_path, true)
		return
	_video_unavailable("The video file '%s' could not be opened." % ogv.get_file())


func _process(_delta: float) -> void:
	if _video_player == null or _status == STATUS_PLAYING:
		set_process(false)
		return
	_video_frames += 1
	# Until the first frame is decoded the video texture is fully transparent; keep the poster until then.
	if _video_player.stream_position > 0.0 or _video_frames > 30:
		_set_display(_video_player.get_video_texture(), false)
		_set_status(STATUS_PLAYING, "")
		set_process(false)


func _video_unavailable(error: String) -> void:
	_video_failed = true
	_add_error(error)
	_set_status(STATUS_UNAVAILABLE, error)
	_try_announce()


func _add_error(e: String) -> void:
	if e != "" and not e in _errors:
		_errors.append(e)


## A video map is announced once its size is known (header/ffprobe, else the decoded video, else the poster) and
## something can be shown; when everything failed: map_failed.
func _try_announce() -> void:
	if _announced or _failed:
		return
	if (_poster_state == &"ok" and _poster) or _video_player:
		var size := _info_size
		if size == Vector2.ZERO:
			if _info_state == &"pending" and _video_player == null:
				return   # the real size is on its way (ffprobe)
			size = _video_player.get_video_texture().get_size() if _video_player else _poster.get_size()
		_announce(size)
		return
	if _poster_state == &"pending" or not _video_failed:
		return   # a poster or the video may still arrive
	# Lead with why the video cannot play, else the first other error.
	var reason := _status_detail if _status == STATUS_UNAVAILABLE and _status_detail != "" else \
		(_errors[0] if not _errors.is_empty() else "no playable video or poster")
	_fail("Could not show the video map '%s': %s" % [_path.get_file(), reason])


func _announce(size: Vector2) -> void:
	if _announced or _failed or size.x <= 0.0 or size.y <= 0.0:
		return
	_announced = true
	_map_size = size
	_sprite.visible = true
	_apply_scale()
	queue_redraw()
	_emit_ready.call_deferred(_token)
	if _living_enabled:
		_update_living()


func _fail(msg: String) -> void:
	if _failed or _announced:
		return
	_failed = true
	_emit_later(map_failed, [msg])


func _set_display(tex: Texture2D, mipmaps: bool) -> void:
	_sprite.texture = tex
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS if mipmaps else CanvasItem.TEXTURE_FILTER_PARENT_NODE
	_apply_scale()
	queue_redraw()
	if _announced:
		_emit_later(texture_changed, [tex])


func _apply_scale() -> void:
	var tex := _sprite.texture
	if tex == null or not _announced:
		return
	var ts := tex.get_size()
	if ts.x > 0.0 and ts.y > 0.0:
		_sprite.scale = _map_size / ts


func _set_status(status: StringName, detail: String) -> void:
	_status = status
	_status_detail = detail
	_emit_later(video_status_changed, [status, detail])


func _emit_ready(token: int) -> void:
	if token == _token:
		_ready_emitted = true
		map_ready.emit(_map_size)


## Deferred; dropped when another map was loaded meanwhile.
func _emit_later(sig: Signal, args: Array) -> void:
	_emit_if_current.call_deferred(_token, sig, args)


func _emit_if_current(token: int, sig: Signal, args: Array) -> void:
	if token != _token:
		return
	match args.size():
		0: sig.emit()
		1: sig.emit(args[0])
		_: sig.emit(args[0], args[1])


func _draw() -> void:
	if _announced and _sprite.texture == null:
		draw_rect(Rect2(Vector2.ZERO, _map_size), PLACEHOLDER_COLOR)


func _on_playable_ready(path: String, ogv: String) -> void:
	if path == _path and _is_video and _video_player == null:
		_playable_requested = false
		_start_playback(ogv)


func _on_playable_failed(path: String, error: String) -> void:
	if path != _path or not _is_video or _video_player:
		return
	_playable_requested = false
	_video_unavailable("Video conversion was cancelled." if error == MediaService.ERR_CANCELLED else error)


func _on_transcode_progress(path: String, frac: float) -> void:
	if path == _path and _is_video:
		transcode_progress.emit(frac)


func _on_poster_ready(path: String, tex: Texture2D) -> void:
	if path != _path or _poster_state != &"pending":
		return
	_poster = tex
	_poster_state = &"ok"
	if not _is_video:   # still GIF: the poster is the map
		_set_display(tex, false)
		var gi := MediaFiles.probe_gif(_path, 1)
		_announce(Vector2(gi.width, gi.height) if gi.get("ok", false) else tex.get_size())
		return
	if _status != STATUS_PLAYING:
		_set_display(tex, false)
	_try_announce()
	if _living_state == &"done" and _living_mask == null and _living_enabled:
		_start_living_analysis()   # the poster makes mask-based effects possible now


func _on_poster_failed(path: String, error: String) -> void:
	if path != _path or _poster_state != &"pending":
		return
	_poster_state = &"failed"
	_add_error(error)
	if not _is_video:
		_fail("Could not show '%s': %s" % [_path.get_file(), error])
		return
	_try_announce()


func _on_video_info(path: String, info: Dictionary) -> void:
	if path != _path or _info_state != &"pending":
		return
	if info.get("ok", false):
		_info_state = &"ok"
		_info_size = Vector2(info.width, info.height)
	else:
		_info_state = &"failed"
		_add_error(String(info.get("error", "")))
	_try_announce()


## Map size in cells: from the calibrated cell size, else V1's width / cols (rows follow the aspect).
func _grid_cells() -> Vector2:
	var cols := float(_cols if _cols > 0 else DEFAULT_COLS)
	if _map_size.x <= 0.0:
		return Vector2(cols, cols)
	if _cell_px > 0.0:
		return _map_size / _cell_px
	return Vector2(cols, _map_size.y / (_map_size.x / cols))


func _update_living() -> void:
	if not _announced:
		return
	if not _living_enabled:
		_teardown_living()
		return
	if _living_state == &"":
		_start_living_analysis()
	if not LivingMapLayer.has_noise():
		return   # built once the first analysis result brings the noise texture
	if _living_layer == null:
		_living_layer = LivingMapLayer.new()
		_living_layer.name = "LivingMap"
		_living_layer.use_gpu_particles = use_gpu_particles
		_living_layer.ground_z = ground_particles_z
		_living_layer.weather_z = weather_particles_z
		_living_layer.setup(_sprite, _map_size, _grid_cells())
		add_child(_living_layer)
		_living_layer.set_energy_scale(_light_energy_scale)
		if _living_state == &"done":
			_living_layer.set_analysis(_living_derived, _living_mask)
	_living_layer.apply_settings(get_living_settings())


func _teardown_living() -> void:
	if _living_layer:
		_living_layer.teardown()
		_living_layer.queue_free()
		_living_layer = null


func _start_living_analysis() -> void:
	var src := _path if _kind == MediaFiles.KIND_IMAGE else _get_media().get_poster_path(_path)
	_living_state = &"pending"
	var cache_dir := MediaFiles.normalize_path(living_cache_dir)
	var grid := _grid_cells()
	_get_media().run_async(LivingMapAnalyzer.prepare.bind(src, cache_dir, _map_size, grid,
		not LivingMapLayer.has_noise()), _on_living_prepared.bind(_token, grid))


func _on_living_prepared(result: Variant, token: int, grid: Vector2) -> void:
	if token != _token:
		return
	var r: Dictionary = result if result is Dictionary else {}
	if r.get("noise") is Image:
		LivingMapLayer.set_noise_image(r.noise)
	_living_state = &"done"
	if not r.get("ok", false):
		push_warning("Living map: analysis of '%s' failed: %s" % [_path.get_file(), r.get("error", "")])
	_living_mask = r.get("mask") as Image
	_living_derived = r.get("derived", LivingMapAnalyzer.empty_derived())
	_living_coverage = r.get("coverage", {})
	_living_auto = LivingMapSettings.auto_from_analysis(_living_coverage, _living_derived.get("hotspots", []), _is_video)
	if _living_layer:
		_living_layer.set_analysis(_living_derived, _living_mask)
	_update_living()
	if grid != _grid_cells() and _living_mask != null:   # set_grid_info() arrived while analyzing
		var now_grid := _grid_cells()
		_get_media().run_async(LivingMapAnalyzer.derive.bind(_living_mask, _map_size, now_grid),
			_on_living_rederived.bind(_token, now_grid))
	living_analyzed.emit(_living_coverage.duplicate(), _living_auto.duplicate())


func _on_living_rederived(result: Variant, token: int, grid: Vector2) -> void:
	if token != _token or grid != _grid_cells() or not result is Dictionary:
		return
	_living_derived = result
	if _living_layer:
		_living_layer.set_analysis(_living_derived, _living_mask)
