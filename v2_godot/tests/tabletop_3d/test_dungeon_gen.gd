extends "res://tests/lib/assertions.gd"

## Random dungeon levels: seeded and repeatable, every room reachable, doors on corridor mouths, nothing standing on a
## wall, party and monsters on open floor; LevelMap's picture, walls and maps[file].layout_3d round trip, and the
## 3D table building real floors from it.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_generate()
	_test_cave()
	_test_level_map()
	reset_sandbox()
	finish()


func _test_generate() -> void:
	section("generating")
	var a := DungeonGen.generate(30, 22, 7)
	var b := DungeonGen.generate(30, 22, 7)
	check(LevelMap.to_json(a) == LevelMap.to_json(b) and a["walls"] == b["walls"], "the same seed makes the same level")
	check(LevelMap.to_json(DungeonGen.generate(30, 22, 8)) != LevelMap.to_json(a), "another seed, another level")
	for seed_value in [1, 2, 3, 4, 5, 6, 7, 8]:
		var lv := DungeonGen.generate(36, 26, seed_value)
		var walls := {}
		for c: Vector2i in lv["walls"]:
			walls[c] = true
		check(lv["rooms"].size() >= 3, "seed %d: %d rooms" % [seed_value, lv["rooms"].size()])
		# flood from the party's room: every floor cell is reachable
		var start: Vector2i = lv["party_cells"][0]
		var seen := {start: true}
		var todo := [start]
		while not todo.is_empty():
			var c: Vector2i = todo.pop_back()
			for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var n := c + d
				if n.x >= 0 and n.y >= 0 and n.x < 36 and n.y < 26 and not walls.has(n) and not seen.has(n):
					seen[n] = true
					todo.append(n)
		check(seen.size() == lv["floors"].size(), "seed %d: every floor cell reachable (%d of %d)" % [seed_value, seen.size(), lv["floors"].size()])
		var bad := 0
		for f: Dictionary in lv["features"]:
			for c: Vector2i in f["cells"]:
				if walls.has(c):
					bad += 1
		for c: Vector2i in lv["party_cells"] + lv["monster_cells"]:
			if walls.has(c):
				bad += 1
		check(bad == 0, "seed %d: nothing on a wall" % seed_value)
		check(lv["party_cells"].size() == 5 and lv["monster_cells"].size() >= 4, "seed %d: a party start and monsters" % seed_value)
		var edge_open := false
		for x in 36:
			edge_open = edge_open or not walls.has(Vector2i(x, 0)) or not walls.has(Vector2i(x, 25))
		check(not edge_open, "seed %d: closed at the map's edge" % seed_value)


func _test_cave() -> void:
	section("caves")
	var a := DungeonGen.generate_cave(32, 24, 5)
	check(LevelMap.to_json(a) == LevelMap.to_json(DungeonGen.generate_cave(32, 24, 5)), "the same seed makes the same cave")
	for seed_value in [1, 2, 3, 4, 5, 6]:
		var lv := DungeonGen.generate_cave(32, 24, seed_value)
		var walls := {}
		for c: Vector2i in lv["walls"]:
			walls[c] = true
		var open: int = lv["floors"].size()
		check(lv["setting"] == "cave" and open >= 32 * 24 * 0.25 and open + walls.size() == 32 * 24,
			"seed %d: a cave of %d open cells" % [seed_value, open])
		var start: Vector2i = lv["party_cells"][0]
		var seen := {start: true}
		var todo := [start]
		while not todo.is_empty():
			var c: Vector2i = todo.pop_back()
			for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var n := c + d
				if not walls.has(n) and lv["floors"].has(n) and not seen.has(n):
					seen[n] = true
					todo.append(n)
		check(seen.size() == open, "seed %d: all of it connected" % seed_value)
		var bad := 0
		for f: Dictionary in lv["features"]:
			for c: Vector2i in f["cells"]:
				bad += 1 if walls.has(c) else 0
		for c: Vector2i in lv["party_cells"] + lv["monster_cells"]:
			bad += 1 if walls.has(c) else 0
		check(bad == 0 and lv["party_cells"].size() == 5 and lv["monster_cells"].size() == 4, "seed %d: party, lair, nothing on rock" % seed_value)
	var json := LevelMap.to_json(a)
	check(LevelMap.layout_of({"layout_3d": json})["setting"] == "cave", "the cave setting is saved with the layout")
	check(LevelMap.layout_of({"layout_3d": LevelMap.to_json(DungeonGen.generate(24, 18, 1))})["setting"] == "dungeon", "...a dungeon's too")


func _test_level_map() -> void:
	section("saved as a map")
	var dir := sandbox_abs("level_map").path_join("map_library/Generated")
	DirAccess.make_dir_recursive_absolute(dir)
	ConfigManager.write_json_atomic(dir.get_base_dir().path_join("config.json"), {"maps": {}})
	var lv := DungeonGen.generate(24, 18, 11)
	var made := LevelMap.create(dir, "Dungeon 11", lv, 16)
	check(made["ok"], "written (%s)" % made["error"])
	var path: String = made["path"]
	check(path.get_file() == "Dungeon 11 - 24x18.png" and GridGeometry.filename_dims(path.get_file()) == Vector2i(24, 18),
		"named with its grid")
	var img := Image.load_from_file(path)
	check(img != null and img.get_size() == Vector2i(24 * 16, 18 * 16), "the picture: 16 px per cell")
	var enc := ConfigManager.load_encounter(dir, path.get_file())
	check(enc.walls.size() == lv["walls"].size(), "its walls (%d)" % enc.walls.size())
	var entry := ConfigManager.get_map_entry(ConfigManager.adventure_dir_for(path), path.get_file())
	var cal := MapCalibration.from_saved(entry, Vector2(img.get_size()))
	check(not cal.is_empty() and int(cal["cols"]) == 24 and int(cal["rows"]) == 18 and is_equal_approx(float(cal["cell_px"]), 16.0),
		"its grid is saved, not left to the detector")
	var back := LevelMap.layout_of(entry)
	check(back["floors"].size() == lv["floors"].size() and back["features"].size() == lv["features"].size(),
		"maps[file].layout_3d reads back (%d floors, %d features)" % [back["floors"].size(), back["features"].size()])
	var kinds := {}
	for c: Vector2i in back["floors"]:
		kinds[back["floors"][c]] = true
	check(kinds.has("stone") and kinds.has("dirt"), "rooms of stone, corridors of earth")
	check(LevelMap.layout_of({}).is_empty() and LevelMap.layout_of({"layout_3d": "x"}).is_empty(), "none on other maps")
	lv["rendered"] = true
	check(not bool(back["rendered"]) and bool(LevelMap.layout_of({"layout_3d": LevelMap.to_json(lv)})["rendered"]),
		"a Blender render is marked in the layout")
	var plan := KitLayout.plan(enc.walls, back["features"], Vector2i(24, 18))
	check(not plan.is_empty(), "the kit plans its pieces from it (%d)" % plan.size())
