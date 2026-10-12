extends RefCounted

## The work of tools/capture/level_shots.gd: user://level_fixture with links to the token and figure folders, a
## generated level in map_library/Generated, a party in its first room and monsters in the others, then an overview,
## a close look at the lair and a low view.

const FIXTURE := "user://level_fixture"
const LINKS: PackedStringArray = ["monster_tokens", "player_sprites", "summon_tokens", "_figures", "_figures_rigged"]
const PARTY: PackedStringArray = ["Dwarf_Fighter", "Elf_Cleric2", "Gnome_Rogue", "Elf_Paladin", "Aasimar_Wizard"]
const MONSTERS: PackedStringArray = ["Goblin", "Goblin_Archer", "Hobgoblin", "Bandit", "Skeleton", "Goblin_Boss", "Orc", "Zombie"]

var tree: SceneTree
var session: Node


func run(p_tree: SceneTree, opts: Dictionary) -> bool:
	tree = p_tree
	session = tree.root.get_node("Session")
	var real := ConfigManager.get_base_dir()
	var fixture := ConfigManager.absolute_path(FIXTURE)
	if DirAccess.dir_exists_absolute(fixture):
		SafeFiles.remove_tree(fixture)
	DirAccess.make_dir_recursive_absolute(fixture.path_join("map_library/Generated"))
	ConfigManager.write_json_atomic(fixture.path_join("map_library/config.json"), {"maps": {}})
	var da := DirAccess.open(fixture)
	for d in LINKS:
		if DirAccess.dir_exists_absolute(real.path_join(d)):
			da.create_link(real.path_join(d), fixture.path_join(d))
	var prev := ConfigManager.base_dir_override
	ConfigManager.base_dir_override = fixture
	session.load_settings(fixture.path_join("settings.cfg"))
	session.set_setting(TableLook3D.SETTING_MOOD, bool(opts["mood"]))
	var size: Vector2i = opts["size"]
	var cave := bool(opts.get("cave", false))
	var level := DungeonGen.generate_cave(size.x, size.y, int(opts["seed"])) if cave else DungeonGen.generate(size.x, size.y, int(opts["seed"]))
	var made := LevelMap.create(fixture.path_join("map_library/Generated"), ("Cave %d" if cave else "Dungeon %d") % int(opts["seed"]), level)
	if not made["ok"]:
		push_error("level_shots: " + str(made["error"]))
		return false
	print("level_shots: %s, %d rooms (%s)" % [made["path"].get_file(), level["rooms"].size(),
		", ".join(level["rooms"].map(func(r: Dictionary) -> String: return str(r["role"])))])
	session.start_encounter(made["path"], size)
	var enc: EncounterState = session.encounter
	_add(enc, level["party_cells"], PARTY, "player_sprites", true)
	_add(enc, level["monster_cells"], MONSTERS, "monster_tokens", false)
	session.goto_tabletop_3d()
	await _frames(40)
	var t3 := tree.current_scene as Tabletop3DController
	if t3 == null:
		return false
	var t0 := Time.get_ticks_msec()
	while t3.kit.piece_count == 0 and Time.get_ticks_msec() - t0 < 15000:
		await tree.process_frame
	await _frames(60)
	var out := ConfigManager.absolute_path(str(opts["out"]))
	DirAccess.make_dir_recursive_absolute(out)
	var tag := "%s_%d%s" % ["cave" if cave else "level", int(opts["seed"]), "_mood" if opts["mood"] else ""]
	var ok := await _save(out, tag)
	var lair := _around(level["monster_cells"]) if cave else level["rooms"][-1]["rect"] as Rect2i
	var start := _around(level["party_cells"]) if cave else level["rooms"][0]["rect"] as Rect2i
	for shot in [[lair, -40.0, 12.0, "_lair"], [start, -26.0, 8.0, "_party"]]:
		var r: Rect2i = shot[0]
		var c := Vector2(r.get_center())
		t3.rig.target = Vector3(c.x, 0.0, c.y)
		t3.rig.pitch = shot[1]
		t3.rig.yaw = 20.0
		t3.rig.dist = shot[2]
		t3.rig.apply()
		await _frames(90)
		ok = await _save(out, tag + str(shot[3])) and ok
	session.end_encounter()
	ConfigManager.base_dir_override = prev
	return ok


func _add(enc: EncounterState, cells: Array, stems: PackedStringArray, folder: String, player: bool) -> void:
	for i in cells.size():
		var c := CreatureState.new()
		var stem := stems[i % stems.size()]
		c.name = stem.replace("_", " ")
		c.token_path = ConfigManager.get_base_dir().path_join(folder).path_join(stem + ".png")
		c.is_player = player
		c.hp_max = 20
		c.hp = 20
		c.position = cells[i]
		enc.add_creature(c, false)


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _save(out: String, name: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		return false
	var err := img.save_png(out.path_join(name + ".png"))
	print("level_shots: %s (%s)" % [name, error_string(err)])
	return err == OK


static func _around(cells: Array) -> Rect2i:
	var r := Rect2i(cells[0], Vector2i.ONE)
	for c: Vector2i in cells:
		r = r.expand(c).expand(c + Vector2i.ONE)
	return r
