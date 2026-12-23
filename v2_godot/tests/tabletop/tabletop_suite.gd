extends RefCounted

## 2D tabletop on the Session with simulated input (Viewport.push_input): map + layout, the tool
## state machine (token drag + range clamp, Shift free move, wall strokes, ruler, effect placement), the wall
## display (outlined stone runs, show / hide remembered),
## hotkeys (echo / text focus / Esc chain), Delete, view reactions to encounter signals, token
## visual state, fog vision lights, living-map persistence, right-click -> HUD methods (spy HUD),
## the idle frame cost with 30 extra tokens + 10 extra effects, the calibrate tool (rectangle over
## N x M cells) and the wall suggestion on a synthetic room map. Sandbox copies only.

const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"


## Records the controller's menu requests instead of opening popups.
class SpyHud extends TabletopHUD:
	var calls: Array = []

	func open_token_menu(creature_id: String, screen_pos: Vector2) -> void:
		calls.append(["token", creature_id, screen_pos])

	func open_effect_menu(effect_id: String, screen_pos: Vector2) -> void:
		calls.append(["effect", effect_id, screen_pos])

	func open_map_menu(cell: Vector2i, screen_pos: Vector2) -> void:
		calls.append(["map", cell, screen_pos])


var t # the test script (assertions.gd)
var S: Node
var base: String
var map_path: String
var forest_cfg: String
var ctl: TabletopController
var enc: EncounterState
var geo: GridGeometry
var placed_fireball: MapEffect = null


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	_setup_fixture()
	await _open()
	if ctl == null:
		t.check(false, "the 2D scene opened")
		return
	await _test_map_and_layout()
	await _test_story_room()
	await _test_dm_agent_panel()
	await _test_token_drag()
	await _test_walls()
	await _test_wall_display()
	await _test_ruler()
	await _test_attack_targeting()
	await _test_placement()
	await _test_hotkeys()
	await _test_delete()
	await _test_model_reactions()
	await _test_token_visuals()
	await _test_fog()
	_test_living()
	await _test_right_click()
	await _test_offset_grid()
	await _test_perf()
	await _test_calibrate_tool()
	await _test_wall_suggestions()
	ConfigManager.base_dir_override = ""
	S.end_encounter()


func _setup_fixture() -> void:
	base = t.sandbox_abs("tabletop")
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
	S.load_settings(base.path_join("settings.cfg"))


func _open() -> void:
	S.start_encounter(map_path, Vector2i.ZERO)
	S.goto_tabletop_2d()
	await _frames(4)
	ctl = t.current_scene as TabletopController
	enc = S.encounter
	var n := 0
	while ctl != null and not ctl.map_decided and n < 600:
		await t.process_frame
		n += 1
	while S.is_calibrating() and n < 900: # the grid detector runs on a worker
		await t.process_frame
		n += 1
	geo = enc.geometry
	if ctl != null:
		ctl.camera.snap()
	await _frames(2)


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


## Lets the token hop animation (0.18 s) finish.
func _settle() -> void:
	await t.create_timer(0.25).timeout


func _by_name(creature_name: String) -> CreatureState:
	for c in enc.creatures:
		if c.name == creature_name:
			return c
	return null


func _screen(world: Vector2) -> Vector2:
	return ctl.world_to_screen(world)


func _cell(cell: Vector2i) -> Vector2:
	return geo.cell_center(cell)


func _mouse_button(button: MouseButton, pressed: bool, screen: Vector2, shift: bool) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = screen
	ev.global_position = screen
	ev.shift_pressed = shift
	if pressed:
		ev.button_mask = _mask(button)
	return ev


func _mask(button: MouseButton) -> int:
	match button:
		MOUSE_BUTTON_LEFT: return MOUSE_BUTTON_MASK_LEFT
		MOUSE_BUTTON_RIGHT: return MOUSE_BUTTON_MASK_RIGHT
		MOUSE_BUTTON_MIDDLE: return MOUSE_BUTTON_MASK_MIDDLE
	return 0


func _press(screen: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT, shift: bool = false) -> void:
	t.root.push_input(_mouse_button(button, true, screen, shift), true)


func _release(screen: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT, shift: bool = false) -> void:
	t.root.push_input(_mouse_button(button, false, screen, shift), true)


func _move(screen: Vector2, from: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT, shift: bool = false) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = screen
	ev.global_position = screen
	ev.relative = screen - from
	ev.button_mask = _mask(button)
	ev.shift_pressed = shift
	t.root.push_input(ev, true)


func _wheel(screen: Vector2, up: bool) -> void:
	var b := MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	_press(screen, b)
	_release(screen, b)


## press at [param from], a few motion steps, release at [param to] (world coordinates).
func _drag(from: Vector2, to: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT, shift: bool = false, steps: int = 4) -> void:
	var s_from := _screen(from)
	var s_to := _screen(to)
	_press(s_from, button, shift)
	var prev := s_from
	for i in range(1, steps + 1):
		var p := s_from.lerp(s_to, float(i) / steps)
		_move(p, prev, button, shift)
		prev = p
	_release(s_to, button, shift)


func _key(keycode: Key, pressed: bool = true, echo: bool = false, shift: bool = false) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	ev.echo = echo
	ev.shift_pressed = shift
	t.root.push_input(ev, true)


## The pointer back over the map: a tooltip that a slow run left up on a HUD button would take the next Esc.
func _pointer_to_map(world: Vector2) -> void:
	_move(_screen(world), _screen(world))
	await _frames(2)


func _tap(keycode: Key, shift: bool = false) -> void:
	_key(keycode, true, false, shift)
	_key(keycode, false, false, shift)


func _live_children(node: Node) -> int:
	var n := 0
	for c in node.get_children():
		if not c.is_queued_for_deletion():
			n += 1
	return n


func _test_map_and_layout() -> void:
	t.section("map layer, grid and layout")
	t.check(ctl.encounter == enc, "the controller renders Session.encounter itself")
	t.check(ctl.map_decided and ctl.map_layer.is_ready() and ctl.map_layer.get_map_size() == Vector2(795, 555),
		"MapLayer loaded the image (%s)" % ctl.map_layer.get_map_size())
	t.check(geo.cols == 32 and geo.rows == 22 and is_equal_approx(geo.cell_px, 795.0 / 32.0),
		"the saved 20x20 does not fit: the file name's 32x22 grid @ 24.84 px (%s @ %.2f)" % [geo.size_cells(), geo.cell_px])
	t.check(ctl.map_layer.get_grid_info() == Vector2i(32, 22), "the map layer knows the grid (living-map scale)")
	t.check(ctl.board.visible and not ctl.map_backdrop.visible, "the board is shown, no placeholder backdrop")
	t.check(ctl.tokens.size() == enc.creatures.size() and ctl.effect_items.size() == enc.effects.size(),
		"one token per creature (%d), one item per effect (%d)" % [ctl.tokens.size(), ctl.effect_items.size()])
	t.check(not S.is_dirty(), "opening the map writes nothing")
	t.check(ctl.get_child(0) is Camera2D, "the camera is the first child")
	var free := ctl._free_view_rect().grow(1.0)
	var tl := _screen(Vector2.ZERO)
	var br := _screen(geo.map_px)
	t.check(free.has_point(tl) and free.has_point(br), "fit-to-screen keeps the whole map out of the HUD's blocking rects (%s, %s in %s)" % [tl, br, free])
	var blocking := ctl.hud.get_blocking_rects()
	t.check(blocking.size() >= 2 and free.size.x < ctl.get_viewport_rect().size.x - 100.0, "the dock and top bar were subtracted (%d rects)" % blocking.size())
	var tok: TokenItem = ctl.tokens[_by_name("Beholder").id]
	t.check(is_equal_approx(tok.view_scale, 1.0 / ctl.camera.zoom.x), "labels are counter-scaled by the zoom")
	t.check(tok.position.is_equal_approx(geo.footprint_center(tok.creature.position, 1)), "tokens sit on their cell centers")
	var processing := 0
	for item: TokenItem in ctl.tokens.values():
		if item.is_processing():
			processing += 1
	t.check(processing == 0 and not ctl.camera.is_processing(), "nothing processes per frame while idle (no combat)")
	# hiding / showing the dock keeps the same map point in the middle of the free area
	var mid := ctl.screen_to_world(ctl._free_view_rect().get_center())
	var zoom := ctl.camera.zoom.x
	ctl.hud.set_toggle_state(&"dock", false)
	await _frames(1)
	var mid_hidden := ctl.screen_to_world(ctl._free_view_rect().get_center())
	t.check(mid_hidden.distance_to(mid) < 1.0 and is_equal_approx(ctl.camera.zoom.x, zoom),
		"hiding the dock shifts the view instead of re-fitting (%s -> %s)" % [mid, mid_hidden])
	ctl.hud.set_toggle_state(&"dock", true)
	await _frames(1)
	t.check(ctl.screen_to_world(ctl._free_view_rect().get_center()).distance_to(mid) < 1.0, "showing it again shifts back")


## The 🤖 AI DM panel: it takes the Story panel's place on the left, keeps the party in view, shows what the AI DM
## proposes with ✓ / ✕, and says the key is missing when it is.
func _test_dm_agent_panel() -> void:
	t.section("the 🤖 AI DM panel")
	var ui := ctl.hud.dm_agent_ui
	ctl.hud.story_ui.set_open(true)
	await _frames(2)
	ui.set_open(true)
	await _frames(2)
	t.check(ui.panel.visible and not ctl.hud.story_ui.panel.visible, "it takes the Story panel's place")
	var panel := ui.panel.get_global_rect()
	t.check(ctl.hud.get_blocking_rects().has(panel), "the table keeps clear of it")
	t.check(_pc_rects().all(func(r: Rect2) -> bool: return not r.intersects(panel)), "no player character's token is under it")
	t.check(ui.panel.status_label.text.contains("API key") and ui.panel.send_btn.disabled, "without a key it says so and cannot send")
	var entry := {"kind": &"action", "text": "⚔ 5 damage to Goblin", "status": "pending"}
	ui.agent.entries.append(entry)
	ui.agent.pending.append({"key": 99, "name": "damage", "args": {}, "entry": entry, "approved": null})
	ui.panel.refresh()
	var buttons: Array = []
	for row in ui.panel.rows.get_children():
		for b in row.get_children():
			if b is Button:
				buttons.append(b.text)
	t.check(buttons == ["✓", "✕"], "a waiting action has ✓ and ✕ (%s)" % [buttons])
	t.check(ui.panel.status_label.text.contains("API key"), "still: the key")
	t.check(ui.panel.talk_btn.text == "🎤" and ui.panel.talk_btn.disabled, "🎤 Talk, off without a key")
	ui.panel.set_listening(true, "Listening…")
	t.check(ui.panel.talk_btn.text == "■ Send" and not ui.panel.talk_btn.disabled and ui.panel.status_label.text == "Listening…",
		"listening: ■ Send")
	ui.panel.set_listening(false)
	t.check(ui.panel.talk_btn.text == "🎤", "back to 🎤")
	t.check(not ui.panel.speak_check.button_pressed and ui.panel.speak_check.focus_mode == Control.FOCUS_NONE, "🔊 Speak starts off")
	ui.agent.pending.clear()
	ui.agent.entries.clear()
	ui.set_open(false)
	await _frames(2)
	t.check(not ui.panel.visible and not ui.button.button_pressed, "closed")


## The screen rects of the player characters' tokens.
func _pc_rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	for c in enc.creatures:
		if c.is_player:
			out.append(Rect2(_screen(geo.cell_origin(c.position)), Vector2.ONE * geo.cell_px * ctl.camera.zoom.x))
	return out


func _test_story_room() -> void:
	t.section("the 📖 Story panel leaves the party in view")
	var story := ctl.hud.story_ui
	ctl._fit_view()
	ctl.camera.snap()
	await _frames(1)
	var fit_zoom := ctl.camera.zoom.x
	story.set_open(true)
	await _frames(2)
	var panel := story.panel.get_global_rect()
	var free := ctl._free_view_rect()
	t.check(free.position.x >= panel.end.x and free.grow(1.0).encloses(Rect2(_screen(Vector2.ZERO), geo.map_px * ctl.camera.zoom.x)),
		"a map that was wholly in view is fitted beside the panel (free area from x %.0f)" % free.position.x)
	t.check(_pc_rects().all(func(r: Rect2) -> bool: return not r.intersects(panel)), "no player character's token is under the panel")
	story.set_open(false)
	await _frames(2)
	t.check(is_equal_approx(ctl.camera.zoom.x, fit_zoom), "closed: the map fills the table again (zoom %.3f, was %.3f)" % [ctl.camera.zoom.x, fit_zoom])
	# Zoomed in on the party at the left edge: the view moves them out from under the panel instead of fitting.
	var closed := ctl._free_view_rect()
	var pcs := enc.creatures.filter(func(c: CreatureState) -> bool: return c.is_player)
	var left := pcs.reduce(func(a: CreatureState, b: CreatureState) -> CreatureState: return a if a.position.x <= b.position.x else b) as CreatureState
	var xs := pcs.map(func(c: CreatureState) -> int: return c.position.x)
	var zoomed := minf(free.size.x * 0.8 / (float(int(xs.max()) + 1 - int(xs.min())) * geo.cell_px), fit_zoom * 3.0)
	var vp := ctl.get_viewport_rect().size
	ctl.camera.center_on(geo.cell_center(left.position) + Vector2((vp.x * 0.5 - 100.0) / zoomed, 0.0), zoomed)
	ctl.camera.snap()
	await _frames(1)
	var shifted := _screen(geo.cell_center(left.position)).x + free.get_center().x - closed.get_center().x
	t.check(zoomed > fit_zoom * 1.1 and shifted < panel.end.x,
		"set up: zoomed in (%.2f), following the free area alone would leave %s under the panel (x %.0f)" % [zoomed, left.name, shifted])
	story.set_open(true)
	await _frames(2)
	panel = story.panel.get_global_rect()
	t.check(is_equal_approx(ctl.camera.zoom.x, zoomed), "zoomed in, the zoom stays")
	var under := _pc_rects().filter(func(r: Rect2) -> bool: return r.intersects(panel))
	t.check(under.is_empty(), "the party moved out from under the panel (%d under it)" % under.size())
	story.set_open(false)
	ctl._fit_view()
	ctl.camera.snap()
	await _frames(1)


func _test_token_drag() -> void:
	t.section("select tool: token drag, range clamp, free move, cancel")
	var c := _by_name("Beholder")
	var tok: TokenItem = ctl.tokens[c.id]
	var start := c.position
	var target := start + Vector2i(3, 0)
	_press(_screen(_cell(start)))
	t.check(ctl.tools.gesture == &"token" and tok.is_dragging and ctl.range_overlay.is_active,
		"pressing a token starts a drag and shows its movement range")
	t.check(ctl.selected_id == c.id and tok.is_selected, "the pressed token is selected")
	_move(_screen(_cell(target)), _screen(_cell(start)))
	t.check(ctl.range_overlay.target_cell == target, "the range overlay follows the token center (%s)" % ctl.range_overlay.target_cell)
	t.check(ctl.range_overlay.pathfinder.cost_to(target) == 15, "3 straight squares cost 15 ft")
	_release(_screen(_cell(target)))
	t.check(c.position == target and ctl.tools.gesture == &"" and not tok.is_dragging and not ctl.range_overlay.is_active,
		"release drops the creature on the cell under the token center (%s)" % c.position)
	await _settle()
	# before combat a drop goes anywhere; in combat out of range lands on the nearest reachable cell
	var far := c.position + Vector2i(0, 8)
	_drag(_cell(c.position), _cell(far))
	t.check(c.position == far, "before combat: a drop out of range goes there (%s)" % c.position)
	await _settle()
	enc.move_creature(c.id, target)
	enc.start_combat()
	await _settle()
	_drag(_cell(c.position), _cell(far))
	var pf := S.make_pathfinder(c.id) as TabletopPathfinder
	pf.compute(target, TurnEconomy.budget_for(enc, c))
	t.check(c.position != far and c.position == pf.nearest_reachable(far), "in combat: a drop out of range lands on the nearest reachable cell (%s)" % c.position)
	enc.end_combat()
	await _settle()
	# Shift = DM free move: anywhere on the grid
	var free_target := Vector2i(1, 12)
	_drag(_cell(c.position), _cell(free_target), MOUSE_BUTTON_LEFT, true)
	t.check(c.position == free_target, "Shift-drag moves freely, ignoring range (%s)" % c.position)
	await _settle()
	# a click without motion moves nothing and logs nothing
	var log_n := enc.log.size()
	_press(_screen(_cell(c.position)))
	_release(_screen(_cell(c.position)))
	t.check(c.position == free_target and enc.log.size() == log_n, "a click without dragging does not move (nothing logged)")
	# right-click while dragging cancels the move (no menu)
	_press(_screen(_cell(c.position)))
	_move(_screen(_cell(c.position + Vector2i(2, 0))), _screen(_cell(c.position)))
	_press(_screen(_cell(c.position + Vector2i(2, 0))), MOUSE_BUTTON_RIGHT)
	t.check(ctl.tools.gesture == &"" and not ctl.range_overlay.is_active and c.position == free_target and not tok.is_dragging,
		"right-click during a drag cancels it")
	t.check(ctl.hud._menu == null or not ctl.hud._menu.visible, "...and opens no menu")
	_release(_screen(_cell(c.position + Vector2i(2, 0))))
	await _frames(1)
	# a release over the HUD still ends the drag
	var dock_rect: Rect2 = ctl.hud.get_blocking_rects()[1]
	_press(_screen(_cell(c.position)))
	_move(dock_rect.get_center(), _screen(_cell(c.position)))
	_release(dock_rect.get_center())
	t.check(ctl.tools.gesture == &"" and not tok.is_dragging and geo.in_bounds(c.position), "a release over the dock ends the drag (creature at %s)" % c.position)
	# a press on the HUD (dock) never reaches the table
	_press(dock_rect.get_center())
	t.check(ctl.tools.gesture == &"", "a click on the dock starts no gesture (the GUI consumes it)")
	_release(dock_rect.get_center())
	# the window losing focus ends a drag (its release never arrives)
	var before := c.position
	_press(_screen(_cell(c.position)))
	_move(_screen(_cell(c.position + Vector2i(1, 0))), _screen(_cell(c.position)))
	ctl.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	t.check(ctl.tools.gesture == &"" and not tok.is_dragging and not ctl.range_overlay.is_active and c.position == before,
		"losing the window focus cancels the drag (nothing moved)")
	_release(_screen(_cell(c.position + Vector2i(1, 0))))
	await _settle()
	t.check(ctl.range_overlay.badge.z_index + ctl.range_overlay.z_index > ctl.tokens_node.z_index,
		"the distance badge is drawn above the other tokens")
	# removing the dragged creature (menu, player view, V1) ends the drag cleanly
	var tmp := CreatureState.create("Kobold", 5)
	tmp.position = Vector2i(9, 12)
	enc.add_creature(tmp)
	_press(_screen(_cell(tmp.position)))
	t.check(ctl.tools.gesture == &"token", "dragging a temporary creature")
	enc.remove_creature(tmp.id)
	t.check(ctl.tools.gesture == &"" and not ctl.range_overlay.is_active and not ctl.tokens.has(tmp.id), "its removal ends the drag and hides the range")
	_release(_screen(_cell(tmp.position)))
	await _frames(1)
	# empty-space drag pans; a plain click deselects
	var cam := ctl.camera.position
	var empty := _cell(Vector2i(18, 1))
	_drag(empty, empty + Vector2(60, 0))
	t.check(ctl.camera.position.x < cam.x - 10.0 and ctl.selected_id == "", "dragging empty space pans the camera and clears the selection")
	# only the button that started a pan ends it
	_press(_screen(empty))
	_press(_screen(empty), MOUSE_BUTTON_MIDDLE)
	_release(_screen(empty), MOUSE_BUTTON_MIDDLE)
	t.check(ctl.tools.gesture == &"pan", "a middle release does not end a left-button pan")
	_release(_screen(empty))
	t.check(ctl.tools.gesture == &"", "...the left release does")
	# wheel zooms at the cursor
	var z := ctl.camera.zoom.x
	_wheel(_screen(empty), true)
	ctl.camera.snap()
	t.check(ctl.camera.zoom.x > z, "wheel up zooms in")
	_wheel(_screen(empty), false)
	ctl.camera.snap()
	ctl._fit_view()
	await _frames(1)


func _test_walls() -> void:
	t.section("walls tool: strokes paint / erase, one encounter update per stroke")
	var changed := [0]
	var cb := func() -> void: changed[0] += 1
	enc.walls_changed.connect(cb)
	_tap(KEY_W)
	t.check(ctl.tools.tool == &"walls" and ctl.wall_layer.painting and ctl.hud.active_tool == &"walls", "W enters the walls tool")
	var row := 10
	var log_n := enc.log.size()
	_press(_screen(_cell(Vector2i(2, row))))
	_move(_screen(_cell(Vector2i(4, row))), _screen(_cell(Vector2i(2, row))))
	t.check(ctl.tools.gesture == &"wall" and ctl.wall_layer.stroke_cells.size() == 3 and enc.walls.is_empty() and changed[0] == 0,
		"mid-stroke: 3 cells previewed, nothing painted yet (%d)" % ctl.wall_layer.stroke_cells.size())
	_move(_screen(_cell(Vector2i(6, row))), _screen(_cell(Vector2i(4, row))))
	_release(_screen(_cell(Vector2i(6, row))))
	var all := true
	for x in range(2, 7):
		all = all and enc.has_wall(Vector2i(x, row))
	t.check(all and enc.walls.size() == 5, "release paints the 5 cells of the stroke")
	t.check(changed[0] == 1 and enc.log.size() == log_n + 1 and str(enc.log.get_entries()[-1]["text"]) == "Painted 5 wall cells",
		"ONE walls_changed and one log line per stroke")
	t.check(S.is_dirty(), "the stroke is pending for the autosave")
	_drag(_cell(Vector2i(2, row)), _cell(Vector2i(3, row)))
	t.check(not enc.has_wall(Vector2i(2, row)) and not enc.has_wall(Vector2i(3, row)) and enc.walls.size() == 3 and changed[0] == 2,
		"a left stroke starting on a wall erases (first cell decides), one update")
	_drag(_cell(Vector2i(4, row)), _cell(Vector2i(6, row)), MOUSE_BUTTON_RIGHT)
	t.check(enc.walls.is_empty() and changed[0] == 3, "right-drag erases, one update")
	_press(_screen(_cell(Vector2i(2, row + 1))))
	_move(_screen(_cell(Vector2i(5, row + 1))), _screen(_cell(Vector2i(2, row + 1))))
	_tap(KEY_ESCAPE)
	t.check(ctl.tools.gesture == &"" and enc.walls.is_empty() and ctl.tools.tool == &"walls" and ctl.wall_layer.stroke_cells.is_empty(),
		"Esc mid-stroke cancels the stroke and stays in the tool")
	_release(_screen(_cell(Vector2i(5, row + 1))))
	var outside := _screen(Vector2(-3.0 * geo.cell_px, -3.0 * geo.cell_px))
	_press(outside)
	t.check(ctl.tools.gesture == &"", "a stroke cannot start outside the grid")
	_release(outside)
	_tap(KEY_ESCAPE)
	t.check(ctl.tools.tool == &"select" and not ctl.wall_layer.painting, "Esc leaves the walls tool")
	t.check(ctl.wall_layer.walls == enc.walls, "the wall layer draws the encounter's own wall dictionary")
	enc.paint_walls([Vector2i(1, 1), Vector2i(2, 1)], true)
	t.check(_live_children(ctl.fog._occluders) == 2, "fog occluders follow walls_changed (%d)" % _live_children(ctl.fog._occluders))
	enc.clear_walls()
	await _frames(1)
	t.check(_live_children(ctl.fog._occluders) == 0, "...and disappear with the walls")
	enc.walls_changed.disconnect(cb)


func _test_wall_display() -> void:
	t.section("wall display: outlined stone runs, show / hide from the HUD, remembered")
	var layer := ctl.wall_layer
	enc.paint_walls([Vector2i(2, 3), Vector2i(3, 3), Vector2i(4, 3), Vector2i(4, 4), Vector2i(8, 8)], true)
	await _frames(1)
	var sizes: Array[int] = []
	for loop in layer.outline_loops():
		sizes.append(loop.size())
	sizes.sort()
	t.check(sizes == [4, 6], "two runs, one merged outline each: an L of 4 cells (6 corners) and a single cell (%s)" % str(sizes))
	var first := layer.outline_loops()[0]
	var on_lattice := true
	for p in first:
		var c := (p - geo.origin) / geo.cell_px
		on_lattice = on_lattice and c.is_equal_approx(c.round())
	t.check(on_lattice, "outline corners sit on the grid lattice (map pixels)")
	t.check(layer.walls_visible and ctl.hud.walls_visible and not layer.painting, "walls are shown while playing")
	ctl.camera.zoom_by(2.0)
	ctl.camera.snap()
	await _frames(2)
	t.check(is_equal_approx(layer.view_scale, 1.0 / ctl.camera.zoom.x), "outline width follows the zoom (view scale %.3f)" % layer.view_scale)
	ctl._fit_view()
	ctl.camera.snap()
	var toasts: int = ctl.hud._toast_box.get_child_count()
	ctl.hud.toggle_requested.emit(&"walls")
	await _frames(1)
	t.check(not layer.walls_visible and not ctl.hud.walls_visible, "Show walls off: the layer and the HUD agree")
	t.check(not bool(S.get_setting("walls_visible", true)), "...remembered in the settings")
	t.check(ctl.hud._toast_box.get_child_count() == mini(toasts + 1, TabletopHUD.MAX_TOASTS)
		and (ctl.hud._toast_box.get_child(ctl.hud._toast_box.get_child_count() - 1).get_child(0) as Label).text.contains("still block movement"),
		"...with a toast saying they still block movement")
	t.check(enc.walls.size() == 5, "hiding changes no wall")
	_tap(KEY_W)
	t.check(layer.painting, "the walls tool shows the hidden walls")
	_tap(KEY_ESCAPE)
	_tap(KEY_W, true)
	t.check(layer.walls_visible and bool(S.get_setting("walls_visible", false)) and ctl.tools.tool == &"select",
		"Shift+W shows them again (no tool change)")
	var bar := ctl.hud.top_bar
	bar._fill_more_menu()
	var more := bar.more_button.get_popup()
	var item := -1
	for k in more.item_count:
		if more.get_item_text(k).contains("Show walls"):
			item = k
	t.check(item >= 0 and more.is_item_checkable(item) and more.is_item_checked(item), "the ⋯ menu has a checked \"Show walls\"")
	if item >= 0:
		bar._on_more_id(more.get_item_id(item))
		t.check(not layer.walls_visible, "...that hides them")
	var m := PopupMenu.new()
	HudMenus.fill_map_menu(ctl.hud, m, Vector2i(1, 1))
	var mi := m.get_item_index(TabletopHUD.MM_SHOW_WALLS)
	t.check(mi >= 0 and not m.is_item_checked(mi), "the map menu offers \"Show walls\" (unchecked while hidden)")
	HudMenus.handle_map(TabletopHUD.MM_SHOW_WALLS, ctl.hud, Vector2i(1, 1))
	t.check(layer.walls_visible and ctl.hud.walls_visible, "...and shows them again")
	m.free()
	enc.clear_walls()
	await _frames(1)
	t.check(layer.outline_loops().is_empty(), "no walls, no outline")


func _test_attack_targeting() -> void:
	t.section("⚔ Attack: the target is picked on the map")
	var tg := ctl.hud.targeting
	var a := _by_name("Beholder")
	var cs := enc.creatures.filter(func(c: CreatureState) -> bool: return c != a and not c.is_dead())
	var b: CreatureState = cs[0]
	ctl.select_creature(a.id)
	_tap(KEY_A)
	t.check(ctl.tools.tool == &"target" and tg.active and tg.attacker == a, "A: the selected creature aims")
	var at := _screen((ctl.tokens[b.id] as TokenItem).position)
	_move(at, at + Vector2(30, 0), MOUSE_BUTTON_NONE)
	await _frames(1)
	t.check(tg.hovered == b and tg._tag_label.text.begins_with(b.name), "hovering reads the attack: %s" % tg._tag_label.text.replace("\n", " | "))
	_press(at)
	_release(at)
	await _frames(2)
	var d := ctl.hud._dialog as AttackDialog if is_instance_valid(ctl.hud._dialog) else null
	t.check(ctl.tools.tool == &"select" and not tg.active and d != null and d.attacker == a and d.target() == b,
		"a click opens the attack window on that target")
	if d != null:
		d.queue_free()
	await _frames(2)
	_tap(KEY_A)
	var aiming := tg.active
	_press(_screen(_cell(Vector2i(0, 0))), MOUSE_BUTTON_RIGHT)
	_release(_screen(_cell(Vector2i(0, 0))), MOUSE_BUTTON_RIGHT)
	t.check(aiming and ctl.tools.tool == &"select" and not tg.active and not (is_instance_valid(ctl.hud._menu) and ctl.hud._menu.visible),
		"right-click cancels, no menu")
	ctl.select_creature("")


func _test_ruler() -> void:
	t.section("ruler tool")
	_tap(KEY_R)
	t.check(ctl.tools.tool == &"ruler", "R enters the ruler")
	_drag(_cell(Vector2i(2, 2)), _cell(Vector2i(5, 4)))
	var r := ctl.ruler_overlay
	t.check(r.is_active and r.start_cell == Vector2i(2, 2) and r.end_cell == Vector2i(5, 4), "drag measures from the press cell to the release cell")
	t.check(r.distance_ft == 20 and r.label_text().begins_with("20 ft"), "3 x 2 squares = 20 ft under 5-10-5 (%s)" % r.label_text())
	var path := r.path_cells()
	t.check(path.size() == 4 and path[0] == Vector2i(2, 2) and path[-1] == Vector2i(5, 4), "the shown path has 4 cells")
	S.set_setting("diagonal_rule", "5")
	_drag(_cell(Vector2i(2, 2)), _cell(Vector2i(5, 4)))
	t.check(r.distance_ft == 15, "PHB rule: 15 ft")
	S.set_setting("diagonal_rule", "5-10-5")
	_press(_screen(_cell(Vector2i(9, 9))), MOUSE_BUTTON_RIGHT)
	_release(_screen(_cell(Vector2i(9, 9))), MOUSE_BUTTON_RIGHT)
	t.check(not r.is_active and ctl.tools.tool == &"ruler", "right-click clears the measurement")
	_tap(KEY_ESCAPE)
	t.check(ctl.tools.tool == &"select", "Esc leaves the ruler")
	# map menu "Measure from here": measuring from the menu's cell, the end follows the mouse
	_press(_screen(_cell(Vector2i(3, 3))), MOUSE_BUTTON_RIGHT)
	_release(_screen(_cell(Vector2i(3, 3))), MOUSE_BUTTON_RIGHT)
	await _frames(1)
	t.check(ctl.hud._menu != null and ctl.hud._menu.visible and ctl.hud._menu.get_item_text(0) == "Cell (3, 3)", "right-click on the map opens the map menu for (3, 3)")
	ctl.hud._menu.id_pressed.emit(TabletopHUD.MM_MEASURE)
	ctl.hud._menu.hide()
	t.check(ctl.tools.tool == &"ruler" and r.is_active and r.start_cell == Vector2i(3, 3) and ctl.tools.ruler_follow,
		"Measure from here: ruler tool measuring from (3, 3)")
	_move(_screen(_cell(Vector2i(6, 7))), _screen(_cell(Vector2i(3, 3))), MOUSE_BUTTON_NONE)
	t.check(r.end_cell == Vector2i(6, 7) and r.distance_ft == 25, "the end follows the mouse: (3,3)->(6,7) = 25 ft (%s)" % r.label_text())
	_press(_screen(_cell(Vector2i(6, 7))))
	_release(_screen(_cell(Vector2i(6, 7))))
	_move(_screen(_cell(Vector2i(1, 1))), _screen(_cell(Vector2i(6, 7))), MOUSE_BUTTON_NONE)
	t.check(not ctl.tools.ruler_follow and r.is_active and r.end_cell == Vector2i(6, 7), "a click fixes the measurement")
	_tap(KEY_ESCAPE)
	t.check(ctl.tools.tool == &"ruler" and not r.is_active, "Esc clears the measurement")
	_tap(KEY_ESCAPE)
	t.check(ctl.tools.tool == &"select", "a second Esc leaves the ruler")
	_tap(KEY_R)
	t.check(ctl.tools.tool == &"ruler" and not r.is_active and not ctl.tools.ruler_follow, "R alone waits for a drag")
	_tap(KEY_ESCAPE)


func _test_placement() -> void:
	t.section("effect placement: preview, snapping, wheel size, cone aim")
	var cat := AreaEffectsCatalog.CATALOG
	t.check(cat.size() == 30 and cat.has("Plant Growth") and cat.has("Water (Deep)") and cat["Antimagic Field"]["category"] == "Control"
		and cat["Darkness"]["color"] == "#1a0033" and is_equal_approx(float(cat["Fireball"]["opacity"]), 0.35),
		"the effect catalog matches V1 (30 entries, names, categories, colors, opacities)")
	t.check((AreaEffectsCatalog.get_effects_by_category()["Hazard"] as Array).has("Water (Deep)"), "the HUD menu lists it by category")
	ctl.hud.place_effect_requested.emit("Fireball", TabletopHUD.NO_CELL)
	t.check(ctl.tools.placing and ctl.tools.tool == &"place_effect" and ctl.placement_overlay.is_active, "a Fireball placement preview starts")
	var p := geo.cells_to_world(Vector2(6.3, 6.4))
	_move(_screen(p), _screen(p) + Vector2(5, 5))
	t.check(ctl.tools.place_effect.get_center() == Vector2(6, 6), "a sphere snaps to the nearest grid intersection (%s)" % ctl.tools.place_effect.get_center())
	_wheel(_screen(p), true)
	t.check(ctl.tools.place_effect.radius == 5, "wheel up grows the template by one square")
	_wheel(_screen(p), false)
	t.check(ctl.tools.place_effect.radius == 4 and ctl.camera.zoom.x == ctl.camera._target_zoom.x, "wheel down shrinks it (no zoom while placing)")
	var cultist := _by_name("Cultist")
	var q := geo.cells_to_world(Vector2(16.1, 10.2))
	_move(_screen(q), _screen(p))
	t.check(ctl.placement_overlay.affected_ids.has(cultist.id), "creatures inside the template are highlighted")
	var n := enc.effects.size()
	_press(_screen(q))
	_release(_screen(q))
	t.check(enc.effects.size() == n + 1 and not ctl.tools.placing and ctl.tools.tool == &"select", "click places the effect and returns to select")
	placed_fireball = enc.effects[-1]
	t.check(placed_fireball.name == "Fireball" and placed_fireball.get_center() == Vector2(16, 10) and placed_fireball.radius == 4
		and ctl.effect_items.has(placed_fireball.id), "the placed Fireball is in the encounter and on the board")
	ctl.hud.place_effect_requested.emit("Cloud of Daggers", TabletopHUD.NO_CELL)
	var odd := geo.cells_to_world(Vector2(3.2, 3.9))
	_move(_screen(odd), _screen(q))
	t.check(ctl.tools.place_effect.get_center() == Vector2(3.5, 3.5), "an odd cube snaps to a cell center (%s)" % ctl.tools.place_effect.get_center())
	_wheel(_screen(odd), true)
	var c2 := ctl.tools.place_effect.get_center()
	t.check(ctl.tools.place_effect.radius == 2 and c2 == c2.round(), "an even cube re-snaps to an intersection (%s)" % c2)
	_press(_screen(odd), MOUSE_BUTTON_RIGHT)
	_release(_screen(odd), MOUSE_BUTTON_RIGHT)
	t.check(not ctl.tools.placing and enc.effects.size() == n + 1, "right-click cancels the placement")
	# cone: first click fixes the origin, then aim (15 degree steps, Shift = free)
	ctl.hud.place_effect_requested.emit("Burning Hands", TabletopHUD.NO_CELL)
	var origin := Vector2(10, 10)
	var o_world := geo.cells_to_world(origin + Vector2(0.1, -0.2))
	_move(_screen(o_world), _screen(odd))
	_press(_screen(o_world))
	_release(_screen(o_world))
	t.check(ctl.tools.placing and ctl.tools.place_aiming and ctl.tools.place_effect.get_center() == origin, "the first click fixes the cone origin on an intersection")
	var aim := geo.cells_to_world(origin + Vector2.from_angle(deg_to_rad(37.0)) * 3.0)
	_move(_screen(aim), _screen(o_world))
	t.check(is_equal_approx(ctl.tools.place_effect.rotation, 30.0), "aiming snaps to 15 degree steps (%.1f)" % ctl.tools.place_effect.rotation)
	_move(_screen(aim), _screen(o_world), MOUSE_BUTTON_NONE, true)
	t.check(absf(ctl.tools.place_effect.rotation - 37.0) < 0.6, "Shift aims freely (%.1f)" % ctl.tools.place_effect.rotation)
	_press(_screen(aim), MOUSE_BUTTON_LEFT, true)
	_release(_screen(aim), MOUSE_BUTTON_LEFT, true)
	var cone := enc.effects[-1]
	t.check(not ctl.tools.placing and cone.shape == "cone" and absf(cone.rotation - 37.0) < 0.6 and cone.get_center() == origin,
		"the second click places the aimed cone (%.1f deg)" % cone.rotation)
	# "Place effect here" (map menu): circles / cubes at once, cones / lines aim from that cell
	var web := ctl.place_effect("Web", Vector2i(2, 2))
	t.check(web != null and enc.get_effect(web.id) != null and web.get_center() == Vector2(3, 3), "Place here: an even cube is placed at once on an intersection (%s)" % web.get_center())
	var bolt := ctl.place_effect("Lightning Bolt", Vector2i(8, 8))
	t.check(ctl.tools.placing and ctl.tools.place_aiming and enc.get_effect(bolt.id) == null and bolt.get_center() == Vector2(9, 9),
		"Place here: a line aims from the cell before it is placed")
	_tap(KEY_ESCAPE)
	t.check(not ctl.tools.placing and enc.get_effect(bolt.id) == null and ctl.tools.tool == &"select", "Esc cancels the aimed placement")
	# a cast spell's area (HUD place_map_effect): it follows the mouse; a cone from its caster only aims
	var db := RulesDB.load_ruleset("srd-5.2.1")
	var fb := SpellMath.make_effect(db.spell("fireball"), {"id": "fireball", "level": 4})
	ctl.hud.place_map_effect(fb, false)
	var spot := geo.cells_to_world(Vector2(12.2, 7.9))
	_move(_screen(spot), _screen(aim))
	t.check(ctl.tools.placing and ctl.tools.place_effect == fb and fb.get_center() == Vector2(12, 8), "a cast Fireball follows the mouse (snapped)")
	_press(_screen(spot))
	_release(_screen(spot))
	t.check(enc.get_effect(fb.id) == fb and fb.spell()["level"] == 4 and ctl.effect_items.has(fb.id), "a click places it with its spell details")
	var hands := SpellMath.make_effect(db.spell("burning-hands"), {"id": "burning-hands"}, Vector2(5.5, 5.5))
	ctl.hud.place_map_effect(hands, true)
	t.check(ctl.tools.place_aiming and hands.get_center() == Vector2(5.5, 5.5), "a cone from its caster starts aiming at the caster's center")
	_wheel(_screen(spot), true)
	t.check(hands.radius == 4 and hands.get_center() == Vector2(5.5, 5.5), "resizing keeps the caster's origin")
	_move(_screen(geo.cells_to_world(Vector2(9.5, 5.5))), _screen(spot))
	_press(_screen(geo.cells_to_world(Vector2(9.5, 5.5))))
	_release(_screen(geo.cells_to_world(Vector2(9.5, 5.5))))
	t.check(enc.get_effect(hands.id) == hands and is_equal_approx(hands.rotation, 0.0), "aimed east and placed")
	enc.remove_effect(fb.id)
	enc.remove_effect(hands.id)
	enc.remove_effect(web.id)
	enc.remove_effect(cone.id)
	await _frames(1)
	# dragging an effect (grabbed away from any token) re-snaps it through the encounter
	var item: AreaEffectItem = ctl.effect_items[placed_fireball.id]
	t.check(ctl.token_at(geo.cells_to_world(Vector2(18.5, 12.5))) == null and ctl.effect_at(geo.cells_to_world(Vector2(18.5, 12.5))) == item,
		"the grab point is inside the Fireball and on no token")
	_drag(geo.cells_to_world(Vector2(18.5, 12.5)), geo.cells_to_world(Vector2(14.3, 12.1)))
	t.check(placed_fireball.get_center() == Vector2(12, 10) and item.position.is_equal_approx(geo.cells_to_world(Vector2(12, 10))),
		"dragging an effect moves it (snapped) through update_effect (%s)" % placed_fireball.get_center())
	t.check(ctl.selected_effect_id == placed_fireball.id and ctl.selected_id == "", "the dragged effect is selected, no creature")


func _test_hotkeys() -> void:
	t.section("hotkeys: echo, text focus, Esc chain, turns, zoom, names, fog, arrows")
	var grid := ctl.grid_overlay.show_grid
	_key(KEY_G, true, true)
	_key(KEY_G, false)
	t.check(ctl.grid_overlay.show_grid == grid, "auto-repeat echoes are ignored")
	_tap(KEY_G)
	t.check(ctl.grid_overlay.show_grid != grid, "G toggles the grid")
	_tap(KEY_G)
	var fields := ctl.hud.dock.find_children("*", "LineEdit", true, false)
	t.check(not fields.is_empty(), "the dock has a text field")
	if not fields.is_empty():
		(fields[0] as LineEdit).grab_focus()
		t.check(ctl.hud.is_text_input_focused(), "a focused text field is reported")
		_tap(KEY_G)
		t.check(ctl.grid_overlay.show_grid == grid, "hotkeys are ignored while typing")
		_tap(KEY_W)
		t.check(ctl.tools.tool == &"select", "...tools too")
		_tap(KEY_ESCAPE)
		t.check(not ctl.hud.is_text_input_focused() and t.current_scene == ctl, "Esc leaves the text field and stays on the table")
	ctl.select_creature(_by_name("Artificer").id)
	_tap(KEY_ESCAPE)
	t.check(ctl.selected_id == "" and t.current_scene == ctl, "Esc with a selection clears it and stays on the table")
	enc.move_creature(_by_name("Giant Rat").id, Vector2i(11, 12)) # onto the grid: every token is on screen at fit
	ctl._fit_view()
	enc.start_combat()
	var active := enc.initiative.active_id
	var cam := ctl.camera._target_pos
	_tap(KEY_SPACE)
	t.check(enc.initiative.active_id != active, "Space = next turn")
	t.check(ctl.camera._target_pos == cam, "the view stays when the new active creature is already on screen")
	_tap(KEY_SPACE, true)
	t.check(enc.initiative.active_id == active, "Shift+Space = previous turn")
	t.check((ctl.tokens[active] as TokenItem).is_active_turn and (ctl.tokens[active] as TokenItem).is_processing(), "the active token pulses (only that one processes)")
	ctl.camera.center_on(geo.cell_center(Vector2i(-6, -6)), ctl.camera.max_zoom)
	ctl.camera.snap()
	_tap(KEY_SPACE)
	t.check(ctl.camera._target_pos != geo.cell_center(Vector2i(-6, -6)), "...and glides to it when it is off screen")
	enc.end_combat()
	ctl._fit_view()
	var z := ctl.camera.zoom.x
	_tap(KEY_EQUAL)
	ctl.camera.snap()
	t.check(ctl.camera.zoom.x > z, "+ zooms in")
	_tap(KEY_MINUS)
	ctl.camera.snap()
	t.check(is_equal_approx(ctl.camera.zoom.x, z), "- zooms out")
	_tap(KEY_EQUAL)
	_tap(KEY_HOME)
	ctl.camera.snap()
	t.check(is_equal_approx(ctl.camera.zoom.x, z), "Home fits the map again")
	_tap(KEY_N)
	var tok: TokenItem = ctl.tokens[_by_name("Artificer").id]
	var item: AreaEffectItem = ctl.effect_items[placed_fireball.id]
	t.check(not ctl.names_visible and not tok.overlay.name_visible and not item.name_visible and not bool(S.get_setting("names_visible")),
		"N hides token and effect names (remembered in the settings)")
	_tap(KEY_N)
	t.check(ctl.names_visible and tok.overlay.name_visible, "N shows them again")
	_tap(KEY_V)
	t.check(ctl.fog.enabled and ctl.fog._modulate.visible, "V enables fog of war")
	_tap(KEY_V)
	t.check(not ctl.fog.enabled, "V disables it")
	var pos := ctl.camera.position
	_key(KEY_RIGHT, true)
	await _frames(3)
	_key(KEY_RIGHT, false)
	await _frames(1)
	t.check(ctl.camera.position.x > pos.x, "arrow keys pan (%.1f -> %.1f)" % [pos.x, ctl.camera.position.x])
	t.check(not ctl.camera.is_processing(), "the camera stops processing when idle")
	_key(KEY_RIGHT, true)
	ctl.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await _frames(2)
	t.check(ctl.camera._pan_keys.is_empty() and not ctl.camera.is_processing(), "losing the window focus releases held pan keys")
	_key(KEY_RIGHT, false)
	_tap(KEY_W)
	_tap(KEY_W)
	t.check(ctl.tools.tool == &"select", "W twice = back to select")
	ctl._fit_view()


func _test_delete() -> void:
	t.section("Delete removes the selection after a confirmation")
	var rat := _by_name("Giant Rat")
	ctl.select_creature(rat.id)
	_tap(KEY_DELETE)
	t.check(ctl.hud.has_open_dialog() and ctl.hud._dialog is ConfirmDialog and enc.get_creature(rat.id) != null,
		"Delete asks first (the HUD's confirmation)")
	(ctl.hud._dialog as AcceptDialog).get_cancel_button().pressed.emit()
	await _frames(2)
	t.check(enc.get_creature(rat.id) != null and ctl.tokens.has(rat.id) and not ctl.hud.has_open_dialog(), "Cancel keeps the creature")
	_tap(KEY_DELETE)
	ctl.hud.accept_dialog()
	await _frames(2)
	t.check(enc.get_creature(rat.id) == null and not ctl.tokens.has(rat.id) and ctl.selected_id == "", "Remove deletes the creature and its token")
	ctl.select_effect(placed_fireball.id)
	_tap(KEY_DELETE)
	t.check(ctl.hud.has_open_dialog() and (ctl.hud._dialog as AcceptDialog).dialog_text.contains("Fireball"), "Delete on an effect names it")
	ctl.hud.accept_dialog()
	await _frames(2)
	t.check(enc.get_effect(placed_fireball.id) == null and not ctl.effect_items.has(placed_fireball.id), "the same for a selected effect")
	_tap(KEY_DELETE)
	t.check(not ctl.hud.has_open_dialog(), "nothing selected: no dialog")


func _test_model_reactions() -> void:
	t.section("the view follows every encounter signal")
	var g := CreatureState.create("Goblin", 7)
	g.position = Vector2i(4, 4)
	enc.add_creature(g)
	t.check(ctl.tokens.has(g.id) and (ctl.tokens[g.id] as TokenItem).position.is_equal_approx(geo.footprint_center(Vector2i(4, 4), 1)),
		"creature_added spawns a token on its cell")
	enc.move_creature(g.id, Vector2i(5, 5))
	await t.create_timer(0.35).timeout
	t.check((ctl.tokens[g.id] as TokenItem).position.is_equal_approx(geo.footprint_center(Vector2i(5, 5), 1)), "creature_changed(position) hops the token")
	enc.set_visible(g.id, false)
	t.check(is_equal_approx((ctl.tokens[g.id] as TokenItem).sprite.self_modulate.a, TokenItem.HIDDEN_ALPHA), "hidden from players: 45% art")
	var sg: MapEffect = null
	for e in enc.effects:
		if e.name == "Spirit Guardians":
			sg = e
	var item: AreaEffectItem = ctl.effect_items[sg.id]
	enc.update_effect(sg.id, {"radius": 5})
	t.check(is_equal_approx(item._bounds.size.x, 10.0 * geo.cell_px), "effect_changed(radius) redraws the template (%.1f px)" % item._bounds.size.x)
	enc.update_effect(sg.id, {"position": [2, 2]})
	t.check(item.position.is_equal_approx(geo.cells_to_world(Vector2(2.5, 2.5))), "effect_changed(position) moves the item")
	t.check(item.is_processing(), "a visible swirl effect animates")
	enc.update_effect(sg.id, {"visible": false})
	t.check(is_equal_approx(item.modulate.a, AreaEffectItem.HIDDEN_ALPHA) and not item.is_processing(), "hidden effects are translucent for the DM and stop animating")
	t.check(ctl.effect_at(geo.cells_to_world(Vector2(2.5, 2.5) + Vector2(1.0, 0.0))) == item, "...but stay clickable (never invisible-but-clickable)")
	enc.update_effect(sg.id, {"visible": true})
	t.check(item.is_processing(), "shown again: animating again")
	enc.remove_creature(g.id)
	await _frames(1)
	t.check(not ctl.tokens.has(g.id), "creature_removed frees the token")
	# the effect's name pill gives way to a creature standing at the template's top edge
	var fb := MapEffect.create("Fireball", "circle", Vector2(16, 9), 2)
	enc.add_effect(fb)
	var fb_item: AreaEffectItem = ctl.effect_items[fb.id]
	var pill_size := Vector2(120, 22)
	t.check(is_equal_approx((fb_item._place_pill(pill_size)[0] as Vector2).y, fb_item._bounds.position.y), "with the top edge free the pill sits above the template")
	var blocker := CreatureState.create("Blocker", 5)
	blocker.position = Vector2i(16, 6)
	enc.add_creature(blocker)
	t.check(is_equal_approx((fb_item._place_pill(pill_size)[0] as Vector2).y, fb_item._bounds.end.y), "a creature on the top edge moves the pill to the bottom edge")
	enc.move_creature(blocker.id, Vector2i(2, 12))
	t.check(is_equal_approx((fb_item._place_pill(pill_size)[0] as Vector2).y, fb_item._bounds.position.y), "…and back to the top once it left")
	enc.remove_creature(blocker.id)
	enc.remove_effect(fb.id)
	await _frames(1)
	# changes pulled from the file (V1 / player view) arrive through the same signals
	var external := CreatureState.create("V1 Wolf", 9)
	external.position = Vector2i(6, 6)
	var cfg := enc.to_config(enc.raw_config.duplicate(true))
	(cfg["creatures"] as Array).append(external.to_dict())
	S.flush_save()
	enc.apply_external(cfg)
	t.check(ctl.tokens.has(external.id), "an externally added creature gets a token")
	enc.remove_creature(external.id)
	await _frames(1)


func _test_token_visuals() -> void:
	t.section("token visual state: conditions, dead, hidden, active, selection, floating numbers")
	var c := _by_name("Cultist")
	var tok: TokenItem = ctl.tokens[c.id]
	for cond in ["Poisoned", "Stunned", "Prone", "Frightened", "Grappled", "Blinded", "Charmed"]:
		enc.set_condition(c.id, cond, true)
	var layout := TokenOverlay.badge_layout(c.conditions)
	t.check((layout["shown"] as Array).size() == 6 and int(layout["overflow"]) == 1, "7 conditions: 6 badges + '+1'")
	t.check(tok.base_color() == TokenItem.NPC_COLOR, "NPC base is red")
	var art := _by_name("Artificer")
	t.check((ctl.tokens[art.id] as TokenItem).base_color() == TokenItem.PC_COLOR, "PC base is blue")
	var labels_before := (ctl.tokens[art.id] as TokenItem).find_children("*", "Label", false, false).size()
	enc.damage(art.id, 3)
	var labels := (ctl.tokens[art.id] as TokenItem).find_children("*", "Label", false, false)
	t.check(labels.size() == labels_before + 1 and (labels[-1] as Label).text == "-3", "damage shows a floating -3")
	enc.heal(art.id, 3)
	labels = (ctl.tokens[art.id] as TokenItem).find_children("*", "Label", false, false)
	t.check((labels[-1] as Label).text == "+3", "healing shows a floating +3")
	enc.damage(c.id, 100)
	t.check(c.is_dead() and tok.base_color() == TokenItem.DEAD_COLOR and tok.sprite.self_modulate.r < 0.6, "Dead: grey base and art")
	enc.set_visible(c.id, false)
	t.check(is_equal_approx(tok.sprite.self_modulate.a, TokenItem.HIDDEN_ALPHA), "hidden: 45% alpha art")
	ctl.select_creature(c.id)
	t.check(tok.is_selected, "selection ring state")
	ctl.select_creature("")
	# unreadable token art: the base shows the creature's initials; long names are trimmed
	var ghost := CreatureState.create("Sir Reginald Featherstonehaugh the Third of Waterford", 5)
	ghost.token_path = base.path_join("missing_token.png")
	ghost.position = Vector2i(2, 2)
	enc.add_creature(ghost)
	await t.create_timer(0.4).timeout
	var gtok: TokenItem = ctl.tokens[ghost.id]
	t.check(gtok._art_missing and gtok.sprite.texture == null and gtok.initials() == "SR", "missing art -> initials on the base (%s)" % gtok.initials())
	var fitted := gtok.overlay.fitted_name(ThemeDB.fallback_font)
	t.check(fitted.ends_with("…") and fitted.length() < ghost.name.length()
		and ThemeDB.fallback_font.get_string_size(fitted, HORIZONTAL_ALIGNMENT_LEFT, -1, TokenOverlay.NAME_FONT_PX).x <= TokenOverlay.NAME_MAX_PX,
		"a long name is trimmed with an ellipsis (%s)" % fitted)
	enc.update_creature(ghost.id, {"name": "Goblin 2"})
	t.check(gtok.initials() == "G" and gtok.overlay.fitted_name(ThemeDB.fallback_font) == "Goblin 2", "numbers are skipped in initials; short names are kept")
	enc.remove_creature(ghost.id)
	await _frames(1)


func _test_fog() -> void:
	t.section("fog of war: DM darkness, vision lights only for living PCs / summons")
	ctl._set_fog(true)
	var pc := _by_name("Artificer")
	var npc := _by_name("Mind Flayer")
	var pc_tok: TokenItem = ctl.tokens[pc.id]
	var npc_tok: TokenItem = ctl.tokens[npc.id]
	t.check(pc_tok.light != null and pc_tok.light.enabled, "a PC has a vision light")
	t.check(npc_tok.light != null and not npc_tok.light.enabled, "an NPC has none")
	var expected := (60.0 / GridGeometry.FEET_PER_CELL * geo.cell_px) / (FogOfWarManager.LIGHT_TEXTURE_PX * 0.5)
	t.check(is_equal_approx(pc_tok.light.texture_scale, expected), "60 ft radius in cells (texture_scale %.3f)" % pc_tok.light.texture_scale)
	t.check(pc_tok.light.shadow_enabled, "walls cast shadows")
	var summon := CreatureState.create("Owl", 1)
	summon.summoned_by = pc.id
	summon.summon_color = "#d2b48c"
	summon.position = Vector2i(9, 3)
	enc.add_creature(summon)
	var s_tok: TokenItem = ctl.tokens[summon.id]
	t.check(s_tok.light.enabled and s_tok.base_color() == Color("#d2b48c"), "a summon sees and wears its summon color")
	enc.damage(summon.id, 50)
	t.check(summon.is_dead() and not s_tok.light.enabled, "a dead creature gives no vision")
	enc.remove_creature(summon.id)
	ctl._set_fog(false)
	t.check(not pc_tok.light.enabled and not ctl.fog._modulate.visible, "fog off: no lights, no darkness")
	await _frames(1)


func _test_living() -> void:
	t.section("living map: L toggles, settings persist per map")
	t.check(not ctl.map_layer.is_living_enabled(), "off by default")
	_tap(KEY_L)
	t.check(ctl.map_layer.is_living_enabled(), "L enables the living map")
	var living: Dictionary = S.get_map_settings().get("living", {})
	t.check(living.get("enabled") == true, "the switch is stored under maps[file].living in the adventure config")
	ctl._on_living_settings_changed({"weather": "rain", "intensity": 0.5})
	living = S.get_map_settings().get("living", {})
	t.check(living.get("weather") == "rain" and is_equal_approx(float(living.get("intensity", 0.0)), 0.5)
		and ctl.map_layer.get_living_settings().get("weather") == "rain", "HUD settings reach the map layer and the file")
	var adventure: Dictionary = JsonCodec.parse(t.read_text(base.path_join("map_library/config.json")))["data"]
	var entry: Dictionary = adventure["maps"][MAP_FILE]
	t.check(entry.has("living") and int(entry["w"]) == 20 and entry.has("scan_data"), "the adventure entry keeps its V1 keys next to 'living'")
	_tap(KEY_L)
	t.check(not ctl.map_layer.is_living_enabled() and S.get_map_settings()["living"]["enabled"] == false, "L disables it (persisted)")
	ctl._set_fog(true)
	ctl._set_fog(false)


func _test_right_click() -> void:
	t.section("right-click opens the HUD menus (spy)")
	var spy := SpyHud.new()
	ctl.hud.queue_free()
	ctl.hud = spy
	ctl.add_child(spy)
	await _frames(2)
	var c := _by_name("Artificer")
	_press(_screen(_cell(c.position)), MOUSE_BUTTON_RIGHT)
	_release(_screen(_cell(c.position)), MOUSE_BUTTON_RIGHT)
	t.check(spy.calls.size() == 1 and spy.calls[0][0] == "token" and spy.calls[0][1] == c.id, "token -> open_token_menu(id, pos)")
	t.check(ctl.selected_id == c.id, "...and the token is selected")
	var sg: MapEffect = null
	for e in enc.effects:
		if e.name == "Spirit Guardians":
			sg = e
	var inside := geo.cells_to_world(sg.get_center() + Vector2(1.0, 0.0))
	_press(_screen(inside), MOUSE_BUTTON_RIGHT)
	_release(_screen(inside), MOUSE_BUTTON_RIGHT)
	t.check(spy.calls[-1][0] == "effect" and spy.calls[-1][1] == sg.id and ctl.selected_effect_id == sg.id and ctl.selected_id == "",
		"effect -> open_effect_menu(id, pos), selected")
	var empty_cell := Vector2i(18, 1)
	_press(_screen(_cell(empty_cell)), MOUSE_BUTTON_RIGHT)
	_release(_screen(_cell(empty_cell)), MOUSE_BUTTON_RIGHT)
	t.check(spy.calls[-1][0] == "map" and spy.calls[-1][1] == empty_cell, "empty map -> open_map_menu(cell, pos)")
	t.check(spy.calls[-1][2] == _screen(_cell(empty_cell)), "the screen position is passed through")
	var sliver := geo.cells_to_world(Vector2(geo.cols + 0.3, 2.5)) # past the last column (a map sliver outside a calibrated lattice)
	_press(_screen(sliver), MOUSE_BUTTON_RIGHT)
	_release(_screen(sliver), MOUSE_BUTTON_RIGHT)
	t.check(spy.calls[-1][0] == "map" and spy.calls[-1][1] == Vector2i(geo.cols - 1, 2), "a right-click past the lattice opens the menu for the edge cell (%s)" % str(spy.calls[-1][1]))


## A grid whose cell (0,0) does not start at pixel (0,0): every layer converts through the geometry.
func _test_offset_grid() -> void:
	t.section("calibrated grid with an origin: tokens, drops, walls and fog follow it")
	var c := _by_name("Beholder")
	var tok: TokenItem = ctl.tokens[c.id]
	var err: Error = S.calibrate_grid({"cell_px": 30.0, "origin": Vector2(7.0, -4.0), "cols": 26, "rows": 18})
	await _frames(2)
	geo = enc.geometry
	t.check(err == OK and geo.cols == 26 and geo.rows == 18 and geo.cell_px == 30.0 and geo.origin == Vector2(7.0, -4.0),
		"calibrate_grid rebuilt the geometry (%s @ %.1f px from %s)" % [geo.size_cells(), geo.cell_px, geo.origin])
	t.check(ctl.grid_overlay.geometry == geo and ctl.wall_layer.geometry == geo and ctl.range_overlay.geometry == geo
		and ctl.ruler_overlay.geometry == geo and ctl.placement_overlay.geometry == geo, "every layer got the new geometry")
	t.check(tok.position.is_equal_approx(Vector2(7.0, -4.0) + (Vector2(c.position) + Vector2(0.5, 0.5)) * 30.0),
		"the token sits on origin + (cell + 0.5) * cell_px (%s)" % tok.position)
	t.check(ctl.map_layer.get_grid_info() == Vector2i(26, 18), "the map layer follows")
	t.check(ctl.hud.title_label.text.contains("26×18") and ctl.hud.title_label.text.contains("DM"), "the HUD title shows the DM grid: " + ctl.hud.title_label.text)
	var target := Vector2i(10, 6)
	_drag(_cell(c.position), _cell(target), MOUSE_BUTTON_LEFT, true)
	t.check(c.position == target, "a drop on a cell's screen center lands on that cell (%s)" % c.position)
	await _settle()
	t.check(tok.position.is_equal_approx(geo.footprint_center(target, 1)), "...and the token is drawn there (%s)" % tok.position)
	t.check(ctl.token_at(geo.cell_center(target)) == tok and ctl.token_at(geo.cell_center(target + Vector2i(1, 0))) == null,
		"hit-testing uses the same cells")
	_tap(KEY_W)
	var row := 12
	_drag(_cell(Vector2i(20, row)), _cell(Vector2i(22, row)))
	t.check(enc.has_wall(Vector2i(20, row)) and enc.has_wall(Vector2i(22, row)) and enc.walls.size() == 3,
		"wall strokes paint the cells under the pointer on the offset grid (%d cells)" % enc.walls.size())
	t.check(_live_children(ctl.fog._occluders) == 3, "fog occluders follow (%d)" % _live_children(ctl.fog._occluders))
	var strip := _screen(Vector2(3.0, 200.0)) # inside the image, left of the grid's origin: column -1
	_press(strip)
	t.check(ctl.tools.gesture == &"", "a stroke cannot start in the image strip before the grid")
	_release(strip)
	enc.clear_walls()
	_tap(KEY_ESCAPE)
	await _frames(1)


func _test_perf() -> void:
	t.section("idle frame cost with 30 extra tokens + 10 extra effects")
	for i in 30:
		var c := CreatureState.create("Perf %d" % i, 10)
		c.position = Vector2i(i % 10, 1 + floori(i / 10.0))
		enc.add_creature(c, false)
	var names := ["Fireball", "Web", "Fog Cloud", "Darkness", "Lava"]
	for i in 10:
		ctl.place_effect(names[i % names.size()], Vector2i(2 + i, 2 + i % 3))
	await _frames(10)
	var processing := 0
	for tok: TokenItem in ctl.tokens.values():
		if tok.is_processing():
			processing += 1
	t.check(ctl.tokens.size() >= 38 and processing == 0, "%d tokens, none processing per frame" % ctl.tokens.size())
	var animated := 0
	var running := 0
	for item: AreaEffectItem in ctl.effect_items.values():
		if item.effect.visible and item.effect.animation != "":
			animated += 1
		if item.is_processing():
			running += 1
	t.check(running == animated, "only visible animated effects process (%d of %d)" % [running, ctl.effect_items.size()])
	var t0 := Time.get_ticks_usec()
	var worst := 0
	for i in 60:
		var a := Time.get_ticks_usec()
		await t.process_frame
		worst = maxi(worst, Time.get_ticks_usec() - a)
	var avg_ms := (Time.get_ticks_usec() - t0) / 60000.0
	t.check(avg_ms < 8.0 and worst < 40000, "60 idle frames: avg %.2f ms, worst %.1f ms" % [avg_ms, worst / 1000.0])


## A 20 x 14 cell map (40 px cells): a flat void fill with a floor room at cells 4..15 x 3..10 and a 10 px ink
## outline just outside it, the scene tests/analysis/test_wall_suggester.gd measures (40 boundary cells).
static func _room_image() -> Image:
	var cell := 40
	var w := 20 * cell
	var h := 14 * cell
	var data := PackedByteArray()
	data.resize(w * h * 3)
	var seed_v := 12345
	for y in h:
		for x in w:
			var o := (y * w + x) * 3
			if x >= 4 * cell and x < 16 * cell and y >= 3 * cell and y < 11 * cell:
				seed_v = (seed_v * 1103515245 + 12345) & 0x7fffffff
				var n := (seed_v >> 16) % 41 - 20
				data[o] = clampi(150 + n, 0, 255)
				data[o + 1] = clampi(130 + n, 0, 255)
				data[o + 2] = clampi(100 + n, 0, 255)
			else:
				data[o] = 41
				data[o + 1] = 49
				data[o + 2] = 60
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, data)
	var ink := Color8(25, 22, 20)
	img.fill_rect(Rect2i(4 * cell - 10, 3 * cell - 10, 12 * cell + 20, 10), ink)
	img.fill_rect(Rect2i(4 * cell - 10, 11 * cell, 12 * cell + 20, 10), ink)
	img.fill_rect(Rect2i(4 * cell - 10, 3 * cell, 10, 8 * cell), ink)
	img.fill_rect(Rect2i(16 * cell, 3 * cell, 10, 8 * cell), ink)
	return img


## Opens the 2D table on another map of the sandbox library (an empty encounter folder).
func _open_map(path: String) -> void:
	S.end_encounter()
	S.start_encounter(path, Vector2i.ZERO)
	S.goto_tabletop_2d()
	await _frames(4)
	ctl = t.current_scene as TabletopController
	enc = S.encounter
	var n := 0
	while ctl != null and not ctl.map_decided and n < 600:
		await t.process_frame
		n += 1
	while S.is_calibrating() and n < 900:
		await t.process_frame
		n += 1
	geo = enc.geometry
	if ctl != null:
		ctl.camera.snap()
	await _frames(2)


func _test_calibrate_tool() -> void:
	t.section("calibrate tool: a rectangle over N x M cells sets the cell size and origin")
	var synth := base.path_join("map_library/Cave/Test Room - 20x14.png")
	DirAccess.make_dir_recursive_absolute(synth.get_base_dir())
	_room_image().save_png(synth)
	await _open_map(synth)
	t.check(ctl != null and geo.cols == 20 and geo.rows == 14 and is_equal_approx(geo.cell_px, 40.0) and geo.origin == Vector2.ZERO,
		"the synthetic room opens on the file name's 20x14 grid (%s @ %.1f)" % [geo.size_cells(), geo.cell_px])
	var panel: GridCalibrationPanel = ctl.hud.calibration_panel
	ctl.hud.tool_requested.emit(&"calibrate")
	t.check(ctl.tools.tool == &"calibrate" and panel.is_open() and ctl.calibration_overlay.is_active and not ctl.wall_layer.painting,
		"Calibrate grid… enters the calibrate tool and opens its panel")
	t.check(panel.counts() == Vector2i(5, 3) and panel.apply_btn.disabled and panel._values.text.begins_with("Now: from file name"),
		"the panel starts at 5 x 3 cells with Apply disabled and describes the current grid: " + panel._values.text)
	# a rectangle over 5 x 3 cells, 5 px off the current lattice: cell 40, origin (5, 5)
	var a := Vector2(85.0, 125.0)
	var b := Vector2(285.0, 245.0)
	_press(_screen(a))
	_move(_screen(a.lerp(b, 0.5)), _screen(a))
	t.check(ctl.tools.gesture == &"measure" and ctl.calibration_overlay.rect.has_area() and not panel.candidate.is_empty(),
		"mid-drag: the rectangle and its lattice are previewed live")
	_move(_screen(b), _screen(a.lerp(b, 0.5)))
	_release(_screen(b))
	var cand: Dictionary = panel.candidate
	t.check(ctl.tools.gesture == &"" and not cand.is_empty() and absf(float(cand["cell_px"]) - 40.0) < 0.05 and (cand["origin"] as Vector2).is_equal_approx(Vector2(5, 5))
		and cand["cols"] == 20 and cand["rows"] == 14, "release: cell 40 px, origin (5, 5), 20 x 14 (%s)" % MapCalibration.describe(cand))
	t.check(ctl.calibration_overlay.candidate == cand and ctl.calibration_overlay.rect.is_equal_approx(Rect2(a, b - a)), "the overlay previews the same lattice and rectangle")
	t.check(enc.geometry.origin == Vector2.ZERO and not panel.apply_btn.disabled and not S.is_dirty(), "nothing is applied or written before Apply")
	panel.rows_spin.value = 4
	t.check(absf(float(panel.candidate["cell_px"]) - 320.0 / 9.0) < 0.05 and panel._warning.visible and ctl.calibration_overlay.counts == Vector2i(5, 4),
		"changing the counts recomputes the lattice from the same rectangle and warns when the axes disagree")
	panel.rows_spin.value = 3
	t.check(not panel._warning.visible and absf(float(panel.candidate["cell_px"]) - 40.0) < 0.05, "...back to 5 x 3")
	await _pointer_to_map(b)
	_tap(KEY_ESCAPE)
	t.check(ctl.tools.tool == &"calibrate" and not ctl.calibration_overlay.rect.has_area() and panel.candidate.is_empty() and panel.apply_btn.disabled,
		"Esc drops the rectangle and stays in the tool")
	_tap(KEY_ESCAPE)
	t.check(ctl.tools.tool == &"select" and not panel.is_open() and not ctl.calibration_overlay.is_active, "Esc again leaves the tool and closes the panel")
	# measure again and apply: saved, the table, the title and the file follow
	ctl.hud.tool_requested.emit(&"calibrate")
	_drag(a, b)
	var cals: Array = []
	var on_cal := func(c: Dictionary) -> void: cals.append(c)
	S.calibration_changed.connect(on_cal)
	var toasts_before: int = ctl.hud._toast_box.get_child_count()
	panel.apply_btn.pressed.emit()
	await _frames(2)
	geo = enc.geometry
	t.check(geo.origin.is_equal_approx(Vector2(5, 5)) and absf(geo.cell_px - 40.0) < 0.05 and geo.cols == 20 and geo.rows == 14,
		"Apply: the table's geometry has the measured grid (%s from %s)" % [geo.size_cells(), geo.origin])
	t.check(ctl.tools.tool == &"select" and not panel.is_open() and not ctl.calibration_overlay.is_active, "...the tool is left and the panel closed")
	t.check(cals.size() >= 1 and S.calibration["source"] == "dm" and S.calibration["saved"] == true and ctl.hud.title_label.text.contains("DM"),
		"...Session.calibration is the DM's, saved, and the HUD title says so: " + ctl.hud.title_label.text)
	var entry := ConfigManager.get_map_entry(base.path_join("map_library"), synth.get_file())
	var v2: Dictionary = entry.get("scan_data", {}).get("v2_grid", {})
	t.check(entry["w"] == 20 and entry["h"] == 14 and v2.get("source") == "dm" and v2.get("origin") == [5.0, 5.0] and absf(float(v2.get("cell_px", 0.0)) - 40.0) < 0.05,
		"...written as maps[file].scan_data.v2_grid + w/h")
	t.check(ctl.hud._toast_box.get_child_count() == mini(toasts_before + 1, TabletopHUD.MAX_TOASTS), "...and toasted")
	t.check(ctl.wall_layer.geometry == geo and ctl.grid_overlay.geometry == geo and (ctl.tokens.values()[0] as TokenItem).geometry == geo if not ctl.tokens.is_empty() else true,
		"every layer follows the applied grid")
	S.calibration_changed.disconnect(on_cal)
	# Auto-detect previews the detector's answer without touching the table; Reset forgets the saved grid
	ctl.hud.tool_requested.emit(&"calibrate")
	panel.detect_btn.pressed.emit()
	t.check(panel.detect_btn.text == "Analysing…" and panel.detect_btn.disabled, "Auto-detect runs on a worker")
	var t0 := Time.get_ticks_msec()
	while panel.detect_btn.text != "Auto-detect" and Time.get_ticks_msec() - t0 < 20000:
		await t.process_frame
	t.check(not panel.candidate.is_empty() and panel.candidate["source"] != "dm" and panel._warning.visible and panel._warning.text.contains("No printed grid")
		and enc.geometry.origin.is_equal_approx(Vector2(5, 5)), "no printed grid on the room: the file-name grid is offered with a note, the table unchanged (%s)" % MapCalibration.kind_label(panel.candidate))
	panel.reset_btn.pressed.emit()
	t0 = Time.get_ticks_msec()
	while S.is_calibrating() and Time.get_ticks_msec() - t0 < 20000:
		await t.process_frame
	entry = ConfigManager.get_map_entry(base.path_join("map_library"), synth.get_file())
	t.check(not (entry.get("scan_data", {}) as Dictionary).has("v2_grid") and S.calibration["saved"] == false and S.encounter.geometry.origin == Vector2.ZERO,
		"Reset forgets the saved calibration: the grid is resolved again from the file name (%s)" % MapCalibration.describe(S.calibration))
	panel.cancel_btn.pressed.emit()
	t.check(ctl.tools.tool == &"select" and not panel.is_open(), "Cancel leaves the tool")
	geo = enc.geometry


func _test_wall_suggestions() -> void:
	t.section("wall suggestions: worker analysis, preview, slider, fill void, one paint_walls on Accept")
	var panel: WallSuggestPanel = ctl.hud.wall_suggest_panel
	var changed := [0]
	var cb := func() -> void: changed[0] += 1
	enc.walls_changed.connect(cb)
	enc.paint_walls([Vector2i(3, 5)], true) # one ring cell is a wall already
	S.flush_save()
	changed[0] = 0
	var log_n := enc.log.size()
	ctl.hud.open_wall_suggestions()
	t.check(panel.is_open() and panel.is_running() and panel.accept_btn.disabled, "Suggest walls… opens the panel and starts the analysis")
	var t0 := Time.get_ticks_msec()
	while panel.is_running() and Time.get_ticks_msec() - t0 < 20000:
		await t.process_frame
	t.check(not panel.is_running() and not panel.result.is_empty() and str(panel.result.get("notes", "")).contains("void colour"),
		"the analysis found the void fill (%s)" % str(panel.result.get("notes", "")))
	var proposed := panel.proposed_cells()
	t.check(proposed.size() == 39 and not proposed.has(Vector2i(3, 5)) and proposed.has(Vector2i(4, 2)) and proposed.has(Vector2i(16, 5)),
		"39 boundary cells proposed (the 40th is a wall already): %d" % proposed.size())
	t.check(ctl.wall_layer.suggestion.size() == 39 and panel.count_label.text.contains("39 cells proposed") and panel.count_label.text.contains("1 already"),
		"the wall layer previews them; the panel counts them: " + panel.count_label.text)
	t.check(enc.walls.size() == 1 and changed[0] == 0 and not S.is_dirty(), "nothing is painted before Accept")
	panel.set_sensitivity(0.0)
	var void_only := panel.proposed_cells().size()
	panel.set_sensitivity(1.0)
	var most := panel.proposed_cells().size()
	t.check(void_only == 39 and most >= void_only and ctl.wall_layer.suggestion.size() == most, "the slider re-thresholds at once (void only %d, most %d)" % [void_only, most])
	panel.set_sensitivity(WallSuggestPanel.DEFAULT_SENSITIVITY)
	panel.fill_check.button_pressed = true
	t.check(panel.is_running(), "Fill void re-runs the analysis")
	t0 = Time.get_ticks_msec()
	while panel.is_running() and Time.get_ticks_msec() - t0 < 20000:
		await t.process_frame
	var filled := panel.proposed_cells()
	t.check(filled.size() == 183 and filled.has(Vector2i(0, 0)) and not filled.has(Vector2i(8, 6)), "with the void filled every outside cell is proposed (%d), the floor is not" % filled.size())
	panel.accept_btn.pressed.emit()
	await _frames(1)
	t.check(enc.walls.size() == 184 and changed[0] == 1 and enc.log.size() == log_n + 1 and str(enc.log.get_entries()[-1]["text"]) == "Painted 183 wall cells",
		"Accept: ONE paint_walls, one walls_changed, one log line (%d walls)" % enc.walls.size())
	t.check(S.is_dirty() and not panel.is_open() and ctl.wall_layer.suggestion.is_empty(), "...pending for the autosave, panel closed, preview cleared")
	t.check((ctl.hud._toast_box.get_child(ctl.hud._toast_box.get_child_count() - 1).get_child(0) as Label).text.contains("183 wall cells"), "...and toasted")
	enc.clear_walls()
	changed[0] = 0
	ctl.hud.open_wall_suggestions()
	t0 = Time.get_ticks_msec()
	while panel.is_running() and Time.get_ticks_msec() - t0 < 20000:
		await t.process_frame
	t.check(ctl.wall_layer.suggestion.size() == panel.proposed_cells().size() and panel.proposed_cells().size() > 0, "opened again: a fresh preview")
	_tap(KEY_ESCAPE)
	t.check(not panel.is_open() and ctl.wall_layer.suggestion.is_empty() and enc.walls.is_empty() and changed[0] == 0, "Esc cancels: nothing painted, preview gone")
	# the grid changes while a proposal is shown (the detector's late answer, a calibration): redone on the new grid
	ctl.hud.open_wall_suggestions()
	t0 = Time.get_ticks_msec()
	while panel.is_running() and Time.get_ticks_msec() - t0 < 20000:
		await t.process_frame
	var before := panel.proposed_cells()
	S.calibrate_grid({"cell_px": 40.0, "origin": Vector2(20.0, 20.0), "cols": 19, "rows": 13})
	t.check(panel.is_running() and panel.is_open(), "a grid change while the proposal is shown runs the analysis again")
	t0 = Time.get_ticks_msec()
	while panel.is_running() and Time.get_ticks_msec() - t0 < 20000:
		await t.process_frame
	var after := panel.proposed_cells()
	var inside := not after.is_empty()
	for c in after:
		if not enc.geometry.in_bounds(c):
			inside = false
	t.check(int(panel.result.get("cols", 0)) == 19 and int(panel.result.get("rows", 0)) == 13 and inside and after != before
		and ctl.wall_layer.suggestion.size() == after.size(), "...the proposal is on the new 19 x 13 grid (%d cells, was %d)" % [after.size(), before.size()])
	# a change that arrives while the analysis still runs: the stale result is dropped, the final one fits the grid
	panel.close()
	ctl.hud.open_wall_suggestions()
	S.calibrate_grid({"cell_px": 40.0, "origin": Vector2.ZERO, "cols": 20, "rows": 14})
	t0 = Time.get_ticks_msec()
	while panel.is_running() and Time.get_ticks_msec() - t0 < 20000:
		await t.process_frame
	t.check(int(panel.result.get("cols", 0)) == 20 and panel.proposed_cells().size() == 40 and enc.walls.is_empty(),
		"a change during the analysis: the stale result is dropped, the 40 boundary cells of the 20 x 14 grid are back (cols %d, %d cells, %d walls)"
		% [int(panel.result.get("cols", 0)), panel.proposed_cells().size(), enc.walls.size()])
	# the map type: Auto by default (the void room is a dungeon), Outdoor re-runs the analysis on the cached image
	t.check(panel.map_type() == "auto" and str(panel.result.get("map_type", "")) == "dungeon", "map type Auto: the void room is read as a dungeon")
	panel.set_map_type("outdoor")
	t.check(panel.is_running(), "choosing Outdoor runs the analysis again")
	t0 = Time.get_ticks_msec()
	while panel.is_running() and Time.get_ticks_msec() - t0 < 20000:
		await t.process_frame
	t.check(str(panel.result.get("map_type", "")) == "outdoor" and str(panel.result.get("notes", "")).contains("outdoor")
		and panel.proposed_cells().size() >= 40, "...as an outdoor map, the void ring still proposed (%s)" % str(panel.result.get("notes", "")))
	_tap(KEY_ESCAPE)
	ctl.hud.open_wall_suggestions()
	t.check(panel.map_type() == "auto", "reopened: back to Auto (a forced type never carries over to the next map)")
	_tap(KEY_ESCAPE)
	enc.walls_changed.disconnect(cb)
