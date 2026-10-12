extends RefCounted

## The 3D trees on the 3D table (sandbox copy of the Forest fixture): planted on the canopies and on by default,
## never on walls, the same forest wherever the creatures stand, crowns over a standee fade while it is dragged, the
## ⋯ toggle remembered per map in scan_data.v2_3d (V1 keys kept), off by default on an interior.

const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"
const VAULT_FILE := "Vault - 20x14.png"

var t # the test script (assertions.gd)
var S: Node
var base: String
var lib: String
var t3: Tabletop3DController


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	_setup_fixture()
	S.start_encounter(lib.path_join("Forest/" + MAP_FILE), Vector2i.ZERO)
	await _open_3d()
	if t3 == null:
		t.check(false, "the 3D table opens")
		return
	_test_planted()
	await _test_fade_and_drag()
	await _test_walls()
	await _test_toggle()
	await _test_same_forest()
	await _test_interior()
	ConfigManager.base_dir_override = ""
	S.end_encounter()


func _setup_fixture() -> void:
	base = t.sandbox_abs("trees_3d")
	lib = base.path_join("map_library")
	t.copy_file(t.fixture_file("map_library/Forest/" + MAP_FILE), lib.path_join("Forest/" + MAP_FILE))
	t.copy_file(t.fixture_file("map_library/Forest/config.json"), lib.path_join("Forest/config.json"))
	t.copy_file(t.fixture_file("map_library/config.json"), lib.path_join("config.json"))
	var adv: Dictionary = JsonCodec.parse(t.read_text(lib.path_join("config.json")))["data"]
	adv["maps"][MAP_FILE]["scan_data"] = {"note": "kept"}
	ConfigManager.write_json_atomic(lib.path_join("config.json"), adv)
	var forest: Dictionary = JsonCodec.parse(t.read_text(lib.path_join("Forest/config.json")))["data"]
	forest.erase("combat")
	forest.erase("combat_log")
	ConfigManager.write_json_atomic(lib.path_join("Forest/config.json"), forest)
	var vault := Image.create(400, 280, false, Image.FORMAT_RGB8)
	vault.fill(Color(0.15, 0.17, 0.2))
	vault.fill_rect(Rect2i(40, 40, 140, 100), Color(0.5, 0.48, 0.45))
	vault.fill_rect(Rect2i(220, 60, 140, 180), Color(0.5, 0.48, 0.45))
	DirAccess.make_dir_recursive_absolute(lib.path_join("Dungeon"))
	vault.save_png(lib.path_join("Dungeon/" + VAULT_FILE))
	ConfigManager.base_dir_override = base
	RecoveryStore.base_dir = base.path_join("recovery")
	S.load_settings(base.path_join("settings.cfg"))


## Until the animated mini has walked onto its cell (at most 3 s).
func _arrived(st: StandeeMiniature) -> void:
	var t0 := Time.get_ticks_msec()
	while not st.position.is_equal_approx(st.cell_center()) and Time.get_ticks_msec() - t0 < 3000:
		await t.process_frame


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _open_3d() -> void:
	S.goto_tabletop_3d()
	await _frames(4)
	t3 = t.current_scene as Tabletop3DController
	if t3 == null:
		return
	for i in 1200:
		if t3.board.map_loaded and not S.is_calibrating() and not t3.trees.is_planting() and i > 5:
			break
		await t.process_frame
	await _frames(3)


func _entry() -> Dictionary:
	var adv: Dictionary = JsonCodec.parse(t.read_text(lib.path_join("config.json")))["data"]
	return adv["maps"].get(S.map_path.get_file(), {})


func _test_planted() -> void:
	t.section("3D trees: planted")
	var trees := t3.trees
	t.check(trees.tree_count() >= 10, "trees stand on the map's canopies (%d)" % trees.tree_count())
	t.check(trees.enabled and trees.visible and t3.hud.trees_3d, "on by default where canopies were found")
	var bar := t3.hud.top_bar
	bar._fill_more_menu()
	var m := bar.more_button.get_popup()
	var item := -1
	for k in m.item_count:
		if m.get_item_text(k).contains("3D trees"):
			item = k
	t.check(item >= 0 and m.is_item_checkable(item) and m.is_item_checked(item), "the ⋯ menu has a checked \"3D trees\"")


func _test_fade_and_drag() -> void:
	t.section("3D trees: fade and drag")
	var trees := t3.trees
	var enc: EncounterState = S.encounter
	var c: CreatureState = null
	for cr in enc.creatures:
		if enc.geometry.in_bounds(cr.position):
			c = cr
			break
	var target := -1
	for i in trees.tree_count():
		var cell := Vector2i((trees.trees[i]["pos"] as Vector2).floor())
		if float(trees.trees[i]["radius"]) >= 1.0 and enc.geometry.in_bounds(cell) and not enc.walls.has(cell) \
				and _alone(trees.trees[i], enc, c):
			target = i
			break
	if target < 0:
		t.check(false, "a tree to stand under")
		return
	var tree_pos: Vector2 = trees.trees[target]["pos"]
	var count := trees.tree_count()
	enc.move_creature(c.id, Vector2i(tree_pos.floor()))
	await _arrived(t3.standees[c.id])
	await _settle(trees)
	t.check(trees.fade[target] == 1.0, "the crown over a creature fades (%d faded)" % trees.faded_count())
	t.check(trees.tree_count() == count, "moving creatures does not move trees")
	var st: StandeeMiniature = t3.standees[c.id]
	var away := _open_cell(trees, enc)
	var from_screen := t3.rig.unproject(st.cell_center() + Vector3(0.0, StandeeMiniature.BASE_HEIGHT, 0.0))
	var to_screen := t3.rig.unproject(Vector3(away.x + 0.5, 0.0, away.y + 0.5))
	var nudge := (to_screen - from_screen).normalized() * (PointerTools3D.DRAG_THRESHOLD_PX * 2.0) # picked up, still under the crown
	t3.pointer.pressed(MOUSE_BUTTON_LEFT, from_screen, true)
	t3.pointer.moved(from_screen + nudge, nudge, true)
	await _settle(trees)
	t.check(st.is_dragging and trees.fade[target] == 1.0, "picking it up under the tree works; the crown stays faded")
	t3.pointer.moved(to_screen, to_screen - from_screen, true)
	t3.pointer.released(to_screen, true)
	await t.create_timer(StandeeMiniature.MAX_WALK_TIME + 0.2).timeout
	await _settle(trees)
	t.check(c.position == away, "dragged out from under the tree (%s -> %s)" % [str(Vector2i(tree_pos.floor())), str(c.position)])
	t.check(trees.fade[target] == 0.0, "the crown is solid again")


func _test_walls() -> void:
	t.section("3D trees: walls")
	var trees := t3.trees
	var enc: EncounterState = S.encounter
	var victim: Vector2 = trees.trees[0]["pos"]
	var cell := Vector2i(victim.floor())
	var before := _summary(trees.trees)
	enc.paint_walls([cell], true)
	await _frames(2)
	var after := _summary(trees.trees)
	var far := 0
	var kept := 0
	for i in before.size():
		if (before[i][0] as Vector2).distance_to(Vector2(cell)) > 8.0:
			far += 1
			if after.has(before[i]):
				kept += 1
	t.check(far > 0 and kept == far, "trees away from the new wall keep their place and look (%d/%d)" % [kept, far])
	var on_wall := 0
	for tree in trees.trees:
		var p: Vector2 = tree["pos"]
		for y in range(floori(p.y - CanopyFinder.TRUNK_CLEAR), floori(p.y + CanopyFinder.TRUNK_CLEAR) + 1):
			for x in range(floori(p.x - CanopyFinder.TRUNK_CLEAR), floori(p.x + CanopyFinder.TRUNK_CLEAR) + 1):
				if enc.walls.has(Vector2i(x, y)):
					on_wall += 1
	t.check(on_wall == 0 and trees.tree_count() > 0, "a wall painted under a tree removes its trunk (%d trees)" % trees.tree_count())
	enc.paint_walls([cell], false)
	await _frames(2)


func _test_toggle() -> void:
	t.section("3D trees: toggle")
	var before := _entry()
	t3.hud.toggle_requested.emit(&"trees")
	await _frames(2)
	t.check(not t3.trees.enabled and not t3.trees.visible and not t3.hud.trees_3d, "⋯ ▸ 3D trees hides them")
	var e := _entry()
	t.check(Trees3D.saved_choice(e) == 0, "remembered for this map: %s" % str(e.get("scan_data")))
	t.check((e["scan_data"] as Dictionary).get("note") == "kept" and e["w"] == before["w"] and e["h"] == before["h"]
		and e["scale"] == before["scale"], "scan_data's other keys and V1's w / h / scale are kept")
	await _open_3d()
	t.check(t3.trees.tree_count() > 0 and not t3.trees.enabled and not t3.hud.trees_3d, "still off when the table opens again")
	t3.hud.toggle_requested.emit(&"trees")
	await _frames(2)
	t.check(t3.trees.enabled and t3.trees.visible and Trees3D.saved_choice(_entry()) == 1, "and on again")


func _test_interior() -> void:
	t.section("3D trees: interior")
	S.start_encounter(lib.path_join("Dungeon/" + VAULT_FILE), Vector2i.ZERO)
	await _open_3d()
	if t3 == null:
		t.check(false, "the vault opens")
		return
	t.check(t3.trees.tree_count() == 0 and not t3.trees.enabled and not t3.hud.trees_3d, "a vault has no trees and the toggle is off")
	t3.hud.toggle_requested.emit(&"trees")
	await _frames(2)
	t.check(Trees3D.saved_choice(_entry()) == 1 and _toasts().contains("No tree canopies"), "turning it on says there are none")


## Where the creatures stand does not change the forest: one moved onto a trunk, the table opened again.
func _test_same_forest() -> void:
	t.section("3D trees: the same forest every time")
	var enc: EncounterState = S.encounter
	var before := _summary(t3.trees.trees)
	var k := -1
	for i in t3.trees.tree_count():
		var cell := Vector2i((t3.trees.trees[i]["pos"] as Vector2).floor())
		if float(t3.trees.trees[i]["radius"]) >= 1.0 and enc.geometry.in_bounds(cell) and not enc.walls.has(cell):
			k = i
			break
	var c: CreatureState = enc.creatures[0]
	if k < 0 or not enc.move_creature(c.id, Vector2i((t3.trees.trees[k]["pos"] as Vector2).floor())):
		t.check(false, "a creature moved onto a trunk")
		return
	await _open_3d()
	t.check(t3.trees.tree_count() > 0 and _summary(t3.trees.trees) == before,
		"opened again with a creature on a trunk: the same trees (%d)" % t3.trees.tree_count())
	await _settle(t3.trees)
	t.check(t3.trees.enabled and t3.trees.fade[k] == 1.0, "the crown over that creature fades")


## Place, kind, colour and turn of each tree.
func _summary(list: Array[Dictionary]) -> Array:
	var out := []
	for entry in list:
		out.append([(entry["pos"] as Vector2).snappedf(0.001), entry["species"], (entry["color"] as Color).to_html(),
			snappedf(float(entry["yaw"]), 0.001)])
	return out


func _toasts() -> String:
	var box: VBoxContainer = t3.hud._toast_box
	var out := ""
	for child in box.get_children():
		for n in child.find_children("*", "Label", true, false):
			out += (n as Label).text + "\n"
	return out


## No creature but [param except] near the tree (none under its crown or just behind it).
func _alone(tree: Dictionary, enc: EncounterState, except: CreatureState) -> bool:
	for cr in enc.creatures:
		if cr != except and (Vector2(cr.position) + Vector2(0.5, 0.5)).distance_to(tree["pos"]) < float(tree["radius"]) + 4.0:
			return false
	return true


## A board cell clear of crowns, walls and creatures, near the middle.
func _open_cell(trees: Trees3D, enc: EncounterState) -> Vector2i:
	var taken := {}
	for c in enc.creatures:
		for cell in c.footprint_cells():
			taken[cell] = true
	var best := Vector2i(-1, -1)
	var best_d := INF
	for y in enc.geometry.rows:
		for x in enc.geometry.cols:
			var cell := Vector2i(x, y)
			if enc.walls.has(cell) or taken.has(cell):
				continue
			var p := Vector2(x + 0.5, y + 0.5)
			var clear := true
			for tree in trees.trees:
				if p.distance_to(tree["pos"]) < float(tree["radius"]) + 1.5:
					clear = false
					break
			var d := p.distance_to(Vector2(enc.geometry.cols, enc.geometry.rows) * 0.5)
			if clear and d < best_d:
				best_d = d
				best = cell
	return best


func _settle(trees: Trees3D) -> void:
	var t0 := Time.get_ticks_msec()
	await t.process_frame
	while Time.get_ticks_msec() - t0 < 2000:
		await t.process_frame
		var moving := false
		for f in trees.fade:
			if f > 0.0 and f < 1.0:
				moving = true
		if not moving and Time.get_ticks_msec() - t0 > 50:
			return
