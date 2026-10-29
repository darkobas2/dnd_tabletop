class_name Tabletop3DController
extends Node3D

## 3D tabletop scene: Session.encounter and the shared TabletopHUD, rendered as a board with
## standees; view nodes keyed by id, all changes through the EncounterState API. 1 unit = 1 cell.

const NO_CELL := Vector2i(-1, -1)
## Adventure maps[file] key: the kit's walls and props on (true) or off (false); unset = on with layout features.
const KIT_SETTING := "kit_3d"
## Per map (maps[file]): the depth relief on / off (on by default where a depth estimate exists).
const RELIEF_SETTING := "relief_3d"
## "Measure from here" starts at the map menu's cell only this soon after it opened (and before
## any other click or key).
const MENU_CELL_MS := 5000
## Footprint centers closer than this (cells) crowd each other's name plates.
const CROWD_CELLS := 1.6

var encounter: EncounterState = null
var map_path := ""
var hud: TabletopHUD
var world_env: WorldEnvironment
var fire_lights: FireLights3D
var rig: CameraRig3D
var board: Board3D
var walls: Walls3D
var cover: Cover3D
var trees: Trees3D
var grass: Grass3D
var kit: KitDressing3D
## The map's layout features (its campaign template's), for the kit's props.
var kit_features: Array[Dictionary] = []
## A generated level's floors (LevelMap), built for real in 3D; {} on a painted map.
var kit_floors: Dictionary = {}
## A generated level whose picture is a Blender render: its floors and props are in the painting, the kit adds only
## the torches' light and the walls stand as blocks capped with the painting.
var kit_rendered := false
## The template's setting for this map (CampaignTemplate.SETTINGS): the kit's look.
var kit_setting := "dungeon"
## Cells of the painting that are one flat fill (KitLayout.flat_cells), read once per map for the solid rock.
var kit_flat: Dictionary = {}
## The flat-fill regions the kit raises as rock (KitLayout.void_cells).
var kit_void: Dictionary = {}
var overlay: MovementOverlay3D
var placer: EffectPlacer3D
var pointer: PointerTools3D
var standees_node: Node3D
var effects_node: Node3D
## creature id -> StandeeMiniature
var standees: Dictionary = {}
## The map's lighting: the room dimmed, the party's carried and darkvision lights.
var vision := Vision3D.new()
## effect id -> AreaEffect3D
var effect_items: Dictionary = {}
var selected_id := ""
var selected_effect_id := ""
## &"select", &"walls", &"cover", &"ruler", &"place_effect" or &"target" (⚔ Attack… picking on the map).
var tool: StringName = &"select"
var names_visible := true
## Names of crowded standees only when selected / hovered / active (setting names_3d_smart).
var smart_names := true
var hovered_id := ""
var fullscreen := false
var drop_indicator: MeshInstance3D
var hover_cell: MeshInstance3D

var _orient_dirty := true
## The close camera (C): low and near, gliding to whoever's turn it is.
var close_cam := false
var _close_on := ""
var _video_notice_shown := false
var _menu_cell := NO_CELL
var _menu_cell_ms := 0
## [Signal, Callable] pairs connected to the encounter (it outlives the scene).
var _links: Array = []


func _ready() -> void:
	encounter = Session.encounter
	if encounter == null and Session.resume_last_encounter() != ERR_DOES_NOT_EXIST:
		encounter = Session.encounter
	if encounter == null:
		push_warning("Tabletop3DController: no encounter and no last map; back to the launcher")
		Session.goto_launcher.call_deferred()
		return
	map_path = encounter.map_path
	var level := LevelMap.layout_of(Session.get_map_settings())
	kit_features = level["features"] if not level.is_empty() else CampaignTemplate.map_features(map_path)
	kit_rendered = bool(level.get("rendered", false))
	kit_floors = {} if kit_rendered else level.get("floors", {})
	if level.is_empty():
		kit_setting = CampaignTemplate.map_setting(map_path)
		kit_setting = "dungeon" if kit_setting == "" else kit_setting
	else:
		kit_setting = level["setting"]
	StandeeMiniature.route = func(id: String, a: Vector2i, b: Vector2i) -> Array:
		var pf := encounter.make_pathfinder(id)
		pf.no_stop = {}
		pf.compute(a, 1 << 20)
		return pf.path_to(b)
	names_visible = bool(Session.get_setting("names_visible"))
	smart_names = bool(Session.get_setting("names_3d_smart"))
	pointer = PointerTools3D.new(self)
	vision.darkvision_of = func(c: CreatureState) -> int:
		return Vision.darkvision_for(c, Session.characters, Session.spells.table_ruleset())
	vision.lighting = Vision.lighting_of(Session.get_map_settings(), Session.map_path)
	vision.sight_ft = int(Session.get_setting("vision_radius_ft"))
	_build_scene()
	_build_hud()
	hud.set_lighting(vision.lighting)
	_bind_encounter()
	for c in encounter.creatures:
		_add_standee(c)
	for e in encounter.effects:
		_add_effect_item(e)
	_refresh_turn()
	_refresh_walls()
	apply_mood()
	hud.set_toggle_state(&"grid", board.grid_visible)
	hud.set_toggle_state(&"fog", false)
	hud.set_toggle_state(&"names", names_visible)
	hud.set_toggle_state(&"smart_names", smart_names)
	_set_walls_visible(bool(Session.get_setting("walls_visible", true)), false)
	hud.set_active_tool(tool)
	board.setup(map_path)
	if encounter.load_error != "":
		hud.show_toast("config.json could not be read — this table is READ-ONLY, nothing will be saved. " +
			encounter.load_error, &"error")
	if Session.adventure_load_error != "":
		hud.show_toast("The adventure config (map_library/config.json) cannot be read — grid calibration fell back to the file name and per-map settings cannot be stored. " +
			Session.adventure_load_error, &"warning")
	Session.quit_blocked.connect(_on_quit_blocked)
	_fit_view.call_deferred()


func _exit_tree() -> void:
	StandeeMiniature.route = Callable()
	StandeeMiniature.ground = Callable()
	for pair: Array in _links:
		var sig: Signal = pair[0]
		if sig.is_connected(pair[1]):
			sig.disconnect(pair[1])
	_links.clear()
	if Session.quit_blocked.is_connected(_on_quit_blocked):
		Session.quit_blocked.disconnect(_on_quit_blocked)


func _build_scene() -> void:
	var rich := TableLook3D.rich_enabled()
	world_env = WorldEnvironment.new()
	world_env.environment = TableLook3D.make_environment(rich)
	add_child(world_env)
	TableLook3D.apply_scaling(get_viewport(), rich)
	for light in TableLook3D.make_lights(rich):
		add_child(light)
	rig = CameraRig3D.new()
	rig.view_changed.connect(func() -> void: _orient_dirty = true)
	add_child(rig)
	board = Board3D.new()
	board.board_ready.connect(_on_board_ready)
	board.layout_changed.connect(_on_board_layout)
	board.living_analyzed.connect(_refresh_living_popover)
	board.living_analyzed.connect(_place_fire_lights)
	board.texture_changed.connect(func(tex: Texture2D) -> void: walls.set_map_texture(tex))
	board.map_failed.connect(func(err: String) -> void: hud.show_toast(err, &"error"))
	board.video_status_changed.connect(_on_video_status)
	board.transcode_progress.connect(_on_transcode_progress)
	add_child(board)
	walls = Walls3D.new()
	add_child(walls)
	cover = Cover3D.new()
	add_child(cover)
	kit = KitDressing3D.new()
	add_child(kit)
	fire_lights = FireLights3D.new()
	fire_lights.name = "FireLights"
	add_child(fire_lights)
	trees = Trees3D.new()
	trees.track(rig, standees)
	trees.planted.connect(_on_trees_planted)
	add_child(trees)
	grass = Grass3D.new()
	grass.planted.connect(_on_grass_planted)
	add_child(grass)
	overlay = MovementOverlay3D.new()
	overlay.diagonal_rule = Session.get_diagonal_rule()
	add_child(overlay)
	effects_node = Node3D.new()
	effects_node.name = "Effects"
	add_child(effects_node)
	add_child(ProposalGhosts3D.new())
	standees_node = Node3D.new()
	standees_node.name = "Standees"
	add_child(standees_node)
	placer = EffectPlacer3D.new()
	placer.placed.connect(_on_effect_placed)
	placer.cancelled.connect(func() -> void: set_tool(&"select"))
	placer.changed.connect(_highlight_affected)
	add_child(placer)
	drop_indicator = _flat_quad("DropIndicator", Color(1.0, 0.85, 0.2, 0.45), 0.036)
	hover_cell = _flat_quad("HoverCell", Color(1.0, 1.0, 1.0, 0.25), 0.034)


## The torchlit look on or off (environment, lights, the board's relief, the kit's torches and stone).
func apply_mood() -> void:
	var on := TableLook3D.mood_enabled()
	TableLook3D.apply_mood(world_env.environment, get_node_or_null(^"Sun") as DirectionalLight3D,
		get_node_or_null(^"Fill") as DirectionalLight3D, on, TableLook3D.rich_enabled())
	board.set_relief(on)
	kit.set_mood(on, walls.wall_tint())
	kit.set_torch_shadows(on and TableLook3D.rich_enabled())
	hud.set_toggle_state(&"mood", on)
	vision.shadows = TableLook3D.rich_enabled()
	vision.apply_room(world_env.environment, [get_node_or_null(^"Sun"), get_node_or_null(^"Fill")])
	vision.apply_minis(self)
	_aim_mini_fill()
	for st: StandeeMiniature in standees.values():
		vision.update(st)


## The minis' fill light shines the way the camera looks, onto the faces the table sees.
func _aim_mini_fill() -> void:
	var fill := get_node_or_null(NodePath(Vision3D.MINI_FILL_NAME)) as DirectionalLight3D
	if fill != null and rig != null and rig.camera.is_inside_tree():
		fill.global_basis = rig.camera.global_basis


func _flat_quad(node_name: String, color: Color, y: float) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.name = node_name
	var quad := PlaneMesh.new()
	quad.size = Vector2(0.96, 0.96)
	m.mesh = quad
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.render_priority = 9
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.position.y = y
	m.visible = false
	add_child(m)
	return m


func _build_hud() -> void:
	hud = TabletopHUD.new()
	add_child(hud)
	hud.set_view_mode(&"3d")
	hud.tool_requested.connect(_on_tool_requested)
	hud.place_effect_requested.connect(_on_place_effect_requested)
	hud.place_map_effect_requested.connect(_on_place_map_effect_requested)
	hud.fit_requested.connect(_fit_view)
	hud.zoom_requested.connect(func(factor: float) -> void: rig.zoom_by(factor))
	hud.toggle_requested.connect(_on_toggle_requested)
	hud.center_on_creature_requested.connect(_center_on_creature)
	hud.select_creature_requested.connect(select_creature)
	hud.exit_requested.connect(_exit_to_launcher)
	hud.switch_view_requested.connect(_on_switch_view_requested)
	hud.living_settings_changed.connect(_on_living_settings_changed)
	hud.living_overrides_saved.connect(_on_living_overrides_saved)
	hud.wall_suggestion_changed.connect(func(cells: Array) -> void: walls.show_suggestion(cells))
	hud.targeting_started.connect(func(_id: String) -> void: set_tool(&"target"))
	hud.targeting.picked.connect(func(_a: String, _t: String) -> void: set_tool(&"select"))
	hud.targeting.screen_of = func(id: String) -> Variant:
		var st: StandeeMiniature = standees.get(id)
		if st == null or rig.camera.is_position_behind(st.global_position):
			return null
		return rig.camera.unproject_position(st.global_position)


func _bind_encounter() -> void:
	_link(encounter.creature_added, _on_creature_added)
	_link(encounter.creature_removed, _on_creature_removed)
	_link(encounter.creature_changed, _on_creature_changed)
	_link(encounter.effect_added, _on_effect_added)
	_link(encounter.effect_removed, _on_effect_removed)
	_link(encounter.effect_changed, _on_effect_changed)
	_link(encounter.walls_changed, _refresh_walls)
	_link(encounter.hidden_changed, _refresh_cover)
	_refresh_cover()
	_link(encounter.combat_changed, _refresh_turn)
	_link(encounter.log_added, _on_log_added)


## An attack: the attacker turns to its target and lunges (an arrow or a spell bolt flies), the target is rocked when it
## lands.
func _on_log_added(entry: Dictionary) -> void:
	if str(entry.get("type", "")) != "attack" or typeof(entry.get("data")) != TYPE_DICTIONARY:
		return
	var data: Dictionary = entry["data"]
	var a: StandeeMiniature = standees.get(str(data.get("id", "")))
	var b: StandeeMiniature = standees.get(str(data.get("target", "")))
	if a == null or b == null or a == b:
		return
	var d := b.cell_center() - a.cell_center()
	encounter.set_facing(a.creature.id, CreatureState.facing_toward(Vector2(d.x, d.z)))
	a.play_attack(b.cell_center())
	var flight := 0.0
	var kind := str(data.get("missile", ""))
	if kind != "" and TokenDisplay.animated():
		flight = Missile3D.launch(self, kind, a.global_position + Vector3(0, a.top_height() * 0.6, 0),
			b.global_position + Vector3(0, b.top_height() * 0.5, 0))
	get_tree().create_timer(0.18 + flight).timeout.connect(func() -> void:
		if is_instance_valid(b) and is_instance_valid(a):
			b.play_struck(a.cell_center()))


func _link(sig: Signal, cb: Callable) -> void:
	sig.connect(cb)
	_links.append([sig, cb])


## The map (or its fallback) is on the board: everything is laid out on the final grid.
func _on_board_ready(_size: Vector2) -> void:
	_apply_relief()
	for st: StandeeMiniature in standees.values():
		if not st.is_dragging:
			st.place_on(st.creature.position)
	for item: AreaEffect3D in effect_items.values():
		item.refresh()
	_refresh_walls()
	walls.set_map_texture(board.get_map_texture())
	_read_flat_cells()
	hud.set_toggle_state(&"living", board.is_living_enabled())
	_refresh_living_popover()
	_fit_view()
	_warn_out_of_bounds()
	_plant_trees()
	_plant_grass()


## The grid was calibrated after the map arrived: cells keep their meaning, the board around them moved.
func _on_board_layout(_size: Vector2) -> void:
	_place_fire_lights()
	_refresh_walls()
	_fit_view()
	_warn_out_of_bounds()
	_plant_trees()
	_plant_grass()


## Lights over the map's fires (the living-map analysis; the popover's "Fire lights" turns them off).
func _place_fire_lights() -> void:
	if not board.map_loaded or board.map_layer == null:
		return
	var on := bool(board.map_layer.get_living_settings().get("lights", true))
	fire_lights.build(board.map_layer.get_living_hotspots() if on else [], encounter.geometry)


## The HUD's living-map popover shows this map's effective settings.
func _refresh_living_popover() -> void:
	if board.map_loaded and board.map_layer.is_ready():
		hud.set_living_settings(board.map_layer.get_living_settings())
	_sync_tree_wind()


func _plant_trees() -> void:
	trees.plant(MapCalibration.analysis_image(map_path), encounter.geometry, encounter.walls, CanopyFinder.seed_for(map_path))


## The painting raised by its depth estimate (Board3D.depth_path); the walls, kit, trees and grass, which stand
## on a flat board, give way to it.
func _apply_relief() -> void:
	var path := Board3D.depth_path(map_path)
	var saved: Variant = Session.get_map_settings().get(RELIEF_SETTING)
	var on := path != "" and (bool(saved) if typeof(saved) == TYPE_BOOL else true)
	var img := Image.load_from_file(path) if on else null
	board.set_depth(img if img != null and not img.is_empty() else null)
	hud.set_toggle_state(&"relief", board.has_relief())
	_relief_visibility()
	for st: StandeeMiniature in standees.values():
		if not st.is_dragging:
			st.place_on(st.creature.position)


func _relief_visibility() -> void:
	var flat := not board.has_relief()
	walls.visible = flat
	kit.visible = flat
	trees.visible = flat and trees.enabled
	grass.visible = flat and grass.enabled


## Off walls and the template's water, pits and props.
func _plant_grass() -> void:
	var skip := _kit_keep()
	skip.merge(encounter.walls)
	grass.plant(MapCalibration.analysis_image(map_path), encounter.geometry, skip, CanopyFinder.seed_for(map_path))


## On for an outdoor (or non-template) map with real grass on it, unless the DM chose for this map.
func _on_grass_planted(count: int) -> void:
	var saved: Variant = Session.get_map_settings().get(Grass3D.SETTING)
	var setting := CampaignTemplate.map_setting(map_path)
	var cells := maxi(encounter.dims.x * encounter.dims.y, 1)
	var grassy := count > cells * Grass3D.SAMPLES * Grass3D.SAMPLES * Grass3D.KEEP * 0.08
	grass.set_enabled(bool(saved) if typeof(saved) == TYPE_BOOL else grassy and setting in ["", "outdoor"])
	hud.set_toggle_state(&"grass", grass.enabled)
	_relief_visibility()


## On where canopies were found, unless the DM chose for this map.
func _on_trees_planted(count: int) -> void:
	var choice := trees.choice if trees.choice >= 0 else Trees3D.saved_choice(Session.get_map_settings())
	trees.set_enabled(count > 0 if choice < 0 else choice == 1)
	hud.set_toggle_state(&"trees", trees.enabled)
	_relief_visibility()


## Remembered per map (adventure maps[file].scan_data.v2_3d, which V1 keeps).
func _set_trees_enabled(on: bool) -> void:
	trees.choice = 1 if on else 0
	trees.set_enabled(on)
	hud.set_toggle_state(&"trees", on)
	if Session.set_map_setting("scan_data", Trees3D.scan_with_choice(Session.get_map_settings(), on)) != OK:
		hud.show_toast("The 3D trees setting could not be saved: " + Session.last_error, &"warning")
	elif on and trees.tree_count() == 0 and not trees.is_planting():
		hud.show_toast("No tree canopies were found on this map.")


## The living map's wind while it animates, else a light breeze.
func _sync_tree_wind() -> void:
	if board.is_living_enabled() and board.map_loaded and board.map_layer.is_ready():
		var s := board.map_layer.get_living_settings()
		trees.set_wind(float(s.get("wind", 1.0)) * float(s.get("intensity", 1.0)), float(s.get("wind_dir", Trees3D.CALM_WIND_DIR)))
	else:
		trees.set_wind(Trees3D.CALM_WIND, Trees3D.CALM_WIND_DIR)
	grass.set_wind(trees.wind, trees.wind_dir_deg)


func _on_video_status(status: StringName, detail: String) -> void:
	if status == MapLayer.STATUS_UNAVAILABLE and detail != "":
		hud.show_toast(detail, &"warning")


## One notice per video map: the poster is on the board while ffmpeg prepares the video.
func _on_transcode_progress(_frac: float) -> void:
	if not _video_notice_shown:
		_video_notice_shown = true
		hud.show_toast("Preparing the video map — its poster stands in until the video plays.")


func _process(delta: float) -> void:
	if _orient_dirty:
		_orient_dirty = false
		for st: StandeeMiniature in standees.values():
			st.face_camera(rig.yaw, rig.pitch)
		_aim_mini_fill()
	if hud == null or hud.is_text_input_focused() or not DisplayServer.window_is_focused():
		return
	var dir := Vector2.ZERO
	if Input.is_key_pressed(KEY_LEFT):
		dir.x -= 1.0
	if Input.is_key_pressed(KEY_RIGHT):
		dir.x += 1.0
	if Input.is_key_pressed(KEY_UP):
		dir.y += 1.0
	if Input.is_key_pressed(KEY_DOWN):
		dir.y -= 1.0
	if dir != Vector2.ZERO:
		rig.pan_screen(dir, delta)


## Frames the board in the area the HUD leaves free (Fit / Home).
func _fit_view() -> void:
	rig.frame_board(board.board_size, _free_view_rect(), get_viewport().get_visible_rect().size)


## The viewport area not covered by the HUD's top bar / side dock.
func _free_view_rect() -> Rect2:
	var vp := get_viewport().get_visible_rect().size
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
	return free


func _warn_out_of_bounds() -> void:
	var names := PackedStringArray()
	for c in encounter.out_of_bounds_creatures():
		names.append(c.name)
	if not names.is_empty():
		hud.show_toast("%d creature%s outside the %dx%d grid (%s) — drag them back onto the map." % [
			names.size(), "" if names.size() == 1 else "s", encounter.geometry.cols, encounter.geometry.rows,
			", ".join(names)], &"warning")


func _center_on_creature(id: String) -> void:
	var st: StandeeMiniature = standees.get(id)
	if st != null:
		rig.glide_to(st.cell_center())


## Ground cells under the free view area's center (board center when the ray misses).
func view_center_cells() -> Vector2:
	var g: Variant = rig.ground_at(_free_view_rect().get_center())
	if g == null:
		return board.board_size * 0.5
	return Vector2((g as Vector3).x, (g as Vector3).z)


func cell_in_bounds(cell: Vector2i) -> bool:
	return encounter.geometry.in_bounds(cell)


func _add_standee(c: CreatureState) -> void:
	if standees.has(c.id):
		return
	var st := StandeeMiniature.new()
	standees_node.add_child(st)
	st.setup(c)
	st.place_on(c.position)
	st.set_name_visible(names_visible)
	st.set_smart_names(smart_names)
	st.face_camera(rig.yaw, rig.pitch)
	standees[c.id] = st
	vision.update(st)
	_stagger_name_plates()


func _on_creature_added(c: CreatureState) -> void:
	_add_standee(c)
	_refresh_turn()


func _on_creature_removed(c: CreatureState) -> void:
	var st: StandeeMiniature = standees.get(c.id)
	standees.erase(c.id)
	if st != null:
		if st == pointer.dragged_standee:
			pointer.cancel()
		st.queue_free()
	if selected_id == c.id:
		select_creature("")
	_stagger_name_plates()


func _on_creature_changed(c: CreatureState, what: StringName) -> void:
	var st: StandeeMiniature = standees.get(c.id)
	if st != null:
		st.refresh(what)
		if what in [&"stats", &"hp", &"conditions"]:
			vision.update(st)
		if what == &"position":
			_stagger_name_plates()


## Standees within two cells of each other on one row alternate their name plate height; a standee with
## a neighbour closer than CROWD_CELLS is "crowded" (its name shows only when selected, hovered or active).
func _stagger_name_plates() -> void:
	var rows := {}
	var all: Array = standees.values()
	for st: StandeeMiniature in all:
		var y := st.creature.position.y
		if not rows.has(y):
			rows[y] = []
		rows[y].append(st)
	for row: Array in rows.values():
		row.sort_custom(func(a: StandeeMiniature, b: StandeeMiniature) -> bool: return a.creature.position.x < b.creature.position.x)
		var tier := 0
		var prev_end := -1000
		for st: StandeeMiniature in row:
			tier = (tier + 1) % 2 if st.creature.position.x - prev_end <= 2 else 0
			st.set_name_tier(tier)
			prev_end = st.creature.position.x + st.footprint - 1
	for i in all.size():
		var a: StandeeMiniature = all[i]
		var ca := a.cell_center()
		var crowded := false
		for j in all.size():
			if i == j:
				continue
			var b: StandeeMiniature = all[j]
			if ca.distance_to(b.cell_center()) <= CROWD_CELLS + (a.footprint + b.footprint - 2) * 0.5:
				crowded = true
				break
		a.set_crowded(crowded)


## The standee under the pointer shows its name even in a crowd.
func set_hovered_standee(st: StandeeMiniature) -> void:
	var id := st.creature.id if st != null else ""
	if id == hovered_id:
		return
	var prev: StandeeMiniature = standees.get(hovered_id)
	if prev != null:
		prev.set_hovered(false)
	hovered_id = id
	if st != null:
		st.set_hovered(true)


func select_creature(id: String) -> void:
	if selected_id != "" and standees.has(selected_id):
		(standees[selected_id] as StandeeMiniature).set_selected(false)
	selected_id = id if standees.has(id) else ""
	if selected_id != "":
		(standees[selected_id] as StandeeMiniature).set_selected(true)
		select_effect("")
	hud.set_selected_creature(selected_id)


func _refresh_turn() -> void:
	var active := encounter.initiative.get_active()
	for st: StandeeMiniature in standees.values():
		st.set_active_turn(active != null and st.creature == active)
	if close_cam and active != null and active.id != _close_on:
		_frame_close(active.id)


## Close camera on or off: on, it frames the acting (else the selected) creature; off, the whole board again.
func set_close_cam(on: bool) -> void:
	close_cam = on
	_close_on = ""
	hud.set_toggle_state(&"close_cam", on)
	if not on:
		_fit_view()
		return
	var active := encounter.initiative.get_active()
	var id := active.id if active != null else selected_id
	if id == "" and not standees.is_empty():
		id = standees.keys()[0]
	_frame_close(id)


func _frame_close(id: String) -> void:
	var st: StandeeMiniature = standees.get(id)
	if st == null:
		return
	# a closer zoom the DM chose in the close camera is kept
	var dist := minf(rig.dist, CameraRig3D.CLOSE_DIST) if _close_on != "" else CameraRig3D.CLOSE_DIST
	_close_on = id
	rig.glide_view(st.cell_center(), dist, CameraRig3D.CLOSE_PITCH)


## The standee under [param screen] (opaque art or base), nearest first.
func pick_standee(screen: Vector2) -> StandeeMiniature:
	var from := rig.camera.project_ray_origin(screen)
	var dir := rig.camera.project_ray_normal(screen)
	var best: StandeeMiniature = null
	var best_t := INF
	for st: StandeeMiniature in standees.values():
		var t := st.intersect_ray(from, dir)
		if t >= 0.0 and t < best_t:
			best_t = t
			best = st
	return best


func _add_effect_item(e: MapEffect) -> void:
	if effect_items.has(e.id):
		return
	var item := AreaEffect3D.new()
	effects_node.add_child(item)
	item.setup(e)
	effect_items[e.id] = item


func _on_effect_added(e: MapEffect) -> void:
	_add_effect_item(e)


func _on_effect_removed(e: MapEffect) -> void:
	var item: AreaEffect3D = effect_items.get(e.id)
	effect_items.erase(e.id)
	if item != null:
		if item == pointer.dragged_effect:
			pointer.cancel()
		item.queue_free()
	if selected_effect_id == e.id:
		selected_effect_id = ""


func _on_effect_changed(e: MapEffect) -> void:
	var item: AreaEffect3D = effect_items.get(e.id)
	if item != null and item != pointer.dragged_effect:
		item.refresh()


func select_effect(id: String) -> void:
	if selected_effect_id != "" and effect_items.has(selected_effect_id):
		(effect_items[selected_effect_id] as AreaEffect3D).set_selected(false)
	selected_effect_id = id if effect_items.has(id) else ""
	if selected_effect_id != "":
		(effect_items[selected_effect_id] as AreaEffect3D).set_selected(true)


## The topmost (last added) effect whose template covers [param ground].
func pick_effect(ground: Variant) -> AreaEffect3D:
	if ground == null:
		return null
	var p := Vector2((ground as Vector3).x, (ground as Vector3).z)
	var items := effect_items.values()
	for i in range(items.size() - 1, -1, -1):
		var item: AreaEffect3D = items[i]
		if item.visible and item.contains_point(p):
			return item
	return null


## Drop of a dragged effect: re-snapped like 2D (circles, cones, lines and even cubes on grid
## intersections, odd cubes on cell centers).
func move_effect_to(item: AreaEffect3D, center_cells: Vector2) -> void:
	var e := item.effect
	var center := MapEffect.snapped_center(e.shape, e.radius, center_cells)
	if encounter.update_effect(e.id, {"position": center - Vector2(0.5, 0.5)}).is_empty():
		item.refresh() # same place: snap back


## Places a catalog effect centered on [param cell] at once (NO_CELL = the view center).
func place_effect(effect_name: String, cell: Vector2i = NO_CELL) -> MapEffect:
	var data: Dictionary = AreaEffectsCatalog.CATALOG.get(effect_name, {})
	if data.is_empty():
		return null
	var shape := str(data.get("shape", "circle"))
	var radius := int(data.get("radius", 4))
	var center := Vector2(cell) + Vector2(0.5, 0.5) if cell != NO_CELL else view_center_cells()
	center = MapEffect.snapped_center(shape, radius, center)
	var e := MapEffect.create(effect_name, shape, center, radius, str(data.get("color", "#ff4500")),
		float(data.get("opacity", 0.35)), str(data.get("animation", "")))
	encounter.add_effect(e)
	return e


func _on_effect_placed(e: MapEffect) -> void:
	encounter.add_effect(e)
	set_tool(&"select")


## Standees inside the effect being placed glow.
func _highlight_affected() -> void:
	var affected := {}
	if placer.active and placer.effect != null:
		for c in encounter.creatures:
			for cell in c.footprint_cells():
				if placer.effect.contains_cell(cell):
					affected[c.id] = true
					break
	for id: String in standees:
		(standees[id] as StandeeMiniature).set_highlight(affected.has(id))


func _refresh_cover() -> void:
	cover.refresh(encounter.hidden)


func _refresh_walls() -> void:
	var on := kit_enabled()
	var solid := encounter.walls
	kit_void = {}
	if on and kit_floors.is_empty() and not kit_rendered and not kit_flat.is_empty() and kit_setting != "outdoor":
		kit_void = KitLayout.void_cells(encounter.walls, encounter.dims, kit_flat, _kit_keep())
		for c in encounter.creatures:
			kit_void.erase(c.position) # a creature out in the rock still stands on open floor
		if not kit_void.is_empty():
			solid = encounter.walls.duplicate()
			solid.merge(kit_void)
	walls.set_kit_mode(on and kit_setting != "outdoor" and not kit_rendered, kit_setting == "cave")
	walls.rock_cells = kit_void
	walls.set_outdoor(on and kit_setting == "outdoor")
	walls.rebuild(solid, encounter.geometry)
	trees.set_walls(encounter.walls)
	hud.set_toggle_state(&"kit", on)
	kit.set_mood(TableLook3D.mood_enabled(), walls.wall_tint())
	kit.set_floors(kit_floors)
	if on:
		var plan := KitLayout.plan(solid, kit_features, encounter.dims, kit_setting)
		if kit_rendered:
			plan.assign(plan.filter(func(p: Dictionary) -> bool: return p.has("light")))
		kit.build(plan)
	else:
		kit.clear()


## Regions with layout features are real floor, never rock.
func _kit_keep() -> Dictionary:
	var keep := {}
	for f in kit_features:
		for cell: Vector2i in f["cells"]:
			keep[cell] = true
	return keep


## The painting's flat-fill cells, on a worker; the walls are rebuilt with the rock once they are known.
func _read_flat_cells() -> void:
	var path := MapCalibration.analysis_image(map_path)
	if path == "" or not kit_floors.is_empty() or kit_rendered:
		return
	var geo := encounter.geometry
	var dims := encounter.dims
	var work := func() -> Dictionary:
		return KitLayout.flat_cells(Image.load_from_file(path), geo.map_px, dims, geo.cell_rect)
	var done := func(flat: Dictionary) -> void:
		if is_inside_tree() and geo == encounter.geometry:
			kit_flat = flat
			_refresh_walls()
	var media := MediaService.get_instance()
	if media == null:
		done.call(work.call())
	else:
		media.run_async(work, done)


## The DM's choice for this map (maps[file].kit_3d), else on for a map with template layout features.
func kit_enabled() -> bool:
	var saved: Variant = Session.get_map_settings().get(KIT_SETTING)
	return bool(saved) if typeof(saved) == TYPE_BOOL else not kit_features.is_empty() or not kit_floors.is_empty() or kit_rendered


## Remembered for both tables; the walls tool shows them regardless.
func _set_walls_visible(on: bool, persist: bool = true) -> void:
	if persist:
		Session.set_setting("walls_visible", on)
	walls.set_blocks_visible(on)
	hud.set_toggle_state(&"walls", on)
	if persist and not on and not encounter.walls.is_empty():
		hud.show_toast("Walls hidden — they still block movement. Shift+W or ⋯ ▸ Show walls brings them back.")


## Tool buttons toggle; the map menu's "Measure from here" starts the ruler at its cell.
func _on_tool_requested(requested: StringName) -> void:
	var menu_cell := _menu_cell if Time.get_ticks_msec() - _menu_cell_ms <= MENU_CELL_MS else NO_CELL
	_menu_cell = NO_CELL
	if requested == &"ruler" and menu_cell != NO_CELL:
		set_tool(&"ruler")
		pointer.start_ruler_at(menu_cell)
		return
	if requested == &"calibrate":
		hud.show_toast("Grid calibration by dragging is done on the 2D table (🗺 2D button); the result applies here too.", &"info")
		return
	set_tool(&"select" if requested == tool else requested)


func set_tool(t: StringName) -> void:
	if pointer.is_active():
		pointer.cancel()
	if tool == &"place_effect" and t != &"place_effect":
		placer.cancel(true)
		_highlight_affected()
	if tool == &"ruler" and t != &"ruler":
		overlay.hide_ruler()
		pointer.ruler_follow = false
	if tool == &"walls" and t != &"walls":
		walls.clear_stroke()
	if tool == &"cover" and t != &"cover":
		cover.clear_stroke()
	if tool == &"target" and t != &"target":
		hud.targeting.end()
	walls.set_editing(t == &"walls")
	tool = t
	hover_cell.visible = false
	hud.set_active_tool(tool)


## A cast spell's area: it follows the pointer, or with [param aim_only] (a cone or line from its caster) only aims.
func _on_place_map_effect_requested(e: MapEffect, aim_only: bool) -> void:
	set_tool(&"place_effect")
	if not aim_only:
		e.set_center(MapEffect.snapped_center(e.shape, e.radius, view_center_cells()))
	placer.begin_effect(e, aim_only)
	if not placer.active:
		set_tool(&"select")


## From the Effects menu (NO_CELL: the preview starts at the view center and follows the mouse)
## or the map menu's "Place effect here" (spheres and cubes land at once, cones and lines aim).
func _on_place_effect_requested(effect_name: String, cell: Vector2i) -> void:
	set_tool(&"place_effect")
	var fixed := cell != NO_CELL
	var center := Vector2(cell) + Vector2(0.5, 0.5) if fixed else view_center_cells()
	if not placer.begin(effect_name, center, fixed):
		hud.show_toast("Unknown effect: %s" % effect_name, &"warning")
		set_tool(&"select")
	elif not placer.active:
		set_tool(&"select")
	elif placer.aiming:
		hud.show_toast("Aim the %s with the mouse (15° steps, Shift = free), click to place, Esc to cancel." % effect_name)
	else:
		hud.show_toast("Move the %s with the mouse, wheel = size, click to place, Esc to cancel." % effect_name)


func _on_toggle_requested(what: StringName) -> void:
	match what:
		&"grid":
			board.set_grid_visible(not board.grid_visible)
			hud.set_toggle_state(&"grid", board.grid_visible)
		&"fog":
			hud.show_toast("Fog of war is a 2D view feature — switch to 2D to use it.", &"warning")
			hud.set_toggle_state(&"fog", false)
		&"lighting":
			vision.lighting = Vision.next_lighting(vision.lighting)
			if Session.set_map_setting(Vision.LIGHTING_SETTING, vision.lighting) != OK:
				hud.show_toast("The lighting could not be saved: " + Session.last_error, &"warning")
			hud.set_lighting(vision.lighting)
			apply_mood()
			hud.show_toast("Lighting: %s" % Vision.LIGHTING_LABELS[vision.lighting], &"info")
		&"names":
			names_visible = not names_visible
			Session.set_setting("names_visible", names_visible)
			for st: StandeeMiniature in standees.values():
				st.set_name_visible(names_visible)
			hud.set_toggle_state(&"names", names_visible)
		&"walls":
			_set_walls_visible(not walls.blocks_visible)
		&"trees":
			_set_trees_enabled(not trees.enabled)
		&"relief":
			if Board3D.depth_path(map_path) == "":
				hud.show_toast("This map has no depth estimate yet (BASE/_depth).", &"warning")
				hud.set_toggle_state(&"relief", false)
			else:
				if Session.set_map_setting(RELIEF_SETTING, not board.has_relief()) != OK:
					hud.show_toast("The relief setting could not be saved: " + Session.last_error, &"warning")
				_apply_relief()
		&"grass":
			grass.set_enabled(not grass.enabled)
			hud.set_toggle_state(&"grass", grass.enabled)
			if Session.set_map_setting(Grass3D.SETTING, grass.enabled) != OK:
				hud.show_toast("The 3D grass setting could not be saved: " + Session.last_error, &"warning")
			elif grass.enabled and grass.count == 0 and not grass.is_planting():
				hud.show_toast("No grass was found on this map.")
		&"kit":
			if Session.set_map_setting(KIT_SETTING, not kit_enabled()) != OK:
				hud.show_toast("The 3D walls setting could not be saved: " + Session.last_error, &"warning")
			_refresh_walls()
		&"mood":
			Session.set_setting(TableLook3D.SETTING_MOOD, not TableLook3D.mood_enabled())
			apply_mood()
		&"close_cam":
			set_close_cam(not close_cam)
		&"look":
			var rich := not TableLook3D.rich_enabled()
			Session.set_setting(TableLook3D.SETTING_RICH, rich)
			TableLook3D.apply_rich(world_env.environment, rich)
			TableLook3D.apply_scaling(get_viewport(), rich)
			apply_mood()
			var sun := get_node_or_null(^"Sun") as DirectionalLight3D
			if sun != null:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if rich \
					else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		&"smart_names":
			smart_names = not smart_names
			Session.set_setting("names_3d_smart", smart_names)
			for st: StandeeMiniature in standees.values():
				st.set_smart_names(smart_names)
			hud.set_toggle_state(&"smart_names", smart_names)
		&"fullscreen":
			fullscreen = not fullscreen
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen
				else DisplayServer.WINDOW_MODE_WINDOWED)
			hud.set_toggle_state(&"fullscreen", fullscreen)
		&"living":
			if not board.map_loaded:
				hud.show_toast("The map is still loading.", &"warning")
				return
			board.set_living_enabled(not board.is_living_enabled())
			Session.set_map_setting("living", board.map_layer.get_living_overrides())
			hud.set_toggle_state(&"living", board.is_living_enabled())
			_sync_tree_wind()


func _on_living_settings_changed(settings: Dictionary) -> void:
	if not board.map_loaded:
		return
	board.map_layer.set_living_settings(settings)
	board.set_living_enabled(board.map_layer.is_living_enabled())
	Session.set_map_setting("living", board.map_layer.get_living_overrides())
	hud.set_toggle_state(&"living", board.is_living_enabled())
	_sync_tree_wind()
	_place_fire_lights()


## The Animate dialog's "Save for this map" (already written): its overrides replace the earlier ones.
func _on_living_overrides_saved(overrides: Dictionary) -> void:
	if not board.map_loaded:
		return
	board.map_layer.reset_living_settings()
	board.map_layer.set_living_settings(overrides)
	board.set_living_enabled(board.map_layer.is_living_enabled())
	hud.set_toggle_state(&"living", board.is_living_enabled())
	_refresh_living_popover()


func _on_switch_view_requested(view: StringName) -> void:
	if view == &"2d":
		Session.goto_tabletop_2d()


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


## Right-click: token menu, effect menu, or the map menu for a board cell (not the table).
func open_context_menu(screen: Vector2) -> void:
	var st := pick_standee(screen)
	if st != null:
		select_creature(st.creature.id)
		hud.open_token_menu(st.creature.id, screen)
		return
	var g: Variant = rig.ground_at(screen)
	var item := pick_effect(g)
	if item != null:
		select_effect(item.effect.id)
		select_creature("")
		hud.open_effect_menu(item.effect.id, screen)
		return
	if g == null or not cell_in_bounds(Board3D.cell_of(g)):
		return
	_menu_cell = Board3D.cell_of(g)
	_menu_cell_ms = Time.get_ticks_msec()
	hud.open_map_menu(_menu_cell, screen)


## Delete: removes the selected standee or effect after the HUD's confirmation.
func _confirm_remove_selected() -> void:
	if selected_id != "":
		hud.confirm_remove_creature(selected_id)
	elif selected_effect_id != "":
		hud.confirm_remove_effect(selected_effect_id)


## Presses start an interaction (the HUD's controls have already had their chance).
func _unhandled_input(event: InputEvent) -> void:
	if pointer == null:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed or pointer.is_active():
			return
		_menu_cell = NO_CELL
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP: pointer.wheel(1)
			MOUSE_BUTTON_WHEEL_DOWN: pointer.wheel(-1)
			MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE: pointer.pressed(mb.button_index, mb.position, mb.shift_pressed)
			_: return
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and not pointer.is_active():
		var mm := event as InputEventMouseMotion
		pointer.hover(mm.position, mm.shift_pressed)


## While a button is held the motion and the release are taken here, so a drop over the HUD
## still ends the drag.
func _input(event: InputEvent) -> void:
	if pointer == null or not pointer.is_active():
		return
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		pointer.moved(mm.position, mm.relative, mm.shift_pressed)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == pointer.press_button and not mb.pressed:
			pointer.released(mb.position, mb.shift_pressed)
			get_viewport().set_input_as_handled()
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT and pointer.drag_active \
				and pointer.press_kind in [&"standee", &"effect"]:
			pointer.cancel() # right-click while dragging cancels the move
			get_viewport().set_input_as_handled()


## Hotkeys (no auto-repeat; ignored while typing): G grid, W walls (Shift+W show / hide), R ruler, A attack, N names, L living
## map, F fullscreen, Space / Shift+Space next / previous turn, Delete remove selected, Home/0
## reset the view, +/- zoom; arrows pan. Esc = leave the text field -> cancel the drag / tool ->
## clear the selection -> exit to the launcher (the same chain as the 2D table).
func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or pointer == null:
		return
	_menu_cell = NO_CELL
	if k.keycode == KEY_ESCAPE:
		if hud.is_text_input_focused():
			get_viewport().gui_release_focus()
		elif pointer.is_active():
			pointer.cancel()
		elif tool != &"select":
			set_tool(&"select")
		elif hud.close_panels():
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
		KEY_H: _on_tool_requested(&"cover")
		KEY_A: _attack_hotkey()
		KEY_ENTER, KEY_KP_ENTER:
			if tool != &"target":
				return
			hud.targeting_to_list()
			set_tool(&"select")
		KEY_C: _on_toggle_requested(&"close_cam")
		KEY_Q, KEY_E:
			if selected_id == "":
				rig.turn_by(45.0 if k.keycode == KEY_E else -45.0)
				get_viewport().set_input_as_handled()
				return
			var step := TabletopHUD.TURN_FINE if k.shift_pressed else TabletopHUD.TURN_STEP
			encounter.turn_creature(selected_id, step if k.keycode == KEY_Q else -step)
		KEY_V: _on_toggle_requested(&"lighting" if k.shift_pressed else &"fog")
		KEY_N: _on_toggle_requested(&"names")
		KEY_L: _on_toggle_requested(&"living")
		KEY_F: _on_toggle_requested(&"fullscreen")
		KEY_SPACE: _advance_turn(-1 if k.shift_pressed else 1)
		KEY_DELETE: _confirm_remove_selected()
		KEY_HOME, KEY_0, KEY_KP_0:
			if close_cam:
				set_close_cam(false)
			else:
				_fit_view()
		KEY_EQUAL, KEY_PLUS, KEY_KP_ADD: rig.zoom_by(TabletopHUD.ZOOM_STEP)
		KEY_MINUS, KEY_KP_SUBTRACT: rig.zoom_by(1.0 / TabletopHUD.ZOOM_STEP)
		_: return
	get_viewport().set_input_as_handled()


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
		_center_on_creature(c.id)
