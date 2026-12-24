extends RefCounted

## Checks for tests/launcher/test_launcher_ui.gd (loaded at runtime: LauncherUI uses the Session
## autoload). Everything runs on user://test_sandbox/launcher_ui.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const Mock := preload("res://tests/media/gemini_mock.gd")
const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"

var t # the test script (assertions.gd)
var S: Node
var base: String
var lib: String
var forest_cfg: String
var adv_cfg: String
var launcher: LauncherUI = null


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	base = Fixture.build(t, "launcher_ui")
	lib = base.path_join("map_library")
	forest_cfg = lib.path_join("Forest/config.json")
	adv_cfg = lib.path_join("config.json")
	_reset_forest()
	ConfigManager.base_dir_override = base
	RecoveryStore.base_dir = base.path_join("recovery")
	S.load_settings(base.path_join("settings.cfg"))
	await _test_startup()
	await _test_grid_calibration()
	await _test_calibration_controls()
	await _test_selection_and_grid()
	await _test_roster_rows()
	await _test_remove_monsters()
	await _test_removed_on_table()
	await _test_launch_semantics()
	await _test_pending_edits()
	await _test_video_notes()
	await _test_animate_and_misc()
	await _test_characters()
	_close()
	ConfigManager.base_dir_override = ""
	S.end_encounter()


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


## The frozen Forest encounter (9 creatures), without the combat keys a table run adds.
func _reset_forest() -> void:
	t.copy_file(t.fixture_file("map_library/Forest/config.json"), forest_cfg)
	var cfg: Dictionary = JsonCodec.parse(t.read_text(forest_cfg))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	ConfigManager.write_json_atomic(forest_cfg, cfg)


func _open() -> LauncherUI:
	_close()
	launcher = load("res://scenes/launcher.tscn").instantiate()
	t.root.add_child(launcher)
	return launcher


func _close() -> void:
	if launcher != null and is_instance_valid(launcher):
		t.root.remove_child(launcher)
		launcher.free()
	launcher = null


func _adv() -> Dictionary:
	return JsonCodec.parse(t.read_text(adv_cfg))["data"]


func _saved() -> Dictionary:
	return JsonCodec.parse(t.read_text(forest_cfg))["data"]


func _wait_idle(l: LauncherUI, max_s: float = 15.0) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < max_s * 1000.0:
		await t.process_frame
		if not l._map_thumbs.is_loading() and not l._token_thumbs.is_loading() and not l._preview_thumbs.is_loading():
			return


func _texture_count(cards: Dictionary) -> int:
	var n := 0
	for k: Variant in cards:
		if (cards[k] as LibraryCard)._picture.texture != null:
			n += 1
	return n


func _test_startup() -> void:
	t.section("startup: fast, images decoded off the main thread")
	for i in 30: # heavier token art than the fixture's flat PNGs
		Fixture.write_noise_png(base.path_join("monster_tokens/Noise_%02d.png" % i), 400)
	var t_cold := Time.get_ticks_usec()
	_open() # first open of the process: script compilation and font loading, measured separately
	var cold_ms := (Time.get_ticks_usec() - t_cold) / 1000.0
	var ready_ms := INF # best of three: wall time on a loaded test machine is noisy
	var l: LauncherUI = null
	for i in 3:
		var t0 := Time.get_ticks_usec()
		l = _open()
		ready_ms = minf(ready_ms, (Time.get_ticks_usec() - t0) / 1000.0)
	print("  launcher open: cold %.0f ms (scripts + fonts), warm best of 3: %.0f ms" % [cold_ms, ready_ms])
	t.check(l != null and l.scanner != null and l.tab_container.get_tab_count() == 6, "launcher opens with 6 tabs")
	t.check(ready_ms < 450.0, "instantiate + _ready stays well under half a second on the main thread (%.0f ms; ~150 ms idle)" % ready_ms)
	t.check(l.monster_tab.cards.size() == 36 and _texture_count(l.monster_tab.cards) == 0,
		"36 monster cards exist right away, none has a texture yet (no synchronous decode)")
	t.check(l.map_tab.cards.size() == 7 and _texture_count(l.map_tab.cards) == 0, "7 map cards, thumbnails pending")
	await _wait_idle(l)
	t.check(_texture_count(l.monster_tab.cards) == 36, "every monster thumbnail arrived asynchronously (%d)" % _texture_count(l.monster_tab.cards))
	var gif_card: LibraryCard = l.map_tab.cards[lib.path_join("Coast/Ship Graveyard.jpg")]
	var clip_card: LibraryCard = l.map_tab.cards[lib.path_join("Cave/Clip.mp4")]
	t.check(clip_card._badge != null and clip_card._badge.text == "ANIM" and gif_card._badge != null and gif_card._badge.text == "GIF",
		"animated maps carry an ANIM / GIF badge")
	t.check(clip_card._picture.texture != null, "a video map's card shows its sidecar poster")
	t.check(l.launch_btn.disabled and l.launch_3d_btn.disabled and l._prepare_session() == ERR_UNCONFIGURED,
		"nothing selected: launch buttons disabled, _prepare_session refuses")
	var sizes := true
	for k: Variant in l.monster_tab.cards:
		var tex: Texture2D = (l.monster_tab.cards[k] as LibraryCard)._picture.texture
		sizes = sizes and tex != null and maxi(tex.get_width(), tex.get_height()) <= TokenLibraryTab.THUMB_SIZE.x
	t.check(sizes, "token thumbnails are downscaled (<= %d px)" % TokenLibraryTab.THUMB_SIZE.x)
	for i in 30:
		DirAccess.remove_absolute(base.path_join("monster_tokens/Noise_%02d.png" % i))


## The detail panel shows the grid the table will use; "Keep this grid" saves it (V1 gets w/h).
func _test_grid_calibration() -> void:
	t.section("grid calibration in the launcher: flagged override, file-name grid, keep, saved wins")
	var l := _open()
	t.check(l.select_map_file("Forest", MAP_FILE), "select Forest / " + MAP_FILE)
	var d := l.map_tab.detail
	await _wait_calibrated(d)
	var cal: Dictionary = d.calibration
	t.check(str(cal.get("source", "")) == "filename" and int(cal.get("cols", 0)) == 32 and int(cal.get("rows", 0)) == 22
		and is_equal_approx(float(cal.get("cell_px", 0.0)), 795.0 / 32.0),
		"the saved 20x20 does not fit: the file name's 32x22 grid is shown (%s)" % MapCalibration.describe(cal))
	t.check(str(cal.get("flagged", "")).contains("20×20") and d._grid_info.text.contains("⚠"), "the override is flagged under the spin boxes")
	t.check(l.width_spin.value == 20 and l.height_spin.value == 20, "the V1 spin boxes still show the saved 20x20")
	t.check(int(d.preview.calibration.get("cols", 0)) == 32 and d.keep_btn.visible and d.keep_btn.text.contains("32×22"),
		"the preview draws the 32x22 lattice; Keep this grid is offered")
	d.keep_btn.pressed.emit()
	await _frames(1)
	var entry: Dictionary = _adv()["maps"][MAP_FILE]
	var v2: Dictionary = entry["scan_data"].get("v2_grid", {})
	t.check(entry["w"] == 32 and entry["h"] == 22 and entry["scale"] == 1.47 and v2.get("cols") == 32 and v2.get("rows") == 22
		and v2.get("source") == "filename" and v2.get("origin") == [0.0, 0.0] and v2.get("image_px") == [795, 555],
		"Keep: w/h = 32x22 for V1, scan_data.v2_grid holds the calibration, scale kept")
	t.check(l.width_spin.value == 32 and l.height_spin.value == 22 and not d.keep_btn.visible and bool(d.calibration.get("saved", false)),
		"spin boxes follow, the button is gone")
	var l2 := _open()
	l2.select_map_file("Forest", MAP_FILE)
	var d2 := l2.map_tab.detail
	t.check(bool(d2.calibration.get("saved", false)) and str(d2.calibration.get("source", "")) == "filename" and not d2.keep_btn.visible
		and d2._grid_info.text.contains("saved"), "a reopened launcher reads the saved calibration at once")
	l2.select_map_file("Forest", "Mana Tree.jpg")
	await _wait_calibrated(d2)
	t.check(str(d2.calibration.get("source", "")) == "aspect" and int(d2.calibration.get("cols", 0)) == 20 and str(d2.calibration.get("flagged", "")) == "",
		"a gridless map without dims keeps V1's 20 columns, nothing flagged (%s)" % MapCalibration.describe(d2.calibration))
	_close()
	t.copy_file(t.fixture_file("map_library/config.json"), adv_cfg) # the other sections start from the frozen adventure config


## The panel's own adjustments: nudges, the origin drag, other lattices, swap, Reset, Save, Forget, Auto-detect.
func _test_calibration_controls() -> void:
	t.section("launcher calibration controls: nudge, drag, other grids, swap, save, forget, auto-detect")
	var l := _open()
	l.select_map_file("Forest", MAP_FILE)
	var d := l.map_tab.detail
	await _wait_calibrated(d)
	t.check(str(d.calibration.get("source", "")) == "filename" and d._grid_info.text.begins_with("Grid: from file name") and d._grid_info.text.contains("24.8 px")
		and d._grid_info.text.contains("32 × 22") and d._grid_info.text.contains("⚠"), "status line: kind, cell, cols x rows, the flagged size: " + d._grid_info.text.get_slice("\n", 0))
	t.check(not d.cell_minus.disabled and not d.swap_btn.disabled and not d.other_btn.disabled and d.reset_btn.disabled and d.preview.editable,
		"nudges enabled, nothing to reset yet, the preview accepts an origin drag")
	d.nudge_cell(1.0)
	var c: Dictionary = d.calibration
	t.check(d.edited and c["source"] == "dm" and is_equal_approx(float(c["cell_px"]), 795.0 / 32.0 + 1.0) and c["cols"] == 31 and c["rows"] == 21 and c["saved"] == false,
		"+1 px cells: a DM grid of 31 x 21 (%s)" % MapCalibration.describe(c))
	t.check(d.keep_btn.visible and d.keep_btn.text == "Save calibration (31×21)" and d.reset_btn.text == "Reset" and not d.reset_btn.disabled
		and l.width_spin.value == 20 and l.height_spin.value == 20 and d.cell_label.text == "25.84 px", "Save offered, Reset possible, the V1 spin boxes untouched")
	d.nudge_origin(Vector2(3.0, -2.0))
	t.check((d.calibration["origin"] as Vector2).is_equal_approx(Vector2(3.0, -2.0)) and d.origin_label.text == "(3.0, -2.0)", "origin nudged by the arrows")
	d.preview.origin_dragged.emit(Vector2(1.0, 1.0))
	t.check((d.calibration["origin"] as Vector2).is_equal_approx(Vector2(4.0, -1.0)), "a drag on the preview moves the origin too")
	t.check(int(d.preview.calibration.get("cols", 0)) == 31, "the preview draws the edited lattice")
	d.reset_btn.pressed.emit()
	await _wait_calibrated(d)
	t.check(not d.edited and str(d.calibration.get("source", "")) == "filename" and d.calibration["cols"] == 32 and d.reset_btn.disabled, "Reset drops the edits")
	d._fill_other_grids()
	var m := d.other_btn.get_popup()
	var labels := PackedStringArray()
	for i in m.item_count:
		labels.append(m.get_item_text(i))
	var joined := "|".join(labels)
	t.check(joined.contains("Half-size cells") and joined.contains("Double-size cells") and joined.contains("From the file name: 32 × 22") and joined.contains("V1 default: 20 × 14"),
		"Other grids lists half / double cells, the file name and V1's default: " + joined)
	var dbl := -1
	for i in m.item_count:
		if m.get_item_text(i).begins_with("Double-size"):
			dbl = m.get_item_id(i)
	m.id_pressed.emit(dbl)
	c = d.calibration
	t.check(is_equal_approx(float(c["cell_px"]), 795.0 / 16.0) and c["cols"] == 16 and c["rows"] == 11 and d.edited, "Double-size cells: 16 x 11")
	d.swap_btn.pressed.emit()
	c = d.calibration
	t.check(c["cols"] == 11 and c["rows"] == 16 and is_equal_approx(float(c["cell_px"]), 795.0 / 11.0) and c["origin"] == Vector2.ZERO, "Swap: 11 x 16 as a V1 grid")
	d.keep_btn.pressed.emit()
	await _frames(1)
	var entry: Dictionary = _adv()["maps"][MAP_FILE]
	t.check(entry["w"] == 11 and entry["h"] == 16 and entry["scan_data"]["v2_grid"]["source"] == "dm" and entry["scale"] == 1.47,
		"Save calibration writes w/h 11x16 and the DM grid inside scan_data")
	t.check(bool(d.calibration.get("saved", false)) and not d.keep_btn.visible and d.reset_btn.text == "Forget saved grid" and not d.reset_btn.disabled
		and l.width_spin.value == 11 and l.height_spin.value == 16, "...shown as saved; Reset becomes Forget saved grid; the spin boxes follow")
	d.reset_btn.pressed.emit()
	await _wait_calibrated(d)
	entry = _adv()["maps"][MAP_FILE]
	t.check(entry["w"] == 32 and entry["h"] == 22 and not (entry["scan_data"] as Dictionary).has("v2_grid") and entry["scale"] == 1.47,
		"Forget saved grid: w/h back to the file name, v2_grid removed, scale kept")
	t.check(str(d.calibration.get("source", "")) == "filename" and not bool(d.calibration.get("saved", false)) and l.width_spin.value == 32 and l.status_label.text.contains("removed"),
		"...the panel resolves the grid again (file name), spin boxes follow")
	d.keep_btn.pressed.emit()
	await _frames(1)
	t.check(bool(d.calibration.get("saved", false)), "saved again")
	d.detect_btn.pressed.emit()
	await _wait_calibrated(d)
	t.check(d.edited and not bool(d.calibration.get("saved", false)) and str(d.calibration.get("source", "")) == "filename" and d.keep_btn.visible and d.reset_btn.text == "Reset",
		"Auto-detect over a saved grid shows the detector's answer as an edit (no printed grid here: the file name)")
	d.reset_btn.pressed.emit()
	await _wait_calibrated(d)
	t.check(bool(d.calibration.get("saved", false)) and not d.edited, "Reset returns to the saved grid")
	_close()
	t.copy_file(t.fixture_file("map_library/config.json"), adv_cfg)


func _wait_calibrated(d: MapDetailPanel, max_s: float = 15.0) -> void:
	var t0 := Time.get_ticks_msec()
	while bool(d.calibration.get("pending", false)) and Time.get_ticks_msec() - t0 < max_s * 1000.0:
		await t.process_frame


func _test_selection_and_grid() -> void:
	t.section("map selection, preview grid, Cols/Rows persisted to maps[file]")
	var l := _open()
	t.check(l.select_map_file("Forest", MAP_FILE), "select Forest / " + MAP_FILE)
	t.check(l.selected_map != null and l.width_spin.value == 20 and l.height_spin.value == 20,
		"grid from the adventure calibration (20x20, not the name's 32x22)")
	t.check(l.map_tab.detail.native_px == Vector2(795, 555), "native size read from the JPEG header (%s)" % l.map_tab.detail.native_px)
	t.check(l.map_tab.detail.preview.texture == null, "the preview is not decoded synchronously")
	await _wait_idle(l)
	var pv := l.map_tab.detail.preview
	t.check(pv.texture != null and pv.visible_rows() == 14, "preview arrives; square cells show 14 rows at 20 columns")
	t.check(l.saved_count == 9 and l.selection_label.text.contains("Forest") and l.selection_label.text.contains("20 × 20"), "saved creatures counted, header shows the selection")
	t.check(str(S.get_setting("launcher_last_map", "")) == l.selected_map.path, "the selection is remembered")
	t.check((l.map_tab.cards[l.selected_map.path] as LibraryCard).button_pressed, "the card is marked selected")
	# rows-from-image helper and persistence
	l.map_tab.detail.aspect_btn.pressed.emit()
	t.check(l.height_spin.value == 14, "'Rows from image' sets 14 rows")
	l.width_spin.value = 24
	t.check(pv.cols == 24 and l.map_tab.detail.name_btn.visible and l.map_tab.detail.name_btn.text.contains("32×22"),
		"the preview follows the spin box; the file-name dims are offered")
	await t.create_timer(LauncherUI.DIMS_SAVE_DELAY + 0.3).timeout
	var entry: Dictionary = _adv()["maps"][MAP_FILE]
	var v2: Dictionary = entry["scan_data"].get("v2_grid", {})
	t.check(entry["w"] == 24 and entry["h"] == 14 and entry["scale"] == 1.47 and v2.get("cols") == 24 and v2.get("rows") == 14
		and v2.get("source") == "dm" and is_equal_approx(float(v2.get("cell_px", 0.0)), 795.0 / 24.0),
		"maps[file] updated: w/h 24x14 with scale 1.47 kept, the DM's grid saved as scan_data.v2_grid")
	t.check(str(l.map_tab.detail.calibration.get("source", "")) == "dm" and bool(l.map_tab.detail.calibration.get("saved", false)),
		"the panel shows the DM grid as saved")
	t.check(l.scanner.adventure_maps[MAP_FILE]["w"] == 24 and l.selected_map.width_squares == 24, "the scanner's copy follows")
	l.map_tab.detail.name_btn.pressed.emit()
	t.check(l.width_spin.value == 32 and l.height_spin.value == 22, "'Use 32×22 from the name' applies the file-name dims")
	l.map_tab.detail.set_dims(Vector2i(20, 20), true)
	await t.create_timer(LauncherUI.DIMS_SAVE_DELAY + 0.3).timeout
	t.check(_adv()["maps"][MAP_FILE]["w"] == 20 and _adv()["maps"][MAP_FILE]["h"] == 20, "back to 20x20 in the file")
	# a new map (no entry): the entry is created in V1 shape
	t.check(l.select_map_file("Forest", "Mana Tree.jpg") and l.width_spin.value == 20 and l.height_spin.value == 14,
		"a map without entry or WxH: 20 columns, rows from the image aspect")
	l.height_spin.value = 15
	await t.create_timer(LauncherUI.DIMS_SAVE_DELAY + 0.3).timeout
	var mana: Dictionary = _adv()["maps"]["Mana Tree.jpg"]
	t.check(mana.keys() == ["w", "h", "scale", "scan_data"] and mana["w"] == 20 and mana["h"] == 15 and mana["scale"] == 1.0
		and mana["scan_data"]["v2_grid"]["cols"] == 20 and mana["scan_data"]["v2_grid"]["rows"] == 15,
		"new entry in V1 key order (w, h, scale, scan_data) with the DM grid inside scan_data")
	# animated maps
	t.check(l.select_map_path(lib.path_join("Cave/Clip.mp4")) and l.map_tab.detail.native_px == Vector2(795, 555),
		"a video map without header info falls back to its poster's size")
	await _wait_idle(l)
	t.check(l.map_tab.detail.preview.texture != null, "the poster is the preview")
	# filters
	l.map_tab.search.text = "lake"
	l.map_tab.search.text_changed.emit("lake")
	var shown := 0
	for k: Variant in l.map_tab.cards:
		if (l.map_tab.cards[k] as LibraryCard).visible:
			shown += 1
	t.check(shown == 1 and l.map_tab.count_label.text == "1 map", "search filters the cards without rebuilding them")
	l.map_tab.search.text = ""
	l.map_tab.search.text_changed.emit("")
	for i in l.category_option.item_count:
		if l.category_option.get_item_text(i) == "Coast":
			l.category_option.select(i)
			l.category_option.item_selected.emit(i)
	shown = 0
	for k: Variant in l.map_tab.cards:
		if (l.map_tab.cards[k] as LibraryCard).visible:
			shown += 1
	t.check(shown == 2, "the category filter shows Coast's 2 maps")
	# reopening restores the last selection
	l.select_map_file("Forest", MAP_FILE)
	var l2 := _open()
	t.check(l2.selected_map != null and l2.selected_map.filename == MAP_FILE, "a reopened launcher re-selects the last map")


func _test_roster_rows() -> void:
	t.section("encounter rows: V1 tokens/player_sprites, autosaved, edited in place")
	var l := _open()
	l.select_map_file("Forest", MAP_FILE)
	t.check(l.roster.size() == 9 and l.encounter_tab.rows_box.get_child_count() >= 11, "9 rows shown (4 monsters + 5 party) under their headings")
	t.check(l.launch_btn.text.contains("9 saved + 0 new"), "launch button: " + l.launch_btn.text)
	(l.monster_tab.cards["Goblin.png"] as LibraryCard).pressed.emit()
	t.check(l.roster.size() == 10 and l.roster[4]["file"] == "Goblin.png" and l.launch_btn.text.contains("9 saved + 1 new"),
		"a monster card adds a row before the party and counts as new")
	t.check((l.monster_tab.cards["Goblin.png"] as LibraryCard)._mark != null, "the card is marked as in the encounter")
	await t.create_timer(LauncherUI.ROSTER_SAVE_DELAY + 0.4).timeout
	var adv := _adv()
	t.check(adv["tokens"]["Goblin.png"] == {"count": 1, "size": 100, "name": "Goblin", "hp": 10, "ac": 10, "is_player": false},
		"autosaved into map_library/config.json tokens{} in V1 format")
	t.check(adv["maps"].size() >= 44 and (adv["creatures"] as Array).size() == 9, "maps and creatures of the adventure file untouched")
	# Qty edit in place: same row node, no rebuild
	var row_node: RosterRow = null
	for c in l.encounter_tab.rows_box.get_children():
		if c is RosterRow and c.row["file"] == "Goblin.png":
			row_node = c
	t.check(row_node != null, "the Goblin row widget exists")
	row_node.qty_spin.value = 4
	await _frames(1)
	t.check(is_instance_valid(row_node) and row_node.get_parent() == l.encounter_tab.rows_box and l.roster[4]["count"] == 4
		and l.launch_btn.text.contains("+ 4 new"), "Qty edits update the model and label without rebuilding the row")
	row_node.name_edit.text = "Gobbo"
	row_node.name_edit.text_changed.emit("Gobbo")
	await t.create_timer(LauncherUI.ROSTER_SAVE_DELAY + 0.4).timeout
	t.check(_adv()["tokens"]["Goblin.png"]["count"] == 4 and _adv()["tokens"]["Goblin.png"]["name"] == "Gobbo", "edits are autosaved")
	(l.monster_tab.cards["Goblin.png"] as LibraryCard).pressed.emit() # second library click: Qty + 1, no rebuild
	t.check(is_instance_valid(row_node) and row_node.get_parent() == l.encounter_tab.rows_box and row_node.qty_spin.value == 5
		and l.roster[4]["count"] == 5, "a second library click raises the Qty shown by the same row widget")
	# saved rows: Qty cannot go below the saved count
	var beholder_node: RosterRow = null
	for c in l.encounter_tab.rows_box.get_children():
		if c is RosterRow and c.row["file"] == "Beholder.png":
			beholder_node = c
	t.check(beholder_node.qty_spin.min_value == 1 and beholder_node.saved_label.text == "1 saved", "a saved token row shows '1 saved' and Qty >= 1")
	# party: duplicates refused, familiar option
	t.check(l.party_tab.cards.has("Elf_Cleric.png") and not l.party_tab.cards.has("Human_Fighter.png"),
		"the Party tab shows the party only, not every sprite")
	(l.sprite_library.cards["Elf_Cleric.png"] as LibraryCard).pressed.emit()
	t.check(l.roster.size() == 10 and l.status_label.text.contains("already in the party"), "a PC already in the party is not added twice")
	(l.sprite_library.cards["Human_Fighter.png"] as LibraryCard).pressed.emit()
	t.check(l.roster.size() == 11 and l.roster[10]["kind"] == "party" and l.roster[10]["name"] == "Human Fighter", "a new party member is appended")
	t.check(l.party_tab.cards.has("Human_Fighter.png"), "and shows on the Party tab")
	await t.create_timer(LauncherUI.ROSTER_SAVE_DELAY + 0.4).timeout
	t.check(_adv()["player_sprites"]["Human_Fighter.png"] == {"enabled": true, "name": "Human Fighter", "level": 1, "hp": 20, "ac": 12, "size": 100, "familiar": ""},
		"party rows are saved in V1 player_sprites format")
	# delete one row through its ✕: only that row goes (adding rebuilt the widgets, so re-fetch)
	var fighter_node: RosterRow = null
	beholder_node = null
	for c in l.encounter_tab.rows_box.get_children():
		if c is RosterRow and c.row["file"] == "Human_Fighter.png":
			fighter_node = c
		if c is RosterRow and c.row["file"] == "Beholder.png":
			beholder_node = c
	fighter_node.removed.emit(fighter_node.row)
	await _frames(1)
	t.check(l.roster.size() == 10 and not l.roster_model.has_party_member("Human_Fighter.png") and is_instance_valid(beholder_node)
		and beholder_node.get_parent() == l.encounter_tab.rows_box, "✕ removes exactly that row; the other widgets stay")
	await t.create_timer(LauncherUI.ROSTER_SAVE_DELAY + 0.4).timeout
	t.check(not _adv()["player_sprites"].has("Human_Fighter.png"), "the removed party row is gone from the file")
	l.clear_btn.pressed.emit()
	t.check(l.roster.is_empty() and l.roster_empty_lbl.visible and l.roster_empty_lbl.text.contains("open as they are")
		and l.launch_btn.text.contains("9 saved + 0 new"), "Clear rows: no rows, the saved creatures stay")
	await t.create_timer(LauncherUI.ROSTER_SAVE_DELAY + 0.4).timeout
	t.check(_adv()["tokens"] == {} and _adv()["player_sprites"] == {}, "cleared rows are saved as empty sections")
	# put the fixture rows back for the launch checks
	t.copy_file(t.fixture_file("map_library/config.json"), adv_cfg)


func _test_remove_monsters() -> void:
	t.section("removing monsters: right-click in the Monsters tab, ✕ on a row with saved creatures")
	var fixture: String = t.read_text(forest_cfg)
	var l := _open()
	l.select_map_file("Forest", MAP_FILE)
	var goblin := l.scanner.find_token("Goblin.png")
	var card := l.monster_tab.cards["Goblin.png"] as LibraryCard
	card.pressed.emit()
	card.pressed.emit()
	t.check(int(l.roster_model.find_row("Goblin.png", "token")["count"]) == 2, "two clicks: Qty 2")
	var rmb := InputEventMouseButton.new()
	rmb.button_index = MOUSE_BUTTON_RIGHT
	rmb.pressed = true
	card.gui_input.emit(rmb)
	t.check(int(l.roster_model.find_row("Goblin.png", "token")["count"]) == 1, "right-click: Qty 1")
	l._remove_monster(goblin)
	t.check(l.roster_model.find_row("Goblin.png", "token").is_empty() and card._mark == null, "...then the row goes")
	var beholder := l.roster_model.find_row("Beholder.png", "token")
	var n_saved := l.roster_model.saved_with(str(beholder["token_path"])).size()
	t.check(n_saved == 1 and int(beholder["count"]) == 1, "the Beholder is saved on the map")
	l._remove_monster(l.scanner.find_token("Beholder.png"))
	await _frames(2)
	t.check(l._confirm != null and l._confirm.visible and l._confirm.dialog_text.contains("Remove one from the map"),
		"a saved one is only removed after asking")
	t.check(int(l.roster_model.find_row("Beholder.png", "token")["count"]) == 1, "...nothing changed yet")
	l._confirm.confirmed.emit()
	await _frames(1)
	var cfg: Dictionary = _saved()
	var left: Array = (cfg["creatures"] as Array).filter(func(c: Dictionary) -> bool: return str(c["name"]) == "Beholder")
	t.check(left.is_empty() and (cfg["creatures"] as Array).size() == 8, "removed from config.json, the others kept")
	t.check(ConfigManager.last_backup.get_file().begins_with("config.json.bak-"), "a backup was written first")
	t.check(l.roster_model.saved_with(str(beholder["token_path"])).is_empty(), "the launcher shows it gone")
	t.check(l.roster_model.find_row("Beholder.png", "token").is_empty() and l.roster_model.new_count() == 0,
		"its Qty 1 row goes too: the launch does not bring it back")
	var cultist := l.roster_model.find_row("Cultist.png", "token")
	var node: RosterRow = null
	for n: Node in l.encounter_tab.rows_box.get_children():
		if n is RosterRow and (n as RosterRow).row == cultist:
			node = n
	node.removed.emit(cultist)
	await _frames(2)
	t.check(l.roster_model.find_row("Cultist.png", "token").is_empty() and l._confirm.visible
		and l._confirm.dialog_text.contains("still saved on the map"), "✕ on a row with a saved Cultist asks about the map")
	l._confirm.hide()
	await _frames(1)
	t.check((_saved()["creatures"] as Array).size() == 8, "declined: the saved Cultist stays")
	_close() # flushes the rows first
	t.write_text(forest_cfg, fixture)
	t.copy_file(t.fixture_file("map_library/config.json"), adv_cfg)


func _test_removed_on_table() -> void:
	t.section("a monster removed on the table stays gone: its row's Qty follows")
	var fixture: String = t.read_text(forest_cfg)
	var l := _open()
	l.select_map_file("Forest", MAP_FILE)
	l._clear_rows()
	l._add_monster(l.scanner.find_token("Goblin.png"))
	l._add_monster(l.scanner.find_token("Goblin.png"))
	t.check(l._prepare_session() == OK, "launch with Goblin Qty 2")
	var goblins := func() -> Array:
		return S.encounter.creatures.filter(func(c: CreatureState) -> bool: return c.token_path.get_file() == "Goblin.png")
	var first: Array = goblins.call()
	t.check(first.size() == 2, "two goblins on the table")
	S.encounter.remove_creature((first[0] as CreatureState).id)
	t.check(int(_adv()["tokens"]["Goblin.png"]["count"]) == 1, "removing one lowers the row to Qty 1")
	S.end_encounter()
	l = _open()
	l.select_map_file("Forest", MAP_FILE)
	t.check(int(l.roster_model.find_row("Goblin.png", "token")["count"]) == 1 and l.roster_model.new_count() == 0,
		"the launcher adds nothing new: " + l.launch_btn.text)
	t.check(l._prepare_session() == OK and goblins.call().size() == 1, "relaunch: the removed goblin stays gone")
	S.encounter.remove_creature((goblins.call()[0] as CreatureState).id)
	S.end_encounter()
	var entry: Dictionary = _adv()["tokens"]["Goblin.png"]
	t.check(int(entry["count"]) == 0, "the last one removed: Qty 0 (a hidden row, settings kept)")
	l = _open()
	l.select_map_file("Forest", MAP_FILE)
	t.check(l.roster_model.find_row("Goblin.png", "token").is_empty() and l.roster_model.new_count() == 0
		and l._prepare_session() == OK and goblins.call().is_empty(), "no goblin comes back")
	S.end_encounter()
	l = _open()
	l.select_map_file("Forest", MAP_FILE)
	l._add_party_member(l.scanner.find_token("Artificer.png", "player"))
	l._save_roster()
	t.check(l._prepare_session() == OK, "launch with the Artificer as a party row")
	var pcs: Array = S.encounter.creatures.filter(func(c: CreatureState) -> bool: return c.token_path.get_file() == "Artificer.png")
	t.check(pcs.size() == 1, "the party's Artificer is on the table")
	for c: CreatureState in pcs:
		S.encounter.remove_creature(c.id)
	S.end_encounter()
	var sprites: Dictionary = _adv().get("player_sprites", {})
	t.check(sprites.has("Artificer.png") and not bool(sprites["Artificer.png"].get("enabled", true)),
		"removing a PC unticks its party row")
	l = _open()
	l.select_map_file("Forest", MAP_FILE)
	t.check(l._prepare_session() == OK and S.encounter.creatures.filter(func(c: CreatureState) -> bool:
		return c.token_path.get_file() == "Artificer.png").is_empty(), "relaunch: the removed PC stays gone")
	S.end_encounter()
	_close()
	t.write_text(forest_cfg, fixture)
	t.copy_file(t.fixture_file("map_library/config.json"), adv_cfg)


func _test_launch_semantics() -> void:
	t.section("launch semantics: rows only add or reuse; Start fresh removes with a backup")
	var l := _open()
	l.select_map_file("Forest", MAP_FILE)
	var before := ConfigManager.load_encounter(forest_cfg.get_base_dir())
	var md5 := FileAccess.get_md5(forest_cfg)
	t.check(l._prepare_session() == OK and not S.is_dirty() and S.encounter.creatures.size() == before.creatures.size(),
		"unchanged rows: everyone kept, nothing dirty")
	var kept := true
	for c in before.creatures:
		var now: CreatureState = S.encounter.get_creature(c.id)
		kept = kept and now != null and now.hp == c.hp and now.hp_max == c.hp_max and now.conditions == c.conditions \
			and now.token_scale == c.token_scale and now.position == c.position
	t.check(kept, "ids, HP/max, conditions, sizes and positions preserved")
	S.end_encounter()
	t.check(FileAccess.get_md5(forest_cfg) == md5, "config.json untouched")
	# Qty 2 on Cultist, Beholder row removed, a PC size picked
	l = _open()
	l.select_map_file("Forest", MAP_FILE)
	var cultist := l.roster_model.find_row("Cultist.png", "token")
	cultist["count"] = 2
	l.roster_model.remove_row(l.roster_model.find_row("Beholder.png", "token"))
	var artificer := l.roster_model.find_row("Artificer.png", "party")
	artificer["size"] = 200
	artificer["size_set"] = true
	l._refresh_roster_ui()
	t.check(l.launch_btn.text.contains("9 saved + 1 new"), "one new copy counted: " + l.launch_btn.text)
	var beholder_id := ""
	for c in before.creatures:
		if c.name == "Beholder":
			beholder_id = c.id
	t.check(l._prepare_session() == OK, "launch")
	var enc: EncounterState = S.encounter
	t.check(enc.get_creature(beholder_id) != null, "a removed row keeps its saved creature")
	var cultists := enc.creatures.filter(func(c: CreatureState) -> bool: return c.name.begins_with("Cultist"))
	t.check(cultists.size() == 2 and cultists[1].name == "Cultist 2" and cultists[1].hp == 10 and cultists[1].token_scale == cultists[0].token_scale,
		"Qty 2 adds 'Cultist 2' with the row's HP and the saved copy's size")
	var art: CreatureState = null
	for c in enc.creatures:
		if c.name == "Artificer":
			art = c
	t.check(art != null and is_equal_approx(art.token_scale, 2.0), "a size picked in the launcher applies to the saved PC")
	t.check(enc.creatures.size() == before.creatures.size() + 1 and S.is_dirty(), "10 creatures, pending autosave")
	S.end_encounter()
	t.check((_saved()["creatures"] as Array).size() == 10, "saved on close")
	# Start fresh: confirmed removal with a backup
	l = _open()
	l.select_map_file("Forest", MAP_FILE)
	t.check(not l.fresh_btn.disabled and l.fresh_btn.text.contains("remove 10 saved"), "Start fresh names the count: " + l.fresh_btn.text)
	l._confirm_start_fresh()
	await _frames(2)
	t.check(l._confirm != null and l._confirm.visible and l._confirm.dialog_text.contains("Cultist 2"), "the confirmation lists the names")
	t.check(l._confirm.dialog_autowrap and l._confirm.get_label().custom_minimum_size.x >= 500 and l._confirm.size.x <= 1000,
		"long confirmation texts wrap inside the window (%s)" % l._confirm.size)
	l._confirm.hide()
	l.roster_model.clear()
	l.roster_model.add_token(l.scanner.find_token("Goblin.png"))
	l.roster_model.find_row("Goblin.png", "token")["count"] = 2
	l._refresh_roster_ui()
	var scene_before: Node = t.current_scene
	l._start_fresh()
	await _frames(3)
	var fresh: EncounterState = S.encounter
	t.check(fresh != null and fresh.creatures.size() == 2 and fresh.creatures[0].name == "Goblin 1" and fresh.get_creature(beholder_id) == null,
		"Start fresh: saved creatures removed, rows created as new")
	t.check(S.last_backup.get_file().begins_with("config.json.bak-") and (JsonCodec.parse(t.read_text(S.last_backup))["data"]["creatures"] as Array).size() == 10,
		"a rolling backup with the 10 removed creatures was written first")
	t.check(t.current_scene != scene_before, "the 2D table opened")
	S.goto_launcher()
	await _frames(3)
	t.check((_saved()["creatures"] as Array).size() == 2, "the fresh encounter is saved")
	t.current_scene.queue_free()
	await _frames(1)
	# restore: an emergency copy is offered and restored with a backup
	l = _open()
	l.select_map_file("Forest", MAP_FILE)
	t.check(not l.restore_btn.visible, "no recovery file: no Restore button")
	var rec_cfg: Dictionary = _saved().duplicate(true)
	(rec_cfg["creatures"] as Array).append(CreatureState.create("Recovered Orc", 3, 3).to_dict())
	var rec_path := RecoveryStore.write(forest_cfg.get_base_dir(), rec_cfg, {"map_path": l.selected_map.path, "error": "test"})
	l._refresh_roster_ui()
	t.check(rec_path != "" and l.restore_btn.visible, "a recovery file makes the Restore button appear")
	l._restore_recovery(rec_path, forest_cfg.get_base_dir())
	var names := (_saved()["creatures"] as Array).map(func(c: Dictionary) -> String: return str(c["name"]))
	t.check(names.has("Recovered Orc") and not FileAccess.file_exists(rec_path) and l.saved_count == 3 and not l.restore_btn.visible,
		"restored, recovery file removed, roster re-read (%d saved)" % l.saved_count)
	# a corrupt adventure config is reported and never overwritten by the row autosave
	var base2 := Fixture.build(t, "launcher_ui_corrupt", false)
	var broken := base2.path_join("map_library/config.json")
	t.write_text(broken, "{ broken")
	ConfigManager.base_dir_override = base2
	l = _open()
	t.check(l.scanner.adventure_error != "" and l.status_label.text.contains("cannot be read"), "a corrupt adventure config is reported")
	l.roster_model.add_token(l.scanner.find_token("Goblin.png"))
	l._on_roster_edited()
	await t.create_timer(LauncherUI.ROSTER_SAVE_DELAY + 0.4).timeout
	t.check(t.read_text(broken) == "{ broken" and l.status_label.text.contains("not saved"), "rows are never written over an unreadable file")
	ConfigManager.base_dir_override = base


func _test_pending_edits() -> void:
	t.section("edits that are still pending when the map changes, the library is rescanned or a row has no image")
	_reset_forest()
	var l := _open()
	l.select_map_file("Forest", MAP_FILE)
	l.width_spin.value = 25
	l.select_map_file("Forest", "Mana Tree.jpg") # before the save delay
	await t.create_timer(LauncherUI.DIMS_SAVE_DELAY + 0.4).timeout
	var adv := _adv()
	t.check(int(adv["maps"][MAP_FILE]["w"]) == 25, "a Cols edit is saved for the map it was made on (w=%s)" % str(adv["maps"][MAP_FILE]["w"]))
	t.check(not adv["maps"].has("Mana Tree.jpg"), "merely selecting a map writes no entry for it")
	t.check(l.map_tab.cards[l.selected_map.path]._sub.text.ends_with("20×14"), "a map without entry shows the header-derived rows on its card")
	t.copy_file(t.fixture_file("map_library/config.json"), adv_cfg)
	# a row added just before a rescan (or the Animate dialog's import) is kept and saved
	l = _open()
	l.select_map_file("Forest", MAP_FILE)
	(l.monster_tab.cards["Goblin.png"] as LibraryCard).pressed.emit()
	l.rescan()
	await _frames(2)
	t.check(not l.roster_model.find_row("Goblin.png", "token").is_empty() and _adv()["tokens"].has("Goblin.png"),
		"a pending row edit survives a rescan and is in the file")
	t.check(l.selected_map != null and l.selected_map.filename == MAP_FILE and (l.map_tab.cards[l.selected_map.path] as LibraryCard).button_pressed,
		"the selection survives the rescan")
	# a random dungeon: written to map_library/Generated, rescanned and selected, its grid saved
	l = _open()
	var made := l.generate_dungeon(42, Vector2i(24, 18))
	t.check(made.ends_with("Generated/Dungeon 42 - 24x18.png") and FileAccess.file_exists(made), "🏰 New random dungeon writes a level")
	t.check(l.selected_map != null and l.selected_map.filename == "Dungeon 42 - 24x18.png" and l.selected_map.category == "Generated",
		"...and selects it")
	t.check(not LevelMap.layout_of(_adv()["maps"].get("Dungeon 42 - 24x18.png", {})).is_empty(), "...with its 3D layout")
	var lv_layout := LevelMap.layout_of(_adv()["maps"].get("Dungeon 42 - 24x18.png", {}))
	t.check(l._prepare_session() == OK, "a generated level launches")
	var on_wall := 0
	for c in S.encounter.creatures:
		on_wall += 1 if S.encounter.has_wall(c.position) else 0
	t.check(on_wall == 0 and S.encounter.creatures.size() > 0 and not (lv_layout["party_cells"] as Array).is_empty(), "nobody starts inside the rock (%d creatures)" % S.encounter.creatures.size())
	S.end_encounter(true)
	DirAccess.remove_absolute(made)
	t.copy_file(t.fixture_file("map_library/config.json"), adv_cfg)
	t.copy_file(t.fixture_file("map_library/config.json"), adv_cfg)
	# familiars are launched, so they count as new
	l = _open()
	l.select_map_file("Forest", MAP_FILE)
	l.roster_model.find_row("Artificer.png", "party")["familiar"] = base.path_join("summon_tokens/Owl_Familiar.png")
	l._refresh_roster_ui()
	t.check(l.launch_btn.text.contains("9 saved + 1 new"), "a familiar counts as one new creature: " + l.launch_btn.text)
	t.check(l._prepare_session() == OK and S.encounter.creatures.size() == 10 and S.encounter.creatures[9].summoned_by != "",
		"launch creates the familiar linked to its owner")
	S.end_encounter(true)
	# saved creature names are shown literally, whatever characters they hold
	var cfg: Dictionary = _saved()
	(cfg["creatures"] as Array).append(CreatureState.create("[b]Evil[/b] [color=red]X", 3, 3).to_dict())
	ConfigManager.write_json_atomic(forest_cfg, cfg)
	l = _open()
	l.select_map_file("Forest", MAP_FILE)
	var shown := l.encounter_tab.saved_text.get_parsed_text()
	t.check(shown.contains("[b]Evil[/b] [color=red]X"), "brackets in a creature name are not read as markup: " + shown.right(60))
	_reset_forest()
	# a row without an image is reported once, not on every keystroke
	adv = _adv()
	adv["tokens"]["Ghost.png"] = {"count": 1, "size": 100, "name": "Ghost", "hp": 10, "ac": 10, "is_player": false}
	ConfigManager.write_json_atomic(adv_cfg, adv)
	l = _open()
	l.select_map_file("Forest", MAP_FILE)
	t.check(l.status_label.text.contains("without a token image"), "a row without an image is reported: " + l.status_label.text)
	l.show_status("hello", &"success")
	var row_node: RosterRow = null
	for c in l.encounter_tab.rows_box.get_children():
		if c is RosterRow and c.row["file"] == "Beholder.png":
			row_node = c
	row_node.name_edit.text_changed.emit("Beh")
	t.check(l.status_label.text == "hello", "typing in another row keeps the current status (%s)" % l.status_label.text)
	t.copy_file(t.fixture_file("map_library/config.json"), adv_cfg)


func _test_video_notes() -> void:
	t.section("video maps: conversion started on selection, ffmpeg missing is explained")
	var media: MediaService = t.root.get_node("Media")
	var l := _open()
	var clip := lib.path_join("Cave/Clip.mp4")
	l.select_map_path(clip)
	t.check(l._prewarmed_video == clip and (not media.has_ffmpeg() or media.is_transcoding(clip)),
		"selecting a video map starts its Theora conversion")
	l.select_map_file("Forest", MAP_FILE)
	t.check(l._prewarmed_video == "", "selecting a still map abandons it")
	var old_path: String = media.ffmpeg_path
	media.ffmpeg_path = "/nonexistent/ffmpeg"
	media.detect_tools()
	await _wait_tools(media)
	l.select_map_path(clip)
	t.check(l.map_tab.detail._notes.visible and l.map_tab.detail._notes.text.contains("ffmpeg"),
		"without ffmpeg the detail panel says so: " + l.map_tab.detail._notes.text.substr(0, 60))
	media.ffmpeg_path = old_path
	media.detect_tools()
	await _wait_tools(media)
	t.check(not l.map_tab.detail._notes.text.contains("ffmpeg"), "the note goes away once the tools are found again")


func _wait_tools(media: MediaService) -> void:
	var t0 := Time.get_ticks_msec()
	while not media.is_tools_ready() and Time.get_ticks_msec() - t0 < 15000: # process spawns crawl when the suite runs in parallel
		await t.process_frame


func _test_animate_and_misc() -> void:
	t.section("Animate button")
	S.set_setting("launcher_last_map", "")
	S.set_setting("last_map_path", "")
	var l := _open()
	t.check(l.map_tab.detail.animate_btn.disabled, "Animate is disabled without a map")
	l.select_map_file("Forest", MAP_FILE)
	t.check(not l.map_tab.detail.animate_btn.disabled and l.animate_dialog == null, "enabled once a map is selected; the dialog is built on demand")
	Mock.offline()
	l.map_tab.detail.animate_btn.pressed.emit()
	await _frames(2)
	t.check(l.animate_dialog != null and l.animate_dialog.visible and l.animate_dialog.get_map_path() == l.selected_map.path,
		"pressing it opens AnimateMapDialog for the selected map")
	var veo_url: String = l.animate_dialog.pipeline.get_client().base_url if l.animate_dialog != null else ""
	t.check(l.animate_dialog != null and l.animate_dialog.veo_tab.get_block_reason() == "Add your Gemini API key first (🔑 API key in the launcher)."
		and GeminiHttp.refusal(veo_url) == "" and veo_url.begins_with("http://127.0.0.1:"),
		"its Veo tab asks Google for nothing: no API key, a local address (%s)" % veo_url)
	t.check(l.animate_dialog.get_grid() == Vector2i(20, 20), "the dialog gets the launcher's Cols/Rows (%s)" % l.animate_dialog.get_grid())
	t.check(l.animate_dialog.project_root == base, "the dialog resolves the adventure config under the sandbox root")
	l.animate_dialog.hide()
	# a generated map: rescan + select it
	var new_map := lib.path_join("Forest/Witchs Herbgarden - 32x22 (animated).mp4")
	Fixture.write_bytes(new_map, Fixture.fake_mp4())
	t.copy_file(t.fixture_file("map_library/Forest/" + MAP_FILE), lib.path_join("Forest/Witchs Herbgarden - 32x22 (animated).poster.jpg"))
	ConfigManager.set_map_entry(lib, new_map.get_file(), {"w": 20, "h": 20}, {"scale": 1.0, "scan_data": {}})
	l.animate_dialog.map_generated.emit(new_map)
	await _frames(2)
	t.check(l.selected_map != null and l.selected_map.path == new_map and l.selected_map.is_video and l.map_tab.cards.has(new_map),
		"map_generated: the library is rescanned and the new map selected")
	t.check(l.width_spin.value == 20 and l.height_spin.value == 20 and l.tab_container.current_tab == 0, "its grid entry is used; the Maps tab is shown")


## Any character can show another's token (also an AI token with its 3D figure) as its own copy.
func _test_sprite_copy(l: LauncherUI) -> void:
	t.section("characters: another character's token as its own copy")
	var fid := str(CharacterStore.find_by_sprite("Human_Fighter.png", CharacterStore.list())["id"])
	var oid := ""
	for r in CharacterStore.list():
		if str(r["id"]) != fid and str(r.get("sprite", "")) != "Elf_Cleric.png":
			oid = str(r["id"])
	var rigged := base.path_join("_figures_rigged/player_sprites")
	DirAccess.make_dir_recursive_absolute(rigged)
	FileAccess.open(rigged.path_join("Human_Fighter.glb"), FileAccess.WRITE).store_string("mini")
	l.open_character_editor(oid)
	await _frames(2)
	var d := l.character_dialog
	d.picker.token_selected.emit(base.path_join("player_sprites/Human_Fighter.png"))
	t.check(d.copy_check.visible and d.validate().contains("Use a copy"), "Mira's sprite: refused, a copy offered")
	d.copy_check.button_pressed = true
	t.check(d.validate() == "" and d.sprite_label.text.contains("a copy of Mira's"), "a copy is fine")
	d.get_ok_button().pressed.emit()
	await _frames(2)
	var rec: Dictionary = CharacterStore.load_record(oid)["data"]
	var file := str(rec.get("sprite", ""))
	t.check(PortraitFiles.is_token_file(file) and FileAccess.file_exists(base.path_join("player_sprites").path_join(file)),
		"saved with its own pc_ file (%s)" % file)
	t.check(FileAccess.get_file_as_string(rigged.path_join(file.get_basename() + ".glb")) == "mini", "and the 3D figure came along")
	t.check(not rec.has("portrait"), "a library sprite's copy is no AI token")


func _test_characters() -> void:
	t.section("characters: adopt the party, edit the basics; the party rows and the launch follow")
	_reset_forest()
	t.copy_file(t.fixture_file("map_library/config.json"), adv_cfg)
	var l := _open()
	l.select_map_file("Forest", MAP_FILE)
	var tab := l.characters_tab
	t.check(l.characters.is_empty() and tab.empty_lbl.visible and not tab.adopt_btn.disabled and tab.adopt_btn.text.contains("(5)"),
		"no characters yet: the tab offers to adopt the 5 party rows")
	l._confirm_adopt()
	t.check(l._confirm != null and l._confirm.visible and l._confirm.dialog_text.contains("Elf_Cleric3.png")
		and l._confirm.dialog_text.contains("git-ignored"), "the confirmation lists the rows and where the files go")
	l._confirm.confirmed.emit()
	l._confirm.hide()
	t.check(l.characters.size() == 5 and tab.tree.get_root().get_child_count() == 5 and tab.adopt_btn.disabled,
		"5 characters listed; nothing left to adopt")
	var first := tab.tree.get_root().get_child(2)
	t.check(first.get_text(0) == "Elf Cleric" and first.get_text(2) == "Cleric 1" and first.get_text(3) == "2024 (SRD 5.2.1)"
		and first.get_text(4) == "Elf_Cleric.png", "a row: name, class and level, rules, sprite (same names in sprite order)")
	var row: Dictionary = l.roster_model.find_row("Elf_Cleric2.png", "party")
	var node: RosterRow = null
	for c in l.encounter_tab.rows_box.get_children():
		if c is RosterRow and c.row == row:
			node = c
	t.check(row.has("character_id") and node != null and not node.name_edit.editable and not node._hp_spin.editable,
		"the party rows show their characters read-only")
	var mira: Dictionary = CharacterStore.find_by_sprite("Elf_Cleric2.png", l.characters)
	l.open_character_editor(str(mira["id"]))
	await _frames(2)
	var d := l.character_dialog
	t.check(d != null and d.visible and d.name_edit.text == "Elf Cleric" and d.hp_spin.value == 20 and not d.hp_auto.button_pressed
		and d.ac_spin.value == 12, "Edit… opens the basics: name, entered HP 20 and AC 12")
	d.picker.token_selected.emit(base.path_join("player_sprites/Elf_Cleric3.png"))
	t.check(d.validate().contains("Elf_Cleric3.png") and d.validate().contains("own"), "another character's sprite is refused")
	d.name_edit.text = "Mira"
	d.player_edit.text = "Ana"
	d.ac_spin.value = 15
	d.picker.token_selected.emit(base.path_join("player_sprites/Human_Fighter.png"))
	d.get_ok_button().pressed.emit()
	await _frames(2)
	var rec: Dictionary = CharacterStore.load_record(str(mira["id"]))["data"]
	t.check(rec["name"] == "Mira" and rec["player"] == "Ana" and rec["overrides"]["ac"] == 15 and rec["sprite"] == "Human_Fighter.png"
		and rec["sprite_aliases"] == ["Elf_Cleric2.png"], "saved: name, player, AC, the new sprite (the old one remembered)")
	t.check(ConfigManager.list_backups(CharacterStore.path_for(str(mira["id"]))).size() == 1, "a backup was taken first")
	var moved: Dictionary = l.roster_model.find_row("Human_Fighter.png", "party")
	t.check(l.roster_model.find_row("Elf_Cleric2.png", "party").is_empty() and moved.get("name") == "Mira" and moved.get("ac") == 15,
		"the party row moved to the new sprite with the character's values")
	t.check(int(moved.get("saved", 0)) == 1 and l.launch_btn.text.ends_with("(9 saved + 0 new)"),
		"its creature on the old sprite counts as saved: nothing new (%s)" % l.launch_btn.text)
	l._flush_pending_saves()
	var rows: Dictionary = _adv()["player_sprites"]
	t.check(not rows.has("Elf_Cleric2.png") and rows.has("Human_Fighter.png") and rows["Human_Fighter.png"]["name"] == "Mira"
		and (rows["Human_Fighter.png"] as Dictionary).keys() == ["enabled", "name", "level", "hp", "ac", "size", "familiar"],
		"V1's player_sprites: keyed by the new sprite, V1's 7 keys, the character's name")
	var went := []
	t.check(l._prepare_session() == OK, "launch")
	var enc: EncounterState = S.encounter
	var pc: CreatureState = null
	for c in enc.creatures:
		if S.characters.character_of(c.id) == str(mira["id"]):
			pc = c
	t.check(enc.creatures.size() == 9 and pc != null and pc.name == "Mira" and pc.ac == 15 and pc.token_path.get_file() == "Human_Fighter.png",
		"the saved creature with the old sprite is Mira now (no duplicate), with the new token")
	l._go_after_character_edits(func() -> void: went.append(true))
	await _frames(2)
	var ask: CharacterEditsDialog = null
	for c in l.get_children():
		if c is CharacterEditsDialog:
			ask = c
	t.check(ask != null and ask.visible and went.is_empty() and ask.checks.size() == 1 and ask.checks[0].text.contains("Max HP: 20 → 15")
		and ask.checks[0].button_pressed, "the Forest Elf Cleric's own max HP is asked before the table opens (ticked: take it over)")
	var ec_id := str(CharacterStore.find_by_sprite("Elf_Cleric.png", CharacterStore.list())["id"])
	ask.checks[0].button_pressed = false
	t.check(ask.answers() == {ec_id: {"hp_max": false}} and ask.answers(true) == {ec_id: {"hp_max": true}},
		"each line's tick is its answer")
	ask.checks[0].button_pressed = true
	ask.get_ok_button().pressed.emit()
	await _frames(2)
	var ec := CharacterStore.find_by_sprite("Elf_Cleric.png", CharacterStore.list())
	t.check(went.size() == 1 and int(ec["overrides"]["hp_max"]) == 15 and S.pending_character_edits().is_empty(),
		"taken over: the character's max HP is 15, then the table opens")
	S.end_encounter()
	await _test_sprite_copy(l)
	_close()
	SafeFiles.remove_tree(base.path_join(CharacterStore.FOLDER), true)
	_reset_forest()
	t.copy_file(t.fixture_file("map_library/config.json"), adv_cfg)
