extends RefCounted

## The work of tools/capture/stand_in_shots.gd: user://stand_in_fixture (a homebrew campaign, two encounters without a
## map), the local Gemini mock answering with a library map (a draft, a final, one with its own grid lines), a synthetic
## photo of a pencil sketch, then the Campaign tab's ＋ Map ▾ menu and the AI map dialog step by step.

const Mock := preload("res://tests/media/gemini_mock.gd")
const FIXTURE := "user://stand_in_fixture"
const LIBRARY_MAP := "map_library/Forest/Witchs Herbgarden - 32x22.jpg"
const NB2 := "gemini-3.1-flash-image"
const LITE := "gemini-3.1-flash-lite-image"
const NOTES := "A witch's cottage in a forest clearing: herb beds and a well in front, a small pond to the west, a stone path from the south. Late afternoon light."

var tree: SceneTree
var session: Node
var out_dir := ""
var tag := ""
var fixture := ""
var camp := ""
var enc_id := ""
var launcher: LauncherUI = null
var mock: RefCounted = null


func run(p_tree: SceneTree, shots: PackedStringArray, p_out_dir: String, p_tag: String) -> bool:
	tree = p_tree
	tag = p_tag
	session = tree.root.get_node("Session")
	out_dir = ConfigManager.absolute_path(p_out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var real_base := ConfigManager.get_base_dir()
	var prev_override := ConfigManager.base_dir_override
	var prev_settings: String = session.settings_path
	fixture = ConfigManager.absolute_path(FIXTURE)
	_reset_fixture()
	if not _pictures(real_base):
		return false
	ConfigManager.base_dir_override = fixture
	session.load_settings(fixture.path_join("settings.cfg"))
	StandInJobs.dir_override = fixture.path_join("jobs")
	PortraitBudget.reset()
	_make_campaign()
	mock = Mock.new()
	var ok: bool = await mock.call("start", tree, fixture.path_join("mock"))
	if not ok:
		push_error("stand_in_shots: the mock did not start (python3?)")
	else:
		ok = await _shots(shots)
		mock.call("stop")
	if launcher != null and is_instance_valid(launcher):
		launcher.queue_free()
	StandInJobs.dir_override = ""
	ConfigManager.base_dir_override = prev_override
	session.load_settings(prev_settings)
	return ok


func _shots(shots: PackedStringArray) -> bool:
	var ok := true
	launcher = load("res://scenes/launcher.tscn").instantiate()
	tree.root.add_child(launcher)
	await _frames(4)
	launcher.tab_container.current_tab = 5
	var tab := launcher.campaign_tab
	tab.select_campaign(camp)
	tab.select_encounter(enc_id)
	await _frames(4)
	if "menu" in shots:
		tab.detail.add_map_btn.show_popup()
		await _frames(4)
		ok = await _save("menu") and ok
		tab.detail.add_map_btn.get_popup().hide()
	var d := tab.detail.open_stand_in()
	if d == null:
		push_error("stand_in_shots: the dialog did not open")
		return false
	await _until(func() -> bool: return d.choice_option.item_count > 0)
	await _frames(4)
	if "start" in shots:
		ok = await _save("start") and ok
	d.choose_sketch(fixture.path_join("sketch.jpg"))
	d.own_check.button_pressed = true
	d.select_choice(NB2, "2K")
	d.approve(true)
	await _frames(4)
	if "sketch" in shots:
		ok = await _save("sketch") and ok
	d.select_choice(LITE, "1K")
	d.approve(true)
	await mock.call("scenario", "png", fixture.path_join("answer_1k.png"))
	await _generate(d, 0)
	d.review.layout_pressed.emit()
	d.select_choice(NB2, "2K")
	d.approve(true)
	await mock.call("scenario", "png", fixture.path_join("answer_2k.png"))
	await _generate(d, 1)
	await _frames(6)
	if "review" in shots:
		ok = await _save("review") and ok
	d.clear_layout()
	d.select_choice(LITE, "1K")
	d.approve(true)
	await mock.call("scenario", "png", fixture.path_join("answer_lines.png"))
	await _generate(d, 2)
	await _frames(6)
	if "lines" in shots:
		ok = await _save("lines") and ok
	d.review.results_list.item_selected.emit(1)
	await _until(func() -> bool: return int(d.pipeline.current.get("index", -1)) == 1)
	await d.use_map()
	await _frames(6)
	if "saved" in shots:
		ok = await _save("saved") and ok
	d.hide()
	await _frames(4)
	if "campaign" in shots:
		for i in 120:
			await tree.process_frame
			if tab.detail.preview.texture != null:
				break
		await _frames(4)
		ok = await _save("campaign") and ok
	return ok


func _generate(d: StandInDialog, index: int) -> void:
	d.generate()
	await _until(func() -> bool: return not d.pipeline.is_busy() and int(d.pipeline.current.get("index", -1)) == index)
	await _frames(2)


func _make_campaign() -> void:
	camp = CampaignStore.create_campaign({"title": "The Sunless Road", "code": "SR", "source": {"kind": "homebrew", "product": ""}})
	var ch := CampaignStore.add_chapter(camp, "The Marsh Road")
	CampaignStore.add_encounter(camp, ch, "Ambush at the Ford", {"notes": "Bandits wait in the reeds by the ford."})
	var enc_dir := CampaignStore.add_encounter(camp, ch, "The Witch's Garden", {"notes": NOTES,
		"read_aloud": [{"title": "The clearing", "text": "Smoke curls from a crooked chimney above a garden of strange herbs."}]})
	enc_id = CampaignStore.encounter_id(ch, enc_dir.get_file())


## The mock's answers (a library map at the sizes Gemini returns, one with grid lines of its own) and a pencil sketch.
func _pictures(real_base: String) -> bool:
	var src := Image.load_from_file(real_base.path_join(LIBRARY_MAP))
	if src == null or src.is_empty():
		push_error("stand_in_shots: %s is missing" % LIBRARY_MAP)
		return false
	var big: Image = src.duplicate()
	big.resize(2528, 1696, Image.INTERPOLATE_LANCZOS)
	big.save_png(fixture.path_join("answer_2k.png"))
	var draft: Image = src.duplicate()
	draft.resize(1264, 848, Image.INTERPOLATE_BILINEAR)
	draft.adjust_bcs(1.0, 0.85, 1.0)
	draft.save_png(fixture.path_join("answer_1k.png"))
	var lines: Image = src.duplicate()
	lines.resize(1264, 848, Image.INTERPOLATE_BILINEAR)
	var x := 0.0
	while x < 1264.0:
		lines.fill_rect(Rect2i(roundi(x), 0, 2, 848), Color(0.08, 0.08, 0.08))
		x += 64.0
	var y := 20.0
	while y < 848.0:
		lines.fill_rect(Rect2i(0, roundi(y), 1264, 2), Color(0.08, 0.08, 0.08))
		y += 64.0
	lines.save_png(fixture.path_join("answer_lines.png"))
	_sketch().save_jpg(fixture.path_join("sketch.jpg"), 0.9)
	return true


## A photo of a pencil plan on paper: the cottage, the path, the pond, herb beds.
func _sketch() -> Image:
	var w := 1600
	var h := 1200
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	for yy in range(0, h, 8):
		var shade := 0.93 - 0.06 * float(yy) / h
		img.fill_rect(Rect2i(0, yy, w, 8), Color(shade, shade * 0.98, shade * 0.92))
	var ink := Color(0.25, 0.25, 0.3)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4
	var stroke := func(a: Vector2, b: Vector2) -> void:
		var n := int(a.distance_to(b)) + 1
		var wobble := 0.0
		for i in n:
			wobble = clampf(wobble + rng.randf_range(-0.6, 0.6), -3.0, 3.0)
			var p := a.lerp(b, float(i) / n) + (b - a).orthogonal().normalized() * wobble
			img.fill_rect(Rect2i(int(p.x) - 3, int(p.y) - 3, 7, 7), ink)
	for side: Array in [[Vector2(900, 520), Vector2(1400, 520)], [Vector2(1400, 520), Vector2(1400, 1000)],
			[Vector2(1400, 1000), Vector2(900, 1000)], [Vector2(900, 1000), Vector2(900, 520)], [Vector2(900, 720), Vector2(1120, 720)],
			[Vector2(1120, 520), Vector2(1120, 860)]]:
		stroke.call(side[0], side[1])
	for i in 40:
		var a := TAU * i / 40.0
		var b := TAU * (i + 1) / 40.0
		stroke.call(Vector2(260, 880) + Vector2(cos(a), sin(a)) * 150.0, Vector2(260, 880) + Vector2(cos(b), sin(b)) * 150.0)
	for k in 3:
		stroke.call(Vector2(560 + k * 70, 240), Vector2(560 + k * 70, 420))
	stroke.call(Vector2(700, 1180), Vector2(820, 900))
	stroke.call(Vector2(820, 900), Vector2(900, 860))
	return img


func _reset_fixture() -> void:
	for sub in ["campaigns", "jobs", "mock", "map_library"]:
		_remove_tree(fixture.path_join(sub))
	DirAccess.make_dir_recursive_absolute(fixture.path_join("map_library"))


## Refuses anything outside the fixture.
func _remove_tree(path: String) -> void:
	if not path.begins_with(fixture) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to


func _until(cond: Callable, seconds: float = 30.0) -> bool:
	var stop := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not cond.call():
		if Time.get_ticks_msec() > stop:
			return false
		await tree.process_frame
	return true


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _save(shot_name: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("stand_in_shots: no image (is there a display?)")
		return false
	var path := out_dir.path_join("standin_%s%s.png" % [shot_name, tag])
	var err := img.save_png(path)
	print("stand_in_shots: %s -> %s (%s)" % [shot_name, path, error_string(err)])
	return err == OK
