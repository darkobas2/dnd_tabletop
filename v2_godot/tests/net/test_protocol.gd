extends "res://tests/lib/assertions.gd"

## The per-player protocol on /v2/ws over raw sockets (ROADMAP §6): the new routes (/play, /tv, /app, /v2/info,
## /portrait) and their headers; hello and its deadline; the welcome, state, me and replay; moves of the seat's own
## creatures only (summons too, the own-turn switch, walls, hidden, a paused seat); rolls with visibility (public to
## every phone and the TV, DM only to the roller and the DM), checks with the sheet's modifiers and real dice;
## acknowledgements and de-duplication after a reconnect; DM changes reaching the phone; devices (a 2nd device notice,
## one device only); kick (4001), re-pair (4003); failed hellos (4029, 429), sockets per address, the 16 KB frame cap,
## rate limits (1008); the TV is read only; the shared page turns read only once every character has a phone (D29)
## and keeps the own-turn switch and paused seats; deeply nested JSON logs no engine error; a corrupt seat file and a
## device outside the network are reported to the DM.
## Run: godot --headless --path . -s res://tests/net/test_protocol.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18930

var S: Node
var PV: Node
var base := ""
var lib := ""
var notices: Array = []
var _did := 0


## Collects the engine's errors while a check runs.
class ErrorLog extends Logger:
	var lines := PackedStringArray()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool,
			_error_type: int, _script_backtrace: Array[ScriptBacktrace]) -> void:
		lines.append("%s %s" % [code, rationale])


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	_setup()
	await _test_routes()
	await _test_hello()
	await _test_join()
	await _test_moves()
	await _test_rolls()
	await _test_replay_and_dedupe()
	await _test_dm_changes()
	await _test_devices()
	await _test_kick_and_repair()
	await _test_limits()
	await _test_failed_hellos()
	await _test_classic_read_only()
	await _test_classic_rules()
	await _test_nested_json()
	_test_reports()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## The frozen fixture with the party adopted as characters: the 5 PCs of the Forest map are linked.
func _setup() -> void:
	base = Fixture.build(self, "proto", false)
	lib = base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	var enc: EncounterState = S.encounter
	enc.end_combat()
	check(S.characters.links.size() == 5, "5 player creatures are characters")
	check(PV.start(PORT) == OK, "the player view runs on %d" % PV.get_port())
	PV.notice.connect(func(text: String, kind: StringName) -> void: notices.append([text, kind]))
	check(PV.get_seat_rows().filter(func(r: Dictionary) -> bool: return not r.get("missing", false)).size() == 5, "a seat per character on the map")


func _rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r: Dictionary in PV.get_seat_rows():
		if not r.get("missing", false):
			out.append(r)
	return out


func _token(seat_id: String) -> String:
	return str(PV.seats.get_seat(seat_id)["token"])


func _creature(seat_id: String) -> CreatureState:
	return S.characters.creature_for(str(PV.seats.get_seat(seat_id)["character_id"]))


func _next_did() -> String:
	_did += 1
	return "%016x" % (0x1000 + _did)


## A player socket that said hello and got its welcome, state and me.
func _player(seat_id: String, did: String = "", extra: Dictionary = {}) -> RefCounted:
	var c := V2.new(self)
	await c.open(PV.get_port())
	var hello := {"mode": "player", "k": _token(seat_id), "inst": _next_did(), "did": did if did != "" else _next_did(), "dev": "test phone"}
	hello.merge(extra, true)
	c.hello(hello)
	await c.wait_type("me")
	return c


func _tv() -> RefCounted:
	var c := V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "tv", "inst": _next_did()})
	await c.wait_type("state")
	return c


func _close_all(list: Array) -> void:
	for c: RefCounted in list:
		c.close()
	var t0 := Time.get_ticks_msec()
	while PV.hub.conns().size() > 0 and Time.get_ticks_msec() - t0 < 3000:
		await process_frame


func _fetch(path: String, host: String = "127.0.0.1") -> Dictionary:
	var p := TcpProbe.new(self)
	await p.connect_to(PV.get_port())
	var r: Dictionary = await p.request("GET", path, {"Host": "%s:%d" % [host, PV.get_port()]})
	p.close()
	return r


func _test_routes() -> void:
	section("routes of the player app")
	for path in ["/play", "/tv"]:
		var page: Dictionary = await _fetch(path)
		var csp := str(page.get("headers", {}).get("content-security-policy", ""))
		var body := (page.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
		check(page.get("status") == 200 and str(page["headers"]["content-type"]).begins_with("text/html"), "GET %s -> the app page" % path)
		check(csp.contains("default-src 'none'") and csp.contains("script-src 'self'") and csp.contains("style-src 'self'")
			and csp.contains("connect-src 'self' ws://127.0.0.1:%d" % PV.get_port()) and csp.contains("frame-ancestors 'none'")
			and csp.contains("base-uri 'none'") and csp.contains("form-action 'none'"), "%s carries the app's CSP: %s" % [path, csp])
		check(page["headers"].get("x-content-type-options") == "nosniff" and page["headers"].get("referrer-policy") == "no-referrer", "...and the security headers")
		check(body.contains("/app/app.js?v=") and not body.contains("%%V%%") and not body.contains("<script>") and not body.contains("style="),
			"%s names its files with a version and has no inline script or style" % path)
	var r := await _fetch("/play", "localhost")
	check(str(r["headers"]["content-security-policy"]).contains("ws://localhost:%d" % PV.get_port()), "the CSP follows the address the page was opened through")
	r = await _fetch("/app/app.js")
	check(r.get("status") == 200 and str(r["headers"]["content-type"]).begins_with("application/javascript")
		and str(r["headers"]["cache-control"]).contains("immutable") and r["body"] == FileAccess.get_file_as_bytes("res://web/play/app.js"),
		"/app/app.js: the file, cached for good (its URL carries the version)")
	var board_js: Dictionary = await _fetch("/app/board.js")
	var scripts: String = (r["body"] as PackedByteArray).get_string_from_utf8() + (board_js["body"] as PackedByteArray).get_string_from_utf8()
	check(scripts.length() > 20000, "the app's scripts were served")
	for sink in ["innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "createContextualFragment", "DOMParser", "srcdoc", "eval(", "new Function"]:
		check(not scripts.contains(sink), "no %s in the app's scripts (text is set with textContent)" % sink)
	r = await _fetch("/app/app.css")
	check(r.get("status") == 200 and str(r["headers"]["content-type"]).begins_with("text/css"), "/app/app.css")
	r = await _fetch("/app/conditions.json")
	var conds: Variant = JSON.parse_string((r["body"] as PackedByteArray).get_string_from_utf8())
	check(conds is Array and (conds as Array).size() == 18 and str(conds[0]["color"]).begins_with("#"), "/app/conditions.json: the 18 conditions with colors and glyphs")
	for bad in ["/app/", "/app/../project.godot", "/app/index.html", "/app/x.js", "/play/x", "/v2/", "/portrait/", "/portrait/../x", "/portrait/c_00000000"]:
		check((await _fetch(bad)).get("status") == 404, "%s -> 404" % bad)
	r = await _fetch("/v2/info")
	var info: Variant = JSON.parse_string((r["body"] as PackedByteArray).get_string_from_utf8())
	check(info is Dictionary and info["protocols"] == [1.0, 2.0] and str(info["version"]).length() == 10 and (info as Dictionary).size() == 4,
		"/v2/info: {app, protocols [1, 2], version, features}: %s" % str(info))
	var seat: Dictionary = _rows()[0]
	var cid := str(seat["character_id"])
	check((await _fetch("/portrait/" + cid)).get("status") == 404, "a character without an accepted portrait: 404")
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color.GOLD)
	img.save_png(CharacterStore.root_dir().path_join(cid).path_join("portrait.png"))
	check((await _fetch("/portrait/" + cid)).get("status") == 404, "a portrait file the character's record does not list: 404")
	S.characters.edit(cid, func(rec: Dictionary) -> Dictionary:
		rec["portrait"] = PortraitFiles.meta(PortraitCatalog.DEFAULT_MODEL, "sticker", 0.1, PortraitConsent.record("en", true, "Ana"))
		return rec)
	r = await _fetch("/portrait/" + cid + "?v=1")
	check(r.get("status") == 200 and r["headers"]["content-type"] == "image/png" and (r["body"] as PackedByteArray).size() > 50,
		"/portrait/<character id>: the accepted portrait of a seated character")
	var p := TcpProbe.new(self)
	var hs: Dictionary = await p.ws_connect(PV.get_port(), "/v2/ws", "Origin: http://evil.example\r\n")
	check(hs.get("status") == 403, "the Origin rule covers /v2/ws too")
	p.close()
	p = TcpProbe.new(self)
	await p.connect_to(PV.get_port())
	var plain: Dictionary = await p.request("GET", "/v2/ws")
	check(plain.get("status") == 426, "GET /v2/ws without an upgrade -> 426")
	p.close()


func _test_hello() -> void:
	section("hello")
	var c := V2.new(self)
	check(await c.open(PV.get_port()) == 101, "/v2/ws upgrades")
	await c.pump(400)
	check(c.got.is_empty(), "nothing is sent before the hello")
	check(await c.wait_closed(6500) == 4000, "no hello within 5 s -> closed with 4000")
	for bad: Array in [[{"t": "move", "n": 1, "id": "x", "cell": [1, 1]}, "an action first"], [{"t": "hello", "v": 1, "mode": "tv"}, "protocol 1"],
			[{"t": "hello", "v": 2, "mode": "spectator"}, "an unknown mode"], [{"t": "hello", "v": 2, "mode": "dm"}, "the DM's mode"]]:
		c = V2.new(self)
		await c.open(PV.get_port())
		c.send(bad[0])
		check(await c.wait_closed() == 4000, "%s -> 4000" % bad[1])
	c = V2.new(self)
	await c.open(PV.get_port())
	c.send_raw_text("not json")
	check(await c.wait_closed() == 4000, "junk instead of a hello -> 4000")
	for k in ["", "x", SeatRegistry.new_token()]:
		c = V2.new(self)
		await c.open(PV.get_port())
		c.hello({"mode": "player", "k": k})
		var code := await c.wait_closed()
		var bye: Dictionary = await c.wait_type("bye", 0, 200)
		check(code == 4003 and bye.get("code") == 4003.0, "an unknown key (%s) -> bye and 4003" % ("empty" if k == "" else k.left(6)))
	PV.stop()
	PV.start(PORT)   # the failed hellos above count against this address


func _test_join() -> void:
	section("welcome, state, me")
	var seat: Dictionary = _rows()[0]
	var c := V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": _token(seat["id"]), "inst": "00000000000000aa", "did": "00000000000000bb"})
	var me := await c.wait_type("me")
	var types := c.got.map(func(msg_: Dictionary) -> String: return msg_["t"])
	check(types.slice(0, 3) == ["welcome", "state", "me"], "welcome, then state, then me: %s" % str(types))
	var w: Dictionary = c.got[0]
	check(w["v"] == 2.0 and w["role"] == "player" and w["seat"]["id"] == seat["id"] and w["seat"]["character_id"] == seat["character_id"]
		and w["seat"]["name"] == seat["name"], "the welcome names the seat and its character")
	check(w["policy"]["move"] == "free" and w["policy"]["roll_vis"] == ["public", "dm"] and w["policy"]["manual_dice"] == true,
		"policy: free moves (D25), public and DM-only rolls (D24), real dice (D23)")
	check(str(w["boot"]).length() == 8 and w.has("seq") and w["features"] == Array(PlayerHub.FEATURES) and (w["features"] as Array).has("roll"),
		"boot, seq and features")
	var st: Dictionary = c.got[1]
	var snap: Dictionary = JSON.parse_string(JSON.stringify(PV.get_state_snapshot(false)))
	check_eq(st["snap"], snap, "state.snap is the classic page's snapshot", true)
	check(str(st["map_id"]).length() == 16 and str(st["map_id"]).is_valid_hex_number() and st["rev"] >= 1.0, "map_id: 16 hex digits (%s)" % st["map_id"])
	var creature := _creature(seat["id"])
	check(me["creature_id"] == creature.id and me["on_map"] == true and me["hidden"] == false and me["position"] == [float(creature.position.x), float(creature.position.y)],
		"me: the seat's creature, on the map, where it stands")
	var ch: Dictionary = me["character"]
	check(ch["name"] == creature.name and ch["hp"] == float(creature.hp) and ch["ac"] == float(creature.ac) and ch["sheet"]["skills"].size() == 18,
		"me.character: name, HP, AC and the full sheet (18 skills)")
	check(ch["sheet"].has("abilities") and ch["sheet"].has("slots") and ch["sheet"].has("hit_dice") and ch["sheet"].has("spells")
		and not ch["sheet"].has("notes") and not ch["sheet"].has("links") and not ch["sheet"].has("sprite"), "the sheet: derived numbers, no DM notes, links or file names")
	await _frames(3)
	var row: Dictionary = _rows()[0]
	check(row["paired"] == true and int(row["devices"]) == 1 and row["conns"][0]["device"] == "browser", "the Seats tab sees the device (paired, 1 device)")
	check(str(ch["sheet"].get("portrait", "")).begins_with("/portrait/%s?v=" % seat["character_id"]), "the sheet carries the accepted portrait's URL: %s" % ch["sheet"].get("portrait"))
	var tv := await _tv()
	check(tv.got[0]["t"] == "welcome" and tv.got[0]["role"] == "tv" and not tv.got[0].has("seat") and tv.got[1]["t"] == "state", "a TV: welcome (no seat) and the state, anyone on the LAN (D27)")
	var shared := TcpProbe.new(self)
	await shared.ws_connect(PV.get_port())
	await shared.ws_read_text()
	await _frames(3)
	var counts: Dictionary = PV.get_connection_counts()
	check(counts["seats"] == 1 and counts["phones"] == 1 and counts["tv"] == 1 and counts["shared"] == 1 and PV.get_player_count() == 2,
		"connections by kind: a player's phone, the TV, a shared page; 2 players (%s)" % str(counts))
	shared.close()
	await tv.pump(300)
	check(tv.of_type("me").is_empty(), "...and no me")
	var n: int = tv.act({"t": "move", "id": creature.id, "cell": [1, 1]})
	var ack: Dictionary = await tv.wait_ack(n)
	check(ack.get("ok") == false and ack.get("code") == "read_only", "the TV cannot act (read_only)")
	await _close_all([c, tv])
	await _frames(3)
	check(not str(PV.seats.get_seat(seat["id"])["last_seen"]).is_empty(), "last seen is kept when the phone leaves")


func _test_moves() -> void:
	section("moves")
	var enc: EncounterState = S.encounter
	var rows := _rows()
	var a := await _player(rows[0]["id"])
	var mine := _creature(rows[0]["id"])
	var other := _creature(rows[1]["id"])
	var start := mine.position
	var target := Vector2i(2, 12)
	var n_log := enc.log.size()
	var n: int = a.act({"t": "move", "id": mine.id, "cell": [target.x, target.y]})
	var ack: Dictionary = await a.wait_ack(n)
	check(ack.get("ok") == true and mine.position == target, "an own token moves (%s)" % mine.position)
	check(str(enc.log.get_entries()[-1]["text"]).ends_with("(player view)") and enc.log.size() == n_log + 1, "logged as a player move")
	var st: Dictionary = await a.wait_for(func(msg_: Dictionary) -> bool:
		if msg_.get("t") != "state":
			return false
		for c: Dictionary in msg_["snap"]["creatures"]:
			if c["id"] == mine.id:
				return c["position"] == [float(target.x), float(target.y)]
		return false)
	check(not st.is_empty(), "the new state follows at once")
	var other_pos := other.position
	var refused := {"not_yours": [{"id": other.id, "cell": [3, 3]}, {"id": _monster().id, "cell": [3, 3]}, {"id": "no-such-id", "cell": [3, 3]}],
		"outside": [{"id": mine.id, "cell": [40, 3]}, {"id": mine.id, "cell": [-1, 0]}],
		"bad_request": [{"id": mine.id, "cell": "3,3"}, {"id": mine.id, "cell": [3]}, {"id": mine.id}]}
	for code: String in refused:
		for m: Dictionary in refused[code]:
			var mm := m.duplicate()
			mm["t"] = "move"
			n = a.act(mm)
			ack = await a.wait_ack(n)
			check(ack.get("ok") == false and ack.get("code") == code and str(ack.get("msg", "")) != "", "%s -> %s" % [JSON.stringify(m), code])
	check(other.position == other_pos and mine.position == target, "nothing moved")
	enc.paint_walls([Vector2i(4, 12)], true)
	n = a.act({"t": "move", "id": mine.id, "cell": [4, 12]})
	check((await a.wait_ack(n)).get("code") == "blocked", "onto a wall -> blocked")
	enc.paint_walls([Vector2i(4, 12)], false)
	var owl := CreatureState.create("Owl", 1, 1)
	owl.summoned_by = mine.id
	owl.position = Vector2i(6, 12)
	enc.add_creature(owl)
	var me: Dictionary = await a.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "me" and (msg_["summons"] as Array).has(owl.id))
	check(not me.is_empty(), "me lists the summon")
	n = a.act({"t": "move", "id": owl.id, "cell": [7, 12]})
	check((await a.wait_ack(n)).get("ok") == true and owl.position == Vector2i(7, 12), "an own summon moves too")
	enc.set_visible(mine.id, false)
	me = await a.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "me" and msg_["hidden"] == true)
	check(not me.is_empty() and me["position"] == [float(target.x), float(target.y)], "hidden from the others: me says so and still has the position")
	n = a.act({"t": "move", "id": mine.id, "cell": [3, 12]})
	check((await a.wait_ack(n)).get("code") == "hidden", "a hidden own token stays put")
	enc.set_visible(mine.id, true)
	PV.set_move_own_turn(true)
	me = await a.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "me" and msg_["move"] == "own_turn")
	check(not me.is_empty(), "the own-turn switch reaches the phone")
	n = a.act({"t": "move", "id": mine.id, "cell": [3, 12]})
	check((await a.wait_ack(n)).get("ok") == true, "out of a fight the switch changes nothing")
	enc.start_combat()
	for c in enc.initiative.combatants:
		enc.set_initiative(c.id, 20 if c.id == other.id else 5)
	enc.set_initiative(mine.id, 1)
	check(enc.initiative.get_active() == other, "a fight with another PC first")
	n = a.act({"t": "move", "id": mine.id, "cell": [2, 12]})
	ack = await a.wait_ack(n)
	check(ack.get("code") == "not_your_turn" and mine.position == Vector2i(3, 12), "not my turn -> not_your_turn")
	while enc.initiative.get_active() != mine:
		enc.next_turn()
	me = await a.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "me" and msg_["my_turn"] == true)
	check(not me.is_empty(), "me.my_turn on my turn")
	n = a.act({"t": "move", "id": mine.id, "cell": [2, 12]})
	check((await a.wait_ack(n)).get("ok") == true, "...and the move goes through")
	n = a.act({"t": "move", "id": owl.id, "cell": [8, 12]})
	check((await a.wait_ack(n)).get("ok") == true, "...the summon moves on its owner's turn")
	enc.end_combat()
	PV.set_move_own_turn(false)
	PV.lock_seat(rows[0]["id"], true)
	me = await a.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "me" and msg_["locked"] == true)
	check(not me.is_empty(), "a paused seat: me.locked")
	n = a.act({"t": "move", "id": mine.id, "cell": [3, 12]})
	check((await a.wait_ack(n)).get("code") == "locked", "...moves refused (locked)")
	PV.lock_seat(rows[0]["id"], false)
	enc.remove_creature(owl.id)
	enc.move_creature(mine.id, start)
	await _close_all([a])


func _monster() -> CreatureState:
	for c: CreatureState in S.encounter.creatures:
		if not c.is_player and c.summoned_by == "":
			return c
	return null


func _test_rolls() -> void:
	section("rolls and visibility")
	var enc: EncounterState = S.encounter
	var rows := _rows()
	var a := await _player(rows[0]["id"])
	var b := await _player(rows[1]["id"])
	var tv := await _tv()
	var marks := [a.got.size(), b.got.size(), tv.got.size()]
	var n: int = a.act({"t": "roll", "expr": "2d6+1", "vis": "public"})
	var ack: Dictionary = await a.wait_ack(n, marks[0])
	var ev: Dictionary = await a.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "event" and msg_["kind"] == "roll", marks[0])
	var name := _creature(rows[0]["id"]).name
	check(ack.get("ok") == true and ev["by"]["seat"] == rows[0]["id"] and ev["by"]["name"] == name and ev["expr"] == "2d6+1"
		and ev["total"] >= 3.0 and ev["total"] <= 13.0 and ev["vis"] == "public", "a public roll: the server rolls it (%d)" % int(ev.get("total", 0)))
	var eb: Dictionary = await b.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "event" and msg_["kind"] == "roll", marks[1])
	var et: Dictionary = await tv.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "event" and msg_["kind"] == "roll", marks[2])
	check(eb.get("seq") == ev["seq"] and et.get("seq") == ev["seq"], "...every phone and the TV see it")
	var entry: Dictionary = enc.log.get_entries()[-1]
	check(entry["type"] == "dice" and str(entry["text"]) == "%s: 2d6+1 = %d" % [name, int(ev["total"])] and entry["data"]["source"] == "player:" + str(rows[0]["id"]),
		"the DM's log: %s" % entry["text"])
	notices.clear()
	marks = [a.got.size(), b.got.size(), tv.got.size()]
	n = a.act({"t": "roll", "check": {"kind": "skill", "key": "stealth"}, "vis": "dm"})
	ev = await a.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "event" and msg_["kind"] == "roll", marks[0])
	check(ev.get("vis") == "dm" and ev.get("label") == "Stealth", "a roll for the DM only reaches the roller")
	await b.pump(500)
	await tv.pump(10)
	check(b.of_type("event", marks[1]).is_empty() and tv.of_type("event", marks[2]).is_empty(), "...no other phone and not the TV")
	check(str(enc.log.get_entries()[-1]["text"]).ends_with("— DM only") and not notices.is_empty() and str(notices[-1][0]).contains("for you only"),
		"...and the DM: the log line and a toast (%s)" % str(notices.back()))
	check(str(PV.get_dm_messages()[-1]["text"]).contains("Stealth"), "...listed in the Requests tab")
	var rec: Dictionary = S.characters.record(str(rows[0]["character_id"]))
	var m := CharacterModel.new(rec)
	n = a.act({"t": "roll", "check": {"kind": "save", "key": "WIS"}, "manual": {"d20": 14}, "vis": "public"})
	ev = await a.wait_for(func(x: Dictionary) -> bool: return x.get("t") == "event" and x["kind"] == "roll" and x["manual"] == true, a.got.size())
	check(ev.get("total") == float(14 + m.save_bonus("WIS")) and ev.get("label") == "Wisdom save" and ev.get("detail") == "real d20: 14",
		"a real d20 for a save: the server adds the sheet's bonus (%s)" % str(ev.get("total")))
	var n_log := enc.log.size()
	n = a.act({"t": "roll", "expr": "1d6", "manual": {"total": 999}, "vis": "public"})
	check((await a.wait_ack(n)).get("code") == "bad_total" and enc.log.size() == n_log, "real dice: a total those dice cannot roll is refused (1d6 = 999)")
	n = a.act({"t": "roll", "expr": "1d20", "vis": "self"})
	check((await a.wait_ack(n)).get("code") == "bad_vis", "no self rolls (D24)")
	n = a.act({"t": "roll", "check": {"kind": "death"}})
	check((await a.wait_ack(n)).get("code") == "not_dying", "a death save only while dying")
	n = a.act({"t": "roll", "check": {"kind": "hit_die", "key": "d8"}})
	check((await a.wait_ack(n)).get("code") == "not_available", "Hit Point Dice are rolled in the DM's rest")
	var c := await _player(rows[4]["id"])
	var got := 0
	var limited := 0
	var mark: int = c.got.size()
	for i in 9:
		c.act({"t": "roll", "expr": "1d4"})
	await c.pump(800)
	for x in c.of_type("ack", mark):
		if x["ok"]:
			got += 1
		elif x.get("code") == "rate_limited":
			limited += 1
	check(got >= 6 and got <= 7 and limited >= 2, "rolls are limited to a burst of 6, then 2 per second (%d rolled, %d refused)" % [got, limited])
	await _close_all([a, b, tv, c])


func _test_replay_and_dedupe() -> void:
	section("reconnect: replay and no double actions")
	var rows := _rows()
	var a := await _player(rows[0]["id"], "000000000000a0a0")
	var w: Dictionary = a.got[0]
	var inst := "00000000000000c1"
	a.close()
	await _frames(4)
	var b := await _player(rows[1]["id"])
	await create_timer(0.6).timeout   # past the roll bucket refill
	for i in 2:
		var mk: int = b.got.size()
		var roll_n: int = b.act({"t": "roll", "expr": "1d6", "label": "after %d" % i})
		await b.wait_ack(roll_n, mk)
	var last_seen := int(w["seq"])
	a = V2.new(self)
	await a.open(PV.get_port())
	a.hello({"mode": "player", "k": _token(rows[0]["id"]), "inst": inst, "did": "000000000000a0a0", "last_seq": last_seen, "boot": w["boot"]})
	await a.wait_type("me")
	await a.pump(300)
	var replayed: Array = a.of_type("event").filter(func(e: Dictionary) -> bool: return e["kind"] == "roll")
	check(replayed.size() == 2 and str(replayed[0].get("label")) == "after 0", "after a reconnect the phone gets just the rolls it missed (%d)" % replayed.size())
	var fresh := V2.new(self)
	await fresh.open(PV.get_port())
	fresh.hello({"mode": "tv", "last_seq": last_seen, "boot": "deadbeef"})
	await fresh.wait_type("state")
	await fresh.pump(300)
	check(fresh.of_type("event").size() > 2, "an unknown boot (the server restarted) replays the whole ring")
	var mine := _creature(rows[0]["id"])
	var enc: EncounterState = S.encounter
	var start := mine.position
	var n: int = a.act({"t": "move", "id": mine.id, "cell": [1, 13]}, 40)
	var first: Dictionary = await a.wait_ack(n)
	enc.move_creature(mine.id, start)
	var mark: int = a.got.size()
	a.close()
	await _frames(4)
	a = V2.new(self)
	await a.open(PV.get_port())
	a.hello({"mode": "player", "k": _token(rows[0]["id"]), "inst": inst, "did": "000000000000a0a0"})
	await a.wait_type("me")
	a.act({"t": "move", "id": mine.id, "cell": [1, 13]}, 40)
	var again: Dictionary = await a.wait_ack(40, mark)
	check(first.get("ok") == true and again == first and mine.position == start, "the same (inst, n) after a reconnect: the first answer again, not a 2nd move")
	a.act({"t": "move", "id": mine.id, "cell": [1, 13]}, 39)
	check((await a.wait_ack(39)).get("code") == "duplicate", "an older n -> duplicate")
	n = a.act({"t": "move", "id": mine.id, "cell": [1, 13]}, 41)
	check((await a.wait_ack(n)).get("ok") == true and mine.position == Vector2i(1, 13), "a new n is a new action")
	n = a.act({"t": "sing", "song": "la"}, 42)
	check((await a.wait_ack(n)).get("code") == "unknown", "an unknown action is answered, not applied")
	enc.move_creature(mine.id, start)
	await _close_all([a, b, fresh])


func _test_dm_changes() -> void:
	section("the DM's changes reach the phone")
	var rows := _rows()
	var a := await _player(rows[0]["id"])
	var b := await _player(rows[1]["id"])
	var enc: EncounterState = S.encounter
	var mine := _creature(rows[0]["id"])
	var mark_b: int = b.got.size()
	var mark: int = a.got.size()
	enc.damage(mine.id, 3)
	var me: Dictionary = await a.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "me" and msg_["character"]["hp"] == float(mine.hp), mark)
	var note: Dictionary = await a.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "event" and msg_["kind"] == "notice", mark)
	check(not me.is_empty() and me["rev"] > a.got[2]["rev"], "a new me with the HP (rev %s)" % str(me.get("rev")))
	check(str(note.get("text", "")) == "You lose 3 HP (%d/%d)." % [mine.hp, mine.hp_max], "a notice: %s" % note.get("text"))
	enc.set_condition(mine.id, "Prone", true)
	note = await a.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "event" and str(msg_.get("text", "")) == "You are now Prone.", mark)
	check(not note.is_empty(), "conditions too")
	enc.heal(mine.id, 3)
	enc.set_condition(mine.id, "Prone", false)
	await a.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "event" and str(msg_.get("text", "")) == "You are no longer Prone.", mark)
	await b.pump(300)
	var b_me: Array = b.of_type("me", mark_b)
	check(b_me.all(func(msg_: Dictionary) -> bool: return msg_["creature_id"] != mine.id) and b.of_type("event", mark_b).filter(func(e: Dictionary) -> bool: return e["kind"] == "notice").is_empty(),
		"another player hears nothing private of it (only the public state)")
	var tick: Dictionary = await a.wait_type("tick", mark, 6000)
	check(not tick.is_empty() and tick.has("rev") and tick.has("me_rev") and tick.has("seq"), "a tick every 5 s: %s" % str(tick))
	await _close_all([a, b])


func _test_devices() -> void:
	section("devices (D26)")
	var rows := _rows()
	var sid := str(rows[2]["id"])
	notices.clear()
	var one := await _player(sid, "00000000000000d1")
	var mark: int = one.got.size()
	var two := await _player(sid, "00000000000000d2")
	check(notices.size() == 1 and str(notices[0][0]).contains("2nd device joined"), "a 2nd device: the DM is told (%s)" % str(notices))
	var heard: Dictionary = await one.wait_for(func(msg_: Dictionary) -> bool: return msg_.get("t") == "event" and msg_["kind"] == "notice", mark)
	check(str(heard.get("text", "")).begins_with("Another device joined"), "...and so is the first device")
	await two.pump(300)
	var order: Array = two.got.map(func(msg_: Dictionary) -> String: return str(msg_["t"]))
	check(order.slice(0, 3) == ["welcome", "state", "me"], "the 2nd device hears welcome, state and me first (%s)" % str(order))
	check(two.of_type("event").filter(func(e: Dictionary) -> bool: return e["kind"] == "notice").is_empty() and int(two.got[0]["seq"]) >= int(heard.get("seq", 0)),
		"...and is not told that it joined itself")
	await _frames(3)
	check(int(_rows()[2]["devices"]) == 2, "the Seats tab counts 2 devices")
	notices.clear()
	var again := await _player(sid, "00000000000000d2")
	check(await two.wait_closed() == 4009 and int(_rows()[2]["devices"]) == 2, "the same device again replaces its old socket (4009), still 2 devices")
	check(notices.is_empty(), "...and is no new device for the DM")
	await again.pump(300)
	check(again.of_type("event").filter(func(e: Dictionary) -> bool: return str(e.get("text", "")).begins_with("Another device")).is_empty(),
		"...nor is it told about itself when the events are replayed")
	var three := await _player(sid, "00000000000000d3")
	check(await one.wait_closed() == 4009, "a 3rd device closes the oldest (4009)")
	check(str(notices.back()[0]).contains("replaced its oldest"), "...the DM is told (%s)" % str(notices.back()))
	await _frames(3)
	check(int(_rows()[2]["devices"]) == 2, "...2 devices stay")
	PV.set_seat_devices(sid, 1)
	notices.clear()
	var four := await _player(sid, "00000000000000d4")
	var c1: int = await again.wait_closed()
	var c2: int = await three.wait_closed()
	check(c1 == 4009 and c2 == 4009 and int(_rows()[2]["devices"]) == 1, "one device only: the new one replaces the others")
	check(str(notices.back()[0]).contains("moved to another device"), "...the DM is told it moved")
	PV.set_seat_devices(sid, 2)
	await _close_all([four])


func _test_kick_and_repair() -> void:
	section("kick, re-pair, remove")
	var rows := _rows()
	var sid := str(rows[3]["id"])
	var a := await _player(sid)
	check(PV.kick_seat(sid) == 1, "kick closes the seat's socket")
	var bye: Dictionary = await a.wait_type("bye")
	check(bye.get("code") == 4001.0 and await a.wait_closed() == 4001, "bye 4001, close 4001")
	var back := await _player(sid)
	check(back.got[0].get("t") == "welcome", "the link still works afterwards (Reconnect)")
	var old := _token(sid)
	var new_token: String = PV.repair_seat(sid)
	check(new_token != old and await back.wait_closed() == 4003, "re-pair: a new token, the phone is closed with 4003")
	var c := V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": old})
	check(await c.wait_closed() == 4003, "the old link is refused")
	check(PV.seats.get_seat(sid)["paired"] == false, "the seat waits for a phone again")
	var fresh := await _player(sid)
	check(fresh.got[0].get("t") == "welcome" and PV.seats.get_seat(sid)["paired"] == true, "the new link works")
	check(PV.join_link(sid).ends_with("/play#k=" + new_token) and PV.join_link(sid).begins_with("http://"), "join_link: http://<address>/play#k=<token>")
	check(PV.remove_seat(sid) and await fresh.wait_closed() == 4003, "removing the seat closes its phone (4003)")
	PV.sync_seats()
	check(_rows().size() == 5 and not PV.seats.seat_for_character(str(rows[3]["character_id"])).is_empty(), "the character on the map gets a new seat")


func _test_limits() -> void:
	section("frame size and message rate")
	var t0 := Time.get_ticks_msec()
	while PV.get_client_count() > 0 and Time.get_ticks_msec() - t0 < 3000:
		await process_frame
	var rows := _rows()
	var a := await _player(rows[0]["id"])
	a.send_raw_text(JSON.stringify({"t": "roll", "n": 900, "expr": "1d4", "pad": "x".repeat(16 * 1024)}))
	check(await a.wait_closed() == 1009, "a frame over 16 KB -> 1009")
	var b := await _player(rows[0]["id"])
	var mark: int = b.got.size()
	for i in 80:
		b.send({"t": "noop", "n": 1000 + i})
	var code: int = await b.wait_closed(4000)
	var limited: Array = b.of_type("ack", mark).filter(func(x: Dictionary) -> bool: return x.get("code") == "rate_limited")
	check(code == 1008 and limited.size() >= 10, "a flood: refused past 10/s (burst 30), then closed with 1008 (%d refused)" % limited.size())
	PV.hub.max_sockets_per_ip = 3
	var held: Array = []
	for i in 3:
		var p := TcpProbe.new(self)
		held.append(p)
		await p.ws_connect(PV.get_port(), "/ws" if i == 0 else "/v2/ws")
	var p4 := TcpProbe.new(self)
	var hs: Dictionary = await p4.ws_connect(PV.get_port(), "/v2/ws")
	check(hs.get("status") == 429, "more sockets than allowed from one address -> 429 (classic and v2 count together)")
	for p: RefCounted in held:
		p.close()
	p4.close()
	PV.hub.max_sockets_per_ip = PlayerHub.MAX_SOCKETS_PER_IP
	await _frames(6)


func _test_failed_hellos() -> void:
	section("failed hellos")
	PV.stop()
	PV.start(PORT)   # a fresh minute: earlier refused links counted too
	notices.clear()
	var codes: Array = []
	for i in PlayerHub.FAILED_HELLOS:
		var c := V2.new(self)
		await c.open(PV.get_port())
		c.hello({"mode": "player", "k": SeatRegistry.new_token()})
		codes.append(await c.wait_closed())
	check(codes.slice(0, 9).all(func(x: int) -> bool: return x == 4003) and codes[9] == 4029, "the 10th failed hello in a minute -> 4029 (%s)" % str(codes))
	check(PV.hub.is_blocked("127.0.0.1") and str(notices.back()[0]).contains("failed connection attempts"), "the address is blocked and the DM told")
	for path in ["/v2/ws", "/ws"]:
		var p := TcpProbe.new(self)
		var hs: Dictionary = await p.ws_connect(PV.get_port(), path)
		check(hs.get("status") == 429 and str(hs["headers"].get("retry-after", "")) == "60", "%s from that address -> 429, Retry-After 60" % path)
		p.close()
	check((await _fetch("/play")).get("status") == 200, "pages still load (only sockets are refused)")
	PV.stop()
	PV.start(PORT)
	check(not PV.hub.is_blocked("127.0.0.1"), "a restart lifts the block")


## Decision D29: the shared page's drags stop once every player character on the map has a phone (setting "auto").
func _test_classic_read_only() -> void:
	section("the shared page turns read only (D29)")
	var enc: EncounterState = S.encounter
	var rows := _rows()
	for r in rows:
		PV.repair_seat(str(r["id"]))   # nobody paired
	check(PV.get_classic_moves() == "auto" and PV.classic_moves_allowed(), "auto: the shared page may move PCs while phones are missing")
	var pc := _creature(rows[0]["id"])
	var start := pc.position
	var p := TcpProbe.new(self)
	await p.ws_connect(PV.get_port())
	await p.ws_read_text()
	p.ws_send_text(JSON.stringify({"type": "token_move", "id": pc.id, "gx": 1, "gy": 13}))
	var t0 := Time.get_ticks_msec()
	while pc.position == start and Time.get_ticks_msec() - t0 < 3000:
		await process_frame
	check(pc.position == Vector2i(1, 13), "a classic drag is applied")
	var phones: Array = []
	for i in rows.size():
		phones.append(await _player(str(rows[i]["id"])))
		await _frames(2)
		if i < rows.size() - 1:
			check(PV.classic_moves_allowed(), "%d of 5 phones: still allowed" % (i + 1))
	check(PV.every_pc_linked() and not PV.classic_moves_allowed(), "every character has a phone: the shared page is read only")
	p.ws_send_text(JSON.stringify({"type": "token_move", "id": pc.id, "gx": 2, "gy": 13}))
	await p.ws_read_text(2500)
	await _frames(5)
	check(pc.position == Vector2i(1, 13), "a classic drag is refused (the next snapshot puts the token back)")
	var n: int = phones[0].act({"t": "move", "id": pc.id, "cell": [2, 13]})
	check((await phones[0].wait_ack(n)).get("ok") == true and pc.position == Vector2i(2, 13), "...while its own phone moves it")
	PV.set_classic_moves("on")
	check(PV.classic_moves_allowed(), "setting 'on': always allowed")
	PV.set_classic_moves("off")
	await _close_all(phones)
	check(not PV.classic_moves_allowed(), "setting 'off': never")
	PV.set_classic_moves("auto")
	PV.repair_seat(str(rows[0]["id"]))
	check(PV.classic_moves_allowed(), "auto again, and one link re-paired: allowed again")
	p.close()
	enc.move_creature(pc.id, start)


## The phones' rules hold on the shared page (/) too: a paused seat and the own-turn switch (D25).
func _test_classic_rules() -> void:
	section("the shared page keeps the phones' rules")
	var enc: EncounterState = S.encounter
	var rows := _rows()
	PV.set_classic_moves("on")
	var pc := _creature(rows[0]["id"])
	var other := _creature(rows[1]["id"])
	var start := pc.position
	var other_start := other.position
	var p := TcpProbe.new(self)
	await p.ws_connect(PV.get_port())
	await p.ws_read_text()
	PV.lock_seat(str(rows[0]["id"]), true)
	check(not await _classic_drag(p, pc, Vector2i(1, 13)), "a paused character's token stays put on the shared page too")
	PV.lock_seat(str(rows[0]["id"]), false)
	check(await _classic_drag(p, pc, Vector2i(1, 13)), "...and moves again once the DM unpauses it")
	PV.set_move_own_turn(true)
	enc.start_combat()
	for c in enc.initiative.combatants:
		enc.set_initiative(c.id, 20 if c.id == other.id else 5)
	check(enc.initiative.get_active() == other, "a fight with another PC first")
	check(not await _classic_drag(p, pc, Vector2i(2, 13)), "own-turn switch on: the shared page cannot move a PC out of its turn")
	check(await _classic_drag(p, other, Vector2i(5, 13)), "...the one whose turn it is moves")
	enc.end_combat()
	check(await _classic_drag(p, pc, Vector2i(2, 13)), "out of a fight the switch changes nothing")
	PV.set_move_own_turn(false)
	PV.set_classic_moves("auto")
	p.close()
	enc.move_creature(pc.id, start)
	enc.move_creature(other.id, other_start)


## A drag on the shared page; true when the creature arrived.
func _classic_drag(p: RefCounted, c: CreatureState, cell: Vector2i) -> bool:
	p.ws_send_text(JSON.stringify({"type": "token_move", "id": c.id, "gx": cell.x, "gy": cell.y}))
	var t0 := Time.get_ticks_msec()
	while c.position != cell and Time.get_ticks_msec() - t0 < 1500:
		await process_frame
	return c.position == cell


## Nested arrays where text belongs are refused or ignored without a single engine error (no flood in the DM's log).
func _test_nested_json() -> void:
	section("deeply nested JSON")
	var deep := "[".repeat(900) + "]".repeat(900)
	var errors := ErrorLog.new()
	OS.add_logger(errors)
	var tv := V2.new(self)
	await tv.open(PV.get_port())
	tv.send_raw_text("{\"t\":\"hello\",\"v\":2,\"mode\":\"tv\",\"dev\":%s,\"inst\":%s,\"did\":%s,\"boot\":%s,\"last_seq\":%s,\"k\":%s}" % [
		deep, deep, deep, deep, deep, deep])
	check(not (await tv.wait_type("state", 0, 3000)).is_empty(), "a TV hello with nested arrays in its text fields is answered")
	var a := await _player(_rows()[0]["id"])
	var mark: int = a.got.size()
	a.send_raw_text("{\"t\":\"roll\",\"n\":1,\"expr\":%s,\"label\":%s,\"vis\":%s,\"adv\":%s}" % [deep, deep, deep, deep])
	a.send_raw_text("{\"t\":\"roll\",\"n\":2,\"check\":{\"kind\":%s,\"key\":%s}}" % [deep, deep])
	a.send_raw_text("{\"t\":\"move\",\"n\":3,\"id\":%s,\"cell\":[%s,%s]}" % [deep, deep, deep])
	a.send_raw_text("{\"t\":%s,\"n\":4}" % deep)
	var acks: Array = []
	for n in [1, 2, 3, 4]:
		acks.append((await a.wait_ack(n, mark, 3000)).get("ok"))
	check(acks == [false, false, false, false], "...a phone's actions made of them are answered and refused (%s)" % str(acks))
	var p := TcpProbe.new(self)
	await p.ws_connect(PV.get_port())
	await p.ws_read_text()
	p.ws_send_text("{\"type\":%s,\"id\":%s}" % [deep, deep])
	p.ws_send_text("{\"type\":\"token_move\",\"id\":%s,\"gx\":1,\"gy\":1}" % deep)
	await _frames(10)
	OS.remove_logger(errors)
	check(errors.lines.is_empty(), "no engine error was logged (%s)" % str(errors.lines.slice(0, 2)))
	p.close()
	await _close_all([tv, a])


## Failures the DM must know about: a seat file that cannot be read (every link is new), a device outside the network.
func _test_reports() -> void:
	section("reports to the DM")
	notices.clear()
	PV.stop()
	write_text(ProjectSettings.globalize_path(PV.seats.path), "{ not json")
	PV.start(PORT)
	check(PV.get_seat_error().contains("could not be read") and notices.any(func(x: Array) -> bool: return str(x[0]).contains("could not be read")),
		"a corrupt seat file: the DM is told every phone needs a new link (%s)" % PV.get_seat_error())
	check(_rows().size() == 5, "...and the characters on the map get new seats")
	notices.clear()
	check(PV.allow_peer("192.168.1.40") and PV.allow_peer("::1"), "devices on this network may connect")
	check(not PV.allow_peer("8.8.8.8") and not PV.allow_peer("8.8.8.8") and PV.get_refused_peers() == PackedStringArray(["8.8.8.8"]),
		"a device outside the network is turned away and listed once")
	check(notices.size() == 1 and str(notices[0][0]).contains("8.8.8.8"), "...and the DM is told (%s)" % str(notices))
