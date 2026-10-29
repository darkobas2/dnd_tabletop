extends RefCounted

## The scenes on the Session (sandbox copies only): 2D/3D rendering of Session.encounter across view
## switches, video maps, launcher rows from the adventure config with the saved creatures listed
## separately, launch/Start fresh/Restore semantics, and a failed save on exit. Run by tests/test_scenes.gd.

const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"

var t # the test script (assertions.gd)
var S: Node
var base: String # sandbox copy of the V1 base dir (map_library, ...)
var map_path: String
var forest_cfg: String


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	_setup_fixture()
	await _test_2d()
	await _test_view_switches()
	await _test_video_map()
	await _test_read_only()
	await _test_launcher()
	ConfigManager.base_dir_override = ""
	S.end_encounter()


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _scene() -> Node:
	return t.current_scene


func _setup_fixture() -> void:
	base = t.sandbox_abs("scenes")
	var lib := base.path_join("map_library")
	map_path = lib.path_join("Forest/" + MAP_FILE)
	forest_cfg = lib.path_join("Forest/config.json")
	t.copy_file(t.fixture_file("map_library/Forest/" + MAP_FILE), map_path)
	t.copy_file(t.fixture_file("map_library/Forest/config.json"), forest_cfg)
	t.copy_file(t.fixture_file("map_library/config.json"), lib.path_join("config.json"))
	# A clean, known encounter state: no combat, no log.
	var cfg: Dictionary = JsonCodec.parse(t.read_text(forest_cfg))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	ConfigManager.write_json_atomic(forest_cfg, cfg)
	ConfigManager.base_dir_override = base
	RecoveryStore.base_dir = base.path_join("recovery")
	S.load_settings(base.path_join("settings.cfg"))


## Opens the 2D scene and waits until its map is decided (image decoded, poster shown or failed).
func _open_2d() -> TabletopController:
	S.goto_tabletop_2d()
	await _frames(4)
	var t2 := _scene() as TabletopController
	var n := 0
	while t2 != null and not t2.map_decided and n < 600:
		await t.process_frame
		n += 1
	await _calibrated()
	if t2 != null:
		t2.camera.snap()
	return t2


func _open_3d() -> Tabletop3DController:
	S.goto_tabletop_3d()
	await _frames(4)
	var t3 := _scene() as Tabletop3DController
	if t3 != null: # the map decodes on a worker thread
		for i in 300:
			if t3.board.map_loaded:
				break
			await t.process_frame
		await _calibrated()
		await _frames(2)
	return t3


## The grid detector runs on a worker after the map size is known.
func _calibrated() -> void:
	var n := 0
	while S.is_calibrating() and n < 900:
		await t.process_frame
		n += 1


func _saved() -> Dictionary:
	return JsonCodec.parse(t.read_text(forest_cfg))["data"]


func _by_name(name: String) -> CreatureState:
	for c in S.encounter.creatures:
		if c.name == name:
			return c
	return null


func _test_2d() -> void:
	t.section("2D tabletop renders Session.encounter")
	S.start_encounter(map_path, Vector2i.ZERO)
	var enc: EncounterState = S.encounter
	var t2 := await _open_2d()
	t.check(t2 != null, "2D scene opens on the Session's encounter")
	t.check(t2.encounter == enc, "it uses Session.encounter itself (no copy)")
	t.check(t2.tokens.size() == enc.creatures.size() and t2.effect_items.size() == enc.effects.size(),
		"one token per creature (%d), one item per effect (%d)" % [t2.tokens.size(), t2.effect_items.size()])
	var geo := enc.geometry
	t.check(geo.cols == 32 and geo.rows == 22 and is_equal_approx(geo.cell_px, 795.0 / 32.0) and geo.origin == Vector2.ZERO,
		"the saved 20x20 does not fit 795x555: the file name's 32x22 grid is used (%s @ %.2f)" % [geo.size_cells(), geo.cell_px])
	var cal: Dictionary = S.calibration
	t.check(str(cal.get("source", "")) == "filename" and str(cal.get("flagged", "")).contains("20×20") and not S.is_calibrating(),
		"Session.calibration: source filename, the saved override flagged: " + str(cal.get("flagged", "")))
	t.check(t2.hud.title_label.text.contains("32×22") and t2.hud.title_label.text.contains("saved size ignored"),
		"the HUD title shows the grid and the flag: " + t2.hud.title_label.text)
	t.check(t2.get_child(0) is Camera2D, "the camera is the first child (pans only after tokens/effects)")
	t.check(t2.hud is TabletopHUD and t2.hud.get_parent() == t2, "the TabletopHUD is instantiated by the controller")
	t.check(not S.is_dirty(), "opening the map writes nothing")
	var c := _by_name("Beholder")
	var tok: TokenItem = t2.tokens[c.id]
	t.check(tok.position.is_equal_approx(geo.footprint_center(c.position, 1)), "token sits on its cell center")
	# drag and drop through the pathfinder (30 ft = 6 squares, 5-10-5)
	t2.begin_token_drag(c.id)
	var target := c.position + Vector2i(3, 0)
	t2.drop_token(target)
	t.check(c.position == target, "a drop in range moves the creature (%s)" % c.position)
	t2.begin_token_drag(c.id)
	var far := c.position + Vector2i(0, 12)
	t2.drop_token(far)
	t.check(c.position == far, "before combat a drop goes anywhere, out of range too (%s)" % c.position)
	enc.move_creature(c.id, target)
	enc.start_combat()
	t2.begin_token_drag(c.id)
	t2.drop_token(far)
	var pf := S.make_pathfinder(c.id) as TabletopPathfinder
	pf.compute(target, TurnEconomy.budget_for(enc, c))
	t.check(c.position != far and c.position == pf.nearest_reachable(far), "in combat a drop out of range lands on the nearest reachable cell")
	enc.end_combat()
	# the cover tool: a stroke, a Shift rectangle, saved in the map's entry
	t2.set_tool(&"cover")
	t.check(t2.tools.tool == &"cover" and t2.hidden_layer.painting and t2.hud.tool_buttons[&"cover"].button_pressed, "H / 🌑 Cover: the cover tool")
	t2.tools._begin_stroke(geo.cell_center(Vector2i(0, 0)), MOUSE_BUTTON_LEFT)
	t2.tools._stroke_to(geo.cell_center(Vector2i(3, 0)))
	t2.tools._end_stroke()
	t.check(enc.hidden.size() == 4 and enc.is_hidden(Vector2i(3, 0)), "a stroke covers its cells (%d)" % enc.hidden.size())
	t2.tools._begin_stroke(geo.cell_center(Vector2i(0, 5)), MOUSE_BUTTON_LEFT, true)
	t2.tools._stroke_to(geo.cell_center(Vector2i(2, 7)))
	t2.tools._end_stroke()
	t.check(enc.hidden.size() == 13 and enc.is_hidden(Vector2i(1, 6)), "Shift: a 3×3 rectangle (%d)" % enc.hidden.size())
	t2.tools._begin_stroke(geo.cell_center(Vector2i(0, 0)), MOUSE_BUTTON_RIGHT)
	t2.tools._end_stroke()
	t.check(not enc.is_hidden(Vector2i(0, 0)), "right-drag reveals")
	t.check(S.flush_hidden() == OK and (S.get_map_settings().get(HiddenAreas.MAP_KEY, []) as Array).size() == 12,
		"saved in the map's entry")
	S.hidden_areas.auto_reveal = true
	S.hidden_areas.cover_all()
	var party := enc.creatures.filter(HiddenAreas.is_party)
	t.check(not party.is_empty() and not enc.is_hidden((party[0] as CreatureState).position)
		and enc.is_hidden(Vector2i(geo.cols - 1, geo.rows - 1)), "cover all keeps the party's surroundings")
	S.hidden_areas.reveal_all()
	S.flush_hidden()
	t.check(not S.get_map_settings().has(HiddenAreas.MAP_KEY), "reveal all: nothing covered is saved")
	t2.set_tool(&"select")
	# damage / conditions through the encounter reach the token and the file
	var hp := c.hp
	S.encounter.damage(c.id, 3)
	S.encounter.set_condition(c.id, "Poisoned", true)
	t.check(tok.prev_hp == hp - 3, "the token follows HP changes")
	t.check(S.is_dirty(), "the change is pending for autosave")
	await t.create_timer(1.3).timeout
	t.check(not S.is_dirty(), "autosave after ~1 s")
	var saved := _saved()
	var saved_b: Dictionary = {}
	for d: Dictionary in saved["creatures"]:
		if d["id"] == c.id:
			saved_b = d
	t.check(int(saved_b.get("hp", -1)) == hp - 3 and (saved_b.get("conditions", []) as Array).has("Poisoned")
		and saved_b.get("position") == [c.position.x, c.position.y], "damage, condition and move are in config.json")
	# effects
	var n := enc.effects.size()
	var e := t2.place_effect("Fireball", Vector2i(5, 5))
	t.check(enc.effects.size() == n + 1 and t2.effect_items.has(e.id), "place_effect adds a MapEffect + item")
	t.check(e.get_center() == Vector2(6, 6), "a 20-ft sphere is centered on a grid intersection (%s)" % e.get_center())
	var item: AreaEffectItem = t2.effect_items[e.id]
	t2.drop_effect(item, Vector2(9.2, 3.9))
	t.check(e.get_center() == Vector2(9, 4) and item.position.is_equal_approx(geo.cells_to_world(Vector2(9, 4))),
		"dragging an effect re-snaps it and updates the model (%s)" % e.get_center())
	S.encounter.remove_effect(e.id)
	await _frames(1)
	t.check(not t2.effect_items.has(e.id), "removed effects disappear")
	# off-grid creatures (saved on another grid size) are fitted into view and reported
	enc.update_creature(_by_name("Giant Rat").id, {"position": [40, 30]})
	var off := enc.out_of_bounds_creatures()
	t.check(off.size() >= 1 and off[0].name == "Giant Rat", "Giant Rat (40, 30) is outside the 32x22 grid")
	t2._fit_view()
	var cam_rect := Rect2(t2.camera.position - t2.get_viewport_rect().size * 0.5 / t2.camera.zoom.x, t2.get_viewport_rect().size / t2.camera.zoom.x)
	var rat_cell := geo.cell_rect(off[0].position, 1)
	t.check(cam_rect.encloses(rat_cell), "fit-to-screen includes the off-grid token")


func _test_view_switches() -> void:
	t.section("2D <-> 3D share one encounter")
	var enc: EncounterState = S.encounter
	var t3 := await _open_3d()
	t.check(t3 != null and t3.encounter == enc, "3D opens on the same Session.encounter")
	t.check(t3.standees.size() == enc.creatures.size(), "one standee per creature (%d)" % t3.standees.size())
	t.check(t3.hud is TabletopHUD and t3.hud.get_parent() == t3, "3D uses the shared TabletopHUD")
	t.check(t3.board.board_size == Vector2(32, 22) and t3.board.map_rect_cells.is_equal_approx(Rect2(0.0, 0.0, 32.0, 555.0 / (795.0 / 32.0))),
		"3D board = the 32x22 grid; the map plane covers the image in cells (%s)" % t3.board.map_rect_cells)
	# remove in 3D (token menu) -> gone in 2D
	var rat := _by_name("Giant Rat")
	t3.hud.open_token_menu(rat.id, Vector2(200, 200))
	t3.hud._menu.id_pressed.emit(TabletopHUD.TM_REMOVE)
	t3.hud.accept_dialog() # Remove from map asks first
	t3.hud._menu.hide()
	await _frames(2)
	t.check(enc.get_creature(rat.id) == null and not t3.standees.has(rat.id), "3D Remove from map removes the creature")
	var cultist := _by_name("Cultist")
	t3.hud.open_token_menu(cultist.id, Vector2(200, 200))
	(t3.hud._menu.get_node("Conditions") as PopupMenu).id_pressed.emit(ConditionCatalog.sorted_names().find("Poisoned"))
	t3.hud._menu.id_pressed.emit(TabletopHUD.TM_DAMAGE_DLG)
	t3.hud._menu.hide()
	var hp_dlg := t3.hud._dialog as HpDialog
	t.check(hp_dlg != null and hp_dlg.visible and hp_dlg.hp_mode == &"damage", "Damage… opens the HP dialog in damage mode")
	hp_dlg.amount_edit.text = "5"
	t3.hud.accept_dialog()
	t.check(cultist.hp == 5 and cultist.has_condition("Poisoned"), "3D damage/condition go through the encounter")
	var aasimar := _by_name("Aasimar Cleric")
	var st: StandeeMiniature = t3.standees[aasimar.id]
	var here := t3.rig.unproject(st.cell_center() + Vector3(0.0, StandeeMiniature.BASE_HEIGHT, 0.0))
	t3.pointer.pressed(MOUSE_BUTTON_LEFT, here, false)
	t3.pointer.released(here, false)
	t.check(aasimar.position == Vector2i(3, 9), "3D: a click without dragging does not move the creature")
	var target := Vector2i(5, 10)
	var screen := t3.rig.unproject(Vector3(target.x + 0.5, 0.0, target.y + 0.5))
	t3.pointer.pressed(MOUSE_BUTTON_LEFT, here, false)
	t3.pointer.moved(screen, screen - here, false)
	t3.pointer.released(screen, false)
	await t.create_timer(0.4).timeout
	t.check(aasimar.position == target and Vector2(st.position.x, st.position.z).is_equal_approx(Vector2(5.5, 10.5)),
		"3D drag: the creature moves through the encounter and the standee lands on its cell (%s, %s)" % [aasimar.position, st.position])
	# combat state before switching back
	enc.start_combat()
	enc.next_turn()
	enc.next_turn()
	var round_num := enc.initiative.round_number
	var active := enc.initiative.active_id
	var t2 := await _open_2d()
	t.check(t2.tokens.size() == enc.creatures.size() and not t2.tokens.has(rat.id), "the 3D removal sticks in 2D")
	t.check(enc.initiative.in_combat and enc.initiative.round_number == round_num and enc.initiative.active_id == active,
		"initiative, round and turn survive the switch")
	t.check((t2.tokens[active] as TokenItem).is_active_turn, "the active creature's token shows the turn aura")
	# remove in 2D -> gone in 3D
	var mind := _by_name("Mind Flayer")
	t2.hud.open_token_menu(mind.id, Vector2(100, 100))
	t2.hud._menu.id_pressed.emit(TabletopHUD.TM_REMOVE)
	t2.hud.accept_dialog() # Remove from map asks first
	t2.hud._menu.hide()
	await _frames(1)
	t.check(not t2.tokens.has(mind.id), "2D Remove from map frees the token")
	var t3b := await _open_3d()
	t.check(not t3b.standees.has(mind.id) and t3b.standees.size() == enc.creatures.size(), "the 2D removal sticks in 3D")
	S.goto_tabletop_2d()
	await _frames(3)
	var err: Error = S.flush_save()
	var saved := _saved()
	var ids := PackedStringArray()
	for d: Dictionary in saved["creatures"]:
		ids.append(str(d["id"]))
	t.check(err == OK and not ids.has(rat.id) and not ids.has(mind.id) and ids.size() == enc.creatures.size(),
		"both removals are saved (%d creatures)" % ids.size())
	t.check((saved["combat"] as Dictionary)["in_combat"] == true and int(saved["combat"]["round"]) == round_num,
		"combat state is saved")


func _test_video_map() -> void:
	t.section("video maps never rewrite config.json")
	S.goto_launcher()
	await _frames(3)
	# Without ffmpeg the video cannot be converted: the poster is the map, or the board stays a placeholder.
	var media: Node = t.root.get_node("Media")
	media.ffmpeg_path = "/nonexistent/bin/ffmpeg"
	media.ffprobe_path = "/nonexistent/bin/ffprobe"
	media.detect_tools()
	await media.tools_detected
	var dir := base.path_join("map_library/Vids")
	var video := dir.path_join("Clip.mp4")
	t.copy_file(t.asset_file("map_library/Swamp/veo3_test1_fhd.mp4"), video)
	var cfg_text: String = t.read_text(forest_cfg) # a folder with a full V1 encounter
	t.write_text(dir.path_join("config.json"), cfg_text)
	var md5 := FileAccess.get_md5(dir.path_join("config.json"))
	S.start_encounter(video, Vector2i.ZERO)
	var n: int = S.encounter.creatures.size()
	var t2 := await _open_2d()
	t.check(t2 != null and t2.tokens.size() == n, "2D on a video without poster: tokens on a placeholder board (%d)" % t2.tokens.size())
	t.check(t2.map_decided and not t2.map_layer.is_ready() and t2.map_backdrop.visible, "placeholder backdrop instead of the (unplayable) video")
	var t3 := await _open_3d()
	t.check(t3 != null and t3.standees.size() == n, "3D on a video: standees present (%d)" % t3.standees.size())
	S.goto_tabletop_2d()
	await _frames(3)
	S.goto_launcher()
	await _frames(3)
	t.check(FileAccess.get_md5(dir.path_join("config.json")) == md5, "2D -> 3D -> 2D -> exit on a video map: config.json untouched")
	# with a sidecar poster the board shows it, sized to the video's native size
	t.copy_file(map_path, dir.path_join("Clip.poster.jpg"))
	S.start_encounter(video, Vector2i(20, 20))
	var t2p := await _open_2d()
	t.check(t2p.map_layer.is_ready() and t2p.map_layer.get_map_texture() != null and S.encounter.geometry.map_px == Vector2(1920, 1080),
		"a video map shows its poster at the video's native size (%s)" % S.encounter.geometry.map_px)
	var t_status := Time.get_ticks_msec()
	while t2p.map_layer.get_video_status() != MapLayer.STATUS_UNAVAILABLE and Time.get_ticks_msec() - t_status < 8000:
		await t.process_frame # ffmpeg rejects the fake clip asynchronously
	t.check(t2p.map_layer.get_video_status() == MapLayer.STATUS_UNAVAILABLE, "the DM is told the video cannot play (status unavailable)")
	S.goto_launcher()
	await _frames(3)
	t.check(FileAccess.get_md5(dir.path_join("config.json")) == md5, "still untouched")
	media.ffmpeg_path = "ffmpeg"
	media.ffprobe_path = "ffprobe"
	media.detect_tools()


func _test_read_only() -> void:
	t.section("an unreadable config.json opens read-only and is never overwritten")
	var dir := base.path_join("map_library/Broken")
	var map := dir.path_join(MAP_FILE)
	t.copy_file(map_path, map)
	t.write_text(dir.path_join("config.json"), "{\"creatures\": [ {\"name\": \"Orc\", ")
	var md5 := FileAccess.get_md5(dir.path_join("config.json"))
	var err: Error = S.start_encounter(map, Vector2i.ZERO, [{"token_path": "/x/Goblin.png", "count": 1}], [], false)
	t.check(err == ERR_FILE_CORRUPT and not S.encounter.can_save(), "start_encounter reports ERR_FILE_CORRUPT")
	var t2 := await _open_2d()
	t.check(t2 != null and t2.hud.title_label.text.contains("READ-ONLY"), "the 2D title says READ-ONLY")
	var toasts := PackedStringArray()
	for panel in t2.hud._toast_box.get_children():
		toasts.append((panel.get_child(0) as Label).text)
	t.check("\n".join(toasts).contains("READ-ONLY"), "and a toast explains it")
	S.encounter.damage(S.encounter.creatures[0].id, 1)
	var save_err: Error = S.flush_save()
	t.check(save_err == ERR_FILE_CORRUPT and FileAccess.get_md5(dir.path_join("config.json")) == md5,
		"saving is refused: the corrupt file is untouched")
	var backups := Array(DirAccess.get_files_at(dir)).filter(func(f: String) -> bool: return f.begins_with("config.json.corrupt-"))
	t.check(backups.size() == 1, "one backup copy was made (%s)" % ", ".join(PackedStringArray(backups)))
	# Exit with unsaved edits that cannot be saved: refused, encounter kept, emergency copy written.
	var exit_err: Error = S.goto_launcher()
	await _frames(2)
	t.check(exit_err != OK and S.encounter != null and t.current_scene is TabletopController,
		"Exit is refused while the edits cannot be saved (the scene shows the Retry / Save a copy / Discard dialog)")
	var rec := RecoveryStore.list_for(dir)
	t.check(rec.size() == 1 and int(rec[0]["creatures"]) == S.encounter.creatures.size() and S.last_recovery_path == rec[0]["path"],
		"an emergency copy exists for the folder (%s)" % S.last_recovery_path.get_file())
	var dlg := SaveFailureDialog.show_in(t2, S.last_error, S.last_recovery_path, Callable(), Callable(), S.save_copy)
	await _frames(1)
	var copy_path := dir.path_join("copy.json")
	t.check(dlg.save_copy_to(copy_path) == OK and FileAccess.file_exists(copy_path) and dlg.dialog_text.contains("Copy saved"),
		"the dialog's Save a copy writes the full encounter elsewhere")
	dlg.queue_free()
	# "Discard" = the explicit decision.
	t.check(S.end_encounter(true) == OK and S.encounter == null, "Discard closes the encounter")
	S.goto_launcher()
	await _frames(3)
	t.check(FileAccess.get_md5(dir.path_join("config.json")) == md5, "closing does not write it either")
	RecoveryStore.remove(str(rec[0]["path"]))


func _open_launcher() -> LauncherUI:
	S.goto_launcher()
	await _frames(4)
	return _scene() as LauncherUI


func _select(l: LauncherUI, category: String, file: String) -> bool:
	return l.select_map_file(category, file)


func _test_launcher() -> void:
	t.section("launcher -> Session.start_encounter + merge_roster")
	var l := await _open_launcher()
	t.check(l != null, "launcher opens")
	t.check(_select(l, "Forest", MAP_FILE), "Forest / %s selectable (sandbox asset tree)" % MAP_FILE)
	t.check(l.width_spin.value == 20 and l.height_spin.value == 20,
		"grid dims from the ADVENTURE config (V1 calibration 20x20, not the file name's 32x22): %dx%d" % [l.width_spin.value, l.height_spin.value])
	var before := ConfigManager.load_encounter(forest_cfg.get_base_dir())
	t.check(l.roster.size() == 9 and l.saved_count == before.creatures.size(),
		"rows from the adventure config (4 monsters + 5 party), %d saved creatures counted" % l.saved_count)
	# Unchanged roster: nothing changes, nothing is written.
	var md5 := FileAccess.get_md5(forest_cfg)
	l._prepare_session()
	t.check(not S.is_dirty() and S.encounter.creatures.size() == before.creatures.size(), "launching the unchanged roster keeps everyone, not dirty")
	var kept := true
	for c in before.creatures:
		var now: CreatureState = S.encounter.get_creature(c.id)
		kept = kept and now != null and now.hp == c.hp and now.hp_max == c.hp_max and now.conditions == c.conditions \
			and now.initiative_rolled == c.initiative_rolled and now.position == c.position
	t.check(kept, "ids, hp/hp_max, conditions, initiative and positions preserved (an earlier V2 launcher reset them)")
	S.end_encounter()
	t.check(FileAccess.get_md5(forest_cfg) == md5, "config.json untouched")
	t.check(l.launch_btn.text.contains("%d saved" % before.creatures.size()), "the launch button counts the saved creatures: " + l.launch_btn.text)
	# Edit the roster: drop one row (keeps its creature), add a second Cultist.
	l = await _open_launcher()
	_select(l, "Forest", MAP_FILE)
	var cultist_row := -1
	var beholder_row := -1
	for i in l.roster.size():
		if l.roster[i]["name"] == "Cultist":
			cultist_row = i
		if l.roster[i]["name"] == "Beholder":
			beholder_row = i
	l.roster[cultist_row]["count"] = 2
	var beholder_id := ""
	for c in before.creatures:
		if c.name == "Beholder":
			beholder_id = c.id
	l.roster.remove_at(beholder_row)
	# V1 (another program) adds a creature while the launcher sits open: it must survive the launch.
	var stale_cfg: Dictionary = JsonCodec.parse(t.read_text(forest_cfg))["data"]
	var v1_extra := CreatureState.create("V1 Wolf", 9, 9)
	v1_extra.token_path = "/somewhere/Wolf.png"
	(stale_cfg["creatures"] as Array).append(v1_extra.to_dict())
	ConfigManager.write_json_atomic(forest_cfg, stale_cfg)
	l._refresh_roster_ui()
	t.check(l.launch_btn.text.contains("+ 1 new"), "the launch button counts the new copy: " + l.launch_btn.text)
	l._prepare_session()
	var enc: EncounterState = S.encounter
	t.check(enc.get_creature(beholder_id) != null, "a removed roster row keeps its saved creature (rows only add)")
	t.check(enc.get_creature(v1_extra.id) != null, "a creature added by another program after the roster was listed survives the launch (re-read at launch)")
	var cultists := enc.creatures.filter(func(c: CreatureState) -> bool: return c.name.begins_with("Cultist"))
	t.check(cultists.size() == 2 and cultists[1].name == "Cultist 2" and cultists[1].hp == 10, "Qty 2 adds \"Cultist 2\" (row HP)")
	t.check(enc.creatures.size() == before.creatures.size() + 2, "9 kept + V1's + 1 new = %d" % enc.creatures.size())
	t.check(S.is_dirty(), "a changed roster is saved by the autosave")
	S.end_encounter()
	var saved := _saved()
	t.check((saved["creatures"] as Array).size() == before.creatures.size() + 2, "saved on close")
	# Clear Roster + launch keeps the saved creatures (it only means "add nothing").
	l = await _open_launcher()
	_select(l, "Forest", MAP_FILE)
	var effects_before := (saved.get("effects", []) as Array).size()
	var n_saved := (saved["creatures"] as Array).size()
	l.clear_btn.pressed.emit()
	t.check(l.roster.is_empty() and l.launch_btn.text.contains("%d saved + 0 new" % n_saved) and l.roster_empty_lbl.text.contains("open as they are"),
		"Clear Roster: no rows, the button and the roster text say the saved creatures stay")
	var md5_clear := FileAccess.get_md5(forest_cfg)
	l._prepare_session()
	t.check(S.encounter.creatures.size() == n_saved and S.encounter.effects.size() == effects_before and not S.is_dirty(),
		"Clear Roster + launch opens the saved encounter unchanged (%d creatures), nothing to save" % S.encounter.creatures.size())
	S.end_encounter()
	t.check(FileAccess.get_md5(forest_cfg) == md5_clear, "...and writes nothing")
	# Start fresh: the explicit, backed-up removal.
	l = await _open_launcher()
	_select(l, "Forest", MAP_FILE)
	t.check(not l.fresh_btn.disabled and l.fresh_btn.text.contains("remove %d saved" % n_saved), "Start fresh button names the count: " + l.fresh_btn.text)
	l.roster.clear()
	l.roster.append({"kind": "token", "file": "Goblin.png", "token_path": "/t/Goblin.png", "art_path": "", "name": "Goblin", "count": 2,
		"size": 100, "hp": 7, "ac": 15, "is_player": false, "saved": 0, "size_set": true, "level": 1, "familiar": "", "extra": {}})
	l._start_fresh()
	await _frames(4)
	var fresh_enc: EncounterState = S.encounter
	t.check(fresh_enc != null and fresh_enc.creatures.size() == 2 and fresh_enc.creatures[0].name == "Goblin 1" and fresh_enc.get_creature(beholder_id) == null,
		"Start fresh: saved creatures removed, rows created as new creatures")
	t.check(S.last_backup.get_file().begins_with("config.json.bak-") and FileAccess.file_exists(S.last_backup)
		and (JsonCodec.parse(t.read_text(S.last_backup))["data"]["creatures"] as Array).size() == n_saved,
		"a rolling backup with the %d removed creatures was written first (%s)" % [n_saved, S.last_backup.get_file()])
	var fresh_log := fresh_enc.log.get_entries()
	t.check(fresh_log.size() > 0 and str(fresh_log[-1]["text"]).begins_with("Start fresh: removed %d saved creature" % n_saved), "the removal is logged with the names")
	S.end_encounter()
	saved = _saved()
	t.check((saved["creatures"] as Array).size() == 2 and (saved.get("effects", []) as Array).size() == effects_before, "...and saved: 2 new creatures, effects kept")
	# Restore unsaved changes: an emergency copy for this folder is offered and restored (with a backup).
	l = await _open_launcher()
	_select(l, "Forest", MAP_FILE)
	t.check(not l.restore_btn.visible, "no recovery file: no Restore button")
	var rec_cfg: Dictionary = saved.duplicate(true)
	(rec_cfg["creatures"] as Array).append(CreatureState.create("Recovered Orc", 3, 3).to_dict())
	var rec_path := RecoveryStore.write(forest_cfg.get_base_dir(), rec_cfg, {"map_path": map_path, "error": "test"})
	l._refresh_roster_ui()
	t.check(rec_path != "" and l.restore_btn.visible, "a recovery file makes the Restore button appear")
	var md5_before_restore := FileAccess.get_md5(forest_cfg)
	l._restore_recovery(rec_path, forest_cfg.get_base_dir())
	saved = _saved()
	var restored_names := (saved["creatures"] as Array).map(func(c: Dictionary) -> String: return str(c["name"]))
	t.check(restored_names.has("Recovered Orc") and not FileAccess.file_exists(rec_path), "restore writes the recovery content and removes the recovery file")
	var baks := ConfigManager.list_backups(forest_cfg)
	t.check(baks.size() >= 1 and FileAccess.get_md5(baks[0]) == md5_before_restore, "the previous config.json was backed up before the restore")
	t.check(l.saved_count == 3 and not l.restore_btn.visible, "the launcher re-read the restored encounter")
	var launcher_now := await _open_launcher()
	t.check(launcher_now.selected_map != null and launcher_now.selected_map.filename == MAP_FILE, "the launcher re-selects the last map")
