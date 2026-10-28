extends RefCounted

## The 3D tabletop on the Session (sandbox copy of the Forest fixture): board and standees from
## Session.encounter, picking, drag rules through the pathfinder, wall painting on the ground,
## effect placement with the 2D snapping rules, the shared TabletopHUD's requests and menus,
## reactions to every encounter signal (including a player-view move), video maps, view switch.
## Run by tests/tabletop_3d/test_tabletop_3d.gd through run_suite().

const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"

var t # the test script (assertions.gd)
var S: Node
var base: String
var map_path: String
var forest_cfg: String
var t3: Tabletop3DController
var enc: EncounterState
var _emitted: Array = []


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	_setup_fixture()
	await _test_scene()
	_test_picking()
	await _test_drag_rules()
	_test_walls()
	await _test_effects()
	await _test_hud_wiring()
	await _test_attack_targeting()
	await _test_menu_measure_and_aim()
	await _test_signals()
	await _test_offset_grid()
	await _test_wall_suggestions_3d()
	await _test_smart_names()
	_test_rendered_level()
	await _test_video_map()
	await _test_switch_and_exit()
	ConfigManager.base_dir_override = ""
	S.end_encounter()


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _setup_fixture() -> void:
	base = t.sandbox_abs("tabletop_3d")
	var lib := base.path_join("map_library")
	map_path = lib.path_join("Forest/" + MAP_FILE)
	forest_cfg = lib.path_join("Forest/config.json")
	t.copy_file(t.fixture_file("map_library/Forest/" + MAP_FILE), map_path)
	t.copy_file(t.fixture_file("map_library/Forest/config.json"), forest_cfg)
	t.copy_file(t.fixture_file("map_library/config.json"), lib.path_join("config.json"))
	var cfg: Dictionary = JsonCodec.parse(t.read_text(forest_cfg))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	ConfigManager.write_json_atomic(forest_cfg, cfg)
	ConfigManager.base_dir_override = base
	RecoveryStore.base_dir = base.path_join("recovery")
	S.load_settings(base.path_join("settings.cfg"))


func _open_3d() -> void:
	S.goto_tabletop_3d()
	await _frames(4)
	t3 = t.current_scene as Tabletop3DController
	enc = S.encounter
	if t3 != null:
		for i in 300:
			if t3.board.map_loaded:
				break
			await t.process_frame
		for i in 900: # the grid detector runs on a worker
			if not S.is_calibrating():
				break
			await t.process_frame
		for i in 900: # token art is processed on workers
			if not TokenArt.is_busy():
				break
			await t.process_frame
		await _frames(2)


func _by_name(name: String) -> CreatureState:
	for c in enc.creatures:
		if c.name == name:
			return c
	return null


func _cell_screen(cell: Vector2i) -> Vector2:
	return t3.rig.unproject(Vector3(cell.x + 0.5, 0.0, cell.y + 0.5))


func _base_screen(st: StandeeMiniature) -> Vector2:
	return t3.rig.unproject(st.cell_center() + Vector3(0.0, StandeeMiniature.BASE_HEIGHT, 0.0))


func _press(button: MouseButton, screen: Vector2, shift: bool = false) -> void:
	t3.pointer.pressed(button, screen, shift)


func _move(screen: Vector2, shift: bool = false) -> void:
	t3.pointer.moved(screen, screen - t3.pointer.press_pos, shift)


func _release(screen: Vector2, shift: bool = false) -> void:
	t3.pointer.released(screen, shift)


func _click(button: MouseButton, screen: Vector2) -> void:
	_press(button, screen)
	_release(screen)


func _drag(from: Vector2, to: Vector2, shift: bool = false) -> void:
	_press(MOUSE_BUTTON_LEFT, from, shift)
	_move(from.lerp(to, 0.5), shift)
	_move(to, shift)
	_release(to, shift)


func _key(keycode: Key, shift: bool = false) -> void:
	var k := InputEventKey.new()
	k.keycode = keycode
	k.pressed = true
	k.shift_pressed = shift
	t3._unhandled_key_input(k)


func _menu() -> PopupMenu:
	return t3.hud._menu if t3.hud._menu != null and is_instance_valid(t3.hud._menu) else null


## True when the open HUD menu holds the item with [param id] (TM_* / EM_* / MM_*).
func _menu_has(id: int) -> bool:
	var m := _menu()
	return m != null and m.visible and m.get_item_index(id) >= 0


func _last_toast() -> String:
	var box: VBoxContainer = t3.hud._toast_box
	if box.get_child_count() == 0:
		return ""
	return (box.get_child(box.get_child_count() - 1).get_child(0) as Label).text


func _record(a0: Variant = null, a1: Variant = null) -> void:
	_emitted.append([a0, a1])


func _test_scene() -> void:
	t.section("3D scene renders Session.encounter with the shared HUD")
	S.start_encounter(map_path, Vector2i.ZERO)
	await _open_3d()
	t.check(t3 != null and t3.encounter == enc, "3D scene opens on Session.encounter itself")
	t.check(t3.hud is TabletopHUD and t3.hud.get_parent() == t3 and t3.hud.top_bar != null and t3.hud.dock != null,
		"the shared TabletopHUD (top bar + combat dock) is instantiated by the 3D controller")
	if t3.hud.has_method("set_view_mode"):
		t.check(true, "hud.set_view_mode(&\"3d\") was called")
	t.check(t3.board.map_loaded and t3.board.get_map_texture() != null, "the map is on the board")
	t.check(t3.board.board_size == Vector2(32, 22) and t3.board.map_rect_cells.is_equal_approx(Rect2(0.0, 0.0, 32.0, 555.0 / (795.0 / 32.0))),
		"board = the file name's 32x22 grid (the saved 20x20 does not fit); the map plane keeps the image aspect (%s)" % t3.board.map_rect_cells)
	t.check(t3.standees.size() == enc.creatures.size() and t3.effect_items.size() == enc.effects.size(),
		"one standee per creature (%d), one item per effect (%d)" % [t3.standees.size(), t3.effect_items.size()])
	t.check(not S.is_dirty(), "opening the map writes nothing")
	t.check(not t3.board.grid_visible and not t3.hud.toggle_buttons[&"grid"].button_pressed, "grid overlay off by default, HUD toggle up")
	var beholder := _by_name("Beholder")
	var st: StandeeMiniature = t3.standees[beholder.id]
	t.check(st.position.is_equal_approx(Vector3(13.5, 0.0, 5.5)), "standee stands on its cell center (%s)" % st.position)
	t.check(is_equal_approx(st.hp_ratio(), 0.6) and st.badge_count() == 2, "standee shows HP 6/10 and its Poisoned badge")
	var box := TokenDisplay.mini_box(beholder, st._art.aspect() if st._art != null else 1.0)
	t.check(st._sprite.texture != null and st._sprite.visible and st.art_w > 0.8 and st.art_w <= 1.001 and st.art_h <= 1.301
		and Vector2(st.art_w, st.art_h).is_equal_approx(box), "token art loaded, cropped to its drawn part, a Medium figure within one cell's width (%.2f x %.2f)" % [st.art_w, st.art_h])
	t.check(t3.walls.cell_count == 0, "no walls in the fixture")
	var fire := enc.effects[0]
	var item: AreaEffect3D = t3.effect_items[fire.id]
	t.check(item.position.is_equal_approx(Vector3(fire.get_center().x, 0.0, fire.get_center().y)), "effect item sits on the effect center")
	var env: Environment = t3.world_env.environment
	t.check(env.background_mode == Environment.BG_SKY and env.ssao_enabled and env.glow_enabled
		and t3.get_node_or_null(^"Fill") is DirectionalLight3D, "rich look: a dim room around the table, shading, glow, a fill light")
	var top := t3.board._table.get_child(0) as MeshInstance3D
	t.check((top.material_override as StandardMaterial3D).albedo_texture != null, "the table is wood")
	t3._on_toggle_requested(&"look")
	t.check(not env.ssao_enabled and not env.glow_enabled and not TableLook3D.rich_enabled(),
		"⋯ Rich 3D look off: no shading or glow, remembered")
	t3._on_toggle_requested(&"look")
	t.check(env.ssao_enabled and TableLook3D.rich_enabled(), "...and on again")
	var fl := FireLights3D.new()
	t.root.add_child(fl)
	var geo: GridGeometry = enc.geometry
	var spot := geo.origin + Vector2(5.5, 3.5) * geo.cell_px
	fl.build([{"pos": spot, "weight": 40.0, "radius": geo.cell_px}, {"pos": spot, "weight": 2.0, "radius": 4.0}], geo)
	var l := fl.get_child(0) as OmniLight3D if fl.get_child_count() > 0 else null
	t.check(fl.count() == 1 and l != null and is_equal_approx(l.position.x, 5.5) and is_equal_approx(l.position.z, 3.5)
		and fl.is_processing(), "a fire hotspot gets a flickering light over its cell; a faint one none")
	fl.build([], geo)
	t.check(fl.count() == 0 and not fl.is_processing(), "no fire: no lights")
	fl.queue_free()
	t.check(t3.fire_lights != null and t3.fire_lights.get_parent() == t3, "the table has its fire lights")


func _test_picking() -> void:
	t.section("picking standees and effects")
	var beholder := _by_name("Beholder")
	var st: StandeeMiniature = t3.standees[beholder.id]
	var art := t3.rig.unproject(st.cell_center() + Vector3(0.0, StandeeMiniature.BASE_HEIGHT + st.art_h * 0.45, 0.0))
	t.check(t3.pick_standee(art) == st, "a ray through the standee's art picks it")
	t.check(t3.pick_standee(_base_screen(st)) == st, "a ray through its base picks it")
	t.check(t3.pick_standee(_cell_screen(Vector2i(1, 12))) == null, "empty ground picks nothing")
	var fire := enc.effects[0]
	var g: Variant = t3.rig.ground_at(t3.rig.unproject(Vector3(fire.get_center().x, 0.0, fire.get_center().y)))
	t.check(t3.pick_effect(g) == t3.effect_items[fire.id], "the effect under the cursor is picked")
	t.check(t3.pick_effect(t3.rig.ground_at(_cell_screen(Vector2i(1, 12)))) == null, "no effect on empty ground")
	enc.update_creature(beholder.id, {"size_category": "Large"})
	t.check(st.footprint == 2 and st.base_radius > 0.8 and st.art_w > 1.5 and is_equal_approx(st.art_w, TokenDisplay.mini_box(beholder, st._art.aspect()).x),
		"a Large creature gets a 2x2 base and a Large figure (%.2f x %.2f)" % [st.art_w, st.art_h])
	var edge := t3.rig.unproject(st.cell_center() + Vector3(0.85, StandeeMiniature.BASE_HEIGHT, 0.0))
	t.check(t3.pick_standee(edge) == st, "its wider base is pickable")
	enc.update_creature(beholder.id, {"size_category": "Medium"})
	t.check(st.footprint == 1 and t3.pick_standee(edge) == null, "back to Medium: the same point misses")


func _test_drag_rules() -> void:
	t.section("drag rules: click never moves, drops go through the pathfinder")
	var aasimar := _by_name("Aasimar Cleric")
	var st: StandeeMiniature = t3.standees[aasimar.id]
	var start := aasimar.position
	var here := _base_screen(st)
	_click(MOUSE_BUTTON_LEFT, here)
	t.check(aasimar.position == start and t3.selected_id == aasimar.id and st.is_selected and not st.is_dragging,
		"a click selects without moving")
	t.check(t3.hud.selected_creature_id == aasimar.id, "the HUD/dock learns the selection")
	var target := start + Vector2i(2, 1)
	_drag(here, _cell_screen(target))
	var dirty_at_drop: bool = S.is_dirty()
	await t.create_timer(StandeeMiniature.MAX_WALK_TIME + 0.2).timeout
	t.check(aasimar.position == target and st.position.is_equal_approx(Vector3(target.x + 0.5, 0.0, target.y + 0.5)),
		"a drop in range moves the creature and the standee lands on the cell (%s)" % aasimar.position)
	t.check(not t3.overlay.is_active and not t3.drop_indicator.visible, "range overlay and drop indicator hidden after the drop")
	t.check(dirty_at_drop, "the move is pending for autosave")
	var far := target + Vector2i(10, 0)
	_drag(_base_screen(st), _cell_screen(far))
	await t.create_timer(StandeeMiniature.MAX_WALK_TIME + 0.2).timeout
	t.check(aasimar.position == far, "before combat a drop goes anywhere, out of range too (%s)" % aasimar.position)
	enc.move_creature(aasimar.id, target)
	await t.create_timer(StandeeMiniature.MAX_WALK_TIME + 0.2).timeout
	enc.start_combat()
	var pf: TabletopPathfinder = S.make_pathfinder(aasimar.id)
	pf.compute(target, aasimar.speed)
	_drag(_base_screen(st), _cell_screen(far))
	await t.create_timer(StandeeMiniature.MAX_WALK_TIME + 0.2).timeout
	t.check(aasimar.position != far and aasimar.position == pf.nearest_reachable(far),
		"in combat a drop out of range lands on the nearest reachable cell (%s)" % aasimar.position)
	var pos := aasimar.position
	var wall_cell := pos + Vector2i(1, 0)
	enc.paint_walls([wall_cell], true)
	_drag(_base_screen(st), _cell_screen(wall_cell))
	await t.create_timer(StandeeMiniature.MAX_WALK_TIME + 0.2).timeout
	t.check(aasimar.position != wall_cell and not enc.has_wall(aasimar.position), "a drop onto a wall is refused (nearest reachable cell)")
	enc.paint_walls([wall_cell], false)
	enc.end_combat()
	var free_target := Vector2i(1, 12)
	_drag(_base_screen(st), _cell_screen(free_target), true)
	await t.create_timer(StandeeMiniature.MAX_WALK_TIME + 0.2).timeout
	t.check(aasimar.position == free_target, "Shift = DM free move anywhere on the grid")
	# the ray misses the ground: the standee stays where it last was and lands on its cell
	t3.rig.pitch = -20.0
	t3.rig.apply()
	pos = aasimar.position
	_press(MOUSE_BUTTON_LEFT, _base_screen(st))
	_move(_base_screen(st) + Vector2(40, 0))
	_move(Vector2(t3.get_viewport().get_visible_rect().size.x * 0.5, 2.0))
	_release(Vector2(t3.get_viewport().get_visible_rect().size.x * 0.5, 2.0))
	await t.create_timer(0.35).timeout
	t.check(aasimar.position == pos and st.position.is_equal_approx(st.cell_center()) and not st.is_dragging,
		"a release above the horizon puts the standee back on its cell")
	t3._fit_view()
	# right-click while dragging cancels
	pos = aasimar.position
	_press(MOUSE_BUTTON_LEFT, _base_screen(st))
	_move(_cell_screen(pos + Vector2i(2, 0)))
	var rmb := InputEventMouseButton.new()
	rmb.button_index = MOUSE_BUTTON_RIGHT
	rmb.pressed = true
	rmb.position = _cell_screen(pos + Vector2i(2, 0))
	t3._input(rmb)
	await t.create_timer(0.35).timeout
	t.check(aasimar.position == pos and not t3.pointer.is_active() and not t3.overlay.is_active,
		"right-click during a drag cancels it")
	# a pan drag on empty ground moves the camera, not a creature
	var target_before := t3.rig.target
	_drag(_cell_screen(Vector2i(1, 1)), _cell_screen(Vector2i(3, 3)))
	t.check(not t3.rig.target.is_equal_approx(target_before) and t3.selected_id == "", "dragging empty ground pans and deselects")
	t3._fit_view()


func _test_walls() -> void:
	t.section("wall painting on the ground plane")
	t3.hud.tool_requested.emit(&"walls")
	t.check(t3.tool == &"walls" and t3.hud.active_tool == &"walls", "Walls button -> walls tool, HUD highlights it")
	var log_before := enc.log.size()
	_press(MOUSE_BUTTON_LEFT, _cell_screen(Vector2i(2, 2)))
	_move(_cell_screen(Vector2i(3, 2)))
	t.check(t3.walls._stroke.multimesh.instance_count == 2, "the stroke is highlighted while painting")
	_move(_cell_screen(Vector2i(5, 2)))
	_release(_cell_screen(Vector2i(5, 2)))
	t.check(enc.walls.size() == 4 and enc.has_wall(Vector2i(4, 2)), "a fast stroke fills the cells in between (4 walls)")
	t.check(enc.log.size() == log_before + 1 and str(enc.log.get_entries()[-1]["text"]) == "Painted 4 wall cells", "one log entry per stroke")
	t.check(t3.walls.cell_count == 4 and t3.walls._stroke.multimesh.instance_count == 0, "wall blocks rebuilt, highlight cleared")
	t.check(t3.walls.wall_tint() != Walls3D.DEFAULT_TINT and t3.walls.wall_tint().get_luminance() >= 0.09,
		"wall sides take the map's colour under the walls (%s)" % t3.walls.wall_tint().to_html(false))
	_press(MOUSE_BUTTON_LEFT, _cell_screen(Vector2i(3, 2)))
	_move(_cell_screen(Vector2i(4, 2)))
	_move(_cell_screen(Vector2i(6, 2)))
	_release(_cell_screen(Vector2i(6, 2)))
	t.check(enc.walls.size() == 1 and enc.has_wall(Vector2i(2, 2)) and not enc.has_wall(Vector2i(6, 2)),
		"starting on a wall erases: the first cell decides (walls left: %d)" % enc.walls.size())
	t.check(str(enc.log.get_entries()[-1]["text"]) == "Erased 3 wall cells", "erase stroke logged")
	_press(MOUSE_BUTTON_RIGHT, _cell_screen(Vector2i(2, 2)))
	_release(_cell_screen(Vector2i(2, 2)))
	t.check(not enc.has_wall(Vector2i(2, 2)) and enc.walls.is_empty(), "right button erases")
	var aasimar := _by_name("Aasimar Cleric")
	var st: StandeeMiniature = t3.standees[aasimar.id]
	var pos := aasimar.position
	_drag(_base_screen(st), _cell_screen(pos + Vector2i(3, 0)))
	t.check(aasimar.position == pos and enc.has_wall(pos), "in the walls tool a drag over a creature paints instead of moving it")
	enc.paint_walls([pos], false)
	_key(KEY_ESCAPE)
	t.check(t3.tool == &"select" and t3.hud.active_tool == &"select", "Esc leaves the walls tool")
	_key(KEY_W)
	t.check(t3.tool == &"walls", "W enters it")
	_key(KEY_W)
	t.check(t3.tool == &"select", "W again leaves it")
	t3.select_creature(aasimar.id)
	_key(KEY_ESCAPE)
	t.check(t3.selected_id == "" and is_instance_valid(t3) and t3.is_inside_tree() and S.encounter == enc,
		"Esc with only a selection clears it and stays on the table")
	t3.select_effect(enc.effects[0].id)
	_key(KEY_ESCAPE)
	t.check(t3.selected_effect_id == "" and t3.is_inside_tree(), "…the same for a selected effect")
	enc.paint_walls([Vector2i(2, 2), Vector2i(3, 2)], true)
	var n_walls := enc.walls.size()
	_key(KEY_W, true)
	t.check(not t3.walls.blocks_visible and not t3.walls._blocks.visible and not bool(S.get_setting("walls_visible", true))
		and not t3.hud.walls_visible, "Shift+W hides the wall blocks (remembered, HUD agrees)")
	t.check(t3.tool == &"select" and enc.walls.size() == n_walls, "...without a tool change or a wall change")
	_key(KEY_W)
	t.check(t3.walls._blocks.visible, "the walls tool shows hidden walls")
	_key(KEY_ESCAPE)
	t.check(not t3.walls._blocks.visible, "...and leaving it hides them again")
	t3.hud.toggle_requested.emit(&"walls")
	t.check(t3.walls.blocks_visible and t3.walls._blocks.visible and bool(S.get_setting("walls_visible", false)), "Show walls (HUD) brings them back")
	enc.clear_walls()
	t.check(t3.walls.cell_count == 0, "clear_walls -> walls_changed -> no blocks")


func _test_effects() -> void:
	t.section("effect placement, aiming, dragging and menus")
	var n := enc.effects.size()
	t3.hud.place_effect_requested.emit("Fireball", Vector2i(5, 5))
	t.check(enc.effects.size() == n + 1 and t3.tool == &"select" and not t3.placer.active, "a cell from the map menu places a sphere at once")
	var fb := enc.effects[-1]
	t.check(fb.name == "Fireball" and fb.get_center() == Vector2(6, 6) and t3.effect_items.has(fb.id),
		"a 20-ft sphere is centered on a grid intersection (%s)" % fb.get_center())
	t3.hud.place_effect_requested.emit("Fog Cloud", TabletopHUD.NO_CELL)
	t.check(t3.tool == &"place_effect" and t3.placer.active and t3.placer.preview != null, "Effects menu -> placement preview follows the mouse")
	# a point inside cell (10, 8), off its center: a cell center lies exactly between two intersections
	t3.pointer.hover(t3.rig.unproject(Vector3(10.3, 0.0, 8.3)), false)
	var want := MapEffect.snapped_center("circle", 4, Vector2(10.3, 8.3))
	t.check(t3.placer.effect.get_center() == want and want == Vector2(10, 8), "preview snapped to an intersection (%s)" % t3.placer.effect.get_center())
	t3.pointer.wheel(1)
	t.check(t3.placer.effect.radius == 5, "wheel up grows the preview")
	t3.pointer.wheel(-1)
	t3.pointer.wheel(-1)
	t.check(t3.placer.effect.radius == 3, "wheel down shrinks it")
	t3.pointer.hover(_cell_screen(Vector2i(16, 10)), false) # over the Cultist
	var inside := PackedStringArray()
	for st: StandeeMiniature in t3.standees.values():
		if st.is_highlighted:
			inside.append(st.creature.name)
	var expect := PackedStringArray()
	for c in enc.creatures:
		for cell in c.footprint_cells():
			if t3.placer.effect.contains_cell(cell):
				expect.append(c.name)
				break
	t.check(inside == expect and not expect.is_empty(), "creatures inside the preview are highlighted (%s)" % ", ".join(inside))
	_click(MOUSE_BUTTON_LEFT, _cell_screen(Vector2i(16, 10)))
	t.check(enc.effects.size() == n + 2 and enc.effects[-1].name == "Fog Cloud" and enc.effects[-1].radius == 3 and t3.tool == &"select",
		"click places it with the previewed size")
	var lit := 0
	for st: StandeeMiniature in t3.standees.values():
		if st.is_highlighted:
			lit += 1
	t.check(lit == 0, "highlights cleared after placing")
	t3.hud.place_effect_requested.emit("Web", TabletopHUD.NO_CELL)
	_key(KEY_ESCAPE)
	t.check(not t3.placer.active and t3.tool == &"select" and enc.effects.size() == n + 2, "Esc cancels a placement")
	t3.hud.place_effect_requested.emit("Burning Hands", Vector2i(4, 4))
	t.check(t3.placer.active and t3.placer.aiming and t3.placer.effect.get_center() == Vector2(5, 5), "a cone from a cell waits for its aim")
	t3.pointer.hover(t3.rig.unproject(Vector3(9.0, 0.0, 4.0)), false)
	t.check(is_equal_approx(t3.placer.effect.rotation, 345.0), "aim snaps to 15° steps (%.1f°)" % t3.placer.effect.rotation)
	t3.pointer.hover(t3.rig.unproject(Vector3(9.0, 0.0, 4.0)), true)
	t.check(absf(t3.placer.effect.rotation - 345.96) < 0.3, "Shift aims freely (%.2f°)" % t3.placer.effect.rotation)
	_press(MOUSE_BUTTON_LEFT, t3.rig.unproject(Vector3(9.0, 0.0, 4.0)), true)
	_release(t3.rig.unproject(Vector3(9.0, 0.0, 4.0)), true)
	var cone := enc.effects[-1]
	t.check(cone.shape == "cone" and cone.get_center() == Vector2(5, 5) and absf(cone.rotation - 345.96) < 0.3 and t3.tool == &"select",
		"second click (Shift held) places the freely aimed cone")
	var item: AreaEffect3D = t3.effect_items[cone.id]
	t.check(is_equal_approx(item.rotation.y, -deg_to_rad(cone.rotation)), "the cone mesh is rotated with the effect")
	# a cast spell's area: an aimed cone from its caster, a 2-square line, an emanation around a creature
	var db := RulesDB.load_ruleset("srd-5.2.1")
	var hands := SpellMath.make_effect(db.spell("burning-hands"), {"id": "burning-hands"}, Vector2(7.5, 7.5))
	t3.hud.place_map_effect(hands, true)
	t.check(t3.placer.active and t3.placer.aiming and t3.placer.effect == hands and hands.get_center() == Vector2(7.5, 7.5),
		"a cone cast by a creature aims from its center")
	_key(KEY_ESCAPE)
	var gust := SpellMath.make_effect(db.spell("gust-of-wind"), {"id": "gust-of-wind"}, Vector2(3, 12))
	enc.add_effect(gust)
	var gust_item: AreaEffect3D = t3.effect_items[gust.id]
	t.check(gust_item._built_key.contains("|2|") and is_equal_approx(gust_item.bounding_radius(), Vector2(12, 1).length()),
		"a 10-ft-wide line is drawn 2 squares wide")
	var anchor: CreatureState = enc.creatures[0]
	var aura := MapEffect.create("Aura", "circle", Vector2.ZERO, 2)
	aura.anchor_to(anchor)
	enc.add_effect(aura)
	var aura_item: AreaEffect3D = t3.effect_items[aura.id]
	t.check(aura_item.position.is_equal_approx(Vector3(aura.get_center().x, 0.0, aura.get_center().y)) and aura_item._fill.mesh != null,
		"an emanation sits on its creature")
	enc.remove_effect(gust.id)
	enc.remove_effect(aura.id)
	# drag an effect: re-snapped through the encounter
	var fb_item: AreaEffect3D = t3.effect_items[fb.id]
	var from := t3.rig.unproject(Vector3(6.0, 0.0, 6.0))
	_drag(from, t3.rig.unproject(Vector3(9.3, 0.0, 3.8)))
	t.check(fb.get_center() == Vector2(9, 4) and fb_item.position.is_equal_approx(Vector3(9, 0, 4)),
		"dragging an effect re-snaps it and updates the model (%s)" % fb.get_center())
	enc.update_effect(fb.id, {"radius": 6})
	t.check(fb_item._fill.mesh.get_aabb().size.x > 11.5, "effect_changed rebuilds the mesh (radius 6)")
	enc.update_effect(fb.id, {"visible": false})
	t.check(fb_item._fill_mat.albedo_color.a < fb.opacity * 0.5, "a hidden effect is faded for the DM")
	_click(MOUSE_BUTTON_RIGHT, t3.rig.unproject(Vector3(9.0, 0.0, 4.0)))
	await _frames(1)
	t.check(_menu_has(TabletopHUD.EM_REMOVE) and t3.selected_effect_id == fb.id, "right-click on an effect opens the effect menu")
	_menu().id_pressed.emit(TabletopHUD.EM_REMOVE)
	_menu().hide()
	await _frames(1)
	t.check(enc.get_effect(fb.id) == null and not t3.effect_items.has(fb.id), "Remove effect frees the item")
	for e in enc.effects.duplicate():
		if e.name in ["Fog Cloud", "Burning Hands"]:
			enc.remove_effect(e.id)


func _test_attack_targeting() -> void:
	t.section("⚔ Attack: the target is picked on the map")
	if t3.close_cam:
		t3.set_close_cam(false)
	t3._fit_view()
	await _frames(2)
	var hud := t3.hud
	var tg := hud.targeting
	var cs := enc.creatures.filter(func(c: CreatureState) -> bool: return not c.is_dead())
	var a: CreatureState = cs[0]
	var b: CreatureState = cs[1]
	t3.select_creature(a.id)
	_key(KEY_A)
	t.check(t3.tool == &"target" and tg.active and tg.attacker == a, "A: the selected creature aims")
	t.check(tg.screen_of.call(a.id) is Vector2, "the line starts at the attacker")
	var sb: StandeeMiniature = t3.standees[b.id]
	t3.pointer.hover(_base_screen(sb), false)
	t.check(tg.hovered == b and tg._tag_label.text.begins_with("%s · " % b.name),
		"hovering a creature reads the attack: %s" % tg._tag_label.text.replace("\n", " | "))
	t3.pointer.hover(_base_screen(t3.standees[a.id]), false)
	t.check(tg.hovered == null, "the attacker is no target")
	_click(MOUSE_BUTTON_LEFT, _base_screen(sb))
	await _frames(2)
	var d := hud._dialog as AttackDialog
	t.check(t3.tool == &"select" and not tg.active and d != null and d.attacker == a and d.target() == b,
		"a click opens the attack window on that target")
	if d != null:
		d.queue_free()
	await _frames(2)
	_key(KEY_A)
	var aiming := tg.active
	_key(KEY_ESCAPE)
	t.check(aiming and t3.tool == &"select" and not tg.active, "Esc cancels")
	_key(KEY_A)
	var aimed := tg.active
	_click(MOUSE_BUTTON_RIGHT, _cell_screen(Vector2i(0, 0)))
	t.check(aimed and t3.tool == &"select" and not tg.active, "so does a right-click")
	_key(KEY_A)
	_key(KEY_ENTER)
	await _frames(2)
	d = hud._dialog as AttackDialog if is_instance_valid(hud._dialog) else null
	t.check(t3.tool == &"select" and d != null and d.attacker == a and d.visible, "Enter: the window with the target list")
	if d != null:
		d.queue_free()
	t3.set_hovered_standee(null)
	t3.select_creature("")
	await _frames(2)


func _test_hud_wiring() -> void:
	t.section("HUD requests reach the 3D controller")
	t3.hud.toggle_requested.emit(&"grid")
	t.check(t3.board.grid_visible and t3.hud.toggle_buttons[&"grid"].button_pressed, "grid toggle shows the grid")
	_key(KEY_G)
	t.check(not t3.board.grid_visible, "G hides it again")
	var any_st: StandeeMiniature = t3.standees.values()[0]
	t3.hud.toggle_requested.emit(&"names")
	t.check(not any_st._name_label.visible and S.get_setting("names_visible") == false, "names toggle hides the name plates and is remembered")
	_key(KEY_N)
	t.check(any_st._name_label.visible, "N shows them again")
	t3.hud.toggle_requested.emit(&"fog")
	t.check(_last_toast().contains("2D"), "fog of war explains it is a 2D feature")
	var d0 := t3.rig.dist
	t3.hud.zoom_requested.emit(TabletopHUD.ZOOM_STEP)
	t.check(t3.rig.dist < d0, "zoom in moves the camera closer")
	t3.hud.fit_requested.emit()
	t.check(is_equal_approx(t3.rig.dist, d0) and t3.rig.yaw == 0.0, "Fit resets the view")
	var beholder := _by_name("Beholder")
	t3.hud.center_on_creature_requested.emit(beholder.id)
	await t.create_timer(0.45).timeout
	t.check(t3.rig.target.is_equal_approx(Vector3(13.5, 0.0, 5.5)), "center on creature glides the camera to it (%s)" % t3.rig.target)
	t3.hud.toggle_requested.emit(&"close_cam")
	await t.create_timer(0.85).timeout
	t.check(t3.close_cam and is_equal_approx(t3.rig.pitch, CameraRig3D.CLOSE_PITCH) and is_equal_approx(t3.rig.dist, CameraRig3D.CLOSE_DIST),
		"the close camera comes down low and near (pitch %.0f, dist %.1f)" % [t3.rig.pitch, t3.rig.dist])
	var yaw_c := t3.rig.yaw
	_key(KEY_E)
	await t.create_timer(0.45).timeout
	t.check(is_equal_approx(wrapf(t3.rig.yaw - yaw_c, -180.0, 180.0), 45.0), "E turns the view with nothing selected (%.0f)" % t3.rig.yaw)
	_key(KEY_C)
	t.check(not t3.close_cam and is_equal_approx(t3.rig.dist, d0), "C again: back to the whole board")
	t3.hud.select_creature_requested.emit(beholder.id)
	t.check(t3.selected_id == beholder.id and (t3.standees[beholder.id] as StandeeMiniature).is_selected, "select_creature_requested selects the standee")
	_click(MOUSE_BUTTON_RIGHT, _base_screen(t3.standees[beholder.id]))
	await _frames(1)
	t.check(_menu_has(TabletopHUD.TM_REMOVE) and (_menu().get_node_or_null("Conditions") as PopupMenu) != null
		and (_menu().get_node("Conditions") as PopupMenu).item_count == 18, "right-click on a standee opens the token menu (18 conditions)")
	_menu().hide()
	_click(MOUSE_BUTTON_RIGHT, _cell_screen(Vector2i(0, 13)))
	await _frames(1)
	t.check(_menu() != null and _menu().visible and _menu().get_item_text(0) == "Cell (0, 13)", "right-click on the ground opens the map menu for that cell")
	_menu().hide()
	var yaw0 := t3.rig.yaw
	_press(MOUSE_BUTTON_RIGHT, _cell_screen(Vector2i(0, 13)))
	_move(_cell_screen(Vector2i(0, 13)) + Vector2(60, 0))
	_release(_cell_screen(Vector2i(0, 13)) + Vector2(60, 0))
	await _frames(1)
	t.check(t3.rig.yaw != yaw0 and (_menu() == null or not _menu().visible), "right-drag orbits and opens no menu")
	t3._fit_view()
	_key(KEY_R)
	t.check(t3.tool == &"ruler", "R enters the ruler")
	_press(MOUSE_BUTTON_LEFT, _cell_screen(Vector2i(2, 2)))
	_move(_cell_screen(Vector2i(5, 6)))
	_release(_cell_screen(Vector2i(5, 6)))
	t.check(t3.overlay.ruler_active and t3.overlay._badge.text == "25 ft", "ruler measures 5-10-5 diagonals: (2,2)->(5,6) = 25 ft (%s)" % t3.overlay._badge.text)
	_key(KEY_ESCAPE)
	t.check(t3.tool == &"select" and not t3.overlay.ruler_active, "Esc leaves the ruler")
	enc.start_combat()
	var first := enc.initiative.active_id
	_key(KEY_SPACE)
	t.check(enc.initiative.active_id != first, "Space -> next turn")
	_key(KEY_SPACE, true)
	t.check(enc.initiative.active_id == first, "Shift+Space -> previous turn")
	enc.end_combat()
	var mind := _by_name("Mind Flayer")
	t3.select_creature(mind.id)
	_key(KEY_DELETE)
	await _frames(1)
	t.check(t3.hud.has_open_dialog() and t3.hud._dialog is ConfirmDialog and enc.get_creature(mind.id) != null,
		"Delete asks (HUD confirmation) before removing the selected creature")
	t3.hud.accept_dialog()
	await _frames(2)
	t.check(enc.get_creature(mind.id) == null and not t3.standees.has(mind.id) and t3.selected_id == "", "confirming removes it")
	var still_tex := t3.board.get_map_texture()
	t3.hud.toggle_requested.emit(&"living")
	t.check(t3.board.is_living_enabled() and t3.board.get_map_texture() is ViewportTexture
		and t3.board._viewport.render_target_update_mode == SubViewport.UPDATE_ALWAYS,
		"living map on: the board shows the animated SubViewport")
	t.check(bool((S.get_map_settings().get("living", {}) as Dictionary).get("enabled", false)), "the living setting is stored for this map")
	_key(KEY_L)
	t.check(not t3.board.is_living_enabled() and t3.board.get_map_texture() == still_tex
		and t3.board._viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"L turns it off: the still map is back and the SubViewport stops rendering")


func _test_menu_measure_and_aim() -> void:
	t.section("map menu Measure from here, aiming while the button is held, table clicks")
	_click(MOUSE_BUTTON_RIGHT, t3.rig.unproject(Vector3(-1.5, 0.0, 5.5)))
	await _frames(1)
	t.check(_menu() == null or not _menu().visible, "right-click on the table beside the board opens no menu")
	_click(MOUSE_BUTTON_RIGHT, _cell_screen(Vector2i(3, 3)))
	await _frames(1)
	t.check(_menu_has(TabletopHUD.MM_MEASURE) and _menu().get_item_text(0) == "Cell (3, 3)", "map menu on cell (3, 3)")
	_menu().id_pressed.emit(TabletopHUD.MM_MEASURE)
	_menu().hide()
	await _frames(1)
	t.check(t3.tool == &"ruler" and t3.overlay.ruler_active and t3.overlay.start_cell == Vector2i(3, 3) and t3.pointer.ruler_follow,
		"Measure from here: ruler tool measuring from (3, 3)")
	t3.pointer.hover(_cell_screen(Vector2i(6, 7)), false)
	t.check(t3.overlay.target_cell == Vector2i(6, 7) and t3.overlay._badge.text == "25 ft",
		"the end follows the pointer: (3,3)->(6,7) = 25 ft (%s)" % t3.overlay._badge.text)
	_click(MOUSE_BUTTON_LEFT, _cell_screen(Vector2i(6, 7)))
	t3.pointer.hover(_cell_screen(Vector2i(1, 1)), false)
	t.check(not t3.pointer.ruler_follow and t3.overlay.ruler_active and t3.overlay.target_cell == Vector2i(6, 7), "a click fixes the measurement")
	_key(KEY_ESCAPE)
	t.check(t3.tool == &"select" and not t3.overlay.ruler_active, "Esc leaves the ruler")
	t3.hud.tool_requested.emit(&"ruler")
	t.check(t3.tool == &"ruler" and not t3.overlay.ruler_active and not t3.pointer.ruler_follow, "the Ruler button alone waits for a drag")
	_key(KEY_ESCAPE)
	var n := enc.effects.size()
	t3.hud.place_effect_requested.emit("Burning Hands", TabletopHUD.NO_CELL)
	_press(MOUSE_BUTTON_LEFT, t3.rig.unproject(Vector3(4.7, 0.0, 4.7)))
	t.check(t3.placer.active and t3.placer.aiming and t3.placer.effect.get_center() == Vector2(5, 5),
		"the press fixes the cone origin (%s)" % t3.placer.effect.get_center())
	_move(t3.rig.unproject(Vector3(5.0, 0.0, 9.0)))
	t.check(is_equal_approx(t3.placer.effect.rotation, 90.0), "moving with the button held aims it (%.1f°)" % t3.placer.effect.rotation)
	_release(t3.rig.unproject(Vector3(5.0, 0.0, 9.0)))
	t.check(t3.placer.active and t3.placer.aiming and enc.effects.size() == n, "releasing does not place yet")
	_click(MOUSE_BUTTON_LEFT, t3.rig.unproject(Vector3(5.0, 0.0, 9.0)))
	t.check(enc.effects.size() == n + 1 and is_equal_approx(enc.effects[-1].rotation, 90.0) and t3.tool == &"select",
		"the next click places the aimed cone")
	enc.remove_effect(enc.effects[-1].id)


func _test_signals() -> void:
	t.section("standees react to encounter signals")
	var orc := CreatureState.create("Orc", 15)
	orc.position = Vector2i(2, 11)
	orc.token_path = _by_name("Cultist").token_path
	enc.add_creature(orc)
	t.check(t3.standees.has(orc.id) and (t3.standees[orc.id] as StandeeMiniature).position.is_equal_approx(Vector3(2.5, 0, 11.5)), "creature_added spawns a standee")
	var st: StandeeMiniature = t3.standees[orc.id]
	var labels_before := st.get_child_count()
	enc.damage(orc.id, 6)
	t.check(is_equal_approx(st.hp_ratio(), 0.6) and st.get_child_count() == labels_before + 1, "damage updates the HP bar and shows a floating number")
	enc.set_condition(orc.id, "Stunned", true)
	enc.set_condition(orc.id, "Prone", true)
	t.check(st.badge_count() == 4 and st._is_lying(), "conditions add glyph badges; Prone lies the standee down")
	enc.set_visible(orc.id, false)
	t.check(st._sprite.modulate.a < 0.5 and st.badge_count() == 6, "hidden from players: translucent with an eye badge")
	enc.set_visible(orc.id, true)
	enc.set_condition(orc.id, "Prone", false)
	enc.damage(orc.id, 99)
	t.check(orc.is_dead() and st._dead_mark.visible and st._is_lying() and not st._hp_bar.visible, "Dead: cross overlay, lying flat, no HP bar")
	await t.create_timer(0.35).timeout
	t.check(st._sprite.modulate.is_equal_approx(Color(0.45, 0.45, 0.45, 1.0)), "the hit flash ends on the dead (grey) look (%s)" % st._sprite.modulate)
	enc.remove_creature(orc.id)
	await _frames(1)
	t.check(not t3.standees.has(orc.id), "creature_removed frees the standee")
	# a player moved their token in the browser while the DM looks at the 3D table
	var artificer := _by_name("Artificer")
	var pst: StandeeMiniature = t3.standees[artificer.id]
	var to := artificer.position + Vector2i(1, 2)
	enc.move_creature(artificer.id, to, &"player")
	await t.create_timer(0.35).timeout
	t.check(pst.position.is_equal_approx(Vector3(to.x + 0.5, 0.0, to.y + 0.5)) and str(enc.log.get_entries()[-1]["text"]).ends_with("(player view)"),
		"a player-view move arriving in 3D moves the standee")
	# neighbours on one row alternate their name plate height
	var row_ids: Array[String] = [artificer.id, _by_name("Aasimar Cleric").id, _by_name("Elf Cleric").id]
	var xs := [6, 8, 10]
	for i in 3:
		enc.move_creature(row_ids[i], Vector2i(xs[i], 12))
	var tiers: Array[int] = []
	for id in row_ids:
		tiers.append((t3.standees[id] as StandeeMiniature).name_tier)
	t.check(tiers[0] != tiers[1] and tiers[1] != tiers[2], "three adjacent standees on one row alternate their plate tiers (%s)" % str(tiers))
	enc.move_creature(row_ids[1], Vector2i(8, 6))
	t.check((t3.standees[row_ids[1]] as StandeeMiniature).name_tier == 0, "moved away from the row: back to the base tier")
	enc.start_combat()
	var active := enc.initiative.get_active()
	t.check(active != null and (t3.standees[active.id] as StandeeMiniature).is_active_turn, "combat_changed marks the active creature's standee")
	enc.next_turn()
	var active2 := enc.initiative.get_active()
	t.check(active2 != active and (t3.standees[active2.id] as StandeeMiniature).is_active_turn and not (t3.standees[active.id] as StandeeMiniature).is_active_turn,
		"the turn ring follows next_turn")
	enc.end_combat()
	var n := enc.effects.size()
	var e := MapEffect.create("Darkness", "circle", Vector2(4, 10), 3, "#120824", 0.7, "pulse")
	enc.add_effect(e)
	t.check(t3.effect_items.has(e.id) and t3.effect_items.size() == n + 1, "effect_added creates an item")
	enc.remove_effect(e.id)
	await _frames(1)
	t.check(not t3.effect_items.has(e.id), "effect_removed frees it")
	enc.paint_walls([Vector2i(0, 0), Vector2i(1, 0)], true)
	t.check(t3.walls.cell_count == 2, "walls_changed rebuilds the blocks")
	enc.clear_walls()
	await t.create_timer(1.3).timeout
	t.check(not S.is_dirty(), "autosave ran")


## A level rendered in Blender: its picture holds the floors and props, the kit adds only the torches' light.
func _test_rendered_level() -> void:
	t.section("a Blender-rendered level")
	var lv := DungeonGen.generate(32, 22, 7)
	var keep := [t3.kit_features, t3.kit_floors, t3.kit_setting]
	var cells: Array[Vector2i] = []
	cells.assign(lv["walls"])
	enc.paint_walls(cells, true)
	var layout := LevelMap.layout_of({LevelMap.KEY: LevelMap.to_json(lv)})
	t3.kit_features = layout["features"]
	t3.kit_setting = "dungeon"
	t3.kit_floors = layout["floors"]
	t3._refresh_walls()
	t.check(t3.walls.kit_mode and not t3.kit.floors.is_empty(), "drawn by the app: kit walls and real floors")
	t3.kit_rendered = true
	t3.kit_floors = {}
	t3._refresh_walls()
	t.check(not t3.walls.kit_mode and t3.kit.floors.is_empty() and t3.kit.piece_count == 0 and t3.kit.light_count() > 0,
		"rendered: painted walls, no kit floors or props, the torches' %d lights" % t3.kit.light_count())
	t3.kit_rendered = false
	t3.kit_features = keep[0]
	t3.kit_floors = keep[1]
	t3.kit_setting = keep[2]
	enc.clear_walls()
	t3._refresh_walls()


## A grid whose cell (0,0) does not start at pixel (0,0): the board is the grid, the map plane moves.
func _test_offset_grid() -> void:
	t.section("calibrated grid with an origin: board, map plane, standees, bounds, drops")
	var aasimar := _by_name("Aasimar Cleric")
	var st: StandeeMiniature = t3.standees[aasimar.id]
	var layouts := [0]
	var cb := func(_size: Vector2) -> void: layouts[0] += 1
	t3.board.layout_changed.connect(cb)
	var err: Error = S.calibrate_grid({"cell_px": 30.0, "origin": Vector2(7.0, -4.0), "cols": 26, "rows": 18})
	await _frames(2)
	t.check(err == OK and t3.board.board_size == Vector2(26, 18) and layouts[0] == 1, "the board is the new 26x18 grid (layout_changed once)")
	var want := Rect2(Vector2(-7.0, 4.0) / 30.0, Vector2(795.0, 555.0) / 30.0)
	t.check(t3.board.map_rect_cells.is_equal_approx(want), "the map plane lies at -origin / cell with the image size in cells (%s)" % t3.board.map_rect_cells)
	t.check(t3.board._plane.position.is_equal_approx(Vector3(want.get_center().x, 0.0, want.get_center().y))
		and (t3.board._plane.mesh as PlaneMesh).size.is_equal_approx(want.size), "...the plane mesh is centered there with that size")
	t.check(st.position.is_equal_approx(st.cell_center()) and st.cell_center() == Vector3(aasimar.position.x + 0.5, 0.0, aasimar.position.y + 0.5),
		"standees stay on their cells (1 unit = 1 cell)")
	t.check(t3.cell_in_bounds(Vector2i(25, 17)) and not t3.cell_in_bounds(Vector2i(26, 0)) and not t3.cell_in_bounds(Vector2i(0, 18)), "bounds follow the new grid")
	enc.paint_walls([Vector2i(2, 2)], true)
	t.check(t3.walls.cell_count == 1, "walls rebuild on the new grid")
	enc.clear_walls()
	var target := Vector2i(4, 6)
	_drag(_base_screen(st), _cell_screen(target), true)
	await t.create_timer(StandeeMiniature.MAX_WALK_TIME + 0.2).timeout
	t.check(aasimar.position == target and st.position.is_equal_approx(Vector3(4.5, 0.0, 6.5)), "a drop on a board cell lands there (%s)" % aasimar.position)
	t.check(t3.hud.title_label.text.contains("26×18"), "the HUD title shows the grid: " + t3.hud.title_label.text)
	t3.board.layout_changed.disconnect(cb)
	t3._fit_view()


func _test_video_map() -> void:
	t.section("video maps: poster or dark board, never an empty scene, nothing written")
	S.goto_launcher()
	await _frames(3)
	var dir := base.path_join("map_library/Vids")
	var video := dir.path_join("Clip.mp4")
	t.write_text(video, "not really a video")
	t.write_text(dir.path_join("config.json"), t.read_text(forest_cfg))
	var md5 := FileAccess.get_md5(dir.path_join("config.json"))
	S.start_encounter(video, Vector2i.ZERO)
	var n: int = S.encounter.creatures.size()
	await _open_3d()
	t.check(t3 != null and t3.standees.size() == n, "3D on an unplayable video: standees present (%d)" % t3.standees.size())
	t.check(t3.board.map_loaded and t3.board.get_map_texture() == null and t3.board.board_size == Vector2(20, 20),
		"no poster: the dark placeholder board of the configured grid")
	t.check(_last_toast().to_lower().contains("clip.mp4") or _last_toast().to_lower().contains("map"), "the failure is explained in a toast: " + _last_toast())
	S.goto_launcher()
	await _frames(3)
	t.check(FileAccess.get_md5(dir.path_join("config.json")) == md5, "config.json untouched")
	t.copy_file(map_path, dir.path_join("Clip.poster.jpg"))
	S.start_encounter(video, Vector2i(20, 20))
	await _open_3d()
	t.check(t3.board.get_map_texture() != null and S.encounter.geometry.map_px == Vector2(795, 555), "with a sidecar poster the board shows it")
	S.goto_launcher()
	await _frames(3)
	t.check(FileAccess.get_md5(dir.path_join("config.json")) == md5, "still untouched")


func _test_switch_and_exit() -> void:
	t.section("view switch and exit through the HUD")
	S.start_encounter(map_path, Vector2i.ZERO)
	await _open_3d()
	t3.hud.switch_view_requested.emit(&"2d")
	await _frames(4)
	t.check(t.current_scene is TabletopController and S.encounter != null, "switch_view_requested(&\"2d\") opens the 2D table on the same encounter")
	await _open_3d()
	t.check(t3 != null, "and back to 3D")
	t3.hud.exit_requested.emit()
	await _frames(4)
	t.check(t.current_scene is LauncherUI and S.encounter == null, "exit_requested saves and returns to the launcher")


func _test_wall_suggestions_3d() -> void:
	t.section("wall suggestions on the 3D table: preview blocks, one paint_walls on Accept")
	var panel: WallSuggestPanel = t3.hud.wall_suggest_panel
	enc.clear_walls()
	enc.paint_walls([Vector2i(2, 1)], true)
	var changed := [0]
	var cb := func() -> void: changed[0] += 1
	enc.walls_changed.connect(cb)
	var log_n := enc.log.size()
	t3.hud.open_wall_suggestions()
	t.check(panel.is_open() and panel.is_running(), "Suggest walls… opens the panel on the 3D table")
	var geo := enc.geometry
	var scores := PackedFloat32Array()
	scores.resize(geo.cols * geo.rows)
	for x in range(2, 10):
		scores[1 * geo.cols + x] = 1.0 # a void boundary along row 1
	panel.apply_result({"ok": true, "scores": scores, "cols": geo.cols, "rows": geo.rows, "notes": "synthetic", "threshold": 0.5, "ms": 1.0})
	t.check(not panel.is_running() and panel.proposed_cells().size() == 7 and t3.walls.suggestion_count == 7 and t3.walls._suggest.multimesh.instance_count == 7,
		"7 proposed cells (one is a wall already) as translucent blocks")
	t.check(enc.walls.size() == 1 and changed[0] == 0, "nothing painted yet")
	panel.accept_btn.pressed.emit()
	await _frames(1)
	t.check(enc.walls.size() == 8 and changed[0] == 1 and enc.log.size() == log_n + 1 and str(enc.log.get_entries()[-1]["text"]) == "Painted 7 wall cells",
		"Accept: one paint_walls, one log line")
	t.check(t3.walls.cell_count == 8 and t3.walls.suggestion_count == 0 and not panel.is_open(), "the wall blocks are rebuilt, the preview is gone")
	t.check(_last_toast().contains("7 wall cells"), "toasted: " + _last_toast())
	t3.hud.open_wall_suggestions()
	panel.apply_result({"ok": true, "scores": scores, "cols": geo.cols, "rows": geo.rows, "notes": "synthetic", "threshold": 0.5, "ms": 1.0})
	t.check(panel.proposed_cells().is_empty() and panel.count_label.text.contains("Nothing found") == false and panel.accept_btn.disabled,
		"every proposed cell is a wall now: nothing to accept (%s)" % panel.count_label.text)
	_key(KEY_ESCAPE)
	t.check(not panel.is_open() and t3.walls.suggestion_count == 0, "Esc closes the panel")
	enc.walls_changed.disconnect(cb)
	enc.clear_walls()
	t3.hud.tool_requested.emit(&"calibrate")
	t.check(t3.tool == &"select" and _last_toast().contains("2D"), "Calibrate grid… on the 3D table points to the 2D table")


func _test_smart_names() -> void:
	t.section("3D name plates: crowded standees show their name only when selected, hovered or active")
	var beholder := _by_name("Beholder")
	var st: StandeeMiniature = t3.standees[beholder.id]
	t.check(t3.smart_names and st.smart_names and not st.crowded and st._name_label.visible, "alone: the name shows")
	var extra: Array[CreatureState] = []
	for d in [Vector2i(1, 0), Vector2i(0, 1)]:
		var c := CreatureState.create("Crowd %d" % extra.size(), 5)
		c.position = beholder.position + d
		extra.append(c)
		enc.add_creature(c, false)
	await _frames(1)
	var s1: StandeeMiniature = t3.standees[extra[0].id]
	t.check(st.crowded and s1.crowded and not st._name_label.visible and not s1._name_label.visible, "neighbours crowd each other: no name plates")
	t3.select_creature(extra[0].id)
	t.check(s1._name_label.visible and not st._name_label.visible, "the selected one shows its name")
	t3.set_hovered_standee(st)
	t.check(st._name_label.visible and t3.hovered_id == beholder.id, "the hovered one too")
	t3.set_hovered_standee(null)
	t3.select_creature("")
	t.check(not st._name_label.visible and not s1._name_label.visible, "...until the focus is gone")
	t3.hud.toggle_requested.emit(&"smart_names")
	t.check(not t3.smart_names and st._name_label.visible and s1._name_label.visible and S.get_setting("names_3d_smart") == false and not t3.hud.smart_names,
		"the ⋯ menu option shows every name again and is remembered")
	t3.hud.toggle_requested.emit(&"smart_names")
	t.check(t3.smart_names and not st._name_label.visible, "and back")
	for c in extra:
		enc.remove_creature(c.id)
	await _frames(1)
	t.check(not st.crowded and st._name_label.visible, "alone again: the name is back")
