extends "res://tests/lib/assertions.gd"

## Persistence tests: JsonCodec (Python json parity), ConfigManager (lossless V1 round trips on copies of the
## library configs, atomic writes, corrupt-file refusal, adventure config), V1 null initiatives and the Session
## autoload. Everything is written under user://test_sandbox; the real map_library is only read.

var _session: Node = null


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	_session = root.get_node_or_null("Session")
	_test_codec()
	_test_round_trip_library_configs()
	_test_round_trip_synthetic()
	_test_mutation_round_trip()
	_test_atomic_write()
	_test_corrupt_protection()
	_test_adventure_api()
	_test_dungeon_null_initiative()
	await _test_session()
	reset_sandbox()
	finish()


func _test_codec() -> void:
	section("json codec")
	var p := JsonCodec.parse('{"a": 10, "b": 10.0, "c": [1, 2.5, -3], "d": 9007199254740993, "e": {"f": 0}}')
	var d: Dictionary = p["data"]
	check(p["ok"] and typeof(d["a"]) == TYPE_INT and typeof(d["b"]) == TYPE_FLOAT and typeof(d["c"][0]) == TYPE_INT
		and typeof(d["c"][1]) == TYPE_FLOAT and d["c"][2] == -3 and typeof(d["e"]["f"]) == TYPE_INT, "integer literals come back as int")
	check_eq(d["d"], 9007199254740993, "ints above 2^53 are exact")
	var py := "{\n    \"a\": 1,\n    \"b\": [],\n    \"c\": {},\n    \"d\": \"\\u00e9\\n\\u000b\\\"\\\\/\",\n    \"e\": 1.0,\n    \"f\": null,\n    \"g\": true,\n    \"h\": [\n        1,\n        {\n            \"i\": \"\\ud83d\\udc80\"\n        }\n    ]\n}"
	var data := {"a": 1, "b": [], "c": {}, "d": "é\n" + String.chr(11) + "\"\\/", "e": 1.0, "f": null, "g": true, "h": [1, {"i": String.chr(0x1F480)}]}
	check_eq(JsonCodec.stringify(data), py, "stringify == Python json.dumps(indent=4) (ensure_ascii, \\u000b, surrogates)")
	check_eq(JsonCodec.stringify(JsonCodec.parse(py)["data"]), py, "parse -> stringify is byte-identical")
	var floats := {1e15: "1000000000000000.0", 1e16: "1e+16", 1e-5: "1e-05", 0.0001: "0.0001", 1.34: "1.34",
		100.0: "100.0", -2.5: "-2.5", 1.5e15: "1500000000000000.0", 123456789012345.6: "123456789012345.6"}
	for f: float in floats:
		check_eq(JsonCodec.format_float(f), floats[f], "Python repr(%s)" % floats[f])
	check_eq(JsonCodec.format_float(0.1 + 0.2), "0.30000000000000004", "shortest round-trip digits")
	var dup := JsonCodec.parse('{"a": 1.5, "a": 2}')
	check(dup["ok"] and typeof(dup["data"]["a"]) == TYPE_INT and dup["data"]["a"] == 2, "duplicate keys: safe fallback (integral floats -> int)")
	var bad := JsonCodec.parse('{"a": 1,\n "b": }')
	check(not bad["ok"] and bad["line"] == 2 and bad["error"] != "", "parse error with line number: " + str(bad["error"]))
	check_eq(JsonCodec.stringify({"v": Vector2i(1, 2), "n": &"x", "nan": NAN}), "{\n    \"v\": [\n        1,\n        2\n    ],\n    \"n\": \"x\",\n    \"nan\": null\n}",
		"non-JSON values are converted")
	check_eq(JsonCodec.stringify({"a": [1, 2]}, ""), "{\"a\": [1, 2]}", "compact form uses Python separators")


## Copies a library config into the sandbox: {src, dst, text}, or {} when absent.
func _copy_asset(rel: String, dst_rel: String) -> Dictionary:
	var src := asset_file(rel)
	if not FileAccess.file_exists(src):
		return {}
	var text := read_text(src)
	var dst := sandbox_abs(dst_rel)
	write_text(dst, text)
	return {"src": src, "dst": dst, "text": text}


## Every key of the original survives with an equal value; additions must be V1 defaults.
func _lossless(orig: Dictionary, out: Dictionary, label: String) -> void:
	var diffs := deep_diff(orig, out, "", true)
	var missing := PackedStringArray()
	var changed := PackedStringArray()
	var added := PackedStringArray()
	var allowed_added := {"summoned_by": "", "summon_color": "", "character_sheet": null}
	for d in diffs:
		if d.ends_with("missing on the right"):
			missing.append(d)
		elif d.ends_with("missing on the left"):
			var key := d.get_slice(":", 0).get_file()
			var path := d.get_slice(":", 0)
			if not allowed_added.has(key) or not path.begins_with("/creatures["):
				added.append(d)
		else:
			changed.append(d)
	check(missing.is_empty(), "%s: no key lost %s" % [label, str(missing.slice(0, 3))])
	check(changed.is_empty(), "%s: every value identical (numbers compared numerically) %s" % [label, str(changed.slice(0, 3))])
	check(added.is_empty(), "%s: only V1 default keys were added %s" % [label, str(added.slice(0, 3))])


func _test_round_trip_library_configs() -> void:
	section("round trip (library configs)")
	var files := {
		"map_library/config.json": "rt/map_library/config.json",
		"map_library/Forest/config.json": "rt/map_library/Forest/config.json",
		"map_library/Dungeon/config.json": "rt/map_library/Dungeon/config.json",
	}
	for rel: String in files:
		var cp := _copy_asset(rel, files[rel])
		if cp.is_empty():
			check(true, "%s not present in this library (skipped)" % rel)
			continue
		var original := JsonCodec.parse(cp["text"])
		check(original["ok"], "%s parses" % rel)
		var orig_data: Dictionary = original["data"]
		var enc := ConfigManager.load_encounter(String(cp["dst"]).get_base_dir())
		check(enc.load_error == "", "%s loads without error" % rel)
		var n_creatures := (orig_data.get("creatures", []) as Array).size()
		check_eq(enc.creatures.size(), n_creatures, "%s: all %d creatures loaded (no nulls)" % [rel, n_creatures])
		var err := ConfigManager.save_encounter(enc)
		check_eq(err, OK, "%s: save_encounter OK" % rel)
		var out_text := read_text(cp["dst"])
		check(not FileAccess.file_exists(cp["dst"] + ".tmp"), "%s: no .tmp left behind" % rel)
		var out_data: Dictionary = JsonCodec.parse(out_text)["data"]
		_lossless(orig_data, out_data, rel)
		var canonical: bool = JsonCodec.stringify(orig_data) == cp["text"]
		var expected: String = cp["text"]
		if _int_radii(orig_data) > 0: # an earlier V2 build wrote float radii; V2 writes them back as the ints V1 expects
			expected = JsonCodec.stringify(orig_data)
		if canonical:
			check(out_text == expected, "%s (V1-written): saved file is byte-identical (float radii from earlier V2 saves become ints)" % rel)
		else:
			check(JsonCodec.stringify(out_data) == out_text and out_text.contains("\n    \""), "%s (not V1-formatted): rewritten in V1 format (indent 4)" % rel)
		# Untouched creatures keep their keys as the file had them (files written by early V2 lack 3 V1 keys).
		if n_creatures > 0:
			var orig_keys := Array((orig_data["creatures"][0] as Dictionary).keys())
			var out_keys := Array((out_data["creatures"][0] as Dictionary).keys())
			if orig_keys.slice(0, 21) == Array(CreatureState.V1_KEYS):
				check_eq(out_keys.slice(0, 21), Array(CreatureState.V1_KEYS), "%s: V1 creature key order" % rel)
			else:
				check_eq(out_keys, orig_keys, "%s: untouched creature keeps its keys and order" % rel)
		# int types survive for every numeric field that was an int
		var int_ok := true
		for c: Dictionary in out_data.get("creatures", []):
			for k in ["hp", "hp_max", "hp_temp", "ac", "speed", "initiative_modifier"]:
				if typeof(c.get(k)) != TYPE_INT:
					int_ok = false
		check(int_ok, "%s: integer creature fields written as ints" % rel)
		var enc2 := ConfigManager.load_encounter(String(cp["dst"]).get_base_dir())
		ConfigManager.save_encounter(enc2)
		check_eq(read_text(cp["dst"]), out_text, "%s: second round trip is stable" % rel)
		check(read_text(cp["src"]) == cp["text"], "%s: the original library file was not touched" % rel)


## Turns float effect radii into ints in place; returns how many there were.
func _int_radii(data: Dictionary) -> int:
	var n := 0
	for e: Variant in data.get("effects", []):
		if typeof(e) == TYPE_DICTIONARY and typeof((e as Dictionary).get("radius")) == TYPE_FLOAT:
			(e as Dictionary)["radius"] = int((e as Dictionary)["radius"])
			n += 1
	return n


func _test_round_trip_synthetic() -> void:
	section("round trip (synthetic V1 fixture)")
	var text := FileAccess.get_file_as_string("res://tests/data/v1_synthetic_config.json")
	var dst := sandbox_abs("synthetic/config.json")
	write_text(dst, text)
	var enc := ConfigManager.load_encounter(dst.get_base_dir())
	check(enc.creatures.size() == 6 and enc.effects.size() == 4 and enc.walls.size() == 4, "fixture loaded")
	var wiz := enc.creatures[0]
	check(not wiz.initiative_rolled and wiz.character_sheet is Dictionary and wiz.extra.is_empty()
		and wiz.name == "Zoë the Wise " + String.chr(0x1F9D9), "null initiative, character sheet and unicode name")
	check(enc.creatures[1].summoned_by == wiz.id, "summon link kept")
	check(enc.creatures[2].extra == {"mood": "angry"}, "unknown creature key kept in extra")
	var web := enc.effects[1]
	check(web.animation == "" and not web.visible and web.extra == {"glow": 3}, "Web: null animation, hidden, unknown key")
	check_eq(ConfigManager.save_encounter(enc), OK, "save")
	check_eq(read_text(dst), text, "synthetic V1 file (sheets, summons, nulls, unknown keys at every level, unicode) is byte-identical")


func _test_mutation_round_trip() -> void:
	section("mutation round trip")
	var cp := _copy_asset("map_library/config.json", "mut/map_library/config.json")
	if cp.is_empty():
		cp = {"text": FileAccess.get_file_as_string("res://tests/data/v1_synthetic_config.json"), "dst": sandbox_abs("mut/map_library/config.json")}
		write_text(cp["dst"], cp["text"])
	var orig: Dictionary = JsonCodec.parse(cp["text"])["data"]
	var map_file := "Mutation Keep - 22x16.jpg"
	var enc := ConfigManager.load_encounter(String(cp["dst"]).get_base_dir(), map_file)
	var expected_walls := enc.get_walls()
	expected_walls.append_array([Vector2i(1, 7), Vector2i(4, 2)])
	expected_walls.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.x < b.x or (a.x == b.x and a.y < b.y))
	var target := enc.creatures[0]
	enc.damage(target.id, 3)
	enc.set_wall(Vector2i(4, 2), true)
	enc.set_wall(Vector2i(1, 7), true)
	enc.add_effect(MapEffect.create("Fireball", "circle", Vector2(6, 6), 4))
	enc.start_combat()
	check_eq(ConfigManager.save_encounter(enc), OK, "save after mutations")
	var out: Dictionary = JsonCodec.parse(read_text(cp["dst"]))["data"]
	for k: String in orig:
		if not k in ["creatures", "effects", "combat", "combat_log"]:
			check_eq(out[k], orig[k], "key '%s' untouched by the encounter save" % k)
	check_eq(out[EncounterState.WALLS_BY_MAP], {map_file: expected_walls.map(func(c: Vector2i) -> Array: return [c.x, c.y])},
		"the map's walls written sorted [[gx, gy], ...] to its walls_by_map entry")
	check(out["combat"]["in_combat"] == true and typeof(out["combat"]["round"]) == TYPE_INT, "combat state persisted")
	check(out["combat_log"].size() > 0 and out["combat_log"].size() <= 200, "combat log persisted (<= 200)")
	check(out["effects"][-1]["animation"] == null or out["effects"][-1]["animation"] is String, "effect written V1 style")
	var re_enc := ConfigManager.load_encounter(String(cp["dst"]).get_base_dir())
	check(re_enc.get_creature(target.id).hp == target.hp and re_enc.initiative.in_combat
		and re_enc.initiative.get_active().id == enc.initiative.get_active().id, "reload restores HP, combat and the active turn")
	check_eq(re_enc.log.size(), enc.log.size(), "reload restores the log")


func _test_atomic_write() -> void:
	section("atomic write")
	var path := sandbox_abs("atomic/config.json")
	check_eq(ConfigManager.write_json_atomic(path, {"a": 1}), OK, "write creates missing folders")
	check(read_text(path) == "{\n    \"a\": 1\n}" and not FileAccess.file_exists(path + ".tmp"), "written with indent 4, tmp renamed away")
	write_text(path + ".tmp", "stale garbage")
	write_text(path + ".99999.cafebabe.tmp", "another process' temp file (fresh)")
	write_text(path + ".99998.deadbeef.tmp", "orphan of a crashed process (old)")
	var touch_out := []
	var have_touch := OS.execute("touch", ["-d", "2001-01-01 00:00:00", path + ".99998.deadbeef.tmp"], touch_out, true) == 0
	check_eq(ConfigManager.write_json_atomic(path, {"a": 2}), OK, "foreign .tmp files never block a write")
	check_eq(read_text(path), "{\n    \"a\": 2\n}", "content updated")
	check(read_text(path + ".tmp") == "stale garbage" and read_text(path + ".99999.cafebabe.tmp") == "another process' temp file (fresh)",
		"only our own temp file is renamed/removed; other programs' and fresh foreign temp files are left alone")
	if have_touch:
		check(not FileAccess.file_exists(path + ".99998.deadbeef.tmp"), "an orphaned temp file of a crashed process (older than 10 min) is cleaned up")
	else:
		DirAccess.remove_absolute(path + ".99998.deadbeef.tmp")
		check(true, "touch unavailable: orphan cleanup case skipped")
	var leftovers := Array(DirAccess.get_files_at(path.get_base_dir())).filter(func(f: String) -> bool: return f.ends_with(".tmp"))
	check_eq(leftovers.size(), 2, "no temp file of ours is left behind")
	# an un-writable folder: the original must survive untouched
	var chmod_out := []
	var have_chmod := OS.execute("chmod", ["555", path.get_base_dir()], chmod_out, true) == 0
	if have_chmod:
		var err := ConfigManager.write_json_atomic(path, {"a": 3})
		check(err != OK and read_text(path) == "{\n    \"a\": 2\n}", "failed write (read-only folder) leaves the original intact (%s)" % error_string(err))
		OS.execute("chmod", ["755", path.get_base_dir()], chmod_out, true)
	else:
		check(true, "chmod unavailable: read-only folder case skipped")
	check_eq(ConfigManager.write_json_atomic(path, "not a dict"), ERR_INVALID_PARAMETER, "only Dictionary/Array data")


func _test_corrupt_protection() -> void:
	section("corrupt config protection")
	var src := FileAccess.get_file_as_string("res://tests/data/v1_synthetic_config.json")
	var path := sandbox_abs("corrupt/config.json")
	var truncated := src.substr(0, 700)
	write_text(path, truncated)
	var r := ConfigManager.read_json(path)
	check(not r["ok"] and r["exists"] and r["error"] != "", "truncated file reported: " + str(r["error"]).get_slice(" (backup", 0).right(60))
	var backup: String = r["backup"]
	check(backup.begins_with(path + ".corrupt-") and read_text(backup) == truncated, "backed up as config.json.corrupt-<unix> (identical bytes)")
	check_eq(ConfigManager.write_json_atomic(path, {"creatures": []}), ERR_FILE_CORRUPT, "write refused")
	check_eq(read_text(path), truncated, "corrupt file left untouched")
	var r2 := ConfigManager.read_json(path)
	check(r2["backup"] == backup and DirAccess.get_files_at(path.get_base_dir()).size() == 2, "no duplicate backups for the same file")
	var enc := ConfigManager.load_encounter(path.get_base_dir())
	check(enc.load_error != "" and not enc.can_save() and enc.creatures.is_empty(), "load_encounter flags the error")
	enc.add_creature(CreatureState.create("Newcomer", 5, 5))
	check_eq(ConfigManager.save_encounter(enc), ERR_FILE_CORRUPT, "save_encounter refused")
	check_eq(read_text(path), truncated, "still untouched")
	# the user repairs the file -> the NEW load may save; the old (empty) encounter still may not
	write_text(path, src)
	var fixed := ConfigManager.load_encounter(path.get_base_dir())
	check(fixed.load_error == "" and fixed.creatures.size() == 6, "repaired file loads")
	check_eq(ConfigManager.save_encounter(enc), ERR_FILE_CORRUPT, "an encounter loaded from the corrupt file never overwrites the repaired one")
	check_eq(ConfigManager.save_encounter(fixed), OK, "the repaired encounter saves")
	# never-read paths (fresh files) that stay unreadable across the retries are corrupt
	var n := 0
	for bad_text in ["[1, 2, 3]", "\"just a string\"", "{\"a\": NaN}", "{\"a\": 1} trailing"]:
		n += 1
		var fresh := sandbox_abs("corrupt/case%d/config.json" % n)
		write_text(fresh, bad_text)
		var rb := ConfigManager.read_json(fresh, 1)
		check(not rb["ok"] and not rb["transient"] and ConfigManager.is_corrupt(fresh), "rejected (never read before): %s" % bad_text)
	var l1 := sandbox_abs("corrupt/latin1/config.json")
	DirAccess.make_dir_recursive_absolute(l1.get_base_dir())
	var latin1 := FileAccess.open(l1, FileAccess.WRITE)
	latin1.store_buffer(PackedByteArray([0x7B, 0x22, 0x61, 0x22, 0x3A, 0x22, 0xE9, 0x22, 0x7D])) # {"a":"é"} in Latin-1
	latin1.close()
	check(not ConfigManager.read_json(l1, 1)["ok"] and ConfigManager.is_corrupt(l1), "non-UTF-8 bytes are never silently re-encoded")
	var e1 := sandbox_abs("corrupt/empty/config.json")
	write_text(e1, "  \n")
	var empty := ConfigManager.read_json(e1)
	check(empty["ok"] and (empty["data"] as Dictionary).is_empty() and not ConfigManager.is_corrupt(e1), "an empty file that never had content reads as {} (a fresh folder)")
	# the SAME path after a successful read: bad content is TRANSIENT (another program mid-write)
	var before_files := DirAccess.get_files_at(path.get_base_dir()).size()
	for bad_text in ["", "   ", "[1, 2, 3]", "{\"creatures\": [ {\"na", "\"just a string\""]:
		write_text(path, bad_text)
		var rt := ConfigManager.read_json(path, 1)
		check(not rt["ok"] and rt["transient"] and not ConfigManager.is_corrupt(path) and rt["error"].contains("another program"),
			"previously readable file now %s -> transient, no protection: %s" % ["empty" if bad_text.strip_edges() == "" else "unreadable", rt["error"].right(40)])
	check_eq(DirAccess.get_files_at(path.get_base_dir()).size(), before_files, "transient reads create no .corrupt-* backups")
	check_eq(ConfigManager.write_json_atomic(path, {"x": 1}), OK, "a transient state never protects the path (the writer decides)")
	var cb := sandbox_abs("corrupt/override/config.json")
	write_text(cb, "{broken")
	ConfigManager.read_json(cb, 0)
	check(ConfigManager.is_corrupt(cb), "fresh unreadable file is protected")
	ConfigManager.clear_corrupt(cb)
	check_eq(ConfigManager.write_json_atomic(cb, {"ok": true}), OK, "clear_corrupt() is an explicit override")
	var missing := ConfigManager.read_json(sandbox_abs("nope/config.json"))
	check(missing["ok"] and not missing["exists"], "missing file: ok, exists=false")


func _test_adventure_api() -> void:
	section("adventure config")
	var lib := sandbox_abs("adv/map_library")
	check_eq(ConfigManager.adventure_dir_for(lib.path_join("Forest/Witch - 32x22.jpg")), lib, "category map -> map_library")
	check_eq(ConfigManager.adventure_dir_for(lib.path_join("Root Copy.jpg")), lib, "root map -> map_library")
	var prev := ConfigManager.base_dir_override
	ConfigManager.base_dir_override = sandbox_abs("adv")
	check_eq(ConfigManager.adventure_dir_for(sandbox_abs("adv/Bandit_Ambush_5/sub/map.jpg")), sandbox_abs("adv/Bandit_Ambush_5"),
		"classic encounter folder (recursive) -> BASE/<folder>")
	ConfigManager.base_dir_override = prev
	check_eq(ConfigManager.adventure_dir_for("/elsewhere/x/map.jpg"), "/elsewhere/x", "outside BASE -> the map's folder")
	var cfg := {"maps": {"Witch - 32x22.jpg": {"w": 20, "h": 20, "scale": 1.47, "scan_data": {"walls": [1, 2]}}},
		"tokens": {"Goblin.png": {"count": 2, "size": 100, "name": "", "hp": 7, "ac": 15, "is_player": false}},
		"creatures": [{"id": "keep", "name": "Kept", "hp": 1, "hp_max": 1}]}
	ConfigManager.write_json_atomic(lib.path_join("config.json"), cfg)
	check_eq(ConfigManager.get_map_entry(lib, "Witch - 32x22.jpg")["scale"], 1.47, "get_map_entry")
	check_eq(ConfigManager.set_map_entry(lib, "Witch - 32x22.jpg", {"w": 32, "h": 22, "living": {"on": true}}), OK, "set_map_entry")
	var e := ConfigManager.get_map_entry(lib, "Witch - 32x22.jpg")
	check(e["w"] == 32 and e["h"] == 22 and e["scale"] == 1.47 and e["scan_data"] == {"walls": [1, 2]} and e["living"] == {"on": true},
		"merge keeps scale and scan_data")
	check_eq(Array(e.keys()), ["w", "h", "scale", "scan_data", "living"], "existing key order kept")
	check_eq(ConfigManager.set_map_entry(lib, "New.jpg", {"h": 9, "w": 12}, {"scale": 1.0, "scan_data": {}}), OK, "new entry")
	check_eq(Array(ConfigManager.get_map_entry(lib, "New.jpg").keys()), ["w", "h", "scale", "scan_data"], "new entry in V1 key order")
	check_eq(ConfigManager.set_map_entry(lib, "NoSize.jpg", {"living": {}}), ERR_INVALID_DATA, "entries without w/h are refused (V1 reads them as 1x1)")
	var before := read_text(lib.path_join("config.json"))
	check(ConfigManager.set_map_entry(lib, "New.jpg", {"w": 12}) == OK and read_text(lib.path_join("config.json")) == before, "unchanged entry: no write")
	check_eq(ConfigManager.update_adventure(lib, {"player_sprites": {"A.png": {"enabled": true}}, "tokens": null}), OK, "update_adventure")
	var adv := ConfigManager.load_adventure(lib)
	check(adv.has("player_sprites") and not adv.has("tokens") and adv["creatures"][0]["id"] == "keep" and adv.has("maps"),
		"top-level keys replaced/removed, others kept")


## The library's Dungeon config when present, and always the synthetic V1 fixture (so both paths run everywhere).
func _test_dungeon_null_initiative() -> void:
	var dungeon := asset_file("map_library/Dungeon/config.json")
	if FileAccess.file_exists(dungeon):
		_check_null_initiative("V1 Dungeon config (initiative null) through the encounter API", read_text(dungeon), "dungeon")
	else:
		check(true, "map_library/Dungeon not present in this library (skipped)")
	_check_null_initiative("V1 synthetic config (initiative null, temp HP) through the encounter API",
		FileAccess.get_file_as_string("res://tests/data/v1_synthetic_config.json"), "dungeon_synthetic")


func _check_null_initiative(title: String, text: String, dir_name: String) -> void:
	section(title)
	var path := sandbox_abs(dir_name + "/Dungeon/config.json")
	write_text(path, text)
	var orig: Dictionary = JsonCodec.parse(text)["data"]
	var orig_creatures: Array = orig["creatures"]
	var nulls := 0
	for c: Dictionary in orig_creatures:
		if c.get("initiative") == null:
			nulls += 1
	var enc := ConfigManager.load_encounter(path.get_base_dir())
	check(enc.load_error == "", "loads without error")
	check_eq(enc.creatures.size(), orig_creatures.size(), "every creature loads (initiative null ok)")
	var unrolled := 0
	for c in enc.creatures:
		if not c.initiative_rolled:
			unrolled += 1
	check_eq(unrolled, nulls, "null initiatives stay un-rolled (%d)" % nulls)
	# Temp HP absorbs damage first: hit a living creature for its temp HP + 1 so exactly 1 HP is lost.
	var target: CreatureState = null
	for c in enc.creatures:
		if c.hp >= 2:
			target = c
			break
	if not check(target != null, "a creature with at least 2 HP to damage"):
		return
	var index := enc.creatures.find(target)
	var hp_before := target.hp
	enc.damage(target.id, target.hp_temp + 1)
	check(target.hp == hp_before - 1 and target.hp_temp == 0, "%s loses exactly 1 HP (temp HP absorbed first)" % target.name)
	check(ConfigManager.save_encounter(enc) == OK, "save_encounter")
	var out: Dictionary = JsonCodec.parse(read_text(path))["data"]
	var out_creatures: Array = out["creatures"]
	check(str(out_creatures[index]["id"]) == target.id and int(out_creatures[index]["hp"]) == int(orig_creatures[index]["hp"]) - 1
		and int(out_creatures[index]["hp_temp"]) == 0 and out_creatures.size() == orig_creatures.size(),
		"the change is written and nobody is lost")
	var null_out := 0
	for c: Dictionary in out_creatures:
		if c.get("initiative") == null:
			null_out += 1
	check_eq(null_out, nulls, "un-rolled initiatives are written back as null")


func _test_session() -> void:
	section("session")
	if _session == null:
		check(false, "Session autoload is registered")
		return
	check(_session.get_node_or_null("AutosaveTimer") != null, "Session autoload is registered and ready")
	var prev_settings: String = _session.settings_path
	_session.load_settings(sandbox_abs("session/settings.cfg"))
	var lib := sandbox_abs("session/map_library")
	var text := FileAccess.get_file_as_string("res://tests/data/v1_synthetic_config.json")
	write_text(lib.path_join("Keep/config.json"), text)
	write_text(lib.path_join("config.json"), "{\n    \"maps\": {}\n}")
	var map := lib.path_join("Keep/Synthetic Keep - 22x16.jpg")
	var events: Array = []
	_session.encounter_started.connect(func(_e: EncounterState) -> void: events.append("started"))
	_session.saved.connect(func() -> void: events.append("saved"))
	_session.save_failed.connect(func(_err: String) -> void: events.append("save_failed"))
	_session.encounter_ended.connect(func() -> void: events.append("ended"))
	check_eq(_session.start_encounter(map, Vector2i(22, 16), [], []), OK, "start_encounter")
	var enc: EncounterState = _session.encounter
	check(enc != null and enc.creatures.size() == 6 and enc.map_file == "Synthetic Keep - 22x16.jpg" and events == ["started"], "encounter open")
	await create_timer(1.3).timeout
	check(read_text(lib.path_join("Keep/config.json")) == text and not _session.is_dirty(), "loading never marks dirty (file untouched after 1.3 s)")
	var entry := ConfigManager.get_map_entry(lib, "Synthetic Keep - 22x16.jpg")
	check_eq(entry, {"w": 22, "h": 16, "scale": 1.0, "scan_data": {}}, "grid dims stored in the adventure config maps[file]")
	check(enc.geometry.cols == 22 and enc.geometry.rows == 16 and enc.geometry.cell_px == 64.0, "placeholder geometry until the map size is known")
	var geo_seen: Array = []
	enc.geometry_changed.connect(func(g: GridGeometry) -> void: geo_seen.append(g))
	_session.set_map_pixel_size(Vector2(795, 555))
	check(geo_seen.size() == 1 and enc.geometry.cols == 22 and enc.geometry.rows == 15, "set_map_pixel_size builds square cells (795x555 -> 15 rows)")
	# debounced autosave
	var wiz := enc.creatures[0]
	enc.damage(wiz.id, 3)
	enc.set_condition(wiz.id, "Prone", true)
	check(_session.is_dirty() and read_text(lib.path_join("Keep/config.json")) == text, "change -> dirty, not written immediately")
	await create_timer(0.5).timeout
	check(read_text(lib.path_join("Keep/config.json")) == text, "still debouncing after 0.5 s")
	await create_timer(0.9).timeout
	var saved_cfg: Dictionary = JsonCodec.parse(read_text(lib.path_join("Keep/config.json")))["data"]
	check(not _session.is_dirty() and events.has("saved") and saved_cfg["creatures"][0]["conditions"].has("Prone")
		and saved_cfg["creatures"][0]["hp"] == wiz.hp, "autosaved ~1 s after the last change")
	check(saved_cfg["maps"]["Odd Map.jpg"]["scan_data"]["structures"][0]["x"] == 1.5, "other keys preserved by the autosave")
	# flush
	enc.move_creature(wiz.id, Vector2i(7, 7))
	check_eq(_session.flush_save(), OK, "flush_save")
	var flushed: Dictionary = JsonCodec.parse(read_text(lib.path_join("Keep/config.json")))["data"]
	check(flushed["creatures"][0]["position"] == [7, 7] and not _session.is_dirty(), "flush_save writes immediately")
	enc.move_creature(wiz.id, Vector2i(9, 7))
	root.propagate_notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	var closed: Dictionary = JsonCodec.parse(read_text(lib.path_join("Keep/config.json")))["data"]
	check(closed["creatures"][0]["position"] == [9, 7] and not _session.is_dirty(), "window close request flushes synchronously")
	# map settings
	check_eq(_session.set_map_setting("living", {"enabled": true, "strength": 0.5}), OK, "set_map_setting")
	check_eq(_session.get_map_settings()["living"], {"enabled": true, "strength": 0.5}, "get_map_settings")
	check(_session.get_map_settings()["w"] == 22, "map settings keep w/h")
	# settings
	_session.set_setting("diagonal_rule", "5")
	check(_session.get_diagonal_rule() == TabletopPathfinder.DiagonalRule.FIVE_FEET, "diagonal rule setting")
	var cf := ConfigFile.new()
	cf.load(sandbox_abs("session/settings.cfg"))
	check(cf.get_value("settings", "diagonal_rule") == "5" and cf.get_value("settings", "last_map_path") == map, "settings persisted (+ last map)")
	_session.set_setting("diagonal_rule", "5-10-5")
	var pf: TabletopPathfinder = _session.make_pathfinder(wiz.id)
	check(pf != null and pf.diagonal_rule == TabletopPathfinder.DiagonalRule.FIVE_TEN_FIVE and pf.cols == 22, "Session.make_pathfinder uses the settings")
	# end + reopen with a launcher roster: saved state survives, orphans kept
	enc.damage(wiz.id, 1)
	var hp_at_close := wiz.hp
	_session.end_encounter()
	check(_session.encounter == null and events.has("ended") and not _session.is_dirty(), "end_encounter flushes and closes")
	var rows := [{"token_path": "/abs/monster_tokens/Goblin.png", "count": 3, "size": 100, "name": "Goblin", "hp": 7, "ac": 15}]
	check_eq(_session.start_encounter(map, Vector2i.ZERO, rows, []), OK, "start with a roster (dims resolved from the adventure config)")
	var enc2: EncounterState = _session.encounter
	check(enc2.dims == Vector2i(22, 16), "dims resolved from maps[file]")
	var names := PackedStringArray()
	for c in enc2.creatures:
		names.append(c.name)
	check(names.has("Goblin 1") and names.has("Goblin 2") and names.has("Goblin 3") and names.has(wiz.name) and names.has("Ogre"),
		"roster merged: goblins reused + 1 new, other saved creatures kept: " + str(names))
	check(enc2.get_creature(wiz.id).hp == hp_at_close and enc2.get_creature(wiz.id) != wiz and _session.is_dirty(),
		"saved state survived the relaunch (fresh objects); merge schedules a save")
	check_eq(_session.flush_save(), OK, "flush after merge")
	_session.end_encounter()
	# corrupt map config: open read-only, never overwrite
	var prev_recovery: String = RecoveryStore.base_dir
	RecoveryStore.base_dir = sandbox_abs("session/recovery")
	var bad_path := lib.path_join("Broken/config.json")
	write_text(bad_path, "{\"creatures\": [")
	var failed: Array = []
	_session.load_failed.connect(func(err: String) -> void: failed.append(err))
	check_eq(_session.start_encounter(lib.path_join("Broken/b.jpg"), Vector2i(10, 10), [], []), ERR_FILE_CORRUPT, "corrupt config -> ERR_FILE_CORRUPT")
	check(failed.size() == 1 and _session.encounter != null, "load_failed emitted; the encounter still opens")
	_session.encounter.add_creature(CreatureState.create("X", 1, 1))
	events.clear()
	check(_session.flush_save() == ERR_FILE_CORRUPT and events.has("save_failed") and read_text(bad_path) == "{\"creatures\": [", "save refused, save_failed emitted, file untouched")
	var end_err: Error = _session.end_encounter()
	check(end_err != OK and _session.encounter != null, "end_encounter refuses to drop unsaved edits (%s)" % error_string(end_err))
	var rec := RecoveryStore.list_for(bad_path.get_base_dir())
	check(rec.size() == 1 and int(rec[0]["creatures"]) == 1 and _session.last_recovery_path == rec[0]["path"], "an emergency copy was written for the folder")
	check_eq(_session.end_encounter(true), OK, "end_encounter(discard = true) closes it")
	check(_session.encounter == null and read_text(bad_path) == "{\"creatures\": [", "closed, corrupt file still untouched")
	RecoveryStore.base_dir = prev_recovery
	_session.load_settings(prev_settings)
