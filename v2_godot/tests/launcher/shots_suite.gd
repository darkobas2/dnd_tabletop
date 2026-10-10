extends RefCounted

## Screenshots of every launcher tab on a fixture copy (user://launcher_fixture): the sandbox
## map_library is copied, token folders are linked read-only, settings are private.

const FIXTURE := "user://launcher_fixture"
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"

var tree: SceneTree
var fixture: String
var out_dir: String
var tag: String


func run(p_tree: SceneTree, p_out: String, p_tag: String) -> bool:
	tree = p_tree
	tag = p_tag
	out_dir = ConfigManager.absolute_path(p_out)
	DirAccess.make_dir_recursive_absolute(out_dir)
	fixture = ConfigManager.absolute_path(FIXTURE)
	if not _build_fixture():
		return false
	var session: Node = tree.root.get_node("Session")
	ConfigManager.base_dir_override = fixture
	session.load_settings(fixture.path_join("settings.cfg"))
	tree.change_scene_to_file("res://scenes/launcher.tscn")
	await _frames(3)
	var launcher: LauncherUI = tree.current_scene as LauncherUI
	if launcher == null:
		push_error("launcher did not open")
		return false
	launcher.select_map_file("Forest", MAP.get_file())
	await _wait_thumbs(launcher)
	var ok := true
	for shot in [["maps", 0], ["encounter", 1], ["monsters", 2], ["party", 3]]:
		launcher.tab_container.current_tab = int(shot[1])
		await _frames(4)
		ok = await _save(str(shot[0])) and ok
	launcher.tab_container.current_tab = 0
	launcher.map_tab.search.text = "xib"
	launcher.map_tab.search.text_changed.emit("xib")
	await _frames(3)
	ok = await _save("maps_search") and ok
	launcher.map_tab.search.text = ""
	launcher.map_tab.search.text_changed.emit("")
	for i in launcher.category_option.item_count:
		if launcher.category_option.get_item_text(i) == "Cave":
			launcher.category_option.select(i)
			launcher.category_option.item_selected.emit(i)
	launcher.select_map_path(fixture.path_join("map_library/Cave/FORMAT_Pure_top_down_orthogr_fhd.mp4"))
	await _wait_thumbs(launcher)
	ok = await _save("maps_video") and ok
	launcher.category_option.select(0)
	launcher.category_option.item_selected.emit(0)
	launcher.select_map_file("Forest", MAP.get_file())
	launcher._confirm_start_fresh()
	await _frames(4)
	ok = await _save("start_fresh_dialog") and ok
	if launcher._confirm != null:
		launcher._confirm.hide()
	ConfigManager.base_dir_override = ""
	return ok


func _build_fixture() -> bool:
	var real_base := ConfigManager.get_base_dir()
	var lib := fixture.path_join("map_library")
	_remove_tree(lib)
	DirAccess.make_dir_recursive_absolute(lib)
	var src_lib := real_base.path_join("map_library")
	for f in DirAccess.get_files_at(src_lib):
		SafeFiles.copy_file(src_lib.path_join(f), lib.path_join(f))
	var da := DirAccess.open(fixture)
	for cat in DirAccess.get_directories_at(src_lib):
		DirAccess.make_dir_recursive_absolute(lib.path_join(cat))
		for f in DirAccess.get_files_at(src_lib.path_join(cat)):
			var src := src_lib.path_join(cat).path_join(f)
			var dst := lib.path_join(cat).path_join(f)
			if f.get_extension().to_lower() in ["mp4", "webm"]:
				da.create_link(src, dst) # big videos: link instead of copying
			else:
				SafeFiles.copy_file(src, dst)
	for d in ["monster_tokens", "player_sprites", "summon_tokens"]:
		var link := fixture.path_join(d)
		if DirAccess.dir_exists_absolute(link) or not DirAccess.dir_exists_absolute(real_base.path_join(d)):
			continue
		if da == null or da.create_link(real_base.path_join(d), link) != OK:
			push_warning("shots: cannot link " + d)
	return true


func _remove_tree(path: String) -> void:
	if not path.begins_with(fixture) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _wait_thumbs(launcher: LauncherUI) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 15000:
		await tree.process_frame
		if not launcher._map_thumbs.is_loading() and not launcher._token_thumbs.is_loading() and not launcher._preview_thumbs.is_loading():
			break
	await _frames(3)


func _save(name: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("no image (is there a display?)")
		return false
	var path := out_dir.path_join("launcher_%s%s.png" % [name, ("_" + tag) if tag != "" else ""])
	var err := img.save_png(path)
	print("shot: %s (%s)" % [path, error_string(err)])
	return err == OK
