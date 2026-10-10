extends RefCounted

## The work of tools/capture/feature_shots.gd: a fixture with the Cave, Temple and Forest maps of the library
## (user://feature_fixture), then the calibration and wall-suggestion UI on both tables, each step saved as
## <name>_<WxH>.png. Prints OK / FAIL lines; run() returns false when an expectation failed.

const FIXTURE := "user://feature_fixture"
const MAP_CATEGORIES: PackedStringArray = ["Cave", "Temple", "Forest"]
const TOKEN_DIRS: PackedStringArray = ["monster_tokens", "player_sprites", "summon_tokens"]
const OUTPOST := "Underground Outpost - 22x16.jpg"
const HERB := "Witchs Herbgarden - 32x22.jpg"
const TEMPLE := "Buried Temple.jpg"

var tree: SceneTree
var S: Node
var out_dir := ""
var fixture := ""
var tag := ""
var failures := 0


func run(p_tree: SceneTree, p_out_dir: String) -> bool:
	tree = p_tree
	S = tree.root.get_node("Session")
	out_dir = ConfigManager.absolute_path(p_out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var size := DisplayServer.window_get_size()
	tag = "%dx%d" % [size.x, size.y]
	var real_base := ConfigManager.get_base_dir()
	fixture = ConfigManager.absolute_path(FIXTURE)
	if not _build_fixture(real_base):
		return false
	var prev_override := ConfigManager.base_dir_override
	var prev_settings: String = S.settings_path
	ConfigManager.base_dir_override = fixture
	S.load_settings(fixture.path_join("settings.cfg"))
	await _launcher_shots()
	await _table_shots()
	S.end_encounter()
	ConfigManager.base_dir_override = prev_override
	S.load_settings(prev_settings)
	print("feature shots: %s, %d failed expectation(s)" % [out_dir, failures])
	return failures == 0


func _build_fixture(real_base: String) -> bool:
	var lib := fixture.path_join("map_library")
	_remove_tree(lib)
	DirAccess.make_dir_recursive_absolute(lib)
	var adv := real_base.path_join("map_library/config.json")
	if FileAccess.file_exists(adv) and SafeFiles.copy_file(adv, lib.path_join("config.json")) != OK:
		push_error("feature shots: cannot copy " + adv)
		return false
	for cat in MAP_CATEGORIES:
		var src := real_base.path_join("map_library").path_join(cat)
		if not DirAccess.dir_exists_absolute(src):
			push_error("feature shots: missing map folder " + src)
			return false
		DirAccess.make_dir_recursive_absolute(lib.path_join(cat))
		for f in DirAccess.get_files_at(src):
			if f.get_extension().to_lower() in ["jpg", "jpeg", "png", "json"]:
				SafeFiles.copy_file(src.path_join(f), lib.path_join(cat).path_join(f))
	var da := DirAccess.open(fixture)
	for d in TOKEN_DIRS:
		var link := fixture.path_join(d)
		if DirAccess.dir_exists_absolute(link) or not DirAccess.dir_exists_absolute(real_base.path_join(d)):
			continue
		if da == null or da.create_link(real_base.path_join(d), link) != OK:
			push_warning("feature shots: cannot link %s; token art will be missing" % d)
	DirAccess.remove_absolute(fixture.path_join("settings.cfg"))
	return true


## Refuses anything outside the fixture.
func _remove_tree(path: String) -> void:
	if not path.begins_with(fixture) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to


func _check(cond: bool, what: String) -> bool:
	if cond:
		print("OK    ", what)
	else:
		failures += 1
		print("FAIL  ", what)
	return cond


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _shot(step: String) -> void:
	await _frames(2)
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		_check(false, "screenshot %s: no image (is there a display?)" % step)
		return
	var path := out_dir.path_join("%s_%s.png" % [step, tag])
	_check(img.save_png(path) == OK, "screenshot " + path.get_file())


func _wait_calibrated(d: MapDetailPanel) -> void:
	var t0 := Time.get_ticks_msec()
	while bool(d.calibration.get("pending", false)) and Time.get_ticks_msec() - t0 < 15000:
		await tree.process_frame


func _wait_launcher_idle(l: LauncherUI) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 15000:
		await tree.process_frame
		if not l._map_thumbs.is_loading() and not l._token_thumbs.is_loading() and not l._preview_thumbs.is_loading():
			break
	await _frames(3)


func _mouse(button: MouseButton, pressed: bool, screen: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = screen
	ev.global_position = screen
	if pressed:
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT
	tree.root.push_input(ev, true)


func _motion(screen: Vector2, from: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = screen
	ev.global_position = screen
	ev.relative = screen - from
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT
	tree.root.push_input(ev, true)


# ---- launcher

func _open_launcher() -> LauncherUI:
	if not (tree.current_scene is LauncherUI):
		tree.change_scene_to_file("res://scenes/launcher.tscn")
		await _frames(6)
	var l := tree.current_scene as LauncherUI
	_check(l != null, "launcher open")
	return l


func _launcher_shots() -> void:
	var l := await _open_launcher()
	if l == null:
		return
	l.tab_container.current_tab = 0
	_check(l.select_map_file("Cave", OUTPOST), "Cave / %s selected" % OUTPOST)
	await _wait_launcher_idle(l)
	await _wait_calibrated(l.map_tab.detail)
	var cal: Dictionary = l.map_tab.detail.calibration
	_check(str(cal.get("source", "")) == "detected" and int(cal.get("cols", 0)) == 22, "Underground Outpost: detected grid (%s)" % MapCalibration.describe(cal))
	await _shot("launcher_calibration_outpost")
	_check(l.select_map_file("Forest", HERB), "Forest / %s selected" % HERB)
	await _wait_launcher_idle(l)
	await _wait_calibrated(l.map_tab.detail)
	cal = l.map_tab.detail.calibration
	_check(str(cal.get("flagged", "")) != "" and int(cal.get("cols", 0)) == 32, "Witchs Herbgarden: the saved 20x20 flagged, 32x22 from the name")
	await _shot("launcher_calibration_herbgarden")


# ---- tables

func _open_2d(l: LauncherUI, category: String, file: String) -> TabletopController:
	_check(l.select_map_file(category, file), "%s / %s selected" % [category, file])
	l._launch_tabletop()
	await _frames(4)
	var t2 := tree.current_scene as TabletopController
	if t2 != null:
		for i in 900:
			if t2.map_decided:
				break
			await tree.process_frame
		for i in 900:
			if not S.is_calibrating():
				break
			await tree.process_frame
		await _frames(6)
	_check(t2 != null and t2.map_decided, "2D table open on %s" % file)
	return t2


func _wait_suggestion(panel: WallSuggestPanel) -> void:
	var t0 := Time.get_ticks_msec()
	while panel.is_running() and Time.get_ticks_msec() - t0 < 30000:
		await tree.process_frame
	await _frames(2)


## Top-left of the first [param size] block of cells without walls or creatures (searched row by row).
static func _free_block(enc: EncounterState, size: Vector2i) -> Vector2i:
	var geo := enc.geometry
	var occupied := enc.occupied_cells()
	for y in range(1, geo.rows - size.y):
		for x in range(1, geo.cols - size.x):
			var free := true
			for dy in size.y:
				for dx in size.x:
					var c := Vector2i(x + dx, y + dy)
					if enc.has_wall(c) or occupied.has(c):
						free = false
			if free:
				return Vector2i(x, y)
	return Vector2i(1, 1)


func _table_shots() -> void:
	var l := await _open_launcher()
	if l == null:
		return
	var t2 := await _open_2d(l, "Cave", OUTPOST)
	if t2 == null:
		return
	var enc: EncounterState = S.encounter
	var geo := enc.geometry
	# the calibrate tool mid-drag: a rectangle over 5 x 3 cells of the detected lattice
	t2.hud.tool_requested.emit(&"calibrate")
	var a := t2.world_to_screen(geo.cell_origin(Vector2i(9, 3)))
	var b := t2.world_to_screen(geo.cell_origin(Vector2i(14, 6)))
	_mouse(MOUSE_BUTTON_LEFT, true, a)
	_motion(a.lerp(b, 0.5), a)
	_motion(b, a.lerp(b, 0.5))
	await _frames(2)
	_check(t2.tools.gesture == &"measure" and not t2.hud.calibration_panel.candidate.is_empty(), "calibrate tool: rectangle previewed mid-drag")
	await _shot("2d_calibrate_drag")
	_mouse(MOUSE_BUTTON_LEFT, false, b)
	t2.hud.calibration_panel.close(true)
	await _frames(2)
	# wall suggestions on the Outpost
	t2.hud.open_wall_suggestions()
	await _wait_suggestion(t2.hud.wall_suggest_panel)
	_check(t2.hud.wall_suggest_panel.proposed_cells().size() > 20, "Underground Outpost: %d wall cells proposed" % t2.hud.wall_suggest_panel.proposed_cells().size())
	await _shot("2d_wall_suggest_outpost")
	t2.hud.wall_suggest_panel.accept()
	await _frames(2)
	_check(enc.walls.size() > 20, "accepted: %d walls" % enc.walls.size())
	# 3D with the accepted walls
	S.goto_tabletop_3d()
	await _frames(4)
	var t3 := tree.current_scene as Tabletop3DController
	if t3 != null:
		for i in 900:
			if t3.board.map_loaded:
				break
			await tree.process_frame
		await _frames(10)
	_check(t3 != null and t3.walls.cell_count == enc.walls.size(), "3D shows the accepted walls")
	await _shot("3d_suggested_walls_accepted")
	# wall suggestions previewed on the 3D table too
	t3.hud.open_wall_suggestions()
	await _wait_suggestion(t3.hud.wall_suggest_panel)
	t3.hud.wall_suggest_panel.set_sensitivity(1.0)
	await _frames(2)
	await _shot("3d_wall_suggest_preview")
	t3.hud.wall_suggest_panel.close()
	# a busy board: a 5 x 3 cluster of creatures on free floor with a PC in its middle, that PC selected
	var pc: CreatureState = null
	for c in enc.creatures:
		if c.is_player and geo.in_bounds(c.position):
			pc = c
	var anchor := _free_block(enc, Vector2i(5, 3)) + Vector2i(2, 1)
	if pc != null:
		enc.move_creature(pc.id, anchor)
	var tokens := PackedStringArray()
	var mdir := fixture.path_join("monster_tokens")
	if DirAccess.dir_exists_absolute(mdir):
		for f in DirAccess.get_files_at(mdir):
			if f.get_extension().to_lower() == "png":
				tokens.append(mdir.path_join(f))
	var names := ["Goblin", "Goblin Archer", "Hobgoblin", "Worg", "Bugbear", "Goblin Boss", "Wolf", "Cultist", "Bandit", "Scout", "Acolyte"]
	var added: Array[CreatureState] = []
	var i := 0
	for dy in range(-1, 2):
		for dx in range(-2, 3):
			var cell := anchor + Vector2i(dx, dy)
			if cell == anchor or not geo.in_bounds(cell) or enc.has_wall(cell) or not str(enc.occupied_cells().get(cell, "")).is_empty():
				continue
			var c := CreatureState.create(names[i % names.size()], 11)
			c.position = cell
			if not tokens.is_empty():
				c.token_path = tokens[i % tokens.size()]
			enc.add_creature(c, false)
			added.append(c)
			i += 1
	await _frames(3)
	if pc != null:
		t3.select_creature(pc.id)
	t3.rig.zoom_by(2.2)
	t3.rig.target = Vector3(anchor.x + 0.5, 0.0, anchor.y + 0.5)
	t3.rig.apply()
	await _frames(3)
	var hidden := 0
	for c in added:
		var st: StandeeMiniature = t3.standees[c.id]
		if st.crowded and not st._name_label.visible:
			hidden += 1
	_check(hidden >= added.size() - 1, "crowded standees hide their names (%d of %d), the selected one shows it" % [hidden, added.size()])
	await _shot("3d_busy_names")
	t3.hud.toggle_requested.emit(&"smart_names")
	await _frames(2)
	await _shot("3d_busy_names_all")
	t3.hud.toggle_requested.emit(&"smart_names")
	for c in added:
		enc.remove_creature(c.id)
	# toasts: damage summaries merge, the stack sits bottom-left
	t3.hud.show_toast("Goblin takes 7 damage (4/11 HP)", &"success")
	t3.hud.show_toast("Goblin takes 7 damage (4/11 HP)", &"success")
	t3.hud.show_toast("Artificer healed for 5 (20/20 HP)", &"success")
	t3.hud.show_toast("2 creatures outside the 22x16 grid (Goblin, Wolf) — drag them back onto the map.", &"warning")
	await _frames(2)
	_check(t3.hud._toast_box.get_child_count() == 3, "three toasts (the repeated one merged)")
	await _shot("toasts")
	# Buried Temple: suggestions on a gridless map (the 20-column default)
	S.goto_launcher()
	await _frames(4)
	l = await _open_launcher()
	t2 = await _open_2d(l, "Temple", TEMPLE)
	if t2 == null:
		return
	t2.hud.open_wall_suggestions()
	await _wait_suggestion(t2.hud.wall_suggest_panel)
	t2.hud.wall_suggest_panel.set_sensitivity(0.8)
	await _frames(2)
	_check(t2.hud.wall_suggest_panel.proposed_cells().size() > 10, "Buried Temple: %d wall cells proposed" % t2.hud.wall_suggest_panel.proposed_cells().size())
	await _shot("2d_wall_suggest_temple")
	t2.hud.wall_suggest_panel.close()
	S.goto_launcher()
	await _frames(3)
	l = tree.current_scene as LauncherUI
	if l != null:
		await _wait_launcher_idle(l) # thumbnail workers finish before the tool quits
