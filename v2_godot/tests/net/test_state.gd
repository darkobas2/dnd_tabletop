extends "res://tests/lib/assertions.gd"

## The V1 player-view "state" snapshot (PlayerViewState) built from the synthetic V1 config:
## key sets and order, filtering of hidden creatures/effects, monster HP stripped, [x, y] arrays,
## null for un-rolled initiative and "none" animations, initiative/turn fields, the empty shell,
## plus the token_move validation rules and PlayerViewMedia's header parsing.
## Run: godot --headless --path . -s res://tests/net/test_state.gd

const FIXTURE := "res://tests/data/v1_synthetic_config.json"
const MAP_FIXTURE := "res://tests/data/fixtures/map_library/Forest/Witchs Herbgarden - 32x22.jpg"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	_test_snapshot()
	_test_initiative_and_turn()
	_test_validate_move()
	_test_media()
	reset_sandbox()
	finish()


func _load() -> EncounterState:
	var enc := EncounterState.new()
	enc.load_from_config(JsonCodec.parse(FileAccess.get_file_as_string(FIXTURE))["data"])
	enc.dims = Vector2i(22, 16)
	enc.set_geometry(GridGeometry.new(22, Vector2(1100, 800)))
	return enc


func _by_name(enc: EncounterState, n: String) -> CreatureState:
	for c in enc.creatures:
		if c.name == n:
			return c
	return null


func _round_trip(d: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(d))


func _test_snapshot() -> void:
	section("state snapshot")
	var enc := _load()
	var map := {"exists": true, "is_video": false, "width": 1100, "height": 800}
	var st := PlayerViewState.snapshot(enc, map, true)
	check_eq(st.keys(), ["type", "map_width_sq", "map_height_sq", "map_width_px", "map_height_px", "grid_cell_px", "grid_origin_px",
		"is_video_map", "is_animated_map", "creatures", "effects", "initiative_order", "combat_started", "round_number", "active_creature_id", "map_changed", "hidden_cells"],
		"top-level keys in V1 send order (+ grid_cell_px, grid_origin_px, is_animated_map, hidden_cells)")
	check(st["grid_cell_px"] == 50.0 and st["grid_origin_px"] == [0.0, 0.0], "V1 grid: grid_cell_px = width / cols from pixel 0")
	enc.set_geometry(GridGeometry.calibrated(34.686, Vector2(15.1, 0.2), 22, 16, Vector2(1100, 800)))
	var cal_st := _round_trip(PlayerViewState.snapshot(enc, map, false))
	check(cal_st["grid_cell_px"] == 34.686 and cal_st["grid_origin_px"] == [15.1, 0.2] and cal_st["map_width_sq"] == 22 and cal_st["map_height_sq"] == 16,
		"calibrated grid: cell size and origin in map pixels next to the V1 keys")
	var half := PlayerViewState.snapshot(enc, {"exists": true, "is_video": false, "width": 550, "height": 400}, false)
	check(is_equal_approx(float(half["grid_cell_px"]), 17.343) and is_equal_approx(float(half["grid_origin_px"][0]), 7.55),
		"a served image of another size scales the grid to its pixels")
	var video := PlayerViewState.snapshot(enc, {"exists": true, "is_video": true, "width": 0, "height": 0}, false)
	check(video["grid_cell_px"] == 34.686 and video["map_width_px"] == 0, "a video map sends the grid in native pixels (the browser measures the video)")
	check(PlayerViewState.empty(false)["grid_cell_px"] == 0 and PlayerViewState.empty(false)["grid_origin_px"] == [0, 0], "the empty shell carries zero grid keys")
	enc.set_geometry(GridGeometry.new(22, Vector2(1100, 800)))
	check(st["is_animated_map"] == false and PlayerViewState.snapshot(enc, {"exists": true, "kind": MediaFiles.KIND_GIF, "is_video": false, "width": 640, "height": 480}, false)["is_animated_map"] == true
		and PlayerViewState.empty(false)["is_animated_map"] == false, "is_animated_map: true for a GIF map only")
	check(st["type"] == "state" and st["map_width_sq"] == 22 and st["map_height_sq"] == 16 and st["map_width_px"] == 1100
		and st["map_height_px"] == 800 and st["is_video_map"] == false and st["map_changed"] == true, "geometry, map size and map_changed")
	var names := []
	for c: Dictionary in st["creatures"]:
		names.append(c["name"])
	check(not names.has("Goblin 1") and names.size() == 5, "hidden creatures are left out (%s)" % str(names))
	var pc: Dictionary = st["creatures"][0]
	check_eq(pc.keys(), Array(PlayerViewState.PLAYER_KEYS), "player character: the 14 V1 keys in order plus footprint")
	var zoe := _by_name(enc, "Zoë the Wise 🧙")
	check(pc["id"] == zoe.id and pc["hp"] == zoe.hp and pc["hp_max"] == zoe.hp_max and pc["hp_temp"] == zoe.hp_temp
		and pc["ac"] == zoe.ac and pc["is_player"] == true, "PC hp/hp_max/hp_temp/ac are sent")
	check_eq(pc["position"], [zoe.position.x, zoe.position.y], "position as [col, row] ints")
	var large := zoe.duplicate_state()
	large.size_category = "Large"
	check(pc["footprint"] == zoe.get_footprint() and PlayerViewState.creature_entry(large)["footprint"] == 2,
		"footprint in cells (a Large creature: 2), so the browser centers tokens on their whole base")
	check(pc["token_url"] == "/token/" + zoe.id and pc["summoned_by"] == "" and pc["summon_color"] == "", "token_url from the id (V1 form without art versions), empty summon fields")
	var versioned := PlayerViewState.snapshot(enc, map, false, {zoe.token_path: "17-4242"})
	check(versioned["creatures"][0]["token_url"] == "/token/%s?v=17-4242" % zoe.id, "with an art version the URL carries ?v=<version> (the client reloads art when its URL changes)")
	check(PlayerViewState.creature_entry(zoe, "")["token_url"] == "/token/" + zoe.id, "an empty version keeps the plain URL")
	var monster: Dictionary = {}
	var familiar: Dictionary = {}
	for c: Dictionary in st["creatures"]:
		if c["name"] == "Ogre":
			monster = c
		if c["name"].begins_with("Owl Familiar"):
			familiar = c
	check_eq(monster.keys(), Array(PlayerViewState.MONSTER_KEYS), "monster: the 10 V1 keys plus footprint (no hp, hp_max, hp_temp, ac)")
	check(monster["footprint"] == 2, "the Large Ogre has footprint 2")
	check(familiar["summoned_by"] == zoe.id and familiar["summon_color"] == "#d2b48c" and not familiar.has("hp"), "familiar: owner id + glow color, no HP")
	var ally := CreatureState.from_dict({"name": "Teo", "hp": 4, "ac": 10, CreatureState.ALLY_KEY: true})
	var ally_entry := PlayerViewState.creature_entry(ally)
	check_eq(ally_entry.keys(), Array(PlayerViewState.MONSTER_KEYS) + [CreatureState.ALLY_KEY],
		"an ally (a campaign encounter's): the monster keys plus ally: true, no HP or AC")
	check(ally_entry[CreatureState.ALLY_KEY] == true and PlayerViewState.initiative_entry(ally)[CreatureState.ALLY_KEY] == true
		and not PlayerViewState.initiative_entry(_by_name(enc, "Ogre")).has(CreatureState.ALLY_KEY), "…in the initiative order too")
	check(typeof(monster["conditions"]) == TYPE_ARRAY and typeof(monster["token_scale"]) == TYPE_FLOAT, "conditions array, token_scale float")
	var no_art := _by_name(enc, "Artificer")
	var art_entry: Dictionary = {}
	for c: Dictionary in st["creatures"]:
		if c["id"] == no_art.id:
			art_entry = c
	check(art_entry["token_url"] == ("" if no_art.token_path == "" else "/token/" + no_art.id), "token_url is \"\" without art")
	# effects
	var eff_names := []
	for e: Dictionary in st["effects"]:
		eff_names.append(e["name"])
	check_eq(eff_names, ["Fireball", "Burning Hands"], "hidden effects are left out")
	var fb: Dictionary = st["effects"][0]
	check_eq(fb.keys(), Array(PlayerViewState.EFFECT_KEYS), "effect: the 8 V1 keys (no id, no visible)")
	check(fb["animation"] == "flicker" and typeof(fb["position"]) == TYPE_ARRAY and typeof(fb["radius"]) == TYPE_INT, "effect values")
	var still := MapEffect.create("Web", "cube", Vector2(4, 4), 4, "#ffffff", 0.3, "")
	var still_entry := PlayerViewState.effect_entry(still)
	check(still_entry["animation"] == null, "animation none -> null (a string would make the client redraw every frame)")
	var none := MapEffect.from_dict({"name": "X", "shape": "circle", "position": [1, 1], "radius": 2, "animation": "none"})
	check(PlayerViewState.effect_entry(none)["animation"] == null, "animation \"none\" -> null")
	# no combat
	check(st["combat_started"] == false and st["round_number"] == 0 and st["active_creature_id"] == null
		and (st["initiative_order"] as Array).is_empty(), "out of combat: no order, round 0, active null")
	# JSON: Vector2i never leaks
	var text := JSON.stringify(st)
	var vec_re := RegEx.create_from_string("\"\\(-?\\d+(\\.\\d+)?, -?\\d+(\\.\\d+)?\\)\"")
	check(vec_re.search(text) == null and vec_re.search("\"(3, 4)\"") != null, "no Vector2i/Vector2 strings in the JSON")
	var rt := _round_trip(st)
	check(rt["creatures"][0]["position"][0] == float(zoe.position.x), "JSON round trip keeps positions")
	# empty shell
	var empty := PlayerViewState.snapshot(null, {}, true)
	check_eq(empty, PlayerViewState.empty(true), "no encounter -> the empty shell")
	check(empty["creatures"].is_empty() and empty["combat_started"] == false and empty["active_creature_id"] == null
		and empty["map_width_px"] == 0, "empty shell content")
	# video map
	var vid := PlayerViewState.snapshot(enc, {"exists": true, "is_video": true, "width": 1920, "height": 1080}, false)
	check(vid["is_video_map"] == true and vid["map_width_px"] == 0 and vid["map_height_px"] == 0, "video map: is_video_map true, pixel size 0 (the browser measures)")


func _test_initiative_and_turn() -> void:
	section("initiative order and active turn")
	var enc := _load()
	var zoe := _by_name(enc, "Zoë the Wise 🧙")
	var owl := _by_name(enc, "Owl Familiar (Zoë the Wise 🧙)")
	var artificer := _by_name(enc, "Artificer")
	var goblin1 := _by_name(enc, "Goblin 1")
	var goblin2 := _by_name(enc, "Goblin 2")
	enc.set_initiative(owl.id, 1)
	enc.start_combat()   # rolls nothing else: every NPC has a value; Zoë (PC) stays un-rolled
	check(goblin1.is_visible, "starting the fight shows the hidden Goblin 1")
	enc.set_visible(goblin1.id, false)   # hidden again by the DM
	var st := PlayerViewState.snapshot(enc, {}, false)
	check(st["combat_started"] == true and st["round_number"] == 1, "combat started, round 1")
	var order: Array = st["initiative_order"]
	var ids := []
	for e: Dictionary in order:
		ids.append(e["id"])
	check(not ids.has(goblin1.id) and ids.size() == 5, "hidden combatants are not listed (%d rows)" % ids.size())
	check(ids[0] == artificer.id and ids[1] == goblin2.id and ids[-1] == zoe.id, "order: initiative descending, un-rolled last")
	check_eq(order[0].keys(), ["id", "name", "is_player", "initiative", "hp", "hp_max", "conditions"], "InitEntry keys")
	check(order[0]["initiative"] == 11.0 and order[0]["hp"] == artificer.hp and order[0]["hp_max"] == artificer.hp_max, "PC entry has initiative + hp")
	check(order[1]["hp"] == null and order[1]["hp_max"] == null and order[1]["initiative"] == 9.0, "monster entry: hp null")
	check(order[-1]["initiative"] == null and order[-1]["hp"] == zoe.hp, "initiative null when never rolled (V1 None)")
	check(enc.initiative.active_id == goblin1.id and st["active_creature_id"] == null, "the hidden Goblin 1 (init 14) is active but sent as null")
	enc.next_turn()
	st = PlayerViewState.snapshot(enc, {}, false)
	check(st["active_creature_id"] == artificer.id, "the next visible creature's turn is announced")
	enc.end_combat()
	st = PlayerViewState.snapshot(enc, {}, false)
	check(st["combat_started"] == false and st["round_number"] == 0 and (st["initiative_order"] as Array).is_empty(), "after End combat: V1 idle values")


func _test_validate_move() -> void:
	section("token_move validation")
	var enc := _load()
	var zoe := _by_name(enc, "Zoë the Wise 🧙")
	var owl := _by_name(enc, "Owl Familiar (Zoë the Wise 🧙)")
	var ogre := _by_name(enc, "Ogre")
	var goblin1 := _by_name(enc, "Goblin 1")
	var ok := PlayerViewState.validate_move(enc, {"type": "token_move", "id": zoe.id, "gx": 3, "gy": 4})
	check(ok["ok"] and ok["cell"] == Vector2i(3, 4) and ok["id"] == zoe.id, "a PC move inside the grid is accepted")
	check(PlayerViewState.validate_move(enc, {"type": "token_move", "id": owl.id, "gx": 3.4, "gy": 4.6})["cell"] == Vector2i(3, 5), "summons may move; floats are rounded")
	check(not PlayerViewState.validate_move(enc, {"type": "token_move", "id": ogre.id, "gx": 3, "gy": 4})["ok"], "monsters cannot be moved by players")
	check(not PlayerViewState.validate_move(enc, {"type": "token_move", "id": goblin1.id, "gx": 3, "gy": 4})["ok"], "unknown-to-players (hidden) ids are refused")
	check(not PlayerViewState.validate_move(enc, {"type": "token_move", "id": zoe.id, "gx": 22, "gy": 4})["ok"], "outside the grid is refused")
	check(not PlayerViewState.validate_move(enc, {"type": "token_move", "id": zoe.id, "gx": -1, "gy": 4})["ok"], "negative cells are refused")
	var wall: Vector2i = enc.get_walls()[0]
	check(not PlayerViewState.validate_move(enc, {"type": "token_move", "id": zoe.id, "gx": wall.x, "gy": wall.y})["ok"], "a wall cell is refused")
	enc.set_condition(zoe.id, "Dead", true)
	check(str(PlayerViewState.validate_move(enc, {"type": "token_move", "id": zoe.id, "gx": 3, "gy": 4})["error"]).contains("dead"), "dead creatures stay put")
	enc.set_condition(zoe.id, "Dead", false)
	enc.set_visible(zoe.id, false)
	check(str(PlayerViewState.validate_move(enc, {"type": "token_move", "id": zoe.id, "gx": 3, "gy": 4})["error"]).contains("hidden"), "hidden PCs cannot be moved (V1 allowed it by id)")
	enc.set_visible(zoe.id, true)
	check(not PlayerViewState.validate_move(enc, {"type": "token_move", "id": zoe.id, "gx": "3", "gy": 4})["ok"], "non-numeric coordinates are refused")
	check(not PlayerViewState.validate_move(enc, {"type": "token_move", "id": zoe.id, "gx": null, "gy": 4})["ok"], "null coordinates are refused")
	check(not PlayerViewState.validate_move(enc, {"type": "token_move", "gx": 1, "gy": 4})["ok"], "missing id is refused")
	check(not PlayerViewState.validate_move(enc, {"type": "hello"})["ok"] and not PlayerViewState.validate_move(enc, "junk")["ok"]
		and not PlayerViewState.validate_move(enc, [1, 2])["ok"], "other messages are ignored")
	check(not PlayerViewState.validate_move(null, {"type": "token_move", "id": zoe.id, "gx": 3, "gy": 4})["ok"], "no encounter -> refused")
	# footprint: a Large creature needs its whole 2x2 inside the grid and off the walls
	enc.update_creature(zoe.id, {"size_category": "Large"})
	check(not PlayerViewState.validate_move(enc, {"type": "token_move", "id": zoe.id, "gx": 21, "gy": 4})["ok"], "a Large footprint must fit inside the grid")
	check(not PlayerViewState.validate_move(enc, {"type": "token_move", "id": zoe.id, "gx": wall.x - 1, "gy": wall.y - 1})["ok"], "a Large footprint may not overlap a wall")


func _test_media() -> void:
	section("PlayerViewMedia: MIME and pixel size from the header")
	var jpg := ProjectSettings.globalize_path(MAP_FIXTURE)
	var d := PlayerViewMedia.describe(jpg)
	check(d["exists"] and d["mime"] == "image/jpeg" and not d["is_video"] and d["width"] == 795 and d["height"] == 555,
		"JPEG: image/jpeg 795x555 from the SOF header (%s)" % str(d))
	check(d["serve_path"] == jpg and d["key"] != "", "served as is, with a content key")
	var img := Image.create_empty(37, 23, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	var png := sandbox_abs("m.png")
	DirAccess.make_dir_recursive_absolute(png.get_base_dir())
	img.save_png(png)
	var dp := PlayerViewMedia.describe(png)
	check(dp["mime"] == "image/png" and dp["width"] == 37 and dp["height"] == 23, "PNG: size from IHDR")
	var webp := sandbox_abs("m.webp")
	img.save_webp(webp)
	var dw := PlayerViewMedia.describe(webp)
	check(dw["mime"] == "image/webp" and dw["width"] == 37 and dw["height"] == 23, "WebP: size from the VP8 header (%s)" % str(dw))
	var disguised := sandbox_abs("really_a_png.jpg")
	img.save_png(disguised)
	check(PlayerViewMedia.describe(disguised)["mime"] == "image/png", "MIME follows the content, not the extension")
	var mp4 := sandbox_abs("clip.mp4")
	var f := FileAccess.open(mp4, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([0, 0, 0, 0x18]) + "ftypisom".to_utf8_buffer() + PackedByteArray([0, 0, 2, 0]) + "isomiso2mp41".to_utf8_buffer())
	f.close()
	var dv := PlayerViewMedia.describe(mp4)
	check(dv["exists"] and dv["is_video"] and dv["mime"] == "video/mp4" and dv["width"] == 0, "MP4: video/mp4, no pixel size")
	check(not PlayerViewMedia.describe(sandbox_abs("missing.jpg"))["exists"], "missing file -> exists false")
	var txt := sandbox_abs("notes.jpg")
	write_text(txt, "hello")
	check(not PlayerViewMedia.describe(txt)["exists"], "unsupported content -> nothing to serve")
	check(PlayerViewMedia.token_mime(png) == "image/png" and PlayerViewMedia.token_mime(jpg) == "image/jpeg", "token MIME by content")
	var gif := sandbox_abs("anim.gif")
	var g := FileAccess.open(gif, FileAccess.WRITE)
	g.store_buffer("GIF89a".to_utf8_buffer() + PackedByteArray([0x40, 0x01, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x3B]))
	g.close()
	var dg := PlayerViewMedia.describe(gif)
	check(dg["mime"] == "image/gif" and dg["width"] == 320 and dg["height"] == 240 and not dg["is_video"], "GIF: image/gif with the logical screen size (browsers animate it) (%s)" % str(dg))
