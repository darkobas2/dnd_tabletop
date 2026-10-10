extends RefCounted

## The work of tools/capture/spell_phone_shots.gd: user://spell_phone_fixture (the adventure config and the Forest map,
## copies of library sprites, the other token folders linked read-only, Mira the Wizard and the adopted party), the 2D
## table with the player view running, Mira's phone aiming a Fireball and asking for her next level, then a screenshot of
## each DM view.

const V2 := preload("res://tests/net/v2_client.gd")
const FIXTURE := "user://spell_phone_fixture"
const CATEGORY := "Forest"
const MAP := "Witchs Herbgarden - 32x22.jpg"
const LINKED: PackedStringArray = ["monster_tokens", "summon_tokens"]
const SPRITE_PREFIXES: PackedStringArray = ["Elf_Cleric", "Aasimar", "Artificer"]
const PORT := 18996

var tree: SceneTree
var session: Node
var pv: Node
var out_dir := ""
var fixture := ""
var ok := true
var phone: RefCounted
var mira := ""


func run(p_tree: SceneTree, p_out_dir: String) -> bool:
	tree = p_tree
	session = tree.root.get_node("Session")
	pv = tree.root.get_node("PlayerView")
	out_dir = ConfigManager.absolute_path(p_out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	fixture = ConfigManager.absolute_path(FIXTURE)
	if not _build_fixture(ConfigManager.get_base_dir()):
		return false
	var prev_override := ConfigManager.base_dir_override
	var prev_settings: String = session.settings_path
	ConfigManager.base_dir_override = fixture
	session.load_settings(fixture.path_join("settings.cfg"))
	session.set_setting("grid_autodetect", false)
	pv.seats.path = fixture.path_join("player_seats.json")
	_create_mira()
	CharacterStore.adopt_party(fixture.path_join("map_library"))
	session.start_encounter(fixture.path_join("map_library").path_join(CATEGORY).path_join(MAP), Vector2i.ZERO)
	session.resolve_character_edits(false)
	session.encounter.end_combat()
	session.goto_tabletop_2d()
	await _frames(30)
	pv.start(PORT)
	var seat := str(pv.seats.seat_for_character(mira).get("id", ""))
	pv.set_seat_label(seat, "Ana")
	phone = V2.new(tree)
	await phone.open(pv.get_port())
	phone.hello({"mode": "player", "k": str(pv.seats.get_seat(seat)["token"]), "dev": "Ana's phone"})
	var me: Dictionary = await phone.wait_type("me")
	phone.act({"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [13, 5]}})
	phone.act({"t": "levelup", "base_rev": me["character"]["sheet"]["levelup_rev"], "plan": {"class": "wizard", "hp": "fixed",
		"picks": {"spellbook": ["haste", "fly"]}}})
	var t0 := Time.get_ticks_msec()
	while pv.requests.waiting().size() < 2 and Time.get_ticks_msec() - t0 < 5000:
		await _frames(1)
	await _frames(20)
	ok = await _save("dm_table_phone_spells") and ok
	var hud: Object = tree.current_scene.get("hud")
	var panel: Object = hud.get("requests_panel")
	var cast_id := ""
	var level_id := ""
	for w: Dictionary in pv.requests.waiting():
		if w["action"] == "cast":
			cast_id = str(w["id"])
		else:
			level_id = str(w["id"])
	panel.call("review", level_id)
	await _frames(20)
	ok = await _save("dm_phone_levelup_review") and ok
	var d: Window = hud.call("current_dialog")
	if d != null:
		d.hide()
	await _frames(5)
	panel.call("adjust", cast_id)
	var ctl: Object = tree.current_scene
	var geo: GridGeometry = session.encounter.geometry
	var at: Vector2 = ctl.call("world_to_screen", geo.cells_to_world(Vector2(15.2, 6.1)))
	var ev := InputEventMouseMotion.new()
	ev.position = at
	ev.global_position = at
	tree.root.push_input(ev, true)
	await _frames(15)
	ok = await _save("dm_table_phone_spell_adjust") and ok
	ctl.call("set_tool", &"select")
	await _frames(5)
	session.goto_tabletop_3d()
	await _frames(60)
	ok = await _save("dm_table_3d_phone_spell") and ok
	phone.close()
	pv.stop()
	session.end_encounter()
	ConfigManager.base_dir_override = prev_override
	session.load_settings(prev_settings)
	return ok


func _create_mira() -> void:
	var rec := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "player": "Ana", "sprite": "Elf_Cleric2.png",
		"species": "elf", "lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1},
		"class": "wizard", "subclass": "evoker", "level": 5,
		"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, RulesDB.load_ruleset("srd-5.2.1"))
	rec["spells"] = {"wizard": {"cantrips": ["fire-bolt", "light"], "spellbook": ["magic-missile", "shield", "web", "fireball"],
		"prepared": ["magic-missile", "shield", "web", "fireball"]}}
	rec["advancement"] = {"mode": "milestone", "milestone_level": 6}
	rec["state"]["updated"] = CharacterStore.now_iso()
	mira = str(CharacterStore.create(rec).get("id", ""))


func _build_fixture(real_base: String) -> bool:
	for sub in ["map_library", "player_sprites", CharacterStore.FOLDER]:
		_remove_tree(fixture.path_join(sub))
	if FileAccess.file_exists(fixture.path_join("player_seats.json")):
		DirAccess.remove_absolute(fixture.path_join("player_seats.json"))
	var lib := fixture.path_join("map_library")
	DirAccess.make_dir_recursive_absolute(lib.path_join(CATEGORY))
	SafeFiles.copy_file(real_base.path_join("map_library/config.json"), lib.path_join("config.json"))
	var src := real_base.path_join("map_library").path_join(CATEGORY)
	for f in [MAP, "config.json"]:
		SafeFiles.copy_file(src.path_join(f), lib.path_join(CATEGORY).path_join(f))
	var sprites := fixture.path_join("player_sprites")
	DirAccess.make_dir_recursive_absolute(sprites)
	for f in DirAccess.get_files_at(real_base.path_join("player_sprites")):
		if Array(SPRITE_PREFIXES).any(func(p: String) -> bool: return f.begins_with(p)):
			SafeFiles.copy_file(real_base.path_join("player_sprites").path_join(f), sprites.path_join(f))
	var da := DirAccess.open(fixture)
	for d in LINKED:
		if not DirAccess.dir_exists_absolute(fixture.path_join(d)) and da != null:
			da.create_link(real_base.path_join(d), fixture.path_join(d))
	return FileAccess.file_exists(sprites.path_join("Elf_Cleric2.png"))


## Refuses anything outside the fixture.
func _remove_tree(path: String) -> void:
	if not path.begins_with(fixture) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to


func _frames(n: int) -> void:
	for i in n:
		if phone != null:
			await phone.pump(0)
		await tree.process_frame


func _save(name: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	var path := out_dir.path_join(name + ".png")
	var err := img.save_png(path)
	print("spell_phone_shots: ", path if err == OK else "FAILED " + path)
	return err == OK
