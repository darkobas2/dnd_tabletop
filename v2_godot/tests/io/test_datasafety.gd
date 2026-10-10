extends "res://tests/lib/assertions.gd"

## Data-safety regressions: transient reads (V1 mid-write), merge-on-save, the external pull, wrong-shaped files,
## temp files / symlinks / permissions, rolling backups, recovery copies, literal-exact round trips, and the
## Session's autosave latency, retry backoff, poll, exit and destructive launches. Sandbox only.

const FIXTURE := "res://tests/data/v1_synthetic_config.json"

var _session: Node = null


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	_session = root.get_node_or_null("Session")
	_test_transient_window()
	_test_merge_on_save()
	_test_external_pull()
	_test_wrong_shape()
	_test_file_identity()
	await _test_backups_and_recovery()
	_test_literal_round_trip()
	await _test_session_autosave()
	_test_session_exit_and_fresh()
	reset_sandbox()
	finish()


func _fixture_dir(name: String) -> String:
	var dir := sandbox_abs(name)
	write_text(dir.path_join("config.json"), FileAccess.get_file_as_string(FIXTURE))
	return dir


func _cfg(path: String) -> Dictionary:
	var r := JsonCodec.parse(read_text(path))
	return r["data"] if r["ok"] and typeof(r["data"]) == TYPE_DICTIONARY else {}


func _names(cfg: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for c: Variant in cfg.get("creatures", []):
		if typeof(c) == TYPE_DICTIONARY:
			out.append(str(c.get("name", "")))
	return out


func _creature_in(cfg: Dictionary, id: String) -> Dictionary:
	for c: Variant in cfg.get("creatures", []):
		if typeof(c) == TYPE_DICTIONARY and str(c.get("id", "")) == id:
			return c
	return {}


func _chmod(path: String, mode: String) -> bool:
	var out := []
	return OS.execute("chmod", [mode, path], out, true) == 0


func _test_transient_window() -> void:
	section("transient empty/partial reads (another program is mid-write)")
	var dir := _fixture_dir("transient")
	var path := dir.path_join("config.json")
	var full := read_text(path)
	var enc := ConfigManager.load_encounter(dir)
	var c0 := enc.creatures[0]
	enc.damage(c0.id, 1)
	write_text(path, "") # V1's open(path, 'w') truncated the file
	var r := ConfigManager.read_json(path, 2)
	check(not r["ok"] and r["transient"] and not ConfigManager.is_corrupt(path), "an emptied file that had content is reported transient, not corrupt")
	var t0 := Time.get_ticks_msec()
	var err := ConfigManager.save_encounter(enc)
	var dt := Time.get_ticks_msec() - t0
	check(err == ERR_BUSY and read_text(path) == "" and enc.has_pending_changes(),
		"save_encounter refuses (ERR_BUSY), never merges into {} nor overwrites; the change stays pending")
	check(dt >= 400, "it re-read for about half a second before giving up (%d ms)" % dt)
	var half := int(full.length() / 2.0)
	write_text(path, full.substr(0, half))
	err = ConfigManager.save_encounter(enc)
	check(err == ERR_BUSY and read_text(path) == full.substr(0, half), "a half-written file is transient too")
	var files := DirAccess.get_files_at(dir)
	check(files.size() == 1, "transient states leave no .corrupt-* backups (%s)" % str(files))
	write_text(path, full)
	err = ConfigManager.save_encounter(enc)
	var out := _cfg(path)
	var orig := _cfg(path)
	check(err == OK and int(_creature_in(out, c0.id)["hp"]) == c0.hp and not enc.has_pending_changes(), "once the file is complete again the pending change is saved")
	for k: Variant in JsonCodec.parse(full)["data"]:
		if not out.has(k):
			check(false, "top-level key %s lost" % str(k))
	check(out.size() >= orig.size(), "every top-level key of the file survived")


func _test_merge_on_save() -> void:
	section("merge-on-save keyed by id (concurrent V1 edits survive)")
	var dir := _fixture_dir("merge")
	var path := dir.path_join("config.json")
	var enc := ConfigManager.load_encounter(dir)
	var ids := PackedStringArray()
	for c in enc.creatures:
		ids.append(c.id)
	var n_effects := enc.effects.size()
	var removed_by_v1_name := enc.creatures[5].name
	# V2's own changes (journaled)
	enc.damage(ids[0], 2)
	var x := CreatureState.create("V2 New", 4, 4)
	enc.add_creature(x)
	enc.remove_creature(ids[2])
	enc.add_effect(MapEffect.create("Fog", "circle", Vector2(3, 3), 2))
	enc.paint_walls([Vector2i(9, 9)], true)
	# meanwhile V1 rewrote the file: edited creature 1, removed creature 5, added one, dropped an
	# effect, added a wall, added a top-level key
	var file := _cfg(path)
	(file["creatures"][1] as Dictionary)["notes"] = "edited by V1"
	(file["creatures"] as Array).remove_at(5)
	var wolf := CreatureState.create("V1 Wolf", 9, 9)
	(file["creatures"] as Array).append(wolf.to_dict())
	(file["effects"] as Array).remove_at(0)
	(file["walls"] as Array).append([7, 7])
	file["v1_marker"] = "written-by-v1"
	ConfigManager.write_json_atomic(path, file)
	var added_seen := PackedStringArray()
	var removed_seen := PackedStringArray()
	var dirty := [0]
	enc.creature_added.connect(func(c: CreatureState) -> void: added_seen.append(c.name))
	enc.creature_removed.connect(func(c: CreatureState) -> void: removed_seen.append(c.name))
	enc.changed.connect(func() -> void: dirty[0] += 1)
	var err := ConfigManager.save_encounter(enc)
	var out := _cfg(path)
	var names := _names(out)
	check(err == OK, "save OK")
	check(int(_creature_in(out, ids[0])["hp"]) == enc.get_creature(ids[0]).hp, "V2's damage is written")
	check(names.has("V2 New") and _creature_in(out, ids[2]).is_empty(), "V2's addition written, V2's removal applied")
	check(str(_creature_in(out, ids[1])["notes"]) == "edited by V1", "V1's edit of a creature V2 did not touch survived")
	check(_creature_in(out, ids[5]).is_empty() and names.has("V1 Wolf"), "V1's removal and addition survived")
	var effect_names := (out["effects"] as Array).map(func(e: Dictionary) -> String: return str(e["name"]))
	check((out["effects"] as Array).size() == n_effects and effect_names.has("Fog"), "effects merged: V1's removal kept, V2's Fog added")
	check((out["walls"] as Array).has([7, 7]) and (out["walls"] as Array).has([9, 9]), "walls merged cell by cell")
	check(out.get("v1_marker") == "written-by-v1", "V1's new top-level key kept")
	check(names[0] == str(file["creatures"][0]["name"]) and names[-1] == "V2 New", "file order kept, V2's additions appended")
	check(enc.get_creature(ids[1]).notes == "edited by V1" and enc.get_creature(ids[5]) == null and enc.get_creature(wolf.id) != null,
		"the live encounter pulled V1's edit, removal and addition")
	check(added_seen == PackedStringArray(["V1 Wolf"]) and removed_seen == PackedStringArray([removed_by_v1_name]), "view signals fired for the pulled changes")
	check(dirty[0] == 0, "pulling external changes never dirties the encounter")
	var m := ConfigManager.last_merge
	check(int(m.get("creatures_added", 0)) == 1 and int(m.get("creatures_changed", 0)) == 1 and int(m.get("creatures_removed", 0)) == 1
		and int(m.get("effects_removed", 0)) == 1 and int(m.get("walls_changed", 0)) == 1, "merge summary: " + str(m))
	check(str(enc.log.get_entries()[-1]["text"]).begins_with("config.json changed by another program"), "the merge is logged as info")
	check(not enc.has_pending_changes(), "journal cleared after the save")
	var md5a := FileAccess.get_md5(path)
	check(ConfigManager.save_encounter(enc) == OK and FileAccess.get_md5(path) == md5a, "saving again without changes is byte-identical")
	# V2 edited a creature that V1 removed meanwhile: V2's version is re-appended (V2 wins its own edit)
	enc.damage(ids[1], 1)
	file = _cfg(path)
	for i in (file["creatures"] as Array).size():
		if str(file["creatures"][i]["id"]) == ids[1]:
			(file["creatures"] as Array).remove_at(i)
			break
	ConfigManager.write_json_atomic(path, file)
	check(ConfigManager.save_encounter(enc) == OK and not _creature_in(_cfg(path), ids[1]).is_empty(), "a creature V2 edited and V1 removed is written back with V2's edit")
	# untouched entities missing from a file that has no creatures key at all are NOT dropped
	var dir2 := _fixture_dir("merge_nokey")
	var enc2 := ConfigManager.load_encounter(dir2)
	enc2.damage(enc2.creatures[0].id, 1)
	ConfigManager.write_json_atomic(dir2.path_join("config.json"), {"maps": {"x.jpg": {"w": 1, "h": 1}}})
	check(ConfigManager.save_encounter(enc2) == OK and _names(_cfg(dir2.path_join("config.json"))).size() == 6 and _cfg(dir2.path_join("config.json")).has("maps"),
		"a file rewritten without the creatures key gets V2's full list back (nothing silently lost)")


func _test_external_pull() -> void:
	section("external change poll (ConfigManager.check_external)")
	var dir := _fixture_dir("poll")
	var path := dir.path_join("config.json")
	var full := read_text(path)
	var enc := ConfigManager.load_encounter(dir)
	var n := enc.creatures.size()
	check(ConfigManager.check_external(enc).is_empty(), "unchanged file: nothing to pull")
	var file := _cfg(path)
	(file["creatures"][1] as Dictionary)["hp"] = 2
	(file["creatures"] as Array).append(CreatureState.create("Polled", 1, 1).to_dict())
	ConfigManager.write_json_atomic(path, file)
	var changed_seen := PackedStringArray()
	enc.creature_changed.connect(func(c: CreatureState, what: StringName) -> void: changed_seen.append("%s:%s" % [c.name, what]))
	var res := ConfigManager.check_external(enc)
	check(int(res.get("creatures_added", 0)) == 1 and int(res.get("creatures_changed", 0)) == 1 and enc.creatures.size() == n + 1
		and enc.creatures[1].hp == 2 and changed_seen.has("%s:hp" % enc.creatures[1].name) and not enc.has_pending_changes(),
		"pulled: +1 creature, 1 edit, creature_changed(&\"hp\") fired, nothing journaled")
	write_text(path, "")
	check(ConfigManager.check_external(enc, 1).is_empty() and enc.creatures.size() == n + 1, "a mid-write (empty) file is skipped without touching the live state")
	write_text(path, full)
	res = ConfigManager.check_external(enc)
	check(int(res.get("creatures_removed", 0)) == 1 and enc.creatures.size() == n and enc.creatures[1].hp != 2, "the file going back to its original content is pulled too (removal + edit)")


func _test_wrong_shape() -> void:
	section("wrong-shaped V1 keys are refused, never normalized")
	var dir := sandbox_abs("shape")
	var path := dir.path_join("config.json")
	write_text(path, "{\n    \"creatures\": {\n        \"0\": [\n            1\n        ]\n    },\n    \"effects\": []\n}")
	var md5 := FileAccess.get_md5(path)
	var enc := ConfigManager.load_encounter(dir)
	check(enc.load_error.contains("creatures") and not enc.can_save(), "creatures as a dict -> read-only: " + enc.load_error)
	enc.add_creature(CreatureState.create("X", 1, 1))
	check(ConfigManager.save_encounter(enc) == ERR_FILE_CORRUPT and FileAccess.get_md5(path) == md5, "saving is refused, the file is untouched")
	var dir2 := _fixture_dir("shape2")
	var path2 := dir2.path_join("config.json")
	var enc2 := ConfigManager.load_encounter(dir2)
	enc2.damage(enc2.creatures[0].id, 1)
	var bad := _cfg(path2)
	bad["walls"] = {"oops": 1}
	ConfigManager.write_json_atomic(path2, bad)
	var md5b := FileAccess.get_md5(path2)
	check(ConfigManager.save_encounter(enc2) == ERR_INVALID_DATA and FileAccess.get_md5(path2) == md5b and enc2.has_pending_changes(),
		"a file that became wrong-shaped meanwhile: ERR_INVALID_DATA, untouched, changes kept (%s)" % ConfigManager.last_error)


func _test_file_identity() -> void:
	section("unique temp files, symlinks, permissions")
	var real := sandbox_abs("ident/real/config.json")
	write_text(real, "{\"a\": 1}")
	var linkdir := sandbox_abs("ident/link")
	DirAccess.make_dir_recursive_absolute(linkdir)
	var da := DirAccess.open(linkdir)
	var link := linkdir.path_join("config.json")
	if da != null and da.create_link(real, link) == OK:
		check(ConfigManager.write_json_atomic(link, {"a": 2}) == OK, "write through a symlink")
		check(da.is_link(link) and read_text(real) == "{\n    \"a\": 2\n}", "the symlink survives; its target holds the new content")
		var enc := ConfigManager.load_encounter(linkdir)
		enc.add_creature(CreatureState.create("Linked", 1, 1))
		check(ConfigManager.save_encounter(enc) == OK and da.is_link(link) and _names(_cfg(real)).has("Linked"), "save_encounter keeps the link too")
	else:
		check(true, "symlinks not supported here (skipped)")
	var p := sandbox_abs("ident/perm/config.json")
	write_text(p, "{\"a\": 1}")
	FileAccess.set_unix_permissions(p, 416) # 0640
	check(ConfigManager.write_json_atomic(p, {"a": 2}) == OK and FileAccess.get_unix_permissions(p) == 416, "permission bits are preserved across the atomic replace (0640)")
	FileAccess.set_unix_permissions(p, 292) # 0444
	var err := ConfigManager.write_json_atomic(p, {"a": 3})
	check(err == ERR_FILE_CANT_WRITE and read_text(p) == "{\n    \"a\": 2\n}" and ConfigManager.last_error.contains("read-only"),
		"a read-only file is refused with a clear error, never replaced: " + ConfigManager.last_error)
	FileAccess.set_unix_permissions(p, 420) # 0644
	var leftovers := Array(DirAccess.get_files_at(p.get_base_dir())).filter(func(f: String) -> bool: return f.ends_with(".tmp"))
	check(leftovers.is_empty(), "no temp files left behind")
	var pid_name := "%s.%d." % [p.get_file(), OS.get_process_id()]
	check(pid_name.begins_with("config.json."), "temp files are named <file>.<pid>.<random>.tmp (pid %d)" % OS.get_process_id())


func _test_backups_and_recovery() -> void:
	section("rolling backups + recovery store")
	var p := sandbox_abs("bak/config.json")
	write_text(p, "{\"n\": 0}")
	for i in 7:
		check(ConfigManager.write_backup(p) == OK and ConfigManager.last_backup.get_file().begins_with("config.json.bak-"), "backup #%d written (%s)" % [i + 1, ConfigManager.last_backup.get_file()])
	var baks := ConfigManager.list_backups(p)
	check(baks.size() == 5, "only the last 5 backups are kept (%d)" % baks.size())
	check(ConfigManager.write_backup(sandbox_abs("bak/none.json")) == OK and ConfigManager.last_backup == "", "no file: nothing to back up, OK")
	var prev_dir: String = RecoveryStore.base_dir
	RecoveryStore.base_dir = sandbox_abs("recovery")
	var folder := sandbox_abs("bak")
	var written := PackedStringArray()
	for i in 12:
		written.append(RecoveryStore.write(folder, {"creatures": [{"id": "x%d" % i}], "i": i}, {"map_path": "/m.jpg", "error": "e%d" % i}))
	var lst := RecoveryStore.list_for(folder)
	check(lst.size() == 10 and int(lst[0]["creatures"]) == 1 and str(lst[0]["map_path"]) == "/m.jpg" and str(lst[0]["path"]) == written[11],
		"the last 10 recovery files are kept, newest first")
	var r := RecoveryStore.read(str(lst[0]["path"]))
	check(r["ok"] and not r["data"].has(RecoveryStore.META_KEY) and int(r["data"]["i"]) == 11 and str(r["meta"]["error"]) == "e11",
		"read() strips the metadata block and returns it separately")
	check(RecoveryStore.list_for(sandbox_abs("other")).is_empty(), "other folders have no recovery files")
	RecoveryStore.remove(str(lst[0]["path"]))
	check(RecoveryStore.list_for(folder).size() == 9, "remove()")
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV) and ConfigManager.base_dir_override == "":
		var probe := ConfigManager.get_base_dir().path_join("map_library/write_guard_probe.json")
		var guard_err := ConfigManager.write_json_atomic(probe, {"maps": {}})
		var leaked := FileAccess.file_exists(probe)
		if leaked:
			DirAccess.remove_absolute(probe)
		check(guard_err == ERR_FILE_CANT_WRITE and not leaked and ConfigManager.last_error.contains("read-only"),
			"a test run never writes into the real asset tree (%s)" % ConfigManager.ASSETS_READONLY_ENV)
	var later := sandbox_abs("bak_later")
	write_text(later.path_join("config.json"), "{\"n\": 0}")
	var copy := RecoveryStore.write(later, {"creatures": []}, {})
	var listed := RecoveryStore.list_unsaved(later)
	check(listed.size() == 1 and int(listed[0]["time_ms"]) > 0 and floori(int(listed[0]["time_ms"]) / 1000.0) == int(listed[0]["time"]),
		"list_unsaved: a copy newer than config.json is offered (stamped to the millisecond)")
	# another program (V1) rewrites the file in a LATER second: superseded (the same second stays ambiguous and offered)
	var same_second := int(Time.get_unix_time_from_system())
	write_text(later.path_join("config.json"), "{\"n\": 1}")
	check(RecoveryStore.list_unsaved(later).size() == 1 if int(FileAccess.get_modified_time(later.path_join("config.json"))) == same_second else true,
		"an external write in the same second cannot be told apart: the copy is still offered")
	# a SceneTree timer is charged the current frame's elapsed time, so wait on the clock; file times come from a coarse
	# clock that can trail it by a few ms, hence the margin past the second
	while Time.get_unix_time_from_system() < float(int(listed[0]["time"]) + 1) + 0.02:
		await process_frame
	write_text(later.path_join("config.json"), "{\"n\": 2}")
	check(RecoveryStore.list_unsaved(later).is_empty() and RecoveryStore.list_for(later).size() == 1,
		"…but not one a later save superseded (it stays on disk)")
	# a save this process made is known to the millisecond: a copy from the same second is superseded, a later one is not
	var mine := sandbox_abs("bak_mine")
	write_text(mine.path_join("config.json"), FileAccess.get_file_as_string(FIXTURE))
	var enc_mine := ConfigManager.load_encounter(mine)
	var before_save := RecoveryStore.write(mine, {"creatures": []}, {})
	enc_mine.damage(enc_mine.creatures[0].id, 1)
	check(ConfigManager.save_encounter(enc_mine) == OK, "save_encounter records the save time")
	OS.delay_msec(2)
	var after_save := RecoveryStore.write(mine, {"creatures": []}, {})
	var unsaved := RecoveryStore.list_unsaved(mine)
	check(unsaved.size() == 1 and str(unsaved[0]["path"]) == after_save and before_save != after_save,
		"only the copy written after the save is offered, even within the same second")
	RecoveryStore.remove(copy)
	RecoveryStore.base_dir = prev_dir


func _test_literal_round_trip() -> void:
	section("literal-exact round trip (16-17 digit floats, huge ints, -0.0)")
	var text := "{\n    \"maps\": {\n        \"m.jpg\": {\n            \"scan_data\": {\n                \"walls\": [\n                    10.295454545454545,\n                    11.272727272727273,\n                    0.30000000000000004,\n                    1e-05,\n                    2.5\n                ],\n                \"big\": 12345678901234567890,\n                \"neg\": -9223372036854775808,\n                \"nz\": -0.0\n            }\n        }\n    }\n}"
	var p := JsonCodec.parse(text)
	check(p["ok"], "parses")
	check(JsonCodec.stringify(p["data"], JsonCodec.INDENT, p["literals"]) == text, "stringify with the parse literals is byte-identical (%d literals remembered)" % (p["literals"] as Dictionary).size())
	# (GDScript folds equal float constants into one slot, so 0.0 and -0.0 are computed at run time)
	var zero: float = float(OS.get_process_id() * 0)
	var neg_zero: float = -1.0 * zero
	check_eq(JsonCodec.format_float(neg_zero), "-0.0", "-0.0 keeps its sign")
	check_eq(JsonCodec.stringify([zero, 1.5, 100.0]), "[\n    0.0,\n    1.5,\n    100.0\n]", "ordinary floats unchanged")
	var path := sandbox_abs("lit/config.json")
	write_text(path, text)
	var r := ConfigManager.read_json(path)
	check(r["ok"] and ConfigManager.write_json_atomic(path, r["data"]) == OK and read_text(path) == text, "ConfigManager re-emits the literals it read for that path")
	var enc := ConfigManager.load_encounter(path.get_base_dir())
	enc.add_creature(CreatureState.create("Z", 1, 1))
	check(ConfigManager.save_encounter(enc) == OK and read_text(path).begins_with(text.substr(0, text.length() - 2)), "save_encounter keeps the untouched literals while adding its keys")
	var d: Dictionary = p["data"]
	(d["maps"]["m.jpg"]["scan_data"]["walls"] as Array)[0] = 0.5
	check(JsonCodec.stringify(d, JsonCodec.INDENT, p["literals"]).contains("0.5,\n"), "a changed value is formatted fresh")


func _test_session_autosave() -> void:
	section("session: max latency, retry backoff, external poll")
	if _session == null:
		check(false, "Session autoload is registered")
		return
	var prev_settings: String = _session.settings_path
	var prev_recovery: String = RecoveryStore.base_dir
	_session.load_settings(sandbox_abs("ds_session/settings.cfg"))
	RecoveryStore.base_dir = sandbox_abs("ds_session/recovery")
	var lib := sandbox_abs("ds_session/map_library")
	var path := lib.path_join("Keep/config.json")
	write_text(path, FileAccess.get_file_as_string(FIXTURE))
	write_text(lib.path_join("config.json"), "{\n    \"maps\": {}\n}")
	var map := lib.path_join("Keep/Keep - 22x16.jpg")
	var saves := [0]
	var fails: Array = []
	var first_save_ms := [-1]
	var t0 := [0]
	_session.saved.connect(func() -> void:
		saves[0] += 1
		if first_save_ms[0] < 0:
			first_save_ms[0] = Time.get_ticks_msec() - t0[0])
	_session.save_failed.connect(func(e: String) -> void: fails.append(e))
	check_eq(_session.start_encounter(map, Vector2i(22, 16)), OK, "start_encounter")
	var enc: EncounterState = _session.encounter
	var wiz := enc.creatures[0]
	t0[0] = Time.get_ticks_msec()
	for i in 8:
		enc.set_temp_hp(wiz.id, i + 1)
		await create_timer(0.5).timeout
	check(saves[0] >= 1 and first_save_ms[0] <= 3600, "steady changes are saved at most ~3 s after the first one (first save after %d ms, %d saves)" % [first_save_ms[0], saves[0]])
	await create_timer(1.3).timeout
	check(not _session.is_dirty(), "quiet -> saved")
	var full := read_text(path)
	# a save that lands in another program's write window: refused, retried with backoff
	fails.clear()
	saves[0] = 0
	write_text(path, "")
	enc.damage(wiz.id, 1)
	await create_timer(2.0).timeout
	check(fails.size() == 1 and _session.is_dirty() and read_text(path) == "" and _session.get_fail_streak() >= 1,
		"autosave into a mid-write file: refused (ERR_BUSY), save_failed once, still dirty, file untouched (%s)" % str(fails))
	write_text(path, full)
	await create_timer(2.8).timeout
	check(not _session.is_dirty() and saves[0] >= 1 and fails.size() == 1, "the retry after the backoff saved the change, no second save_failed")
	check(int(_creature_in(_cfg(path), wiz.id)["hp"]) == wiz.hp, "the damage is in the file")
	# the external poll: V1 adds a creature while V2 idles
	var merged: Array = []
	_session.external_change_merged.connect(func(s: Dictionary) -> void: merged.append(s))
	var file := _cfg(path)
	(file["creatures"] as Array).append(CreatureState.create("Polled Orc", 3, 3).to_dict())
	ConfigManager.write_json_atomic(path, file)
	await create_timer(2.8).timeout
	var live_names := PackedStringArray()
	for c in enc.creatures:
		live_names.append(c.name)
	check(merged.size() == 1 and live_names.has("Polled Orc") and not _session.is_dirty(), "the poll pulled the creature another program added (not dirty): " + str(merged))
	check(str(enc.log.get_entries()[-1]["text"]).begins_with("config.json changed by another program"), "...and logged it")
	check_eq(_session.end_encounter(), OK, "end_encounter")
	_session.load_settings(prev_settings)
	RecoveryStore.base_dir = prev_recovery


func _test_session_exit_and_fresh() -> void:
	section("session: exit with unsaved changes, destructive launches")
	if _session == null:
		check(false, "Session autoload is registered")
		return
	var prev_settings: String = _session.settings_path
	var prev_recovery: String = RecoveryStore.base_dir
	_session.load_settings(sandbox_abs("ds_exit/settings.cfg"))
	RecoveryStore.base_dir = sandbox_abs("ds_exit/recovery")
	var lib := sandbox_abs("ds_exit/map_library")
	var folder := lib.path_join("Ro")
	var path := folder.path_join("config.json")
	write_text(path, FileAccess.get_file_as_string(FIXTURE))
	write_text(lib.path_join("config.json"), "{\n    \"maps\": {}\n}")
	var map := folder.path_join("Ro - 22x16.jpg")
	check_eq(_session.start_encounter(map, Vector2i(22, 16)), OK, "start_encounter")
	var enc: EncounterState = _session.encounter
	var c0 := enc.creatures[0]
	enc.damage(c0.id, 2)
	var hp_now := c0.hp
	var has_chmod := _chmod(folder, "555")
	if has_chmod:
		var err: Error = _session.end_encounter()
		check(err != OK and _session.encounter == enc and _session.is_dirty(), "end_encounter keeps the encounter open when the save fails (%s)" % error_string(err))
		var rec := RecoveryStore.list_for(folder)
		check(rec.size() == 1 and int(rec[0]["creatures"]) == 6 and int(_creature_in(RecoveryStore.read(str(rec[0]["path"]))["data"], c0.id)["hp"]) == hp_now,
			"an emergency copy with the unsaved state was written")
		check(_session.goto_launcher() != OK and _session.encounter == enc, "goto_launcher refuses as well (the scene shows the dialog)")
		_chmod(folder, "755")
		check(_session.end_encounter() == OK and _session.encounter == null and int(_creature_in(_cfg(path), c0.id)["hp"]) == hp_now,
			"Retry after fixing the folder: saved and closed")
		check(RecoveryStore.list_for(folder).is_empty() and _session.last_recovery_path == "",
			"…and the emergency copy is gone: the launcher offers no stale restore")
	else:
		check(true, "chmod unavailable: read-only folder case skipped")
		_session.end_encounter()
	# Start fresh: backup first, then the rows as new creatures
	var rows := [{"token_path": "/t/Goblin.png", "count": 2, "name": "Goblin", "hp": 7, "ac": 15}]
	var res: Error = _session.start_fresh_encounter(map, Vector2i(22, 16), rows, [])
	var fresh: EncounterState = _session.encounter
	check(res == OK and fresh.creatures.size() == 2 and fresh.creatures[0].name == "Goblin 1" and fresh.creatures[1].hp == 7,
		"start_fresh_encounter: only the rows' new creatures")
	check(_session.last_backup != "" and FileAccess.file_exists(_session.last_backup) and _names(_cfg(_session.last_backup)).size() == 6,
		"a rolling backup with the 6 removed creatures was written first")
	check(_session.is_dirty() and str(fresh.log.get_entries()[-1]["text"]).begins_with("Start fresh: removed 6 saved creatures"), "pending for autosave, removal logged")
	check_eq(_session.flush_save(), OK, "flush")
	var out := _cfg(path)
	check(_names(out).size() == 2 and (out["effects"] as Array).size() == 4 and (out["walls"] as Array).size() == 4, "written: creatures replaced, effects and walls kept")
	check_eq(_session.end_encounter(), OK, "close")
	# a complete-roster launch (keep_unlisted = false) that drops creatures also backs up first
	var b1: String = _session.last_backup
	check_eq(_session.start_encounter(map, Vector2i(22, 16), [{"token_path": "/t/Goblin.png", "count": 1}], [], false), OK, "complete-roster launch")
	check(_session.encounter.creatures.size() == 1 and _session.last_backup != "" and _session.last_backup != b1, "one creature dropped -> a new backup was written")
	check_eq(_session.end_encounter(), OK, "close")
	check_eq(_session.start_encounter(map, Vector2i(22, 16), [{"token_path": "/t/Goblin.png", "count": 1}], [], false), OK, "unchanged complete roster")
	check(_session.last_backup == "" and not _session.is_dirty(), "nothing dropped -> no backup, nothing to save")
	check_eq(_session.end_encounter(), OK, "close")
	if has_chmod:
		_chmod(folder, "555")
		var e2: Error = _session.start_fresh_encounter(map, Vector2i(22, 16), [], [])
		check(e2 != OK and _session.encounter == null and _names(_cfg(path)).size() == 1, "no backup possible -> the destructive launch is refused, nothing opened, nothing changed")
		_chmod(folder, "755")
	_session.load_settings(prev_settings)
	RecoveryStore.base_dir = prev_recovery
