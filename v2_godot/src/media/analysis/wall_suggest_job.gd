class_name WallSuggestJob
extends RefCounted

## WallSuggester on a map file for the table's calibrated grid, safe on a worker thread: the file is decoded
## (never a texture) and the grid is scaled to the decoded size (an animated map's poster is smaller than the
## video). The decoded Image comes back for cheap re-runs (the "fill void" option needs one).

## [param map_px] is the table's native map size the geometry refers to. Returns WallSuggester.suggest()'s
## result plus {ok, image, cols, rows}, or {ok: false, error}.
static func run(image_path: String, cell_px: float, origin: Vector2, cols: int, rows: int, map_px: Vector2,
		params: Dictionary, image: Image = null) -> Dictionary:
	var img := image
	if img == null:
		var r := MediaFiles.load_image_file(image_path)
		if not r["ok"]:
			return {"ok": false, "error": str(r["error"])}
		img = r["image"]
	var k := float(img.get_width()) / map_px.x if map_px.x > 0.0 else 1.0
	var res := WallSuggester.suggest(img, cell_px * k, origin * k, cols, rows, params)
	res["ok"] = true
	res["image"] = img
	res["cols"] = cols
	res["rows"] = rows
	return res


## The sensitivity slider (0 = void boundaries only … 1 = every faint stroke) as WallSuggester's threshold.
static func threshold_for(sensitivity: float) -> float:
	return clampf(1.0 - 0.8 * clampf(sensitivity, 0.0, 1.0), 0.2, 1.0)


static func sensitivity_for(threshold: float) -> float:
	return clampf((1.0 - threshold) / 0.8, 0.0, 1.0)
