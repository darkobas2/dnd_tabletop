extends "res://tests/lib/assertions.gd"

## CanopyFinder: trees only on tree canopies of a synthetic map (not on its lawn, path, pond, lily pads, bush or
## crop rows), never on walls, seeded and stable; counts on the library's forest maps, none on interiors.

const CELL := 24
const COLS := 32
const ROWS := 22
## Canopies of the synthetic map: centre (cells) and radius.
const CANOPIES: Array[Vector3] = [Vector3(5.0, 5.0, 2.6), Vector3(12.0, 4.5, 1.7), Vector3(26.0, 6.0, 2.2),
	Vector3(8.0, 16.0, 2.0)]
const POND := Vector3(20.0, 15.0, 3.2)
const BUSH := Vector3(16.0, 10.0, 0.45)
const LILY_PADS: Array[Vector2] = [Vector2(19.0, 14.5), Vector2(21.0, 16.0)]
## Crop rows: x0, y, length (cells), each one cell wide with a cell of soil between rows.
const CROPS: Array[Vector3] = [Vector3(24.0, 11.0, 6.0), Vector3(24.0, 13.0, 6.0)]
const PATH_Y := 9.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var img := _synthetic_map()
	_test_synthetic(img)
	_test_blocked(img)
	_test_stability(img)
	_test_interior()
	_test_library()
	finish()


func _test_synthetic(img: Image) -> void:
	section("synthetic map")
	var an := CanopyFinder.analyze(img, CELL)
	check(an.get("ok", false) and not an["interior"], "analysed as an outdoor map (%d ms)" % int(an.get("ms", 0)))
	var trees := CanopyFinder.place(an, CELL, Vector2.ZERO, COLS, ROWS, {}, 7)
	check(trees.size() >= CANOPIES.size(), "%d trees for %d canopies" % [trees.size(), CANOPIES.size()])
	var stray := PackedStringArray()
	var per_canopy := PackedInt32Array()
	per_canopy.resize(CANOPIES.size())
	for t in trees:
		var p: Vector2 = t["pos"]
		var k := _canopy_of(p)
		if k < 0:
			stray.append("(%.1f, %.1f)" % [p.x, p.y])
		else:
			per_canopy[k] += 1
	check(stray.is_empty(), "every trunk stands on a canopy (stray: %s)" % ", ".join(stray))
	check(not per_canopy.has(0), "every canopy has a tree %s" % str(per_canopy))
	var biggest: Dictionary = {}
	for t in trees:
		if _canopy_of(t["pos"]) == 0 and (biggest.is_empty() or float(t["radius"]) > float(biggest["radius"])):
			biggest = t
	check(not biggest.is_empty() and (biggest["pos"] as Vector2).distance_to(Vector2(5.0, 5.0)) < 0.8
		and float(biggest["radius"]) > 1.6, "a round canopy gets a tree at its centre sized from it (%s)" % str(biggest))
	for t in trees:
		var c: Color = t["color"]
		if c.g < c.r or c.v > 0.75:
			check(false, "tree colour %s comes from the canopy" % c.to_html(false))
			break
	var bad_water := 0
	var bad_path := 0
	var bad_crop := 0
	for t in trees:
		var p: Vector2 = t["pos"]
		if p.distance_to(Vector2(POND.x, POND.y)) < POND.z + 0.5:
			bad_water += 1
		if absf(p.y - PATH_Y) < 1.0:
			bad_path += 1
		for row in CROPS:
			if p.x >= row.x - 0.5 and p.x <= row.x + row.z + 0.5 and absf(p.y - row.y) < 1.0:
				bad_crop += 1
		if p.distance_to(Vector2(BUSH.x, BUSH.y)) < 1.0:
			bad_crop += 1
	check(bad_water == 0, "none in the pond or on its lily pads")
	check(bad_path == 0, "none on the path")
	check(bad_crop == 0, "none on crop rows or the small bush")
	for t in trees:
		var p: Vector2 = t["pos"]
		if p.x < CanopyFinder.TRUNK_CLEAR or p.y < CanopyFinder.TRUNK_CLEAR or p.x > COLS - CanopyFinder.TRUNK_CLEAR \
				or p.y > ROWS - CanopyFinder.TRUNK_CLEAR:
			check(false, "trunk (%.2f, %.2f) inside the board" % [p.x, p.y])
			break
	var shifted := CanopyFinder.place(an, CELL, Vector2(CELL * 2.0, 0.0), COLS, ROWS, {}, 7)
	var moved := not shifted.is_empty()
	for t in shifted:
		if _canopy_of((t["pos"] as Vector2) + Vector2(2.0, 0.0)) < 0:
			moved = false
	check(moved, "a grid whose origin is 2 cells in follows the canopies (%d trees)" % shifted.size())


func _test_blocked(img: Image) -> void:
	section("walls")
	var an := CanopyFinder.analyze(img, CELL)
	var blocked := {}
	for y in range(2, 9):
		for x in range(2, 9):
			blocked[Vector2i(x, y)] = true # the first canopy is walled in
	blocked[Vector2i(26, 6)] = true # a wall cell in the middle of the third
	var trees := CanopyFinder.place(an, CELL, Vector2.ZERO, COLS, ROWS, blocked, 7)
	var on_blocked := 0
	for t in trees:
		var p: Vector2 = t["pos"]
		for y in range(floori(p.y - CanopyFinder.TRUNK_CLEAR), floori(p.y + CanopyFinder.TRUNK_CLEAR) + 1):
			for x in range(floori(p.x - CanopyFinder.TRUNK_CLEAR), floori(p.x + CanopyFinder.TRUNK_CLEAR) + 1):
				if blocked.has(Vector2i(x, y)):
					on_blocked += 1
	check(on_blocked == 0, "no trunk on a wall cell (%d trees)" % trees.size())
	var third := false
	for t in trees:
		if _canopy_of(t["pos"]) == 2:
			third = true
	check(third, "the third canopy still gets a tree beside its wall cell")
	var walled := _summary(trees)
	var untouched := 0
	var kept := 0
	for t in CanopyFinder.place(an, CELL, Vector2.ZERO, COLS, ROWS, {}, 7):
		if _canopy_of(t["pos"]) in [1, 3]:
			untouched += 1
			if walled.has(_summary([t])[0]) and _yaw_of(trees, t["pos"]) == t["yaw"]:
				kept += 1
	check(untouched > 0 and kept == untouched, "trees away from the walls keep their place, kind, colour and turn (%d/%d)" % [kept, untouched])


func _test_stability(img: Image) -> void:
	section("seeded")
	var an := CanopyFinder.analyze(img, CELL)
	var a := CanopyFinder.place(an, CELL, Vector2.ZERO, COLS, ROWS, {}, 1234)
	var b := CanopyFinder.place(CanopyFinder.analyze(img, CELL), CELL, Vector2.ZERO, COLS, ROWS, {}, 1234)
	check_eq(_summary(a), _summary(b), "the same map and seed give the same trees")
	var c := CanopyFinder.place(an, CELL, Vector2.ZERO, COLS, ROWS, {}, 99)
	check(_summary(a) != _summary(c), "another seed varies them")
	check(CanopyFinder.seed_for("/a/Forest/Map - 10x10.jpg") == CanopyFinder.seed_for("/elsewhere/Map - 10x10.jpg"),
		"the seed depends on the file name only")


func _test_interior() -> void:
	section("interior")
	var w := COLS * CELL
	var h := ROWS * CELL
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color(0.16, 0.18, 0.22))
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for room: Rect2i in [Rect2i(2, 2, 10, 8), Rect2i(16, 4, 12, 12), Rect2i(4, 13, 8, 7)]:
		for y in range(room.position.y * CELL, room.end.y * CELL):
			for x in range(room.position.x * CELL, room.end.x * CELL):
				var v := 0.5 + rng.randf_range(-0.06, 0.06)
				img.set_pixel(x, y, Color(v, v * 0.97, v * 0.92))
	_paint_canopy(img, Vector2(20.0, 8.0), 2.2, rng) # a mossy planter in a room
	var an := CanopyFinder.analyze(img, CELL)
	check(an["interior"], "a dungeon with a dark void is an interior")
	check(CanopyFinder.place(an, CELL, Vector2.ZERO, COLS, ROWS, {}, 1).is_empty(), "no trees in it")


func _test_library() -> void:
	section("library maps")
	var forest := {"Forest/Witchs Herbgarden - 32x22.jpg": 15, "Forest/Prehistoric Creek - 44x32.jpg": 8,
		"Forest/Endless River - 44x16.jpg": 5, "Forest/Mushroom Village - 43x29.jpg": 1}
	var none := ["Forest/Meadow Picnic - 16x22.jpg", "Castle/Choked Courtyard.jpg", "Castle/Round Table.jpg",
		"Castle/Palatial Throne.jpg", "Castle/Isometric Jail - 33x25.jpg", "Castle/Tournament Ring.jpg",
		"Castle/Fighting Pit.jpg", "Dungeon/Sanctum of Xibalba - 46x34.jpg", "Dungeon/Crystal Crypts.jpg",
		"Dungeon/Power Core - 32x44.jpg"]
	for rel: String in forest:
		var r := _library_trees(rel)
		if r.is_empty():
			continue
		var trees: Array = r["trees"]
		check(trees.size() >= int(forest[rel]), "%s: %d trees (at least %d)" % [rel.get_file(), trees.size(), forest[rel]])
		var wet := 0
		var water: Image = r["water"]
		for t: Dictionary in trees:
			var p: Vector2 = t["pos"]
			var px := Vector2i(clampi(int(p.x / r["cols"] * water.get_width()), 0, water.get_width() - 1),
				clampi(int(p.y / r["rows"] * water.get_height()), 0, water.get_height() - 1))
			if water.get_pixelv(px).r > 0.75: # the mask is soft: about 0.5 along the shore
				wet += 1
		check(wet == 0, "%s: no trunk on the living map's water" % rel.get_file())
	for rel: String in none:
		var r := _library_trees(rel)
		if not r.is_empty():
			check((r["trees"] as Array).is_empty(), "%s: no trees (%d)" % [rel.get_file(), (r["trees"] as Array).size()])


## {trees, water (the living map's mask), cols, rows} for a map of the library on V1's grid; {} (SKIP) when absent.
func _library_trees(rel: String) -> Dictionary:
	var path := asset_file("map_library/" + rel)
	if not FileAccess.file_exists(path):
		skip("%s is not in this library" % rel)
		return {}
	var loaded := MediaFiles.load_image_file(path)
	if not loaded["ok"]:
		check(false, "%s decodes" % rel)
		return {}
	var img: Image = loaded["image"]
	var dims := GridGeometry.filename_dims(rel.get_file())
	var cols := dims.x if dims.x > 0 else GridGeometry.DEFAULT_COLS
	var cell := float(img.get_width()) / cols
	var rows := maxi(1, roundi(img.get_height() / cell))
	var res := CanopyFinder.run(path, Vector2(img.get_size()), cell, Vector2.ZERO, cols, rows, {}, CanopyFinder.seed_for(path))
	var mask: Image = LivingMapAnalyzer.classify(img)["mask"]
	return {"trees": res["trees"], "water": mask, "cols": float(cols), "rows": float(rows)}


func _canopy_of(p: Vector2) -> int:
	for k in CANOPIES.size():
		if p.distance_to(Vector2(CANOPIES[k].x, CANOPIES[k].y)) <= CANOPIES[k].z:
			return k
	return -1


func _yaw_of(trees: Array[Dictionary], pos: Vector2) -> float:
	for t in trees:
		if (t["pos"] as Vector2).is_equal_approx(pos):
			return t["yaw"]
	return -1.0


func _summary(trees: Array[Dictionary]) -> Array:
	var out := []
	for t in trees:
		out.append([snappedf((t["pos"] as Vector2).x, 0.001), snappedf((t["pos"] as Vector2).y, 0.001),
			snappedf(float(t["radius"]), 0.001), t["species"], (t["color"] as Color).to_html()])
	return out


## Lawn with a path, a pond with lily pads, crop rows, a bush and four textured tree canopies.
func _synthetic_map() -> Image:
	var w := COLS * CELL
	var h := ROWS * CELL
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	for y in h:
		for x in w:
			var v := 0.6 + rng.randf_range(-0.03, 0.03)
			img.set_pixel(x, y, Color.from_hsv(0.205, 0.42, v))
	for y in range(int((PATH_Y - 0.6) * CELL), int((PATH_Y + 0.6) * CELL)):
		for x in w:
			img.set_pixel(x, y, Color.from_hsv(0.09, 0.32, 0.78 + rng.randf_range(-0.02, 0.02)))
	_disc(img, Vector2(POND.x, POND.y), POND.z, func(_p: Vector2) -> Color:
		return Color.from_hsv(0.53, 0.5, 0.62 + rng.randf_range(-0.02, 0.02)))
	for pad in LILY_PADS:
		_paint_canopy(img, pad, 0.35, rng)
	for row in CROPS:
		for y in range(int((row.y - 0.5) * CELL), int((row.y + 0.5) * CELL)):
			for x in range(int(row.x * CELL), int((row.x + row.z) * CELL)):
				var leaf := (floori(x / 6.0) + floori(y / 6.0)) % 2 == 0
				img.set_pixel(x, y, Color.from_hsv(0.33, 0.55, 0.28 if leaf else 0.42))
	_paint_canopy(img, Vector2(BUSH.x, BUSH.y), BUSH.z, rng)
	for c in CANOPIES:
		_paint_canopy(img, Vector2(c.x, c.y), c.z, rng)
	return img


## Dark cool foliage: inked leaf clumps in light and shade, and an ink rim.
func _paint_canopy(img: Image, centre: Vector2, radius: float, rng: RandomNumberGenerator) -> void:
	_disc(img, centre, radius, func(_p: Vector2) -> Color: return Color.from_hsv(0.4, 0.55, 0.3))
	var clumps := int(radius * radius * 30.0) + 2
	for i in clumps:
		var a := rng.randf() * TAU
		var d := sqrt(rng.randf()) * maxf(radius - 0.25, 0.0)
		var cr := minf(rng.randf_range(0.2, 0.34), radius * 0.6)
		var v := rng.randf_range(0.16, 0.56)
		var hue := rng.randf_range(0.36, 0.45)
		var at := centre + Vector2(cos(a), sin(a)) * d
		_disc(img, at, cr, func(_p: Vector2) -> Color: return Color(0.05, 0.09, 0.07))
		_disc(img, at, cr - 0.05, func(_p: Vector2) -> Color: return Color.from_hsv(hue, 0.55, v))
	var ring := radius * CELL
	for k in int(TAU * ring * 2.0):
		var a := k / (ring * 2.0)
		for dr in range(-1, 2):
			var p := (centre * CELL + Vector2(cos(a), sin(a)) * (ring + dr)).round()
			if p.x >= 0 and p.y >= 0 and p.x < img.get_width() and p.y < img.get_height():
				img.set_pixel(int(p.x), int(p.y), Color(0.06, 0.1, 0.08))


func _disc(img: Image, centre: Vector2, radius: float, color_at: Callable) -> void:
	var c := centre * CELL
	var r := radius * CELL
	for y in range(maxi(0, floori(c.y - r)), mini(img.get_height(), ceili(c.y + r) + 1)):
		for x in range(maxi(0, floori(c.x - r)), mini(img.get_width(), ceili(c.x + r) + 1)):
			if Vector2(x + 0.5, y + 0.5).distance_squared_to(c) <= r * r:
				img.set_pixel(x, y, color_at.call(Vector2(x, y)))
