extends "res://tests/lib/assertions.gd"

## Grid calibration: MapCalibration's formats and precedence (saved > detected > file name / rotated / crop >
## aspect; a saved WxH that does not fit is flagged), the v2_grid round trip inside scan_data with the V1 keys
## intact, the detection cache, and the Session flow (V1 grid now, the detector's grid when it finishes, save,
## saved wins, auto-detection off). Sandbox copies only; library maps are read from the asset tree (skipped
## when missing).
## Run: godot --headless --path . -s res://tests/test_calibration.gd

const HERB := "map_library/Forest/Witchs Herbgarden - 32x22.jpg"
const OUTPOST := "map_library/Cave/Underground Outpost - 22x16.jpg"
const ANTS := "map_library/Cave/Ant Colony - 16x22.jpg"
const DEPTHS := "map_library/Cave/Living Depths Pt.1 - 61x36.jpg"
const PX := Vector2(795, 555)

var S: Node
var base := ""
var cache := ""
var grid_png := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	base = sandbox_abs("calibration")
	cache = base.path_join("grid_cache")
	grid_png = base.path_join("synthetic/Synthetic Grid - 20x15.png")
	_grid_image(800, 600, 40.0, Vector2(12, 8)).save_png(_ensure_dir(grid_png))
	_test_formats()
	_test_adjustments()
	_test_detection()
	_test_library()
	_test_persistence()
	await _test_session()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _ensure_dir(path: String) -> String:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	return path


## A printed grid: dark 1 px lines every [param cell] px from [param origin] on a parchment fill.
static func _grid_image(w: int, h: int, cell: float, origin: Vector2) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color(0.78, 0.72, 0.60))
	var dark := Color(0.15, 0.12, 0.10)
	var x := origin.x
	while x < w:
		if x >= 0.0:
			for y in h:
				img.set_pixel(roundi(x), y, dark)
		x += cell
	var y := origin.y
	while y < h:
		if y >= 0.0:
			for xx in w:
				img.set_pixel(xx, roundi(y), dark)
		y += cell
	return img


static func _flat_image(w: int, h: int) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color(0.42, 0.51, 0.33))
	return img


func _test_formats() -> void:
	section("calibration formats")
	var v1 := MapCalibration.from_dims(20, 14, PX)
	check(v1["cell_px"] == 39.75 and v1["origin"] == Vector2.ZERO and v1["cols"] == 20 and v1["rows"] == 14 and v1["source"] == "aspect"
		and v1["saved"] == false and v1["image_px"] == PX, "from_dims: V1's width / cols grid")
	var det := MapCalibration.from_fields({"cell_px": 34.686, "origin": Vector2(15.1, 0.2), "cols": 22, "rows": 16, "source": "detected", "confidence": 0.97}, PX)
	check_eq(MapCalibration.to_saved(det), {"cell_px": 34.686, "origin": [15.1, 0.2], "cols": 22, "rows": 16, "source": "detected", "confidence": 0.97, "image_px": [795, 555]},
		"to_saved: JSON types, short floats")
	check(MapCalibration.from_fields({"cell_px": 0.0, "cols": 22, "rows": 16}, PX).is_empty()
		and MapCalibration.from_fields({"cell_px": 30.0, "cols": 0, "rows": 16}, PX).is_empty()
		and MapCalibration.from_fields({"cell_px": 30.0, "origin": [1, 2], "cols": 3, "rows": 4}, PX)["origin"] == Vector2(1, 2),
		"from_fields validates and accepts array origins")
	var entry := {"w": 22, "h": 16, "scale": 1.0, "scan_data": {"v2_grid": MapCalibration.to_saved(det)}}
	var back := MapCalibration.from_saved(entry, PX)
	check(not back.is_empty() and back["saved"] == true and is_equal_approx(float(back["cell_px"]), 34.686) and (back["origin"] as Vector2).is_equal_approx(Vector2(15.1, 0.2))
		and back["cols"] == 22 and back["rows"] == 16 and back["source"] == "detected" and is_equal_approx(float(back["confidence"]), 0.97),
		"from_saved reads scan_data.v2_grid")
	var stale := entry.duplicate(true)
	stale["w"] = 23
	check(MapCalibration.from_saved(stale, PX).is_empty(), "a v2_grid whose cols differ from w is stale (another program edited w/h) and ignored")
	check(MapCalibration.from_saved({"w": 22, "h": 16, "scan_data": {}}, PX).is_empty() and MapCalibration.from_saved({}, PX).is_empty()
		and MapCalibration.from_saved({"w": 22, "h": 16, "scan_data": {"v2_grid": {"cell_px": "x"}}}, PX).is_empty(), "no / invalid v2_grid -> {}")
	var doubled := MapCalibration.from_saved(entry, PX * 2.0)
	check(is_equal_approx(float(doubled["cell_px"]), 69.372) and (doubled["origin"] as Vector2).is_equal_approx(Vector2(30.2, 0.4)) and doubled["image_px"] == PX * 2.0,
		"an image swapped for twice the resolution scales the saved grid")
	var geo := MapCalibration.to_geometry(back, PX)
	check(geo.is_calibrated() and geo.cols == 22 and geo.rows == 16 and geo.origin.is_equal_approx(Vector2(15.1, 0.2)) and geo.map_px == PX, "to_geometry")
	check(MapCalibration.to_geometry({}, PX).cols == 20 and not MapCalibration.to_geometry({}, PX).is_calibrated(), "to_geometry({}) is V1's 20-column grid")
	check_eq(MapCalibration.hint_for("Ant Colony - 16x22.jpg", {"w": 22, "h": 16}), {"file_name": "Ant Colony - 16x22.jpg", "override_cols": 22, "override_rows": 16}, "hint_for with an override")
	check_eq(MapCalibration.hint_for("Mana Tree.jpg", {}), {"file_name": "Mana Tree.jpg"}, "hint_for without")
	var herb_entry := {"w": 20, "h": 20, "scale": 1.47, "scan_data": {}}
	var warn := MapCalibration.override_warning(herb_entry, "Witchs Herbgarden - 32x22.jpg", PX)
	check(warn.contains("20×20") and warn.contains("795×555"), "a saved 20x20 on a 795x555 image is flagged: " + warn)
	check(MapCalibration.override_warning({"w": 20, "h": 14}, "Witchs Herbgarden - 32x22.jpg", PX) == "", "a saved 20x14 fits (square cells within 8%)")
	check(MapCalibration.override_warning({"w": 20, "h": 20}, "Mana Tree.jpg", PX) == "", "V1's 20-column default on a map without dims is not a calibration")
	check(MapCalibration.override_warning({"w": 16, "h": 22}, "Ant Colony - 16x22.jpg", PX) == "", "w/h that V1 copied from the file name are not the DM's decision (rotated instead of flagged)")
	check(MapCalibration.override_warning({"w": 32, "h": 22}, "Witchs Herbgarden - 32x22.jpg", Vector2.ZERO) == "", "unknown image size: nothing to flag")
	var prov := MapCalibration.provisional("Witchs Herbgarden - 32x22.jpg", herb_entry, Vector2i(20, 20), PX)
	check(prov["source"] == "override" and prov["cols"] == 20 and prov["rows"] == 14 and prov["cell_px"] == 39.75 and str(prov["flagged"]).contains("20×20"),
		"provisional: what V1 shows (20 cols, 14 visible rows), flagged")
	check(MapCalibration.provisional("Ant Colony - 16x22.jpg", {}, Vector2i(16, 22), PX)["source"] == "filename"
		and MapCalibration.provisional("Mana Tree.jpg", {"w": 20, "h": 14}, Vector2i(20, 14), PX)["source"] == "aspect", "provisional sources: filename / aspect")
	check(MapCalibration.describe(back).begins_with("Detected printed grid (saved)") and MapCalibration.describe(back).contains("origin (15.1, 0.2)")
		and MapCalibration.describe(back).contains("confidence 97%"), "describe: " + MapCalibration.describe(back))
	check(MapCalibration.describe(prov).contains("⚠") and MapCalibration.short_label(prov) == "⚠ saved size ignored" and MapCalibration.short_label(back) == "auto 97%"
		and MapCalibration.short_label({}) == "" and MapCalibration.short_label({"pending": true, "source": "provisional"}) == "…", "short labels")
	check(MapCalibration.fits(PX, 22, 16) and MapCalibration.fits(PX, 32, 22) and not MapCalibration.fits(PX, 20, 20) and not MapCalibration.fits(PX, 44, 16), "fits: the detector's 8% rule")


## The calibration UI's building blocks: lattices from a cell size + origin, nudges, other cell sizes,
## swapped dims, the dragged rectangle, kind labels.
func _test_adjustments() -> void:
	section("adjustments: lattice, nudges, candidates, swap, rectangle, labels")
	check(MapCalibration.wrap_origin(Vector2(35.0, -30.0), 34.0) == Vector2(1.0, 4.0) and MapCalibration.wrap_origin(Vector2(17.0, 16.9), 34.0) == Vector2(-17.0, 16.9),
		"wrap_origin moves the origin by whole cells into [-cell/2, cell/2)")
	check(MapCalibration.fit_counts(34.686, Vector2(15.1, 0.2), PX) == Vector2i(22, 16) and MapCalibration.fit_counts(24.84, Vector2.ZERO, PX) == Vector2i(32, 22),
		"fit_counts: cells to the far edge, a sliver under half a cell dropped (22x16, 32x22)")
	var lat := MapCalibration.lattice(34.686, Vector2(15.1 + 34.686 * 3.0, 0.2), PX)
	check(not lat.is_empty() and lat["cols"] == 22 and lat["rows"] == 16 and (lat["origin"] as Vector2).is_equal_approx(Vector2(15.1, 0.2))
		and lat["source"] == "dm" and lat["saved"] == false and lat["image_px"] == PX, "lattice: origin wrapped, counts from the image, a DM grid")
	check(MapCalibration.lattice(2.0, Vector2.ZERO, PX).is_empty() and MapCalibration.lattice(30.0, Vector2.ZERO, Vector2.ZERO).is_empty(), "lattice refuses tiny cells and an unknown image size")
	var det := MapCalibration.from_fields({"cell_px": 34.686, "origin": Vector2(15.1, 0.2), "cols": 22, "rows": 16, "source": "detected", "confidence": 0.97}, PX)
	var bigger := MapCalibration.nudged(det, 1.0, Vector2.ZERO)
	check(is_equal_approx(float(bigger["cell_px"]), 35.686) and (bigger["origin"] as Vector2).is_equal_approx(Vector2(15.1, 0.2)) and bigger["cols"] == 22 and bigger["rows"] == 16
		and bigger["source"] == "dm", "nudged cell size: the origin stays, counts follow (%s)" % MapCalibration.describe(bigger))
	var moved := MapCalibration.nudged(det, 0.0, Vector2(-3.0, 20.0))
	check((moved["origin"] as Vector2).is_equal_approx(Vector2(12.1, 20.2 - 34.686)) and moved["rows"] == 16 and moved["cols"] == 23,
		"nudged origin: wrapped past half a cell, a 23rd column appears on the right (%s)" % str(moved["origin"]))
	check(float(MapCalibration.nudged(det, -100.0, Vector2.ZERO)["cell_px"]) == MapCalibration.MIN_CELL_PX, "the cell size is clamped")
	var half := MapCalibration.with_cell(det, 34.686 * 0.5)
	check(is_equal_approx(float(half["cell_px"]), 17.343) and half["cols"] == 46 and half["rows"] == 32 and (half["origin"] as Vector2).is_equal_approx(Vector2(15.1 - 17.343, 0.2)),
		"with_cell: half cells keep the phase (46x32 from origin %s)" % str(half["origin"]))
	var sw := MapCalibration.swapped(MapCalibration.from_dims(22, 15, PX, "filename_rotated", 0.3))
	check(sw["cols"] == 15 and sw["rows"] == 22 and is_equal_approx(float(sw["cell_px"]), 795.0 / 15.0) and sw["origin"] == Vector2.ZERO and sw["source"] == "dm",
		"swapped: V1 grid with cols and rows exchanged")
	var rect := Rect2(Vector2(15.1 + 34.686 * 2.0, 0.2 + 34.686 * 3.0), Vector2(34.686 * 5.0, 34.686 * 3.0))
	var fr := MapCalibration.from_rect(rect, Vector2i(5, 3), PX)
	check(not fr.is_empty() and absf(float(fr["cell_px"]) - 34.686) < 1e-3 and (fr["origin"] as Vector2).is_equal_approx(Vector2(15.1, 0.2)) and fr["cols"] == 22 and fr["rows"] == 16
		and str(fr["notes"]).contains("5 × 3"), "from_rect: a 5x3 rectangle gives the cell size and the wrapped origin (%s)" % MapCalibration.describe(fr))
	var flipped := MapCalibration.from_rect(Rect2(rect.end, -rect.size), Vector2i(5, 3), PX)
	check(is_equal_approx(float(flipped["cell_px"]), float(fr["cell_px"])) and (flipped["origin"] as Vector2).is_equal_approx(fr["origin"]), "a rectangle dragged from the other corner is the same")
	check(MapCalibration.from_rect(Rect2(0, 0, 1, 40), Vector2i(1, 1), PX).is_empty() and MapCalibration.from_rect(rect, Vector2i(0, 3), PX).is_empty(), "degenerate rectangles and counts are refused")
	check(MapCalibration.rect_warning(rect, Vector2i(5, 3)) == "" and MapCalibration.rect_warning(rect, Vector2i(5, 4)).contains("check the cell counts"), "rect_warning when the axes disagree")
	check(MapCalibration.kind_label(det) == "detected" and MapCalibration.kind_label(fr) == "your calibration"
		and MapCalibration.kind_label(MapCalibration.from_dims(22, 15, PX, "filename_rotated", 0.3)) == "from file name (rotated)"
		and MapCalibration.kind_label(MapCalibration.from_dims(20, 14, PX)) == "default"
		and MapCalibration.kind_label({"source": "filename", "notes": "file name 44x16 does not fit the image: preview crop, cell from the short side"}) == "crop"
		and MapCalibration.kind_label({"pending": true}) == "analysing…" and MapCalibration.kind_label({}) == "", "kind labels")


func _test_detection() -> void:
	section("detection: synthetic images, cache, precedence")
	var hint := {"file_name": grid_png.get_file()}
	var px := Vector2(800, 600)
	check(MapCalibration.cached(grid_png, px, hint, cache).is_empty(), "cold cache: no cached result")
	var r := MapCalibration.detect_job(grid_png, px, hint, cache)
	check(r.get("source") == "detected" and absf(float(r.get("cell_px", 0.0)) - 40.0) < 0.3 and (r["origin"] as Vector2).distance_to(Vector2(12, 8)) < 0.6
		and r["cols"] == 20 and r["rows"] == 15 and float(r["confidence"]) >= 0.8 and r["cached"] == false,
		"a printed 40 px grid from (12, 8): detected 20x15 with the origin (%s, %.0f ms)" % [MapCalibration.describe(r), float(r.get("ms", 0.0))])
	var again := MapCalibration.detect_job(grid_png, px, hint, cache)
	check(again["cached"] == true and again["cell_px"] == r["cell_px"] and again["origin"] == r["origin"] and again["cols"] == r["cols"], "the second run is served from the cache, identical")
	var sync := MapCalibration.cached(grid_png, px, hint, cache)
	check(sync["cached"] == true and sync["cell_px"] == r["cell_px"] and sync["source"] == "detected", "cached(): the synchronous lookup")
	check(MapCalibration.cached(grid_png, px, {"file_name": "Other - 10x8.png"}, cache).is_empty(), "another hint is another cache key")
	var files := DirAccess.get_files_at(cache)
	check(files.size() == 1 and files[0].begins_with(FileAccess.get_md5(grid_png)) and files[0].ends_with(".json"), "cache file keyed by the image md5 (%s)" % files[0])
	var bad := MapCalibration.detect_job(grid_png, px, {"file_name": grid_png.get_file(), "override_cols": 10, "override_rows": 10}, cache)
	check(bad["source"] == "detected" and absf(float(bad["cell_px"]) - 40.0) < 0.3, "a printed grid beats a saved 10x10 that does not match it")
	check(MapCalibration.override_warning({"w": 10, "h": 10}, grid_png.get_file(), px) != "", "...and that override is flagged")
	var half := MapCalibration.detect_job(grid_png, Vector2(1600, 1200), hint, cache)
	check(absf(float(half["cell_px"]) - 80.0) < 0.6 and (half["origin"] as Vector2).distance_to(Vector2(24, 16)) < 1.2 and half["image_px"] == Vector2(1600, 1200),
		"a poster half the native size: the result is scaled to the native pixels")
	var missing := MapCalibration.detect_job(base.path_join("nope.png"), px, hint, cache)
	check(missing.has("error"), "an unreadable image reports an error: " + str(missing.get("error", "")))
	# gridless images fall back to V1's rules: crop from the short side, rotated dims, aspect
	var crop := base.path_join("synthetic/Plain - 44x16.jpg")
	_flat_image(795, 555).save_png(_ensure_dir(crop))
	var rc := MapCalibration.detect_job(crop, PX, {"file_name": crop.get_file()}, cache)
	check(rc["source"] == "filename" and is_equal_approx(float(rc["cell_px"]), 555.0 / 16.0) and rc["cols"] == 23 and rc["rows"] == 16 and float(rc["confidence"]) < 0.2,
		"a 44x16 name on a 795x555 preview is a crop: cell from the short side, 23x16 (%s)" % MapCalibration.describe(rc))
	var rot := base.path_join("synthetic/Plain - 16x22.png")
	_flat_image(795, 555).save_png(_ensure_dir(rot))
	var rr := MapCalibration.detect_job(rot, PX, {"file_name": rot.get_file()}, cache)
	check(rr["source"] == "filename_rotated" and rr["cols"] == 22 and rr["rows"] == 15 and is_equal_approx(float(rr["cell_px"]), 795.0 / 22.0),
		"a portrait 16x22 name on a landscape image: 22 columns, rotated (%s)" % MapCalibration.describe(rr))
	var plain := base.path_join("synthetic/Plain.png")
	_flat_image(795, 555).save_png(_ensure_dir(plain))
	var rp := MapCalibration.detect_job(plain, PX, {"file_name": plain.get_file()}, cache)
	check(rp["source"] == "aspect" and rp["cols"] == 20 and rp["rows"] == 14, "no dims, no grid: 20 columns, rows from the aspect")
	var ro := MapCalibration.detect_job(plain, PX, {"file_name": plain.get_file(), "override_cols": 23, "override_rows": 16}, cache)
	check(ro["source"] == "override" and ro["cols"] == 23 and ro["rows"] == 16, "a fitting saved 23x16 wins over the 20-column default")


## Library maps of the DM (read-only; skipped when the library is not next to the project).
func _test_library() -> void:
	section("library maps")
	var lib := world_file("map_library")
	if not DirAccess.dir_exists_absolute(lib):
		check(true, "skipped: map_library not found next to the project")
		return
	var herb := fixture_file(HERB)
	var rh := MapCalibration.detect_job(herb, PX, MapCalibration.hint_for(HERB.get_file(), {"w": 20, "h": 20}), cache)
	check(rh["source"] == "filename" and rh["cols"] == 32 and rh["rows"] == 22 and is_equal_approx(float(rh["cell_px"]), 795.0 / 32.0),
		"Witchs Herbgarden: no printed grid, the non-fitting 20x20 is ignored, 32x22 from the name (%s)" % MapCalibration.describe(rh))
	for c in [
			{"file": OUTPOST, "source": "detected", "cell": 34.69, "origin": Vector2(15.1, 0.2), "cols": 22, "rows": 16, "what": "detected lattice with an origin"},
			{"file": ANTS, "source": "filename_rotated", "cell": 795.0 / 22.0, "origin": Vector2.ZERO, "cols": 22, "rows": 15, "what": "portrait name on a landscape preview"},
			{"file": DEPTHS, "source": "filename", "cell": 555.0 / 36.0, "origin": Vector2.ZERO, "cols": 52, "rows": 36, "what": "61x36 crop: cell from the short side"}]:
		var path: String = world_file(c["file"])
		if not FileAccess.file_exists(path):
			check(true, "skipped: %s not present" % c["file"])
			continue
		var r := MapCalibration.detect_job(path, PX, MapCalibration.hint_for(path.get_file(), {}), cache)
		var ok: bool = r.get("source") == c["source"] and absf(float(r.get("cell_px", 0.0)) - float(c["cell"])) < 0.3 \
			and (r.get("origin", Vector2.ZERO) as Vector2).distance_to(c["origin"]) < 1.0 and r.get("cols") == c["cols"] and r.get("rows") == c["rows"]
		check(ok, "%s: %s (%s)" % [path.get_file(), c["what"], MapCalibration.describe(r)])


func _test_persistence() -> void:
	section("persistence: v2_grid inside scan_data, V1 keys intact")
	var lib := base.path_join("lib_a/map_library")
	var cfg := lib.path_join("config.json")
	var file := "Underground Outpost - 22x16.jpg"
	var original := {
		"maps": {file: {"w": 22, "h": 16, "scale": 1.0, "scan_data": {"grid_score": 0.75, "cells": [3, 4]}},
			"Other.jpg": {"w": 20, "h": 14, "scale": 1.0, "scan_data": {}}},
		"tokens": {"Goblin.png": {"count": 2, "size": 100}},
		"player_sprites": {},
		"custom_key": {"kept": true},
	}
	write_text(cfg, JsonCodec.stringify(original))
	var cal := MapCalibration.from_fields({"cell_px": 34.686, "origin": Vector2(15.1, 0.2), "cols": 22, "rows": 16, "source": "detected", "confidence": 1.0}, PX)
	check_eq(MapCalibration.save(lib, file, cal), OK, "save")
	var data: Dictionary = JsonCodec.parse(read_text(cfg))["data"]
	var entry: Dictionary = data["maps"][file]
	check_eq(entry.keys(), ["w", "h", "scale", "scan_data"], "the entry keeps V1's key order")
	check(entry["w"] == 22 and entry["h"] == 16 and entry["scale"] == 1.0, "w/h/scale as V1 reads them")
	check_eq(entry["scan_data"], {"grid_score": 0.75, "cells": [3, 4], "v2_grid": MapCalibration.to_saved(cal)}, "scan_data keeps V1's values and gains v2_grid")
	check(data["maps"]["Other.jpg"] == original["maps"]["Other.jpg"] and data["tokens"] == original["tokens"] and data["custom_key"] == original["custom_key"]
		and data.keys() == original.keys(), "every other key and entry is untouched")
	check(read_text(cfg).contains("\"cell_px\": 34.686,") and read_text(cfg).contains("\"origin\": [\n") , "short float literals, Python json.dump layout")
	var back := MapCalibration.from_saved(ConfigManager.get_map_entry(lib, file), PX)
	check(back["saved"] == true and is_equal_approx(float(back["cell_px"]), 34.686) and (back["origin"] as Vector2).is_equal_approx(Vector2(15.1, 0.2))
		and back["cols"] == 22 and back["source"] == "detected", "read back through ConfigManager")
	# V1's launcher rewrites maps entries as {w, h, scale, scan_data} from its own data: scan_data passes through
	var v1_rewrite := {"maps": {}, "tokens": data["tokens"], "player_sprites": {}}
	for k: String in data["maps"]:
		var e: Dictionary = data["maps"][k]
		v1_rewrite["maps"][k] = {"w": e["w"], "h": e["h"], "scale": e["scale"], "scan_data": e["scan_data"]}
	write_text(cfg, JsonCodec.stringify(v1_rewrite))
	ConfigManager.forget(cfg)
	check(not MapCalibration.from_saved(ConfigManager.get_map_entry(lib, file), PX).is_empty(), "the calibration survives a V1 launcher rewrite (scan_data passthrough)")
	v1_rewrite["maps"][file]["w"] = 23
	write_text(cfg, JsonCodec.stringify(v1_rewrite))
	ConfigManager.forget(cfg)
	check(MapCalibration.from_saved(ConfigManager.get_map_entry(lib, file), PX).is_empty(), "V1 editing w afterwards makes the saved grid stale (ignored)")
	# a map without an entry: created in V1 shape
	var fresh := MapCalibration.from_dims(32, 22, PX, "dm", 1.0)
	check_eq(MapCalibration.save(lib, "New Map.jpg", fresh), OK, "save for a map without an entry")
	var created: Dictionary = ConfigManager.get_map_entry(lib, "New Map.jpg")
	check(created.keys() == ["w", "h", "scale", "scan_data"] and created["w"] == 32 and created["h"] == 22 and created["scale"] == 1.0
		and created["scan_data"]["v2_grid"]["source"] == "dm", "new entry: w, h, scale 1.0, scan_data with v2_grid")
	check_eq(MapCalibration.save(lib, "New Map.jpg", {}), ERR_INVALID_PARAMETER, "saving nothing is refused")
	check_eq(MapCalibration.clear_saved(lib, "New Map.jpg", PX), OK, "clear_saved")
	var cleared: Dictionary = ConfigManager.get_map_entry(lib, "New Map.jpg")
	check(not (cleared["scan_data"] as Dictionary).has("v2_grid") and cleared["w"] == 20 and cleared["h"] == 14 and cleared["scale"] == 1.0,
		"...removes v2_grid and puts w/h back to V1's default for a map without dims (20x14)")
	check_eq(MapCalibration.clear_saved(lib, file, PX), OK, "clear_saved on the Outpost")
	var outpost: Dictionary = ConfigManager.get_map_entry(lib, file)
	check(outpost["w"] == 22 and outpost["h"] == 16 and outpost["scan_data"] == {"grid_score": 0.75, "cells": [3, 4]}, "...w/h from the file name, the other scan_data values kept")
	check_eq(MapCalibration.clear_saved(lib, "Absent.jpg", PX), OK, "clear_saved without an entry is a no-op")


func _test_session() -> void:
	section("session: provisional grid, detector, save, saved wins")
	var lib := base.path_join("map_library")
	var herb := lib.path_join("Forest/" + HERB.get_file())
	copy_file(fixture_file(HERB), herb)
	copy_file(fixture_file("map_library/Forest/config.json"), lib.path_join("Forest/config.json"))
	copy_file(fixture_file("map_library/config.json"), lib.path_join("config.json"))
	var synth := lib.path_join("Cave/" + grid_png.get_file())
	copy_file(grid_png, synth)
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	# a never-analysed image: V1's grid at once, the detector's a moment later
	var hint := MapCalibration.hint_for(synth.get_file(), {"w": 20, "h": 15})
	DirAccess.remove_absolute(MapCalibration.cache_dir().path_join(MapCalibration.cache_key(synth, Vector2(800, 600), hint) + ".json"))
	var cals: Array = []
	var on_cal := func(c: Dictionary) -> void: cals.append(c.duplicate())
	S.calibration_changed.connect(on_cal)
	check_eq(S.start_encounter(synth, Vector2i.ZERO), OK, "open the synthetic grid map (20x15 from the name)")
	var enc: EncounterState = S.encounter
	check(S.calibration.is_empty() and not S.is_calibrating(), "no calibration before the map size is known")
	var geos: Array = []
	enc.geometry_changed.connect(func(g: GridGeometry) -> void: geos.append(g))
	S.set_map_pixel_size(Vector2(800, 600))
	check(S.is_calibrating() and S.calibration["source"] == "filename" and enc.geometry.cols == 20 and enc.geometry.rows == 15 and enc.geometry.origin == Vector2.ZERO,
		"at once: V1's grid from the file name (cell 40 from pixel 0) while the detector runs (%s, pending %s, %s)" % [
		MapCalibration.describe(S.calibration), S.is_calibrating(), enc.geometry.size_cells()])
	var t0 := Time.get_ticks_msec()
	while S.is_calibrating() and Time.get_ticks_msec() - t0 < 20000:
		await process_frame
	check(not S.is_calibrating() and S.calibration["source"] == "detected" and enc.geometry.origin.distance_to(Vector2(12, 8)) < 0.6 and enc.geometry.cols == 20
		and enc.geometry.rows == 15 and absf(enc.geometry.cell_px - 40.0) < 0.3, "the detector's grid replaced it: origin (12, 8) (%s)" % MapCalibration.describe(S.calibration))
	check(geos.size() == 2 and cals.size() >= 2 and bool(cals[0].get("pending", false)) and not bool(cals[-1].get("pending", false)),
		"geometry_changed twice (V1, detected); calibration_changed pending -> done")
	check(not S.is_dirty() and ConfigManager.get_map_entry(lib, synth.get_file()).get("scan_data", {}).get("v2_grid") == null,
		"nothing is written until the DM confirms (w/h = 20x15 from the name only)")
	check_eq(S.save_grid_calibration(), OK, "save_grid_calibration")
	var entry := ConfigManager.get_map_entry(lib, synth.get_file())
	check(entry["w"] == 20 and entry["h"] == 15 and entry["scan_data"]["v2_grid"]["source"] == "detected" and S.calibration["saved"] == true
		and enc.dims == Vector2i(20, 15), "saved: w/h for V1, v2_grid in scan_data, dims follow")
	S.end_encounter()
	check(S.calibration.is_empty(), "closing the encounter clears the calibration")
	S.start_encounter(synth, Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(800, 600))
	check(not S.is_calibrating() and S.calibration["saved"] == true and S.encounter.geometry.origin.distance_to(Vector2(12, 8)) < 0.6,
		"reopened: the saved calibration wins at once, no detection")
	S.set_map_pixel_size(Vector2(800, 600))
	check(geos.size() == 2, "the same size again is a no-op")
	# the DM's explicit grid
	check_eq(S.calibrate_grid({"cell_px": 30.0, "origin": Vector2(7.0, -4.0), "cols": 26, "rows": 18}), OK, "calibrate_grid")
	check(S.encounter.geometry.cell_px == 30.0 and S.encounter.geometry.origin == Vector2(7.0, -4.0) and S.encounter.geometry.cols == 26
		and S.calibration["source"] == "dm" and S.calibration["saved"] == false, "applied in memory as a DM grid, not saved")
	check_eq(S.calibrate_grid({"cell_px": -1.0, "cols": 26, "rows": 18}), ERR_INVALID_PARAMETER, "an invalid grid is refused")
	check_eq(S.calibrate_grid({"cell_px": 31.0, "origin": Vector2(1.0, 1.0), "cols": 25, "rows": 17}, true), OK, "calibrate_grid(persist)")
	entry = ConfigManager.get_map_entry(lib, synth.get_file())
	check(entry["w"] == 25 and entry["h"] == 17 and entry["scan_data"]["v2_grid"]["source"] == "dm" and entry["scan_data"]["v2_grid"]["origin"] == [1.0, 1.0], "...written")
	check_eq(S.reset_grid_calibration(), OK, "reset_grid_calibration")
	entry = ConfigManager.get_map_entry(lib, synth.get_file())
	t0 = Time.get_ticks_msec()
	while S.is_calibrating() and Time.get_ticks_msec() - t0 < 20000:
		await process_frame
	check(not (entry["scan_data"] as Dictionary).has("v2_grid") and entry["w"] == 20 and entry["h"] == 15 and S.calibration["source"] == "detected"
		and S.encounter.geometry.origin.distance_to(Vector2(12, 8)) < 0.6 and S.encounter.dims == Vector2i(20, 15),
		"...the saved grid is gone, w/h are the file name's again and the detector's grid is back (%s)" % MapCalibration.describe(S.calibration))
	S.end_encounter()
	# the Herbgarden's saved 20x20 does not fit: flagged, the file name's 32x22 is used; saving fixes w/h
	S.start_encounter(herb, Vector2i.ZERO)
	S.set_map_pixel_size(PX)
	t0 = Time.get_ticks_msec()
	while S.is_calibrating() and Time.get_ticks_msec() - t0 < 20000:
		await process_frame
	var cal: Dictionary = S.calibration
	check(cal["source"] == "filename" and cal["cols"] == 32 and cal["rows"] == 22 and str(cal["flagged"]).contains("20×20") and S.encounter.geometry.cols == 32,
		"Witchs Herbgarden: 32x22 from the name, the saved 20x20 flagged")
	check_eq(S.save_grid_calibration(), OK, "save it")
	entry = ConfigManager.get_map_entry(lib, herb.get_file())
	check(entry["w"] == 32 and entry["h"] == 22 and entry["scale"] == 1.47 and S.calibration["flagged"] == "", "w/h are 32x22 now (scale 1.47 kept), no flag")
	S.end_encounter()
	S.start_encounter(herb, Vector2i.ZERO)
	S.set_map_pixel_size(PX)
	check(not S.is_calibrating() and S.calibration["saved"] == true and S.calibration["flagged"] == "" and S.encounter.geometry.cols == 32, "reopened: saved, unflagged")
	S.end_encounter()
	# auto-detection off: V1's grid, nothing pending
	S.set_setting("grid_autodetect", false)
	var rot := lib.path_join("Cave/Plain - 16x22.png")
	_flat_image(795, 555).save_png(_ensure_dir(rot))
	S.start_encounter(rot, Vector2i.ZERO)
	S.set_map_pixel_size(PX)
	check(not S.is_calibrating() and S.calibration["source"] == "filename" and S.encounter.geometry.cols == 16 and S.encounter.geometry.origin == Vector2.ZERO,
		"grid_autodetect off: V1's 16 columns from the name, no detector (%s)" % MapCalibration.describe(S.calibration))
	check(MapCalibration.provisional("Plain - 16x22.png", {"w": 16, "h": 22}, Vector2i(16, 22), PX)["source"] == "filename"
		and MapCalibration.provisional("Plain - 16x22.png", {"w": 22, "h": 15}, Vector2i(22, 15), PX)["source"] == "override",
		"provisional: w/h equal to the file name are the file name; other values are the DM's override")
	S.end_encounter()
	S.set_setting("grid_autodetect", true)
	# leaving while the detector runs is safe
	DirAccess.remove_absolute(MapCalibration.cache_dir().path_join(MapCalibration.cache_key(rot, PX, MapCalibration.hint_for(rot.get_file(), {"w": 16, "h": 22})) + ".json"))
	S.start_encounter(rot, Vector2i.ZERO)
	S.set_map_pixel_size(PX)
	var pending: bool = S.is_calibrating()
	S.end_encounter()
	check(pending and S.calibration.is_empty() and not S.is_calibrating(), "closing mid-detection drops the result")
	S.calibration_changed.disconnect(on_cal)
