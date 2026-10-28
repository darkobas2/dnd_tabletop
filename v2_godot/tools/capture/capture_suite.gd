extends RefCounted

## The work of tools/capture/capture.gd: builds user://capture_fixture (copies of the adventure config and the
## MAP_CATEGORIES folders, links to the token folders, the party adopted as characters) and points ConfigManager and
## the Session settings at it while capturing.

const FIXTURE := "user://capture_fixture"
const MAP_CATEGORIES: PackedStringArray = ["Forest", "Dungeon"]
const TABLETOP_CATEGORY := "Forest"
const TABLETOP_MAP := "Witchs Herbgarden - 32x22.jpg"
const TOKEN_DIRS: PackedStringArray = ["monster_tokens", "player_sprites", "summon_tokens"]
const LAUNCHER_TABS := {"launcher": 1, "monsters": 2, "party": 3, "characters": 4, "character_edit": 4,
	"character_question": 1, "preview": 0}

var tree: SceneTree
var session: Node
var out_dir: String = ""
var fixture: String = ""


func run(p_tree: SceneTree, shots: PackedStringArray, p_out_dir: String) -> bool:
	tree = p_tree
	session = tree.root.get_node("Session")
	out_dir = ConfigManager.absolute_path(p_out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var real_base := ConfigManager.get_base_dir()
	fixture = ConfigManager.absolute_path(FIXTURE)
	for d in ["map_library"] + Array(TOKEN_DIRS):
		if (fixture + "/").begins_with(real_base.path_join(d) + "/"):
			push_error("capture: the fixture must not live inside the real %s (%s)" % [d, fixture])
			return false
	if not _build_fixture(real_base):
		return false
	var prev_override := ConfigManager.base_dir_override
	var prev_settings: String = session.settings_path
	ConfigManager.base_dir_override = fixture
	session.load_settings(fixture.path_join("settings.cfg"))
	CharacterStore.adopt_party(fixture.path_join("map_library"))
	var ok := true
	for shot in shots:
		if LAUNCHER_TABS.has(shot):
			ok = await _launcher_shot(shot) and ok
		elif shot == "tabletop":
			ok = await _tabletop_shot() and ok
		elif shot == "tabletop_3d":
			ok = await _tabletop_3d_shot() and ok
		elif shot == "tabletop_dark":
			ok = await _tabletop_dark_shot() and ok
		elif shot == "tabletop_3d_dark":
			ok = await _tabletop_3d_dark_shot() and ok
	session.end_encounter()
	ConfigManager.base_dir_override = prev_override
	session.load_settings(prev_settings)
	return ok


func _build_fixture(real_base: String) -> bool:
	var lib := fixture.path_join("map_library")
	_remove_tree(lib)
	_remove_tree(fixture.path_join(CharacterStore.FOLDER))
	DirAccess.make_dir_recursive_absolute(lib)
	var adv := real_base.path_join("map_library/config.json")
	if FileAccess.file_exists(adv) and SafeFiles.copy_file(adv, lib.path_join("config.json")) != OK:
		push_error("capture: cannot copy " + adv)
		return false
	for cat in MAP_CATEGORIES:
		var src := real_base.path_join("map_library").path_join(cat)
		if not DirAccess.dir_exists_absolute(src):
			continue
		DirAccess.make_dir_recursive_absolute(lib.path_join(cat))
		for f in DirAccess.get_files_at(src):
			SafeFiles.copy_file(src.path_join(f), lib.path_join(cat).path_join(f))
	var da := DirAccess.open(fixture)
	for d in TOKEN_DIRS:
		var link := fixture.path_join(d)
		if DirAccess.dir_exists_absolute(link) or not DirAccess.dir_exists_absolute(real_base.path_join(d)):
			continue
		if da == null or da.create_link(real_base.path_join(d), link) != OK:
			push_warning("capture: cannot link %s; token art will be missing" % d)
	return true


## Refuses anything outside the fixture.
func _remove_tree(path: String) -> void:
	if not path.begins_with(fixture) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _save(name: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("capture: no image (is there a display?)")
		return false
	var path := out_dir.path_join("capture_%s.png" % name)
	var err := img.save_png(path)
	print("capture: %s -> %s (%s)" % [name, path, error_string(err)])
	return err == OK


func _launcher_shot(shot: String) -> bool:
	tree.change_scene_to_file("res://scenes/launcher.tscn")
	await _frames(10)
	var launcher := tree.current_scene as LauncherUI
	if launcher == null:
		return false
	_select_map(launcher, TABLETOP_CATEGORY, TABLETOP_MAP)
	launcher.tab_container.current_tab = int(LAUNCHER_TABS[shot])
	if shot == "character_edit" and not launcher.characters.is_empty():
		launcher.characters_tab.select_id(str(launcher.characters[0]["id"]))
		launcher.open_character_editor(str(launcher.characters[-1]["id"]))
	elif shot == "character_question":
		_classic_sheet_edit(TABLETOP_CATEGORY)
		launcher._prepare_session()
		launcher._go_after_character_edits(func() -> void: pass)
	await _frames(12)
	return await _save(shot)


## What V1's sheet dialog writes for the first player creature of [param category]: its 11 keys, level 2, AC 15.
func _classic_sheet_edit(category: String) -> void:
	var path := fixture.path_join("map_library").path_join(category).path_join("config.json")
	var cfg: Dictionary = ConfigManager.read_json(path)["data"]
	for c: Dictionary in cfg.get("creatures", []):
		if Coerce.to_bool(c.get("is_player"), false):
			var sheet := {}
			for k in CharacterLink.V1_SHEET_KEYS:
				sheet[k] = {"race": "Elf (High)", "character_class": "Cleric", "level": 2}.get(k, null)
			sheet["ability_scores"] = {"STR": 10, "DEX": 14, "CON": 12, "INT": 10, "WIS": 16, "CHA": 10}
			c["character_sheet"] = sheet
			c["ac"] = 15
			break
	ConfigManager.write_json_atomic(path, cfg)


func _select_map(launcher: LauncherUI, category: String, file: String) -> void:
	launcher.select_map_file(category, file)


func _open_encounter() -> bool:
	var map := fixture.path_join("map_library").path_join(TABLETOP_CATEGORY).path_join(TABLETOP_MAP)
	if session.encounter == null or session.map_path != map:
		session.start_encounter(map, Vector2i.ZERO)
	return session.encounter != null


func _tabletop_shot() -> bool:
	if not _open_encounter():
		return false
	session.goto_tabletop_2d()
	await _frames(20)
	var t2 := tree.current_scene as TabletopController
	if t2 == null:
		return false
	var enc: EncounterState = session.encounter
	t2.place_effect("Fireball", Vector2i(12, 7))
	t2.place_effect("Spirit Guardians", Vector2i(5, 9))
	var npc: CreatureState = null
	var pc: CreatureState = null
	for c in enc.creatures:
		if npc == null and not c.is_player:
			npc = c
		if pc == null and c.is_player and enc.geometry.in_bounds(c.position):
			pc = c
	if npc != null:
		enc.damage(npc.id, maxi(1, roundi(npc.hp_max * 0.6)))
		enc.set_condition(npc.id, "Poisoned", true)
	if not enc.initiative.in_combat:
		enc.start_combat()
	if pc != null and t2.begin_token_drag(pc.id):
		t2.tools.drag_token_to(enc.geometry.footprint_center(pc.position + Vector2i(3, 2), 1))
	await _frames(15)
	var ok := await _save("tabletop")
	t2.tools.cancel_gesture()
	return ok


## The fog on a dark map: one PC with a torch, one with darkvision only, the rest in the dark.
func _tabletop_dark_shot() -> bool:
	if not _open_encounter():
		return false
	session.goto_tabletop_2d()
	await _frames(20)
	var t2 := tree.current_scene as TabletopController
	if t2 == null:
		return false
	var enc: EncounterState = session.encounter
	var pcs := enc.creatures.filter(func(c: CreatureState) -> bool: return c.is_player)
	if pcs.size() > 0:
		enc.update_creature((pcs[0] as CreatureState).id, {Vision.LIGHT_KEY: "torch"})
	if pcs.size() > 1:
		enc.update_creature((pcs[1] as CreatureState).id, {Vision.DARKVISION_KEY: 60})
	t2.call("_set_lighting", "dark")
	await _frames(15)
	return await _save("tabletop_dark")


func _tabletop_3d_shot() -> bool:
	if not _open_encounter():
		return false
	_copy_figures()
	session.goto_tabletop_3d()
	await _frames(30)
	var t3 := tree.current_scene as Tabletop3DController
	if t3 == null:
		return false
	for st: StandeeMiniature in t3.standees.values():
		var screen_pt := t3.rig.unproject(st.position + Vector3(0, 1.0, 0))
		st.set_selected(true)
		t3.hud.open_token_menu(st.creature.id, screen_pt + Vector2(25, -60))
		break
	await _frames(15)
	var ok := await _save("tabletop_3d")
	# a closer look without the menu: the figures on the table
	t3.hud.close_panels()
	for pop in tree.root.find_children("*", "PopupMenu", true, false):
		(pop as PopupMenu).hide()
	var first: StandeeMiniature = t3.standees.values()[0] if not t3.standees.is_empty() else null
	if first != null:
		t3.rig.glide_to(Vector3(first.position.x + 1.5, 0.0, first.position.z + 1.0))
		t3.rig.zoom_by(2.6)
	await _frames(60)
	return await _save("tabletop_3d_close") and ok


## The 3D table on a dark map: one PC with a torch, one with darkvision.
func _tabletop_3d_dark_shot() -> bool:
	if not _open_encounter():
		return false
	_copy_figures()
	var enc: EncounterState = session.encounter
	var pcs := enc.creatures.filter(func(c: CreatureState) -> bool: return c.is_player)
	var lighting := OS.get_environment("CAPTURE_LIGHTING")
	if lighting == "":
		lighting = "dark"
		if pcs.size() > 0:
			enc.update_creature((pcs[0] as CreatureState).id, {Vision.LIGHT_KEY: "torch"})
		if pcs.size() > 1:
			enc.update_creature((pcs[1] as CreatureState).id, {Vision.DARKVISION_KEY: 60})
	session.set_map_setting(Vision.LIGHTING_SETTING, lighting)
	session.goto_tabletop_3d()
	await _frames(60)
	var ok := await _save("tabletop_3d_dark")
	session.set_map_setting(Vision.LIGHTING_SETTING, "bright")
	return ok


## The real figures of the encounter's tokens (copies, never links) so the 3D shots show them.
func _copy_figures() -> void:
	var real := ProjectSettings.globalize_path("res://").rstrip("/").get_base_dir()
	var enc: EncounterState = session.encounter
	for c in enc.creatures:
		var dir := c.token_path.get_base_dir().get_file()
		var src := real.path_join("_figures").path_join(dir).path_join(c.token_path.get_file().get_basename() + ".glb")
		var dst := fixture.path_join("_figures").path_join(dir).path_join(src.get_file())
		if FileAccess.file_exists(src) and not FileAccess.file_exists(dst):
			DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
			DirAccess.copy_absolute(src, dst)
