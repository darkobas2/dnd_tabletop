extends RefCounted

## The work of tools/capture/campaign_shots.gd: builds user://campaign_fixture (token folders linked read-only, a "map
## pack" folder of library map copies with a gridded twin, the campaign imported from it, four characters, encounters
## cleared / in progress / ready / unvisited) and points ConfigManager and the Session settings at it while capturing.

const FIXTURE := "user://campaign_fixture"
const EMPTY_FIXTURE := "user://campaign_fixture_empty"
const TOKEN_DIRS: PackedStringArray = ["monster_tokens", "player_sprites", "summon_tokens"]
## Library maps posing as a bought map pack: [library file, pack file].
const PACK := [
	["Road/Swamp Trail - 44x32.jpg", "Chapter 1 - Goblin Trails/Map 1.1 - Goblin Ambush (Gridless).jpg"],
	["Road/Swamp Trail - 44x32.jpg", "Chapter 1 - Goblin Trails/Map 1.1 - Goblin Ambush (Player).jpg"],
	["Dungeon/Bone Pit of Xibalba - 22x16.jpg", "Chapter 1 - Goblin Trails/Map 1.2 - Crowfoot Hideout - 22x16.jpg"],
	["Dungeon/Ruins of Xibalba - 22x16.jpg", "Chapter 1 - Goblin Trails/Map 1.2 - Crowfoot Hideout (Night) - 22x16.jpg"],
	["Forest/Mushroom Village - 43x29.jpg", "Chapter 2 - Pebbleford/Map 2.1 - Pebbleford - 43x29.jpg"],
	["Castle/Isometric Jail - 33x25.jpg", "Chapter 2 - Pebbleford/Map 2.2 - Redthorn Hideout.jpg"],
	["Dungeon/Crystal Crypts.jpg", "Chapter 2 - Pebbleford/Map 2.3 - Tremont Manor Cellar.jpg"],
	["Forest/Mana Tree.jpg", "Chapter 3 - The Deep Wood/Map 3.1 - Old Oak Well.jpg"],
	["Coast/Driftwood Cove - 44x32.jpg", "Chapter 3 - The Deep Wood/Map 3.2 - Wyvern Rock - 44x32.jpg"],
]
const GRIDDED := ["Road/Swamp Trail - 44x32.jpg", 44, "Chapter 1 - Goblin Trails/Map 1.1 - Goblin Ambush (Gridded).jpg"]
const PARTY := [
	{"name": "Mira", "player": "Ana", "sprite": "Elf_Cleric2.png", "class": "cleric", "species": "elf", "ac": 18, "hp": 24},
	{"name": "Bran", "player": "Luka", "sprite": "Dwarf_Fighter.png", "class": "fighter", "species": "dwarf", "ac": 17, "hp": 31},
	{"name": "Pip", "player": "Nika", "sprite": "Gnome_Rogue.png", "class": "rogue", "species": "gnome", "ac": 14, "hp": 20},
	{"name": "Sel", "player": "Jan", "sprite": "Elf_Paladin.png", "class": "paladin", "species": "elf", "ac": 18, "hp": 28},
]

var tree: SceneTree
var session: Node
var out_dir := ""
var tag := ""
var fixture := ""
var source := ""
var campaign_dir := ""
var launcher: LauncherUI = null


func run(p_tree: SceneTree, shots: PackedStringArray, p_out_dir: String, p_tag: String) -> bool:
	tree = p_tree
	tag = p_tag
	session = tree.root.get_node("Session")
	out_dir = ConfigManager.absolute_path(p_out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var real_base := ConfigManager.get_base_dir()
	var prev_override := ConfigManager.base_dir_override
	var prev_settings: String = session.settings_path
	var ok := true
	if "empty" in shots:
		fixture = ConfigManager.absolute_path(EMPTY_FIXTURE)
		_reset_fixture(real_base)
		ConfigManager.base_dir_override = fixture
		session.load_settings(fixture.path_join("settings.cfg"))
		ok = await _launcher_shot("empty") and ok
	fixture = ConfigManager.absolute_path(FIXTURE)
	_reset_fixture(real_base)
	ConfigManager.base_dir_override = fixture
	session.load_settings(fixture.path_join("settings.cfg"))
	if not _make_pack(real_base) or not _make_campaign():
		ConfigManager.base_dir_override = prev_override
		session.load_settings(prev_settings)
		return false
	for shot in shots:
		match shot:
			"campaign":
				ok = await _launcher_shot(shot, "01 Goblin Trails/02 Crowfoot Hideout") and ok
			"todo":
				ok = await _launcher_shot(shot, "02 Pebbleford/02 Redthorn Hideout") and ok
			"import":
				ok = await _import_shot() and ok
			"grid":
				ok = await _grid_shot() and ok
			"end", "award":
				ok = await _end_shot(shot) and ok
			"new_campaign":
				ok = await _new_campaign_shot() and ok
			"table":
				ok = await _table_shot() and ok
	_close()
	session.end_encounter()
	ConfigManager.base_dir_override = prev_override
	session.load_settings(prev_settings)
	return ok


func _reset_fixture(real_base: String) -> void:
	for d in [CampaignStore.FOLDER, CharacterStore.FOLDER, "pack"]:
		_remove_tree(fixture.path_join(d))
	DirAccess.make_dir_recursive_absolute(fixture)
	var da := DirAccess.open(fixture)
	for d in TOKEN_DIRS:
		var link := fixture.path_join(d)
		if not DirAccess.dir_exists_absolute(link) and DirAccess.dir_exists_absolute(real_base.path_join(d)) and da != null:
			da.create_link(real_base.path_join(d), link)
	DirAccess.remove_absolute(fixture.path_join("settings.cfg"))


func _make_pack(real_base: String) -> bool:
	source = fixture.path_join("pack/WWR Map Pack")
	for p: Array in PACK:
		var src := real_base.path_join("map_library").path_join(p[0])
		var dst := source.path_join(p[1])
		DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
		if SafeFiles.copy_file(src, dst) != OK:
			push_error("campaign_shots: cannot copy " + src)
			return false
	var img := Image.load_from_file(real_base.path_join("map_library").path_join(GRIDDED[0]))
	if img == null or img.is_empty():
		return false
	var cell := float(img.get_width()) / float(GRIDDED[1])
	var line := Color(0.05, 0.05, 0.05)
	var x := 0.0
	while x < img.get_width():
		img.fill_rect(Rect2i(roundi(x), 0, 1, img.get_height()), line)
		x += cell
	var y := 0.0
	while y < img.get_height():
		img.fill_rect(Rect2i(0, roundi(y), img.get_width(), 1), line)
		y += cell
	img.save_jpg(source.path_join(GRIDDED[2]), 0.92)
	var icon := Image.create(64, 64, false, Image.FORMAT_RGB8)
	icon.fill(Color.DARK_RED)
	icon.save_png(source.path_join("cover.png"))
	return true


func _make_campaign() -> bool:
	var ids := []
	for p: Dictionary in PARTY:
		var rec := CharacterStore.create({"name": p["name"], "player": p["player"], "sprite": p["sprite"],
			"species": {"id": p["species"], "lineage": ""}, "classes": [{"id": p["class"], "subclass": "", "level": 3}],
			"overrides": {"ac": p["ac"], "speed": null, "hp_max": p["hp"], "hp_bonus_per_level": 0}})
		if rec.is_empty():
			push_error("campaign_shots: " + CharacterStore.last_error)
			return false
		ids.append(rec["id"])
	campaign_dir = CampaignStore.create_campaign({"title": "Witchwood Road", "code": "WWR", "ruleset": "srd-5.2.1",
		"advancement": "milestone", "source": {"kind": "map-pack", "product": ""}, "party": ids})
	if campaign_dir == "":
		push_error("campaign_shots: " + CampaignStore.last_error)
		return false
	var scan := CampaignImport.scan_folder(source)
	for g: Dictionary in scan["groups"]:
		var src := CampaignImport.detection_source(g)
		var cal := MapCalibration.detect_job(src["image"], src["px"], CampaignImport.hint_for(g), MapCalibration.cache_dir())
		if cal.get("source") == "detected":
			g["cal"] = cal
	var res := CampaignImport.run(campaign_dir, scan["groups"], {"kind": "map-pack", "code": "WWR"})
	if not res["ok"]:
		push_error("campaign_shots: import: " + str(res["error"]))
		return false
	var s := CampaignScanner.scan(campaign_dir)
	var ambush := CampaignScanner.find_encounter(s, "01 Goblin Trails/01 Goblin Ambush")
	var hideout := CampaignScanner.find_encounter(s, "01 Goblin Trails/02 Crowfoot Hideout")
	var pebbleford := CampaignScanner.find_encounter(s, "02 Pebbleford/01 Pebbleford")
	CampaignStore.update_encounter(str(ambush["path"]), {"xp": 200, "notes": "Four goblins hide in the brush; two dead horses block the trail.",
		"read_aloud": [{"title": "The trail", "text": "(your own words)"}],
		"creatures": [{"token": "Goblin.png", "name": "Goblin", "count": 4, "hp": 7, "ac": 15, "positions": [[20, 10], [22, 9], [25, 14], [27, 12]], "hidden": true}]})
	CampaignStore.update_encounter(str(hideout["path"]), {"xp": 450, "notes": "Kessk waits in the cave with his wolf Snarl.\nThe rope bridge can be cut.",
		"creatures": [{"token": "Goblin.png", "name": "Goblin", "count": 3, "hp": 7, "ac": 15, "positions": [[6, 5], [8, 6], [10, 4]]},
			{"token": "Bugbear.png", "name": "Kessk", "count": 1, "hp": 27, "ac": 16, "positions": [[14, 8]], "hidden": true},
			{"token": "Dire_Wolf.png", "name": "Snarl", "count": 1, "hp": 37, "ac": 14, "positions": [[15, 9]], "hidden": true}]})
	var starts := {}
	for i in ids.size():
		starts[ids[i]] = [6 + i % 2, 21 + floori(i / 2.0)]
	CampaignStore.update_encounter(str(pebbleford["path"]), {"notes": "Stonebridge Inn, Bartle's Provisions, the wayside shrine.",
		"party_start": starts})
	for e: Dictionary in [ambush, hideout, pebbleford]:
		CampaignRun.prepare(CampaignScanner.find_encounter(CampaignScanner.scan(campaign_dir), e["id"]))
	var st := ConfigManager.load_encounter(str(hideout["path"]), str(hideout["map_file"]))
	var walls: Array[Vector2i] = []
	for i in 12:
		walls.append(Vector2i(3 + i, 2))
		walls.append(Vector2i(3, 2 + i))
	st.paint_walls(walls, true)
	ConfigManager.save_encounter(st)
	MapCalibration.save(CampaignStore.root_dir(), str(hideout["map_file"]),
		MapCalibration.from_dims(22, 16, CampaignReadiness.map_size(str(hideout["map_path"])), "dm", 1.0))
	CampaignStore.update_encounter_progress(campaign_dir, ambush["id"], {"status": "cleared", "rounds": 3,
		"summary": "3 rounds · defeated: Goblin 1, Goblin 2, Goblin 3, Goblin 4", "xp": 200})
	CampaignStore.update_encounter_progress(campaign_dir, hideout["id"], {"status": "in_progress", "started": Time.get_unix_time_from_system() - 1800.0})
	CampaignStore.update_encounter_progress(campaign_dir, pebbleford["id"], {"status": "ready"})
	CampaignStore.update_campaign(campaign_dir, {"party": ids})
	return true


func _open(select_id: String = "") -> LauncherUI:
	_close()
	if select_id != "":
		session.set_setting(CampaignTab.SETTING_CAMPAIGN, campaign_dir)
		session.set_setting(CampaignTab.SETTING_ENCOUNTER, select_id)
	tree.change_scene_to_file("res://scenes/launcher.tscn")
	await _frames(8)
	launcher = tree.current_scene as LauncherUI
	if launcher != null:
		launcher.tab_container.current_tab = launcher.campaign_tab.get_index()
		if select_id != "":
			launcher.campaign_tab.select_encounter(select_id)
	await _frames(6)
	return launcher


func _close() -> void:
	launcher = null


func _launcher_shot(shot: String, select_id: String = "") -> bool:
	var l: LauncherUI = await _open(select_id)
	if l == null:
		return false
	await _wait_preview(l.campaign_tab)
	return await _save(shot)


func _wait_preview(tab: CampaignTab) -> void:
	for i in 120:
		await tree.process_frame
		if tab.detail.preview.texture != null or tab.detail._preview_source == "":
			break
	await _frames(4)


func _import_shot() -> bool:
	var l: LauncherUI = await _open("01 Goblin Trails/02 Crowfoot Hideout")
	if l == null:
		return false
	var d := l.campaign_tab.open_import_from(source)
	if d == null:
		return false
	for i in 600:
		await tree.process_frame
		if not d.is_analysing() and not d._thumbs.is_loading():
			break
	await _frames(6)
	return await _save("import")


func _grid_shot() -> bool:
	var l: LauncherUI = await _open("01 Goblin Trails/01 Goblin Ambush")
	if l == null:
		return false
	l.campaign_tab.detail.open_grid()
	var d := l.campaign_tab.current_dialog() as CampaignGridDialog
	for i in 300:
		await tree.process_frame
		if d != null and d.panel.preview.texture != null and not bool(d.panel.calibration.get("pending", false)):
			break
	await _frames(6)
	return await _save("grid")


## A short fight on the hideout map through the Session, back to the launcher, End encounter (and the award after it).
func _end_shot(shot: String) -> bool:
	var l: LauncherUI = await _open("01 Goblin Trails/02 Crowfoot Hideout")
	if l == null:
		return false
	var tab := l.campaign_tab
	if tab.start_selected() != OK:
		return false
	var enc: EncounterState = session.encounter
	enc.start_combat()
	for i in enc.creatures.size() * 2:
		enc.next_turn()
	for c in enc.creatures.duplicate():
		if not c.is_player and c.name.begins_with("Goblin"):
			enc.damage(c.id, 9)
	for c in enc.creatures:
		if c.name == "Pip":
			enc.damage(c.id, 21)
	session.end_encounter()
	tab.reload()
	tab.detail.open_end()
	await _frames(6)
	if shot == "award":
		var d := tab.current_dialog() as EndEncounterDialog
		if d == null:
			return false
		d.get_ok_button().pressed.emit()
		await _frames(8)
	return await _save(shot)


func _new_campaign_shot() -> bool:
	var l: LauncherUI = await _open("01 Goblin Trails/02 Crowfoot Hideout")
	if l == null:
		return false
	l.campaign_tab.open_new_campaign()
	var d := l.campaign_tab.current_dialog() as CampaignEditDialog
	if d != null:
		d.title_edit.text = "The Ember Vale"
		d.code_edit.text = "EMV"
	await _frames(6)
	return await _save("new_campaign")


func _table_shot() -> bool:
	var l: LauncherUI = await _open("02 Pebbleford/01 Pebbleford")
	if l == null:
		return false
	l._run_campaign_encounter(&"2d")
	for i in 300:
		await tree.process_frame
		var t := tree.current_scene
		if t != null and t.get("map_decided") == true:
			break
	await _frames(20)
	var ok := await _save("table")
	session.goto_launcher()
	await _frames(6)
	return ok


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _save(name: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("campaign_shots: no image (is there a display?)")
		return false
	var path := out_dir.path_join("campaign_%s%s.png" % [name, tag])
	var err := img.save_png(path)
	print("campaign_shots: %s -> %s (%s)" % [name, path, error_string(err)])
	return err == OK


## Refuses anything outside the fixture.
func _remove_tree(path: String) -> void:
	if not path.begins_with(fixture) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to
