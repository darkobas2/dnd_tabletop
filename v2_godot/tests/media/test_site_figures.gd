extends "res://tests/lib/assertions.gd"

## 3D figures through the download site (SiteFigures, FigureProgressPanel) against the local mock: the token goes up,
## the panel follows the queue and the steps with a progress bar, the rigged figure lands in
## _figures_rigged/player_sprites where the 3D table finds it, and the job is cleared on the site; a failed figure and
## the daily limit say so; closing an open one stops it on the site.

const Mock := preload("res://tests/media/gemini_mock.gd")
const GLB := "res://data/kits/kaykit_dungeon/chest.glb"

var figs: SiteFigures
var ended: Array[Dictionary] = []
var art_events: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	OS.set_environment(ConfigManager.ASSETS_READONLY_ENV, "1")
	var mock: RefCounted = Mock.new()
	if not check(await mock.call("start", self, sandbox_abs("fig_mock")), "the local mock started (python3)"):
		finish()
		return
	var site := str(mock.get("base")).trim_suffix("/v1beta")
	OS.set_environment(SiteAccount.ENV_URL, site)
	OS.set_environment(SiteAccount.ENV_TOKEN, "5e_mocktoken")
	var base := sandbox_abs("base")
	ConfigManager.base_dir_override = base
	DirAccess.make_dir_recursive_absolute(base.path_join("player_sprites"))
	var token := base.path_join("player_sprites/pc_mira_vale_ab12.png")
	var im := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	im.fill(Color.CORNFLOWER_BLUE)
	im.save_png(token)
	var glb := ProjectSettings.globalize_path(GLB)
	await _post(site + "/__mock/figure_scenario", {"mode": "ok", "glb": glb})
	TokenDisplay.events.changed.connect(func(what: StringName) -> void: art_events.append(what))

	section("a figure on its way")
	check(SiteFigures._pretty(token) == "Mira Vale", "the name from the token file: Mira Vale")
	figs = SiteFigures.instance()
	await process_frame
	figs.poll_ms = 50
	figs.done_show_ms = 400
	figs.finished.connect(func(j: Dictionary) -> void: ended.append(j.duplicate()))
	var panel: FigureProgressPanel = figs.get_child(0)
	check(panel is FigureProgressPanel and not panel.visible, "the panel hides while nothing is on its way")
	SiteFigures.order(token)
	check(panel.visible and figs.jobs.size() == 1 and str(figs.jobs[0]["status"]) == "uploading", "ordered: the panel shows it")
	var seen := {}
	for i in 600:
		if figs.jobs.is_empty():
			break
		var j: Dictionary = figs.jobs[0]
		seen[FigureProgressPanel.status_text(j)] = float(j["progress"])
		await process_frame
	check(seen.has("waiting: 1 ahead") and seen.has("drawing the front view") and seen.has("building the 3D shape"),
		"queue place and steps shown (%s)" % ", ".join(seen.keys()))
	check(is_equal_approx(float(seen.get("building the 3D shape", 0.0)), 0.7), "with the site's progress")
	check(seen.has("✓ ready on the 3D table"), "then: ready")
	var out := base.path_join("_figures_rigged/player_sprites/pc_mira_vale_ab12.glb")
	check(FileAccess.get_file_as_bytes(out) == FileAccess.get_file_as_bytes(glb), "the rigged figure is in _figures_rigged/player_sprites")
	check(TokenFigures.figure_path(token) == out, "where the 3D table finds it")
	check(art_events.has(&"figures"), "the tables are told to load figures again")
	check(ended.size() == 1 and str(ended[0]["status"]) == "done", "finished: done")
	var state: Dictionary = (await _get_json(site + "/__mock/figures"))["figures"]
	var first: Dictionary = state.values()[0]
	check(first["png_ok"] and str(first["name"]) == "Mira Vale" and first["deleted"], "the PNG went up with the name; the job was cleared after")
	check(figs.jobs.is_empty() and not panel.visible, "the ready row goes after a while")

	section("failed, over the limit, stopped")
	await _post(site + "/__mock/figure_scenario", {"mode": "fail"})
	figs.add(token)
	await _until(func() -> bool: return ended.size() == 2)
	check(str(ended[1]["status"]) == "failed" and str(ended[1]["message"]).contains("given back"), "a failed figure says why")
	check(figs.jobs.size() == 1 and panel.visible, "and stays until closed")
	await _post(site + "/__mock/figure_scenario", {"mode": "ok"})
	figs.retry(int(figs.jobs[0]["key"]))
	check(str(figs.jobs[0]["status"]) == "uploading", "↻ orders it again")
	await _until(func() -> bool: return ended.size() == 3)
	check(str(ended[2]["status"]) == "done", "and the second try makes the figure")
	figs.dismiss(int(figs.jobs[0]["key"]))
	check(figs.jobs.is_empty(), "closed")
	await _post(site + "/__mock/figure_scenario", {"mode": "limit"})
	figs.add(token, "Mira")
	await _until(func() -> bool: return ended.size() == 4)
	check(str(ended[3]["message"]).begins_with("You have ordered today's 2 3D figures"), "the daily limit: the site's words")
	figs.dismiss(int(figs.jobs[0]["key"]))
	await _post(site + "/__mock/figure_scenario", {"mode": "ok"})
	figs.poll_ms = 100000
	figs.add(token, "Mira")
	await _until(func() -> bool: return str(figs.jobs[0]["status"]) == "queued")
	var fid := str(figs.jobs[0]["id"])
	figs.dismiss(int(figs.jobs[0]["key"]))
	await _until(func() -> bool: return false, 30)
	state = (await _get_json(site + "/__mock/figures"))["figures"]
	check(bool((state[fid] as Dictionary)["deleted"]), "closing one on its way stops it on the site")

	section("after a restart")
	figs.queue_free()
	await process_frame
	SiteFigures.save_file = sandbox_abs("site_figures.json")
	var saved := [{"token": token, "name": "Mira", "id": "", "status": "failed", "stage": "", "progress": 0.0,
		"position": 0, "message": "The figure could not be made."}]
	var sf := FileAccess.open(SiteFigures.save_file, FileAccess.WRITE)
	sf.store_string(JSON.stringify(saved))
	sf.close()
	SiteFigures.resume()
	await process_frame
	figs = SiteFigures._instance
	check(is_instance_valid(figs) and figs.jobs.size() == 1 and str(figs.jobs[0]["status"]) == "failed",
		"a figure that failed before the game closed is back at launch, ready for ↻")
	figs.poll_ms = 50
	figs.finished.connect(func(j: Dictionary) -> void: ended.append(j.duplicate()))
	var n := ended.size()
	figs.retry(int(figs.jobs[0]["key"]))
	await _until(func() -> bool: return ended.size() == n + 1)
	check(str(ended[n]["status"]) == "done", "and ↻ makes it")
	check(JSON.parse_string(FileAccess.get_file_as_string(SiteFigures.save_file)) == [], "a made figure is not kept")
	SiteFigures.save_file = SiteFigures.FILE

	OS.unset_environment(SiteAccount.ENV_TOKEN)
	OS.unset_environment(SiteAccount.ENV_URL)
	ConfigManager.base_dir_override = ""
	figs.queue_free()
	mock.call("stop")
	Mock.offline()
	finish()


func _until(cond: Callable, frames: int = 600) -> bool:
	for i in frames:
		if cond.call():
			return true
		await process_frame
	return bool(cond.call())


func _post(url: String, cfg: Dictionary) -> void:
	var h := HTTPRequest.new()
	root.add_child(h)
	h.request(url, PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST, JSON.stringify(cfg))
	await h.request_completed
	h.queue_free()


func _get_json(url: String) -> Dictionary:
	var h := HTTPRequest.new()
	root.add_child(h)
	h.request(url)
	var res: Array = await h.request_completed
	h.queue_free()
	var parsed: Variant = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8())
	return parsed if parsed is Dictionary else {}
