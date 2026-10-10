extends "res://tests/lib/assertions.gd"

## The living map in browsers (setting player_view_living, off by default): with the setting off
## the V1 page and state are untouched; with it on, a still map whose living map is enabled gets
## a "living" state entry (with the analysed water flow), the analysis mask and noise are served as
## PNGs, the page carries the add-on script and /living.js exists; video maps and the setting going off
## switch it away again.
## Run: godot --headless --path . -s res://tests/net/test_living_web.gd

const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"

var S: Node
var PV: Node
var base := ""
var map_path := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	_setup()
	_test_flow_entry()
	await _test_off()
	await _test_on()
	await _test_river()
	await _test_video_and_off()
	check(DirAccess.dir_exists_absolute(base.path_join("living_maps")) and DirAccess.get_files_at(base.path_join("living_maps")).size() >= 2,
		"the analysis cache went to the redirected folder")
	PV.stop()
	PV.living_cache_dir = LivingMapAnalyzer.DEFAULT_CACHE_DIR
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _setup() -> void:
	base = sandbox_abs("living")
	var lib := base.path_join("map_library")
	map_path = lib.path_join("Forest/" + MAP_FILE)
	copy_file(fixture_file("map_library/Forest/" + MAP_FILE), map_path)
	copy_file(fixture_file("map_library/Forest/config.json"), lib.path_join("Forest/config.json"))
	copy_file(fixture_file("map_library/config.json"), lib.path_join("config.json"))
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	PV.living_cache_dir = base.path_join("living_maps")
	S.start_encounter(map_path, Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	check(PV.start(18960) == OK, "server on %d" % PV.get_port())


func _page_bytes() -> PackedByteArray:
	return FileAccess.get_file_as_bytes("res://web/player_client.html")


func _fetch(path: String, headers: Dictionary = {}) -> Dictionary:
	var p := TcpProbe.new(self)
	await p.connect_to(PV.get_port())
	var r := await p.request("GET", path, headers)
	p.close()
	return r


func _wait_living(want_enabled: bool, timeout_ms: int = 8000) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		var st: Dictionary = PV.get_state_snapshot()
		var living: Dictionary = st.get("living", {})
		if bool(living.get("enabled", false)) == want_enabled:
			return st
		await process_frame
	return PV.get_state_snapshot()


func _test_flow_entry() -> void:
	section("water flow in the living entry")
	var lv := PlayerViewLiving.new()
	var mask := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
	lv._pending = "a"
	lv._on_prepared({"ok": true, "mask": mask, "coverage": {"water": 0.2},
		"derived": {"hotspots": [], "water_flow": Vector2(0.3912, -0.0456)}}, "a", {"enabled": true})
	var flow: Variant = lv.state_entry().get("settings", {}).get("water_flow")
	check_eq(flow, [0.391, -0.046], "the analysed flow (cells/s) is sent, rounded to 0.001")
	lv._pending = "b"
	lv._on_prepared({"ok": true, "mask": mask, "coverage": {}, "derived": {"hotspots": []}}, "b", {})
	var fallback: Variant = lv.state_entry().get("settings", {}).get("water_flow")
	check_eq(fallback, [0.1, 0.04], "an analysis without a flow sends the default drift (the browser's own fallback)")


func _test_off() -> void:
	section("setting off (default)")
	check(not PV.is_living_web_enabled(), "off by default")
	var st: Dictionary = PV.get_state_snapshot()
	check(not st.has("living"), "the state has no living entry")
	var r := await _fetch("/")
	check(r.get("status") == 200 and r["body"] == _page_bytes() and not r["body"].get_string_from_utf8().contains("living.js"), "the page is the plain client")
	check((await _fetch("/living.js")).get("status") == 404 and (await _fetch("/living/mask.png")).get("status") == 404, "/living.js and the mask are not served")


func _test_on() -> void:
	section("setting on, still map with the living map enabled")
	check(S.set_map_setting("living", {"enabled": true, "water": 0.8, "fog": 0.25, "wind_dir": 90.0, "wind": 2.0}) == OK, "the map's living settings are saved")
	PV.set_living_web_enabled(true)
	check(PV.is_living_web_enabled() and bool(S.get_setting("player_view_living", false)), "the setting is stored")
	var st := await _wait_living(true)
	var living: Dictionary = st.get("living", {})
	check(living.get("enabled") == true, "the state announces the living map once the analysis is ready (%s)" % str(living.get("enabled")))
	check(str(living.get("mask_url", "")).begins_with("/living/mask.png?") and living.get("noise_url") == "/living/noise.png", "mask and noise URLs")
	var settings: Dictionary = living.get("settings", {})
	check(is_equal_approx(float(settings.get("water", 0.0)), 0.8) and is_equal_approx(float(settings.get("fog", 0.0)), 0.25)
		and settings.has("fire") and settings.has("foliage") and settings.has("glow") and settings.has("clouds") and settings.has("intensity"),
		"the DM's values override the automatic ones (%s)" % str(settings))
	var wind: Array = settings.get("wind", [])
	check(wind.size() == 2 and absf(float(wind[0])) < 0.01 and is_equal_approx(float(wind[1]), 0.94), "wind 2.0 at 90 degrees -> (0, 0.94) cells/s (%s)" % str(wind))
	check(float(settings.get("epoch", 0.0)) > 1.0e9, "a shared epoch for the animation clock")
	var an := LivingMapAnalyzer.prepare(map_path, PV.living_cache_dir, Vector2(795, 555), Vector2(S.encounter.geometry.cols,
		S.encounter.geometry.rows), false)
	var want: Vector2 = an.derived.water_flow
	var flow: Array = settings.get("water_flow", [])
	check(flow.size() == 2 and absf(float(flow[0]) - want.x) < 0.0011 and absf(float(flow[1]) - want.y) < 0.0011
		and want.length() >= LivingMapAnalyzer.POND_FLOW * 0.99,
		"the map's analysed water flow is sent as settings.water_flow (%s, analysis %s)" % [str(flow), want])
	var r := await _fetch(str(living["mask_url"]))
	var mask := Image.new()
	check(r.get("status") == 200 and r["headers"]["content-type"] == "image/png" and mask.load_png_from_buffer(r["body"]) == OK
		and mask.get_width() == 256 and mask.get_format() == Image.FORMAT_RGBA8 and r["headers"]["cache-control"] == "public, max-age=300",
		"the mask is a 256 px RGBA PNG (%dx%d)" % [mask.get_width(), mask.get_height()])
	var water := 0
	for y in mask.get_height():
		for x in mask.get_width():
			if mask.get_pixel(x, y).r > 0.5:
				water += 1
	check(water > 50, "the Herbgarden mask has water pixels (%d)" % water)
	r = await _fetch("/living/noise.png")
	var noise := Image.new()
	check(r.get("status") == 200 and noise.load_png_from_buffer(r["body"]) == OK and noise.get_width() == 256, "the shared noise is a 256 px PNG")
	r = await _fetch("/")
	var page: String = r["body"].get_string_from_utf8()
	check(r.get("status") == 200 and page.contains("<script src=\"/living.js\"></script>\n</body>") and page.begins_with("<!DOCTYPE html>")
		and r["body"].size() > _page_bytes().size(), "the page gets the add-on script tag before </body>")
	r = await _fetch("/living.js")
	check(r.get("status") == 200 and r["headers"]["content-type"].begins_with("application/javascript")
		and r["body"] == FileAccess.get_file_as_bytes("res://web/living_map.js"), "/living.js is served")
	# a client connection sees it in the first message
	var p := TcpProbe.new(self)
	await p.ws_connect(PV.get_port())
	var first: Dictionary = JSON.parse_string(await p.ws_read_text())
	check(first.get("living", {}).get("enabled") == true, "a connecting client gets the living entry")
	p.close()
	await _frames(2)
	# the DM changes the map's settings: picked up by the keepalive refresh
	S.set_map_setting("living", {"enabled": true, "water": 0.3})
	var t0 := Time.get_ticks_msec()
	var seen := false
	var q := TcpProbe.new(self)
	await q.ws_connect(PV.get_port())
	while Time.get_ticks_msec() - t0 < 6000 and not seen:
		var txt: String = await q.ws_read_text(3000)
		if txt == "":
			break
		var s: Dictionary = JSON.parse_string(txt)
		seen = is_equal_approx(float(s.get("living", {}).get("settings", {}).get("water", 0.0)), 0.3)
	check(seen, "changed living settings reach connected players within the keepalive")
	q.close()
	await _frames(2)


func _test_river() -> void:
	section("a river map sends its flow")
	var before := str(PV.get_state_snapshot().get("living", {}).get("mask_url", ""))
	var river := base.path_join("map_library/Forest/River Test - 40x20.png")
	var img := Image.create_empty(800, 400, false, Image.FORMAT_RGB8)
	img.fill(Color8(70, 110, 50))
	img.fill_rect(Rect2i(0, 170, 800, 60), Color8(60, 120, 200))
	img.save_png(river)
	check(ConfigManager.set_map_entry(base.path_join("map_library"), river.get_file(), {"living": {"enabled": true}},
		{"w": 40, "h": 20, "scale": 1.0, "scan_data": {}}) == OK, "the river map's living map is on")
	S.start_encounter(river, Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(800, 400))
	var t0 := Time.get_ticks_msec()
	var living: Dictionary = {}
	while Time.get_ticks_msec() - t0 < 8000:
		living = PV.get_state_snapshot().get("living", {})
		if bool(living.get("enabled", false)) and str(living.get("mask_url", "")) != before:
			break
		await process_frame
	var flow: Array = living.get("settings", {}).get("water_flow", [])
	check(flow.size() == 2 and float(flow[0]) > LivingMapAnalyzer.RIVER_FLOW * 0.8 and absf(float(flow[1])) < 0.05,
		"a horizontal river flows along it at river speed (%s cells/s)" % str(flow))


func _test_video_and_off() -> void:
	section("video map, setting off again")
	var video := base.path_join("map_library/Swamp/clip.mp4")
	var f := FileAccess.open(video, FileAccess.WRITE)
	DirAccess.make_dir_recursive_absolute(video.get_base_dir())
	f = FileAccess.open(video, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([0, 0, 0, 0x18]) + "ftypisom".to_utf8_buffer() + PackedByteArray([0, 0, 2, 0]) + "isomiso2mp41".to_utf8_buffer())
	f.close()
	S.start_encounter(video, Vector2i(20, 11))
	var st := await _wait_living(false)
	check(st.get("living", {}).get("enabled") == false and st["is_video_map"] == true, "a video map: living {enabled: false}")
	check((await _fetch("/living/mask.png")).get("status") == 404, "no mask for a video map")
	S.start_encounter(map_path, Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	st = await _wait_living(true)
	check(st.get("living", {}).get("enabled") == true, "back on the still map: on again (cached analysis)")
	PV.set_living_web_enabled(false)
	st = PV.get_state_snapshot()
	var r := await _fetch("/")
	check(not st.has("living") and r["body"] == _page_bytes() and (await _fetch("/living.js")).get("status") == 404, "setting off: plain page and V1 state again")
	S.set_map_setting("living", null)
