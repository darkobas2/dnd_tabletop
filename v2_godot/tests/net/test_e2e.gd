extends "res://tests/lib/assertions.gd"

## End to end with a real headless Chromium (tests/net/browser_probe.py, DevTools protocol): the
## V1 page loads from the PlayerView server, the map and token art render, a PC dragged in the
## browser moves in the encounter (and on the 3D table), the WebSocket survives a 2D -> 3D scene
## switch and keeps receiving state, the Swamp mp4 map plays in the browser, a name with markup
## stays text (stored XSS) and a socket opened from another origin is refused.
## Skipped (with a note) when chromium or python websockets are missing.
## Run: godot --headless --path . -s res://tests/net/test_e2e.gd

const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"
const SWAMP_MP4 := "map_library/Swamp/veo3_test1_fhd.mp4"
const SWAMP_POSTER := "map_library/Swamp/veo3_test1_fhd.poster.jpg"
## A gridless dungeon whose walls sit on a lattice the detector finds: cell 34.7 px from (15.1, 0.2).
const OUTPOST := "map_library/Cave/Underground Outpost - 22x16.jpg"

var S: Node
var PV: Node
var base := ""
var map_path := ""
var shots := ""
var _pipe: FileAccess
var _pid := -1
var _buf := ""
var _next_id := 0
var _pending: Dictionary = {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	if not _browser_available():
		check(true, "skipped: chromium or python3 websockets not available on this machine")
		finish()
		return
	_setup()
	if await _start_browser():
		await _test_page_and_tokens()
		await _test_move_from_browser()
		await _test_view_switch()
		await _test_offset_grid()
		await _test_video_map()
		await _test_living_overlay()
		await _test_phone_layout()
		await _test_names_are_text()
		await _test_cross_origin_socket()
	await _stop_browser()
	PV.stop()
	PV.living_cache_dir = LivingMapAnalyzer.DEFAULT_CACHE_DIR
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	print("  screenshots in ", shots)
	finish()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _browser_available() -> bool:
	var out := []
	if OS.execute("bash", ["-c", "command -v chromium || command -v chromium-browser || command -v google-chrome || command -v google-chrome-stable"], out) != 0:
		return false
	return OS.execute("python3", ["-c", "import websockets"], out) == 0


func _setup() -> void:
	base = sandbox_abs("e2e")
	shots = base.path_join("shots")
	DirAccess.make_dir_recursive_absolute(shots)
	var lib := base.path_join("map_library")
	map_path = lib.path_join("Forest/" + MAP_FILE)
	copy_file(fixture_file("map_library/Forest/" + MAP_FILE), map_path)
	copy_file(fixture_file("map_library/Forest/config.json"), lib.path_join("Forest/config.json"))
	copy_file(fixture_file("map_library/config.json"), lib.path_join("config.json"))
	# token art from the asset tree (read-only) copied into the sandbox
	var pc_art := asset_file("player_sprites/Aasimar_Cleric.png")
	var npc_art := asset_file("monster_tokens/Beholder.png")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.start_encounter(map_path, Vector2i.ZERO)
	var enc: EncounterState = S.encounter
	for c in enc.creatures:
		var src := pc_art if c.is_player else npc_art
		if FileAccess.file_exists(src):
			var dst := base.path_join("tokens").path_join(src.get_file())
			copy_file(src, dst)
			enc.update_creature(c.id, {"token_path": dst})
	PV.living_cache_dir = base.path_join("living_maps")
	check(PV.start(18950) == OK, "player view started on port %d" % PV.get_port())


func _start_browser() -> bool:
	var script := ProjectSettings.globalize_path("res://tests/net/browser_probe.py")
	var h: Dictionary = OS.execute_with_pipe("python3", ["-u", script], false)
	if h.is_empty() or int(h.get("pid", -1)) <= 0:
		check(false, "browser probe starts")
		return false
	_pid = int(h["pid"])
	_pipe = h["stdio"]
	var r := await _browser("open", {"url": "http://127.0.0.1:%d/" % PV.get_port(), "width": 1280, "height": 800,
		"profile_dir": base.path_join("chrome")}, 40000)
	return check(r.get("ok", false), "headless Chromium opened the player page (%s)" % str(r.get("error", "")))


## Asks the probe to close Chromium and waits for it: a browser left behind would keep reconnecting
## to the player view and show up as a second client in later runs.
func _stop_browser() -> void:
	if _pid > 0 and OS.is_process_running(_pid):
		await _browser("quit", {}, 15000)
		var t0 := Time.get_ticks_msec()
		while OS.is_process_running(_pid) and Time.get_ticks_msec() - t0 < 10000:
			await process_frame
		if OS.is_process_running(_pid):
			OS.kill(_pid)
	_pid = -1
	_pipe = null


## Sends one command and awaits its JSON result ({} on timeout).
func _browser(cmd: String, args: Dictionary = {}, timeout_ms: int = 20000) -> Dictionary:
	if _pipe == null:
		return {}
	_next_id += 1
	var id := _next_id
	var msg := args.duplicate()
	msg["cmd"] = cmd
	msg["id"] = id
	_pipe.store_line(JSON.stringify(msg))
	_pipe.flush()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		_drain()
		if _pending.has(id):
			var r: Dictionary = _pending[id]
			_pending.erase(id)
			return r
		if not OS.is_process_running(_pid):
			return {}
		await process_frame
	return {}


func _drain() -> void:
	if _pipe == null:
		return
	var txt := _pipe.get_as_text()
	if txt == "":
		return
	_buf += txt
	while true:
		var nl := _buf.find("\n")
		if nl < 0:
			break
		var line := _buf.substr(0, nl).strip_edges()
		_buf = _buf.substr(nl + 1)
		if line == "":
			continue
		var v: Variant = JSON.parse_string(line)
		if typeof(v) == TYPE_DICTIONARY and v.has("id") and v["id"] != null:
			_pending[int(v["id"])] = v


func _eval(expr: String) -> Variant:
	var r := await _browser("eval", {"expr": expr})
	if not r.get("ok", false):
		print("  eval failed: ", expr.left(80), " -> ", str(r.get("value", r.get("error", ""))))
	return r.get("value")


func _wait(expr: String, timeout_s: float = 10.0) -> bool:
	var r := await _browser("wait", {"expr": expr, "timeout": timeout_s}, int(timeout_s * 1000.0) + 5000)
	if not r.get("ok", false):
		print("  wait failed: ", expr.left(90), " -> last value ", str(r.get("value")))
	return r.get("ok", false)


func _shot(name: String) -> void:
	var p := shots.path_join(name + ".png")
	var r := await _browser("shot", {"path": p})
	check(r.get("ok", false) and FileAccess.file_exists(p), "screenshot " + name + ".png")


func _pc() -> CreatureState:
	for c in S.encounter.creatures:
		if c.is_player and S.encounter.geometry.in_bounds(c.position):
			return c
	return null


func _test_page_and_tokens() -> void:
	section("page, map and tokens render in Chromium")
	check(await _wait("typeof state !== 'undefined' && state !== null && mapLoaded === true", 15.0), "state received and the map image decoded")
	var enc: EncounterState = S.encounter
	var visible := 0
	for c in enc.creatures:
		if c.is_visible:
			visible += 1
	check(int(await _eval("state.creatures.length")) == visible, "the page holds all %d visible creatures" % visible)
	check(await _eval("statusEl.textContent") == "Connected" and await _eval("ws.readyState") == 1.0, "status pill says Connected, socket open")
	check(await _eval("mapImg.tagName") == "IMG" and await _eval("mapImg.naturalWidth") == 795.0, "the map is the original 795 px image")
	check(await _wait("Object.values(tokenImages).filter(i => i.complete && i.naturalWidth > 0).length >= 2", 10.0), "token art loaded from /token/<id>")
	check(await _eval("state.map_width_sq") == 20.0 and await _eval("state.map_width_px") == 795.0, "grid 20 columns over 795 px")
	# the canvas actually shows the map: sample a pixel inside the drawn map, not the background
	var not_bg: Variant = await _eval("(function(){var d=ctx.getImageData(Math.round(canvas.width/2),Math.round(canvas.height/2),1,1).data;return !(d[0]==26&&d[1]==26&&d[2]==46);})()")
	check(not_bg == true, "the canvas center shows map pixels (not the page background)")
	await _shot("player_view_1280x800")
	await _browser("resize", {"width": 1920, "height": 1080})
	await _eval("resize()")
	await _frames(5)
	await _shot("player_view_1920x1080")
	await _browser("resize", {"width": 1280, "height": 800})
	await _eval("resize()")


func _test_move_from_browser() -> void:
	section("a PC dragged in the browser moves on the table")
	var pc := _pc()
	check(pc != null, "a PC inside the grid exists")
	var target := pc.position + Vector2i(2, 1)
	if not S.encounter.geometry.in_bounds(target):
		target = pc.position - Vector2i(2, 1)
	var n_log: int = S.encounter.log.size()
	# the page's own drop handler ends with sendTokenMove(id, gx, gy); drive it the same way
	await _eval("sendTokenMove('%s', %d, %d)" % [pc.id, target.x, target.y])
	var t0 := Time.get_ticks_msec()
	while pc.position != target and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	check(pc.position == target, "the encounter applied the browser move (%s)" % pc.position)
	var entry: Dictionary = S.encounter.log.get_entries()[-1]
	check(S.encounter.log.size() == n_log + 1 and str(entry["text"]).ends_with("(player view)"), "logged as a player-view movement")
	check(await _wait("state.creatures.find(c => c.id === '%s').position[0] === %d" % [pc.id, target.x], 5.0), "the pushed state shows the new position in the browser")
	# a refused move (monster) leaves everything as it was
	var npc: CreatureState = null
	for c in S.encounter.creatures:
		if not c.is_player:
			npc = c
			break
	var npc_pos := npc.position
	await _eval("sendTokenMove('%s', 0, 0)" % npc.id)
	await create_timer(0.5).timeout
	check(npc.position == npc_pos, "a monster move sent from the browser is refused")


func _test_view_switch() -> void:
	section("2D -> 3D switch with a connected browser")
	# count incoming states from now on
	await _eval("window.__n = 0; var __orig = ws.onmessage; ws.onmessage = function(e){ window.__n++; __orig.call(ws, e); }; true")
	S.goto_tabletop_2d()
	await _frames(6)
	check(current_scene != null and current_scene.get_script() != null and str(current_scene.get_script().resource_path).ends_with("tabletop.gd"), "2D tabletop scene is up")
	check(PV.is_running() and PV.get_client_count() == 1, "the server keeps running and the browser stays connected in 2D (clients: %d)" % PV.get_client_count())
	S.goto_tabletop_3d()
	await _frames(8)
	check(str(current_scene.get_script().resource_path).ends_with("tabletop_3d.gd"), "3D tabletop scene is up")
	check(PV.is_running() and PV.get_client_count() == 1, "...and still connected in 3D (clients: %d)" % PV.get_client_count())
	check(await _eval("ws.readyState") == 1.0, "the browser's socket is still open")
	var pc := _pc()
	var before_hp := pc.hp
	S.encounter.damage(pc.id, 2)
	check(await _wait("state.creatures.find(c => c.id === '%s').hp === %d" % [pc.id, before_hp - 2], 5.0), "a DM change made in 3D reaches the browser")
	var target := pc.position + Vector2i(1, 0)
	if not S.encounter.geometry.in_bounds(target):
		target = pc.position - Vector2i(1, 0)
	await _eval("sendTokenMove('%s', %d, %d)" % [pc.id, target.x, target.y])
	var t0 := Time.get_ticks_msec()
	while pc.position != target and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	check(pc.position == target, "a browser move arrives while the 3D view is open")
	await create_timer(0.5).timeout
	var standees: Variant = current_scene.get("standees")
	var st: Variant = standees.get(pc.id) if typeof(standees) == TYPE_DICTIONARY else null
	check(st != null and Vector2(st.position.x, st.position.z).distance_to(Vector2(target) + Vector2(0.5, 0.5)) < 0.6,
		"the 3D standee followed the browser move (%s)" % (str(st.position) if st != null else "no standee"))
	await create_timer(2.3).timeout
	check(int(await _eval("window.__n")) >= 3, "states kept arriving across the switch (%d)" % int(await _eval("window.__n")))
	S.goto_tabletop_2d()
	await _frames(6)
	check(PV.get_client_count() == 1, "back in 2D, still connected (clients: %d)" % PV.get_client_count())


## The browser draws tokens, grid and effects on the calibrated lattice (not V1's width / cols from pixel 0).
func _test_offset_grid() -> void:
	section("a calibrated grid with an origin lines up in the browser (Underground Outpost)")
	var src := asset_file(OUTPOST)
	if not FileAccess.file_exists(src):
		check(true, "skipped: %s not present" % OUTPOST)
		return
	var dst := base.path_join(OUTPOST)
	copy_file(src, dst)
	S.start_encounter(dst, Vector2i.ZERO)
	var enc: EncounterState = S.encounter
	var pc := CreatureState.create("Scout", 12)
	pc.is_player = true
	pc.position = Vector2i(21, 8)
	enc.add_creature(pc)
	S.set_map_pixel_size(Vector2(795, 555))
	var t0 := Time.get_ticks_msec()
	while S.is_calibrating() and Time.get_ticks_msec() - t0 < 20000:
		await process_frame
	var cal: Dictionary = S.calibration
	var origin: Vector2 = cal.get("origin", Vector2.ZERO)
	check(str(cal.get("source", "")) == "detected" and absf(float(cal.get("cell_px", 0.0)) - 34.69) < 0.3 and origin.distance_to(Vector2(15.1, 0.2)) < 1.0
		and int(cal.get("cols", 0)) == 22 and int(cal.get("rows", 0)) == 16, "detected: cell 34.7 px, origin (15.1, 0.2), 22x16 (%s)" % MapCalibration.describe(cal))
	check(await _wait("state.grid_cell_px > 34 && state.grid_cell_px < 35.5 && state.grid_origin_px[0] > 14 && mapLoaded && mapImg.naturalWidth === 795", 15.0),
		"the browser received the calibrated grid and the map")
	await _eval("fitMap(); render(); true")
	var g: Variant = await _eval("(function(){var g=gridInfo(); return [g.cell, g.ox, g.oy, g.gridW, g.gridH];})()")
	var cell := float(cal["cell_px"])
	check(g is Array and absf(float(g[0]) - cell) < 0.01 and absf(float(g[1]) - origin.x) < 0.01 and int(g[3]) == 22 and int(g[4]) == 16,
		"gridInfo(): the client uses the calibrated cell and origin (%s)" % str(g))
	# the Scout in column 21: its calibrated center is ~16 px left of where V1's width / cols grid puts it
	var cx_cal := origin.x + 21.5 * cell
	var cy_cal := origin.y + 8.5 * cell
	var cx_v1 := 21.5 * 795.0 / 22.0
	var hit_cal: Variant = await _eval("(function(){var t=hitTestToken(camX+%f*camZoom, camY+%f*camZoom); return t ? t.id : '';})()" % [cx_cal, cy_cal])
	check(str(hit_cal) == pc.id, "the token is hit at its calibrated center")
	# the web token is drawn larger than a cell's 0.42 (TokenDisplay.web_scale), so a click 16 px off still reaches it
	var center: Variant = await _eval("(function(){var s=state.creatures[0]; var c=cellCenter(gridInfo(), s.position[0], s.position[1], 1); return [c.x, c.y];})()")
	check(center is Array and absf(float(center[0]) - cx_cal) < 0.01 and absf(float(center[1]) - cy_cal) < 0.01,
		"...whose center is the calibrated one, not V1's width / cols position (%.1f px off)" % absf(cx_cal - cx_v1))
	var drop: Variant = await _eval("(function(){var g=gridInfo(); var mp=screenToMap(camX+(g.ox+18.5*g.cell)*camZoom, camY+(g.oy+9.5*g.cell)*camZoom); var p=mapToGrid(g, mp, 1); return [Math.round(p.gx), Math.round(p.gy)];})()")
	check(drop is Array and int(drop[0]) == 18 and int(drop[1]) == 9, "a drop at a cell's screen center resolves to that cell (%s)" % str(drop))
	await _eval("sendTokenMove('%s', 18, 9)" % pc.id)
	t0 = Time.get_ticks_msec()
	while pc.position != Vector2i(18, 9) and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	check(pc.position == Vector2i(18, 9), "the move arrives in cells (%s)" % pc.position)
	await _browser("resize", {"width": 1600, "height": 900})
	await _eval("resize(); fitMap(); render(); true")
	await _frames(10)
	await _shot("player_view_underground_outpost_1600x900")
	await _browser("resize", {"width": 1280, "height": 800})
	await _eval("resize(); fitMap(); render(); true")


func _test_video_map() -> void:
	section("video map (Swamp mp4) plays in the browser")
	var src := asset_file(SWAMP_MP4)
	if not FileAccess.file_exists(src):
		check(true, "skipped: %s not present" % SWAMP_MP4)
		return
	var dst := base.path_join(SWAMP_MP4)
	copy_file(src, dst)
	if FileAccess.file_exists(asset_file(SWAMP_POSTER)):
		copy_file(asset_file(SWAMP_POSTER), base.path_join(SWAMP_POSTER))
	S.start_encounter(dst, Vector2i(20, 11))
	await _frames(6)
	check(await _wait("state.is_video_map === true && mapImg && mapImg.tagName === 'VIDEO'", 10.0), "the browser switched to a <video> map (map_changed)")
	check(await _wait("mapImg.readyState >= 3 && mapImg.videoWidth === 1920 && mapImg.currentTime > 0.3 && !mapImg.paused", 25.0),
		"the mp4 streams and plays (1920 px wide, time advancing)")
	check(await _eval("state.map_width_px") == 0.0 and await _eval("state.map_width_sq") == 20.0, "video state: map_width_px 0, 20 columns")
	await _frames(20)
	await _shot("player_view_video_1280x800")
	# the video request used ranges: a direct probe of /map
	var probe: RefCounted = load("res://tests/net/tcp_probe.gd").new(self)
	await probe.connect_to(PV.get_port())
	var r: Dictionary = await probe.request("GET", "/map", {"Range": "bytes=0-1023"})
	check(r.get("status") == 206 and r["headers"]["content-type"] == "video/mp4" and r["body"].size() == 1024, "/map serves the mp4 with 206 ranges")
	r = await probe.request("GET", "/map", {"Accept": "image/avif,image/webp,*/*"})
	check(r.get("status") == 204, "the page's <img> probe of a video map gets 204 instead of 12 MB")
	probe.close()
	# back to the still map (map_changed again)
	S.start_encounter(map_path, Vector2i.ZERO)
	check(await _wait("state.is_video_map === false && mapImg && mapImg.tagName === 'IMG' && mapLoaded", 15.0), "switching back to the image map reloads it in the browser")


func _test_living_overlay() -> void:
	section("living map overlay (WebGL) behind the setting")
	# A fresh tab: the previous one streamed a 12 MB video map.
	await _browser("restart", {})
	S.set_map_setting("living", {"enabled": true, "water": 1.0, "foliage": 1.0, "clouds": 0.3, "fog": 0.2})
	PV.set_living_web_enabled(true)
	var t0 := Time.get_ticks_msec()
	while not bool(PV.get_state_snapshot().get("living", {}).get("enabled", false)) and Time.get_ticks_msec() - t0 < 10000:
		await process_frame
	check(bool(PV.get_state_snapshot().get("living", {}).get("enabled", false)), "the map analysis is ready for the browser")
	await _browser("open", {"url": "http://127.0.0.1:%d/" % PV.get_port(), "width": 1280, "height": 800})
	check(await _wait("window.__living && window.__living.ready === true && mapImg && mapImg.tagName === 'CANVAS' && window.__living.frames > 5", 25.0),
		"the page swapped the map for the WebGL living canvas and renders frames")
	check(await _eval("window.__living.error") == "", "no WebGL errors")
	var flow: Array = PV.get_state_snapshot().get("living", {}).get("settings", {}).get("water_flow", [])
	var seen: Variant = await _eval("state.living.settings.water_flow")
	check(flow.size() == 2 and seen is Array and (seen as Array).size() == 2
		and absf(float(seen[0]) - float(flow[0])) < 1e-6 and absf(float(seen[1]) - float(flow[1])) < 1e-6,
		"the page has the map's water flow for its shader (%s)" % str(seen))
	var sample := "(function(){var d=ctx.getImageData(Math.round(canvas.width/2)-40,Math.round(canvas.height/2)-40,80,80).data;var h=0;for(var i=0;i<d.length;i+=4){h=(h*31+d[i]+d[i+1]*3+d[i+2]*7)>>>0;}return h;})()"
	var a: Variant = await _eval(sample)
	await create_timer(0.7).timeout
	var b: Variant = await _eval(sample)
	check(a != null and a != b, "the map keeps animating (center region changes between frames)")
	await _frames(5)
	await _shot("player_view_living_1280x800")
	PV.set_living_web_enabled(false)
	S.set_map_setting("living", null)
	await _browser("open", {"url": "http://127.0.0.1:%d/" % PV.get_port(), "width": 1280, "height": 800})
	check(await _wait("mapLoaded === true && mapImg && mapImg.tagName === 'IMG' && typeof window.__living === 'undefined'", 15.0),
		"with the setting off the page is the plain V1 client again")


func _test_phone_layout() -> void:
	section("phone-sized viewport")
	await _browser("resize", {"width": 412, "height": 915})
	await _eval("resize(); loadMap(); true")
	check(await _wait("mapLoaded === true", 10.0), "map refit for a phone screen")
	await _frames(10)
	await _shot("player_view_phone_412x915")
	var logs := await _browser("logs")
	var errors := []
	for l in logs.get("logs", []):
		if str(l).begins_with("exception") or str(l).begins_with("console.error"):
			errors.append(l)
	check(errors.is_empty(), "no JavaScript errors in the browser console (%s)" % str(errors))


## A name with markup reaches every browser through the initiative panel; it must stay text.
func _test_names_are_text() -> void:
	section("a creature name with markup stays text (stored XSS)")
	var enc: EncounterState = S.encounter
	var pc := _pc()
	var old_name := pc.name
	var payload := "<img src=x onerror=\"window.__xss=1\"><b id=\"xss-b\">Mira</b><script>window.__xss=2</script>"
	var lit := JSON.stringify(payload)
	await _eval("delete window.__xss; true")
	enc.update_creature(pc.id, {"name": payload})
	enc.start_combat()
	check(await _wait("state && state.combat_started && state.initiative_order.some(function (c) { return c.name === %s; })" % lit, 10.0),
		"the browser received the name in the initiative order")
	check(await _wait("initPanel.style.display === 'block' && initPanel.querySelectorAll('.init-row').length > 1", 5.0), "the initiative panel is shown")
	await create_timer(0.6).timeout   # an injected <img src=x> would have failed and run its onerror by now
	var res: Variant = await _eval(("(function () { var names = Array.prototype.map.call(initPanel.querySelectorAll('.init-name'), function (e) { return e.textContent; });"
		+ " return {tags: initPanel.querySelectorAll('img, script, b').length, bold: document.getElementById('xss-b') !== null, ran: typeof window.__xss,"
		+ " shown: names.indexOf(%s) >= 0}; })()") % lit)
	check(res is Dictionary and int(res.get("tags", -1)) == 0 and res.get("bold") == false, "no element was made from the name (%s)" % str(res))
	check(res is Dictionary and res.get("ran") == "undefined", "no script from the name ran")
	check(res is Dictionary and res.get("shown") == true, "the panel shows the name literally")
	var box: Variant = await _eval("(function () { var r = initPanel.getBoundingClientRect(); return [r.left, r.right, window.innerWidth]; })()")
	check(box is Array and float(box[0]) >= 0.0 and float(box[1]) <= float(box[2]),
		"a long name is cut short: the panel stays on the phone screen (left, right, width: %s)" % str(box))
	await _shot("player_view_initiative_markup_name")
	enc.end_combat()
	enc.update_creature(pc.id, {"name": old_name})
	check(await _wait("state && !state.combat_started && initPanel.style.display === 'none'", 5.0), "combat ended: the panel is hidden again")


## The browser itself sends Origin: a socket to this server from a page of another origin is refused.
func _test_cross_origin_socket() -> void:
	section("a WebSocket from another origin is refused in the browser")
	var probe := ("new Promise(function (done) { var w = new WebSocket('ws://%s:%d/ws'), got = false;"
		+ " w.onmessage = function () { got = true; w.close(); };"
		+ " w.onclose = function (e) { done({state: got, code: e.code}); };"
		+ " setTimeout(function () { done({timeout: true, state: got}); }, 6000); })")
	var port: int = PV.get_port()
	var n_clients: int = PV.get_client_count()
	var own: Variant = await _eval(probe % ["127.0.0.1", port])
	check(own is Dictionary and own.get("state") == true, "same origin (this page's own address): opens and receives the state (%s)" % str(own))
	await _frames(4)
	var other: Variant = await _eval(probe % ["localhost", port])
	check(other is Dictionary and other.get("state") == false and int(other.get("code", 0)) == 1006,
		"from http://127.0.0.1:%d to ws://localhost:%d: refused before any state (%s)" % [port, port, str(other)])
	var refused_403 := false
	for l in (await _browser("logs")).get("logs", []):
		if str(l).contains("ws://localhost:%d/ws" % port) and str(l).contains("403"):
			refused_403 = true
	check(refused_403, "...by the server's 403 answer to the handshake (browser log)")
	var t0 := Time.get_ticks_msec()
	while PV.get_client_count() != n_clients and Time.get_ticks_msec() - t0 < 3000:
		await process_frame
	check(PV.get_client_count() == n_clients and await _eval("ws.readyState") == 1.0, "the page's own socket is untouched (clients: %d)" % PV.get_client_count())
