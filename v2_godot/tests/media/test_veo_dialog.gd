extends "res://tests/media/veo_test_base.gd"
## AnimateMapDialog tests against the local mock: both tabs, saved living settings, the Veo tab's gating, a full
## generation up to "Open in tabletop", drift rejection, the safety filter, hide-while-running and resume.

var dlg: AnimateMapDialog


func suite_sandbox() -> String:
	return "user://test_veo_dialog"


func run_tests() -> void:
	AnimateVeoTab.clear_models_cache()
	dlg = AnimateMapDialog.new()
	dlg.veo_base_url = mock_base
	dlg.project_root = sandbox
	dlg.pipeline.jobs_dir = sandbox_res + "/jobs"
	dlg.pipeline.living_cache_dir = sandbox_res + "/living_maps"
	dlg.pipeline.media = media
	dlg.living_tab.preview.cache_dir = sandbox_res + "/living_maps"
	dlg.veo_tab.prefs_path = sandbox_res + "/veo_dialog.cfg"
	root.add_child(dlg)
	var c := dlg.pipeline.get_client()
	c.poll_interval_s = 0.2
	c.max_backoff_s = 0.3
	await test_open_and_tabs()
	await test_living_tab()
	await test_veo_gating()
	await test_generate_through_dialog()
	await test_rejection_and_filter()
	await test_hidden_and_resume()
	await test_import_and_grid()
	await test_video_source()
	dlg.queue_free()
	await frames(2)


func test_open_and_tabs() -> void:
	print("\n== dialog: open")
	var tabs := dlg.get_node("Tabs") as TabContainer
	check(tabs.get_tab_title(0) == "Living map (free)" and tabs.get_tab_title(1) == "Veo AI video (paid)", "two tabs: living map and Veo")
	dlg.open_for_map(map_path(), COLS, ROWS, slib.path_join("Forest"))
	check(dlg.visible and dlg.title.contains(MAP_FILE) and dlg.get_map_path() == map_path(), "open_for_map shows the dialog for the map")
	check(dlg.theme != null and dlg.theme.has_stylebox("panel", "AcceptDialog"), "themed (dark media theme)")
	var ok := await wait_until(func() -> bool: return dlg.living_tab.preview.is_loaded(), 30.0)
	check(ok and dlg.living_tab.preview.get_coverage().get("foliage", 0.0) > 0.2, "living preview loaded with the map analysis")


func test_living_tab() -> void:
	print("\n== dialog: living map tab")
	var lt := dlg.living_tab
	var cfg_path := slib.path_join("config.json")
	var before := AdventureConfigPatch.read(cfg_path)
	check(float(lt.get_settings().foliage) == 1.0 and float(lt.get_settings().fire) == 0.0 and lt.get_overrides().is_empty(),
		"automatic values from the analysis (foliage on, fire off), no overrides yet")
	lt.set_value("weather", "rain")
	lt.set_value("fog", 0.3)
	await frames(3)
	var stats := lt.preview.get_layer().get_stats() if lt.preview.get_layer() else {}
	check(stats.get("particles", {}).has("weather"), "the preview shows the change live (rain particles)", str(stats))
	var saved := []
	dlg.living_settings_saved.connect(func(p: String, o: Dictionary) -> void: saved.append([p, o]))
	var r := lt.save_settings()
	var after := AdventureConfigPatch.read(cfg_path)
	var entry: Dictionary = after.data.maps.get(MAP_FILE, {})
	check(r.ok and entry.get("living") == {"weather": "rain", "fog": 0.3} and entry.get("w") == 20,
		"saved as maps[<file>].living, the rest of the entry kept", str(entry))
	check(saved.size() == 1 and saved[0][0] == map_path() and saved[0][1] == {"weather": "rain", "fog": 0.3},
		"living_settings_saved(map_path, overrides) emitted")
	var d: Dictionary = after.data
	d.maps[MAP_FILE].erase("living")
	check(AdventureConfigPatch.stringify(d, 4, after.lexemes) == before.text, "nothing else in config.json changed")
	lt.reset_to_auto()
	check(lt.get_overrides().is_empty() and String(lt.get_settings().weather) == "none", "reset to automatic")
	lt.save_settings()


func test_veo_gating() -> void:
	print("\n== dialog: Veo tab gating")
	var vt := dlg.veo_tab
	dlg.show_tab(&"veo")
	var ok := await wait_until(func() -> bool: return vt.get_block_reason() == "Tick the cost confirmation to enable Generate.", 30.0)
	check(ok, "after the model list and ffmpeg check, only the cost confirmation is missing", vt.get_block_reason())
	check(vt.get_selected_model() == VeoCatalog.DEFAULT_MODEL and is_equal_approx(vt.get_cost(), 0.40)
		and vt.get_confirm_text() == "I understand this generation costs about $0.40", "default Lite 720p 8 s: $0.40, stated in the confirmation")
	check(not vt.is_generate_enabled(), "Generate is disabled without the confirmation")
	vt.set_confirmed(true)
	check(vt.is_generate_enabled(), "the confirmation enables Generate")
	vt.select_resolution("1080p")
	check(is_equal_approx(vt.get_cost(), 0.64) and not vt.is_generate_enabled() and vt.get_confirm_text().ends_with("$0.64"),
		"changing the price clears the confirmation (Lite 1080p $0.64)")
	vt.set_confirmed(true)
	check(vt.select_model("veo-3.1-fast-generate-preview") and is_equal_approx(vt.get_cost(), 0.96) and not vt.is_generate_enabled(),
		"Fast 1080p $0.96 needs a new confirmation")
	vt.select_model(VeoCatalog.DEFAULT_MODEL)
	vt.select_resolution("720p")
	# prompt limits
	vt.prompt.set_classic(true)
	await frames(1)
	check(vt.prompt.get_prompt().contains("[EXCLUSIONS]") and vt.prompt.get_tokens() <= 480, "classic V1 template (compact) fits the limit")
	vt.prompt.set_full_v1(true)
	vt.set_confirmed(true)
	check(not vt.is_generate_enabled() and vt.get_block_reason().contains("too long"), "V1's full text is refused as too long", vt.get_block_reason())
	vt.prompt.set_full_v1(false)
	vt.prompt.set_classic(false)
	check(vt.prompt.get_source() == "auto" and vt.prompt.get_prompt().contains("leaves and grass"), "automatic prompt from the analysis")
	# no key
	OS.set_environment("GEMINI_API_KEY", "")
	dlg.open_for_map(map_path(), COLS, ROWS, slib.path_join("Forest"))
	vt.set_confirmed(true)
	check(not vt.is_generate_enabled() and vt.get_block_reason() == "Add your Gemini API key first (🔑 API key in the launcher).", "no key: Generate stays disabled")
	OS.set_environment("GEMINI_API_KEY", key)
	# model list unreachable
	AnimateVeoTab.clear_models_cache()
	dlg.veo_base_url = "http://127.0.0.1:9/v1beta"
	dlg.open_for_map(map_path(), COLS, ROWS, slib.path_join("Forest"))
	ok = await wait_until(func() -> bool: return vt.get_block_reason() == "The model list could not be loaded.", 20.0)
	check(ok, "network error on the model list: explained, Generate disabled", vt.get_block_reason())
	dlg.veo_base_url = mock_base
	dlg.open_for_map(map_path(), COLS, ROWS, slib.path_join("Forest"))
	ok = await wait_until(func() -> bool: return vt.get_block_reason() == "Tick the cost confirmation to enable Generate.", 20.0)
	check(ok, "reopening with the network back validates the models again")


func test_generate_through_dialog() -> void:
	print("\n== dialog: generate, import, open in tabletop")
	var vt := dlg.veo_tab
	await scenario("ok")
	var imported := []
	var generated := []
	dlg.map_imported.connect(func(p: String) -> void: imported.append(p))
	dlg.map_generated.connect(func(p: String) -> void: generated.append(p))
	var n0 := (await mock_requests()).size()
	vt.press_generate()
	check((await mock_requests()).size() == n0 and not dlg.is_busy(), "Generate does nothing without the confirmation")
	vt.set_confirmed(true)
	vt.press_generate()
	check(dlg.is_busy() and not vt.is_generate_enabled() and vt.get_confirm_text().contains("$0.40"), "generation started")
	await wait_until(func() -> bool: return vt.get_block_reason() != "" and not dlg.is_busy() or dlg.pipeline.get_stage() == VeoPipeline.STAGE_GENERATING, 30.0)
	vt.set_confirmed(true)
	check(not vt.is_generate_enabled() and vt.get_block_reason().begins_with("Working"), "no second generation while one is running")
	var ok := await wait_until(func() -> bool: return not imported.is_empty(), 120.0)
	var out := map_path().get_base_dir().path_join("Witchs Herbgarden - 32x22 (animated).mp4")
	check(ok and imported == [out] and FileAccess.file_exists(out), "map_imported(path) after the pipeline finished", str(imported))
	await frames(2)
	var actions := vt.result_panel.get_actions()
	check(actions.open and not actions.import_anyway and not actions.resume, "result offers 'Open in tabletop'", str(actions))
	check(not vt.is_generate_enabled() and vt.get_block_reason() == "Tick the cost confirmation to enable Generate.",
		"the confirmation was used up: the next generation must be confirmed again", vt.get_block_reason())
	var entry := AdventureConfigPatch.get_map_entry(slib, out.get_file())
	check(entry == {"w": COLS, "h": ROWS, "scale": 1.0, "scan_data": {}}, "V1 adventure config entry with the source grid", str(entry))
	vt.result_panel.press(&"open")
	check(generated == [out] and not dlg.visible, "'Open in tabletop' emits map_generated(path) and closes the dialog")
	dlg.open_for_map(map_path(), COLS, ROWS, slib.path_join("Forest"))


func test_rejection_and_filter() -> void:
	print("\n== dialog: rejected clip and safety filter")
	var vt := dlg.veo_tab
	await wait_until(func() -> bool: return vt.get_block_reason() == "Tick the cost confirmation to enable Generate.", 20.0)
	await scenario("ok", sample_pan)
	vt.set_confirmed(true)
	vt.press_generate()
	await wait_until(func() -> bool: return not dlg.is_busy() and not vt.get_result().is_empty(), 60.0)
	var r := vt.get_result()
	check(r.get("stage") == VeoPipeline.STAGE_REJECTED and vt.result_panel.get_actions().import_anyway, "a moving map is rejected; 'Import anyway' offered", str(r.get("error")))
	var imported := []
	dlg.map_imported.connect(func(p: String) -> void: imported.append(p))
	vt.result_panel.press(&"import_anyway")
	var ok := await wait_until(func() -> bool: return not imported.is_empty(), 60.0)
	check(ok and FileAccess.file_exists(String(imported[0])), "'Import anyway' imports it (no new generation)")
	await scenario("block")
	await wait_until(func() -> bool: return vt.get_block_reason() == "Tick the cost confirmation to enable Generate.", 20.0)
	vt.set_confirmed(true)
	vt.press_generate()
	await wait_until(func() -> bool: return not dlg.is_busy() and not vt.get_result().is_empty() and vt.get_result().get("stage") != VeoPipeline.STAGE_DONE, 60.0)
	r = vt.get_result()
	check(not r.get("ok", true) and String(r.error).contains("safety filter") and not vt.result_panel.get_actions().resume,
		"safety filter: reason shown, nothing to resume", String(r.get("error", "")))
	await scenario("ok")


func test_hidden_and_resume() -> void:
	print("\n== dialog: hidden while running, interrupted and resumed")
	var vt := dlg.veo_tab
	await wait_until(func() -> bool: return vt.get_block_reason() == "Tick the cost confirmation to enable Generate.", 20.0)
	var imported := []
	dlg.map_imported.connect(func(p: String) -> void: imported.append(p))
	vt.set_confirmed(true)
	vt.press_generate()
	dlg.hide()
	var ok := await wait_until(func() -> bool: return not imported.is_empty(), 90.0)
	check(ok and not dlg.visible, "closing the dialog does not stop the generation (it finishes and imports)")
	dlg.open_for_map(map_path(), COLS, ROWS, slib.path_join("Forest"))
	# interrupted: the network drops while waiting
	dlg.pipeline.get_client().max_poll_errors = 2
	await scenario("drop_poll")
	await wait_until(func() -> bool: return vt.get_block_reason() == "Tick the cost confirmation to enable Generate.", 20.0)
	vt.set_confirmed(true)
	vt.press_generate()
	await wait_until(func() -> bool: return not dlg.is_busy() and not vt.get_result().is_empty() and not vt.get_result().get("ok", false), 60.0)
	check(vt.result_panel.get_actions().resume, "lost network: 'Resume' offered", String(vt.get_result().get("error", "")))
	await scenario("ok", "", 0, true)
	# a new dialog session (e.g. after a restart) offers the interrupted job
	dlg.hide()
	dlg.open_for_map(map_path(), COLS, ROWS, slib.path_join("Forest"))
	check(vt.is_resume_offered(), "reopening offers to resume the interrupted generation")
	imported.clear()
	vt.press_resume_offer()
	ok = await wait_until(func() -> bool: return not imported.is_empty(), 60.0)
	check(ok and not vt.is_resume_offered(), "resumed and imported without a new submission")
	dlg.pipeline.get_client().max_poll_errors = 6


func test_import_and_grid() -> void:
	print("\n== dialog: importing a clip made elsewhere, grid resolution, copy")
	var vt := dlg.veo_tab
	await wait_until(func() -> bool: return vt.get_block_reason() == "Tick the cost confirmation to enable Generate.", 20.0)
	var n0 := (await mock_requests()).size()
	var imported := []
	dlg.map_imported.connect(func(p: String) -> void: imported.append(p))
	vt.import_video_file(sample_ok)
	check(dlg.is_busy() and not vt.is_generate_enabled() and vt.get_block_reason().begins_with("Working"), "import started (no confirmation needed: it is free)")
	var ok := await wait_until(func() -> bool: return not imported.is_empty(), 90.0)
	await frames(2)
	var r := vt.get_result()
	check(ok and r.get("ok", false) and vt.result_panel.get_actions().open and (await mock_requests()).size() == n0,
		"clip imported through the dialog, 'Open in tabletop' offered, nothing sent to the API", String(r.get("error", "")))
	check(String(r.get("warnings", [""])[0]).contains("shape") if not r.get("warnings", []).is_empty() else false,
		"the result explains why static areas were not pinned (clip not map-shaped)")
	vt.prompt.copy_prompt()   # headless clipboard is a no-op; the button must still behave
	# open_for_map with cols/rows 0: entry -> file name -> 20 x aspect (rows arrive with the decoded map)
	var noentry := slib.path_join("Forest/Mana Tree Copy.jpg")
	copy_file(map_path(), noentry)
	dlg.open_for_map(noentry, 0, 0, slib.path_join("Forest"))
	check(dlg.get_grid().x == 20, "no entry and no WxH in the name: 20 columns", str(dlg.get_grid()))
	ok = await wait_until(func() -> bool: return dlg.get_grid().y > 0, 30.0)
	check(ok and dlg.get_grid() == Vector2i(20, 14), "rows follow the map aspect once decoded", str(dlg.get_grid()))
	dlg.open_for_map(map_path(), 0, 0, slib.path_join("Forest"))
	var entry := AdventureConfigPatch.get_map_entry(slib, MAP_FILE)
	check(dlg.get_grid() == Vector2i(int(entry.w), int(entry.h)), "the adventure entry wins over the file name", str(dlg.get_grid()))
	dlg.open_for_map(map_path(), COLS, ROWS, slib.path_join("Forest"))


func test_video_source() -> void:
	print("\n== dialog: video map")
	var vid := slib.path_join("Forest/clip.mp4")
	copy_file(sample_ok, vid)
	dlg.open_for_map(vid, 20, 11, slib.path_join("Forest"))
	await frames(2)
	check(not dlg.veo_tab.is_generate_enabled() and dlg.veo_tab.get_block_reason() == "Veo animates still images only.",
		"Veo is not offered for video maps")
	check(dlg.get_current_tab() == &"veo", "tab selection is kept between openings")
