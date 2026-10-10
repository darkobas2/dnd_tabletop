extends RefCounted

## Checks for tests/ui/test_stand_in_ui.gd (loaded at runtime: the launcher uses the Session autoload), on
## user://test_sandbox/stand_in_ui with the local Gemini mock (nothing reaches the network).

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const Mock := preload("res://tests/media/gemini_mock.gd")
const NB2 := "gemini-3.1-flash-image"
const NOTES := "A forest road through tall pines; a fallen tree blocks the way."
const LIBRARY_MAP := "Witchs Herbgarden - 32x22.jpg"

var t # the test script (assertions.gd)
var S: Node
var base := ""
var launcher: LauncherUI = null
var mock: RefCounted = null
var camp := ""
var ambush := ""
var other := ""
var messages: Array = []


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	base = Fixture.build(t, "stand_in_ui", false)
	ConfigManager.base_dir_override = base
	RecoveryStore.base_dir = base.path_join("recovery")
	S.load_settings(base.path_join("settings.cfg"))
	StandInJobs.dir_override = base.path_join("jobs")
	PortraitBudget.reset()
	CampaignRun.current = {}
	mock = Mock.new()
	if t.check(await mock.call("start", t, base.path_join("mock")), "the local Gemini mock started (python3)"):
		_campaign()
		await _open()
		await _dialog_inputs()
		await _generate_and_use()
		await _sketch()
		await _drawn_lines()
		await _busy_guards()
		_close()
		mock.call("stop")
	OS.unset_environment(GeminiHttp.ENV_KEY)
	StandInJobs.dir_override = ""
	PortraitBudget.reset()
	CampaignRun.current = {}
	ConfigManager.base_dir_override = ""


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _until(cond: Callable, seconds: float = 20.0) -> bool:
	var stop := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not cond.call():
		if Time.get_ticks_msec() > stop:
			return false
		await t.process_frame
	return true


## Waits until the worker tasks (grid checks, JPEG encoding) are done and their results arrived.
func _workers_done() -> void:
	var media: Node = t.root.get_node_or_null(^"Media")
	await _until(func() -> bool: return media == null or (media.get("_tasks") as Array).is_empty())
	await _frames(5)


## Starts "Use this map" without waiting for it: {res, done}.
func _start_save(d: StandInDialog) -> Dictionary:
	var box := {"res": {}, "done": false}
	(func() -> void:
		box["res"] = await d.use_map()
		box["done"] = true).call()
	return box


## The launcher's open question, if any.
func _asking() -> ConfirmationDialog:
	for c in launcher.get_children():
		if c is ConfirmationDialog and (c as ConfirmationDialog).visible and not c.is_queued_for_deletion():
			return c
	return null


static func _scroll_of(c: Control) -> ScrollContainer:
	var n := c.get_parent()
	while n != null and not n is ScrollContainer:
		n = n.get_parent()
	return n as ScrollContainer


func _campaign() -> void:
	camp = CampaignStore.create_campaign({"title": "Witchwood Road", "code": "WWR"})
	var ch := CampaignStore.add_chapter(camp, "Goblin Trails")
	ambush = CampaignStore.add_encounter(camp, ch, "Goblin Ambush", {"notes": NOTES,
		"read_aloud": [{"title": "The road", "text": "Two dead horses block the road."}]})
	other = CampaignStore.add_encounter(camp, ch, "Crowfoot Hideout")


func _open() -> void:
	launcher = load("res://scenes/launcher.tscn").instantiate()
	t.root.add_child(launcher)
	await _frames(2)
	launcher.tab_container.current_tab = 5
	var tab := launcher.campaign_tab
	tab.select_campaign(camp)
	tab.select_encounter(CampaignStore.encounter_id(ambush.get_base_dir().get_file(), ambush.get_file()))
	tab.detail.message.connect(func(text: String, kind: StringName) -> void: messages.append([text, kind]))
	await _frames(2)


func _close() -> void:
	if launcher != null and is_instance_valid(launcher):
		t.root.remove_child(launcher)
		launcher.free()
	launcher = null


func _dialog() -> StandInDialog:
	return launcher.campaign_tab.current_dialog() as StandInDialog


func _map_png(path: String, w: int, h: int, cell: float = 0.0) -> void:
	var img := Image.create(24, 16, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for y in 16:
		for x in 24:
			var v := rng.randf_range(0.35, 0.75)
			img.set_pixel(x, y, Color(v * 0.8, v, v * 0.6))
	img.resize(w, h, Image.INTERPOLATE_CUBIC)
	if cell > 0.0:
		var x := 0.0
		while x < w:
			img.fill_rect(Rect2i(roundi(x), 0, 2, h), Color(0.05, 0.05, 0.05))
			x += cell
		var y := 0.0
		while y < h:
			img.fill_rect(Rect2i(0, roundi(y), w, 2), Color(0.05, 0.05, 0.05))
			y += cell
	img.save_png(path)


func _dialog_inputs() -> void:
	t.section("AI map dialog: from the encounter, the plan, the price, the approval")
	var tab := launcher.campaign_tab
	var detail := tab.detail
	var pm := detail.add_map_btn.get_popup()
	t.check(pm.get_item_index(4) >= 0 and pm.get_item_text(pm.get_item_index(4)).contains("AI map") and pm.get_item_index(5) >= 0,
		"＋ Map ▾ offers an AI map and Animate this map")
	detail.add_map_btn.about_to_popup.emit()
	t.check(pm.is_item_disabled(pm.get_item_index(5)) and detail.preview.empty_text.contains("AI map"), "no map yet: nothing to animate")
	t.check(_item(tab, "map").contains("AI map"), "the checklist mentions the AI map (%s)" % _item(tab, "map"))
	pm.id_pressed.emit(4)
	await _frames(2)
	var d := _dialog()
	if not t.check(d != null and d.visible and d.title.contains("Goblin Ambush"), "the dialog opens for the encounter"):
		return
	t.check(d.description_edit.text == "Goblin Ambush.\n" + NOTES, "the description starts from the title and the notes")
	var fm := d.fill_btn.get_popup()
	t.check(fm.item_count == 2 and fm.get_item_text(1).contains("The road"), "Fill from ▾: the notes and each read-aloud text")
	fm.id_pressed.emit(100)
	t.check(d.description_edit.text == "Two dead horses block the road.", "a read-aloud text replaces the description")
	fm.id_pressed.emit(0)
	t.check(d.plan_label.text.contains("3:2") and d.plan_label.text.contains("30 × 20 squares of 5 ft (150 × 100 ft)"),
		"the plan: a 3:2 picture, 30 × 20 squares (%s)" % d.plan_label.text)
	d.cols_spin.value = 24
	t.check(d.plan_label.text.contains("25 × 20") and d.plan_label.text.contains("1 more across"), "24 × 20 asked: one more column for 5:4")
	d.cols_spin.value = 30
	t.check(await _until(func() -> bool: return d.choice_option.item_count > 0), "the free model list arrived")
	t.check(d.choice_option.item_count == StandInCatalog.CHOICES.size() and d.selected_size() == "1K" and d.price_label.text.contains("$0.03"),
		"%d choices, a draft first at about $0.03" % d.choice_option.item_count)
	t.check(d.generate_btn.disabled and d.generate_btn.tooltip_text.contains("approval") and not d.approve_check.button_pressed,
		"Generate waits for the DM's approval")
	d.select_choice(NB2, "2K")
	t.check(d.price_label.text.contains("Nano Banana 2 · 2K · about $0.10") and d.detail_label.text.contains("2528 × 1696 px")
		and d.detail_label.text.contains("84 px per square"), "a final: the price, the picture size, pixels per square")
	d.approve(true)
	t.check(not d.generate_btn.disabled and d.generate_btn.text == "✨ Generate ($0.10)", "approved: Generate ($0.10)")
	d.select_choice(NB2, "4K")
	t.check(not d.approve_check.button_pressed and d.generate_btn.disabled, "another price clears the approval")
	d.select_choice(NB2, "2K")
	t.check(d.prompt_label.text.contains("Scene: Goblin Ambush.") and d.prompt_label.text.contains("(no picture is sent)")
		and d.prompt_label.text.contains("Aspect ratio 3:2, 2K"), "Show what is sent: the prompt, no picture, 3:2 at 2K")
	t.check(d.review.preview.texture == null and d.review.use_btn.disabled, "nothing to review yet")


func _generate_and_use() -> void:
	t.section("AI map dialog: a picture from the mock, its grid, Use this map, Animate")
	var d := _dialog()
	var tab := launcher.campaign_tab
	var answer := base.path_join("answer.png")
	_map_png(answer, 2528, 1696)
	await mock.call("scenario", "png", answer)
	d.approve(true)
	t.check(d.generate() == OK and d.pipeline.is_busy() and d.generate_btn.disabled, "generating: one call at a time")
	t.check(await _until(func() -> bool: return not d.pipeline.is_busy() and not d.pipeline.current.is_empty()), "the picture came and was checked")
	await _frames(2)
	t.check(not d.approve_check.button_pressed and d.status_label.text.begins_with("Done"), "the approval is cleared after the call (%s)" % d.status_label.text)
	t.check(d.review.preview.texture != null and int(d.review.preview.calibration.get("cols", 0)) == 30 and int(d.review.preview.calibration.get("rows", 0)) == 20
		and d.review.check_label.text.contains("no grid lines") and d.review.results_list.item_count == 1 and not d.review.use_btn.disabled,
		"the review: the map with its 30 × 20 grid, no lines found, one picture (%s)" % d.review.check_label.text)
	t.check(PortraitBudget.spent_usd > 0.05 and d.budget_label.text == PortraitBudget.text(), "the budget line counts it (%s)" % d.budget_label.text)
	var saved := [""]
	d.map_saved.connect(func(f: String, _p: String) -> void: saved[0] = f)
	var box := _start_save(d)
	t.check(d.pipeline.is_saving() and d.review.use_btn.disabled and d.review.discard_btn.disabled and d.review.layout_btn.disabled
		and d.review.plan_choice.disabled and d.review.drawn_choice.disabled and d.review.results_list.is_item_disabled(0)
		and d.generate_btn.disabled and d.generate_btn.tooltip_text.contains("being saved") and d.status_label.text.begins_with("Saving"),
		"while it saves, the grid choice, the pictures, Discard, Use as layout and Generate wait (%s)" % d.status_label.text)
	d.discard_current()
	t.check(await _until(func() -> bool: return box["done"]), "Use this map finished")
	var res: Dictionary = box["res"]
	var file := "WWR 1.1 Goblin Ambush - 30x20.jpg"
	t.check(res.get("ok", false) and saved[0] == file and FileAccess.file_exists(ambush.path_join(file)) and d.pipeline.results().size() == 1
		and not d.review.results_list.is_item_disabled(0), "Use this map: %s in the encounter folder (Discard during the save did nothing)" % file)
	await _frames(3)
	t.check(d.review.done_box.visible and d.review.done_label.text.contains("exact grid") and d.review.done_label.text.contains("this encounter's map"),
		"the dialog says where it went (%s)" % d.review.done_label.text)
	t.check(tab.detail.selected_map_file() == file and _state(tab, "map") == "ok" and _state(tab, "grid") == "ok",
		"the Campaign tab shows it; map and grid are ready")
	t.check(d.review.use_btn.disabled and d.review.use_btn.tooltip_text.contains(file), "the same picture is not saved twice")
	d.review.animate_btn.pressed.emit()
	await _frames(3)
	var anim := tab.detail.animate_dialog
	t.check(anim != null and anim.visible and str(anim.call("get_map_path")).ends_with(file) and (not is_instance_valid(d) or not d.visible),
		"🎬 Animate… closes the dialog and opens the Animate dialog for the new map")
	t.check(anim != null and anim.call("get_grid") == Vector2i(30, 20) and CampaignStore.upload_refusal(ambush.path_join(file)) == "",
		"with its 30 × 20 grid; Veo may take it (rights ai)")
	var veo_url: String = (anim.get("pipeline") as VeoPipeline).get_client().base_url if anim != null else ""
	t.check(veo_url == str(mock.get("base")), "its Veo tab asks the local mock for the models, never Google (%s)" % veo_url)
	if anim != null:
		anim.hide()
	await _frames(2)
	tab.detail.add_map_btn.about_to_popup.emit()
	var pm := tab.detail.add_map_btn.get_popup()
	t.check(not pm.is_item_disabled(pm.get_item_index(5)), "Animate this map is offered for the map now")
	pm.id_pressed.emit(4)
	await _frames(2)
	var again := _dialog()
	t.check(again != null and again.review.results_list.item_count == 1 and again.description_edit.text.begins_with("Goblin Ambush.")
		and again.selected_size() == "2K", "opened again: the picture, the description and the choice come back")


func _sketch() -> void:
	t.section("AI map dialog: a photo of the DM's own sketch")
	var d := _dialog()
	var photo := base.path_join("sketch.jpg")
	var img := Image.create(1600, 1200, false, Image.FORMAT_RGB8)
	img.fill(Color(0.95, 0.94, 0.9))
	img.fill_rect(Rect2i(200, 200, 900, 12), Color(0.1, 0.1, 0.15))
	img.save_jpg(photo, 0.9)
	var full := d.size
	for h: int in [690, 560]: # the dialog at 1280 × 720, and on a smaller window
		d.size = Vector2i(1240, h)
		await _frames(2)
		t.check(d.choose_sketch(photo) == OK, "a sketch chosen in a dialog %d px tall" % h)
		await _frames(3)
		var scroll := _scroll_of(d.own_check)
		t.check(scroll != null and scroll.get_global_rect().encloses(d.own_check.get_global_rect()) and d.own_check.get_index() < d.layout_rect.get_index(),
			"\"This is my own sketch\" is in view, above the picture (%s in %s)" % [d.own_check.get_global_rect(),
			scroll.get_global_rect() if scroll != null else Rect2()])
	d.size = full
	await _frames(2)
	t.check(d.layout_rect.visible and d.own_check.visible and not d.own_check.button_pressed
		and d.layout_label.text.contains("without EXIF"), "the sketch is shown, re-encoded, not yet confirmed")
	d.approve(true)
	t.check(d.generate_btn.disabled and d.status_label.text.contains("Confirm that the sketch"), "Generate waits for the DM's word that it is theirs")
	d.own_check.button_pressed = true
	t.check(d.status_label.text == "" and not d.generate_btn.disabled and d.prompt_label.text.contains("my own rough sketch"),
		"confirmed: the prompt follows its layout")
	d.rotate_right_btn.pressed.emit()
	t.check(d.pipeline.layout.get_size() == Vector2i(1152, 1536), "⟳ turns it a quarter")
	d.clear_layout_btn.pressed.emit()
	t.check(not d.layout_rect.visible and not d.pipeline.has_layout() and not d.approve_check.button_pressed, "✕ sends no layout (the price is approved again)")


func _drawn_lines() -> void:
	t.section("AI map dialog: a picture with its own grid lines")
	var d := _dialog()
	var lined := base.path_join("lined.png")
	_map_png(lined, 1264, 848, 64.0)
	await mock.call("scenario", "png", lined)
	d.select_choice("gemini-3.1-flash-lite-image", "1K")
	d.approve(true)
	d.generate()
	var second := func() -> bool: return not d.pipeline.is_busy() and int(d.pipeline.current.get("index", -1)) == 1
	t.check(await _until(second), "the second picture came")
	await _frames(2)
	t.check(d.review.grid_row.visible and d.review.check_label.text.contains("its own grid lines") and d.review.drawn_choice.button_pressed
		and int(d.review.preview.calibration.get("cols", 0)) == 20, "other lines: the choice is offered, the drawn 20 × 13 grid first")
	d.review.plan_choice.button_pressed = true
	t.check(int(d.review.preview.calibration.get("cols", 0)) == 30 and d.pipeline.current["use"] == StandInGrid.USE_PLAN, "or the planned 30 × 20")
	d.review.drawn_choice.button_pressed = true
	var box := _start_save(d)
	d.review.plan_choice.button_pressed = true # forced while the save runs
	t.check(await _until(func() -> bool: return box["done"]), "Use this map finished")
	await _frames(1)
	var res: Dictionary = box["res"]
	var file := str(res.get("file", ""))
	var saved := Image.load_from_file(ambush.path_join(file)) if file != "" else null
	var entry := ConfigManager.get_map_entry(CampaignStore.root_dir(), file)
	var grid: Dictionary = (entry.get("scan_data", {}) as Dictionary).get("v2_grid", {})
	var px: Array = grid.get("image_px", [])
	t.check(res.get("ok", false) and file.ends_with(" (AI) - 20x13.jpg") and saved != null and entry.get("w") == 20 and entry.get("h") == 13
		and px.size() == 2 and int(px[0]) == saved.get_width() and int(px[1]) == saved.get_height() and d.pipeline.current["use"] == StandInGrid.USE_DRAWN
		and d.review.drawn_choice.button_pressed and d.review.done_label.text.contains("aligned to the lines"),
		"the grid ticked during the save is ignored: the drawn 20 × 13 grid is saved with its own picture (%s)" % file)
	d.review.results_list.item_selected.emit(0)
	t.check(await _until(func() -> bool: return int(d.pipeline.current.get("index", -1)) == 0), "picking the first picture reviews it again")
	await _frames(1)
	t.check(not d.review.grid_row.visible and d.review.results_list.get_selected_items() == PackedInt32Array([0]), "it has no lines")


func _busy_guards() -> void:
	t.section("while a call runs: no table, no other encounter's dialog, the launcher asks before it goes; closing keeps the call")
	var d := _dialog()
	var tab := launcher.campaign_tab
	await mock.call("scenario", "hang", base.path_join("answer.png"), 3.0)
	d.select_choice(NB2, "2K")
	d.approve(true)
	d.generate()
	t.check(d.pipeline.is_busy(), "a call runs")
	d.hide()
	await _frames(2)
	t.check(tab.detail.start_selected() == ERR_BUSY and messages[-1][0].contains("still being made"), "Run waits for the AI map")
	await _leaving_asks()
	tab.select_encounter(CampaignStore.encounter_id(other.get_base_dir().get_file(), other.get_file()))
	await _frames(1)
	t.check(tab.detail.open_stand_in() == null and messages[-1][0].contains("being made"), "another encounter's AI map waits too")
	var pipeline := tab.detail.stand_in
	t.check(await _until(func() -> bool: return not pipeline.is_busy(), 15.0) and pipeline.results().size() == 3,
		"the closed dialog's call ended and its picture stays with the encounter")
	var checking := pipeline.get_state() == StandInPipeline.STATE_CHECKING
	var d2 := tab.detail.open_stand_in()
	t.check(checking and d2 != null and d2.review.results_list.item_count == 0 and d2.description_edit.text == "Crowfoot Hideout.",
		"now the other encounter's dialog opens at once, with its own (empty) job, while the picture's grid check runs")
	await _workers_done()
	if d2 != null:
		t.check(d2.review.preview.texture == null and d2.review.use_btn.disabled and pipeline.current.is_empty() and d2.review.results_list.item_count == 0,
			"the first encounter's picture never shows up in it")
		var res: Dictionary = await d2.use_map()
		t.check(not res.get("ok", true) and CampaignScanner.map_files(other).is_empty()
			and not FileAccess.get_file_as_string(other.path_join("encounter.json")).contains("stand_in"), "and nothing is saved into it (%s)" % res.get("error", ""))
		d2.hide()
	await _frames(1)
	tab.select_encounter(CampaignStore.encounter_id(ambush.get_base_dir().get_file(), ambush.get_file()))
	await _frames(1)
	var d3 := tab.detail.open_stand_in()
	var back := d3 != null and await _until(func() -> bool: return int(d3.pipeline.current.get("index", -1)) == 2)
	await _frames(1)
	t.check(back and d3.review.results_list.item_count == 3 and d3.review.preview.texture != null and not d3.review.use_btn.disabled,
		"back in the first encounter, its new picture is under review, ready to use")
	if d3 != null:
		d3.hide()
	await _frames(1)


## The Maps tab's ▶ Launch and Start fresh ask first: leaving the launcher would drop the running call.
func _leaving_asks() -> void:
	var tab_before := launcher.tab_container.current_tab
	launcher.tab_container.current_tab = launcher.map_tab.get_index()
	await _frames(1)
	t.check(launcher.select_map_file("Forest", LIBRARY_MAP) and S.encounter == null, "a library map on the Maps tab")
	launcher.launch_btn.pressed.emit()
	var ask := _asking()
	t.check(ask != null and ask.title == "AI map in progress" and ask.dialog_text.contains("paid call") and ask.dialog_text.contains("Launch anyway?")
		and S.encounter == null, "▶ Launch asks first: leaving the launcher drops the paid call")
	if ask != null:
		ask.get_cancel_button().pressed.emit()
	await _frames(1)
	t.check(_asking() == null and S.encounter == null and launcher.campaign_tab.ai_map_busy(), "Cancel: the launcher stays, the call goes on")
	launcher._start_fresh()
	ask = _asking()
	t.check(ask != null and ask.title == "AI map in progress" and ask.dialog_text.contains("Start fresh anyway?") and S.encounter == null,
		"Start fresh asks too")
	if ask != null:
		ask.get_cancel_button().pressed.emit()
	await _frames(1)
	var went := [0]
	launcher._launch(func() -> void: went[0] += 1)
	ask = _asking()
	if ask != null:
		ask.get_ok_button().pressed.emit()
	await _frames(1)
	t.check(went[0] == 1 and _asking() == null and S.encounter != null, "Launch anyway goes")
	S.end_encounter()
	launcher.tab_container.current_tab = tab_before
	await _frames(1)


func _item(tab: CampaignTab, key: String) -> String:
	for i: Dictionary in tab.detail.readiness.get("items", []):
		if i["key"] == key:
			return str(i["text"])
	return ""


func _state(tab: CampaignTab, key: String) -> String:
	for i: Dictionary in tab.detail.readiness.get("items", []):
		if i["key"] == key:
			return str(i["state"])
	return ""
