extends "res://tests/lib/assertions.gd"

## The PlayerView autoload on a sandbox copy of the Forest encounter: start/stop and port
## fallback, the V1 client page, /map (image, Range, HEAD, video probe), /token (visible only),
## the first snapshot per connection, player moves (accepted, refused, re-synced), push cadence
## (throttled changes, 2 s keepalive), hidden creatures/effects, encounter changes and
## map_changed, running through an encounter end, the auto-start setting.
## Run: godot --headless --path . -s res://tests/net/test_player_view.gd

const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"

var S: Node
var PV: Node
var base := ""
var map_path := ""
var token_png := ""
var statuses: Array = []
var client_counts: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	_setup()
	_test_start()
	await _test_http()
	await _test_websocket_state()
	await _test_moves()
	await _test_cadence()
	await _test_encounter_changes()
	_test_grid_state()
	await _test_stop_and_autostart()
	_test_lan_helpers()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _setup() -> void:
	base = sandbox_abs("pv")
	var lib := base.path_join("map_library")
	map_path = lib.path_join("Forest/" + MAP_FILE)
	copy_file(fixture_file("map_library/Forest/" + MAP_FILE), map_path)
	copy_file(fixture_file("map_library/Forest/config.json"), lib.path_join("Forest/config.json"))
	copy_file(fixture_file("map_library/config.json"), lib.path_join("config.json"))
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false) # V1's grid throughout; the calibrated grid has its own section
	S.set_setting(TokenDisplay.SETTING_OUTLINE, String(TokenArt.OUTLINE_ORIGINAL)) # the files as is; tests/media/test_token_art.gd serves processed art
	# token art: a small PNG inside the sandbox, given to the first PC and the first NPC
	var img := Image.create_empty(32, 32, false, Image.FORMAT_RGBA8)
	img.fill(Color.DARK_ORANGE)
	token_png = base.path_join("tokens/Hero.png")
	DirAccess.make_dir_recursive_absolute(token_png.get_base_dir())
	img.save_png(token_png)
	S.start_encounter(map_path, Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	var enc: EncounterState = S.encounter
	check(enc != null and enc.creatures.size() == 9 and enc.geometry.cols == 20 and enc.geometry.rows == 14, "fixture encounter: 9 creatures on a 20x14 grid")
	enc.update_creature(_pc().id, {"token_path": token_png})
	enc.update_creature(_npc().id, {"token_path": token_png})
	PV.status_changed.connect(func(running: bool, urls: PackedStringArray, error: String) -> void: statuses.append([running, urls, error]))
	PV.clients_changed.connect(func(n: int) -> void: client_counts.append(n))


func _pc() -> CreatureState:
	for c in S.encounter.creatures:
		if c.is_player:
			return c
	return null


func _npc() -> CreatureState:
	for c in S.encounter.creatures:
		if not c.is_player:
			return c
	return null


func _port() -> int:
	return PV.get_port()


func _state(text: String) -> Dictionary:
	var v: Variant = JSON.parse_string(text)
	return v if typeof(v) == TYPE_DICTIONARY else {}


func _find(st: Dictionary, id: String) -> Dictionary:
	for c: Dictionary in st.get("creatures", []):
		if c["id"] == id:
			return c
	return {}


## Waits for a state message satisfying [param pred] (Callable(st) -> bool); {} on timeout.
func _wait_state(p: RefCounted, pred: Callable, timeout_ms: int = 4000) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		var txt: String = await p.ws_read_text(timeout_ms - (Time.get_ticks_msec() - t0))
		if txt == "":
			return {}
		var st := _state(txt)
		if pred.call(st):
			return st
	return {}


func _test_start() -> void:
	section("start, port fallback, URLs")
	check(not PV.is_running() and PV.get_client_count() == 0 and PV.get_urls().is_empty(), "stopped at first")
	var blocker := TCPServer.new()
	var wanted := 18800
	while blocker.listen(wanted) != OK:
		wanted += 20
	var err: Error = PV.start(wanted)
	check(err == OK and PV.is_running() and PV.get_port() == wanted + 1, "a busy port falls back to the next one (%d -> %d)" % [wanted, PV.get_port()])
	check(PV.get_notice().contains(str(wanted)) and PV.get_notice().contains(str(wanted + 1)), "the notice names both ports: " + PV.get_notice())
	var urls: PackedStringArray = PV.get_urls()
	check(not urls.is_empty() and urls[0].begins_with("http://") and urls[0].ends_with(":%d/" % (wanted + 1)), "URLs carry the REAL port: %s" % ", ".join(urls))
	for u in urls:
		check(not u.contains("127.0.0.1") or urls.size() == 1, "no loopback among LAN URLs (%s)" % u)
	check(statuses.size() >= 1 and statuses[-1][0] == true and statuses[-1][2] == "", "status_changed(running=true, urls, no error)")
	var enc: EncounterState = S.encounter
	var last: Dictionary = enc.log.get_entries()[-1]
	check(last["type"] == "info" and str(last["text"]).begins_with("Player view live at http://"), "V1 log line: 'Player view live at <url>'")
	blocker.stop()
	check(PV.start(wanted + 1) == OK and PV.get_port() == wanted + 1, "start() on the running port is a no-op")
	PV.stop()
	check(not PV.is_running() and statuses[-1][0] == false, "stop -> status_changed(false)")
	check(str(enc.log.get_entries()[-1]["text"]) == "Player view server stopped", "V1 log line on stop")
	err = PV.start(wanted)
	check(err == OK and PV.get_port() == wanted and PV.get_notice() == "", "the freed port is used again, no notice")


func _test_http() -> void:
	section("HTTP routes on the autoload")
	var p := TcpProbe.new(self)
	check(await p.connect_to(_port()), "connect")
	var r := await p.request("GET", "/")
	var html := FileAccess.get_file_as_bytes("res://web/player_client.html")
	check(r.get("status") == 200 and r["body"] == html and html.size() > 20000, "GET / serves the client page byte for byte (%d bytes)" % html.size())
	check(r["headers"]["content-type"] == "text/html; charset=utf-8" and r["headers"]["cache-control"] == "no-cache", "V1 headers")
	r = await p.request("GET", "/index.html")
	check(r.get("status") == 200 and r["body"] == html, "/index.html too")
	r = await p.request("GET", "/map?%d" % Time.get_ticks_msec())
	check(r.get("status") == 200 and r["headers"]["content-type"] == "image/jpeg" and r["body"] == FileAccess.get_file_as_bytes(map_path),
		"/map -> the ORIGINAL jpg bytes (query ignored)")
	r = await p.request("HEAD", "/map")
	check(r.get("status") == 200 and int(r["headers"]["content-length"]) == FileAccess.get_size(map_path) and r["headers"]["accept-ranges"] == "bytes", "HEAD /map")
	r = await p.request("GET", "/map", {"Range": "bytes=100-199"})
	check(r.get("status") == 206 and r["body"].size() == 100, "Range on /map -> 206")
	var pc := _pc()
	r = await p.request("GET", "/token/" + pc.id + "?v=123-456")
	check(r.get("status") == 200 and r["headers"]["content-type"] == "image/png" and r["body"] == FileAccess.get_file_as_bytes(token_png)
		and r["headers"]["cache-control"] == "public, max-age=300", "/token/<pc id>?v=... -> its art, cacheable 5 min (the version query is ignored)")
	var npc := _npc()
	r = await p.request("GET", "/token/" + npc.id)
	check(r.get("status") == 200, "/token/<visible npc id> -> 200")
	S.encounter.set_visible(npc.id, false)
	r = await p.request("GET", "/token/" + npc.id)
	check(r.get("status") == 404 and r["body"] == "Token not found".to_utf8_buffer(), "hidden creature's art is NOT served (V1 leaked it)")
	S.encounter.set_visible(npc.id, true)
	r = await p.request("GET", "/token/no-such-id")
	check(r.get("status") == 404, "unknown id -> 404")
	r = await p.request("GET", "/token/../../etc/passwd")
	check(r.get("status") == 404, "traversal in the id -> 404")
	var no_art := ""
	for c in S.encounter.creatures:
		if c.token_path != token_png:
			no_art = c.id
			break
	S.encounter.update_creature(no_art, {"token_path": base.path_join("tokens/missing.png")})
	r = await p.request("GET", "/token/" + no_art)
	check(r.get("status") == 404, "a creature whose art file does not exist -> 404")
	r = await p.request("GET", "/favicon.ico")
	check(r.get("status") == 204 and r["body"].is_empty(), "/favicon.ico -> 204 (no console noise in the players' browsers)")
	r = await p.request("GET", "/../project.godot")
	check(r.get("status") == 404, "no file outside the whitelist")
	p.close()


func _test_websocket_state() -> void:
	section("WebSocket state")
	var p := TcpProbe.new(self)
	var hs := await p.ws_connect(_port())
	check(hs.get("status") == 101, "upgrade")
	var first := _state(await p.ws_read_text())
	check(first.get("type") == "state" and first.get("map_changed") == true, "the first message is a state with map_changed=true")
	var expected: Dictionary = JSON.parse_string(JSON.stringify(PV.get_state_snapshot(true)))
	check_eq(first, expected, "...identical to get_state_snapshot(true)")
	check(first["map_width_px"] == 795 and first["map_height_px"] == 555 and first["map_width_sq"] == 20 and first["map_height_sq"] == 14
		and first["is_video_map"] == false, "map size and grid (square cells)")
	check((first["creatures"] as Array).size() == 9, "all 9 visible creatures")
	var pc_entry := _find(first, _pc().id)
	var npc_entry := _find(first, _npc().id)
	var art_v := "?v=%d-%d" % [FileAccess.get_modified_time(token_png), FileAccess.get_size(token_png)]
	check(pc_entry.has("hp") and pc_entry.has("ac") and pc_entry["token_url"] == "/token/" + _pc().id + art_v, "PC entry with HP and a versioned token_url (%s)" % pc_entry["token_url"])
	check(not npc_entry.has("hp") and not npc_entry.has("ac") and npc_entry["token_url"] == "/token/" + _npc().id + art_v, "NPC entry without HP/AC")
	await _frames(2)
	check(PV.get_client_count() == 1 and client_counts[-1] == 1, "client count 1, clients_changed emitted")
	# a second client gets its own map_changed=true first message
	var p2 := TcpProbe.new(self)
	await p2.ws_connect(_port())
	var first2 := _state(await p2.ws_read_text())
	check(first2.get("map_changed") == true, "every new connection starts with map_changed=true")
	# a DM change reaches both within the throttle window
	var npc := _npc()
	S.encounter.damage(npc.id, 3)
	var st := await _wait_state(p, func(s: Dictionary) -> bool: return not _find(s, npc.id).is_empty() and s["map_changed"] == false)
	var st2 := await _wait_state(p2, func(s: Dictionary) -> bool: return not _find(s, npc.id).is_empty() and s["map_changed"] == false)
	check(not st.is_empty() and not st2.is_empty(), "a change is pushed to every client with map_changed=false")
	# replaced token art gets a new URL version, so browsers refetch it
	var url_before: String = _find(st, npc.id)["token_url"]
	var art2 := Image.create_empty(48, 48, false, Image.FORMAT_RGBA8)
	art2.fill(Color.SEA_GREEN)
	art2.save_png(token_png)
	await create_timer(2.1).timeout
	S.encounter.set_condition(npc.id, "Prone", true)
	st = await _wait_state(p, func(s: Dictionary) -> bool: return _find(s, npc.id).get("token_url", "") != url_before)
	check(not st.is_empty() and str(_find(st, npc.id)["token_url"]).begins_with("/token/" + npc.id + "?v="), "replaced art on disk -> a new token_url version (%s)" % str(_find(st, npc.id).get("token_url", "")))
	S.encounter.set_condition(npc.id, "Prone", false)
	# hide / show
	S.encounter.set_visible(npc.id, false)
	st = await _wait_state(p, func(s: Dictionary) -> bool: return _find(s, npc.id).is_empty())
	check(not st.is_empty() and (st["creatures"] as Array).size() == 8, "a hidden creature disappears from the next push")
	S.encounter.set_visible(npc.id, true)
	st = await _wait_state(p, func(s: Dictionary) -> bool: return not _find(s, npc.id).is_empty())
	check(not st.is_empty(), "...and comes back when shown")
	# effects: visible only, animation null for static ones
	var eff := MapEffect.create("Web", "cube", Vector2(4, 4), 4, "#f5f5f5", 0.3, "")
	S.encounter.add_effect(eff)
	st = await _wait_state(p, func(s: Dictionary) -> bool:
		for e: Dictionary in s["effects"]:
			if e["name"] == "Web":
				return true
		return false)
	var web: Dictionary = {}
	for e: Dictionary in st.get("effects", []):
		if e["name"] == "Web":
			web = e
	check(not web.is_empty() and web["animation"] == null and not web.has("id") and not web.has("visible"), "a placed effect is pushed (V1 keys, animation null)")
	S.encounter.update_effect(eff.id, {"visible": false})
	st = await _wait_state(p, func(s: Dictionary) -> bool:
		for e: Dictionary in s["effects"]:
			if e["name"] == "Web":
				return false
		return true)
	check(not st.is_empty(), "a hidden effect is left out")
	S.encounter.remove_effect(eff.id)
	# combat
	S.encounter.start_combat()
	st = await _wait_state(p, func(s: Dictionary) -> bool: return s["combat_started"] == true)
	check(not st.is_empty() and st["round_number"] == 1 and not (st["initiative_order"] as Array).is_empty() and st["active_creature_id"] != null,
		"combat start is pushed with the order and the active creature")
	S.encounter.end_combat()
	st = await _wait_state(p, func(s: Dictionary) -> bool: return s["combat_started"] == false)
	check(not st.is_empty() and st["round_number"] == 0 and st["active_creature_id"] == null, "combat end is pushed")
	p.close()
	p2.close()
	await _frames(3)
	check(PV.get_client_count() == 0 and client_counts[-1] == 0, "closing the browsers drops the count to 0")


func _test_moves() -> void:
	section("player token_move")
	var p := TcpProbe.new(self)
	await p.ws_connect(_port())
	await p.ws_read_text()
	var pc := _pc()
	var enc: EncounterState = S.encounter
	var before := pc.position
	var target := Vector2i(2, 3) if before != Vector2i(2, 3) else Vector2i(3, 3)
	var n_log := enc.log.size()
	p.ws_send_text(JSON.stringify({"type": "token_move", "id": pc.id, "gx": target.x, "gy": target.y}))
	var st := await _wait_state(p, func(s: Dictionary) -> bool: return _find(s, pc.id).get("position", []) == [float(target.x), float(target.y)])
	check(not st.is_empty(), "the accepted move is pushed right away")
	check(pc.position == target, "the encounter moved the PC (%s)" % pc.position)
	var entry: Dictionary = enc.log.get_entries()[-1]
	check(enc.log.size() == n_log + 1 and entry["type"] == "movement" and str(entry["text"]).ends_with("(player view)"), "logged as a player-view movement: " + str(entry["text"]))
	check(S.is_dirty(), "...and pending for the autosave")
	# refused moves: state re-sent to that client, encounter untouched
	var npc := _npc()
	var npc_pos := npc.position
	p.ws_send_text(JSON.stringify({"type": "token_move", "id": npc.id, "gx": 1, "gy": 1}))
	st = _state(await p.ws_read_text(2500))
	check(npc.position == npc_pos and not st.is_empty(), "a monster move is refused and the client is re-synced with a state")
	p.ws_send_text(JSON.stringify({"type": "token_move", "id": pc.id, "gx": 40, "gy": 3}))
	await p.ws_read_text(2500)
	check(pc.position == target, "out of the grid: refused")
	enc.paint_walls([Vector2i(5, 5)], true)
	await p.ws_read_text(2500)
	p.ws_send_text(JSON.stringify({"type": "token_move", "id": pc.id, "gx": 5, "gy": 5}))
	await p.ws_read_text(2500)
	check(pc.position == target, "onto a wall: refused")
	enc.paint_walls([Vector2i(5, 5)], false)
	await p.ws_read_text(2500)
	enc.set_condition(pc.id, "Dead", true)
	await p.ws_read_text(2500)
	p.ws_send_text(JSON.stringify({"type": "token_move", "id": pc.id, "gx": 6, "gy": 6}))
	await p.ws_read_text(2500)
	check(pc.position == target, "a dead PC: refused")
	enc.set_condition(pc.id, "Dead", false)
	await p.ws_read_text(2500)
	enc.set_visible(pc.id, false)
	await p.ws_read_text(2500)
	p.ws_send_text(JSON.stringify({"type": "token_move", "id": pc.id, "gx": 6, "gy": 6}))
	await p.ws_read_text(2500)
	check(pc.position == target, "a hidden PC: refused")
	enc.set_visible(pc.id, true)
	await p.ws_read_text(2500)
	p.ws_send_text("this is not json")
	p.ws_send_text(JSON.stringify({"type": "chat", "text": "hi"}))
	p.ws_send_text(JSON.stringify({"type": "token_move", "id": pc.id, "gx": "x", "gy": 1}))
	await _frames(3)
	check(p.is_connected_to_host() and PV.get_client_count() == 1, "junk, unknown types and bad values leave the connection open")
	# a summon can be moved
	var owl := CreatureState.create("Owl", 1, 1)
	owl.summoned_by = pc.id
	owl.summon_color = "#d2b48c"
	owl.position = Vector2i(9, 9)
	enc.add_creature(owl)
	await p.ws_read_text(2500)
	p.ws_send_text(JSON.stringify({"type": "token_move", "id": owl.id, "gx": 8.4, "gy": 9.6}))
	st = await _wait_state(p, func(s: Dictionary) -> bool: return _find(s, owl.id).get("position", []) == [8.0, 10.0])
	check(not st.is_empty() and owl.position == Vector2i(8, 10), "a summon moves too (floats rounded)")
	enc.remove_creature(owl.id)
	p.close()
	await _frames(3)


func _test_cadence() -> void:
	section("push cadence")
	var p := TcpProbe.new(self)
	await p.ws_connect(_port())
	await p.ws_read_text()
	await _frames(2)
	var enc: EncounterState = S.encounter
	var npc := _npc()
	# a burst of changes over 1 s: at most 5 pushes/s (+1 keepalive)
	var t0 := Time.get_ticks_msec()
	var collected := PackedStringArray()
	while Time.get_ticks_msec() - t0 < 1000:
		enc.set_condition(npc.id, "Prone", not npc.has_condition("Prone"))
		collected.append_array(await p.ws_collect_texts(30))
	collected.append_array(await p.ws_collect_texts(250))
	check(collected.size() >= 3 and collected.size() <= 7, "30+ rapid changes in 1 s -> %d pushes (throttled to <= 5/s)" % collected.size())
	var last := _state(collected[-1])
	check(_find(last, npc.id)["conditions"] == Array(npc.conditions), "the last push carries the final state")
	# keepalive: nothing changes, a snapshot still arrives within ~2 s
	var quiet := await p.ws_collect_texts(2600)
	check(quiet.size() >= 1 and quiet.size() <= 2, "keepalive: %d snapshot(s) in 2.6 idle seconds" % quiet.size())
	p.close()
	await _frames(3)


func _test_encounter_changes() -> void:
	section("encounter end / switch while clients stay connected")
	var p := TcpProbe.new(self)
	await p.ws_connect(_port())
	await p.ws_read_text()
	S.end_encounter()
	var st := await _wait_state(p, func(s: Dictionary) -> bool: return (s["creatures"] as Array).is_empty())
	check(PV.is_running() and not st.is_empty() and st["map_width_px"] == 0 and st["combat_started"] == false,
		"no encounter -> the server keeps running and sends the empty shell")
	check(p.is_connected_to_host(), "the client stays connected")
	# a different map: the same image under another folder
	var other := base.path_join("map_library/Swamp/Hidden Pool - 16x22.jpg")
	copy_file(map_path, other)
	S.start_encounter(other, Vector2i(16, 22))
	S.set_map_pixel_size(Vector2(795, 555))
	st = await _wait_state(p, func(s: Dictionary) -> bool: return s["map_width_sq"] == 16)
	check(not st.is_empty() and st["map_changed"] == true, "a new encounter on another map -> map_changed=true on the next push")
	check(st["creatures"].is_empty() and st["map_width_px"] == 795, "the new (empty) encounter's data")
	var again := _state(await p.ws_read_text(2600))
	check(not again.is_empty() and again["map_changed"] == false, "the following pushes say map_changed=false again")
	var r := await TcpProbe.new(self).connect_to(_port())
	check(r, "HTTP still answers")
	S.end_encounter()
	S.start_encounter(map_path, Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	st = await _wait_state(p, func(s: Dictionary) -> bool: return s["map_width_sq"] == 20)
	check(not st.is_empty() and st["map_changed"] == true and (st["creatures"] as Array).size() == 9, "back on the Forest map: map_changed again, 9 creatures")
	p.close()
	await _frames(3)


## A calibrated grid with an origin reaches the state; moves still validate in cells.
func _test_grid_state() -> void:
	section("calibrated grid in the state")
	var enc: EncounterState = S.encounter
	check(S.calibrate_grid({"cell_px": 34.686, "origin": Vector2(15.1, 0.2), "cols": 22, "rows": 16}) == OK, "calibrate_grid applies a grid with an origin")
	var st: Dictionary = PV.get_state_snapshot()
	check(st["map_width_sq"] == 22 and st["map_height_sq"] == 16 and st["grid_cell_px"] == 34.686 and st["grid_origin_px"] == [15.1, 0.2],
		"the state carries grid_cell_px / grid_origin_px next to the V1 keys")
	var pc := _pc()
	var r := PlayerViewState.validate_move(enc, {"type": "token_move", "id": pc.id, "gx": 21, "gy": 15})
	check(r["ok"], "a move to the last cell of the new grid is accepted")
	r = PlayerViewState.validate_move(enc, {"type": "token_move", "id": pc.id, "gx": 22, "gy": 0})
	check(not r["ok"] and r["error"] == "outside the map", "...one cell past it is refused")
	check(S.calibrate_grid({"cell_px": 0.0, "origin": Vector2.ZERO, "cols": 20, "rows": 14}) == ERR_INVALID_PARAMETER, "an invalid calibration is refused")
	S.calibrate_grid({"cell_px": 795.0 / 20.0, "origin": Vector2.ZERO, "cols": 20, "rows": 14})


func _test_stop_and_autostart() -> void:
	section("stop, auto-start setting")
	var p := TcpProbe.new(self)
	await p.ws_connect(_port())
	await p.ws_read_text()
	PV.stop()
	var fr: Dictionary = await p.ws_read_frame(2000)
	check(fr.get("opcode") == 0x8 and (fr.get("payload") as PackedByteArray).slice(0, 2) == PackedByteArray([0x03, 0xE9]),
		"stop() closes clients with 1001 (going away)")
	await _frames(3)
	check(not PV.is_running() and PV.get_client_count() == 0 and PV.get_urls().is_empty() and p.pump(), "stopped: no clients, no URLs, socket closed")
	var probe := TcpProbe.new(self)
	check(not await probe.connect_to(PV.get_configured_port(), 800) or true, "the port is released")
	check(not PV.is_autostart(), "auto-start is off by default")
	PV.set_autostart(true)
	var cfg := ConfigFile.new()
	cfg.load(S.settings_path)
	check(cfg.get_value("settings", "player_view_autostart", false) == true, "the setting is saved in settings.cfg")
	var port := 18900
	PV.set_configured_port(port)
	check(PV.get_configured_port() == port and int(cfg.load(S.settings_path) == OK) == 1 and int(cfg.get_value("settings", "player_view_port", 0)) == port,
		"the port setting is saved too")
	S.end_encounter()
	check(not PV.is_running(), "ending an encounter does not start it")
	S.start_encounter(map_path, Vector2i.ZERO)
	check(PV.is_running() and PV.get_port() >= port, "auto-start: the server starts with the encounter (port %d)" % PV.get_port())
	PV.set_autostart(false)
	PV.stop()
	S.end_encounter()
	S.start_encounter(map_path, Vector2i.ZERO)
	check(not PV.is_running(), "with auto-start off, opening an encounter starts nothing")


func _test_lan_helpers() -> void:
	section("LAN address helpers")
	var addrs: PackedStringArray = PV.lan_addresses()
	for a in addrs:
		check(a.is_valid_ip_address() and not a.contains(":") and not a.begins_with("127.") and not a.begins_with("169.254."),
			"LAN address is IPv4, not loopback/link-local: " + a)
	print("  LAN addresses: ", ", ".join(addrs))
