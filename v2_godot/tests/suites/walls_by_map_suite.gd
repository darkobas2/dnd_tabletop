extends RefCounted

## The tables after switching between two maps of one folder through the launcher: the 2D wall layer and fog
## occluders and the 3D wall blocks show each map's own walls; an accepted wall suggestion, Clear walls and a 3D
## ground stroke change only the open map. Run by tests/test_walls_by_map.gd.

const MAP_A := "Herb A - 32x22.jpg"
const MAP_B := "Herb B - 32x22.jpg"
const KEY := EncounterState.WALLS_BY_MAP

var t # the test script (assertions.gd)
var S: Node
var cfg_path: String


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	_setup()
	await _test_2d()
	await _test_3d()
	S.end_encounter()
	ConfigManager.base_dir_override = ""


func _setup() -> void:
	var base: String = t.sandbox_abs("wbm_scenes")
	var forest := base.path_join("map_library/Forest")
	cfg_path = forest.path_join("config.json")
	for f in [MAP_A, MAP_B]:
		t.copy_file(t.fixture_file("map_library/Forest/Witchs Herbgarden - 32x22.jpg"), forest.path_join(f))
	t.copy_file(t.fixture_file("map_library/config.json"), base.path_join("map_library/config.json"))
	var cfg: Dictionary = JsonCodec.parse(t.read_text(t.fixture_file("map_library/Forest/config.json")))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	ConfigManager.write_json_atomic(cfg_path, cfg)
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _saved() -> Dictionary:
	return JsonCodec.parse(t.read_text(cfg_path))["data"]


func _live(node: Node) -> int:
	return node.get_children().filter(func(c: Node) -> bool: return not c.is_queued_for_deletion()).size()


## Back to the launcher, Forest/[param file] selected and launched as the launch buttons do.
func _launch(file: String, three_d: bool) -> Node:
	S.goto_launcher()
	await _frames(4)
	var l := t.current_scene as LauncherUI
	if l == null or not l.select_map_file("Forest", file):
		t.check(false, "the launcher lists Forest/" + file)
		return null
	l._prepare_session()
	if three_d:
		S.goto_tabletop_3d()
	else:
		S.goto_tabletop_2d()
	await _frames(4)
	var scene: Node = t.current_scene
	for i in 600:
		if (scene is TabletopController and scene.map_decided) or (scene is Tabletop3DController and scene.board.map_loaded):
			break
		await t.process_frame
	for i in 900: # the grid detector runs on a worker
		if not S.is_calibrating():
			break
		await t.process_frame
	await _frames(2)
	return scene


func _test_2d() -> void:
	t.section("2D: each map of the folder shows its own walls")
	var t2 := await _launch(MAP_A, false) as TabletopController
	if t2 == null:
		return
	var enc: EncounterState = S.encounter
	t.check(enc.map_file == MAP_A and enc.walls.is_empty() and t2.wall_layer.walls.is_empty(), "A opens without walls")
	enc.paint_walls([Vector2i(3, 3), Vector2i(4, 3), Vector2i(4, 4)], true)
	await _frames(1)
	t.check(t2.wall_layer.walls.size() == 3 and _live(t2.fog._occluders) == 3, "A: the wall layer and the fog occluders show 3 walls")
	t2 = await _launch(MAP_B, false) as TabletopController
	enc = S.encounter
	t.check(enc.map_file == MAP_B and enc.walls.is_empty() and t2.wall_layer.walls.is_empty() and t2.wall_layer.outline_loops().is_empty()
		and _live(t2.fog._occluders) == 0, "B (same folder): no walls in the wall layer or the fog")
	var geo := enc.geometry
	var scores := PackedFloat32Array()
	scores.resize(geo.cols * geo.rows)
	for x in range(10, 16):
		scores[2 * geo.cols + x] = 1.0
	var panel: WallSuggestPanel = t2.hud.wall_suggest_panel
	panel.apply_result({"ok": true, "scores": scores, "cols": geo.cols, "rows": geo.rows, "notes": ""})
	var proposed := panel.proposed_cells()
	panel.accept()
	await _frames(1)
	t.check(proposed.size() == 6 and enc.walls.size() == 6 and t2.wall_layer.walls.size() == 6 and _live(t2.fog._occluders) == 6,
		"Suggest walls… Accept on B: 6 cells, shown in 2D and the fog")
	S.flush_save()
	var row := [[10, 2], [11, 2], [12, 2], [13, 2], [14, 2], [15, 2]]
	t.check_eq(_saved().get(KEY), {MAP_A: [[3, 3], [4, 3], [4, 4]], MAP_B: row}, "the file: one entry per map")
	t.check_eq(_saved().get("walls"), [], "V1's folder-wide list stays empty")
	t2 = await _launch(MAP_A, false) as TabletopController
	enc = S.encounter
	t.check(enc.walls.size() == 3 and t2.wall_layer.walls.size() == 3 and _live(t2.fog._occluders) == 3, "back on A: A's 3 walls")
	t2.hud.confirm_clear_walls()
	t2.hud.accept_dialog()
	await _frames(1)
	t.check(enc.walls.is_empty() and t2.wall_layer.walls.is_empty() and _live(t2.fog._occluders) == 0, "Clear walls… clears A")
	S.flush_save()
	t.check_eq(_saved().get(KEY), {MAP_A: [], MAP_B: row}, "A's entry is empty, B's untouched")


func _test_3d() -> void:
	t.section("3D: wall blocks per map; a ground stroke changes only the open map")
	var t3 := await _launch(MAP_B, true) as Tabletop3DController
	if t3 == null:
		return
	var enc: EncounterState = S.encounter
	t.check(enc.map_file == MAP_B and t3.walls.cell_count == 6, "B in 3D: its 6 wall blocks")
	t3.set_tool(&"walls")
	var p0 := t3.rig.unproject(Vector3(20.5, 0.0, 10.5))
	var p1 := t3.rig.unproject(Vector3(22.5, 0.0, 10.5))
	t3.pointer.pressed(MOUSE_BUTTON_LEFT, p0, false)
	t3.pointer.moved(p1, p1 - p0, false)
	t3.pointer.released(p1, false)
	t3.set_tool(&"select")
	await _frames(1)
	t.check(enc.walls.size() == 9 and t3.walls.cell_count == 9 and enc.has_wall(Vector2i(21, 10)), "a ground stroke painted 3 cells on B")
	t3 = await _launch(MAP_A, true) as Tabletop3DController
	t.check(S.encounter.map_file == MAP_A and S.encounter.walls.is_empty() and t3.walls.cell_count == 0, "A in 3D: no blocks")
	var b_walls: Array = _saved()[KEY][MAP_B]
	t.check(b_walls.size() == 9 and b_walls.has([21, 10]) and (_saved()[KEY][MAP_A] as Array).is_empty(), "the stroke was saved to B's entry only")
