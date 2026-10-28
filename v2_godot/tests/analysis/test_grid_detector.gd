extends "res://tests/lib/assertions.gd"

## GridDetector: synthetic grids (known period / offset, noise, partial coverage, light and dark
## lines, sub-grids, rotated file-name dims, fallbacks) plus library maps whose grid was checked
## by eye. Run: godot --headless --path . -s res://tests/analysis/test_grid_detector.gd

const LIB := "map_library"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_parse_dims()
	_test_synthetic_exact()
	_test_synthetic_subpixel()
	_test_light_lines_and_noise()
	_test_partial_coverage()
	_test_subgrid()
	_test_prior_harmonic()
	_test_fallbacks()
	_test_big_image()
	_test_library_maps()
	finish()


## A map-like image: noisy texture, a few "furniture" rectangles and thin grid lines at
## origin + n * cell. cover < 1 leaves the outer margin without lines.
func _grid_image(w: int, h: int, cell: float, origin: Vector2, line: Color, contrast: float, cover: float = 1.0, seed_: int = 1, width: int = 1) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	for y in h:
		for x in w:
			var v := 0.55 + 0.12 * sin(x * 0.07 + y * 0.05) + rng.randf_range(-0.08, 0.08)
			img.set_pixel(x, y, Color(v * 0.9, v, v * 0.8))
	for i in 12:
		var rw := rng.randi_range(20, 120)
		var rh := rng.randi_range(20, 120)
		var rx := rng.randi_range(0, w - rw)
		var ry := rng.randi_range(0, h - rh)
		var c := rng.randf_range(0.2, 0.9)
		img.fill_rect(Rect2i(rx, ry, rw, rh), Color(c, c * 0.8, c * 0.6))
	var x0 := int(w * (1.0 - cover) * 0.5)
	var y0 := int(h * (1.0 - cover) * 0.5)
	var x1 := w - x0
	var y1 := h - y0
	var blend := Color(line.r, line.g, line.b, contrast)
	var n := ceili(-origin.x / cell) - 1
	while origin.x + n * cell < w:
		var x := roundi(origin.x + n * cell)
		if x >= x0 and x < x1:
			_blend_rect(img, Rect2i(x, y0, width, y1 - y0), blend)
		n += 1
	n = ceili(-origin.y / cell) - 1
	while origin.y + n * cell < h:
		var y := roundi(origin.y + n * cell)
		if y >= y0 and y < y1:
			_blend_rect(img, Rect2i(x0, y, x1 - x0, width), blend)
		n += 1
	return img


func _blend_rect(img: Image, r: Rect2i, c: Color) -> void:
	r = r.intersection(Rect2i(0, 0, img.get_width(), img.get_height()))
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			img.set_pixel(x, y, img.get_pixel(x, y).lerp(Color(c.r, c.g, c.b), c.a))


func _near(a: float, b: float, tol: float) -> bool:
	return absf(a - b) <= tol


func _test_parse_dims() -> void:
	section("parse_dims")
	check(GridDetector.parse_dims("Ant Colony - 16x22.jpg") == Vector2i(16, 22), "'16x22' parsed")
	check(GridDetector.parse_dims("Room 12 x 8 map.png") == Vector2i(12, 8), "spaces around the x are allowed")
	check(GridDetector.parse_dims("Bandit Ambush.jpg") == Vector2i.ZERO, "no dims -> ZERO")
	check(GridDetector.parse_dims("img_1920x1080_render.jpg") == Vector2i(1920, 1080), "first match wins (V1 semantics)")


func _test_synthetic_exact() -> void:
	section("synthetic exact grid")
	var img := _grid_image(800, 600, 40.0, Vector2.ZERO, Color.BLACK, 0.45)
	var r := GridDetector.detect(img)
	check(r.source == "detected", "grid detected (%s)" % r.notes)
	check(_near(r.cell_px, 40.0, 0.05), "cell 40 px (got %.3f)" % r.cell_px)
	check(_near(r.origin_px.x, 0.0, 0.3) and _near(r.origin_px.y, 0.0, 0.3), "origin ~0 (got %s, phase %s)" % [str(r.origin_px), str(r.offset_px)])
	check(r.cols == 20 and r.rows == 15, "20x15 cells (got %dx%d)" % [r.cols, r.rows])
	check(r.confidence >= 0.8, "high confidence (%.2f)" % r.confidence)
	check(r.ms < 250.0, "800x600 under 250 ms (%.0f ms)" % r.ms)


func _test_synthetic_subpixel() -> void:
	section("synthetic sub-pixel period and offset")
	var img := _grid_image(795, 555, 36.14, Vector2(12.3, 7.8), Color.BLACK, 0.4, 1.0, 7)
	var r := GridDetector.detect(img, {"file_name": "Test - 22x16.jpg"})
	check(r.source == "detected", "detected (%s)" % r.notes)
	check(_near(r.cell_px, 36.14, 0.08), "cell 36.14 (got %.3f)" % r.cell_px)
	check(_near(r.offset_px.x, 12.3, 0.6) and _near(r.offset_px.y, 7.8, 0.6), "offset (12.3, 7.8) (got %s)" % str(r.offset_px))
	check(r.origin_px == r.offset_px, "origin = offset when the margin is under half a cell")
	check(r.cols == 22 and r.rows == 15, "22x15 visible cells (got %dx%d)" % [r.cols, r.rows])
	check(r.notes.contains("matches filename"), "file-name prior confirmed: %s" % r.notes)
	# an origin close to a full cell is reported as a slightly negative origin so the edge column counts
	var img2 := _grid_image(800, 600, 40.0, Vector2(38.5, 2.0), Color.BLACK, 0.45, 1.0, 3)
	var r2 := GridDetector.detect(img2)
	check(_near(r2.offset_px.x, 38.5, 0.6) and _near(r2.origin_px.x, -1.5, 0.6), "phase 38.5 -> origin -1.5 (got %s / %s)" % [str(r2.offset_px), str(r2.origin_px)])
	check(r2.cols == 20, "the almost-complete first column counts (cols %d)" % r2.cols)


func _test_light_lines_and_noise() -> void:
	section("light lines, faint lines")
	var img := _grid_image(900, 700, 50.0, Vector2(5, 15), Color.WHITE, 0.5, 1.0, 11)
	var r := GridDetector.detect(img)
	check(r.source == "detected" and _near(r.cell_px, 50.0, 0.1), "light grid detected (%.2f px, %s)" % [r.cell_px, r.notes])
	var faint := _grid_image(900, 700, 45.0, Vector2(20, 9), Color.BLACK, 0.12, 1.0, 5, 2)
	var rf := GridDetector.detect(faint)
	check(rf.source == "detected" and _near(rf.cell_px, 45.0, 0.1), "faint 2 px grid under texture detected (%.2f px, conf %.2f)" % [rf.cell_px, rf.confidence])


func _test_partial_coverage() -> void:
	section("grid on the central 60% only")
	var img := _grid_image(1000, 700, 48.0, Vector2(10, 30), Color.BLACK, 0.4, 0.6, 9)
	var r := GridDetector.detect(img)
	check(r.source == "detected", "detected (%s)" % r.notes)
	check(_near(r.cell_px, 48.0, 0.1), "cell 48 (got %.3f)" % r.cell_px)
	check(_near(r.offset_px.x, 10.0, 0.6) and _near(r.offset_px.y, 30.0, 0.6), "offset kept across the blank margin (got %s)" % str(r.offset_px))
	check(r.cols == 21 and r.rows == 15, "cells cover the whole image incl. the 62%% top row: 21x15 (got %dx%d)" % [r.cols, r.rows])


func _test_subgrid() -> void:
	section("strong grid with faint half-lines")
	var img := _grid_image(960, 720, 80.0, Vector2(0, 0), Color.BLACK, 0.5, 1.0, 13)
	# faint 2.5 ft guides between the lines
	var n := 0
	while 40 + n * 80 < 960:
		_blend_rect(img, Rect2i(40 + n * 80, 0, 1, 720), Color(0, 0, 0, 0.12))
		n += 1
	n = 0
	while 40 + n * 80 < 720:
		_blend_rect(img, Rect2i(0, 40 + n * 80, 960, 1), Color(0, 0, 0, 0.12))
		n += 1
	var r := GridDetector.detect(img)
	check(r.source == "detected" and _near(r.cell_px, 80.0, 0.1), "the strong lattice wins over faint half-lines (%.2f px; %s)" % [r.cell_px, r.notes])
	var equal := _grid_image(960, 720, 40.0, Vector2(0, 0), Color.BLACK, 0.5, 1.0, 13)
	var re := GridDetector.detect(equal)
	check(re.source == "detected" and _near(re.cell_px, 40.0, 0.1), "equal lines every 40 px -> 40 px (%.2f)" % re.cell_px)


func _test_prior_harmonic() -> void:
	section("file-name prior picks the harmonic")
	# 20 px tiles (2 per cell); the file name says 40 columns of an 800 px image -> 20 px... and 20 columns -> 40 px
	var tiles := _grid_image(800, 600, 20.0, Vector2(0, 0), Color.BLACK, 0.35, 1.0, 21)
	var r20 := GridDetector.detect(tiles, {"cols": 20, "rows": 15})
	check(r20.source == "detected" and _near(r20.cell_px, 40.0, 0.1), "20 px tiles + '20x15' -> 40 px cells (got %.2f; %s)" % [r20.cell_px, r20.notes])
	var r40 := GridDetector.detect(tiles, {"cols": 40, "rows": 30})
	check(r40.source == "detected" and _near(r40.cell_px, 20.0, 0.1), "20 px tiles + '40x30' -> 20 px cells (got %.2f)" % r40.cell_px)
	# a made map (the random dungeons): 3-cell floor tiles over 30x22 cells of exactly 100 px, no printed grid
	var rooms := _grid_image(3000, 2200, 300.0, Vector2(0, 0), Color.BLACK, 0.5, 1.0, 22, 3)
	var made := GridDetector.detect(rooms, {"file_name": "Dungeon 1 - 30x22.png"})
	check(made.cols == 30 and made.rows == 22 and _near(made.cell_px, 100.0, 0.01) and made.origin_px == Vector2.ZERO,
		"300 px tiles + an exact '30x22' file name -> the file name's 100 px grid, not the tiles (%s; %s)" % [made.cell_px, made.notes])


func _test_fallbacks() -> void:
	section("fallbacks without a printed grid")
	var plain := _grid_image(900, 600, 40.0, Vector2.ZERO, Color.BLACK, 0.0, 1.0, 31)
	var r := GridDetector.detect(plain, {"file_name": "Portrait Map - 20x30.jpg"})
	check(r.source == "filename_rotated", "portrait dims on a landscape image -> filename_rotated (%s)" % r.source)
	check(r.cols == 30 and r.rows == 20 and _near(r.cell_px, 30.0, 0.01), "30x20 cells of 30 px (got %dx%d, %.2f)" % [r.cols, r.rows, r.cell_px])
	check(r.offset_px == Vector2.ZERO and r.origin_px == Vector2.ZERO, "fallback grid starts at the image corner")
	var r2 := GridDetector.detect(plain, {"cols": 24, "rows": 16})
	check(r2.source == "filename" and r2.cols == 24 and r2.rows == 16 and _near(r2.cell_px, 37.5, 0.01), "24x16 fits: 24 cols of 37.5 px (got %s %dx%d)" % [r2.source, r2.cols, r2.rows])
	var r2b := GridDetector.detect(plain, {"cols": 23, "rows": 16})
	check(r2b.source == "filename" and r2b.cols == 23 and r2b.rows == 15 and _near(r2b.cell_px, 900.0 / 23, 0.01), "23x16 fits within 8%%: V1 cell = width / 23, 15 visible rows (got %s %dx%d)" % [r2b.source, r2b.cols, r2b.rows])
	var r3 := GridDetector.detect(plain, {"cols": 44, "rows": 16})
	check(r3.source == "filename" and _near(r3.cell_px, 600.0 / 16, 0.01) and r3.rows == 16, "44x16 does not fit: cell from the short side (got %s %.2f px %dx%d)" % [r3.source, r3.cell_px, r3.cols, r3.rows])
	check(r3.confidence < 0.2, "cropped-preview fallback has low confidence (%.2f)" % r3.confidence)
	var r4 := GridDetector.detect(plain)
	check(r4.source == "aspect" and r4.cols == 20 and r4.rows == 13 and _near(r4.cell_px, 45.0, 0.01), "no dims -> 20 columns from the aspect (got %s %dx%d)" % [r4.source, r4.cols, r4.rows])
	var r5 := GridDetector.detect(plain, {"override_cols": 20, "override_rows": 13})
	check(r5.source == "aspect", "a saved 20-column V1 default is not a calibration (%s)" % r5.source)
	var r6 := GridDetector.detect(plain, {"override_cols": 18, "override_rows": 12, "cols": 22, "rows": 16})
	check(r6.source == "override" and r6.cols == 18, "a fitting DM override beats the file name (%s %d)" % [r6.source, r6.cols])
	var r7 := GridDetector.detect(plain, {"override_cols": 20, "override_rows": 20, "cols": 32, "rows": 22})
	check(r7.source == "filename" and r7.cols == 32, "an override that does not fit the image is ignored (%s %d)" % [r7.source, r7.cols])
	var tiny := Image.create(16, 16, false, Image.FORMAT_RGB8)
	tiny.fill(Color.GRAY)
	var r8 := GridDetector.detect(tiny)
	check(r8.source == "aspect" and r8.cols == 20 and r8.rows >= 1, "tiny flat image does not crash (%s %dx%d)" % [r8.source, r8.cols, r8.rows])


func _test_big_image() -> void:
	section("4K map")
	var img := Image.create(3840, 2160, false, Image.FORMAT_RGB8)
	var noise := FastNoiseLite.new()
	noise.frequency = 0.02
	var nimg := noise.get_image(3840, 2160)
	nimg.convert(Image.FORMAT_RGB8)
	img.blit_rect(nimg, Rect2i(0, 0, 3840, 2160), Vector2i.ZERO)
	for x in range(37, 3840, 96):
		img.fill_rect(Rect2i(x, 0, 2, 2160), Color(0.1, 0.1, 0.1))
	for y in range(52, 2160, 96):
		img.fill_rect(Rect2i(0, y, 3840, 2), Color(0.1, 0.1, 0.1))
	var r := GridDetector.detect(img)
	check(r.source == "detected" and _near(r.cell_px, 96.0, 0.15), "4K grid of 96 px detected (%.2f)" % r.cell_px)
	check(_near(r.offset_px.x, 37.5, 1.0) and _near(r.offset_px.y, 52.5, 1.0), "4K offset within 1 px (got %s)" % str(r.offset_px))
	check(r.cols == 40 and r.rows == 23, "40 columns, 23 rows incl. the 54%% top row (got %dx%d)" % [r.cols, r.rows])
	check(r.ms < 800.0, "4K under 800 ms (%.0f ms)" % r.ms)


## Library maps with a printed grid or grid-aligned architecture, verified at 100% zoom.
func _test_library_maps() -> void:
	section("library maps")
	var cases := [
		{"file": "Castle/Fighting Pit.jpg", "cell": 73.05, "cols": 16, "rows": 16, "tol": 0.3},
		{"file": "Castle/Palatial Throne.jpg", "cell": 102.97, "cols": 12, "rows": 11, "tol": 0.3},
		{"file": "Other/Greenhouse.jpg", "cell": 77.57, "cols": 15, "rows": 15, "tol": 0.3},
		{"file": "Forest/Mushroom Village Interiors.jpg", "cell": 42.02, "cols": 29, "rows": 29, "tol": 0.3},
		{"file": "Cave/Underground Outpost - 22x16.jpg", "cell": 34.68, "cols": 22, "rows": 16, "tol": 0.3},
		{"file": "Coast/Island Prison - 44x32.jpg", "cell": 18.06, "cols": 44, "rows": 30, "tol": 0.15},
		{"file": "Temple/Owls Library - 22x32.jpg", "cell": 36.16, "cols": 22, "rows": 15, "tol": 0.3},
	]
	var lib := world_file(LIB)
	if not DirAccess.dir_exists_absolute(lib):
		print("  (map_library not found next to the project: library checks skipped)")
		return
	for c in cases:
		var path: String = lib.path_join(c.file)
		var loaded := MediaFiles.load_image_file(path)
		if not loaded.ok:
			print("  (missing %s: skipped)" % c.file)
			continue
		var r := GridDetector.detect(loaded.image, {"file_name": c.file.get_file()})
		var ok: bool = r.source == "detected" and _near(r.cell_px, c.cell, c.tol) and r.cols == c.cols and r.rows == c.rows
		check(ok, "%s: %s %.2f px %dx%d conf %.2f in %.0f ms (expected %.2f px %dx%d) %s" % [c.file.get_file(), r.source, r.cell_px, r.cols, r.rows, r.confidence, r.ms, c.cell, c.cols, c.rows, r.notes])
		check(r.ms < 400.0, "%s analysed in %.0f ms" % [c.file.get_file(), r.ms])
	# a gridless preview keeps V1's file-name grid
	var bandit := MediaFiles.load_image_file(lib.path_join("Other/Bandit Ambush - 22x16.jpg"))
	if bandit.ok:
		var r := GridDetector.detect(bandit.image, {"file_name": "Bandit Ambush - 22x16.jpg", "override_cols": 22, "override_rows": 16})
		check(r.source == "filename" and r.cols == 22 and _near(r.cell_px, 795.0 / 22, 0.01), "Bandit Ambush (no grid): file-name fallback 22 cols (%s %.2f)" % [r.source, r.cell_px])
	# a portrait map shown rotated
	var ants := MediaFiles.load_image_file(lib.path_join("Cave/Ant Colony - 16x22.jpg"))
	if ants.ok:
		var r := GridDetector.detect(ants.image, {"file_name": "Ant Colony - 16x22.jpg"})
		check(r.source == "filename_rotated" and r.cols == 22 and r.rows == 15, "Ant Colony 16x22 landscape -> 22 columns rotated (%s %dx%d)" % [r.source, r.cols, r.rows])
