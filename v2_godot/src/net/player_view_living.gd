class_name PlayerViewLiving
extends RefCounted

## Living map for browsers (the "living map in browsers" setting): the map's analysis mask and the
## shared noise as PNG bytes for /living/mask.png and /living/noise.png, plus the effective
## settings sent in the state's "living" entry (with the analysed water flow, as on the table). The
## analysis runs on a worker through Media.

signal changed()

## Wind speed in cells/s at wind = 1.0 (LivingMapLayer.BASE_WIND_CELLS).
const BASE_WIND_CELLS := 0.47
const SENT_KEYS: PackedStringArray = ["intensity", "water", "fire", "foliage", "glow", "clouds", "fog"]

## Analysis cache folder (the same one MapLayer uses, so a map is analyzed once).
var cache_dir := LivingMapAnalyzer.DEFAULT_CACHE_DIR
var enabled := false
var key := ""
var mask_png := PackedByteArray()
var noise_png := PackedByteArray()
var settings := {}
var epoch := 0.0
var error := ""
## The map's water flow in cells/s (LivingMapAnalyzer.derive), sent as settings.water_flow.
var water_flow := LivingMapAnalyzer.DEFAULT_FLOW

var _base := {}
var _pending := ""
var _media: Node = null


## Analyzes [param map_path] (a still image) unless cached; [param overrides] are the map's saved
## living settings, [param default_on] the global living_map_default. Nothing is served until the
## worker finishes (changed is emitted then).
func request(map_path: String, map_px: Vector2, grid: Vector2i, overrides: Dictionary, default_on: bool) -> void:
	var on := bool(overrides.get("enabled", default_on))
	if map_path == "" or not on or map_px.x <= 0.0:
		reset()
		return
	var k := LivingMapAnalyzer.cache_key(map_path)
	if k == key and enabled:
		_apply_settings(overrides)   # only the DM's values changed
		changed.emit()
		return
	if k == _pending:
		return
	_pending = k
	var media := _get_media()
	if media == null:
		reset()
		return
	media.run_async(LivingMapAnalyzer.prepare.bind(map_path, MediaFiles.normalize_path(cache_dir), map_px, Vector2(grid), true),
		_on_prepared.bind(k, overrides))


func reset() -> void:
	var was := enabled
	enabled = false
	key = ""
	mask_png = PackedByteArray()
	settings = {}
	_pending = ""
	if was:
		changed.emit()


## The state's "living" entry ({} while off).
func state_entry() -> Dictionary:
	if not enabled:
		return {}
	return {"enabled": true, "mask_url": "/living/mask.png?" + key.left(12), "noise_url": "/living/noise.png",
		"settings": settings}


func _on_prepared(res: Dictionary, k: String, overrides: Dictionary) -> void:
	if k != _pending:
		return   # a newer map replaced this request
	_pending = ""
	if not res.get("ok", false) or res.get("mask") == null:
		error = str(res.get("error", "analysis failed"))
		reset()
		return
	var mask: Image = res["mask"]
	mask_png = mask.save_png_to_buffer()
	if noise_png.is_empty() and res.get("noise") != null:
		var noise: Image = res["noise"]
		var plain: Image = noise.duplicate()
		plain.clear_mipmaps()
		noise_png = plain.save_png_to_buffer()
	var derived: Dictionary = res.get("derived", {})
	var flow: Variant = derived.get("water_flow")
	water_flow = flow if flow is Vector2 else LivingMapAnalyzer.DEFAULT_FLOW
	var auto := LivingMapSettings.auto_from_analysis(res.get("coverage", {}), derived.get("hotspots", []), false)
	_base = LivingMapSettings.defaults()
	_base.merge(auto, true)
	if epoch == 0.0:
		epoch = Time.get_unix_time_from_system()
	_apply_settings(overrides)
	key = k
	enabled = true
	error = ""
	changed.emit()


func _apply_settings(overrides: Dictionary) -> void:
	var eff := _base.duplicate()
	eff.merge(LivingMapSettings.sanitize(overrides, false), true)
	var out := {}
	for k in SENT_KEYS:
		out[k] = float(eff.get(k, 0.0))
	var dir := Vector2.from_angle(deg_to_rad(float(eff.get("wind_dir", 20.0)))) * BASE_WIND_CELLS * float(eff.get("wind", 1.0))
	out["wind"] = [snappedf(dir.x, 0.001), snappedf(dir.y, 0.001)]
	out["water_flow"] = [snappedf(water_flow.x, 0.001), snappedf(water_flow.y, 0.001)]
	out["epoch"] = epoch
	settings = out


func _get_media() -> Node:
	if _media == null:
		var loop := Engine.get_main_loop()
		if loop is SceneTree:
			_media = (loop as SceneTree).root.get_node_or_null("Media")
	return _media
