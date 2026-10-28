class_name MapCalibration
extends RefCounted

## One map's grid calibration as a Dictionary: cell_px, origin (Vector2: pixel corner of cell (0, 0)), cols,
## rows, source, confidence, notes, image_px (the pixel size the values refer to), saved, flagged.
## Precedence: the DM's saved calibration (adventure maps[file].scan_data.v2_grid; V1 passes scan_data
## through and reads only w/h) > GridDetector on the image, cached in user://grid_cache > the V1 grid.

const KEY := "v2_grid"
const CACHE_DIR := "user://grid_cache"
const CACHE_VERSION := 2
## Same 8 % rule as the detector: a WxH fits an image when both axes give the same cell size.
const FIT_TOL := 0.08
## What source values mean: dm = entered by the DM, detected = printed grid, filename / filename_rotated /
## override / aspect = V1's rules, provisional = V1's grid while the detector runs.
const SOURCES: PackedStringArray = ["dm", "detected", "filename", "filename_rotated", "override", "aspect", "provisional"]
## Cell sizes a DM may dial in (pixels).
const MIN_CELL_PX := 4.0
const MAX_CELL_PX := 4096.0


## The calibration saved in the adventure entry, scaled when the image was swapped for another resolution.
## {} when absent, invalid or stale (its cols/rows differ from the entry's w/h: another program edited them).
static func from_saved(entry: Dictionary, map_px: Vector2) -> Dictionary:
	var scan: Variant = entry.get("scan_data")
	if typeof(scan) != TYPE_DICTIONARY:
		return {}
	var g: Variant = (scan as Dictionary).get(KEY)
	if typeof(g) != TYPE_DICTIONARY:
		return {}
	var d: Dictionary = g
	var cell := Coerce.to_float(d.get("cell_px"), 0.0)
	var cols := Coerce.to_int(d.get("cols"), 0)
	var rows := Coerce.to_int(d.get("rows"), 0)
	var origin := _to_vec(d.get("origin"))
	if cell <= 0.0 or not is_finite(cell) or cols < 1 or rows < 1 or not origin.is_finite():
		return {}
	if Coerce.to_int(entry.get("w"), cols) != cols or Coerce.to_int(entry.get("h"), rows) != rows:
		return {}
	var img := _to_vec(d.get("image_px"))
	var k := 1.0
	if img.x > 0.0 and map_px.x > 0.0 and not is_equal_approx(img.x, map_px.x):
		k = map_px.x / img.x
	var source := str(d.get("source", "dm"))
	return _make(cell * k, origin * k, cols, rows, source if source in SOURCES else "dm",
		Coerce.to_float(d.get("confidence"), 1.0), "", map_px if map_px.x > 0.0 else img, true)


## V1's grid: cell = width / cols from the image corner.
static func from_dims(cols: int, rows: int, map_px: Vector2, source: String = "aspect", confidence: float = 0.1) -> Dictionary:
	var c := maxi(1, cols)
	var cell := map_px.x / c if map_px.x > 0.0 else GridGeometry.PLACEHOLDER_CELL_PX
	return _make(cell, Vector2.ZERO, c, maxi(1, rows), source, confidence, "", map_px, false)


## What V1 shows for this map while nothing better is known; the source names V1's rule and "flagged"
## says when the saved WxH is ignored.
static func provisional(file_name: String, entry: Dictionary, dims: Vector2i, map_px: Vector2) -> Dictionary:
	var fd := GridGeometry.filename_dims(file_name)
	var w := Coerce.to_int(entry.get("w"), 0)
	var h := Coerce.to_int(entry.get("h"), 0)
	var source := "aspect"
	if w >= 1 and Vector2i(w, h) != fd and not (w == GridGeometry.DEFAULT_COLS and fd == Vector2i.ZERO):
		source = "override"
	elif fd != Vector2i.ZERO:
		source = "filename"
	var rows := GridGeometry.rows_for(dims.x, map_px) if map_px.x > 0.0 else dims.y
	var cal := from_dims(dims.x, rows, map_px, source, 0.1)
	cal["flagged"] = override_warning(entry, file_name, map_px)
	return cal


## From GridDetector.detect() on an image of det.image_px, scaled to the map's [param native_px] (a video's
## poster is smaller than the video).
static func from_detection(det: Dictionary, native_px: Vector2) -> Dictionary:
	if det.is_empty() or Coerce.to_float(det.get("cell_px"), 0.0) <= 0.0:
		return {}
	var img := _to_vec(det.get("image_px"))
	var k := native_px.x / img.x if img.x > 0.0 and native_px.x > 0.0 else 1.0
	var source := str(det.get("source", "aspect"))
	var cal := _make(Coerce.to_float(det.get("cell_px"), 1.0) * k, _to_vec(det.get("origin_px")) * k,
		Coerce.to_int(det.get("cols"), 1), Coerce.to_int(det.get("rows"), 1), source if source in SOURCES else "aspect",
		Coerce.to_float(det.get("confidence"), 0.0), str(det.get("notes", "")), native_px if native_px.x > 0.0 else img, false)
	var cands: Array = []
	for c: Variant in det.get("candidates", []):
		if c is Dictionary:
			cands.append({"cell_px": Coerce.to_float(c.get("cell_px"), 0.0) * k, "confidence": Coerce.to_float(c.get("confidence"), 0.0)})
	cal["candidates"] = cands
	return cal


## A calibration the DM entered (cell_px, origin, cols, rows; the rest defaults): {} when invalid.
static func from_fields(fields: Dictionary, map_px: Vector2) -> Dictionary:
	var cell := Coerce.to_float(fields.get("cell_px"), 0.0)
	var cols := Coerce.to_int(fields.get("cols"), 0)
	var rows := Coerce.to_int(fields.get("rows"), 0)
	var origin := _to_vec(fields.get("origin"))
	if cell <= 0.0 or not is_finite(cell) or cols < 1 or rows < 1 or not origin.is_finite():
		return {}
	var source := str(fields.get("source", "dm"))
	return _make(cell, origin, cols, rows, source if source in SOURCES else "dm",
		Coerce.to_float(fields.get("confidence"), 1.0), str(fields.get("notes", "")), map_px, bool(fields.get("saved", false)))


## A lattice of [param cell] px whose cell (0, 0) has its corner at [param origin] (wrapped to the corner
## nearest the image's): cols/rows are the cells up to the far edge (a sliver under half a cell is dropped).
static func lattice(cell: float, origin: Vector2, map_px: Vector2, source: String = "dm", confidence: float = 1.0,
		notes: String = "") -> Dictionary:
	if not is_finite(cell) or cell < MIN_CELL_PX or map_px.x <= 0.0 or map_px.y <= 0.0 or not origin.is_finite():
		return {}
	var o := wrap_origin(origin, cell)
	var n := fit_counts(cell, o, map_px)
	return _make(cell, o, n.x, n.y, source if source in SOURCES else "dm", confidence, notes, map_px, false)


## The detector's rule: cells from the origin to the far edge, a trailing sliver under half a cell dropped.
static func fit_counts(cell: float, origin: Vector2, map_px: Vector2) -> Vector2i:
	return Vector2i(maxi(1, ceili((map_px.x - origin.x) / cell - 0.5)), maxi(1, ceili((map_px.y - origin.y) / cell - 0.5)))


## The origin moved by whole cells into [-cell/2, cell/2): the same lattice, numbered from the image corner.
static func wrap_origin(origin: Vector2, cell: float) -> Vector2:
	var o := Vector2(fposmod(origin.x, cell), fposmod(origin.y, cell))
	if o.x >= cell * 0.5:
		o.x -= cell
	if o.y >= cell * 0.5:
		o.y -= cell
	return o


## The DM's nudge: cell size and origin moved by the deltas (the lines through the origin stay put).
static func nudged(cal: Dictionary, d_cell: float, d_origin: Vector2) -> Dictionary:
	if cal.is_empty():
		return {}
	var px: Vector2 = cal.get("image_px", Vector2.ZERO)
	var cell := clampf(float(cal["cell_px"]) + d_cell, MIN_CELL_PX, MAX_CELL_PX)
	return lattice(cell, Vector2(cal["origin"]) + d_origin, px)


## The lattice with cells of [param cell] px (a detector candidate, half or double cells): the origin keeps its phase.
static func with_cell(cal: Dictionary, cell: float, source: String = "dm", confidence: float = 1.0) -> Dictionary:
	if cal.is_empty():
		return {}
	return lattice(cell, cal["origin"], cal.get("image_px", Vector2.ZERO), source, confidence)


## Cols and rows exchanged, as V1's grid (cell = width / cols from the corner).
static func swapped(cal: Dictionary) -> Dictionary:
	if cal.is_empty():
		return {}
	return from_dims(int(cal["rows"]), int(cal["cols"]), cal.get("image_px", Vector2.ZERO), "dm", 1.0)


## A rectangle the DM dragged over [param n].x × [param n].y cells (map pixels): the cell size is the mean over
## both axes, the origin the rectangle's corner.
static func from_rect(rect: Rect2, n: Vector2i, map_px: Vector2) -> Dictionary:
	var r := rect.abs()
	if n.x < 1 or n.y < 1 or r.size.x < 2.0 or r.size.y < 2.0:
		return {}
	var cell := (r.size.x + r.size.y) / float(n.x + n.y)
	return lattice(cell, r.position, map_px, "dm", 1.0, "measured over %d × %d cells" % [n.x, n.y])


## "" or why the rectangle is a poor measurement (the two axes disagree by more than 8 %).
static func rect_warning(rect: Rect2, n: Vector2i) -> String:
	var r := rect.abs()
	if n.x < 1 or n.y < 1 or r.size.x < 2.0 or r.size.y < 2.0:
		return ""
	var cw := r.size.x / n.x
	var ch := r.size.y / n.y
	if absf(cw - ch) > FIT_TOL * maxf(cw, ch):
		return "The rectangle is %.1f px per cell wide but %.1f px per cell high: check the cell counts." % [cw, ch]
	return ""


## Removes the saved calibration of a map (scan_data.v2_grid) and sets w/h back to the file name (or V1's 20 columns).
static func clear_saved(adventure_dir: String, file: String, map_px: Vector2) -> Error:
	var entry := ConfigManager.get_map_entry(adventure_dir, file)
	if entry.is_empty():
		return OK
	var scan: Dictionary = (entry["scan_data"] as Dictionary).duplicate(true) if typeof(entry.get("scan_data")) == TYPE_DICTIONARY else {}
	scan.erase(KEY)
	var dims := GridGeometry.filename_dims(file)
	if dims == Vector2i.ZERO:
		dims = Vector2i(GridGeometry.DEFAULT_COLS, GridGeometry.rows_for(GridGeometry.DEFAULT_COLS, map_px))
	return ConfigManager.set_map_entry(adventure_dir, file, {"w": dims.x, "h": dims.y, "scan_data": scan}, {"scale": 1.0})


static func to_geometry(cal: Dictionary, map_px: Vector2) -> GridGeometry:
	if cal.is_empty():
		return GridGeometry.new(GridGeometry.DEFAULT_COLS, map_px)
	return GridGeometry.calibrated(float(cal["cell_px"]), cal["origin"], int(cal["cols"]), int(cal["rows"]), map_px)


## The scan_data.v2_grid value (JSON types only).
static func to_saved(cal: Dictionary) -> Dictionary:
	var o: Vector2 = cal["origin"]
	var img: Vector2 = cal.get("image_px", Vector2.ZERO)
	return {
		"cell_px": _round(float(cal["cell_px"]), 1000.0),
		"origin": [_round(o.x, 100.0), _round(o.y, 100.0)],
		"cols": int(cal["cols"]),
		"rows": int(cal["rows"]),
		"source": str(cal.get("source", "dm")),
		"confidence": _round(float(cal.get("confidence", 1.0)), 1000.0),
		"image_px": [int(img.x), int(img.y)],
	}


## Writes the calibration as maps[file].scan_data.v2_grid and keeps w/h = cols/rows for V1.
static func save(adventure_dir: String, file: String, cal: Dictionary) -> Error:
	if cal.is_empty():
		return ERR_INVALID_PARAMETER
	var entry := ConfigManager.get_map_entry(adventure_dir, file)
	var scan: Dictionary = (entry["scan_data"] as Dictionary).duplicate(true) if typeof(entry.get("scan_data")) == TYPE_DICTIONARY else {}
	scan[KEY] = to_saved(cal)
	return ConfigManager.set_map_entry(adventure_dir, file, {"w": int(cal["cols"]), "h": int(cal["rows"]), "scan_data": scan}, {"scale": 1.0})


## The detector's hint: file-name dims are parsed by the detector, the entry's w/h are the DM's override.
static func hint_for(file_name: String, entry: Dictionary) -> Dictionary:
	var h := {"file_name": file_name}
	var w := Coerce.to_int(entry.get("w"), 0)
	var r := Coerce.to_int(entry.get("h"), 0)
	if w >= 1 and r >= 1:
		h["override_cols"] = w
		h["override_rows"] = r
	return h


## "" or why the saved WxH is ignored: it is the DM's own value (not V1's 20-column default, not what V1
## copied from the file name) and does not fit the image.
static func override_warning(entry: Dictionary, file_name: String, map_px: Vector2) -> String:
	var w := Coerce.to_int(entry.get("w"), 0)
	var h := Coerce.to_int(entry.get("h"), 0)
	if w < 1 or h < 1 or map_px.x <= 0.0 or map_px.y <= 0.0:
		return ""
	var fd := GridGeometry.filename_dims(file_name)
	if Vector2i(w, h) == fd or (w == GridGeometry.DEFAULT_COLS and fd == Vector2i.ZERO):
		return ""
	if fits(map_px, w, h):
		return ""
	return "The saved %d×%d grid does not fit this %d×%d image (cells would be %.1f × %.1f px), so it is ignored." % [
		w, h, int(map_px.x), int(map_px.y), map_px.x / w, map_px.y / h]


static func fits(map_px: Vector2, cols: int, rows: int) -> bool:
	var cw := map_px.x / maxi(1, cols)
	var ch := map_px.y / maxi(1, rows)
	return absf(cw - ch) <= FIT_TOL * maxf(cw, ch)


## The image to analyse for [param map_path]: the map itself, or an animated map's poster ("" when none).
static func analysis_image(map_path: String) -> String:
	if map_path == "" or not FileAccess.file_exists(map_path):
		return ""
	if MediaFiles.sniff(map_path)["kind"] == MediaFiles.KIND_IMAGE:
		return map_path
	var poster := MediaFiles.find_poster_sidecar(map_path)
	if poster == "":
		var media := MediaService.get_instance()
		if media != null:
			poster = media.get_poster_path(map_path)
	return poster


static func cache_dir() -> String:
	return ProjectSettings.globalize_path(CACHE_DIR)


## Key of a detection result: the image's content and size plus the hint dims (they steer the result).
static func cache_key(image_path: String, native_px: Vector2, hint: Dictionary) -> String:
	var md5 := FileAccess.get_md5(image_path)
	if md5 == "":
		return ""
	var fd := GridDetector.parse_dims(str(hint.get("file_name", "")))
	return "%s_%dx%d_f%dx%d_o%dx%d_v%d" % [md5, int(native_px.x), int(native_px.y), fd.x, fd.y,
		int(hint.get("override_cols", 0)), int(hint.get("override_rows", 0)), CACHE_VERSION]


## The cached detection for this image (a few ms: file hash + one small JSON); {} on a miss.
static func cached(image_path: String, native_px: Vector2, hint: Dictionary, dir: String = "") -> Dictionary:
	if image_path == "":
		return {}
	var key := cache_key(image_path, native_px, hint)
	if key == "":
		return {}
	var det := _read_cache(_cache_file(dir, key))
	if det.is_empty():
		return {}
	var cal := from_detection(det, native_px)
	cal["cached"] = true
	return cal


## Worker-thread job (no Nodes touched): cache lookup, else decode + GridDetector.detect + cache write.
## Returns the calibration, or {"error": text} when the image cannot be read.
static func detect_job(image_path: String, native_px: Vector2, hint: Dictionary, dir: String) -> Dictionary:
	var key := cache_key(image_path, native_px, hint)
	if key == "":
		return {"error": "cannot read '%s'" % image_path.get_file()}
	var det := _read_cache(_cache_file(dir, key))
	var hit := not det.is_empty()
	if not hit:
		var r := MediaFiles.load_image_file(image_path)
		if not r["ok"]:
			return {"error": str(r["error"])}
		det = GridDetector.detect(r["image"], hint)
		_write_cache(_cache_file(dir, key), det)
	var cal := from_detection(det, native_px)
	if cal.is_empty():
		return {"error": "no grid result for '%s'" % image_path.get_file()}
	cal["cached"] = hit
	cal["ms"] = Coerce.to_float(det.get("ms"), 0.0)
	return cal


## One line for the launcher and the HUD tooltip.
static func describe(cal: Dictionary) -> String:
	if cal.is_empty():
		return ""
	var parts := PackedStringArray([source_label(cal)])
	parts.append("%.1f px cells" % float(cal["cell_px"]))
	parts.append("%d × %d" % [int(cal["cols"]), int(cal["rows"])])
	var o: Vector2 = cal["origin"]
	if not o.is_zero_approx():
		parts.append("origin (%.1f, %.1f)" % [o.x, o.y])
	var source := str(cal.get("source", ""))
	if source == "detected":
		parts.append("confidence %d%%" % roundi(float(cal.get("confidence", 0.0)) * 100.0))
	var text := " · ".join(parts)
	var notes := str(cal.get("notes", ""))
	if notes != "" and source in ["filename", "filename_rotated", "override", "aspect"]:
		text += "\n" + notes # the detector's reasons (e.g. "preview crop, cell from the short side")
	var flagged := str(cal.get("flagged", ""))
	return text if flagged == "" else text + "\n⚠ " + flagged


static func source_label(cal: Dictionary) -> String:
	if cal.get("pending", false):
		return "Analysing the grid…"
	var saved := bool(cal.get("saved", false))
	match str(cal.get("source", "")):
		"dm":
			return "Grid set by the DM" + (" (saved)" if saved else "")
		"detected":
			return "Detected printed grid" + (" (saved)" if saved else "")
		"filename":
			return "Grid from the file name" + (" (saved)" if saved else "")
		"filename_rotated":
			return "Grid from the file name, rotated to the image" + (" (saved)" if saved else "")
		"override":
			return "Grid from the saved size" + (" (saved)" if saved else "")
		"provisional":
			return "Grid from the saved size or file name"
	return "20-column grid (no size known)" + (" (saved)" if saved else "")


## Where the grid comes from, in the DM's words: "detected", "from file name", "from file name (rotated)",
## "crop" (the name does not fit the preview: cell from the short side), "default", "saved size", "your calibration".
static func kind_label(cal: Dictionary) -> String:
	if cal.is_empty():
		return ""
	if cal.get("pending", false):
		return "analysing…"
	var crop := str(cal.get("notes", "")).contains("preview crop")
	match str(cal.get("source", "")):
		"dm":
			return "your calibration"
		"detected":
			return "detected"
		"filename":
			return "crop" if crop else "from file name"
		"filename_rotated":
			return "crop" if crop else "from file name (rotated)"
		"override":
			return "saved size"
		"provisional":
			return "saved size / file name"
	return "default"


## A few characters for the HUD title.
static func short_label(cal: Dictionary) -> String:
	if cal.is_empty():
		return ""
	if cal.get("pending", false):
		return "…"
	if str(cal.get("flagged", "")) != "":
		return "⚠ saved size ignored"
	match str(cal.get("source", "")):
		"dm":
			return "DM"
		"detected":
			return "auto %d%%" % roundi(float(cal.get("confidence", 0.0)) * 100.0)
		"filename":
			return "file name"
		"filename_rotated":
			return "file name ↻"
		"override":
			return "saved size"
		"provisional":
			return "V1"
	return "20 cols"


static func _make(cell: float, origin: Vector2, cols: int, rows: int, source: String, confidence: float,
		notes: String, image_px: Vector2, saved: bool) -> Dictionary:
	return {"cell_px": cell, "origin": origin, "cols": maxi(1, cols), "rows": maxi(1, rows), "source": source,
		"confidence": clampf(confidence, 0.0, 1.0), "notes": notes, "image_px": image_px, "saved": saved, "flagged": ""}


static func _cache_file(dir: String, key: String) -> String:
	return (dir if dir != "" else cache_dir()).path_join(key + ".json")


static func _read_cache(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(v) != TYPE_DICTIONARY or int((v as Dictionary).get("version", 0)) != CACHE_VERSION:
		return {}
	return v


static func _write_cache(path: String, det: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var d := det.duplicate()
	for k in ["origin_px", "offset_px", "image_px"]:
		if d.has(k):
			var v: Vector2 = Vector2(d[k])
			d[k] = [v.x, v.y]
	d["version"] = CACHE_VERSION
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(d, "", true, true)) # full precision: a cache hit equals the live result
		f.close()


static func _to_vec(v: Variant) -> Vector2:
	match typeof(v):
		TYPE_VECTOR2:
			return v
		TYPE_VECTOR2I:
			return Vector2(v)
		TYPE_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY:
			if v.size() == 2:
				return Vector2(Coerce.to_float(v[0], 0.0), Coerce.to_float(v[1], 0.0))
	return Vector2.ZERO


## Rounded through a division so the JSON text stays short (34.686, not 34.686000000000007).
static func _round(x: float, k: float) -> float:
	return roundf(x * k) / k
