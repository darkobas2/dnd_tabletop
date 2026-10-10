extends RefCounted

## Installs three templates into user://template_fixture (token copies, map file links: never a folder link) and shoots.

const FIXTURE := "user://template_fixture"
const TOKEN_DIRS: PackedStringArray = ["monster_tokens", "summon_tokens", "player_sprites"]
const INSTALL: PackedStringArray = ["witchwood-road", "bones-of-xibalba", "salt-and-storm", "the-amber-warrens"]
## shot -> [campaign folder, encounter index].
const TABLES := {"table_lodge": ["The Witchwood Road", 0], "table_bone_pit": ["Bones of Xibalba", 1],
	"table_tide_gate": ["Salt and Storm", 4], "table_prison": ["Salt and Storm", 2], "table_brood": ["The Amber Warrens", 0]}

var tree: SceneTree
var session: Node
var out_dir := ""
var fixture := ""
var launcher: Node = null


## [param install]: TemplateInstaller options for every template (ruleset, party_size).
func run(p_tree: SceneTree, shots: PackedStringArray, p_out_dir: String, install: Dictionary = {}) -> bool:
	tree = p_tree
	session = tree.root.get_node("Session")
	out_dir = ConfigManager.absolute_path(p_out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var real_base := ConfigManager.get_base_dir()
	var prev_override := ConfigManager.base_dir_override
	var prev_settings: String = session.settings_path
	fixture = ConfigManager.absolute_path(FIXTURE)
	_remove_tree(fixture)
	DirAccess.make_dir_recursive_absolute(fixture)
	_copy_tokens(real_base)
	_link_maps(real_base.path_join(CampaignTemplate.LIBRARY_FOLDER))
	ConfigManager.base_dir_override = fixture
	session.load_settings(fixture.path_join("settings.cfg"))
	session.set_setting("grid_autodetect", false)
	var ok := true
	for id in INSTALL:
		var r := TemplateInstaller.install(id, install)
		print("template_shots: %s installed: %s %s" % [id, r["ok"], r["error"]])
		ok = ok and r["ok"]
	for shot in shots:
		match shot:
			"picker":
				ok = await _picker_shot() and ok
			"campaign":
				ok = await _campaign_shot() and ok
			_:
				ok = await _table_shot(shot) and ok
	launcher = null
	session.end_encounter()
	ConfigManager.base_dir_override = prev_override
	session.load_settings(prev_settings)
	return ok


func _copy_tokens(real_base: String) -> void:
	for d in TOKEN_DIRS:
		var src := real_base.path_join(d)
		if not DirAccess.dir_exists_absolute(src):
			continue
		DirAccess.make_dir_recursive_absolute(fixture.path_join(d))
		for f in DirAccess.get_files_at(src):
			if f.get_extension().to_lower() in ["png", "webp", "jpg"]:
				SafeFiles.copy_file(src.path_join(f), fixture.path_join(d).path_join(f))


## A link to each template map in the fixture's map_library (real folders, file links).
func _link_maps(library: String) -> void:
	for id in CampaignTemplate.ids():
		for e in CampaignTemplate.encounters(CampaignTemplate.load_template(id)["data"]):
			var m: Dictionary = e["data"].get("map", {})
			var rel := str(m.get("category", "")).path_join(str(m.get("file", "")))
			var dst := fixture.path_join(CampaignTemplate.LIBRARY_FOLDER).path_join(rel)
			if FileAccess.file_exists(dst) or not FileAccess.file_exists(library.path_join(rel)):
				continue
			DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
			DirAccess.open(dst.get_base_dir()).create_link(library.path_join(rel), dst)


func _open_launcher() -> Node:
	tree.change_scene_to_file("res://scenes/launcher.tscn")
	await _frames(8)
	launcher = tree.current_scene
	if launcher != null:
		var tabs: TabContainer = launcher.get("tab_container")
		var tab: Control = launcher.get("campaign_tab")
		tabs.current_tab = tab.get_index()
	await _frames(6)
	return launcher


func _picker_shot() -> bool:
	var l := await _open_launcher()
	if l == null:
		return false
	var tab: Object = l.get("campaign_tab")
	tab.call("open_ready_made")
	await _frames(10)
	var d: Object = tab.call("current_dialog")
	if d != null:
		var list: ItemList = d.get("list")
		for i in list.item_count:
			if list.get_item_text(i).contains("Bones of Xibalba"):
				list.select(i)
				d.call("_show", i)
		await _frames(6)
	var ok := await _save("picker")
	if d != null:
		(d as Window).hide()
	return ok


func _campaign_shot() -> bool:
	var dir := CampaignStore.root_dir().path_join("Bones of Xibalba")
	session.set_setting(CampaignTab.SETTING_CAMPAIGN, dir)
	var e := CampaignScanner.encounters(CampaignScanner.scan(dir))[1]
	session.set_setting(CampaignTab.SETTING_ENCOUNTER, str(e["id"]))
	var l := await _open_launcher()
	if l == null:
		return false
	(l.get("campaign_tab") as Object).call("select_encounter", str(e["id"]))
	await _frames(40)
	return await _save("campaign")


func _table_shot(shot: String) -> bool:
	var spec: Array = TABLES[shot]
	var dir := CampaignStore.root_dir().path_join(spec[0])
	var e := CampaignScanner.encounters(CampaignScanner.scan(dir))[int(spec[1])]
	if session.start_encounter(str(e["map_path"]), Vector2i.ZERO, [], [], true) != OK:
		push_error("template_shots: cannot open " + str(e["map_path"]))
		return false
	session.goto_tabletop_2d()
	for i in 600:
		await tree.process_frame
		var t := tree.current_scene
		if t != null and t.get("map_decided") == true:
			break
	await _frames(10)
	for i in 900: # big token images are processed on worker threads
		if not TokenArt.is_busy():
			break
		await tree.process_frame
	await _frames(20)
	var ok := await _save(shot)
	session.end_encounter()
	return ok


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _save(name: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("template_shots: no image (is there a display?)")
		return false
	var path := out_dir.path_join("template_%s.png" % name)
	var err := img.save_png(path)
	print("template_shots: %s -> %s (%s)" % [name, path, error_string(err)])
	return err == OK


## Deletes the fixture; a link inside it is removed itself, never followed.
func _remove_tree(path: String) -> void:
	if not path.begins_with(ConfigManager.absolute_path(FIXTURE)) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to
