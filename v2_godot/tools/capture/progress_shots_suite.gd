extends RefCounted

## The work of tools/capture/progress_shots.gd: builds user://progress_fixture (token folders linked read-only, a
## homebrew campaign on copies of library maps, four characters, session 1 played, loot, quests, NPCs, calendar, flags,
## handouts, read-aloud texts, a player version) and points ConfigManager and the Session settings at it while capturing.

const FIXTURE := "user://progress_fixture"
const TOKEN_DIRS: PackedStringArray = ["monster_tokens", "player_sprites", "summon_tokens"]
const PARTY := [
	{"name": "Mira", "player": "Ana", "sprite": "Elf_Cleric2.png", "class": "cleric", "species": "elf", "ac": 18, "hp": 24},
	{"name": "Bran", "player": "Luka", "sprite": "Dwarf_Fighter.png", "class": "fighter", "species": "dwarf", "ac": 17, "hp": 31},
	{"name": "Pip", "player": "Nika", "sprite": "Gnome_Rogue.png", "class": "rogue", "species": "gnome", "ac": 14, "hp": 20},
	{"name": "Sel", "player": "Jan", "sprite": "Elf_Paladin.png", "class": "paladin", "species": "elf", "ac": 18, "hp": 28},
]
## [chapter, encounter, library map]
const ENCOUNTERS := [
	["The Marsh Road", "Ambush at the Ford", "Road/Swamp Trail - 44x32.jpg"],
	["The Marsh Road", "The Witch's Garden", "Forest/Witchs Herbgarden - 32x22.jpg"],
	["The Drowned Chapel", "Crypt Gate", "Dungeon/Crystal Crypts.jpg"],
]
const MONTHS := "Thaw 30\nSeedtime 30\nHighsun 30\nHarvest 30\nFallow 30\nDeepcold 30\nLongnight 1"

var tree: SceneTree
var session: Node
var player_view: Node
var out_dir := ""
var tag := ""
var fixture := ""
var dir := ""
var ids: Array = []
var enc_ids: Array = []
var launcher: LauncherUI = null


func run(p_tree: SceneTree, shots: PackedStringArray, p_out_dir: String, p_tag: String) -> bool:
	tree = p_tree
	tag = p_tag
	session = tree.root.get_node("Session")
	player_view = tree.root.get_node("PlayerView")
	out_dir = ConfigManager.absolute_path(p_out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var real_base := ConfigManager.get_base_dir()
	var prev_override := ConfigManager.base_dir_override
	var prev_settings: String = session.settings_path
	var prev_seats: String = player_view.seats.path
	fixture = ConfigManager.absolute_path(FIXTURE)
	_reset_fixture(real_base)
	ConfigManager.base_dir_override = fixture
	session.load_settings(fixture.path_join("settings.cfg"))
	session.set_setting("grid_autodetect", false)
	player_view.seats.path = fixture.path_join("player_seats.json")
	player_view.seats.load_file()
	var ok := _make_campaign(real_base)
	if ok:
		ok = await _shots(shots)
	player_view.handouts.stop_all()
	session.end_encounter()
	ConfigManager.base_dir_override = prev_override
	session.load_settings(prev_settings)
	player_view.seats.path = prev_seats
	player_view.seats.load_file()
	return ok


func _shots(shots: PackedStringArray) -> bool:
	var ok := true
	var l: LauncherUI = await _open(enc_ids[1])
	if l == null:
		return false
	var tab := l.campaign_tab
	if "start" in shots:
		tab.session_bar.open_start()
		await _frames(4)
		var d := tab.current_dialog() as SessionDialog
		if d != null:
			(d.checks[ids[3]] as CheckBox).button_pressed = false
		ok = await _save("start") and ok
		if d != null:
			d.get_ok_button().pressed.emit()
	if CampaignTracker.running(dir).is_empty():
		CampaignTracker.start_session(dir, PackedStringArray([ids[0], ids[1], ids[2]]), Time.get_date_string_from_system())
	_play_session_two()
	tab.reload()
	tab.select_encounter(enc_ids[1])
	await _frames(6)
	if "campaign" in shots:
		await _wait_preview(tab)
		ok = await _save("campaign") and ok
	for page: String in ["sessions", "loot", "quests", "npcs", "calendar", "handouts"]:
		if page in shots:
			var d := tab.session_bar.open_progress(page)
			if page == "handouts":
				d.handouts.select_handout(str(CampaignHandouts.list(dir)[1]["id"]))
			if page == "npcs":
				d.npcs.select_npc(str(CampaignLoot.entries(CampaignTracker.progress(dir).get("npcs"))[0]["id"]))
			await _frames(6)
			ok = await _save(page) and ok
			d.hide()
			await _frames(2)
	if "read_aloud" in shots:
		tab.detail.open_read_aloud()
		await _frames(4)
		ok = await _save("read_aloud") and ok
		var ra := tab.current_dialog()
		if ra != null:
			ra.hide()
		await _frames(2)
	if "end" in shots:
		tab.session_bar.open_end()
		await _frames(4)
		ok = await _save("end") and ok
		var ed := tab.current_dialog()
		if ed != null:
			ed.hide()
		await _frames(2)
	if "table" in shots or "table_handouts" in shots or "table_3d" in shots:
		ok = await _table_shots(l, shots) and ok
	return ok


## Runs the Witch's Garden with the party, shows a read-aloud text to everyone, opens the Story panel.
func _table_shots(l: LauncherUI, shots: PackedStringArray) -> bool:
	var ok := true
	player_view.start(18995)
	l._run_campaign_encounter(&"2d")
	if not await _wait_table():
		return false
	var hud: TabletopHUD = tree.current_scene.get("hud")
	hud.story_ui.set_open(true)
	var p := hud.story_ui.panel
	p.show_read_aloud(0, PackedStringArray())
	await _frames(10)
	if "table" in shots:
		ok = await _save("table") and ok
	if "table_handouts" in shots:
		p.tabs.current_tab = 1
		await _frames(4)
		ok = await _save("table_handouts") and ok
		p.tabs.current_tab = 0
	if "table_3d" in shots:
		session.goto_tabletop_3d()
		if await _wait_table():
			var hud3: TabletopHUD = tree.current_scene.get("hud")
			hud3.story_ui.set_open(true)
			await _frames(30)
			ok = await _save("table_3d") and ok
	session.goto_launcher()
	await _frames(6)
	player_view.stop()
	return ok


func _wait_table() -> bool:
	for i in 400:
		await tree.process_frame
		var t := tree.current_scene
		if t != null and t.get("hud") != null and (t.get("map_decided") == true or t.get("board") != null and i > 60):
			await _frames(20)
			return true
	return false


func _reset_fixture(real_base: String) -> void:
	for d in [CampaignStore.FOLDER, CharacterStore.FOLDER]:
		_remove_tree(fixture.path_join(d))
	DirAccess.make_dir_recursive_absolute(fixture)
	var da := DirAccess.open(fixture)
	for d in TOKEN_DIRS:
		var link := fixture.path_join(d)
		if not DirAccess.dir_exists_absolute(link) and DirAccess.dir_exists_absolute(real_base.path_join(d)) and da != null:
			da.create_link(real_base.path_join(d), link)
	for f in ["settings.cfg", "player_seats.json"]:
		DirAccess.remove_absolute(fixture.path_join(f))


func _make_campaign(real_base: String) -> bool:
	for p: Dictionary in PARTY:
		var rec := CharacterStore.create({"name": p["name"], "player": p["player"], "sprite": p["sprite"],
			"species": {"id": p["species"], "lineage": ""}, "classes": [{"id": p["class"], "subclass": "", "level": 3}],
			"overrides": {"ac": p["ac"], "speed": null, "hp_max": p["hp"], "hp_bonus_per_level": 0}})
		if rec.is_empty():
			push_error("progress_shots: " + CharacterStore.last_error)
			return false
		ids.append(rec["id"])
	dir = CampaignStore.create_campaign({"title": "The Sunken Crown", "code": "TSC", "advancement": "milestone",
		"source": {"kind": "homebrew", "product": ""}, "party": ids})
	if dir == "":
		push_error("progress_shots: " + CampaignStore.last_error)
		return false
	var chapters := {}
	for e: Array in ENCOUNTERS:
		if not chapters.has(e[0]):
			chapters[e[0]] = CampaignStore.add_chapter(dir, e[0])
		var enc_dir := CampaignStore.add_encounter(dir, chapters[e[0]], e[1])
		var file := "TSC %s.jpg" % e[1].replace("'", "")
		SafeFiles.copy_file(real_base.path_join("map_library").path_join(e[2]), enc_dir.path_join(file))
		CampaignStore.update_encounter(enc_dir, {"map": file, "rights": "own"})
		enc_ids.append(CampaignStore.encounter_id(chapters[e[0]], enc_dir.get_file()))
		CampaignRun.register_maps(CampaignScanner.find_encounter(CampaignScanner.scan(dir), enc_ids[-1]))
	var garden := dir.path_join(enc_ids[1])
	CampaignStore.update_encounter(garden, {"notes": "The witch bargains, never fights first. The mandrake bed is warded.",
		"read_aloud": [
			{"title": "The garden gate", "text": "Beyond the gate the air smells of rain and bitter herbs. Raised beds run in neat rows to a crooked cottage, and a thin line of smoke climbs from its chimney. Somewhere a kettle is whistling."},
			{"title": "The witch appears", "text": "A tall woman in a coat of reeds steps out of the bean rows, a trowel in her hand. \"Visitors,\" she says, \"and muddy ones. Mind the mandrakes.\""}]})
	var player_img := Image.load_from_file(garden.path_join("TSC The Witchs Garden.jpg"))
	player_img.save_jpg(fixture.path_join("player_version.jpg"), 0.9)
	PlayerMaps.add(garden, "TSC The Witchs Garden.jpg", fixture.path_join("player_version.jpg"))
	CampaignRun.prepare(CampaignScanner.find_encounter(CampaignScanner.scan(dir), enc_ids[2]))
	_play_session_one()
	return true


## Session 1 (a week ago): the ford cleared, loot, a quest, an NPC; its recap.
func _play_session_one() -> void:
	CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		var cal := CampaignCalendar.with_months({"era": "AC"}, CampaignCalendar.parse_months(MONTHS))
		p["calendar"] = CampaignCalendar.with_date(cal, 412, 1, 9, 7 * 60)
		return p)
	CampaignTracker.start_session(dir, PackedStringArray(ids), _date_days_ago(7))
	var enc := CampaignScanner.find_encounter(CampaignScanner.scan(dir), enc_ids[0])
	CampaignRun.begin(dir, enc, str(enc["map_file"]), ConfigManager.load_encounter(str(enc["path"])))
	CampaignRun.end(dir, enc, {"status": "cleared", "summary": "4 rounds · defeated: Bandit 1, Bandit 2, Bandit 3"})
	CampaignStore.update_encounter_progress(dir, enc_ids[0], {"rounds": 4})
	var found := CampaignTracker.stamp(dir, enc_ids[0], "Ambush at the Ford")
	_add_loot([CampaignLoot.from_text("Potion of Healing", 2, found), CampaignLoot.from_text("Silvered dagger", 1, found),
		CampaignLoot.from_text("120 gp, 40 sp", 1, found)], "Found in Ambush at the Ford: Potion of Healing ×2, Silvered dagger, 120 gp, 40 sp")
	var list := CampaignLoot.entries(CampaignTracker.progress(dir).get("loot"))
	_give(str(list[0]["id"]), ids[0])
	_give(str(list[1]["id"]), ids[2])
	var who := PackedStringArray(ids)
	CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		p["loot"] = CampaignLoot.split(CampaignLoot.entries(p.get("loot")), str(list[2]["id"]), who)
		return p, "120 gp, 40 sp shared: 31 gp each (4)", "loot")
	_quest("Clear the ford of bandits", "done", "The ferrywoman's request. Paid 20 gp.")
	_quest("Find the missing ferryman", "open", "Last seen rowing toward the drowned chapel.")
	_npc("Old Maren, the ferrywoman", "friendly", "The ford", "Owes the party a free crossing.")
	_flag("Ford is safe", true)
	_advance(18 * 60)
	CampaignTracker.end_session(dir, ("The party cleared the bandits from the ford and saved Old Maren's ferry. "
		+ "Her husband, the ferryman, is missing; his boat was seen near the drowned chapel."), "Prepare the chapel crypt.")


## Session 2 (today): the witch's garden, more loot, quests, NPCs, a handout shown.
func _play_session_two() -> void:
	if CampaignTracker.running(dir).is_empty():
		return
	_advance(6 * 60 + 20)
	var enc := CampaignScanner.find_encounter(CampaignScanner.scan(dir), enc_ids[1])
	CampaignRun.begin(dir, enc, str(enc["map_file"]), ConfigManager.load_encounter(str(enc["path"])))
	var found := CampaignTracker.stamp(dir, enc_ids[1], "The Witch's Garden")
	_add_loot([CampaignLoot.from_text("Ornate bronze key", 1, found), CampaignLoot.from_text("45 gp, 30 sp", 1, found)],
		"Found in The Witch's Garden: Ornate bronze key, 45 gp, 30 sp")
	var list := CampaignLoot.entries(CampaignTracker.progress(dir).get("loot"))
	_give(str(list[list.size() - 1]["id"]), CampaignLoot.PARTY)
	_quest("Return the chapel bell", "open", "Brother Calder will bless the party's weapons for it.")
	_quest("Bring the witch a mandrake root", "failed", "Pip pulled it up without covering his ears.")
	_npc("The Reed Witch", "hostile", "The Witch's Garden", "Wants the mandrake bed left alone. Knows where the ferryman is.")
	_npc("Brother Calder", "indifferent", "The drowned chapel", "Last priest of the chapel; lives in the bell tower.")
	_flag("Witch owes a favour", false)
	_flag("Bell recovered", false)
	if CampaignHandouts.list(dir).is_empty():
		CampaignHandouts.add_text(dir, "The ferryman's note", "Maren —\nThe boat is fine. Don't come looking.\nThe bell rings under the water at night.\n— Tobin", enc_ids[0])
		var img := Image.create(1000, 698, false, Image.FORMAT_RGB8)
		img.fill(Color(0.18, 0.12, 0.06))
		img.fill_rect(Rect2i(10, 10, 980, 678), Color(0.85, 0.7, 0.4))
		var map := Image.load_from_file(dir.path_join(enc_ids[0]).path_join("TSC Ambush at the Ford.jpg"))
		map.convert(Image.FORMAT_RGB8)
		map.resize(972, 670)
		img.blit_rect(map, Rect2i(0, 0, 972, 670), Vector2i(14, 14))
		img.save_jpg(fixture.path_join("marsh.jpg"), 0.9)
		CampaignHandouts.add_image(dir, fixture.path_join("marsh.jpg"), "Map of the marsh")
		CampaignHandouts.add_text(dir, "Chapel inscription", "WHERE THE BELL SLEEPS, THE DROWNED KEEP WATCH", enc_ids[2])
	var h: Dictionary = CampaignHandouts.list(dir)[0]
	HandoutShow.show(dir, h, PackedStringArray())


func _add_loot(entries: Array, line: String) -> void:
	CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		var all := CampaignLoot.entries(p.get("loot"))
		all.append_array(entries)
		p["loot"] = all
		return p, line, "loot")


func _give(id: String, holder: String) -> void:
	CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		p["loot"] = CampaignLoot.with_entry(CampaignLoot.entries(p.get("loot")), id, {"holder": holder})
		return p)


func _quest(title: String, status: String, notes: String) -> void:
	var q := CampaignJournal.new_quest(title, notes, CampaignTracker.stamp(dir))
	var after := CampaignJournal.with_status(q, status, CampaignTracker.stamp(dir))
	CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		var all: Array = p["quests"] if typeof(p.get("quests")) == TYPE_ARRAY else []
		all.append(after)
		p["quests"] = all
		return p, CampaignJournal.quest_line({}, q), "quest")
	if status != "open":
		CampaignTracker.note(dir, "quest", CampaignJournal.quest_line(q, after))


func _npc(npc_name: String, attitude: String, where: String, notes: String) -> void:
	var n := CampaignJournal.new_npc(npc_name, attitude, notes, CampaignTracker.stamp(dir))
	n["where"] = where
	CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		var all: Array = p["npcs"] if typeof(p.get("npcs")) == TYPE_ARRAY else []
		all.append(n)
		p["npcs"] = all
		return p, CampaignJournal.npc_line({}, n), "npc")


func _flag(flag: String, on: bool) -> void:
	CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		p["flags"] = CampaignJournal.with_flag(p.get("flags"), flag, on)
		return p, "%s: %s" % [flag, "yes" if on else "no"], "flag")


func _advance(minutes: int) -> void:
	var after := CampaignCalendar.advance(CampaignTracker.progress(dir).get("calendar"), minutes)
	CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		p["calendar"] = after
		return p, "%s (%s)" % [CampaignCalendar.format(after), CampaignCalendar.span_text(minutes)], "calendar")


static func _date_days_ago(days: int) -> String:
	return Time.get_date_string_from_unix_time(int(Time.get_unix_time_from_system()) - days * 86400)


func _open(select_id: String) -> LauncherUI:
	session.set_setting(CampaignTab.SETTING_CAMPAIGN, dir)
	session.set_setting(CampaignTab.SETTING_ENCOUNTER, select_id)
	tree.change_scene_to_file("res://scenes/launcher.tscn")
	await _frames(8)
	launcher = tree.current_scene as LauncherUI
	if launcher != null:
		launcher.tab_container.current_tab = launcher.campaign_tab.get_index()
		launcher.campaign_tab.select_encounter(select_id)
	await _frames(6)
	return launcher


func _wait_preview(tab: CampaignTab) -> void:
	for i in 120:
		await tree.process_frame
		if tab.detail.preview.texture != null or tab.detail._preview_source == "":
			break
	await _frames(4)


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _save(shot_name: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("progress_shots: no image (is there a display?)")
		return false
	var path := out_dir.path_join("progress_%s%s.png" % [shot_name, tag])
	var err := img.save_png(path)
	print("progress_shots: %s -> %s (%s)" % [shot_name, path, error_string(err)])
	return err == OK


## Refuses anything outside the fixture.
func _remove_tree(path: String) -> void:
	if not path.begins_with(fixture) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to
