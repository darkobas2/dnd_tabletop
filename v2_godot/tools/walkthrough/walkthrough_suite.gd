extends RefCounted

## The work of tools/walkthrough/walkthrough.gd: builds user://walkthrough_fixture (copies of the
## adventure config, the Forest and Swamp folders, links to the token folders, its own settings),
## then plays a DM session through the real scenes and saves <NN>_<step>_<WxH>.png after each step.
## Every expectation prints an OK / FAIL line; run() returns false when one failed.

const FIXTURE := "user://walkthrough_fixture"
const MAP_CATEGORIES: PackedStringArray = ["Forest", "Swamp"]
const TOKEN_DIRS: PackedStringArray = ["monster_tokens", "player_sprites", "summon_tokens"]
const FOREST_MAP := "Witchs Herbgarden - 32x22.jpg"
const SWAMP_MAP := "veo3_test1_fhd.mp4"
const PLAYER_VIEW_PORT := 18960

var tree: SceneTree
var S: Node
var PV: Node
var out_dir := ""
var fixture := ""
var tag := ""
var use_browser := false
var with_video := true
var failures := 0
var shot_no := 0
## What the first session did, checked again after exit -> relaunch.
var remembered := {}

var _pipe: FileAccess
var _pid := -1
var _buf := ""
var _next_id := 0
var _pending := {}


func run(p_tree: SceneTree, p_out_dir: String, browser: bool, video: bool) -> bool:
	tree = p_tree
	S = tree.root.get_node("Session")
	PV = tree.root.get_node("PlayerView")
	use_browser = browser
	with_video = video
	out_dir = ConfigManager.absolute_path(p_out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var size := DisplayServer.window_get_size()
	tag = "%dx%d" % [size.x, size.y]
	var real_base := ConfigManager.get_base_dir()
	fixture = ConfigManager.absolute_path(FIXTURE)
	for d in ["map_library"] + Array(TOKEN_DIRS):
		if (fixture + "/").begins_with(real_base.path_join(d) + "/"):
			push_error("walkthrough: the fixture must not live inside the real %s" % d)
			return false
	if not _build_fixture(real_base):
		return false
	var prev_override := ConfigManager.base_dir_override
	var prev_settings: String = S.settings_path
	ConfigManager.base_dir_override = fixture
	S.load_settings(fixture.path_join("settings.cfg"))
	PV.set_configured_port(PLAYER_VIEW_PORT)
	await _session_forest()
	if with_video:
		await _session_video()
	await _stop_browser()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = prev_override
	S.load_settings(prev_settings)
	print("walkthrough: %d screenshots in %s, %d failed expectation(s)" % [shot_no, out_dir, failures])
	return failures == 0


func _build_fixture(real_base: String) -> bool:
	var lib := fixture.path_join("map_library")
	_remove_tree(lib)
	DirAccess.make_dir_recursive_absolute(lib)
	var adv := real_base.path_join("map_library/config.json")
	if FileAccess.file_exists(adv) and SafeFiles.copy_file(adv, lib.path_join("config.json")) != OK:
		push_error("walkthrough: cannot copy " + adv)
		return false
	for cat in MAP_CATEGORIES:
		var src := real_base.path_join("map_library").path_join(cat)
		if not DirAccess.dir_exists_absolute(src):
			push_error("walkthrough: missing map folder " + src)
			return false
		DirAccess.make_dir_recursive_absolute(lib.path_join(cat))
		for f in DirAccess.get_files_at(src):
			SafeFiles.copy_file(src.path_join(f), lib.path_join(cat).path_join(f))
	var da := DirAccess.open(fixture)
	for d in TOKEN_DIRS:
		var link := fixture.path_join(d)
		if DirAccess.dir_exists_absolute(link) or not DirAccess.dir_exists_absolute(real_base.path_join(d)):
			continue
		if da == null or da.create_link(real_base.path_join(d), link) != OK:
			push_warning("walkthrough: cannot link %s; token art will be missing" % d)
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
	shot_no += 1
	var path := out_dir.path_join("%02d_%s_%s.png" % [shot_no, step, tag])
	_check(img.save_png(path) == OK, "screenshot " + path.get_file())


## Waits (up to 6 s) until the standee has glided onto [param cell].
func _settle_standee(st: StandeeMiniature, cell: Vector2i) -> void:
	var want := Vector2(cell) + Vector2.ONE * st.footprint * 0.5
	var t0 := Time.get_ticks_msec()
	while not Vector2(st.position.x, st.position.z).is_equal_approx(want) and Time.get_ticks_msec() - t0 < 6000:
		await tree.process_frame


func _by_name(enc: EncounterState, creature_name: String) -> CreatureState:
	for c in enc.creatures:
		if c.name == creature_name:
			return c
	return null


func _first_pc(enc: EncounterState) -> CreatureState:
	for c in enc.creatures:
		if c.is_player and enc.geometry.in_bounds(c.position) and not c.is_down():
			return c
	return null


## Approximate y of an item inside a popup menu (to open a submenu next to it).
static func _item_y(m: PopupMenu, idx: int) -> int:
	return int(float(m.size.y) * (float(maxi(idx, 0)) + 0.5) / float(maxi(m.item_count, 1)))


func _open_submenu(m: PopupMenu, sub_name: String) -> PopupMenu:
	var sub: PopupMenu = m.get_node_or_null(sub_name)
	if sub == null:
		return null
	var idx := -1
	for i in m.item_count:
		if m.get_item_submenu_node(i) == sub:
			idx = i
	sub.reset_size()
	sub.position = m.position + Vector2i(m.size.x - 4, _item_y(m, idx))
	sub.popup()
	return sub


# ---- simulated pointer / keys (2D: real input events; 3D: the pointer state machine)

func _mouse(button: MouseButton, pressed: bool, screen: Vector2, shift := false) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = screen
	ev.global_position = screen
	ev.shift_pressed = shift
	if pressed:
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else (MOUSE_BUTTON_MASK_RIGHT if button == MOUSE_BUTTON_RIGHT else 0)
	tree.root.push_input(ev, true)


func _motion(screen: Vector2, from: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = screen
	ev.global_position = screen
	ev.relative = screen - from
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else (MOUSE_BUTTON_MASK_RIGHT if button == MOUSE_BUTTON_RIGHT else 0)
	tree.root.push_input(ev, true)


func _tap(keycode: Key) -> void:
	for pressed in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = keycode
		ev.physical_keycode = keycode
		ev.pressed = pressed
		tree.root.push_input(ev, true)


# ---- launcher

func _open_launcher() -> LauncherUI:
	if not (tree.current_scene is LauncherUI):
		tree.change_scene_to_file("res://scenes/launcher.tscn")
		await _frames(6)
	var l := tree.current_scene as LauncherUI
	_check(l != null, "launcher open")
	return l


func _launch_2d(l: LauncherUI) -> TabletopController:
	l._launch_tabletop()
	await _frames(4)
	var t2 := tree.current_scene as TabletopController
	if t2 != null:
		for i in 900:
			if t2.map_decided:
				break
			await tree.process_frame
		await _frames(6)
	_check(t2 != null and t2.map_decided, "2D table open, map decided")
	return t2


func _wait_3d() -> Tabletop3DController:
	await _frames(4)
	var t3 := tree.current_scene as Tabletop3DController
	if t3 != null:
		for i in 900:
			if t3.board.map_loaded:
				break
			await tree.process_frame
		await _frames(10)
	_check(t3 != null and t3.board.map_loaded, "3D table open, map on the board")
	return t3


func _wait_2d() -> TabletopController:
	await _frames(4)
	var t2 := tree.current_scene as TabletopController
	if t2 != null:
		for i in 900:
			if t2.map_decided:
				break
			await tree.process_frame
		await _frames(6)
	_check(t2 != null and t2.map_decided, "2D table open again")
	return t2


# ---- the Forest session

func _session_forest() -> void:
	var l := await _open_launcher()
	if l == null:
		return
	_check(l.select_map_file("Forest", FOREST_MAP), "Forest / %s selected" % FOREST_MAP)
	await _frames(30)
	await _shot("launcher_forest")
	var t2 := await _launch_2d(l)
	if t2 == null:
		return
	var enc: EncounterState = S.encounter
	await _shot("2d_table")
	await _dock(t2, enc)
	await _token_menu_2d(t2, enc)
	await _hp_dialog(t2, enc)
	await _creature_editor(t2, enc)
	await _add_creature(t2, enc)
	await _walls_2d(t2, enc)
	await _ruler_2d(t2)
	await _effects_2d(t2, enc)
	await _living_2d(t2)
	await _player_view(t2)
	var t3 := await _switch_to_3d(t2, enc)
	if t3 == null:
		return
	await _tools_3d(t3, enc)
	await _browser_move_in_3d(t3, enc)
	t2 = await _back_to_2d(t3, enc)
	if t2 == null:
		return
	await _browser_move_in_2d(t2, enc)
	await _exit_and_relaunch(t2)


func _dock(t2: TabletopController, enc: EncounterState) -> void:
	var hud := t2.hud
	if not enc.initiative.in_combat:
		enc.start_combat()
	hud.dock.tabs.current_tab = 0
	await _shot("dock_initiative")
	hud.dock.tabs.current_tab = 1
	hud.dock.dice_panel.roll("2d6+3")
	hud.dock.dice_panel.quick_roll("1d20")
	await _shot("dock_dice")
	hud.dock.tabs.current_tab = 2
	await _shot("dock_log")
	hud.dock.tabs.current_tab = 0
	_check(enc.log.size() >= 3, "the combat log holds the start, the turn and the rolls (%d entries)" % enc.log.size())


func _token_menu_2d(t2: TabletopController, enc: EncounterState) -> void:
	var c := _by_name(enc, "Beholder")
	var tok: TokenItem = t2.tokens[c.id]
	var screen := t2.world_to_screen(tok.position)
	_mouse(MOUSE_BUTTON_RIGHT, true, screen)
	_mouse(MOUSE_BUTTON_RIGHT, false, screen)
	await _frames(2)
	var m := t2.hud._menu
	_check(m != null and m.visible and m.get_item_index(TabletopHUD.TM_DAMAGE_DLG) >= 0, "right-click on the Beholder opens the token menu")
	var conds := _open_submenu(m, "Conditions")
	_check(conds != null and conds.item_count == 18, "Conditions submenu: 18 conditions with glyphs")
	await _shot("2d_token_menu_conditions")
	if conds != null:
		conds.id_pressed.emit(ConditionCatalog.sorted_names().find("Frightened"))
		_check(c.has_condition("Frightened"), "Conditions ▸ Frightened toggles the condition")
		conds.hide()
	m.hide()
	remembered["conditions"] = c.conditions.duplicate()
	await _frames(2)


func _hp_dialog(t2: TabletopController, enc: EncounterState) -> void:
	var c := _by_name(enc, "Mind Flayer")
	var hp := c.hp
	t2.hud.open_token_menu(c.id, t2.world_to_screen((t2.tokens[c.id] as TokenItem).position))
	await _frames(1)
	t2.hud._menu.id_pressed.emit(TabletopHUD.TM_DAMAGE_DLG)
	t2.hud._menu.hide()
	var d := t2.hud._dialog as HpDialog
	if not _check(d != null and d.visible, "Damage… opens the HP dialog"):
		return
	d.amount_edit.text = "2d6+3"
	d._on_amount_changed(d.amount_edit.text)
	d._on_roll_pressed()
	var rolled: int = d._rolled.total if d._rolled != null else -1
	_check(rolled >= 5 and rolled <= 15, "the dice amount 2d6+3 is rolled (%d)" % rolled)
	await _shot("hp_dialog_dice")
	t2.hud.accept_dialog()
	await _frames(3)
	_check(c.hp == maxi(0, hp - rolled), "Apply takes the rolled damage: %d -> %d HP" % [hp, c.hp])
	remembered["flayer_hp"] = c.hp
	await _shot("2d_after_damage")


func _creature_editor(t2: TabletopController, enc: EncounterState) -> void:
	var c := _by_name(enc, "Giant Rat")
	t2.hud.open_creature_editor(c.id)
	await _frames(30)
	var d := t2.hud._dialog as CreatureEditorDialog
	if not _check(d != null and d.visible and d.name_edit.text == c.name, "Edit creature… opens the editor for %s" % c.name):
		return
	await _shot("creature_editor")
	d.ac_spin.value = 17
	d.notes_edit.text = "Bites first, asks later."
	t2.hud.accept_dialog()
	await _frames(2)
	_check(c.ac == 17 and c.notes.begins_with("Bites"), "Save writes AC and notes through the encounter")
	remembered["rat_ac"] = c.ac


func _add_creature(t2: TabletopController, enc: EncounterState) -> void:
	var n := enc.creatures.size()
	t2.hud.open_add_creature(Vector2i(4, 10))
	await _frames(25)
	var d := t2.hud._dialog as CreatureEditorDialog
	if not _check(d != null and d.visible and d.add_cell == Vector2i(4, 10), "Add creature here… opens the editor at (4, 10)"):
		return
	var path := ""
	for e in d.token_picker.entries:
		if str(e["path"]).ends_with("Bugbear.png"):
			path = e["path"]
	if path != "":
		d.token_picker.select_path(path)
		d.token_picker.token_selected.emit(path)
	await _frames(10)
	await _shot("add_creature")
	t2.hud.accept_dialog()
	await _frames(3)
	var added: CreatureState = enc.creatures[-1] if enc.creatures.size() == n + 1 else null
	_check(added != null and added.position == Vector2i(4, 10) and added.name.begins_with("Bugbear") and t2.tokens.has(added.id),
		"a Bugbear stands at (4, 10) with its token")
	remembered["added"] = added.name if added != null else ""


func _walls_2d(t2: TabletopController, enc: EncounterState) -> void:
	var geo := enc.geometry
	var before := enc.walls.size()
	t2.set_tool(&"walls")
	var a := t2.world_to_screen(geo.cell_center(Vector2i(2, 3)))
	var b := t2.world_to_screen(geo.cell_center(Vector2i(8, 3)))
	var c := t2.world_to_screen(geo.cell_center(Vector2i(8, 7)))
	_mouse(MOUSE_BUTTON_LEFT, true, a)
	_motion(a.lerp(b, 0.5), a)
	_motion(b, a)
	_motion(c, b)
	await _shot("2d_walls_stroke")
	_mouse(MOUSE_BUTTON_LEFT, false, c)
	await _frames(2)
	_check(enc.walls.size() == before + 11 and enc.has_wall(Vector2i(8, 5)), "the stroke painted 11 wall cells (%d)" % enc.walls.size())
	t2.set_tool(&"select")
	remembered["walls"] = enc.walls.size()


func _ruler_2d(t2: TabletopController) -> void:
	var geo := t2.encounter.geometry
	_tap(KEY_R)
	var a := t2.world_to_screen(geo.cell_center(Vector2i(3, 9)))
	var b := t2.world_to_screen(geo.cell_center(Vector2i(9, 12)))
	_mouse(MOUSE_BUTTON_LEFT, true, a)
	_motion(a.lerp(b, 0.5), a)
	_motion(b, a)
	_mouse(MOUSE_BUTTON_LEFT, false, b)
	_check(t2.ruler_overlay.is_active and t2.ruler_overlay.distance_ft == 35, "ruler (3,9)->(9,12): 35 ft under 5-10-5 (%s)" % t2.ruler_overlay.label_text())
	await _shot("2d_ruler")
	_tap(KEY_ESCAPE)
	_tap(KEY_ESCAPE)
	_check(t2.tools.tool == &"select", "Esc leaves the ruler")


func _effects_2d(t2: TabletopController, enc: EncounterState) -> void:
	var geo := enc.geometry
	var n := enc.effects.size()
	t2.hud.place_effect_requested.emit("Fireball", TabletopHUD.NO_CELL)
	var over := t2.world_to_screen(geo.cell_center(Vector2i(12, 6)))
	_motion(over, over + Vector2(30, 30), MOUSE_BUTTON_NONE)
	_check(t2.tools.placing and t2.tools.place_effect != null, "Effects ▸ Fireball: the placement preview follows the mouse")
	await _shot("2d_effect_preview")
	_mouse(MOUSE_BUTTON_LEFT, true, over)
	_mouse(MOUSE_BUTTON_LEFT, false, over)
	_check(enc.effects.size() == n + 1 and enc.effects[-1].name == "Fireball", "click places the Fireball")
	t2.place_effect("Burning Hands", Vector2i(9, 9))
	var aim := t2.world_to_screen(geo.cell_center(Vector2i(13, 11)))
	_motion(aim, aim + Vector2(10, 0), MOUSE_BUTTON_NONE)
	_check(t2.tools.placing and t2.tools.place_aiming, "Place effect here ▸ Burning Hands aims from (9, 9)")
	await _shot("2d_cone_aim")
	_mouse(MOUSE_BUTTON_LEFT, true, aim)
	_mouse(MOUSE_BUTTON_LEFT, false, aim)
	_check(enc.effects.size() == n + 2 and enc.effects[-1].shape == "cone", "click places the aimed cone")
	remembered["effects"] = enc.effects.size()
	await _frames(2)


func _living_2d(t2: TabletopController) -> void:
	t2._on_toggle_requested(&"living")
	for i in 300:
		var layer := t2.map_layer.get_living_layer()
		if layer != null and layer.get_stats().get("material", false):
			break
		await tree.process_frame
	await _frames(30)
	_check(t2.map_layer.is_living_enabled() and bool(S.get_map_settings().get("living", {}).get("enabled", false)),
		"living map on and remembered for this map")
	await _shot("2d_living_map")
	t2.hud.living_popover.open_below(t2.hud.toggle_buttons[&"living"])
	await _shot("2d_living_popover")
	t2.hud.living_popover.hide()
	remembered["living"] = true


func _player_view(t2: TabletopController) -> void:
	var hud := t2.hud
	hud.player_view_button.pressed.emit()
	await _frames(2)
	var popup: Window = hud._pv_popup
	if not _check(popup != null and popup.visible, "📡 Players opens the player view popup"):
		return
	(popup.get("_toggle_btn") as Button).pressed.emit()
	await _frames(5)
	_check(PV.is_running() and PV.get_port() == PLAYER_VIEW_PORT, "Start hosts the player view on port %d" % PV.get_port())
	await _shot("player_view_popup")
	popup.hide()
	await _frames(2)
	_check(hud.player_view_button.text.begins_with("📡 Players"), "the top bar shows the running player view")
	if not use_browser:
		return
	if not await _start_browser():
		return
	_check(await _wait("typeof state !== 'undefined' && state !== null && mapLoaded === true", 20.0), "the browser received the state and decoded the map")
	await _frames(5)
	_check(PV.get_client_count() == 1 and hud.player_view_button.text.ends_with("1"), "one player connected, shown on the 📡 button")
	await _browser_shot("browser_2d")
	await _shot("2d_player_connected")


func _switch_to_3d(t2: TabletopController, enc: EncounterState) -> Tabletop3DController:
	t2.hud.switch_view_requested.emit(&"3d")
	var t3 := await _wait_3d()
	if t3 == null:
		return null
	_check(t3.hud.view_mode == &"3d" and t3.hud.toggle_buttons[&"fog"].disabled, "the same HUD in 3D mode (fog disabled, 2D button)")
	_check(t3.walls.cell_count == enc.walls.size() and t3.effect_items.size() == enc.effects.size(),
		"walls (%d) and effects (%d) are on the 3D board" % [t3.walls.cell_count, t3.effect_items.size()])
	_check(t3.board.is_living_enabled(), "the living map stays on in 3D")
	if use_browser:
		_check(PV.is_running() and PV.get_client_count() == 1, "the player view kept its client across the switch")
	await _frames(20)
	await _shot("3d_table")
	return t3


func _tools_3d(t3: Tabletop3DController, enc: EncounterState) -> void:
	var c := _by_name(enc, "Beholder")
	var st: StandeeMiniature = t3.standees[c.id]
	var screen := t3.rig.unproject(st.cell_center() + Vector3(0.0, StandeeMiniature.BASE_HEIGHT, 0.0))
	t3.pointer.pressed(MOUSE_BUTTON_RIGHT, screen, false)
	t3.pointer.released(screen, false)
	await _frames(2)
	var m := t3.hud._menu
	_check(m != null and m.visible and m.get_item_index(TabletopHUD.TM_EDIT) >= 0, "right-click on a standee opens the token menu")
	var conds := _open_submenu(m, "Conditions")
	await _shot("3d_token_menu")
	if conds != null:
		conds.hide()
	m.hide()
	await _frames(1)
	var before := enc.walls.size()
	t3.set_tool(&"walls")
	t3.pointer.pressed(MOUSE_BUTTON_LEFT, t3.rig.unproject(Vector3(12.5, 0.0, 3.5)), false)
	t3.pointer.moved(t3.rig.unproject(Vector3(14.5, 0.0, 3.5)), Vector2(40, 0), false)
	t3.pointer.moved(t3.rig.unproject(Vector3(17.5, 0.0, 3.5)), Vector2(40, 0), false)
	await _shot("3d_walls_stroke")
	t3.pointer.released(t3.rig.unproject(Vector3(17.5, 0.0, 3.5)), false)
	_check(enc.walls.size() == before + 6 and t3.walls.cell_count == enc.walls.size(), "the ground stroke painted 6 wall cells (%d)" % enc.walls.size())
	t3.set_tool(&"select")
	remembered["walls"] = enc.walls.size()
	var pc := _first_pc(enc)
	var pst: StandeeMiniature = t3.standees[pc.id]
	var from := t3.rig.unproject(pst.cell_center() + Vector3(0.0, StandeeMiniature.BASE_HEIGHT, 0.0))
	var target := pc.position + Vector2i(2, 1)
	if not enc.geometry.in_bounds(target) or enc.has_wall(target):
		target = pc.position - Vector2i(2, 1)
	var to := t3.rig.unproject(Vector3(target.x + 0.5, 0.0, target.y + 0.5))
	t3.pointer.pressed(MOUSE_BUTTON_LEFT, from, false)
	t3.pointer.moved(from.lerp(to, 0.5), (to - from) * 0.5, false)
	t3.pointer.moved(to, (to - from) * 0.5, false)
	_check(t3.overlay.is_active and pst.is_dragging, "dragging a PC shows its movement range and path")
	await _shot("3d_drag")
	t3.pointer.released(to, false)
	await _settle_standee(pst, target)
	_check(pc.position == target, "the drop moves %s to %s" % [pc.name, pc.position])


func _browser_move_in_3d(t3: Tabletop3DController, enc: EncounterState) -> void:
	if not use_browser:
		return
	var pc := _first_pc(enc)
	var target := pc.position + Vector2i(0, 1)
	if not enc.geometry.in_bounds(target) or enc.has_wall(target):
		target = pc.position - Vector2i(0, 1)
	await _eval("sendTokenMove('%s', %d, %d)" % [pc.id, target.x, target.y])
	var st: StandeeMiniature = t3.standees[pc.id]
	await _settle_standee(st, target)
	var center := Vector2(target) + Vector2.ONE * st.footprint * 0.5
	_check(pc.position == target and Vector2(st.position.x, st.position.z).is_equal_approx(center),
		"a move from the browser moves the 3D standee (%s), logged as a player move: %s" % [pc.position, str(enc.log.get_entries()[-1]["text"])])
	await _browser_shot("browser_3d")


func _back_to_2d(t3: Tabletop3DController, enc: EncounterState) -> TabletopController:
	t3.hud.switch_view_requested.emit(&"2d")
	var t2 := await _wait_2d()
	if t2 == null:
		return null
	_check(t2.tokens.size() == enc.creatures.size() and t2.effect_items.size() == enc.effects.size(), "back in 2D: every creature and effect")
	if use_browser:
		_check(PV.get_client_count() == 1, "the browser is still connected after 3D -> 2D")
	await _frames(10)
	await _shot("2d_back_from_3d")
	return t2


func _browser_move_in_2d(t2: TabletopController, enc: EncounterState) -> void:
	if not use_browser:
		return
	var pc := _first_pc(enc)
	var target := pc.position + Vector2i(1, 0)
	if not enc.geometry.in_bounds(target) or enc.has_wall(target):
		target = pc.position - Vector2i(1, 0)
	await _eval("sendTokenMove('%s', %d, %d)" % [pc.id, target.x, target.y])
	var tok: TokenItem = t2.tokens[pc.id]
	var want := enc.geometry.footprint_center(target, pc.get_footprint())
	var t0 := Time.get_ticks_msec()
	while not (pc.position == target and tok.position.is_equal_approx(want)) and Time.get_ticks_msec() - t0 < 6000:
		await tree.process_frame
	_check(pc.position == target and tok.position.is_equal_approx(want),
		"a move from the browser moves the 2D token (%s), logged as a player move: %s" % [pc.position, str(enc.log.get_entries()[-1]["text"])])
	await _shot("2d_after_browser_move")


func _exit_and_relaunch(t2: TabletopController) -> void:
	var pc_positions := {}
	for c in t2.encounter.creatures:
		pc_positions[c.id] = c.position
	t2.hud.exit_requested.emit()
	await _frames(8)
	var l := tree.current_scene as LauncherUI
	_check(l != null and S.encounter == null, "Exit saves and returns to the launcher")
	_check(PV.is_running(), "the player view keeps running in the launcher")
	if l == null:
		return
	l.tab_container.current_tab = 1
	await _frames(10)
	await _shot("launcher_after_exit")
	var t2b := await _launch_2d(l)
	if t2b == null:
		return
	var enc: EncounterState = S.encounter
	var flayer := _by_name(enc, "Mind Flayer")
	var rat := _by_name(enc, "Giant Rat")
	var beholder := _by_name(enc, "Beholder")
	var added := _by_name(enc, str(remembered.get("added", "")))
	var same_positions := true
	for id in pc_positions:
		var c := enc.get_creature(id)
		same_positions = same_positions and c != null and c.position == pc_positions[id]
	_check(flayer != null and flayer.hp == int(remembered["flayer_hp"]), "relaunch: the Mind Flayer keeps its HP (%d)" % flayer.hp)
	_check(rat != null and rat.ac == int(remembered["rat_ac"]), "relaunch: the Giant Rat keeps AC 17")
	_check(beholder != null and beholder.conditions == remembered["conditions"], "relaunch: the Beholder keeps its conditions %s" % str(beholder.conditions))
	_check(added != null and t2b.tokens.has(added.id), "relaunch: the added Bugbear is still there")
	_check(enc.walls.size() == int(remembered["walls"]) and enc.effects.size() == int(remembered["effects"]),
		"relaunch: %d walls and %d effects" % [enc.walls.size(), enc.effects.size()])
	_check(same_positions, "relaunch: every creature stands where it was left")
	_check(t2b.map_layer.is_living_enabled(), "relaunch: the living map is still on")
	await _frames(20)
	await _shot("2d_relaunched")
	t2b.hud.exit_requested.emit()
	await _frames(8)


# ---- the Swamp video map

func _session_video() -> void:
	var l := await _open_launcher()
	if l == null:
		return
	_check(l.select_map_file("Swamp", SWAMP_MAP), "Swamp / %s selected" % SWAMP_MAP)
	await _frames(20)
	await _shot("launcher_swamp")
	var t2 := await _launch_2d(l)
	if t2 == null:
		return
	var enc: EncounterState = S.encounter
	for i in 3000:
		if t2.map_layer.get_video_status() in [MapLayer.STATUS_PLAYING, MapLayer.STATUS_UNAVAILABLE]:
			break
		await tree.process_frame
	_check(t2.map_layer.get_video_status() == MapLayer.STATUS_PLAYING, "the Swamp mp4 plays in 2D (%s %s)" % [
		t2.map_layer.get_video_status(), t2.map_layer.get_video_status_detail()])
	_check(enc.geometry.map_px == Vector2(1920, 1080), "video geometry from the mp4 header: %s" % enc.geometry.map_px)
	await _frames(40)
	await _shot("video_2d")
	if use_browser:
		_check(await _wait("state.is_video_map === true && mapImg && mapImg.tagName === 'VIDEO'", 15.0), "the browser switched to the <video> map")
		_check(await _wait("mapImg.readyState >= 3 && mapImg.videoWidth === 1920 && mapImg.currentTime > 0.3", 30.0), "the mp4 streams and plays in the browser")
		await _browser_shot("browser_video")
	t2.hud.switch_view_requested.emit(&"3d")
	var t3 := await _wait_3d()
	if t3 == null:
		return
	for i in 600:
		if t3.board.map_layer.get_video_status() == MapLayer.STATUS_PLAYING:
			break
		await tree.process_frame
	await _frames(40)
	_check(t3.board.map_layer.get_video_status() == MapLayer.STATUS_PLAYING and t3.board.get_map_texture() == t3.board.map_layer.get_map_texture(),
		"the video plays on the 3D board")
	await _shot("video_3d")
	t3.hud.exit_requested.emit()
	await _frames(8)
	_check(tree.current_scene is LauncherUI, "exit from the video map")


# ---- browser driver (tests/net/browser_probe.py over stdin/stdout JSON lines)

func _start_browser() -> bool:
	var out := []
	if OS.execute("python3", ["-c", "import websockets"], out) != 0:
		_check(false, "python3 websockets available for the browser")
		return false
	var script := ProjectSettings.globalize_path("res://tests/net/browser_probe.py")
	var h: Dictionary = OS.execute_with_pipe("python3", ["-u", script], false)
	if h.is_empty() or int(h.get("pid", -1)) <= 0:
		_check(false, "browser probe starts")
		return false
	_pid = int(h["pid"])
	_pipe = h["stdio"]
	var r := await _browser("open", {"url": "http://127.0.0.1:%d/" % PV.get_port(), "width": 1280, "height": 800,
		"profile_dir": fixture.path_join("chrome")}, 40000)
	return _check(r.get("ok", false), "headless Chromium opened the player page (%s)" % str(r.get("error", "")))


func _stop_browser() -> void:
	if _pid > 0 and OS.is_process_running(_pid):
		await _browser("quit", {}, 15000)
		var t0 := Time.get_ticks_msec()
		while OS.is_process_running(_pid) and Time.get_ticks_msec() - t0 < 10000:
			await tree.process_frame
		if OS.is_process_running(_pid):
			OS.kill(_pid)
	_pid = -1
	_pipe = null


func _browser(cmd: String, args: Dictionary = {}, timeout_ms: int = 20000) -> Dictionary:
	if _pipe == null:
		return {}
	_next_id += 1
	var id := _next_id
	var msg := args.duplicate()
	msg["cmd"] = cmd
	msg["id"] = id
	_pipe.store_line(JSON.stringify(msg))
	_pipe.flush()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		_drain()
		if _pending.has(id):
			var r: Dictionary = _pending[id]
			_pending.erase(id)
			return r
		if not OS.is_process_running(_pid):
			return {}
		await tree.process_frame
	return {}


func _drain() -> void:
	if _pipe == null:
		return
	var txt := _pipe.get_as_text()
	if txt == "":
		return
	_buf += txt
	while true:
		var nl := _buf.find("\n")
		if nl < 0:
			break
		var line := _buf.substr(0, nl).strip_edges()
		_buf = _buf.substr(nl + 1)
		if line == "":
			continue
		var v: Variant = JSON.parse_string(line)
		if typeof(v) == TYPE_DICTIONARY and v.has("id") and v["id"] != null:
			_pending[int(v["id"])] = v


func _eval(expr: String) -> Variant:
	var r := await _browser("eval", {"expr": expr})
	return r.get("value")


func _wait(expr: String, timeout_s: float = 10.0) -> bool:
	var r := await _browser("wait", {"expr": expr, "timeout": timeout_s}, int(timeout_s * 1000.0) + 5000)
	return r.get("ok", false)


func _browser_shot(step: String) -> void:
	shot_no += 1
	var p := out_dir.path_join("%02d_%s_%s.png" % [shot_no, step, tag])
	var r := await _browser("shot", {"path": p})
	_check(r.get("ok", false) and FileAccess.file_exists(p), "browser screenshot " + p.get_file())
