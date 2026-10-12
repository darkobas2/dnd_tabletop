extends RefCounted

## The work of tools/capture/kit_shots.gd: copies each encounter folder (its map links followed) and the campaigns'
## config.json into user://kit_fixture/campaigns, links the token, figure and template folders, opens the encounter on the 3D table and
## saves an overview and a close look.

const FIXTURE := "user://kit_fixture"
const TOKEN_DIRS: PackedStringArray = ["monster_tokens", "player_sprites", "summon_tokens",
	CampaignTemplate.PRIVATE_FOLDER, TokenFigures.FIGURES_DIR, TokenFigures.RIGGED_DIR, Board3D.DEPTH_DIR]

var tree: SceneTree
var session: Node
var out_dir := ""
var fixture := ""
var opts := {}


func run(p_tree: SceneTree, encounters: PackedStringArray, p_out_dir: String, p_opts: Dictionary = {}) -> bool:
	tree = p_tree
	opts = p_opts
	session = tree.root.get_node("Session")
	out_dir = ConfigManager.absolute_path(p_out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var real_base := ConfigManager.get_base_dir()
	fixture = ConfigManager.absolute_path(FIXTURE)
	if fixture.begins_with(real_base + "/"):
		push_error("kit_shots: the fixture must not live inside BASE")
		return false
	var da := DirAccess.open(ConfigManager.absolute_path("user://"))
	if DirAccess.dir_exists_absolute(fixture):
		SafeFiles.remove_tree(fixture) # links go, never what they point to
	DirAccess.make_dir_recursive_absolute(fixture.path_join("campaigns"))
	SafeFiles.copy_file(real_base.path_join("campaigns/config.json"), fixture.path_join("campaigns/config.json"))
	for d in TOKEN_DIRS:
		if DirAccess.dir_exists_absolute(real_base.path_join(d)):
			da.create_link(real_base.path_join(d), fixture.path_join(d))
	var prev_override := ConfigManager.base_dir_override
	var prev_settings: String = session.settings_path
	ConfigManager.base_dir_override = fixture
	session.load_settings(fixture.path_join("settings.cfg"))
	session.set_setting(TableLook3D.SETTING_MOOD, bool(opts.get("mood", false)))
	var ok := true
	for rel in encounters:
		ok = await _shoot(real_base.path_join("campaigns").path_join(rel), rel) and ok
	session.end_encounter()
	ConfigManager.base_dir_override = prev_override
	session.load_settings(prev_settings)
	return ok


func _shoot(src: String, rel: String) -> bool:
	var dst := fixture.path_join("campaigns").path_join(rel)
	DirAccess.make_dir_recursive_absolute(dst)
	for f in DirAccess.get_files_at(src):
		SafeFiles.copy_file(src.path_join(f), dst.path_join(f))
	var enc := ConfigManager.read_json(dst.path_join("encounter.json"))["data"] as Dictionary
	var map := dst.path_join(str(opts.get("map", enc.get("map", ""))))
	session.start_encounter(map, Vector2i.ZERO)
	if session.encounter == null:
		push_error("kit_shots: %s did not open" % rel)
		return false
	if opts.get("kit", false):
		session.set_map_setting(Tabletop3DController.KIT_SETTING, true)
	session.goto_tabletop_3d()
	await _frames(40)
	var t3 := tree.current_scene as Tabletop3DController
	if t3 == null:
		return false
	var t0 := Time.get_ticks_msec()
	while t3.kit.piece_count == 0 and t3.kit_enabled() and Time.get_ticks_msec() - t0 < 15000:
		await tree.process_frame
	await _frames(20)
	var tag := rel.get_file().to_lower().replace(" ", "_") + ("_mood" if opts.get("mood", false) else "")
	print("kit_shots: %s: %d pieces, %d lights, %d features" % [rel, t3.kit.piece_count, t3.kit.light_count(), t3.kit_features.size()])
	var ok := await _save(tag)
	var d: Vector2i = session.encounter.dims
	t3.rig.glide_to(Vector3(d.x * 0.5, 0.0, d.y * 0.55))
	t3.rig.zoom_by(2.2)
	await _frames(60)
	ok = await _save(tag + "_close") and ok
	if opts.has("hero"):
		var h: Vector2 = opts["hero"]
		t3.rig.target = Vector3(h.x, 0.0, h.y)
		t3.rig.pitch = CameraRig3D.CLOSE_PITCH
		t3.rig.yaw = float(opts.get("yaw", 0.0))
		t3.rig.dist = CameraRig3D.CLOSE_DIST
		t3.rig.apply()
		await _frames(90)
		ok = await _save(tag + "_hero") and ok
	return ok


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _save(name: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("kit_shots: no image (is there a display?)")
		return false
	var path := out_dir.path_join("kit_%s.png" % name)
	var err := img.save_png(path)
	print("kit_shots: %s -> %s (%s)" % [name, path, error_string(err)])
	return err == OK
