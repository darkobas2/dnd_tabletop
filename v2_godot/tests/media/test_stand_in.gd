extends "res://tests/lib/campaign_checks.gd"

## AI stand-in maps without paid calls: the prices, the grid plan (aspect ratios, whole squares), the grid check on
## synthetic pictures (no lines, lines at the planned size off the corner, other lines) with the crop and pad, the prompt,
## the job files, every gate of the pipeline against the local mock, a picture saved into a campaign encounter with its
## exact grid (map, variant, encounter.json, campaigns/config.json, what V1's scanner sees), layout pictures (the DM's
## sketch, a draft, a transparent drawing), refusals without retries, another encounter opened during a grid check, the
## save locking the picture and its grid, the per-map rights for Veo and the API key never on disk.

const Mock := preload("res://tests/media/gemini_mock.gd")
const JOBS := "user://test_sandbox/stand_in_jobs"
const PROBE := "res://tests/io/v1_campaign_probe.py"
const NB2 := "gemini-3.1-flash-image"
const LITE := "gemini-3.1-flash-lite-image"
const PRO := "gemini-3-pro-image"
const DESCRIPTION := "A forest road through tall pines; a fallen tree blocks the way and thick bushes line both sides."

var mock: RefCounted = null
var key := ""
var base := ""
var camp := ""
var chapter := ""
var media: Node = null


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	PortraitBudget.reset()
	StandInJobs.dir_override = JOBS
	media = root.get_node_or_null(^"Media")
	_test_catalog()
	_test_plan()
	_test_fit_and_check()
	_test_prompts()
	_test_jobs()
	base = _use_base("stand_in")
	camp = CampaignStore.create_campaign({"title": "Witchwood Road", "code": "WWR"})
	chapter = CampaignStore.add_chapter(camp, "Goblin Trails")
	mock = Mock.new()
	if check(await mock.call("start", self, sandbox_abs("mock")), "the local Gemini mock started (python3)"):
		key = str(mock.get("key"))
		await _test_gates()
		await _test_generate_and_save()
		await _test_layouts()
		await _test_refusals()
		await _test_review_race()
		await _test_save_locks()
		mock.call("stop")
	_test_transparent_sketch()
	_test_rights()
	_test_v1()
	_test_key_never_written()
	ConfigManager.base_dir_override = ""
	StandInJobs.dir_override = ""
	PortraitBudget.reset()
	reset_sandbox()
	finish()


func _test_catalog() -> void:
	section("catalog: pictures and prices")
	var want := {[LITE, "1K"]: 0.03, [NB2, "1K"]: 0.07, [NB2, "2K"]: 0.10, [NB2, "4K"]: 0.15, [PRO, "2K"]: 0.15, [PRO, "4K"]: 0.26}
	for k: Array in want:
		check(is_equal_approx(StandInCatalog.estimate_cost_usd(k[0], k[1]), want[k]), "%s %s: about $%.2f (got %.2f)" % [
			PortraitCatalog.label(k[0]), k[1], want[k], StandInCatalog.estimate_cost_usd(k[0], k[1])])
	check(is_equal_approx(StandInCatalog.estimate_cost_usd(NB2, "2K", 1), 0.10) and is_equal_approx(StandInCatalog.estimate_cost_usd(PRO, "4K", 1), 0.26),
		"a layout picture adds a fraction of a cent")
	check(StandInCatalog.estimate_cost_usd(LITE, "2K") < 0.0 and StandInCatalog.validate(LITE, "2K").contains("1K")
		and StandInCatalog.validate("gemini-2.5-flash-image", "1K").contains("not an image model this app can price")
		and StandInCatalog.estimate_cost_usd(NB2, "8K") < 0.0, "Lite makes 1K only; an unpriced model or size is refused")
	var models := [{"id": NB2, "methods": ["generateContent"]}, {"id": PRO, "methods": ["countTokens"]}]
	var avail := StandInCatalog.available(models)
	check(avail.size() == 3 and avail.all(func(c: Dictionary) -> bool: return c["model"] == NB2),
		"offered: the priced choices whose model the key may use for images")
	check(StandInCatalog.label(LITE, "1K") == "Draft · Nano Banana 2 Lite · 1K — about $0.03"
		and StandInCatalog.label(PRO, "4K").begins_with("Final · Nano Banana Pro · 4K"), "labels: draft or final, model, size, price")
	check(StandInCatalog.CHOICES[StandInCatalog.DEFAULT_DRAFT]["model"] == LITE and StandInCatalog.CHOICES[StandInCatalog.DEFAULT_FINAL]["size"] == "2K",
		"drafts on Lite, finals at 2K by default (ROADMAP B4)")


func _test_plan() -> void:
	section("grid plan: the nearest aspect ratio, whole squares, the area asked for")
	var aspects := {Vector2i(30, 20): "3:2", Vector2i(20, 20): "1:1", Vector2i(25, 20): "5:4", Vector2i(24, 18): "4:3",
		Vector2i(40, 22): "16:9", Vector2i(50, 21): "21:9", Vector2i(20, 30): "2:3", Vector2i(18, 32): "9:16", Vector2i(16, 20): "4:5"}
	for d: Vector2i in aspects:
		check(StandInGrid.nearest_aspect(d.x, d.y) == aspects[d], "%d × %d → %s" % [d.x, d.y, aspects[d]])
	var p := StandInGrid.plan(30, 20)
	check(p.cols == 30 and p.rows == 20 and p.aspect == "3:2" and not p.changed, "30 × 20 is a 3:2 picture as asked")
	p = StandInGrid.plan(24, 20)
	check(p.cols == 25 and p.rows == 20 and p.aspect == "5:4" and p.changed, "24 × 20 → 25 × 20 (5:4): one more column")
	p = StandInGrid.plan(40, 20)
	check(p.cols == 40 and p.rows == 23 and p.aspect == "16:9", "40 × 20 → 40 × 23 (16:9): rows = round(cols / aspect)")
	p = StandInGrid.plan(10, 40)
	check(p.cols == 23 and p.rows == 40 and p.aspect == "9:16", "10 × 40 → 23 × 40 (9:16): the long side stays")
	p = StandInGrid.plan(1, 500)
	check(p.asked == Vector2i(4, 100), "sizes are kept to 4-100 squares")
	var all_ok := true
	for c in range(4, 101, 3):
		for r in range(4, 101, 5):
			var q := StandInGrid.plan(c, r)
			var ratio: float = StandInGrid.ASPECTS[q.aspect]
			if int(q.cols) < c or int(q.rows) < r or (absf(int(q.cols) - int(q.rows) * ratio) > 0.5 and absf(int(q.rows) - int(q.cols) / ratio) > 0.5):
				all_ok = false
	check(all_ok, "every plan covers the squares asked for and fits its aspect ratio within half a square")
	check(StandInGrid.expected_px("3:2", "2K") == Vector2i(2528, 1696) and StandInGrid.expected_px("21:9", "4K") == Vector2i(6336, 2688)
		and StandInGrid.expected_px("9:16", "1K") == Vector2i(768, 1376), "picture sizes from Google's table")
	check(absf(StandInGrid.px_per_square(StandInGrid.plan(30, 20), "1K") - 1264.0 / 30.0) < 0.01, "pixels per square: 42 at 1K for 30 × 20")


func _test_fit_and_check() -> void:
	section("grid check: no lines, lines at the planned size, other lines; crop and pad")
	var plain := _ai_image(1264, 848, 0.0, Vector2.ZERO)
	var det := GridDetector.detect(plain, {"cols": 30, "rows": 20})
	var chk := StandInGrid.check(det, 30, 20, plain.get_size())
	check(chk["kind"] == StandInGrid.KIND_NONE and chk["default"] == StandInGrid.USE_PLAN, "a picture without lines: the planned grid (%s)" % det.get("notes", ""))
	var m := StandInGrid.make_map(plain, chk, 30, 20, chk["default"])
	var cal: Dictionary = m["cal"]
	check((m["image"] as Image).get_size() == Vector2i(1264, 842) and int(cal["cols"]) == 30 and int(cal["rows"]) == 20
		and absf(float(cal["cell_px"]) - 1264.0 / 30.0) < 0.001 and cal["origin"] == Vector2.ZERO and cal["source"] == "dm",
		"cropped to whole squares: 1264 × 842 px, 30 × 20 cells of 42.13 px from the corner")
	check(MapCalibration.fit_counts(float(cal["cell_px"]), Vector2.ZERO, Vector2(1264, 842)) == Vector2i(30, 20)
		and GridGeometry.rows_for(30, Vector2(1264, 842)) == 20, "the lattice and V1's grid (width / cols) agree on 30 × 20")
	check((m["image"] as Image).get_pixel(600, 0).is_equal_approx(plain.get_pixel(600, 3)), "the crop is centered (3 px off the top)")
	var wide := StandInGrid.fit(Vector2i(1376, 768), 40, 23)
	check((wide["rect"] as Rect2i).size == Vector2i(1335, 768) and (wide["rect"] as Rect2i).position == Vector2i(20, 0),
		"a 16:9 picture for 40 × 23: the sides lose 20 px each")
	var cell := 1264.0 / 30.0
	var lined := _ai_image(1264, 848, cell, Vector2(13, 9))
	det = GridDetector.detect(lined, {"cols": 30, "rows": 20})
	chk = StandInGrid.check(det, 30, 20, lined.get_size())
	check(chk["kind"] == StandInGrid.KIND_MATCHES and chk["default"] == StandInGrid.USE_DRAWN, "lines at the planned size are found (%.2f px at %s)" % [
		float(chk.get("cell", 0.0)), str(chk.get("origin", ""))])
	m = StandInGrid.make_map(lined, chk, 30, 20, StandInGrid.USE_DRAWN)
	cal = m["cal"]
	var out: Image = m["image"]
	check(int(cal["cols"]) == 30 and int(cal["rows"]) == 20 and m["padded"] and absf(float(cal["cell_px"]) - cell) < 0.3,
		"aligned: 30 × 20 cells, the partial edge cells padded (%d × %d px)" % [out.get_width(), out.get_height()])
	var on_line := 0
	var off_line := 0
	for k in [1, 5, 12, 20, 28]:
		var x := roundi(k * float(cal["cell_px"]))
		on_line += 1 if _dark_column(out, x) else 0
		off_line += 1 if _dark_column(out, x + roundi(float(cal["cell_px"]) * 0.5)) else 0
	check(on_line == 5 and off_line == 0, "the drawn lines now fall on the lattice from the corner (%d / 5 on, %d off)" % [on_line, off_line])
	var pad_w := out.get_width() - (1264 - 13)
	check(pad_w > 0 and out.get_pixel(out.get_width() - 1, 400).is_equal_approx(out.get_pixel(out.get_width() - 2 * pad_w, 400)),
		"the pad mirrors the picture's edge (%d px on the right)" % pad_w)
	var other := _ai_image(1264, 848, 64.0, Vector2(44, 12))
	det = GridDetector.detect(other, {"cols": 30, "rows": 20})
	chk = StandInGrid.check(det, 30, 20, other.get_size())
	check(chk["kind"] == StandInGrid.KIND_DIFFERS and absf(float(chk.get("cell", 0.0)) - 64.0) < 1.0 and int(chk["cols"]) == 20 and int(chk["rows"]) == 13,
		"other lines are found: 64 px, 20 × 13 squares (%s)" % JSON.stringify(chk))
	check(chk["default"] == (StandInGrid.USE_DRAWN if float(chk["confidence"]) >= StandInGrid.DRAWN_DEFAULT_CONF else StandInGrid.USE_PLAN),
		"the drawn grid is the default only when the detector is sure of it (%.2f)" % float(chk["confidence"]))
	var drawn := StandInGrid.make_map(other, chk, 30, 20, StandInGrid.USE_DRAWN)
	var planned := StandInGrid.make_map(other, chk, 30, 20, StandInGrid.USE_PLAN)
	check(int(drawn["cols"]) == 20 and int(drawn["rows"]) == 13 and drawn["cal"]["source"] == "detected"
		and int(planned["cols"]) == 30 and int(planned["rows"]) == 20, "either grid can be kept: the drawn 20 × 13 or the planned 30 × 20")
	var fake := {"source": "detected", "origin_px": Vector2.ZERO, "cols": 1, "rows": 1, "confidence": 0.9}
	var kinds := []
	for c: float in [12.0, 120.0, 64.0, 20.0]:
		fake["cell_px"] = c
		kinds.append(StandInGrid.check(fake, 30, 20, Vector2i(1264, 848))["kind"])
	check(kinds == [StandInGrid.KIND_NONE, StandInGrid.KIND_NONE, StandInGrid.KIND_DIFFERS, StandInGrid.KIND_DIFFERS],
		"lattices beyond 2.5× the planned cell either way are textures, not a grid (%s)" % str(kinds))
	var r := Rect2i(-20, -10, 120, 90)
	var src := _ai_image(100, 80, 0.0, Vector2.ZERO)
	var padded := StandInGrid.crop_pad(src, r)
	check(padded.get_size() == Vector2i(120, 90) and padded.get_pixel(20, 10).is_equal_approx(src.get_pixel(0, 0))
		and padded.get_pixel(19, 10).is_equal_approx(src.get_pixel(0, 0)) and padded.get_pixel(0, 10).is_equal_approx(src.get_pixel(19, 0)),
		"crop_pad: the picture at its place, mirrored into the pad")


func _test_prompts() -> void:
	section("prompt: the description, the size in feet, straight down, no grid or text")
	var text := StandInPrompts.build({"description": "  A ruined   chapel.\n\n\n\nMoss everywhere. ", "cols": 30, "rows": 20, "feet": 5,
		"style": "painted"})
	for part in ["top-down battle map", "Scene: A ruined chapel.\n\nMoss everywhere.", "150 feet wide and 100 feet tall",
			"30 by 20 squares of 5 feet", "straight down from directly above", "Do not draw grid lines or squares",
			"no text, letters, numbers, labels", "No people, creatures or tokens", "edge to edge", "Style: a hand-painted"]:
		check(text.contains(part), "the prompt says: %s" % part.replace("\n", "⏎"))
	check(not text.contains("Layout:"), "no layout sentence without a layout picture")
	check(StandInPrompts.build({"description": "x", "layout": StandInPrompts.LAYOUT_SKETCH}).contains("my own rough sketch")
		and StandInPrompts.build({"description": "x", "layout": StandInPrompts.LAYOUT_DRAFT}).contains("a draft of this map"),
		"a sketch's layout is followed, a draft is finished at full quality")
	check(StandInPrompts.build({"description": "x", "style": "ink"}).contains("ink linework") and StandInPrompts.STYLES.size() == 3,
		"three styles")
	check(StandInPrompts.clean_description("a".repeat(5000)).length() == StandInPrompts.MAX_DESCRIPTION, "descriptions are capped")
	check(StandInPrompts.description_from("Goblin Ambush", {"notes": "A forest road."}) == "Goblin Ambush.\nA forest road."
		and StandInPrompts.description_from("Cave", {"notes": "", "read_aloud": [{"title": "In", "text": "Water drips."}]}) == "Cave.\nWater drips."
		and StandInPrompts.description_from("Hall", {}) == "Hall.", "the first description: the title, then the notes or the first read-aloud text")
	var ready_made := {TemplateInstaller.KEY: {"id": "x"}, "read_aloud": [{"title": "Arrival", "text": "Snow sifts from the pines."}],
		"notes": "The campaign: A road gone quiet.\n\nHooks:\n• A bounty.\n\nThe Ridge Road: Wolves first.\n\nTactics: They circle."
			+ "\n\nTerrain: Deep snow; the lodge has two doors.\n\nSecrets: The ranger lies.\n\nParty size — 3 characters: no wolf 4."}
	var d := StandInPrompts.description_from("Wolves at the Lodge", ready_made)
	check(d == "Wolves at the Lodge.\nSnow sifts from the pines.\nTerrain: Deep snow; the lodge has two doors.",
		"a ready-made encounter: its first read-aloud text and its terrain, never its story, secrets or party sizes (%s)" % d.replace("\n", "⏎"))
	ready_made.erase("read_aloud")
	check(StandInPrompts.description_from("Lodge", ready_made) == "Lodge.\nTerrain: Deep snow; the lodge has two doors.",
		"…the terrain alone without a read-aloud text")


func _test_jobs() -> void:
	section("jobs: one per encounter, files owner-only, pruned after 7 days")
	var a := StandInJobs.create(JOBS, "/x/enc_a", "A")
	var b := StandInJobs.create(JOBS, "/x/enc_b", "B")
	check(not a.is_empty() and not b.is_empty() and StandInJobs.is_valid_id(str(a["id"])) and StandInJobs.for_encounter(JOBS, "/x/enc_b")["id"] == b["id"],
		"a job per encounter, found again by its folder")
	var png := _ai_image(64, 48, 0.0, Vector2.ZERO).save_png_to_buffer()
	var p := StandInJobs.add_result(JOBS, a, png, "image/png", {"model": NB2})
	var p2 := StandInJobs.add_result(JOBS, a, png, "image/jpeg", {"model": LITE})
	check(p.ends_with("result_1.png") and p2.ends_with("result_2.jpg") and (FileAccess.get_unix_permissions(p) & 63) == 0
		and StandInJobs.result_path(JOBS, a, 1) == p2, "results numbered, owner-only")
	StandInJobs.remove_result(JOBS, a, 0)
	check(not FileAccess.file_exists(p) and (StandInJobs.load_job(JOBS, str(a["id"]))["results"] as Array).size() == 1
		and StandInJobs.add_result(JOBS, a, png, "image/png", {}).ends_with("result_3.png"), "a removed result never gives its number to a new one")
	check(StandInJobs.store_layout(JOBS, a, Image.create(10, 10, false, Image.FORMAT_RGB8).save_jpg_to_buffer(), {"kind": "sketch"}) == OK
		and not StandInJobs.load_layout(JOBS, a).is_empty(), "the layout picture is stored with the job")
	StandInJobs.remove_layout(JOBS, a)
	check(StandInJobs.load_layout(JOBS, a).is_empty() and (a["layout"] as Dictionary).is_empty(), "and removed")
	var now := Time.get_unix_time_from_system()
	var old := StandInJobs.load_job(JOBS, str(b["id"]))
	old["created_unix"] = now - StandInJobs.KEEP_S - 10
	old["updated_unix"] = now - StandInJobs.KEEP_S - 10
	var f := FileAccess.open(StandInJobs.dir_of(JOBS, str(b["id"])).path_join(StandInJobs.RECORD), FileAccess.WRITE)
	f.store_string(JSON.stringify(old)) # save() would stamp it as changed now
	f.close()
	a["created_unix"] = now - StandInJobs.KEEP_S - 10
	var today := StandInJobs.add_result(JOBS, a, png, "image/png", {"model": NB2, "cost_usd": 0.15})
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(JOBS).path_join("not_a_job"))
	check(StandInJobs.prune(JOBS) == 1 and StandInJobs.for_encounter(JOBS, "/x/enc_b").is_empty() and not StandInJobs.load_job(JOBS, str(a["id"])).is_empty()
		and FileAccess.file_exists(today) and DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(JOBS).path_join("not_a_job")),
		"a job unchanged for 7 days goes; one made 7 days ago with a picture paid for today stays; other folders stay")
	check(StandInJobs.prune(JOBS, now + StandInJobs.KEEP_S - 60) == 0 and StandInJobs.prune(JOBS, now + StandInJobs.KEEP_S + 60) == 1
		and not FileAccess.file_exists(today), "it goes 7 days after its last change")
	var c := StandInJobs.create(JOBS, "/x/enc_c", "C")
	var kept := StandInJobs.add_result(JOBS, c, png, "image/png", {})
	StandInJobs.discard(JOBS, c)
	check(kept != "" and not FileAccess.file_exists(kept) and not DirAccess.dir_exists_absolute(StandInJobs.dir_of(JOBS, str(c["id"]))),
		"discard removes the job folder")


func _pipeline() -> StandInPipeline:
	var p := StandInPipeline.new()
	p.jobs_dir = JOBS
	root.add_child(p)
	p.client.generate_timeout_s = 3.0
	return p


func _new_encounter(title: String, fields: Dictionary = {}) -> Dictionary:
	var enc_dir := CampaignStore.add_encounter(camp, chapter, title, fields)
	return _enc(camp, chapter, enc_dir.get_file())


func _req(model: String, pic_size: String, cost: float, cols: int = 30, rows: int = 20) -> Dictionary:
	return {"description": DESCRIPTION, "style": "painted", "cols": cols, "rows": rows, "model": model, "size": pic_size,
		"confirmed_cost_usd": cost}


## Starts [param req] and waits for the call's end and, after a picture, its review: {err, gen, index}.
func _call(p: StandInPipeline, req: Dictionary) -> Dictionary:
	var box := {"err": OK, "gen": {}, "index": -2}
	var on_gen := func(r: Dictionary) -> void: box["gen"] = r
	var on_rev := func(i: int) -> void: box["index"] = i
	p.generated.connect(on_gen)
	p.reviewed.connect(on_rev)
	box["err"] = p.start(req)
	var until := Time.get_ticks_msec() + 30000
	while box["err"] == OK and Time.get_ticks_msec() < until:
		var gen: Dictionary = box["gen"]
		if not gen.is_empty() and (not gen.get("ok", false) or int(box["index"]) != -2):
			break
		await process_frame
	p.generated.disconnect(on_gen)
	p.reviewed.disconnect(on_rev)
	return box


func _test_gates() -> void:
	section("pipeline: every gate before a paid call")
	var enc := _new_encounter("Goblin Ambush", {"notes": "A forest road."})
	var p := _pipeline()
	await process_frame
	check(p.open_for(enc) == OK and p.job.is_empty() and p.results().is_empty(), "opened for the encounter: no job is written yet")
	var before: int = (await mock.call("requests")).size()
	check(p.check(_req(NB2, "2K", 0.10)).contains("model list"), "the live model list first")
	await p.refresh_models()
	check(p.available_choices().size() == StandInCatalog.CHOICES.size(), "every priced choice is in the mock's model list")
	check(p.check(_req(NB2, "2K", -1.0)).contains("not confirmed"), "no approved price")
	check(p.check(_req(NB2, "2K", 0.07)).contains("$0.10") and p.start(_req(NB2, "2K", 0.07)) == ERR_UNAUTHORIZED,
		"a stale approval ($0.07 for $0.10) is refused")
	check(p.check(_req(LITE, "2K", 0.03)).contains("1K") and p.check(_req("gemini-2.5-flash-image", "1K", 0.04)).contains("not an image model this app can price"),
		"an unoffered size or an unpriced model")
	var short := _req(NB2, "2K", 0.10)
	short["description"] = "  cave "
	check(p.check(short).contains("Describe the place"), "a description is needed")
	var saved_models := p.models
	p.models = [{"id": PRO, "methods": ["generateContent"]}]
	check(p.check(_req(NB2, "2K", 0.10)).contains("not available for this API key"), "a model missing from the live list")
	p.models = saved_models
	PortraitBudget.set_cap(0.05)
	check(p.check(_req(NB2, "2K", 0.10)).contains("budget"), "over the session's AI budget (shared with AI tokens)")
	PortraitBudget.set_cap(2.0)
	OS.set_environment("GEMINI_API_KEY", "")
	check(p.check(_req(NB2, "2K", 0.10)).contains("GEMINI_API_KEY"), "no key")
	OS.set_environment("GEMINI_API_KEY", key)
	ConfigManager.base_dir_override = ""
	check(p.check(_req(NB2, "2K", 0.10)).contains("could not be kept"), "nowhere to keep the map (the campaign store is off): refused first")
	ConfigManager.base_dir_override = base
	check(p.set_sketch(_ai_image(400, 300, 0.0, Vector2.ZERO)) == OK and p.check(_req(NB2, "2K", 0.10)).contains("Confirm that the sketch"),
		"a sketch goes only once the DM confirms it is theirs to send")
	p.clear_layout()
	check(p.check(_req(NB2, "2K", 0.10)) == "" and (await mock.call("requests")).size() == before, "all gates open; nothing was sent so far")
	p.queue_free()
	await process_frame


func _test_generate_and_save() -> void:
	section("a map from the mock: the request, the grid check, the job")
	var enc := _new_encounter("Crowfoot Path", {"notes": "Tall pines."})
	var p := _pipeline()
	await process_frame
	p.open_for(enc)
	await p.refresh_models()
	var answer := sandbox_abs("answer_3x2_2k.png")
	_ai_image(2528, 1696, 0.0, Vector2.ZERO).save_png(answer)
	await mock.call("scenario", "png", answer)
	PortraitBudget.reset()
	var busy := [false, ""]
	var second := func(s: StringName, _m: String) -> void:
		if s == StandInPipeline.STATE_GENERATING and busy[1] == "":
			busy[0] = p.is_busy()
			busy[1] = p.last_error if p.start(_req(NB2, "2K", 0.10)) != OK else "started twice"
	p.state_changed.connect(second, CONNECT_ONE_SHOT)
	var made := await _call(p, _req(NB2, "2K", 0.10))
	var res: Dictionary = made["gen"]
	check(made["err"] == OK and busy[0] and str(busy[1]).contains("being made"), "started; one call at a time (%s)" % busy[1])
	check(res.get("ok", false) and int(res["index"]) == 0 and made["index"] == 0, "generated and reviewed (%s)" % res.get("error", ""))
	var sent: Array = await mock.call("requests")
	var last: Dictionary = sent[-1] if not sent.is_empty() else {}
	check(last.get("store") == false and last.get("aspect") == "3:2" and last.get("size") == "2K" and last.get("modalities") == ["IMAGE"]
		and (last.get("images", []) as Array).is_empty() and str(last.get("prompt", "")).contains("Scene: " + DESCRIPTION)
		and str(last.get("prompt", "")).contains("150 feet wide"), "the request: store false, 3:2, 2K, no picture, the built prompt")
	var cur := p.current
	check(not cur.is_empty() and cur["check"]["kind"] == StandInGrid.KIND_NONE and int(cur["cols"]) == 30 and int(cur["rows"]) == 20
		and (cur["image"] as Image).get_size() == Vector2i(2528, 1685) and (cur["preview"] as Image).get_width() <= StandInPipeline.PREVIEW_MAX,
		"the review: no lines, the exact 30 × 20 grid on 2528 × 1685 px, a small copy to show")
	check(is_equal_approx(PortraitBudget.spent_usd, StandInCatalog.actual_cost_usd(NB2, {"promptTokenCount": 818, "candidatesTokenCount": 1120,
		"thoughtsTokenCount": 412, "candidatesTokensDetails": [{"modality": "IMAGE", "tokenCount": 1120}]})) and PortraitBudget.calls == 1,
		"the session's spending counts the actual cost")
	var job := StandInJobs.load_job(JOBS, str(p.job["id"]))
	var entry: Dictionary = (job.get("results", []) as Array)[0] if not (job.get("results", []) as Array).is_empty() else {}
	check(job.get("encounter") == enc["path"] and entry.get("model") == NB2 and entry.get("aspect") == "3:2" and int(entry.get("cols", 0)) == 30
		and str(entry.get("prompt", "")).contains("Tall") == false and str(entry.get("prompt", "")).contains(DESCRIPTION)
		and (job.get("inputs", {}) as Dictionary).get("cols") == 30, "job.json: the encounter, the inputs, the call with its prompt and cost")
	section("use this map: into the encounter folder with its exact grid")
	var saved: Dictionary = await p.accept("WWR")
	var file := "WWR 1.2 Crowfoot Path - 30x20.jpg"
	var enc_dir := str(enc["path"])
	check(saved.get("ok", false) and saved["file"] == file and saved["main"] and FileAccess.file_exists(enc_dir.path_join(file)),
		"saved as \"%s\" (%s)" % [file, saved.get("error", "")])
	var img := Image.load_from_file(enc_dir.path_join(file))
	check(img != null and img.get_size() == Vector2i(2528, 1685) and FileAccess.get_file_as_bytes(enc_dir.path_join(file)).slice(0, 3) == PackedByteArray([0xFF, 0xD8, 0xFF]),
		"a JPEG of whole squares")
	var adv := _json(base.path_join("campaigns/config.json"))
	var entry_cfg: Dictionary = (adv.get("maps", {}) as Dictionary).get(file, {})
	var g: Dictionary = (entry_cfg.get("scan_data", {}) as Dictionary).get("v2_grid", {})
	check(entry_cfg.keys() == ["w", "h", "scale", "scan_data"] and entry_cfg["w"] == 30 and entry_cfg["h"] == 20
		and absf(float(g.get("cell_px", 0.0)) - 2528.0 / 30.0) < 0.001 and g.get("origin") == [0.0, 0.0] and g.get("source") == "dm"
		and g.get("image_px") == [2528, 1685], "campaigns/config.json: V1's keys with w/h 30 × 20 and the grid as scan_data.v2_grid")
	var ej := _json(enc_dir.path_join("encounter.json"))
	var si: Dictionary = ej.get("stand_in", {})
	check(ej.get("map") == file and ej.get("rights") == "ai" and (ej.get("map_source", {}) as Dictionary).get("kind") == "ai"
		and si.get("file") == file and si.get("model") == NB2 and si.get("size") == "2K" and si.get("aspect") == "3:2" and si.get("cols") == 30
		and str(si.get("prompt", "")).contains(DESCRIPTION) and float(si.get("cost_usd", 0.0)) > 0.0,
		"encounter.json: the map, rights ai, map_source ai, stand_in with the request")
	var after := _enc(camp, chapter, enc_dir.get_file())
	var r := CampaignReadiness.check(CampaignScanner.scan(camp), after, [])
	check(after["map_file"] == file and _state(r, "map") == "ok" and _state(r, "grid") == "ok" and _text(r, "grid").contains("30 × 20"),
		"the Campaign tab lists it; the checklist's map and grid are ok (%s)" % _text(r, "grid"))
	var px := Vector2(img.get_size())
	var calib := MapCalibration.from_saved(entry_cfg, px)
	check(int(calib["cols"]) == 30 and int(calib["rows"]) == 20 and GridGeometry.resolve_dims(file, {file: entry_cfg}, px) == Vector2i(30, 20)
		and GridDetector.parse_dims(file) == Vector2i(30, 20), "the table, V1's grid and the file name agree: 30 × 20")
	check(CampaignStore.rights_of(enc_dir.path_join(file)) == "ai" and CampaignStore.upload_refusal(enc_dir.path_join(file)) == "",
		"an AI map may be animated with Veo")
	var veo := VeoPipeline.new()
	veo.jobs_dir = sandbox_abs("veo_jobs")
	veo.project_root = base
	root.add_child(veo)
	check(veo.start({"map_path": enc_dir.path_join(file), "category_dir": enc_dir, "cols": 30, "rows": 20, "model": "no-such-model",
		"prompt": "x", "confirmed_cost_usd": 0.0}) == ERR_INVALID_PARAMETER and not veo.get_last_error().contains("Google"),
		"Veo's rights gate lets it through (it stops at the next check: the unknown model)")
	root.remove_child(veo)
	veo.free()
	var walls := WallSuggestJob.run(enc_dir.path_join(file), float(calib["cell_px"]), calib["origin"], int(calib["cols"]), int(calib["rows"]),
		px, {})
	check(walls.get("ok", false) and int(walls["cols"]) == 30 and int(walls["rows"]) == 20 and walls.has("cells"),
		"the wall suggester reads it on the saved grid (%d cells proposed)" % (walls.get("cells", []) as Array).size())
	section("a second picture with drawn lines becomes a variant")
	var lined := sandbox_abs("answer_lined.png")
	_ai_image(1264, 848, 1264.0 / 30.0, Vector2(13, 9)).save_png(lined)
	await mock.call("scenario", "png", lined)
	made = await _call(p, _req(LITE, "1K", 0.03))
	check((made["gen"] as Dictionary).get("ok", false) and made["index"] == 1 and p.current["check"]["kind"] == StandInGrid.KIND_MATCHES
		and p.current["use"] == StandInGrid.USE_DRAWN, "a draft whose lines match the plan: aligned to them")
	saved = await p.accept("WWR")
	var variant := "WWR 1.2 Crowfoot Path (AI) - 30x20.jpg"
	ej = _json(enc_dir.path_join("encounter.json"))
	check(saved.get("ok", false) and saved["file"] == variant and not saved["main"] and ej.get("map") == file
		and ej.get("variants") == [{"file": variant, "label": "AI", "source": {"kind": "ai", "model": LITE, "size": "1K",
			"created": ej["variants"][0]["source"]["created"]}}], "a variant of the map, marked as AI-made")
	var vg: Dictionary = _json(base.path_join("campaigns/config.json"))["maps"][variant]["scan_data"]["v2_grid"]
	check(vg.get("source") == "detected" and vg.get("origin") == [0.0, 0.0] and int(vg["cols"]) == 30, "its grid: the drawn lines from the corner")
	check(CampaignStore.rights_of(enc_dir.path_join(variant)) == "ai", "the AI variant may go to Veo too")
	var own_src := sandbox_abs("own_map.jpg")
	_map_png(own_src, 640, 448, 0.0)
	var added := CampaignImport.add_map(_enc(camp, chapter, enc_dir.get_file()), own_src, "WWR", "night", {}, {"file": "own_map.jpg"})
	check(added["ok"] and CampaignStore.rights_of(enc_dir.path_join(str(added["file"]))) == CampaignStore.PRIVATE_RIGHTS,
		"a picture added later to an AI encounter counts as private")
	check(p.open_for(_new_encounter("Other")) == OK and p.results().is_empty() and p.current.is_empty(), "another encounter has its own job")
	check(p.open_for(after) == OK and p.results().size() == 2, "and the first one's pictures come back")
	p.queue_free()
	await process_frame


func _test_layouts() -> void:
	section("layout pictures: the DM's sketch, a draft, the rights gate")
	var private_enc := _new_encounter("Book map")
	var book := str(private_enc["path"]).path_join("Book map.jpg")
	_map_png(book, 640, 448, 0.0)
	var enc := _new_encounter("Sketched Ruins")
	var p := _pipeline()
	await process_frame
	p.open_for(enc)
	await p.refresh_models()
	check(p.set_sketch(Image.load_from_file(book), book) == ERR_UNAUTHORIZED and p.last_error.contains("never sent to Google") and not p.has_layout(),
		"a page of a book or pack (rights private) is never a layout")
	var photo := Image.create(2400, 1800, false, Image.FORMAT_RGB8)
	photo.fill(Color(0.95, 0.95, 0.9))
	photo.fill_rect(Rect2i(300, 300, 1200, 40), Color(0.1, 0.1, 0.1))
	check(p.set_sketch(photo, sandbox_abs("my_sketch.jpg")) == OK and p.has_layout() and p.layout.get_size() == Vector2i(1536, 1152)
		and p.layout_info().get("kind") == "sketch" and not bool(p.layout_info().get("own", true)), "a photo of a sketch: at most 1536 px, not yet confirmed")
	var file := StandInJobs.layout_path(JOBS, p.job)
	var bytes := FileAccess.get_file_as_bytes(file)
	check(bytes.slice(0, 3) == PackedByteArray([0xFF, 0xD8, 0xFF]) and not bytes.slice(0, 4096).get_string_from_ascii().contains("Exif")
		and (FileAccess.get_unix_permissions(file) & 63) == 0, "kept as a fresh JPEG without EXIF, owner-only")
	check(p.rotate_layout(true) == OK and p.layout.get_size() == Vector2i(1152, 1536), "turned a quarter")
	p.confirm_own(true)
	var answer := sandbox_abs("answer_sq.png")
	_ai_image(1024, 1024, 0.0, Vector2.ZERO).save_png(answer)
	await mock.call("scenario", "png", answer)
	var made := await _call(p, _req(NB2, "1K", StandInCatalog.estimate_cost_usd(NB2, "1K", 1), 20, 20))
	check(made["err"] == OK and made["index"] == 0, "made with the sketch")
	var last: Dictionary = (await mock.call("requests"))[-1]
	check((last.get("images", []) as Array).size() == 1 and last["images"][0]["mime"] == "image/jpeg" and last["images"][0]["exif"] == false
		and int(last["images"][0]["bytes"]) == FileAccess.get_size(file) and last.get("aspect") == "1:1"
		and str(last.get("prompt", "")).contains("my own rough sketch"), "the sketch goes along as an EXIF-free JPEG, the prompt follows its layout")
	check(p.use_result_as_layout(0) == OK and p.layout_info().get("kind") == "draft" and bool(p.layout_info().get("own", false))
		and p.prompt_for(_req(NB2, "2K", 0.1, 20, 20)).contains("a draft of this map"), "a draft as the layout of the final")
	made = await _call(p, _req(NB2, "2K", StandInCatalog.estimate_cost_usd(NB2, "2K", 1), 20, 20))
	last = (await mock.call("requests"))[-1]
	check((last.get("images", []) as Array).size() == 1 and last.get("size") == "2K", "the final is asked for with the draft")
	p.clear_layout()
	check(not p.has_layout() and not FileAccess.file_exists(file) and not p.prompt_for(_req(NB2, "2K", 0.1)).contains("Layout:"), "no layout again")
	p.queue_free()
	await process_frame


func _test_refusals() -> void:
	section("refusals: shown, counted when billed, never retried")
	var enc := _new_encounter("Refused")
	var p := _pipeline()
	await process_frame
	p.open_for(enc)
	await p.refresh_models()
	for spec: Array in [["image_safety", "IMAGE_SAFETY", "yes"], ["block", "blocked the request", "yes"],
			["text_stop", "answered with text", "yes"], ["bad_request", "nothing is billed", "no"], ["quota", "Quota", "no"],
			["server_error", "server reported an error", "no"], ["hang", "did not answer in time", "maybe"]]:
		await mock.call("scenario", spec[0], sandbox_abs("answer_sq.png"), 5.0)
		var before: int = (await mock.call("requests")).size()
		var spent := PortraitBudget.spent_usd
		var r: Dictionary = (await _call(p, _req(LITE, "1K", 0.03)))["gen"]
		for i in 20:
			await process_frame
		var after: int = (await mock.call("requests")).size()
		check(not r.get("ok", true) and str(r.get("error", "")).contains(spec[1]) and r.get("billed") == spec[2] and after == before + 1
			and p.results().is_empty() and (PortraitBudget.spent_usd > spent) == (spec[2] != "no"),
			"%s → \"%s\", billed %s, one request, no picture, no retry" % [spec[0], spec[1], spec[2]])
	var job := StandInJobs.load_job(JOBS, str(p.job["id"]))
	check((job.get("failed_calls", []) as Array).size() == 7, "every failed call is in job.json with its error")
	p.queue_free()
	await process_frame


## Starts the paid call of [param req] and returns once its picture is in the job (generated), before its grid check ends.
func _start_call(p: StandInPipeline, req: Dictionary) -> Dictionary:
	var box := {"err": OK, "gen": {}}
	var on_gen := func(r: Dictionary) -> void: box["gen"] = r
	p.generated.connect(on_gen)
	box["err"] = p.start(req)
	var until := Time.get_ticks_msec() + 30000
	while box["err"] == OK and (box["gen"] as Dictionary).is_empty() and Time.get_ticks_msec() < until:
		await process_frame
	p.generated.disconnect(on_gen)
	return box


## Waits until the worker tasks (grid checks, JPEG encoding) are done and their results arrived.
func _workers_done() -> void:
	var until := Time.get_ticks_msec() + 20000
	while media != null and not (media.get("_tasks") as Array).is_empty() and Time.get_ticks_msec() < until:
		await process_frame
	for i in 5:
		await process_frame


func _test_review_race() -> void:
	section("another encounter opened while a picture's grid check runs")
	var a := _new_encounter("Ambush at the Ford")
	var b := _new_encounter("The Witch's Garden")
	var p := _pipeline()
	await process_frame
	p.open_for(a)
	await p.refresh_models()
	await mock.call("scenario", "png", sandbox_abs("answer_3x2_2k.png"))
	var seen := {"reviewed": []}
	p.reviewed.connect(func(i: int) -> void: (seen["reviewed"] as Array).append([i, str(p.encounter.get("title"))]))
	var made := await _start_call(p, _req(NB2, "2K", 0.10))
	var a_job := str(p.job.get("id", ""))
	var checking := p.get_state() == StandInPipeline.STATE_CHECKING
	check(made["err"] == OK and (made["gen"] as Dictionary).get("ok", false) and checking and p.open_for(b) == OK,
		"A's picture came; B opens while its grid check still runs (%s)" % p.get_state())
	await _workers_done()
	var b_dir := str(b["path"])
	check(p.current.is_empty() and (seen["reviewed"] as Array).is_empty() and p.results().is_empty() and str(p.encounter.get("title")) == "The Witch's Garden"
		and p.get_state() != StandInPipeline.STATE_CHECKING, "A's grid check is dropped: B shows no picture (%s)" % str(seen["reviewed"]))
	var res: Dictionary = await p.accept("WWR")
	check(not res.get("ok", true) and CampaignScanner.map_files(b_dir).is_empty() and not _json(b_dir.path_join("encounter.json")).has("stand_in"),
		"nothing of A's can be saved into B (%s)" % res.get("error", ""))
	check(p.open_for(a) == OK and p.results().size() == 1, "A's picture is still in A's job")
	p.review(0)
	await _workers_done()
	check(int(p.current.get("index", -1)) == 0 and str(p.current.get("job", "")) == a_job and str((p.current["info"] as Dictionary).get("prompt", "")).contains(DESCRIPTION),
		"reopened: A's picture is under review again, marked with A's job")
	var wrong := p.current.duplicate()
	wrong["job"] = "m_0_00000000"
	p.current = wrong
	check(str((await p.accept("WWR")).get("error", "")).contains("another encounter"), "a picture of another job is never saved")
	p.current = {}
	var switched := {"done": false}
	var open_b := func(s: StringName, _m: String) -> void:
		if s == StandInPipeline.STATE_CHECKING and not switched["done"]:
			switched["done"] = true
			p.open_for(b)
	p.state_changed.connect(open_b)
	seen["reviewed"] = []
	made = await _start_call(p, _req(NB2, "2K", 0.10))
	p.state_changed.disconnect(open_b)
	await _workers_done()
	check(switched["done"] and (seen["reviewed"] as Array).is_empty() and p.current.is_empty() and str(p.encounter.get("title")) == "The Witch's Garden"
		and (StandInJobs.load_job(JOBS, a_job).get("results", []) as Array).size() == 2,
		"B opened as the call ends: A's picture stays in A's job and is not checked for B")
	p.queue_free()
	await process_frame


func _test_save_locks() -> void:
	section("while Use this map saves: the picture, its grid and the job stay as they were")
	var enc := _new_encounter("Locked Hall")
	var other := _new_encounter("Elsewhere")
	var p := _pipeline()
	await process_frame
	p.open_for(enc)
	await p.refresh_models()
	var lined := sandbox_abs("answer_64px_lines.png")
	_ai_image(1264, 848, 64.0, Vector2(44, 12)).save_png(lined)
	await mock.call("scenario", "png", lined)
	var made := await _call(p, _req(LITE, "1K", 0.03))
	check(made["index"] == 0 and p.current["check"]["kind"] == StandInGrid.KIND_DIFFERS, "a picture with its own 64 px lines")
	p.set_grid_use(StandInGrid.USE_DRAWN)
	var want: Vector2i = (p.current["image"] as Image).get_size()
	var box := {"res": {}, "done": false}
	(func() -> void:
		box["res"] = await p.accept("WWR")
		box["done"] = true).call()
	var saving := p.is_saving() and p.get_state() == StandInPipeline.STATE_SAVING
	p.set_grid_use(StandInGrid.USE_PLAN)
	p.discard_result(0)
	p.review(0)
	var second: Dictionary = await p.accept("WWR")
	var started := p.start(_req(LITE, "1K", 0.03))
	var why := p.last_error
	var opened := p.open_for(other)
	check(saving and p.current["use"] == StandInGrid.USE_DRAWN and p.results().size() == 1 and str(second.get("error", "")).contains("being saved")
		and started != OK and why.contains("being saved") and opened == ERR_BUSY and p.last_error.contains("being saved"),
		"the grid choice, Discard, another check, a second save, a new call and another encounter wait (%s)" % why)
	var until := Time.get_ticks_msec() + 20000
	while not box["done"] and Time.get_ticks_msec() < until:
		await process_frame
	var res: Dictionary = box["res"]
	var file := str(res.get("file", ""))
	var img := Image.load_from_file(str(enc["path"]).path_join(file)) if file != "" else null
	var entry: Dictionary = (_json(base.path_join("campaigns/config.json")).get("maps", {}) as Dictionary).get(file, {})
	var g: Dictionary = (entry.get("scan_data", {}) as Dictionary).get("v2_grid", {})
	check(res.get("ok", false) and file.ends_with(" - 20x13.jpg") and img != null and img.get_size() == want
		and g.get("image_px") == [want.x, want.y] and entry.get("w") == 20 and entry.get("h") == 13 and res.get("use") == StandInGrid.USE_DRAWN
		and int((res.get("cal", {}) as Dictionary).get("cols", 0)) == 20, "saved: the drawn 20 × 13 grid on its own %d × %d picture (%s)" % [want.x, want.y, file])
	check(not p.is_saving() and p.get_state() == StandInPipeline.STATE_READY and p.saved_as(0) == file and p.open_for(other) == OK,
		"after the save everything is free again")
	p.queue_free()
	await process_frame


## A drawing app's export: a transparent background with black (or grey) strokes, RGBA and grey + alpha.
func _test_transparent_sketch() -> void:
	section("a sketch with a transparent background is drawn on white")
	var p := StandInPipeline.new()
	p.jobs_dir = JOBS
	p.encounter = {"path": sandbox_abs("transparent_enc"), "title": "Transparent"}
	for fmt: int in [Image.FORMAT_RGBA8, Image.FORMAT_LA8]:
		var img := Image.create(1200, 800, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		for k in 6:
			img.fill_rect(Rect2i(100 + k * 160, 100, 8, 600), Color(0, 0, 0, 1))
		img.fill_rect(Rect2i(100, 400, 900, 8), Color(0.2, 0.2, 0.2, 1))
		img.convert(fmt)
		var src := sandbox_abs("sketch_transparent_%d.png" % fmt)
		img.save_png(src)
		var r := PhotoCapture.load_photo_file(src)
		var err := p.set_sketch(r["image"], src) if r["ok"] else ERR_FILE_CANT_READ
		var lay: Image = p.layout
		var light := 0
		var n := 0
		for y in range(0, lay.get_height(), 13):
			for x in range(0, lay.get_width(), 13):
				light += 1 if lay.get_pixel(x, y).get_luminance() > 0.9 else 0
				n += 1
		check(err == OK and lay.get_format() == Image.FORMAT_RGB8 and light > n * 0.9 and lay.get_pixel(104, 300).get_luminance() < 0.15
			and lay.get_pixel(500, 404).get_luminance() < 0.4, "%s: white paper (%d%% light), the strokes stay dark" % [
			"RGBA" if fmt == Image.FORMAT_RGBA8 else "grey + alpha", roundi(100.0 * light / maxi(1, n))])
	p.free()


func _test_rights() -> void:
	section("rights per map: AI-made files only")
	var enc_dir := CampaignStore.add_encounter(camp, chapter, "Rights", {"rights": "own"})
	CampaignStore.update_encounter(enc_dir, {"map": "mine.jpg", "variants": [{"file": "ai.jpg", "label": "AI", "source": {"kind": "ai"}},
		{"file": "other.jpg", "label": "night"}]})
	check(CampaignStore.rights_of(enc_dir.path_join("mine.jpg")) == "own" and CampaignStore.rights_of(enc_dir.path_join("ai.jpg")) == "ai"
		and CampaignStore.rights_of(enc_dir.path_join("other.jpg")) == "own", "an own encounter: its files own, the AI variant ai")
	var pack := CampaignStore.add_encounter(camp, chapter, "Pack")
	CampaignStore.update_encounter(pack, {"map": "pack.jpg", "variants": [{"file": "ai.jpg", "label": "AI", "source": {"kind": "ai"}}]})
	check(CampaignStore.rights_of(pack.path_join("pack.jpg")) == CampaignStore.PRIVATE_RIGHTS and CampaignStore.rights_of(pack.path_join("ai.jpg")) == "ai",
		"a pack's encounter: its map private, an AI variant ai")
	CampaignStore.update_encounter(pack, {"rights": "ai", "map_source": {"kind": "map-pack"}})
	check(CampaignStore.rights_of(pack.path_join("pack.jpg")) == CampaignStore.PRIVATE_RIGHTS, "rights ai covers only files marked as AI-made")
	check(not CampaignStore.ai_made({"map": "a.jpg", "map_source": {"kind": "pdf"}}, "a.jpg") and CampaignStore.ai_made({"map": "a.jpg",
		"map_source": {"kind": "ai"}}, "a.jpg") and not CampaignStore.ai_made({"variants": "junk"}, "a.jpg"), "ai_made reads the main map and variants")


func _test_v1() -> void:
	section("V1's scanner on the campaign with AI maps")
	var v1 := _v1_root()
	if v1 == "":
		skip("V1's code is not next to the project (set DND_V1_ROOT): its scanner did not run")
		return
	var out := _python(PROBE, [v1, base])
	if not check(not out.is_empty() and (out["folders"] as Dictionary).has("campaigns"), "V1's scanner ran on the sandbox"):
		return
	var folder: Dictionary = out["folders"]["campaigns"]
	var maps := {}
	for m: Dictionary in folder["maps"]:
		maps[str(m["name"])] = m
	var main: Dictionary = maps.get("WWR 1.2 Crowfoot Path - 30x20.jpg", {})
	check(not main.is_empty() and int(main["w"]) == 30 and int(main["h"]) == 20 and maps.has("WWR 1.2 Crowfoot Path (AI) - 30x20.jpg")
		and not (folder["tokens"] as Array).any(func(t: String) -> bool: return t.contains("Crowfoot")),
		"V1 lists the AI maps as maps with their 30 × 20 grid, never as tokens")


func _test_key_never_written() -> void:
	section("the API key is never on disk")
	if key == "":
		skip("the mock did not run")
		return
	var hits := PackedStringArray()
	var scanned := [0]
	for dir in [sandbox_abs(), ProjectSettings.globalize_path("user://logs")]:
		_scan(dir, key.to_utf8_buffer(), hits, scanned)
	check(scanned[0] > 10 and hits.is_empty(), "no file holds the key (%d files scanned)" % scanned[0])


func _scan(dir: String, needle: PackedByteArray, hits: PackedStringArray, scanned: Array) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		var bytes := FileAccess.get_file_as_bytes(dir.path_join(f))
		scanned[0] += 1
		if bytes.size() >= needle.size() and bytes.get_string_from_ascii().contains(needle.get_string_from_ascii()):
			hits.append(dir.path_join(f))
	for d in SafeFiles.subfolders(dir):
		_scan(dir.path_join(d), needle, hits, scanned)


## A map-like picture without straight lines (smooth patches and round ponds); [param cell] > 0 draws dark lines that far
## apart through [param origin].
func _ai_image(w: int, h: int, cell: float, origin: Vector2, seed_: int = 7) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var small := Image.create(24, 16, false, Image.FORMAT_RGB8)
	for y in 16:
		for x in 24:
			var v := rng.randf_range(0.35, 0.75)
			small.set_pixel(x, y, Color(v * 0.85, v, v * 0.7))
	small.resize(w, h, Image.INTERPOLATE_CUBIC)
	for i in 4:
		var c := Vector2(rng.randf_range(0.1, 0.9) * w, rng.randf_range(0.1, 0.9) * h)
		var rad := rng.randf_range(0.04, 0.09) * minf(w, h)
		for y in range(maxi(0, int(c.y - rad)), mini(h, int(c.y + rad) + 1)):
			for x in range(maxi(0, int(c.x - rad)), mini(w, int(c.x + rad) + 1)):
				if Vector2(x, y).distance_to(c) <= rad:
					small.set_pixel(x, y, Color(0.2, 0.3, 0.45))
	if cell > 0.0:
		var x := origin.x
		while x < w:
			if x >= 0.0:
				small.fill_rect(Rect2i(roundi(x), 0, 2, h), Color(0.06, 0.06, 0.06))
			x += cell
		var y := origin.y
		while y < h:
			if y >= 0.0:
				small.fill_rect(Rect2i(0, roundi(y), w, 2), Color(0.06, 0.06, 0.06))
			y += cell
	return small


## A drawn line runs down column [param x] (or its neighbours): most of its pixels are dark.
func _dark_column(img: Image, x: int) -> bool:
	for dx in [-2, -1, 0, 1, 2]:
		var cx := clampi(x + dx, 0, img.get_width() - 1)
		var dark := 0
		for y in range(5, img.get_height() - 5, 17):
			if img.get_pixel(cx, y).get_luminance() < 0.12:
				dark += 1
		if dark * 17 > img.get_height() * 0.8:
			return true
	return false


func _v1_root() -> String:
	var v1_dir := OS.get_environment("DND_V1_ROOT")
	if v1_dir == "":
		v1_dir = ProjectSettings.globalize_path("res://").rstrip("/").get_base_dir()
	for f in ["main.py", "scanner.py", "core/game_state.py"]:
		if not FileAccess.file_exists(v1_dir.path_join(f)):
			return ""
	return v1_dir


func _python(script: String, args: Array) -> Dictionary:
	var argv := PackedStringArray(["-B", ProjectSettings.globalize_path(script)])
	for a: Variant in args:
		argv.append(str(a))
	var out := []
	OS.execute("python3", argv, out, true)
	var lines := str(out[0] if out.size() > 0 else "").strip_edges().split("\n")
	var v: Variant = JSON.parse_string(lines[lines.size() - 1]) if not lines.is_empty() else null
	return v if typeof(v) == TYPE_DICTIONARY else {}
