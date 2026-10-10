class_name LivingPreview
extends SubViewportContainer
## Live preview for the settings panel: a downscaled map with the real LivingMapLayer in a SubViewport. The analysis
## is the same cached one the tabletop uses (keyed by the real file), so opening the tabletop afterwards costs nothing.

signal analyzed(coverage: Dictionary, auto_settings: Dictionary)
signal preview_failed(error: String)

const MAX_PREVIEW_SIDE := 960

var cache_dir := LivingMapAnalyzer.DEFAULT_CACHE_DIR

var _vp: SubViewport
var _root: Node2D
var _sprite: Sprite2D
var _layer: LivingMapLayer
var _size := Vector2.ZERO
var _native := Vector2i.ZERO
var _grid := Vector2(20.0, 20.0)
var _settings := {}
var _coverage := {}
var _auto := {}
var _token := 0
var _is_video := false


func _init() -> void:
	stretch = true
	custom_minimum_size = Vector2(480, 270)
	_vp = SubViewport.new()
	_vp.name = "PreviewViewport"
	_vp.transparent_bg = true
	_vp.disable_3d = true
	_vp.handle_input_locally = false
	_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	add_child(_vp)
	_root = Node2D.new()
	_root.name = "PreviewRoot"
	_vp.add_child(_root)
	_sprite = Sprite2D.new()
	_sprite.centered = false
	_root.add_child(_sprite)
	_vp.size_changed.connect(_fit)


## Video maps preview their poster; [param cols] sets the V1 square grid the effects scale with.
func set_source(map_path: String, cols: int, is_video: bool, poster_path: String = "") -> void:
	_token += 1
	_clear()
	_is_video = is_video
	var src := MediaFiles.normalize_path(poster_path if is_video else map_path)
	if src == "" or not FileAccess.file_exists(src):
		preview_failed.emit.call_deferred("No preview image is available for this map yet.")
		return
	MediaService.get_instance().run_async(_load.bind(src, MediaFiles.normalize_path(cache_dir), maxi(cols, 1),
		not LivingMapLayer.has_noise()), _on_loaded.bind(_token), true)


## "enabled" is ignored: the preview always animates.
func apply_settings(s: Dictionary) -> void:
	_settings = s.duplicate()
	if _layer:
		_layer.apply_settings(_settings)


func get_coverage() -> Dictionary:
	return _coverage.duplicate()


func get_auto_settings() -> Dictionary:
	return _auto.duplicate()


func is_loaded() -> bool:
	return _sprite.texture != null


## Of the source image (the poster for video maps); ZERO until loaded.
func get_native_size() -> Vector2i:
	return _native


func get_layer() -> LivingMapLayer:
	return _layer


## Frees texture, particles and lights until the next set_source(), e.g. while the dialog is hidden.
func release() -> void:
	_token += 1
	_clear()


## Worker: the preview image plus the analysis, in preview pixels.
static func _load(src: String, cache: String, cols: int, want_noise: bool) -> Dictionary:
	var r := MediaFiles.load_image_file(src)
	if not r.ok:
		return {"ok": false, "error": r.error}
	var img: Image = r.image
	var native: Vector2i = img.get_size()
	while maxi(img.get_width(), img.get_height()) > MAX_PREVIEW_SIDE * 2:
		img.shrink_x2()
	var k := minf(1.0, float(MAX_PREVIEW_SIDE) / maxi(img.get_width(), img.get_height()))
	if k < 1.0:
		img.resize(maxi(1, roundi(img.get_width() * k)), maxi(1, roundi(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	img.generate_mipmaps()
	var img_size := Vector2(img.get_size())
	var grid := Vector2(cols, img_size.y / (img_size.x / cols))
	var an := LivingMapAnalyzer.prepare(src, cache, img_size, grid, want_noise)
	return {"ok": true, "image": img, "size": img_size, "native": native, "grid": grid, "analysis": an}


func _on_loaded(result: Variant, token: int) -> void:
	if token != _token:
		return
	var r: Dictionary = result if result is Dictionary else {}
	if not r.get("ok", false):
		preview_failed.emit(String(r.get("error", "the preview could not be loaded")))
		return
	var an: Dictionary = r.analysis
	if an.get("noise") is Image:
		LivingMapLayer.set_noise_image(an.noise)
	_size = r.size
	_native = r.native
	_grid = r.grid
	_sprite.texture = ImageTexture.create_from_image(r.image)
	_coverage = an.get("coverage", {})
	var derived: Dictionary = an.get("derived", LivingMapAnalyzer.empty_derived())
	_auto = LivingMapSettings.auto_from_analysis(_coverage, derived.get("hotspots", []), _is_video)
	_layer = LivingMapLayer.new()
	_layer.name = "LivingMap"
	_layer.setup(_sprite, _size, _grid)
	_root.add_child(_layer)
	_layer.set_analysis(derived, an.get("mask") as Image)
	_layer.apply_settings(_settings)
	_fit()
	analyzed.emit(_coverage.duplicate(), _auto.duplicate())


func _clear() -> void:
	if _layer:
		_layer.teardown()
		_layer.queue_free()
		_layer = null
	_sprite.texture = null
	_sprite.material = null
	_native = Vector2i.ZERO
	_coverage = {}
	_auto = {}


func _fit() -> void:
	if _size.x <= 0.0 or _vp.size.x <= 0:
		return
	var vs := Vector2(_vp.size)
	var s := minf(vs.x / _size.x, vs.y / _size.y)
	_root.scale = Vector2(s, s)
	_root.position = ((vs - _size * s) * 0.5).round()
