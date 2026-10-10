extends "res://tests/lib/assertions.gd"

## Per-map walls (walls_by_map) next to V1's folder-wide "walls", with V1's own code on the files and V1's launcher
## rewrites; the 2D / 3D tables run in tests/suites/walls_by_map_suite.gd. Sandbox only.

const FIXTURE := "res://tests/data/v1_synthetic_config.json"
const PROBE := "res://tests/io/v1_config_probe.py"
const KEY := EncounterState.WALLS_BY_MAP
const COPY := EncounterState.WALLS_COPY
const MAP_A := "Keep A - 22x16.jpg"
const MAP_B := "Keep B - 22x16.jpg"
const MAP_C := "Keep C - 22x16.jpg"
const ROOT_A := "Root A - 22x16.jpg"
const ROOT_B := "Root B - 22x16.jpg"
const STILL := "Choked Courtyard.jpg"
const ANIMATED := "Choked Courtyard (animated).mp4"
const ANIMATED_2 := "Choked Courtyard (animated 2).mp4"
## The fixture's folder-wide walls (V1's list).
const LEGACY := [[5, 5], [5, 6], [6, 6], [12, 0]]

var _session: Node = null


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	_session = root.get_node_or_null("Session")
	var prev_settings: String = _session.settings_path
	var prev_recovery: String = RecoveryStore.base_dir
	_session.load_settings(sandbox_abs("settings.cfg"))
	RecoveryStore.base_dir = sandbox_abs("recovery")
	_test_isolation()
	_test_inherited()
	_test_explicit_empty()
	_test_v1_code()
	_test_concurrent_v1()
	_test_concurrent_v2()
	_test_poll()
	_test_recovery()
	_test_wrong_shapes()
	_test_dropped_key()
	_test_root_maps()
	_test_root_inherited()
	_test_v1_launcher()
	_test_erased_stroke()
	_test_without_map()
	_test_animated()
	await run_suite("res://tests/suites/walls_by_map_suite.gd")
	_session.load_settings(prev_settings)
	RecoveryStore.base_dir = prev_recovery
	reset_sandbox()
	finish()


## A map folder holding the V1 fixture, its "walls" replaced by [param walls] unless null, plus [param extra] keys.
func _folder(name: String, walls: Variant = null, extra: Dictionary = {}) -> String:
	var dir := sandbox_abs(name)
	var text := FileAccess.get_file_as_string(FIXTURE)
	if walls != null or not extra.is_empty():
		var cfg: Dictionary = JsonCodec.parse(text)["data"]
		if walls != null:
			cfg["walls"] = walls
		cfg.merge(extra, true)
		text = JsonCodec.stringify(cfg)
	write_text(dir.path_join("config.json"), text)
	return dir


## A map_library (empty adventure config) with a "Keep" map folder as _folder() builds it; returns the map folder.
func _library(name: String, walls: Variant = null, extra: Dictionary = {}) -> String:
	write_text(sandbox_abs(name).path_join("map_library/config.json"), "{\n    \"maps\": {}\n}")
	return _folder(name.path_join("map_library/Keep"), walls, extra)


func _text(dir: String) -> String:
	return read_text(dir.path_join("config.json"))


func _cfg(dir: String) -> Dictionary:
	var r := JsonCodec.parse(_text(dir))
	return r["data"] if r["ok"] and typeof(r["data"]) == TYPE_DICTIONARY else {}


## The exact text of a top-level value in a Python-format (indent 4) file, without the trailing comma.
func _top(text: String, key: String) -> String:
	var head := "\n    \"%s\": " % key
	var start := text.find(head)
	if start < 0:
		return ""
	start += head.length()
	var end := text.rfind("\n}")
	var next := text.find("\n    \"", start)
	if next >= 0 and next < end:
		end = next
	return text.substr(start, end - start).trim_suffix(",")


## Walls as the file writes them: [[gx, gy], ...] sorted by x, then y.
func _list(enc: EncounterState) -> Array:
	return enc.get_walls().map(func(c: Vector2i) -> Array: return [c.x, c.y])


func _sorted(cells: Array) -> Array:
	var out := cells.duplicate(true)
	out.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	return out


func _without(cells: Array, cell: Array) -> Array:
	return cells.filter(func(c: Array) -> bool: return c != cell)


func _first_pc(enc: EncounterState) -> CreatureState:
	for c in enc.creatures:
		if c.is_player and c.is_visible and not c.is_dead():
			return c
	return null


func _move(c: CreatureState, cell: Vector2i) -> Dictionary:
	return {"type": "token_move", "id": c.id, "gx": cell.x, "gy": cell.y}


## V1's viewer save: read the file, replace its "walls" list, write it back (unknown keys kept), V1 format.
func _v1_writes_walls(dir: String, walls: Array) -> void:
	var cfg := _cfg(dir)
	cfg["walls"] = walls
	write_text(dir.path_join("config.json"), JsonCodec.stringify(cfg))


## A base folder whose map_library holds ROOT_A and ROOT_B directly (its config.json = the V1 fixture with their maps
## entries) and Keep/MAP_A; ConfigManager.base_dir_override points at the base (the caller resets it). Returns
## map_library.
func _root_library(name: String) -> String:
	var base := sandbox_abs(name)
	var lib := base.path_join("map_library")
	var cfg: Dictionary = JsonCodec.parse(FileAccess.get_file_as_string(FIXTURE))["data"]
	for f: String in [ROOT_A, ROOT_B, MAP_A]:
		cfg["maps"][f] = {"w": 22, "h": 16, "scale": 1.0, "scan_data": {}}
	write_text(lib.path_join("config.json"), JsonCodec.stringify(cfg))
	for f: String in [ROOT_A, ROOT_B, "Keep".path_join(MAP_A)]:
		write_text(lib.path_join(f), "x")
	ConfigManager.base_dir_override = base
	return lib


## What V1's launcher writes on every launch from a folder it lists (LauncherWindow._auto_save_config): maps (w, h,
## scale, scan_data), tokens, player_sprites and the creatures; every other key is dropped.
func _launcher_rewrite(dir: String) -> void:
	var cfg := _cfg(dir)
	var maps := {}
	for k: Variant in cfg["maps"]:
		var m: Dictionary = cfg["maps"][k]
		maps[k] = {"w": m["w"], "h": m["h"], "scale": m["scale"], "scan_data": m.get("scan_data", {})}
	var out := {"maps": maps, "tokens": cfg["tokens"], "player_sprites": cfg["player_sprites"]}
	if cfg.has("creatures"):
		out["creatures"] = cfg["creatures"]
	write_text(dir.path_join("config.json"), JsonCodec.stringify(out))


## maps[file].scan_data.v2_walls in [param dir]'s config.json, or null.
func _copy_of(dir: String, file: String) -> Variant:
	var maps: Dictionary = _cfg(dir).get("maps", {})
	var entry: Dictionary = maps.get(file, {})
	var scan: Dictionary = entry.get("scan_data", {})
	return scan.get(COPY)


func _test_isolation() -> void:
	section("isolation: each map of a folder has its own walls")
	var folder := _library("iso", [])
	var before := _text(folder)
	check_eq(_session.start_encounter(folder.path_join(MAP_A), Vector2i.ZERO), OK, "map A opens")
	var a: EncounterState = _session.encounter
	var pc := _first_pc(a)
	var wall := pc.position + Vector2i(2, 0)
	check(a.walls.is_empty() and a.map_file == MAP_A and pc != null, "A starts without walls")
	a.paint_walls([wall, wall + Vector2i(0, 1)], true)
	var pf: TabletopPathfinder = _session.make_pathfinder(pc.id)
	pf.compute(pc.position, 60)
	var refused := PlayerViewState.validate_move(a, _move(pc, wall))
	check(pf.cost_to(wall) == -1 and not refused["ok"] and str(refused["error"]).contains("wall"),
		"on A the wall blocks the pathfinder and a player's move")
	check_eq(_session.flush_save(), OK, "saved")
	check_eq(_cfg(folder).get(KEY), {MAP_A: [[wall.x, wall.y], [wall.x, wall.y + 1]]}, "the stroke went to walls_by_map[A]")
	check_eq(_top(_text(folder), "walls"), _top(before, "walls"), "V1's \"walls\" is byte-identical")
	check_eq(_session.start_encounter(folder.path_join(MAP_B), Vector2i.ZERO), OK, "map B of the same folder opens")
	var b: EncounterState = _session.encounter
	var pc_b := b.get_creature(pc.id)
	pf = _session.make_pathfinder(pc.id)
	pf.compute(pc_b.position, 60)
	check(b.walls.is_empty() and not b.has_wall(wall), "B shows no walls")
	check(pf.cost_to(wall) == 10 and PlayerViewState.validate_move(b, _move(pc_b, wall))["ok"],
		"on B the cell is free for the pathfinder and the player view")
	b.paint_walls([Vector2i(1, 1)], true)
	check_eq(_session.start_encounter(folder.path_join(MAP_A), Vector2i.ZERO), OK, "back to A (B is saved on the way)")
	a = _session.encounter
	check_eq(_list(a), [[wall.x, wall.y], [wall.x, wall.y + 1]], "A shows A's walls again")
	check_eq(_cfg(folder).get(KEY), {MAP_A: [[wall.x, wall.y], [wall.x, wall.y + 1]], MAP_B: [[1, 1]]}, "each map has its own entry")
	_session.end_encounter()


func _test_inherited() -> void:
	section("a map without an entry shows V1's folder-wide walls; its first stroke seeds its own entry")
	var folder := _library("inh")
	var original := _text(folder)
	var orig_cfg := _cfg(folder)
	_session.start_encounter(folder.path_join(MAP_A), Vector2i.ZERO)
	var a: EncounterState = _session.encounter
	check_eq(_list(a), LEGACY, "A shows the walls V1 painted for the folder")
	a.damage(_first_pc(a).id, 1)
	_session.flush_save()
	check(not _cfg(folder).has(KEY), "a save without a wall stroke writes no entry (A keeps following V1's list)")
	a.paint_walls([Vector2i(1, 1)], true)
	_session.flush_save()
	var a_walls := _sorted(LEGACY + [[1, 1]])
	check_eq(_cfg(folder).get(KEY), {MAP_A: a_walls}, "the first stroke on A: its entry = the walls shown + the stroke")
	check_eq(_top(_text(folder), "walls"), _top(original, "walls"), "V1's \"walls\" is byte-identical")
	_session.start_encounter(folder.path_join(MAP_B), Vector2i.ZERO)
	var b: EncounterState = _session.encounter
	check_eq(_list(b), LEGACY, "B still shows V1's walls")
	b.paint_walls([Vector2i(5, 5)], false)
	_session.start_encounter(folder.path_join(MAP_C), Vector2i.ZERO)
	check_eq(_list(_session.encounter), LEGACY, "C (no entry) still shows V1's walls")
	check_eq(_cfg(folder)[KEY][MAP_B], _without(LEGACY, [5, 5]), "erasing an inherited cell on B seeds B's entry without it")
	_session.start_encounter(folder.path_join(MAP_A), Vector2i.ZERO)
	check_eq(_list(_session.encounter), a_walls, "A reopens with its own walls")
	_session.end_encounter()
	var out := _cfg(folder)
	var same := true
	for k: Variant in orig_cfg:
		if not k in ["creatures", "combat_log"]:
			same = same and deep_diff(out[k], orig_cfg[k]).is_empty()
	check(same and _top(_text(folder), "walls") == _top(original, "walls"), "every V1 key except the damaged creature is untouched")


func _test_explicit_empty() -> void:
	section("an explicit empty entry means no walls on that map")
	var folder := _library("empty", null, {KEY: {MAP_A: []}})
	var original := _text(folder)
	_session.start_encounter(folder.path_join(MAP_A), Vector2i.ZERO)
	check(_session.encounter.walls.is_empty(), "A's empty entry: no walls (V1's list is not inherited)")
	_session.start_encounter(folder.path_join(MAP_B), Vector2i.ZERO)
	var b: EncounterState = _session.encounter
	check_eq(_list(b), LEGACY, "B (no entry) shows V1's walls")
	check_eq(b.clear_walls(), 4, "Clear walls on B")
	_session.start_encounter(folder.path_join(MAP_B), Vector2i.ZERO)
	check(_session.encounter.walls.is_empty(), "B reopens without walls")
	check_eq(_cfg(folder)[KEY], {MAP_A: [], MAP_B: []}, "B's entry is an explicit empty list")
	check_eq(_top(_text(folder), "walls"), _top(original, "walls"), "V1's \"walls\" is byte-identical")
	_session.end_encounter()


## V1's code next to the project (or DND_V1_ROOT); "" when absent.
func _v1_root() -> String:
	var v1_dir := OS.get_environment("DND_V1_ROOT")
	if v1_dir == "":
		v1_dir = ProjectSettings.globalize_path("res://").rstrip("/").get_base_dir()
	for f in ["main.py", "viewer/viewer_2d.py", "core/game_state.py"]:
		if not FileAccess.file_exists(v1_dir.path_join(f)):
			return ""
	return v1_dir


## tests/io/v1_config_probe.py with V1's root and [param args]: {creatures, effects, walls, keys}, {} on failure.
func _run_v1(v1_dir: String, args: Array) -> Dictionary:
	var argv := PackedStringArray(["-B", ProjectSettings.globalize_path(PROBE), v1_dir])
	for a: Variant in args:
		argv.append(str(a))
	var out := []
	var code := OS.execute("python3", argv, out, true)
	var lines := str(out[0] if out.size() > 0 else "").strip_edges().split("\n")
	var parsed := JsonCodec.parse(lines[-1])
	if code != 0 or not parsed["ok"] or typeof(parsed["data"]) != TYPE_DICTIONARY:
		print("  v1 probe (exit %d): %s" % [code, str(out).left(400)])
		return {}
	return parsed["data"]


## V1's loader on [param dir] (after its viewer save of [param save_walls] when given).
func _v1_probe(v1_dir: String, dir: String, save_walls: Variant = null) -> Dictionary:
	return _run_v1(v1_dir, [dir] if save_walls == null else [dir, JSON.stringify(save_walls)])


## V1's launcher rewrite of the folder config [param lib] (a direct subfolder of the base) with [param map] selected,
## then V1's loader on it.
func _v1_launcher(v1_dir: String, lib: String, map: String) -> Dictionary:
	return _run_v1(v1_dir, ["--launcher", lib.get_base_dir(), lib.get_file(), map])


func _test_v1_code() -> void:
	section("V1's own loader and viewer save on a file with walls_by_map")
	var v1_dir := _v1_root()
	if v1_dir == "":
		skip("V1's code is not next to the project (set DND_V1_ROOT to V1's folder): its loader and viewer save did not run")
		return
	var dir := _folder("v1code", null, {KEY: {MAP_A: [[1, 1], [2, 1]], MAP_B: []}})
	var a := ConfigManager.load_encounter(dir, MAP_A)
	a.paint_walls([Vector2i(3, 1)], true)
	check_eq(ConfigManager.save_encounter(a), OK, "V2 saved a stroke on A")
	var r := _v1_probe(v1_dir, dir)
	check(not r.is_empty() and int(r["creatures"]) == 6 and int(r["effects"]) == 4, "V1's loader reads the file (6 creatures, 4 effects): " + str(r))
	check_eq(r.get("walls"), LEGACY, "V1's viewer loads its own folder-wide walls")
	var by_map := _top(_text(dir), KEY)
	var v1_walls := _sorted(LEGACY + [[9, 9]])
	r = _v1_probe(v1_dir, dir, v1_walls)
	check_eq(r.get("walls"), v1_walls, "V1's viewer saved a wall edit")
	check(by_map != "" and _top(_text(dir), KEY) == by_map, "V1's read-modify-write save keeps walls_by_map byte-identical")
	var res := ConfigManager.check_external(a)
	check(int(res.get("walls_changed", 0)) == 0 and _list(a) == [[1, 1], [2, 1], [3, 1]], "A keeps its own walls after V1's save")
	check_eq(_list(ConfigManager.load_encounter(dir, MAP_C)), v1_walls, "a map without an entry shows V1's new list")
	check(ConfigManager.load_encounter(dir, MAP_B).walls.is_empty(), "B's empty entry stays empty")


func _test_concurrent_v1() -> void:
	section("merge-on-save while V1 edits its folder-wide walls")
	var dir := _folder("cv1", null, {KEY: {MAP_A: [[1, 1]]}})
	var a := ConfigManager.load_encounter(dir, MAP_A)
	var b := ConfigManager.load_encounter(dir, MAP_B)
	a.paint_walls([Vector2i(2, 2)], true)
	b.paint_walls([Vector2i(3, 3)], true)
	b.paint_walls([Vector2i(6, 6)], false)
	_v1_writes_walls(dir, [[5, 5], [5, 6], [9, 9], [12, 0]]) # V1 erased (6, 6) and painted (9, 9)
	var v1_text := _top(_text(dir), "walls")
	check_eq(ConfigManager.save_encounter(a), OK, "A saved")
	check_eq(_cfg(dir)[KEY][MAP_A], [[1, 1], [2, 2]], "A's entry: its walls + its stroke (V1's list is not A's)")
	check(_top(_text(dir), "walls") == v1_text and not a.has_wall(Vector2i(9, 9)), "V1's new list is kept byte for byte and not shown on A")
	check_eq(ConfigManager.save_encounter(b), OK, "B saved")
	check_eq(_cfg(dir)[KEY][MAP_B], [[3, 3], [5, 5], [5, 6], [9, 9], [12, 0]],
		"B's first stroke seeds its entry from V1's current list ((9, 9) pulled, (6, 6) gone) plus B's strokes")
	check(b.has_wall(Vector2i(9, 9)) and not b.has_wall(Vector2i(6, 6)) and _top(_text(dir), "walls") == v1_text,
		"B's live walls follow; V1's list still untouched")


func _test_concurrent_v2() -> void:
	section("merge-on-save with another map's entry and another V2 on the same map")
	var dir := _folder("cv2", [])
	var a := ConfigManager.load_encounter(dir, MAP_A)
	var b := ConfigManager.load_encounter(dir, MAP_B)
	a.paint_walls([Vector2i(1, 1)], true)
	b.paint_walls([Vector2i(2, 2)], true)
	check_eq(ConfigManager.save_encounter(b), OK, "B saved first")
	check_eq(ConfigManager.save_encounter(a), OK, "A saved")
	check_eq(_cfg(dir)[KEY], {MAP_B: [[2, 2]], MAP_A: [[1, 1]]}, "A's save keeps B's entry")
	var b_seen := [0]
	b.walls_changed.connect(func() -> void: b_seen[0] += 1)
	check(int(ConfigManager.check_external(b).get("walls_changed", 0)) == 0 and _list(b) == [[2, 2]] and b_seen[0] == 0,
		"B's poll after A's save changes nothing on B")
	var a2 := ConfigManager.load_encounter(dir, MAP_A)
	a2.paint_walls([Vector2i(3, 3)], true)
	check_eq(ConfigManager.save_encounter(a2), OK, "another V2 on A saved a stroke")
	var a_seen := [0]
	a.walls_changed.connect(func() -> void: a_seen[0] += 1)
	var res := ConfigManager.check_external(a)
	check(int(res.get("walls_changed", 0)) == 1 and a.has_wall(Vector2i(3, 3)) and a_seen[0] == 1 and not a.has_pending_changes(),
		"the poll pulls it into A (walls_changed, nothing journaled)")
	a.paint_walls([Vector2i(1, 1)], false)
	a2.paint_walls([Vector2i(4, 4)], true)
	ConfigManager.save_encounter(a2)
	check_eq(ConfigManager.save_encounter(a), OK, "A saved its erase")
	check_eq(_cfg(dir)[KEY], {MAP_B: [[2, 2]], MAP_A: [[3, 3], [4, 4]]}, "A's entry merged cell by cell; B's untouched")
	check(_list(a) == [[3, 3], [4, 4]] and _cfg(dir)["walls"] == [], "A's live walls match; V1's empty list stays empty")


func _test_poll() -> void:
	section("the external poll follows V1's list only on maps without their own entry")
	var dir := _folder("poll", null, {KEY: {MAP_A: [[1, 1]]}})
	var a := ConfigManager.load_encounter(dir, MAP_A)
	var b := ConfigManager.load_encounter(dir, MAP_B)
	_v1_writes_walls(dir, _sorted(LEGACY + [[9, 9]]))
	check(int(ConfigManager.check_external(a).get("walls_changed", 0)) == 0 and _list(a) == [[1, 1]], "A (own entry): V1's change is not pulled")
	var seen := [0]
	b.walls_changed.connect(func() -> void: seen[0] += 1)
	var res := ConfigManager.check_external(b)
	check(int(res.get("walls_changed", 0)) == 1 and b.has_wall(Vector2i(9, 9)) and seen[0] == 1 and not b.has_pending_changes(),
		"B (inheriting): V1's new wall is pulled, nothing journaled")
	check(str(b.log.get_entries()[-1]["text"]).contains("1 wall cell"), "the pull is logged")
	b.damage(_first_pc(b).id, 1)
	check(ConfigManager.save_encounter(b) == OK and not (_cfg(dir)[KEY] as Dictionary).has(MAP_B), "B's next save writes no entry for it")


func _test_recovery() -> void:
	section("recovery copies hold the map's walls")
	var folder := _library("rec")
	_session.start_encounter(folder.path_join(MAP_A), Vector2i.ZERO)
	var a: EncounterState = _session.encounter
	a.paint_walls([Vector2i(1, 1)], true)
	var copy: String = _session.write_recovery_copy()
	var r := RecoveryStore.read(copy)
	var a_walls := _sorted(LEGACY + [[1, 1]])
	check(r["ok"] and r["data"].get(KEY) == {MAP_A: a_walls} and r["data"]["walls"] == LEGACY,
		"the copy holds A's walls in walls_by_map and V1's list as it was")
	_session.end_encounter(true)
	check(not _cfg(folder).has(KEY), "discarded: nothing written")
	check_eq(_session.restore_recovery(copy, folder), OK, "restored")
	_session.start_encounter(folder.path_join(MAP_A), Vector2i.ZERO)
	check_eq(_list(_session.encounter), a_walls, "A reopens with the recovered walls")
	_session.start_encounter(folder.path_join(MAP_B), Vector2i.ZERO)
	var b: EncounterState = _session.encounter
	b.damage(_first_pc(b).id, 1)
	var copy_b := RecoveryStore.read(_session.write_recovery_copy())
	check(_list(b) == LEGACY and not (copy_b["data"][KEY] as Dictionary).has(MAP_B), "a map still showing V1's list gets no entry in its copy")
	_session.end_encounter()


func _test_wrong_shapes() -> void:
	section("a wrong-shaped walls_by_map is refused, never normalized")
	var dir := _folder("shape", null, {KEY: [[1, 1]]})
	var md5 := FileAccess.get_md5(dir.path_join("config.json"))
	var a := ConfigManager.load_encounter(dir, MAP_A)
	check(a.load_error.contains(KEY) and not a.can_save(), "walls_by_map as a list -> read-only: " + a.load_error)
	a.paint_walls([Vector2i(2, 2)], true)
	check(ConfigManager.save_encounter(a) == ERR_FILE_CORRUPT and FileAccess.get_md5(dir.path_join("config.json")) == md5, "saving is refused, the file is untouched")
	var dir2 := _folder("shape2", null, {KEY: {MAP_A: "junk", MAP_B: [[1.9, 2], "x", [3]]}})
	var a2 := ConfigManager.load_encounter(dir2, MAP_A)
	check(a2.load_error.contains(MAP_A) and not a2.can_save(), "A's entry is not a list -> A opens read-only: " + a2.load_error)
	var b := ConfigManager.load_encounter(dir2, MAP_B)
	check(b.load_error == "" and _list(b) == [[1, 2]], "B opens; its entry is read with V1's wall rules (truncated, junk skipped)")
	b.paint_walls([Vector2i(4, 4)], true)
	check_eq(ConfigManager.save_encounter(b), OK, "B saves")
	check(_cfg(dir2)[KEY][MAP_A] == "junk" and _cfg(dir2)[KEY][MAP_B] == [[1, 2], [4, 4]], "A's junk is kept verbatim, B's entry rewritten")
	var bad := _cfg(dir2)
	bad[KEY] = {MAP_B: {"x": 1}}
	ConfigManager.write_json_atomic(dir2.path_join("config.json"), bad)
	var md5b := FileAccess.get_md5(dir2.path_join("config.json"))
	b.paint_walls([Vector2i(5, 5)], true)
	check(ConfigManager.save_encounter(b) == ERR_INVALID_DATA and FileAccess.get_md5(dir2.path_join("config.json")) == md5b and b.has_pending_changes(),
		"B's entry turned wrong-shaped meanwhile: ERR_INVALID_DATA, untouched, the stroke stays pending")
	check(ConfigManager.check_external(b).is_empty() and b.has_wall(Vector2i(5, 5)), "the poll skips the wrong-shaped file")


func _test_dropped_key() -> void:
	section("a rewrite that drops walls_by_map, V1's walls and the effects (V1's launcher) loses nothing")
	var dir := _folder("dropped", null, {KEY: {MAP_A: [[1, 1]]}})
	var a := ConfigManager.load_encounter(dir, MAP_A)
	var b := ConfigManager.load_encounter(dir, MAP_B)
	var c := ConfigManager.load_encounter(dir, MAP_C)
	_launcher_rewrite(dir)
	check(int(ConfigManager.check_external(a).get("walls_changed", 0)) == 0 and _list(a) == [[1, 1]] and a.journal()["restore"],
		"A keeps its walls; writing them back is pending")
	check(int(ConfigManager.check_external(b).get("walls_changed", 0)) == 0 and _list(b) == LEGACY and b.journal()["restore"],
		"B keeps the walls it shows (V1's list); writing them back is pending")
	check_eq(ConfigManager.save_encounter(a), OK, "A saves with no other change")
	check(_cfg(dir).get(KEY) == {MAP_A: [[1, 1]]} and (_cfg(dir).get("effects", []) as Array).size() == 4 and not a.has_pending_changes(),
		"A's entry and the effects are written back")
	check_eq(ConfigManager.save_encounter(b), OK, "B saves")
	var cfg := _cfg(dir)
	check(cfg.get("walls") == LEGACY and cfg[KEY] == {MAP_A: [[1, 1]]}, "B writes V1's list back and gets no entry: it keeps following V1's list")
	check(int(ConfigManager.check_external(c).get("walls_changed", 0)) == 0 and _list(c) == LEGACY and not c.has_pending_changes(),
		"C (inheriting too) sees V1's list again; nothing to restore")


func _test_root_maps() -> void:
	section("maps directly in map_library: V1's launcher rewrites their config.json")
	var lib := _root_library("root")
	var original := _text(lib)
	var odd_map: Variant = _cfg(lib)["maps"]["Odd Map.jpg"]
	check_eq(_session.start_encounter(lib.path_join(ROOT_A), Vector2i.ZERO), OK, "Root A opens")
	var a: EncounterState = _session.encounter
	check(a.mirror_walls and not ConfigManager.load_encounter(lib.path_join("Keep"), MAP_A).mirror_walls,
		"its walls are mirrored into maps[file].scan_data (Keep's maps have their own config.json: no)")
	a.paint_walls([Vector2i(1, 1)], true)
	_session.flush_save()
	var a_walls := _sorted(LEGACY + [[1, 1]])
	check(_cfg(lib).get(KEY) == {ROOT_A: a_walls} and _copy_of(lib, ROOT_A) == a_walls, "the stroke went to walls_by_map[A] and its copy")
	check(_top(_text(lib), "walls") == _top(original, "walls") and _cfg(lib)["maps"]["Odd Map.jpg"] == odd_map,
		"V1's walls and the other maps entries are untouched")
	_session.start_encounter(lib.path_join(ROOT_B), Vector2i.ZERO)
	_session.encounter.paint_walls([Vector2i(2, 2)], true)
	_session.start_encounter(lib.path_join(ROOT_A), Vector2i.ZERO)
	a = _session.encounter
	var b_walls := _sorted(LEGACY + [[2, 2]])
	_launcher_rewrite(lib)
	var c := _cfg(lib)
	check(not c.has(KEY) and not c.has("effects") and not c.has("walls") and _copy_of(lib, ROOT_B) == b_walls,
		"a V1 launch rewrote the file: walls_by_map, V1's walls and the effects are gone, the copies are kept")
	_session.check_external_now()
	check(_list(a) == a_walls and _session.is_dirty() and a.journal()["restore"], "the poll keeps A's walls and schedules a save that restores them")
	var copy: Dictionary = RecoveryStore.read(_session.write_recovery_copy())["data"]
	check(copy.get(KEY) == {ROOT_A: a_walls} and copy["maps"][ROOT_A]["scan_data"].get(COPY) == a_walls and (copy["effects"] as Array).size() == 4,
		"a recovery copy holds A's entry, its copy and the effects")
	check_eq(_session.end_encounter(), OK, "A closes without any other change")
	c = _cfg(lib)
	check(c.get(KEY) == {ROOT_A: a_walls} and _copy_of(lib, ROOT_A) == a_walls, "A's entry is written back")
	check((c.get("effects", []) as Array).size() == 4 and not (c.get("combat_log", []) as Array).is_empty(), "so are the effects and the combat log")
	var md5 := FileAccess.get_md5(lib.path_join("config.json"))
	_session.start_encounter(lib.path_join(ROOT_B), Vector2i.ZERO)
	var b: EncounterState = _session.encounter
	check(_list(b) == b_walls and not _session.is_dirty() and FileAccess.get_md5(lib.path_join("config.json")) == md5,
		"B (closed during the rewrite) reopens with its walls from the copy; opening writes nothing")
	b.damage(_first_pc(b).id, 1)
	_session.flush_save()
	check_eq(_cfg(lib).get(KEY), {ROOT_A: a_walls, ROOT_B: b_walls}, "B's next save writes its entry back")
	var cfg := _cfg(lib)
	(cfg["creatures"][0] as Dictionary)["notes"] = "edited in V1"
	write_text(lib.path_join("config.json"), JsonCodec.stringify(cfg))
	check(int(_session.check_external_now().get("creatures_changed", 0)) == 1 and not _session.is_dirty(),
		"an ordinary change by another program is pulled and schedules nothing")
	_session.end_encounter()
	ConfigManager.base_dir_override = ""


func _test_root_inherited() -> void:
	section("V1's launcher drops V1's \"walls\" while a map directly in map_library shows them")
	var lib := _root_library("rootinh")
	_session.start_encounter(lib.path_join(ROOT_A), Vector2i.ZERO)
	var a: EncounterState = _session.encounter
	check_eq(_list(a), LEGACY, "A inherits V1's walls")
	_launcher_rewrite(lib)
	_session.check_external_now()
	check(_list(a) == LEGACY and _session.is_dirty(), "the poll keeps them and schedules their restore")
	_session.flush_save()
	var c := _cfg(lib)
	check(c.get("walls") == LEGACY and not c.has(KEY) and _copy_of(lib, ROOT_A) == null,
		"the save writes V1's list back; A gets no entry or copy (it keeps following V1's list)")
	_session.start_encounter(lib.path_join(ROOT_B), Vector2i.ZERO)
	var b: EncounterState = _session.encounter
	check_eq(_list(b), LEGACY, "B (inheriting) shows them")
	_launcher_rewrite(lib)
	b.paint_walls([Vector2i(1, 1)], true)
	_session.flush_save()
	c = _cfg(lib)
	var b_walls := _sorted(LEGACY + [[1, 1]])
	check(c.get("walls") == LEGACY and c.get(KEY) == {ROOT_B: b_walls} and _copy_of(lib, ROOT_B) == b_walls,
		"a first stroke meanwhile: V1's list is written back and B's own entry and copy are seeded from it")
	_session.end_encounter()
	ConfigManager.base_dir_override = ""


func _test_v1_launcher() -> void:
	section("V1's own launcher rewrite of map_library/config.json")
	var v1_dir := _v1_root()
	if v1_dir == "":
		skip("V1's code is not next to the project (set DND_V1_ROOT to V1's folder): its launcher rewrite did not run")
		return
	var lib := _root_library("v1launch")
	_session.start_encounter(lib.path_join(ROOT_A), Vector2i.ZERO)
	_session.encounter.paint_walls([Vector2i(1, 1)], true)
	_session.start_encounter(lib.path_join(ROOT_B), Vector2i.ZERO)
	var b: EncounterState = _session.encounter
	var a_walls := _sorted(LEGACY + [[1, 1]])
	var r := _v1_launcher(v1_dir, lib, MAP_A)
	check(r.get("keys") == ["maps", "tokens", "player_sprites", "creatures"] and _copy_of(lib, ROOT_A) == a_walls,
		"V1 launching a map of map_library keeps only maps / tokens / player_sprites / creatures and passes the copy through: %s" % str(r.get("keys")))
	_session.check_external_now()
	check(_list(b) == LEGACY and _session.is_dirty(), "B keeps showing V1's list; its restore is scheduled")
	check_eq(_session.end_encounter(), OK, "B closes")
	r = _v1_probe(v1_dir, lib)
	check(int(r.get("creatures", 0)) == 6 and int(r.get("effects", 0)) == 4 and r.get("walls") == LEGACY,
		"V1 reads the restored file: its creatures, effects and walls: %s" % str(r))
	_session.start_encounter(lib.path_join(ROOT_A), Vector2i.ZERO)
	check_eq(_list(_session.encounter), a_walls, "A reopens with its walls from the copy")
	_session.end_encounter()
	ConfigManager.base_dir_override = ""


func _test_erased_stroke() -> void:
	section("a stroke erased again")
	var dir := _folder("undo")
	var b := ConfigManager.load_encounter(dir, MAP_B)
	b.paint_walls([Vector2i(1, 1), Vector2i(2, 1)], true)
	b.paint_walls([Vector2i(1, 1), Vector2i(2, 1)], false)
	var j: Dictionary = b.journal()["walls"]
	check((j["added"] as Array).is_empty() and (j["removed"] as Array).is_empty() and _list(b) == LEGACY, "leaves no wall change")
	b.damage(_first_pc(b).id, 1)
	ConfigManager.save_encounter(b)
	check(not _cfg(dir).has(KEY), "so B keeps following V1's list (no entry written)")
	var a := ConfigManager.load_encounter(dir, MAP_A)
	a.paint_walls([Vector2i(1, 1)], true)
	ConfigManager.save_encounter(a)
	a.paint_walls([Vector2i(1, 1)], false)
	ConfigManager.save_encounter(a)
	check(_cfg(dir)[KEY] == {MAP_A: LEGACY} and _list(ConfigManager.load_encounter(dir, MAP_A)) == LEGACY,
		"a saved stroke erased again: A's entry is back to the walls it showed")


func _test_without_map() -> void:
	section("an encounter read without a map file uses V1's folder-wide list")
	var dir := _folder("nomap", null, {KEY: {MAP_A: [[1, 1]]}})
	var enc := ConfigManager.load_encounter(dir)
	check_eq(_list(enc), LEGACY, "the folder-wide walls")
	enc.paint_walls([Vector2i(9, 9)], true)
	ConfigManager.save_encounter(enc)
	check(_cfg(dir)["walls"] == _sorted(LEGACY + [[9, 9]]) and _cfg(dir)[KEY] == {MAP_A: [[1, 1]]}, "its strokes go to V1's list; the per-map entries stay")


func _test_animated() -> void:
	section("an animated version of a map (Animate) shows the walls of its image until it has its own")
	check(EncounterState.animated_stem(ANIMATED) == "Choked Courtyard" and EncounterState.animated_stem(ANIMATED_2) == "Choked Courtyard"
		and EncounterState.animated_stem(STILL) == "" and EncounterState.animated_stem("Choked Courtyard (animated).poster.jpg") == "",
		"'<stem> (animated[ N]).mp4' is the animated version of '<stem>.<ext>'")
	var folder := _library("anim", [[9, 9]])
	_session.start_encounter(folder.path_join(STILL), Vector2i.ZERO)
	var pc := _first_pc(_session.encounter)
	var wall := pc.position + Vector2i(2, 0)
	_session.encounter.paint_walls([wall], true)
	var still_walls := _sorted([[9, 9], [wall.x, wall.y]])
	_session.start_encounter(folder.path_join(ANIMATED), Vector2i.ZERO)
	var anim: EncounterState = _session.encounter
	check(_list(anim) == still_walls and not (_cfg(folder)[KEY] as Dictionary).has(ANIMATED), "the animated map shows the image's walls (no entry of its own)")
	var pc_anim := anim.get_creature(pc.id)
	var pf: TabletopPathfinder = _session.make_pathfinder(pc.id)
	pf.compute(pc_anim.position, 60)
	check(pf.cost_to(wall) == -1 and not PlayerViewState.validate_move(anim, _move(pc_anim, wall))["ok"],
		"they block the pathfinder and a player's move there")
	var other := ConfigManager.load_encounter(folder, STILL)
	other.paint_walls([Vector2i(3, 3)], true)
	ConfigManager.save_encounter(other)
	_session.check_external_now()
	check(anim.has_wall(Vector2i(3, 3)) and not _session.is_dirty(), "the poll follows the image's walls")
	anim.paint_walls([Vector2i(4, 4)], true)
	_session.start_encounter(folder.path_join(ANIMATED_2), Vector2i.ZERO)
	var with_33 := _sorted(still_walls + [[3, 3]])
	check(_cfg(folder)[KEY].get(ANIMATED) == _sorted(with_33 + [[4, 4]]) and _list(_session.encounter) == with_33,
		"its first stroke gives it its own entry seeded from the image's walls; the second animated version shows the image's")
	_session.start_encounter(folder.path_join(STILL), Vector2i.ZERO)
	_session.encounter.paint_walls([Vector2i(9, 9)], false)
	_session.start_encounter(folder.path_join(ANIMATED), Vector2i.ZERO)
	check(_session.encounter.has_wall(Vector2i(9, 9)), "with its own entry it no longer follows the image")
	_session.start_encounter(folder.path_join("Other (animated).mp4"), Vector2i.ZERO)
	check_eq(_list(_session.encounter), [[9, 9]], "an animated map whose image has no entry shows V1's list")
	_session.end_encounter()
