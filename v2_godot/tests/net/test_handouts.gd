extends "res://tests/lib/assertions.gd"

## Handouts on the per-player protocol (decision D39) and player-version maps (D35) against the PlayerView server: a
## handout for everyone in every phone's and the TV's state, one for a single seat only in that seat's "me", its picture
## at an unguessable /handout/<key> only while it shows, late joiners, the classic page's bytes untouched; the player
## version served at /map while the DM's table keeps the map, its proportions checked.
## Run: godot --headless --path . -s res://tests/net/test_handouts.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18970

var S: Node
var PV: Node
var base := ""
var map_path := ""
var _a: RefCounted
var _b: RefCounted
var _tv: RefCounted
var _classic: RefCounted
var _classic_seen := PackedStringArray()
var _rows: Array[Dictionary] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	base = Fixture.build(self, "handouts", false)
	var lib := base.path_join("map_library")
	map_path = lib.path_join(MAP)
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	CharacterStore.adopt_party(lib)
	S.start_encounter(map_path, Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	check(PV.start(PORT) == OK, "the player view runs")
	await _join_all()
	await _test_public()
	await _test_private()
	await _test_late_and_stop()
	await _test_player_map()
	for c: RefCounted in [_a, _b, _tv, _classic]:
		if c != null:
			c.close()
	PV.handouts.stop_all()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _join_all() -> void:
	for r: Dictionary in PV.get_seat_rows():
		if not r.get("missing", false):
			_rows.append(r)
	_a = await _join(str(_rows[0]["id"]))
	_b = await _join(str(_rows[1]["id"]))
	_tv = V2.new(self)
	await _tv.open(PV.get_port())
	_tv.hello({"mode": "tv"})
	await _tv.wait_type("state")
	_classic = TcpProbe.new(self)
	await _classic.ws_connect(PV.get_port())
	check(not _a.got.is_empty() and not _b.got.is_empty() and not _tv.got.is_empty(), "two phones and the TV joined")


func _join(seat_id: String) -> RefCounted:
	var c := V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": PV.seats.get_seat(seat_id)["token"], "inst": Crypto.new().generate_random_bytes(8).hex_encode(),
		"did": Crypto.new().generate_random_bytes(8).hex_encode(), "dev": "phone"})
	await c.wait_type("me")
	return c


func _pump_all(ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		for c: RefCounted in [_a, _b, _tv]:
			await c.pump(0)
		_classic_seen.append_array(await _classic.ws_collect_texts(1))
		await process_frame


func _fetch(path: String) -> Dictionary:
	var p := TcpProbe.new(self)
	await p.connect_to(PV.get_port())
	var r: Dictionary = await p.request("GET", path, {"Host": "127.0.0.1:%d" % PV.get_port()})
	p.close()
	return r


## The newest message of [param kind] that client [param c] got from index [param from] on.
func _last(c: RefCounted, kind: String, from: int = 0) -> Dictionary:
	var list: Array = c.of_type(kind, from)
	return list.back() if not list.is_empty() else {}


func _test_public() -> void:
	section("a handout for everyone: every phone and the TV, never the classic page")
	var fa: int = _a.got.size()
	var ftv: int = _tv.got.size()
	var s: Dictionary = PV.handouts.show({"id": "h_letter", "title": "HANDOUT_LETTER", "text": "Meet me in Pebbleford.\n— G."},
		"", PackedStringArray(), "camp")
	await _pump_all(400)
	check(str(s.get("hid", "")) != "" and s["seats"].is_empty(), "a showing for everyone")
	var st: Dictionary = _last(_a, "state", fa)
	var ho: Array = st.get("handouts", [])
	check(ho.size() == 1 and ho[0]["title"] == "HANDOUT_LETTER" and ho[0]["text"] == "Meet me in Pebbleford.\n— G."
		and not ho[0].has("image"), "phone A's state lists it (a text: no picture)")
	var tv_state: Dictionary = _last(_tv, "state", ftv)
	check((tv_state.get("handouts", []) as Array).size() == 1, "the TV's state too")
	var ev: Dictionary = await _a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == "handout", fa)
	var tv_ev: Dictionary = await _tv.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == "handout", ftv)
	check(ev.get("hid") == s["hid"] and tv_ev.get("hid") == s["hid"], "a handout event tells them to open it")
	check(not "\n".join(_classic_seen).contains("HANDOUT_LETTER"), "the classic page's frames stay V1's (no handouts)")


func _test_private() -> void:
	section("a picture for one player: only that seat's \"me\", an unguessable address")
	var pic := sandbox_abs("handouts/pic.png")
	var img := Image.create(320, 200, false, Image.FORMAT_RGB8)
	img.fill(Color(0.4, 0.3, 0.2))
	img.save_png(pic)
	var fa: int = _a.got.size()
	var fb: int = _b.got.size()
	var seat_a := str(_rows[0]["id"])
	var s: Dictionary = PV.handouts.show({"id": "h_pic", "title": "HANDOUT_PRIVATE", "text": ""}, pic, PackedStringArray([seat_a]), "camp")
	await _pump_all(500)
	var me: Dictionary = _last(_a, "me", fa)
	var mine: Array = me.get("handouts", [])
	check(mine.size() == 1 and mine[0]["title"] == "HANDOUT_PRIVATE" and str(mine[0]["image"]).begins_with("/handout/"),
		"phone A's \"me\" lists it with its picture's address")
	var url := str(mine[0]["image"]) if not mine.is_empty() else ""
	var key := url.substr(PlayerHandouts.PREFIX.length())
	check(key.length() == 22 and str(s["key"]) == key, "the address carries 128 random bits (%d characters)" % key.length())
	for pair: Array in [["phone B", _b.texts], ["the TV", _tv.texts], ["the classic page", _classic_seen]]:
		var all := "\n".join(pair[1] as PackedStringArray)
		check(not all.contains("HANDOUT_PRIVATE") and (key == "" or not all.contains(key)), "%s never sees it or its address" % pair[0])
	var r := await _fetch(url)
	check(r.get("status") == 200 and r.get("body") == FileAccess.get_file_as_bytes(pic)
		and str((r.get("headers", {}) as Dictionary).get("content-type", "")).begins_with("image/png"), "/handout/<key> serves the picture")
	check((await _fetch(PlayerHandouts.PREFIX + "AAAAAAAAAAAAAAAAAAAAAA")).get("status") == 404, "a guessed address: 404")
	PV.handouts.show({"id": "h_pic", "title": "HANDOUT_PRIVATE", "text": ""}, pic, PackedStringArray([str(_rows[1]["id"])]), "camp")
	await _pump_all(500)
	var b_me: Dictionary = _last(_b, "me", fb)
	check((b_me.get("handouts", []) as Array).size() == 1 and ((b_me["handouts"] as Array)[0]["image"]) == url
		and (_last(_a, "me", fa).get("handouts", []) as Array).size() == 1, "shown to B as well: one showing, both seats")
	check(not "\n".join(_tv.texts).contains("HANDOUT_PRIVATE"), "the TV still never sees it")


func _test_late_and_stop() -> void:
	section("late joiners; stopping")
	var late := V2.new(self)
	await late.open(PV.get_port())
	late.hello({"mode": "tv"})
	var st: Dictionary = await late.wait_type("state")
	check((st.get("handouts", []) as Array).size() == 1 and st["handouts"][0]["title"] == "HANDOUT_LETTER",
		"a TV opened now gets the handout for everyone in its first state")
	var again := await _join(str(_rows[0]["id"]))
	var me: Dictionary = _last(again, "me")
	check((me.get("handouts", []) as Array).size() == 1, "a phone opened again gets its own handout in its first \"me\"")
	again.close()
	late.close()
	var url := "/handout/" + str(PV.handouts.showing_of("h_pic", "camp").get("key", ""))
	var fa: int = _a.got.size()
	check(PV.handouts.stop_handout("h_pic", "camp"), "the DM stops the picture")
	await _pump_all(400)
	check(not _last(_a, "me", fa).has("handouts"), "phone A's \"me\" drops it")
	check((await _fetch(url)).get("status") == 404, "its address stops working at once")
	var ftv: int = _tv.got.size()
	PV.handouts.stop_all()
	await _pump_all(400)
	var tv_state: Dictionary = _last(_tv, "state", ftv)
	check(not tv_state.is_empty() and not tv_state.has("handouts"), "nothing showing: the state carries no handouts")


func _test_player_map() -> void:
	section("player versions at /map (D35)")
	var original := FileAccess.get_file_as_bytes(map_path)
	var r := await _fetch("/map")
	check(r.get("status") == 200 and r.get("body") == original, "/map: the map")
	var player := map_path.get_basename() + ".player.jpg"
	var img := Image.load_from_file(map_path)
	img.fill_rect(Rect2i(0, 0, 200, 120), Color.BLACK) # the labels painted out
	img.save_jpg(player, 0.9)
	var fa: int = _a.got.size()
	var before_id := str(_last(_a, "state").get("map_id", ""))
	await _pump_all(2600)
	r = await _fetch("/map")
	check(r.get("status") == 200 and r.get("body") == FileAccess.get_file_as_bytes(player), "a player version appears: /map serves it")
	check(S.map_path == map_path, "the DM's table keeps the map")
	var st: Dictionary = _last(_a, "state", fa)
	check(not st.is_empty() and str(st.get("map_id")) != before_id and int(st["snap"]["map_width_px"]) == img.get_width(),
		"the phones get a new map id and its size")
	var wide := Image.create(800, 200, false, Image.FORMAT_RGB8)
	wide.save_jpg(player, 0.9)
	await _pump_all(2600)
	r = await _fetch("/map")
	check(r.get("body") == original, "a player version of other proportions is not served")
	DirAccess.remove_absolute(player)
	await _pump_all(2600)
	check((await _fetch("/map")).get("body") == original, "removed: the map again")
