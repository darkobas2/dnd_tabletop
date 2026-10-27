class_name TabletopController
extends Node2D

## 2D tabletop: renders Session.encounter (the only game state) and routes every pointer event
## through TabletopTools (the HUD gets its clicks first). View nodes are keyed by id and never hold
## a copy of the model; every change goes through the EncounterState API, which logs and autosaves.
## Opening a map never writes anything: a failed or video map can never wipe a config.

const NO_CELL := Vector2i(-1, -1)
## "Measure from here" starts at the map menu's cell only this soon after it opened (and before
## any other click or key).
const MENU_CELL_MS := 5000

var encounter: EncounterState = null
var map_path: String = ""

var camera: TabletopCamera
var board: Node2D
var map_backdrop: Polygon2D
var map_layer: MapLayer
var grid_overlay: GridOverlay
var wall_layer: WallLayer
var range_overlay: MovementRangeOverlay
var ruler_overlay: RulerOverlay
var placement_overlay: EffectPlacementOverlay
var calibration_overlay: CalibrationOverlay
var fog: FogOfWarManager
var effects_node: Node2D
var tokens_node: Node2D
var hud: TabletopHUD
var tools: TabletopTools

## creature id -> TokenItem
var tokens: Dictionary = {}
## effect id -> AreaEffectItem
var effect_items: Dictionary = {}
var selected_id: String = ""
var selected_effect_id: String = ""
var names_visible: bool = true
var fullscreen: bool = false
## map_ready or map_failed arrived: the board is shown, laid out on the real grid.
var map_decided: bool = false

## [Signal, Callable] pairs connected to the encounter (disconnected on exit: it outlives us).
var _links: Array = []
var _living_error_shown: bool = false
var _last_free_rect: Rect2 = Rect2()
var _preparing_toast: SceneTreeTimer = null
var _preparing_toasted: bool = false
var _menu_cell := NO_CELL
var _menu_cell_ms := 0


func _ready() -> void:
	encounter = Session.encounter
	if encounter == null and Session.resume_last_encounter() != ERR_DOES_NOT_EXIST:
		encounter = Session.encounter
	if encounter == null:
		push_warning("TabletopController: no encounter and no last map; back to the launcher")
		Session.goto_launcher.call_deferred()
		return
	map_path = encounter.map_path
	names_visible = bool(Session.get_setting("names_visible"))
	tools = TabletopTools.new(self)
	_build_scene_hierarchy()
	_build_hud()
	_bind_encounter()
	_relayout()
	for c in encounter.creatures:
		_add_token(c)
	for e in encounter.effects:
		_add_effect_item(e)
	_refresh_turn()
	hud.set_toggle_state(&"grid", grid_overlay.show_grid)
	hud.set_toggle_state(&"fog", fog.enabled)
	hud.set_toggle_state(&"names", names_visible)
	_set_walls_visible(bool(Session.get_setting("walls_visible", true)), false)
	wall_layer.set_view_scale(1.0 / camera.zoom.x)
	hud.set_active_tool(tools.tool)
	hud.set_view_mode(&"2d")
	_load_map()
	if encounter.load_error != "":
		hud.show_toast("config.json could not be read — this table is READ-ONLY, nothing will be saved. " +
			encounter.load_error, &"error")
	if Session.adventure_load_error != "":
		hud.show_toast("The adventure config (map_library/config.json) cannot be read — grid calibration fell back to the file name and per-map settings cannot be stored. " +
			Session.adventure_load_error, &"warning")
	Session.quit_blocked.connect(_on_quit_blocked)
	Session.external_change_merged.connect(_on_external_merged)


## The window lost focus: releases never arrive, so a drag / stroke / held pan key would stick.
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		if tools != null:
			tools.cancel_gesture()
		if camera != null:
			camera.release_pan_keys()


func _exit_tree() -> void:
	for pair: Array in _links:
		var sig: Signal = pair[0]
		if sig.is_connected(pair[1]):
			sig.disconnect(pair[1])
	_links.clear()
	for pair: Array in [[Session.quit_blocked, _on_quit_blocked], [Session.external_change_merged, _on_external_merged]]:
		var sig: Signal = pair[0]
		if sig.is_connected(pair[1]):
			sig.disconnect(pair[1])


func _build_scene_hierarchy() -> void:
	camera = TabletopCamera.new()
	camera.name = "Camera2D"
	add_child(camera)
	camera.zoom_changed.connect(_on_zoom_changed)
	# Everything drawn lives under Board, hidden until the map size is known (no placeholder flash).
	board = Node2D.new()
	board.name = "Board"
	board.visible = false
	add_child(board)

	map_backdrop = Polygon2D.new()
	map_backdrop.name = "MapBackdrop"
	map_backdrop.color = Color("#1b1f2a")
	map_backdrop.visible = false
	board.add_child(map_backdrop)

	map_layer = MapLayer.new()
	map_layer.name = "MapLayer"
	board.add_child(map_layer)

	grid_overlay = _layer(GridOverlay.new(), "GridOverlay", 1)
	wall_layer = _layer(WallLayer.new(), "WallLayer", 2)
	effects_node = _layer(Node2D.new(), "AreaEffects", 3)
	range_overlay = _layer(MovementRangeOverlay.new(), "MovementRange", 5)
	tokens_node = _layer(Node2D.new(), "Tokens", 6) # living-map particles: ground z 5, weather z 7
	ruler_overlay = _layer(RulerOverlay.new(), "Ruler", 8)
	placement_overlay = _layer(EffectPlacementOverlay.new(), "EffectPlacement", 8)
	calibration_overlay = _layer(CalibrationOverlay.new(), "Calibration", 9)
	_layer(PingLayer.new(), "Pings", 9)
	_layer(ProposalLayer.new(), "Proposals", 8)
	fog = FogOfWarManager.new()
	fog.vision_radius_ft = int(Session.get_setting("vision_radius_ft"))
	fog.darkvision_of = _darkvision_of
	board.add_child(fog)


func _layer(node: Node2D, node_name: String, z: int) -> Node2D:
	node.name = node_name
	node.z_index = z
	board.add_child(node)
	return node


func _build_hud() -> void:
	hud = TabletopHUD.new()
	add_child(hud)
	hud.tool_requested.connect(_on_tool_requested)
	hud.place_effect_requested.connect(_on_place_effect_requested)
	hud.place_map_effect_requested.connect(func(e: MapEffect, aim_only: bool) -> void: tools.begin_place_effect(e, aim_only))
	hud.fit_requested.connect(_fit_view)
	hud.zoom_requested.connect(func(factor: float) -> void: camera.zoom_by(factor))
	hud.toggle_requested.connect(_on_toggle_requested)
	hud.center_on_creature_requested.connect(_center_on_creature)
	hud.select_creature_requested.connect(select_creature)
	hud.exit_requested.connect(_exit_to_launcher)
	hud.switch_view_requested.connect(_on_switch_view_requested)
	hud.living_settings_changed.connect(_on_living_settings_changed)
	hud.living_overrides_saved.connect(_on_living_overrides_saved)
	hud.dock.collapsed_changed.connect(_on_dock_collapsed)
	hud.story_ui.panel.visibility_changed.connect(_on_story_toggled)
	hud.wall_suggestion_changed.connect(wall_layer.set_suggestion)
	hud.calibration_preview_changed.connect(calibration_overlay.set_candidate)
	hud.calibration_panel.counts_changed.connect(calibration_overlay.set_counts)
	hud.calibration_panel.applied.connect(func(_cal: Dictionary) -> void: set_tool(&"select"))
	hud.calibration_panel.cancelled.connect(func() -> void:
		if tools.tool == &"calibrate":
			set_tool(&"select"))
	hud.targeting_started.connect(func(_id: String) -> void: set_tool(&"target"))
	hud.targeting.picked.connect(func(_a: String, _t: String) -> void: set_tool(&"select"))
	hud.targeting.screen_of = func(id: String) -> Variant:
		var tok: TokenItem = tokens.get(id)
		return world_to_screen(tok.global_position) if tok != null else null


func _bind_encounter() -> void:
	_link(encounter.creature_added, _on_creature_added)
	_link(encounter.creature_removed, _on_creature_removed)
	_link(encounter.creature_changed, _on_creature_changed)
	_link(encounter.effect_added, _on_effect_added)
	_link(encounter.effect_removed, _on_effect_removed)
	_link(encounter.effect_changed, _on_effect_changed)
	_link(encounter.walls_changed, _on_walls_changed)
	_link(encounter.combat_changed, _refresh_turn)
	_link(encounter.geometry_changed, _on_geometry_changed)


func _link(sig: Signal, cb: Callable) -> void:
	sig.connect(cb)
	_links.append([sig, cb])


func _load_map() -> void:
	map_layer.map_ready.connect(_on_map_ready, CONNECT_ONE_SHOT)
	map_layer.map_failed.connect(_on_map_failed, CONNECT_ONE_SHOT)
	map_layer.video_status_changed.connect(_on_video_status)
	map_layer.living_analyzed.connect(func(_coverage: Dictionary, _auto: Dictionary) -> void: _refresh_living_popover())
	map_layer.load_map(map_path)


## The image / video native size is known: it builds the real grid (Session.set_map_pixel_size).
func _on_map_ready(px: Vector2) -> void:
	Session.set_map_pixel_size(px)
	map_backdrop.visible = false
	_show_board()
	_apply_saved_living()


## Nothing can be shown: the DM still gets the grid of the configured size (nothing is written).
func _on_map_failed(error: String) -> void:
	hud.show_toast(error, &"error")
	map_backdrop.visible = true
	_show_board()


func _show_board() -> void:
	if not is_inside_tree():
		return # map_ready is deferred: the scene may already have been left
	map_decided = true
	board.visible = true
	_relayout()
	_fit_view()
	_warn_out_of_bounds()


## A cached video starts within a second: the "preparing" toast waits so it is not shown for nothing.
func _on_video_status(status: StringName, detail: String) -> void:
	match status:
		MapLayer.STATUS_PREPARING:
			if _preparing_toast == null:
				_preparing_toast = get_tree().create_timer(1.5)
				_preparing_toast.timeout.connect(_toast_preparing)
		MapLayer.STATUS_PLAYING:
			if _preparing_toasted:
				hud.show_toast("Video map playing.", &"success")
			_preparing_toast = null
		MapLayer.STATUS_UNAVAILABLE:
			_preparing_toast = null
			hud.show_toast(detail, &"warning")


func _toast_preparing() -> void:
	if _preparing_toast != null and not _preparing_toasted:
		_preparing_toasted = true
		hud.show_toast("Preparing the video map for playback — its poster is shown meanwhile.")


## Per-map living settings (adventure maps[file].living) and the global default. The analysis runs
## even while the living map is off, so the HUD's settings popover shows this map's values.
func _apply_saved_living() -> void:
	var living: Variant = Session.get_map_settings().get("living", {})
	if typeof(living) != TYPE_DICTIONARY:
		living = {}
	map_layer.set_living_settings(living)
	var on := bool((living as Dictionary).get("enabled", Session.get_setting("living_map_default")))
	map_layer.set_living_enabled(on)
	if not on:
		map_layer.request_living_analysis()
	hud.set_toggle_state(&"living", on)
	_refresh_living_popover()


func _refresh_living_popover() -> void:
	if map_decided and map_layer.is_ready():
		hud.set_living_settings(map_layer.get_living_settings())


## Everything that depends on the grid geometry.
func _relayout() -> void:
	var geo := encounter.geometry
	var size := geo.map_px
	map_backdrop.polygon = PackedVector2Array([Vector2.ZERO, Vector2(size.x, 0), size, Vector2(0, size.y)])
	grid_overlay.setup(geo)
	wall_layer.setup(geo, encounter.walls)
	fog.build_occluders(encounter.get_walls(), geo)
	fog.set_lighting(Vision.lighting_of(Session.get_map_settings(), Session.map_path))
	hud.set_lighting(fog.lighting)
	map_layer.set_grid_info(geo.cols, geo.rows, geo.cell_px)
	range_overlay.geometry = geo
	ruler_overlay.geometry = geo
	placement_overlay.geometry = geo
	calibration_overlay.set_geometry(geo)
	for t: TokenItem in tokens.values():
		t.set_geometry(geo)
		fog.update_light(t)
	for item: AreaEffectItem in effect_items.values():
		item.set_geometry(geo)


## Fits the map and its grid — plus any token saved outside the grid, so the DM can drag it back —
## into the area the HUD leaves free.
func _fit_view() -> void:
	var geo := encounter.geometry
	var content := geo.map_rect().merge(geo.grid_rect())
	for c in encounter.out_of_bounds_creatures():
		content = content.merge(geo.cell_rect(c.position, c.get_footprint()))
	camera.fit_to_rect(content, _free_view_rect())


func _warn_out_of_bounds() -> void:
	var names := PackedStringArray()
	for c in encounter.out_of_bounds_creatures():
		names.append(c.name)
	if not names.is_empty():
		hud.show_toast("%d creature%s outside the %dx%d grid (%s) — drag them back onto the map." % [
			names.size(), "" if names.size() == 1 else "s", encounter.geometry.cols, encounter.geometry.rows,
			", ".join(names)], &"warning")


## The viewport area not covered by the HUD's top bar / side dock.
func _free_view_rect() -> Rect2:
	var vp := get_viewport_rect().size
	var free := Rect2(Vector2.ZERO, vp)
	for r in hud.get_blocking_rects():
		if r.size.x >= vp.x * 0.6: # horizontal bar
			if r.get_center().y < vp.y * 0.5:
				free = free.intersection(Rect2(0, r.end.y, vp.x, vp.y - r.end.y))
			else:
				free = free.intersection(Rect2(0, 0, vp.x, r.position.y))
		elif r.get_center().x > vp.x * 0.5: # right panel
			free = free.intersection(Rect2(0, 0, r.position.x, vp.y))
		else:
			free = free.intersection(Rect2(r.end.x, 0, vp.x - r.end.x, vp.y))
	_last_free_rect = free
	return free


## Showing / hiding the dock (or the Story panel) moves the free area: the view follows it instead of jumping.
func _on_dock_collapsed(_collapsed: bool) -> void:
	var before := _last_free_rect
	_last_free_rect = _free_view_rect()
	if before.has_area() and map_decided:
		camera.follow_free_rect(before, _last_free_rect)


## The Story panel opening or closing: a map that was wholly in view is fitted to the new free area; otherwise the view
## follows the free area, and the party's and the active creature's tokens that were in view do not end up under the panel.
func _on_story_toggled() -> void:
	var before := _last_free_rect
	var after := _free_view_rect()
	if not before.has_area() or not map_decided:
		return
	var geo := encounter.geometry
	if before.grow(2.0).encloses(camera.to_screen_rect(geo.map_rect())):
		_fit_view()
		return
	var seen: Array[Rect2] = []
	var active := encounter.initiative.get_active()
	for c in encounter.creatures:
		var r := geo.cell_rect(c.position, c.get_footprint())
		if (c.is_player or c == active) and before.intersects(camera.to_screen_rect(r)):
			seen.append(r)
	camera.follow_free_rect(before, after)
	if not hud.story_ui.panel.visible or seen.is_empty():
		return
	var key := camera.to_screen_rect(seen[0])
	for r in seen:
		key = key.merge(camera.to_screen_rect(r))
	var area := after.grow(-8.0)
	var dx := 0.0
	if key.size.x > area.size.x:
		dx = area.get_center().x - key.get_center().x
	elif key.position.x < area.position.x:
		dx = area.position.x - key.position.x
	elif key.end.x > area.end.x:
		dx = area.end.x - key.end.x
	camera.pan_screen(Vector2(dx, 0.0))


func _on_zoom_changed(zoom_level: float) -> void:
	var s := 1.0 / zoom_level
	for t: TokenItem in tokens.values():
		t.set_view_scale(s)
	for item: AreaEffectItem in effect_items.values():
		item.set_view_scale(s)
	range_overlay.set_view_scale(s)
	wall_layer.set_view_scale(s)
	ruler_overlay.set_view_scale(s)
	placement_overlay.set_view_scale(s)
	calibration_overlay.set_view_scale(s)


func _add_token(c: CreatureState) -> void:
	if tokens.has(c.id):
		return
	var t := TokenItem.new(c)
	t.name = "Token_" + c.id.left(8)
	t.setup(c, encounter.geometry)
	t.set_view_scale(1.0 / camera.zoom.x)
	t.set_name_visible(names_visible)
	tokens_node.add_child(t)
	fog.attach_light(t)
	tokens[c.id] = t
	_redraw_effect_pills()


func _on_creature_added(c: CreatureState) -> void:
	_add_token(c)
	_refresh_turn()


func _on_creature_removed(c: CreatureState) -> void:
	var t: TokenItem = tokens.get(c.id)
	tokens.erase(c.id)
	if t != null:
		if tools.drag_token == t:
			tools.cancel()
		t.queue_free()
	if selected_id == c.id:
		select_creature("")
	_redraw_effect_pills()


func _on_creature_changed(c: CreatureState, what: StringName) -> void:
	var t: TokenItem = tokens.get(c.id)
	if t == null:
		return
	t.refresh(what)
	if what in [&"hp", &"conditions", &"stats"]:
		fog.update_light(t)
	elif what == &"position":
		_redraw_effect_pills()


## World rectangles of the creature bases plus the name pill above them (effect labels avoid them).
func _creature_blockers() -> Array[Rect2]:
	var out: Array[Rect2] = []
	var s := 1.0 / camera.zoom.x
	for c in encounter.creatures:
		var r := encounter.geometry.cell_rect(c.position, c.get_footprint())
		out.append(r.grow_individual(4.0 * s, 34.0 * s, 4.0 * s, 4.0 * s))
	return out


func _redraw_effect_pills() -> void:
	for item: AreaEffectItem in effect_items.values():
		item.queue_redraw()


func select_creature(id: String) -> void:
	if selected_id != "" and tokens.has(selected_id):
		(tokens[selected_id] as TokenItem).set_selected(false)
	selected_id = id if tokens.has(id) else ""
	if selected_id != "":
		(tokens[selected_id] as TokenItem).set_selected(true)
		select_effect("")
	hud.set_selected_creature(selected_id)


func _center_on_creature(id: String) -> void:
	var t: TokenItem = tokens.get(id)
	if t != null:
		camera.center_on(t.cell_position())


## Centers on the creature only when it is outside the visible table (turn changes keep the view).
func _reveal_creature(id: String) -> void:
	var t: TokenItem = tokens.get(id)
	if t != null and not camera.is_in_view(t.cell_position(), _free_view_rect().grow(-t.base_size_px * camera.zoom.x * 0.5)):
		camera.center_on(t.cell_position())


func _refresh_turn() -> void:
	var active := encounter.initiative.get_active()
	for t: TokenItem in tokens.values():
		t.set_active_turn(active != null and t.creature == active)


## Topmost token under world point [param world], or null.
func token_at(world: Vector2) -> TokenItem:
	var kids := tokens_node.get_children()
	for i in range(kids.size() - 1, -1, -1):
		var t := kids[i] as TokenItem
		if t != null and not t.is_queued_for_deletion() and t.hit_test(world):
			return t
	return null


func _add_effect_item(e: MapEffect) -> void:
	if effect_items.has(e.id):
		return
	var item := AreaEffectItem.new(e)
	item.name = "Effect_" + e.id.left(8)
	item.setup(encounter.geometry)
	item.blockers = _creature_blockers
	item.set_view_scale(1.0 / camera.zoom.x)
	item.set_name_visible(names_visible)
	effects_node.add_child(item)
	effect_items[e.id] = item


func _on_effect_added(e: MapEffect) -> void:
	_add_effect_item(e)


func _on_effect_removed(e: MapEffect) -> void:
	var item: AreaEffectItem = effect_items.get(e.id)
	effect_items.erase(e.id)
	if item != null:
		if tools.drag_effect == item:
			tools.cancel()
		item.queue_free()
	if selected_effect_id == e.id:
		selected_effect_id = ""


func _on_effect_changed(e: MapEffect) -> void:
	var item: AreaEffectItem = effect_items.get(e.id)
	if item != null:
		item.refresh()


func select_effect(id: String) -> void:
	if selected_effect_id != "" and effect_items.has(selected_effect_id):
		(effect_items[selected_effect_id] as AreaEffectItem).set_selected(false)
	selected_effect_id = id if effect_items.has(id) else ""
	if selected_effect_id != "":
		(effect_items[selected_effect_id] as AreaEffectItem).set_selected(true)
		select_creature("") # one selection at a time


## Topmost effect under world point [param world] (hidden effects included: the DM sees them), or null.
func effect_at(world: Vector2) -> AreaEffectItem:
	var kids := effects_node.get_children()
	for i in range(kids.size() - 1, -1, -1):
		var item := kids[i] as AreaEffectItem
		if item != null and not item.is_queued_for_deletion() and item.hit_test(world):
			return item
	return null


## Drop of [param item] with its center at [param center_cells]: circles, cones, lines and even
## cubes snap to grid intersections, odd cubes to cell centers.
func drop_effect(item: AreaEffectItem, center_cells: Vector2) -> void:
	var e := item.effect
	var center := MapEffect.snapped_center(e.shape, e.radius, center_cells)
	if encounter.update_effect(e.id, {"position": center - Vector2(0.5, 0.5)}).is_empty():
		item.refresh() # same place: snap back


## Places a catalog effect at [param cell] (cones / lines aim from there); NO_CELL starts a
## placement preview at the mouse. Returns the effect, or null for an unknown name.
func place_effect(effect_name: String, cell: Vector2i = NO_CELL) -> MapEffect:
	return tools.begin_place(effect_name, cell)


func _on_walls_changed() -> void:
	wall_layer.queue_redraw()
	fog.build_occluders(encounter.get_walls(), encounter.geometry)


func _on_geometry_changed(_geo: GridGeometry) -> void:
	_relayout()
	if map_decided:
		_fit_view()


func _on_external_merged(_summary: Dictionary) -> void:
	hud.show_toast("config.json was changed by another program — its changes were merged into this table.")


## Tool buttons toggle; the map menu's "Measure from here" starts the ruler at its cell.
func _on_tool_requested(requested: StringName) -> void:
	var menu_cell := _menu_cell if Time.get_ticks_msec() - _menu_cell_ms <= MENU_CELL_MS else NO_CELL
	_menu_cell = NO_CELL
	if requested == &"ruler" and menu_cell != NO_CELL:
		tools.start_ruler_at(menu_cell)
		return
	set_tool(&"select" if requested == tools.tool else requested)


## Right-click on empty map: the HUD's map menu for [param cell].
func open_map_menu(cell: Vector2i, screen_pos: Vector2) -> void:
	_menu_cell = cell
	_menu_cell_ms = Time.get_ticks_msec()
	hud.open_map_menu(cell, screen_pos)


func set_tool(t: StringName) -> void:
	tools.set_tool(t)


func _on_place_effect_requested(effect_name: String, cell: Vector2i) -> void:
	place_effect(effect_name, cell)


func _on_toggle_requested(what: StringName) -> void:
	match what:
		&"grid":
			grid_overlay.set_grid_visible(not grid_overlay.show_grid)
			hud.set_toggle_state(&"grid", grid_overlay.show_grid)
		&"fog":
			_set_fog(not fog.enabled)
		&"lighting":
			_set_lighting(Vision.next_lighting(fog.lighting))
		&"names":
			_set_names_visible(not names_visible)
		&"walls":
			_set_walls_visible(not wall_layer.walls_visible)
		&"fullscreen":
			fullscreen = DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_FULLSCREEN
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen
				else DisplayServer.WINDOW_MODE_WINDOWED)
			hud.set_toggle_state(&"fullscreen", fullscreen)
		&"living":
			map_layer.set_living_enabled(not map_layer.is_living_enabled())
			_persist_living()


func _on_living_settings_changed(settings: Dictionary) -> void:
	map_layer.set_living_settings(settings)
	_persist_living()


## The Animate dialog's "Save for this map" (already written): its overrides replace the earlier ones.
func _on_living_overrides_saved(overrides: Dictionary) -> void:
	map_layer.reset_living_settings()
	map_layer.set_living_settings(overrides)
	hud.set_toggle_state(&"living", map_layer.is_living_enabled())
	_refresh_living_popover()


## Living-map overrides live in the adventure config, per map.
func _persist_living() -> void:
	var err := Session.set_map_setting("living", map_layer.get_living_overrides())
	if err != OK and not _living_error_shown:
		_living_error_shown = true
		hud.show_toast("The living-map settings could not be stored in the adventure config: %s" % Session.last_error, &"warning")
	hud.set_toggle_state(&"living", map_layer.is_living_enabled())


func _set_fog(on: bool) -> void:
	fog.set_enabled(on)
	for t: TokenItem in tokens.values():
		fog.update_light(t)
	map_layer.set_light_energy_scale(2.5 if on else 1.0) # fire lights show through the darkness
	hud.set_toggle_state(&"fog", on)


## The map's lighting (kept in its settings); dim or dark turns the fog on, since that is where it shows.
func _set_lighting(value: String) -> void:
	fog.set_lighting(value)
	if Session.set_map_setting(Vision.LIGHTING_SETTING, fog.lighting) != OK:
		hud.show_toast("The lighting could not be saved: " + Session.last_error, &"warning")
	hud.set_lighting(fog.lighting)
	if fog.lighting != "bright" and not fog.enabled:
		_set_fog(true)
	else:
		for t: TokenItem in tokens.values():
			fog.update_light(t)
	hud.show_toast("Lighting: %s" % Vision.LIGHTING_LABELS[fog.lighting], &"info")


## A linked character's darkvision (species or lineage), else the creature's own.
func _darkvision_of(c: CreatureState) -> int:
	var own := Vision.creature_darkvision(c)
	var cid := Session.characters.character_of(c.id) if Session.characters != null else ""
	if cid == "":
		# A party sprite without a character: its file name's race ("Elf_Cleric2.png").
		var file := c.token_path.get_file()
		if not c.is_player or file.get_basename() == "":
			return own
		var race := str(PartyCatalog.parse(file).get("race", "")).to_lower().replace(" ", "-")
		var db := RulesDB.load_ruleset(Session.spells.table_ruleset())
		return maxi(own, Vision.record_darkvision({"species": {"id": race}}, db)) if race != "" else own
	var rec := Session.characters.record(cid)
	return maxi(own, Vision.record_darkvision(rec, CharacterModel.new(rec).db))


## Remembered for both tables; the walls tool shows them regardless.
func _set_walls_visible(on: bool, persist: bool = true) -> void:
	if persist:
		Session.set_setting("walls_visible", on)
	wall_layer.set_walls_visible(on)
	hud.set_toggle_state(&"walls", on)
	if persist and not on and not encounter.walls.is_empty():
		hud.show_toast("Walls hidden — they still block movement. Shift+W or ⋯ ▸ Show walls brings them back.")


func _set_names_visible(on: bool) -> void:
	names_visible = on
	Session.set_setting("names_visible", on)
	for t: TokenItem in tokens.values():
		t.set_name_visible(on)
	for item: AreaEffectItem in effect_items.values():
		item.set_name_visible(on)
	hud.set_toggle_state(&"names", on)


func _on_switch_view_requested(view: StringName) -> void:
	if view == &"3d":
		Session.goto_tabletop_3d()


## Exit: saves and leaves. When the save fails the encounter stays open and a blocking dialog
## offers Retry / Save a copy… / Discard (an emergency copy was already written).
func _exit_to_launcher() -> void:
	var err := Session.goto_launcher()
	if err != OK:
		_show_save_failure(Session.last_error, _exit_to_launcher, func() -> void:
			Session.end_encounter(true)
			Session.goto_launcher())


func _on_quit_blocked(error: String) -> void:
	_show_save_failure(error, Session.request_quit, Session.discard_and_quit)


func _show_save_failure(error: String, on_retry: Callable, on_discard: Callable) -> void:
	SaveFailureDialog.show_in(self, error, Session.last_recovery_path, on_retry, on_discard, Session.save_copy)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		_menu_cell = NO_CELL
	if tools != null and tools.handle(event):
		get_viewport().set_input_as_handled()


## A running drag / stroke keeps its motion and release even over the HUD. Esc in a text field
## leaves the field (a LineEdit would otherwise keep the focus and swallow every hotkey).
func _input(event: InputEvent) -> void:
	if tools == null:
		return
	if tools.gesture != &"" and tools.handle_gesture(event):
		get_viewport().set_input_as_handled()
		return
	var k := event as InputEventKey
	if k != null and k.pressed and not k.echo and k.keycode == KEY_ESCAPE and hud.is_text_input_focused():
		get_viewport().gui_release_focus()
		get_viewport().set_input_as_handled()


## Hotkeys (no auto-repeat; ignored while typing): G grid, W walls (Shift+W show / hide), R ruler, A attack, V fog, N names,
## L living map, F fullscreen, Space / Shift+Space next / previous turn, Delete remove selected,
## Home/0 fit, +/- zoom, arrows pan, Esc = leave the text field -> cancel the tool / close a panel ->
## clear the selection -> exit.
func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or k.echo or tools == null:
		return
	var arrow := _arrow_dir(k.keycode)
	if arrow != Vector2.ZERO:
		if k.pressed and hud.is_text_input_focused():
			return
		camera.set_pan_key(arrow, k.pressed)
		get_viewport().set_input_as_handled()
		return
	if not k.pressed:
		return
	_menu_cell = NO_CELL
	if k.keycode == KEY_ESCAPE:
		if hud.is_text_input_focused():
			get_viewport().gui_release_focus()
		elif tools.cancel() or hud.close_panels():
			pass
		elif selected_id != "" or selected_effect_id != "":
			select_creature("")
			select_effect("")
		else:
			_exit_to_launcher()
		if is_inside_tree(): # leaving the scene removes this node from the tree at once
			get_viewport().set_input_as_handled()
		return
	if hud.is_text_input_focused() or k.ctrl_pressed or k.alt_pressed or k.meta_pressed:
		return
	match k.keycode:
		KEY_G: _on_toggle_requested(&"grid")
		KEY_W:
			if k.shift_pressed:
				_on_toggle_requested(&"walls")
			else:
				_on_tool_requested(&"walls")
		KEY_R: _on_tool_requested(&"ruler")
		KEY_A: _attack_hotkey()
		KEY_ENTER, KEY_KP_ENTER:
			if tools.tool != &"target":
				return
			hud.targeting_to_list()
			set_tool(&"select")
		KEY_V: _on_toggle_requested(&"lighting" if k.shift_pressed else &"fog")
		KEY_N: _on_toggle_requested(&"names")
		KEY_L: _on_toggle_requested(&"living")
		KEY_F: _on_toggle_requested(&"fullscreen")
		KEY_SPACE: _advance_turn(-1 if k.shift_pressed else 1)
		KEY_DELETE: _delete_selected()
		KEY_HOME, KEY_0, KEY_KP_0: _fit_view()
		KEY_EQUAL, KEY_PLUS, KEY_KP_ADD: camera.zoom_by(TabletopHUD.ZOOM_STEP)
		KEY_MINUS, KEY_KP_SUBTRACT: camera.zoom_by(1.0 / TabletopHUD.ZOOM_STEP)
		_: return
	get_viewport().set_input_as_handled()


static func _arrow_dir(keycode: Key) -> Vector2:
	match keycode:
		KEY_UP: return Vector2.UP
		KEY_DOWN: return Vector2.DOWN
		KEY_LEFT: return Vector2.LEFT
		KEY_RIGHT: return Vector2.RIGHT
	return Vector2.ZERO


## A: the acting (else the selected) creature picks its target on the map.
func _attack_hotkey() -> void:
	var who := hud.acting_creature()
	if who == null:
		hud.show_toast("Select a creature (or start combat) to attack with A.", &"warning")
	else:
		hud.begin_targeting(who.id)


func _advance_turn(direction: int) -> void:
	if not encounter.initiative.in_combat:
		hud.show_toast("Not in combat — start it in the Initiative tab.", &"warning")
		return
	var c := encounter.next_turn() if direction > 0 else encounter.prev_turn()
	if c != null:
		_reveal_creature(c.id)


## Delete: removes the selected token or effect after the HUD's confirmation.
func _delete_selected() -> void:
	if selected_id != "":
		hud.confirm_remove_creature(selected_id)
	elif selected_effect_id != "":
		hud.confirm_remove_effect(selected_effect_id)


func screen_to_world(screen_pos: Vector2) -> Vector2:
	return get_canvas_transform().affine_inverse() * screen_pos


func world_to_screen(world_pos: Vector2) -> Vector2:
	return get_canvas_transform() * world_pos


func geometry() -> GridGeometry:
	return encounter.geometry


func diagonal_rule() -> TabletopPathfinder.DiagonalRule:
	return Session.get_diagonal_rule()


func make_pathfinder(creature_id: String) -> TabletopPathfinder:
	return Session.make_pathfinder(creature_id)


func release_gui_focus() -> void:
	get_viewport().gui_release_focus() # hotkeys work again after typing in the dock


## Picks the creature's token up (movement range shown); drop with drop_token().
func begin_token_drag(creature_id: String) -> bool:
	var t: TokenItem = tokens.get(creature_id)
	if t == null:
		return false
	tools.begin_token_drag(t)
	return true


## Drops the dragged token on footprint anchor [param anchor] (Shift semantics = [param free_move]).
func drop_token(anchor: Vector2i, free_move: bool = false) -> void:
	tools.drop_token_at(anchor, free_move)
