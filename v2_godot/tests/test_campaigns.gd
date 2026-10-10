extends "res://tests/lib/campaign_checks.gd"

## Campaign hosting (BASE/campaigns, ROADMAP §8): the campaign / encounter / progress formats with atomic writes and
## backups, the .gitignore guard (git's own answer, else the rules), the scanner, the readiness checklist, Prepare /
## Reset / Keep as the starting setup, the run's progress and summary, the party's rows, the rights gate (Veo start and
## resume), and V1's own scanner, loader and launcher on the result. Map import: tests/test_campaign_import.gd.
## The Campaign tab itself: tests/launcher/test_campaign_ui.gd.

const PROBE := "res://tests/io/v1_campaign_probe.py"
const CONFIG_PROBE := "res://tests/io/v1_config_probe.py"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	_test_store_off()
	_test_formats()
	_test_protection()
	_test_privacy()
	_test_scanner()
	_test_readiness_and_prepare()
	_test_reset_and_capture()
	_test_summary()
	_test_run_progress()
	_test_party_rows()
	_test_rights()
	_test_v1()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _test_store_off() -> void:
	section("store: the DM's real campaigns are never read or written by a test run")
	ConfigManager.base_dir_override = ""
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV):
		check(not CampaignStore.is_enabled() and CampaignScanner.campaigns().is_empty()
			and CampaignStore.create_campaign({"title": "x"}) == "" and CampaignStore.last_error.contains("off"),
			"while the test run protects the asset tree the store is off: nothing listed, nothing created")
	else:
		skip("DND_ASSETS_READONLY is not set (run through tests/run_tests.sh): the store-off check did not run")


func _test_formats() -> void:
	section("formats: campaign.json, progress.json, chapters, encounter.json")
	var base := _use_base("formats")
	var dir := CampaignStore.create_campaign({"title": "Witchwood Road: Hollowell", "code": "WWR", "ruleset": "srd-5.1",
		"advancement": "xp", "source": {"kind": "owned-book", "product": "My boxed set"}})
	check(dir == base.path_join("campaigns/Witchwood Road Hollowell"), "the campaign folder is BASE/campaigns/<safe title> (%s)" % dir.get_file())
	var text := read_text(dir.path_join("campaign.json"))
	check(text.begins_with("{\n    \"format\": \"v2-campaign/1\",\n    \"code\": \"WWR\",\n    \"title\": \"Witchwood Road: Hollowell\","),
		"campaign.json: Python-style JSON (indent 4), the format first, the title kept as typed")
	var m := _json(dir.path_join("campaign.json"))
	check(m["ruleset"] == "srd-5.1" and m["advancement"] == "xp" and m["private"] == true and m["party"] == []
		and m["chapters"] == [] and str(m["created"]).ends_with("Z"), "ruleset, advancement, private, empty party and chapters, a UTC stamp")
	var p := _json(dir.path_join("progress.json"))
	check(p["format"] == "v2-progress/1" and p["current"] == "" and p["encounters"] == {} and p.has("sessions")
		and p.has("quests") and p.has("loot"), "progress.json with the §8 keys")
	var d2 := CampaignStore.create_campaign({"title": "Witchwood Road: Hollowell", "ruleset": "bogus", "advancement": "?"})
	check(d2.get_file() == "Witchwood Road Hollowell (2)", "a second campaign of the same title gets its own folder")
	var m2 := _json(d2.path_join("campaign.json"))
	check(m2["ruleset"] == "srd-5.2.1" and m2["advancement"] == "milestone", "unknown ruleset / advancement fall back to 2024 / milestone")
	var ch := CampaignStore.add_chapter(dir, "Goblin Trails")
	var ch2 := CampaignStore.add_chapter(dir, "")
	check(ch == "01 Goblin Trails" and ch2 == "02 Chapter 2" and DirAccess.dir_exists_absolute(dir.path_join(ch)),
		"chapters are numbered folders \"NN Title\" (%s, %s)" % [ch, ch2])
	var enc_dir := CampaignStore.add_encounter(dir, ch, "Goblin Ambush", {"xp": 200})
	var enc2 := CampaignStore.add_encounter(dir, ch, "Crowfoot Hideout")
	check(enc_dir.get_file() == "01 Goblin Ambush" and enc2.get_file() == "02 Crowfoot Hideout", "encounters too (%s)" % enc2.get_file())
	var e := _json(enc_dir.path_join("encounter.json"))
	check(read_text(enc_dir.path_join("encounter.json")).begins_with("{\n    \"format\": \"v2-encounter/1\",\n    \"title\": \"Goblin Ambush\",")
		and e["xp"] == 200 and e["rights"] == "third-party-private" and e["feet_per_square"] == 5 and e["creatures"] == []
		and e.has("read_aloud") and e.has("player_map") and e.has("map_source"), "encounter.json: the §8 keys, rights private by default")
	m = _json(dir.path_join("campaign.json"))
	check_eq(m["chapters"], [{"id": "c1", "title": "Goblin Trails", "folder": "01 Goblin Trails", "encounters": ["01 Goblin Ambush", "02 Crowfoot Hideout"]},
		{"id": "c2", "title": "Chapter 2", "folder": "02 Chapter 2", "encounters": []}], "campaign.json lists the chapters and their encounters in order")
	# unknown keys survive, an unchanged file is not rewritten
	var raw := _json(enc_dir.path_join("encounter.json"))
	raw["dm_secret"] = {"x": 1}
	ConfigManager.write_json_atomic(enc_dir.path_join("encounter.json"), raw)
	check(CampaignStore.update_encounter(enc_dir, {"notes": "Ambush at the trail", "xp": null}) == OK, "update_encounter() patches keys")
	e = _json(enc_dir.path_join("encounter.json"))
	check(e["notes"] == "Ambush at the trail" and not e.has("xp") and e["dm_secret"] == {"x": 1}, "unknown keys are kept, null removes a key")
	var before := read_text(enc_dir.path_join("encounter.json"))
	var mtime := FileAccess.get_modified_time(enc_dir.path_join("encounter.json"))
	check(CampaignStore.update_encounter(enc_dir, {"notes": "Ambush at the trail"}) == OK
		and read_text(enc_dir.path_join("encounter.json")) == before and FileAccess.get_modified_time(enc_dir.path_join("encounter.json")) == mtime,
		"an unchanged file is not written")
	check(ConfigManager.list_backups(enc_dir.path_join("encounter.json")).size() == 1, "the first change of a file wrote one rolling backup")
	CampaignStore.update_encounter(enc_dir, {"notes": "again"})
	check(ConfigManager.list_backups(enc_dir.path_join("encounter.json")).size() == 1, "…and the next one within %d s writes none" % CampaignStore.BACKUP_INTERVAL)
	check(CampaignStore.update_encounter_progress(dir, "01 Goblin Trails/01 Goblin Ambush", {"status": "ready"}) == OK
		and CampaignStore.status_of(_json(dir.path_join("progress.json")), "01 Goblin Trails/01 Goblin Ambush") == "ready"
		and CampaignStore.status_of({}, "x") == "unvisited", "progress entries merge; an encounter without one is unvisited")
	# a folder made by hand is a campaign too
	DirAccess.make_dir_recursive_absolute(base.path_join("campaigns/Homebrew/01 Act One/01 Tavern"))
	var hand := CampaignStore.load_campaign(base.path_join("campaigns/Homebrew"))
	check(hand["ok"] and not hand["exists"] and hand["data"]["title"] == "Homebrew", "a folder without campaign.json reads as a campaign named after it")
	check(CampaignStore.add_encounter(base.path_join("campaigns/Homebrew"), "01 Act One", "Cellar") != ""
		and FileAccess.file_exists(base.path_join("campaigns/Homebrew/campaign.json")), "its first change writes campaign.json")


func _test_protection() -> void:
	section("formats: unreadable, foreign and newer files are never overwritten")
	var base := _use_base("protect")
	var dir := CampaignStore.create_campaign({"title": "P"})
	var path := dir.path_join("campaign.json")
	write_text(path, "{\"format\": \"v2-campaign/1\", \"title\": \"P\",,,")
	ConfigManager.forget(path)
	check(CampaignStore.update_campaign(dir, {"title": "Q"}) == ERR_FILE_CORRUPT and read_text(path).ends_with(",,,"),
		"an unparseable campaign.json: ERR_FILE_CORRUPT, the file stays as it is")
	var copies := Array(DirAccess.get_files_at(dir)).filter(func(f: String) -> bool: return f.begins_with("campaign.json.corrupt-"))
	check(copies.size() == 1, "…and a .corrupt-<unix> copy exists")
	write_text(dir.path_join("progress.json"), "{\"format\": \"v2-progress/2\", \"current\": \"x\"}")
	ConfigManager.forget(dir.path_join("progress.json"))
	check(CampaignStore.load_progress(dir)["read_only"] and CampaignStore.update_encounter_progress(dir, "a/b", {"status": "ready"}) == ERR_UNAVAILABLE,
		"a newer format is read but never written (ERR_UNAVAILABLE)")
	var enc := base.path_join("campaigns/P/01 X/01 Y")
	write_text(enc.path_join("encounter.json"), "{\"format\": \"something-else/1\"}")
	check(CampaignStore.update_encounter(enc, {"notes": "x"}) == ERR_FILE_UNRECOGNIZED, "another kind of file: ERR_FILE_UNRECOGNIZED")


func _test_privacy() -> void:
	section("store: never writes into a public checkout that does not ignore campaigns/")
	var base := _use_base("privacy")
	DirAccess.make_dir_recursive_absolute(base.path_join(".git"))
	write_text(base.path_join(".gitignore"), "__pycache__/\n_characters/\n")
	check(CampaignStore.create_campaign({"title": "Leak"}) == "" and CampaignStore.last_error.contains(".gitignore")
		and not DirAccess.dir_exists_absolute(base.path_join("campaigns")), "no .gitignore rule: nothing is written")
	check(CampaignStore.register_map("x.jpg", Vector2i(10, 10)) == ERR_UNAUTHORIZED and not FileAccess.file_exists(base.path_join("campaigns/config.json")),
		"…not even a map entry")
	var src := sandbox_abs("privacy_src")
	_map_png(src.path_join("01 Cave.jpg"), 320, 256, 0.0)
	check(not CampaignImport.run(base.path_join("campaigns/X"), [{"main": src.path_join("01 Cave.jpg"), "title": "Cave"}])["ok"],
		"…and the import refuses")
	write_text(base.path_join(".gitignore"), "__pycache__/\n# private\ncampaigns/\n!campaigns/shared/\n")
	check(CampaignStore.privacy_error() != "", "a rule re-including part of campaigns/ is not enough")
	for rules in ["campaigns/*\n!*.json\n", "campaigns/**\n!*/config.json\n", "campaigns/\n!*\n"]:
		write_text(base.path_join(".gitignore"), rules)
		check(CampaignStore.privacy_error() != "", "%s: files inside can be re-included, not enough" % JSON.stringify(rules))
	for rules in ["campaigns/\n!*.json\n", "*.log\n!keep.log\n/campaigns/\n"]:
		write_text(base.path_join(".gitignore"), rules)
		check(CampaignStore.privacy_error() == "", "%s counts: nothing in an ignored folder can be re-included" % JSON.stringify(rules))
	for rule in ["/campaigns/", "campaigns", "/campaigns/**"]:
		write_text(base.path_join(".gitignore"), "__pycache__/\n%s\n" % rule)
		check(CampaignStore.privacy_error() == "", "\"%s\" counts" % rule)
	check(CampaignStore.create_campaign({"title": "Safe"}) != "", "with campaigns/ ignored the write goes ahead")
	var repo := sandbox_abs("privacy_git")
	DirAccess.make_dir_recursive_absolute(repo)
	if OS.execute("git", ["init", "-q", repo], [], true) != 0:
		skip("git is not installed: the store's git check-ignore path did not run")
		return
	write_text(repo.path_join(".gitignore"), "campaigns/*\n!*.json\n")
	check(not CampaignStore.git_ignores(repo, "campaigns"), "git itself: \"campaigns/*\" with \"!*.json\" leaves campaigns/config.json tracked")
	write_text(repo.path_join(".gitignore"), "campaigns/\n!*.json\n")
	check(CampaignStore.git_ignores(repo, "campaigns"), "git itself: an ignored campaigns/ keeps everything inside out")
	write_text(repo.path_join(".gitignore"), "/notes/\n")
	write_text(repo.path_join(".git/info/exclude"), "campaigns/\n")
	check(CampaignStore.git_ignores(repo, "campaigns"), "git itself: .git/info/exclude counts too")


func _test_scanner() -> void:
	section("scanner: chapters and encounters in the manifest's order, maps, status")
	var base := _use_base("scanner")
	var dir := CampaignStore.create_campaign({"title": "S", "code": "S"})
	var ch1 := CampaignStore.add_chapter(dir, "One")
	var ch2 := CampaignStore.add_chapter(dir, "Two")
	var a := CampaignStore.add_encounter(dir, ch1, "B second")
	var b := CampaignStore.add_encounter(dir, ch1, "A first")
	DirAccess.make_dir_recursive_absolute(dir.path_join(ch1).path_join("00 Unlisted"))
	DirAccess.make_dir_recursive_absolute(dir.path_join("sessions"))
	DirAccess.make_dir_recursive_absolute(dir.path_join(ch2).path_join("_scratch"))
	CampaignStore.modify_campaign(dir, func(mm: Dictionary) -> Dictionary:
		(mm["chapters"] as Array).reverse()
		((mm["chapters"] as Array)[1]["encounters"] as Array).reverse()
		return mm)
	_map_png(a.path_join("Map.jpg"), 320, 256, 0.0)
	_map_png(a.path_join("Map.player.jpg"), 320, 256, 0.0)
	_map_png(a.path_join("Map (night).jpg"), 320, 256, 0.0)
	Fixture.write_bytes(a.path_join("Loop.mp4"), Fixture.fake_mp4())
	_map_png(a.path_join("Loop.jpg"), 320, 256, 0.0)
	_map_png(a.path_join("Loop.poster.jpg"), 320, 256, 0.0)
	CampaignStore.update_encounter(a, {"map": "Map (night).jpg"})
	CampaignStore.update_encounter_progress(dir, CampaignStore.encounter_id(ch1, a.get_file()), {"status": "cleared"})
	var listed := CampaignScanner.campaigns()
	check(listed.size() == 1 and listed[0]["title"] == "S" and listed[0]["dir"] == dir, "campaigns() lists the campaign")
	var s := CampaignScanner.scan(dir)
	var chapters: Array = s["chapters"]
	check(chapters.size() == 2 and chapters[0]["folder"] == ch2 and chapters[1]["folder"] == ch1, "chapters in the manifest's order; sessions/ is no chapter")
	var encs: Array = chapters[1]["encounters"]
	check(encs.size() == 3 and encs[0]["folder"] == b.get_file() and encs[1]["folder"] == a.get_file() and encs[2]["folder"] == "00 Unlisted",
		"encounters: the listed ones in order, then the unlisted folder")
	check((chapters[0]["encounters"] as Array).is_empty(), "\"_\" folders are skipped")
	var e: Dictionary = encs[1]
	check_eq(e["maps"], PackedStringArray(["Map (night).jpg", "Loop.mp4", "Map.jpg"]), "maps: encounter.json's map first; no posters, no player version")
	check(e["map_file"] == "Map (night).jpg" and e["status"] == "cleared" and e["id"] == ch1 + "/" + a.get_file()
		and e["title"] == "B second", "map, status from progress.json, id \"chapter/encounter\", the title")
	CampaignStore.update_encounter(a, {"map": "Map.jpg"})
	check(CampaignScanner.scan(dir)["chapters"][1]["encounters"][1]["player_map"] == a.path_join("Map.player.jpg"),
		"<stem>.player.<ext> next to the map is its player version")
	check(CampaignScanner.find_encounter(s, e["id"])["path"] == a and CampaignScanner.encounters(s).size() == 3
		and CampaignScanner.campaign_dir_of(a.path_join("Map.jpg")) == dir and CampaignScanner.campaign_dir_of(base) == "",
		"find_encounter / encounters / campaign_dir_of")


func _test_readiness_and_prepare() -> void:
	section("readiness and Prepare")
	_use_base("ready")
	var dir := CampaignStore.create_campaign({"title": "R"})
	var ch := CampaignStore.add_chapter(dir, "One")
	var enc_dir := CampaignStore.add_encounter(dir, ch, "Ambush")
	var empty := CampaignReadiness.check(CampaignScanner.scan(dir), _enc(dir, ch, enc_dir.get_file()), [])
	check(not empty["ready"] and _state(empty, "map") == "todo", "no map: not ready")
	_map_png(enc_dir.path_join("Ambush.jpg"), 640, 448, 0.0)
	CampaignStore.update_encounter(enc_dir, {"creatures": [
		{"token": "Goblin.png", "name": "Goblin", "count": 2, "hp": 7, "ac": 15, "positions": [[4, 5], [6, 5]], "hidden": true},
		{"token": "Bugbear.png", "name": "Kessk", "count": 1, "hp": 27, "ac": 16},
		{"token": "Nothic.png", "name": "Nothic", "count": 1}]})
	var enc := _enc(dir, ch, enc_dir.get_file())
	var r := CampaignReadiness.check(CampaignScanner.scan(dir), enc, [])
	check(_state(r, "map") == "ok" and _text(r, "map").contains("640 × 448"), "map: present, with its size")
	check(_state(r, "grid") == "todo" and _text(r, "grid").contains("Prepare"), "grid: not registered yet → todo")
	check(_state(r, "creatures") == "todo" and _text(r, "creatures").contains("0 of 3 placed")
		and _text(r, "creatures").contains("Nothic.png"), "creatures: listed, not placed, a missing token named")
	check(_state(r, "walls") == "warn" and _state(r, "party") == "warn" and _state(r, "read_aloud") == "info"
		and _state(r, "player_map") == "info", "walls / party warn, read-aloud and player version are optional")
	var p := CampaignRun.prepare(enc)
	check(p["ok"] and p["added"] == 3 and p["registered"] == 1 and (p["missing"] as PackedStringArray).has("Nothic.png"),
		"Prepare places 3 creatures and registers the map (%s)" % JSON.stringify(p))
	var cfg := _json(enc_dir.path_join("config.json"))
	var cs: Array = cfg["creatures"]
	check(cs.size() == 3 and cs[0]["name"] == "Goblin 1" and cs[0]["position"] == [4, 5] and cs[1]["position"] == [6, 5]
		and cs[0]["is_visible"] == false and cs[2]["name"] == "Kessk" and cs[2]["is_visible"] == true and cs[2]["hp_max"] == 27,
		"positions and hidden come from encounter.json (RosterMerge rows)")
	check(CampaignRun.prepare(_enc(dir, ch, enc_dir.get_file()))["added"] == 0 and (_json(enc_dir.path_join("config.json"))["creatures"] as Array).size() == 3,
		"preparing again adds nothing")
	var adv_entry := ConfigManager.get_map_entry(CampaignStore.root_dir(), "Ambush.jpg")
	check(adv_entry["w"] == 20 and adv_entry["h"] == 14, "the map's entry: V1's 20 columns, rows from the image")
	r = CampaignReadiness.check(CampaignScanner.scan(dir), _enc(dir, ch, enc_dir.get_file()), [])
	check(_state(r, "grid") == "todo" and _text(r, "grid").contains("by default") and not r["ready"],
		"grid: the 20-column default is to do (a wrong grid misplaces tokens and walls)")
	check(_state(r, "creatures") == "warn" and _text(r, "creatures").contains("3 placed"), "creatures placed (warn: one token missing)")
	MapCalibration.save(CampaignStore.root_dir(), "Ambush.jpg", MapCalibration.lattice(32.0, Vector2.ZERO, Vector2(640, 448)))
	r = CampaignReadiness.check(CampaignScanner.scan(dir), _enc(dir, ch, enc_dir.get_file()), [])
	check(r["ready"] and r["todo"] == 0 and r["warn"] == 3, "checked grid: ready, 3 warnings left (walls, a missing token, no party)")
	var st := ConfigManager.load_encounter(enc_dir, "Ambush.jpg")
	st.paint_walls([Vector2i(1, 1), Vector2i(1, 2)], true)
	ConfigManager.save_encounter(st)
	r = CampaignReadiness.check(CampaignScanner.scan(dir), _enc(dir, ch, enc_dir.get_file()), [])
	check(_state(r, "grid") == "ok" and _text(r, "grid").contains("20 × 14") and _state(r, "walls") == "ok"
		and _text(r, "walls") == "2 wall cells", "a saved grid and painted walls are ok")
	_map_png(enc_dir.path_join("Hall - 30x20.jpg"), 600, 400, 0.0)
	_map_png(enc_dir.path_join("Ambush.player.jpg"), 640, 448, 0.0)
	CampaignStore.register_map("Hall - 30x20.jpg", Vector2i(30, 20))
	var hall := _enc(dir, ch, enc_dir.get_file())
	hall["map_file"] = "Hall - 30x20.jpg"
	hall["map_path"] = enc_dir.path_join("Hall - 30x20.jpg")
	r = CampaignReadiness.check(CampaignScanner.scan(dir), hall, [])
	check(_state(r, "grid") == "warn" and _text(r, "grid").contains("from the file name"), "a grid from the file name is a warning")
	check(_state(r, "player_map") == "info" and _text(r, "player_map").contains("None"),
		"a variant without a player version of its own: players see it")
	r = CampaignReadiness.check(CampaignScanner.scan(dir), _enc(dir, ch, enc_dir.get_file()), [])
	check(_state(r, "player_map") == "ok" and _text(r, "player_map") == "Players see Ambush.player.jpg",
		"the map's player version is what players see")
	# the classic app rebuilds the creature list from its own rows when it opens the encounter
	CampaignStore.update_encounter_progress(dir, CampaignStore.encounter_id(ch, enc_dir.get_file()), {"status": "in_progress"})
	var wiped := ConfigManager.load_encounter(enc_dir, "Ambush.jpg")
	wiped.replace_creatures([] as Array[CreatureState])
	ConfigManager.save_encounter(wiped)
	r = CampaignReadiness.check(CampaignScanner.scan(dir), _enc(dir, ch, enc_dir.get_file()), [])
	check(_state(r, "creatures") == "warn" and _text(r, "creatures").contains("classic app") and _text(r, "creatures").contains("Reset"),
		"in progress with no monsters left of a starting setup: a warning that points at Reset (%s)" % _text(r, "creatures"))
	RecoveryStore.base_dir = sandbox_abs("ready_recovery")
	RecoveryStore.write(enc_dir, {"creatures": []}, {"map_path": enc_dir.path_join("Ambush.jpg"), "error": "disk full"})
	r = CampaignReadiness.check(CampaignScanner.scan(dir), _enc(dir, ch, enc_dir.get_file()), [])
	check(_state(r, "recovery") == "warn" and _text(r, "recovery").contains("Restore unsaved changes"),
		"an emergency copy from a failed save is pointed out")
	RecoveryStore.base_dir = "user://recovery"
	write_text(enc_dir.path_join("encounter.json"), "{\"format\": \"v2-encounter/1\",")
	ConfigManager.forget(enc_dir.path_join("encounter.json"))
	r = CampaignReadiness.check(CampaignScanner.scan(dir), _enc(dir, ch, enc_dir.get_file()), [])
	check(_state(r, "encounter") == "todo" and not r["ready"] and CampaignStore.update_encounter(enc_dir, {"notes": "x"}) == ERR_FILE_CORRUPT,
		"an unreadable encounter.json is to do, and never written")


func _test_reset_and_capture() -> void:
	section("Reset (backup first) and Keep as the starting setup")
	_use_base("reset")
	var dir := CampaignStore.create_campaign({"title": "R"})
	var ch := CampaignStore.add_chapter(dir, "One")
	var enc_dir := CampaignStore.add_encounter(dir, ch, "Ambush")
	_map_png(enc_dir.path_join("Ambush.jpg"), 320, 256, 0.0)
	CampaignStore.update_encounter(enc_dir, {"creatures": [{"token": "Goblin.png", "name": "Goblin", "count": 2, "hp": 7, "ac": 15,
		"positions": [[1, 1], [2, 1]]}]})
	CampaignRun.prepare(_enc(dir, ch, enc_dir.get_file()))
	var st := ConfigManager.load_encounter(enc_dir, "Ambush.jpg")
	var g1 := st.creatures[0]
	st.damage(g1.id, 7)
	st.move_creature(st.creatures[1].id, Vector2i(5, 5))
	var pc := CreatureState.create("Mira", 20)
	pc.is_player = true
	pc.character_sheet = {"character_id": "c_aaaabbbb"}
	pc.position = Vector2i(0, 7)
	st.add_creature(pc)
	var e := MapEffect.new()
	e.name = "Fog Cloud"
	st.add_effect(e)
	st.paint_walls([Vector2i(3, 3)], true)
	st.start_combat()
	ConfigManager.save_encounter(st)
	var cap := CampaignRun.capture_setup(_enc(dir, ch, enc_dir.get_file()))
	var ej := _json(enc_dir.path_join("encounter.json"))
	check(cap["ok"] and cap["count"] == 2 and (ej["creatures"] as Array).size() == 1, "Keep as the starting setup: the 2 goblins, not the PC")
	check_eq(ej["creatures"][0], {"token": "Goblin.png", "name": "Goblin", "count": 2, "hp": 7, "ac": 15, "positions": [[1, 1], [5, 5]], "hidden": false},
		"one row per kind, with the positions as they stand and the full HP")
	check(ej["party_start"] == {"c_aaaabbbb": [0, 7]}, "the characters' places become party_start")
	var res := CampaignRun.reset(_enc(dir, ch, enc_dir.get_file()))
	var cfg := _json(enc_dir.path_join("config.json"))
	check(res["ok"] and res["removed"] == 3 and res["added"] == 2 and FileAccess.file_exists(str(res["backup"])),
		"Reset: config.json backed up first (%s)" % str(res["backup"]).get_file())
	check((cfg["creatures"] as Array).size() == 2 and cfg["creatures"][0]["hp"] == 7 and cfg["creatures"][1]["position"] == [5, 5]
		and cfg["effects"] == [] and not cfg.has("combat") and not cfg.has("combat_log"),
		"…the starting creatures at full HP, no effects, no combat state or log")
	check(cfg["walls_by_map"] == {"Ambush.jpg": [[3, 3]]}, "…walls stay")
	var bak := _json(str(res["backup"]))
	check((bak["creatures"] as Array).size() == 3 and bak.has("combat"), "the backup holds the state before the reset")
	# Keep setup writes over the starting rows: their other keys stay
	CampaignStore.update_encounter(enc_dir, {"creatures": [{"token": "Goblin.png", "name": "Goblin", "count": 2, "hp": 7, "ac": 15,
		"srd": "Goblin Warrior", "speed": 30, "initiative_modifier": 2, "dm_note": "flees at half HP", "positions": [[1, 1], [2, 1]]},
		{"token": "Bugbear.png", "name": "Kessk", "count": 1, "hp": 27, "ac": 16, "srd": "Bugbear Warrior"}]})
	CampaignRun.reset(_enc(dir, ch, enc_dir.get_file()))
	st = ConfigManager.load_encounter(enc_dir, "Ambush.jpg")
	check(st.creatures[0].initiative_modifier == 2 and st.creatures[0].speed == 30, "the starting rows' speed and initiative reach the creatures")
	st.move_creature(st.creatures[0].id, Vector2i(4, 4))
	st.creatures[2].apply_fields({"speed": 40})
	ConfigManager.save_encounter(st)
	CampaignRun.capture_setup(_enc(dir, ch, enc_dir.get_file()))
	var rows: Array = _json(enc_dir.path_join("encounter.json"))["creatures"]
	check(rows.size() == 2 and rows[0]["srd"] == "Goblin Warrior" and rows[0]["dm_note"] == "flees at half HP" and rows[0]["initiative_modifier"] == 2
		and rows[0]["speed"] == 30 and rows[0]["positions"] == [[4, 4], [2, 1]], "📌 Keep setup keeps srd and unknown keys, speed and initiative (%s)" % JSON.stringify(rows[0]))
	check(rows[1]["srd"] == "Bugbear Warrior" and rows[1]["speed"] == 40 and not rows[1].has("initiative_modifier"),
		"…and writes a changed speed back, nothing for a default it did not have")


func _test_summary() -> void:
	section("summary of a run from the combat log")
	var creatures := [{"id": "g1", "name": "Goblin 1", "is_player": false, "hp": 0, "conditions": ["Dead"]},
		{"id": "g2", "name": "Goblin 2", "is_player": false, "hp": 3, "conditions": []},
		{"id": "k", "name": "Kessk", "is_player": false, "hp": 0, "conditions": []},
		{"id": "m", "name": "Mira", "is_player": true, "hp": 4, "conditions": []},
		{"id": "w", "name": "Wolf", "is_player": false, "hp": 0, "conditions": ["Dead"], "summoned_by": "m"}]
	var entries := [
		{"t": 10.0, "type": "turn", "text": "Old's turn (Round 9)", "data": {"id": "x", "round": 9}},
		{"t": 100.0, "type": "turn", "text": "Goblin 1's turn (Round 1)", "data": {"id": "g1", "round": 1}},
		{"t": 101.0, "type": "death", "text": "Goblin 1 has died!", "data": {"id": "g1"}},
		{"t": 102.0, "type": "condition", "text": "Mira gained Unconscious", "data": {"id": "m", "condition": "Unconscious", "on": true}},
		{"t": 103.0, "type": "turn", "text": "Mira's turn (Round 3)", "data": {"id": "m", "round": 3}},
		{"t": 104.0, "type": "death", "text": "Bandit has died!", "data": {"id": "gone"}},
		{"t": 20.0, "type": "summon", "text": "Mira summoned Wolf", "data": {"id": "w", "summoner": "m"}},
		{"t": 105.0, "type": "death", "text": "Wolf has died!", "data": {"id": "w"}},
		{"t": 106.0, "type": "summon", "text": "Mira summoned Hawk", "data": {"id": "h", "summoner": "m"}},
		{"t": 107.0, "type": "death", "text": "Hawk has died!", "data": {"id": "h"}}]
	var s := CampaignSummary.build(entries, creatures, 50.0)
	check(s["rounds"] == 3, "rounds since the run began (an older Round 9 is ignored)")
	check_eq(s["defeated"], PackedStringArray(["Goblin 1", "Bandit", "Kessk"]),
		"defeated: died in the log (also removed ones), then at 0 HP now; a summon that died (on the map or removed since) is not")
	check_eq(s["pcs_downed"], PackedStringArray(["Mira"]), "the PC who went down")
	check(s["text"] == "3 rounds · defeated: Goblin 1, Bandit, Kessk · down: Mira", "one line: %s" % s["text"])
	check(CampaignSummary.build([], [], 0.0)["text"] == "no fighting logged", "nothing logged")
	var with_ally := creatures + [{"id": "t", "name": "Teo", "is_player": false, "hp": 0, "conditions": [], "ally": true},
		{"id": "n", "name": "Nella", "is_player": false, "hp": 2, "conditions": [], "ally": true}]
	var s2 := CampaignSummary.build(entries + [{"t": 108.0, "type": "death", "text": "Nella has died!", "data": {"id": "n"}}], with_ally, 50.0)
	check_eq(s2["defeated"], s["defeated"], "allies are never defeated foes")
	check(s2["allies_down"] == PackedStringArray(["Nella", "Teo"]) and str(s2["text"]).ends_with(" · allies down: Nella, Teo"),
		"…they are named apart: %s" % s2["text"])
	var enc := EncounterState.new()
	enc.add_creature(CreatureState.from_dict({"id": "a1", "name": "Teo Vey", "hp": 4, "hp_max": 4, "ac": 10, "is_player": false,
		"position": [2, 2], "ally": true}))
	enc.add_creature(CreatureState.from_dict({"id": "w1", "name": "Wolf 1", "hp": 11, "hp_max": 11, "ac": 13, "is_player": false,
		"position": [4, 4]}))
	enc.damage("a1", 10)
	enc.damage("w1", 30)
	enc.remove_creature("a1")
	enc.remove_creature("w1")
	var gone := CampaignSummary.build(enc.log.get_entries(), [])
	check(gone["defeated"] == PackedStringArray(["Wolf 1"]) and gone["allies_down"] == PackedStringArray(["Teo Vey"]),
		"an ally who died and was then removed from the map stays an ally, never a defeated foe (%s)" % gone["text"])
	var old_line := [{"t": 1.0, "type": "death", "text": "Teo Vey has died!", "data": {"id": "a1"}},
		{"t": 2.0, "type": "creature", "text": "Teo Vey removed", "data": {"id": "a1", "ally": true}}]
	check(CampaignSummary.build(old_line, [])["allies_down"] == PackedStringArray(["Teo Vey"]),
		"…also when only the removal line says so (a death logged before the line carried it)")


func _test_run_progress() -> void:
	section("a run: progress.json in progress, then cleared with its summary")
	_use_base("run")
	var dir := CampaignStore.create_campaign({"title": "R"})
	var ch := CampaignStore.add_chapter(dir, "One")
	var enc_dir := CampaignStore.add_encounter(dir, ch, "Ambush")
	_map_png(enc_dir.path_join("Ambush.jpg"), 320, 256, 0.0)
	var enc := _enc(dir, ch, enc_dir.get_file())
	var state := ConfigManager.load_encounter(enc_dir, "Ambush.jpg")
	var g := CreatureState.create("Goblin", 7)
	state.add_creature(g)
	check(CampaignRun.begin(dir, enc, "Ambush.jpg", state) == OK, "begin()")
	var p := _json(dir.path_join("progress.json"))
	var entry: Dictionary = p["encounters"][enc["id"]]
	check(p["current"] == enc["id"] and entry["status"] == "in_progress" and float(entry["started"]) > 1.7e9 and entry["map"] == "Ambush.jpg",
		"progress: current, in progress, the start time and map")
	var started := float(entry["started"])
	CampaignRun.begin(dir, enc, "Ambush.jpg", state)
	check(float(_json(dir.path_join("progress.json"))["encounters"][enc["id"]]["started"]) == started, "running it again keeps the first start time")
	state.damage(g.id, 7)
	var s := CampaignRun.summary(dir, enc)
	check(s["source"] == "memory" and s["defeated"] == PackedStringArray(["Goblin"]), "summary from the kept in-memory log")
	check(CampaignRun.end(dir, enc, {"status": "cleared", "summary": s["text"], "rounds": s["rounds"], "defeated": s["defeated"],
		"pcs_downed": s["pcs_downed"], "xp": 50}) == OK, "end()")
	p = _json(dir.path_join("progress.json"))
	entry = p["encounters"][enc["id"]]
	check(entry["status"] == "cleared" and entry["summary"] == "defeated: Goblin" and entry["defeated"] == ["Goblin"] and entry["xp"] == 50
		and float(entry["ended"]) >= started and p["current"] == "", "cleared: the summary, defeated, XP and the end time; no current encounter")
	check(CampaignRun.current.is_empty(), "the kept table state is released")
	ConfigManager.save_encounter(state)
	var from_file := CampaignRun.summary(dir, enc)
	check(from_file["source"] == "file" and from_file["defeated"] == PackedStringArray(["Goblin"]), "without the run in memory: config.json's log")


func _test_party_rows() -> void:
	section("the party's rows come from campaign.json's character ids")
	_use_base("party")
	var mira := CharacterStore.create({"name": "Mira", "sprite": "Elf_Cleric2.png", "classes": [{"id": "cleric", "level": 3}],
		"overrides": {"ac": 16, "hp_max": 21, "speed": null, "hp_bonus_per_level": 0}})
	var bran := CharacterStore.create({"name": "Bran", "sprite": ""})
	var gone := CharacterStore.create({"name": "Gone", "sprite": "Missing.png"})
	var res := CampaignRun.party_rows(PackedStringArray([mira["id"], bran["id"], gone["id"], "c_deadbeef"]), CharacterStore.list())
	var rows: Array = res["rows"]
	check(rows.size() == 1 and rows[0]["name"] == "Mira" and rows[0]["hp"] == 21 and rows[0]["ac"] == 16 and rows[0]["level"] == 3
		and str(rows[0]["token_path"]).ends_with("player_sprites/Elf_Cleric2.png") and res["ids"] == PackedStringArray([mira["id"]]),
		"a character with its sprite becomes a party row (name, HP, AC, level)")
	check((res["problems"] as PackedStringArray).size() == 3, "no sprite, a missing sprite and an unknown id are reported (%s)" % "; ".join(res["problems"]))
	var placed := CampaignRun.party_rows(PackedStringArray([mira["id"]]), CharacterStore.list(), {str(mira["id"]): [4, 9]})
	var merged := RosterMerge.merge([] as Array[CreatureState], [] as Array[Dictionary], placed["rows"])
	check(merged.size() == 1 and merged[0].position == Vector2i(4, 9) and merged[0].is_visible, "party_start places a new party creature")


func _test_rights() -> void:
	section("the rights gate: maps from owned books and packs never go to Google")
	var base := _use_base("rights")
	var dir := CampaignStore.create_campaign({"title": "R"})
	var ch := CampaignStore.add_chapter(dir, "One")
	var private_dir := CampaignStore.add_encounter(dir, ch, "Book map")
	var own_dir := CampaignStore.add_encounter(dir, ch, "My map", {"rights": "own"})
	var loose := dir.path_join(ch).path_join("03 Loose")
	DirAccess.make_dir_recursive_absolute(loose)
	check(CampaignStore.rights_of(private_dir.path_join("a.jpg")) == "third-party-private"
		and CampaignStore.upload_refusal(private_dir.path_join("a.jpg")).contains("never sent to Google"), "third-party-private: refused")
	check(CampaignStore.rights_of(own_dir.path_join("a.jpg")) == "own" and CampaignStore.upload_refusal(own_dir.path_join("a.jpg")) == "", "own: allowed")
	check(CampaignStore.rights_of(loose.path_join("a.jpg")) == "third-party-private", "a campaign map of unknown origin counts as private")
	check(CampaignStore.rights_of(base.path_join("map_library/Forest/a.jpg")) == "" and CampaignStore.upload_refusal(base.path_join("map_library/Forest/a.jpg")) == "",
		"library maps are not campaign maps")
	_map_png(private_dir.path_join("Book map.jpg"), 320, 256, 0.0)
	_map_png(own_dir.path_join("My map.jpg"), 320, 256, 0.0)
	var pipeline := VeoPipeline.new()
	pipeline.jobs_dir = sandbox_abs("rights_jobs")
	pipeline.project_root = base
	root.add_child(pipeline)
	var req := {"map_path": private_dir.path_join("Book map.jpg"), "category_dir": private_dir, "cols": 10, "rows": 8,
		"model": "no-such-model", "prompt": "x", "confirmed_cost_usd": 0.0}
	check(pipeline.start(req) == ERR_UNAUTHORIZED and pipeline.get_last_error().contains("never sent to Google") and not pipeline.is_busy(),
		"Veo refuses a third-party-private map before anything is sent")
	req["map_path"] = own_dir.path_join("My map.jpg")
	req["category_dir"] = own_dir
	check(pipeline.start(req) == ERR_INVALID_PARAMETER and not pipeline.get_last_error().contains("Google"),
		"an own map passes the gate (and stops at the next check: the unknown model)")
	for state in ["new", "prepared", "submitting"]:
		var job := {"version": VeoJobs.VERSION, "id": "job_" + state, "kind": "veo", "state": state, "created_unix": Time.get_unix_time_from_system(),
			"map_path": private_dir.path_join("Book map.jpg"), "map_file": "Book map.jpg", "category_dir": private_dir, "model": "x"}
		DirAccess.make_dir_recursive_absolute(VeoJobs.dir_of(pipeline.jobs_dir, str(job["id"])))
		VeoJobs.save(pipeline.jobs_dir, job)
		check(pipeline.resume("job_" + state) == ERR_UNAUTHORIZED and pipeline.get_last_error().contains("never sent to Google")
			and not pipeline.is_busy() and VeoJobs.load_job(pipeline.jobs_dir, "job_" + state)["state"] == state,
			"resume() of a job still to send (%s) for a private map is refused before anything is sent" % state)
	root.remove_child(pipeline)
	pipeline.free()


## V1's code next to the project (or DND_V1_ROOT); "" when absent.
func _v1_root() -> String:
	var v1_dir := OS.get_environment("DND_V1_ROOT")
	if v1_dir == "":
		v1_dir = ProjectSettings.globalize_path("res://").rstrip("/").get_base_dir()
	for f in ["main.py", "scanner.py", "launcher.py", "core/game_state.py"]:
		if not FileAccess.file_exists(v1_dir.path_join(f)):
			return ""
	return v1_dir


func _python(script: String, args: Array) -> Dictionary:
	var argv := PackedStringArray(["-B", ProjectSettings.globalize_path(script)])
	for a: Variant in args:
		argv.append(str(a))
	var out := []
	var code := OS.execute("python3", argv, out, true)
	var lines := str(out[0] if out.size() > 0 else "").strip_edges().split("\n")
	var parsed := JsonCodec.parse(lines[-1])
	if code != 0 or not parsed["ok"] or typeof(parsed["data"]) != TYPE_DICTIONARY:
		print("  v1 probe (exit %d): %s" % [code, str(out).left(600)])
		return {}
	return parsed["data"]


func _test_v1() -> void:
	section("V1's own scanner, loader, viewer save and launcher on campaign folders")
	var v1 := _v1_root()
	if v1 == "":
		skip("V1's code is not next to the project (set DND_V1_ROOT to V1's folder): its scanner and loader did not run")
		return
	var base := _use_base("v1")
	var src := sandbox_abs("v1_src")
	_map_png(src.path_join("01 Goblin Ambush (Gridded).jpg"), 640, 448, 32.0)
	_map_png(src.path_join("01 Goblin Ambush (Gridless).jpg"), 640, 448, 0.0)
	_map_png(src.path_join("01 Goblin Ambush (Player).jpg"), 640, 448, 0.0, 4)
	_map_png(src.path_join("02 Hideout.jpg"), 512, 384, 0.0, 6)
	var scan := CampaignImport.scan_folder(src)
	var dir := CampaignStore.create_campaign({"title": "Witchwood Road", "code": "WWR"})
	var g: Array = scan["groups"]
	for gr: Dictionary in g: # the import dialog's detection
		var source := CampaignImport.detection_source(gr)
		var cal := MapCalibration.detect_job(source["image"], source["px"], CampaignImport.hint_for(gr), sandbox_abs("grid_cache"))
		if cal.get("source") == "detected":
			gr["cal"] = cal
	var res := CampaignImport.run(dir, g, {"kind": "map-pack", "code": "WWR"})
	var enc_dir: String = res["encounters"][0]
	CampaignStore.update_encounter(enc_dir, {"creatures": [{"token": "Goblin.png", "name": "Goblin", "count": 2, "hp": 7, "ac": 15,
		"positions": [[3, 4], [5, 4]], "hidden": true}]})
	var s := CampaignScanner.scan(dir)
	var enc := CampaignScanner.encounters(s)[0]
	CampaignRun.prepare(enc)
	# a party creature linked to a character, as a run leaves it
	var st := ConfigManager.load_encounter(enc_dir, str(enc["map_file"]))
	var pc := CreatureState.create("Mira", 21)
	pc.is_player = true
	pc.token_path = base.path_join("player_sprites/Elf_Cleric2.png")
	pc.character_sheet = {"character_id": "c_12345678"}
	st.add_creature(pc)
	st.paint_walls([Vector2i(2, 2)], true)
	ConfigManager.save_encounter(st)
	var out := _python(PROBE, [v1, base, enc_dir])
	if not check(not out.is_empty(), "V1's scanner and loader ran on the sandbox"):
		return
	var folders: Dictionary = out["folders"]
	check(folders.has("campaigns") and not folders.has("_characters") and not folders.has("monster_tokens"),
		"V1 lists campaigns/ as one folder (its launcher's folder list)")
	var maps := {}
	for mp: Dictionary in folders["campaigns"]["maps"]:
		maps[mp["name"]] = mp
	check(maps.has("WWR 1.1 Goblin Ambush.jpg") and maps.has("WWR 1.1 Goblin Ambush (gridded).jpg") and maps.has("WWR 1.2 Hideout.jpg"),
		"every imported map is a V1 map (%s)" % ", ".join(maps.keys()))
	var main: Dictionary = maps.get("WWR 1.1 Goblin Ambush.jpg", {})
	check(main.get("w") == 20 and main.get("h") == 14 and main.get("scan_data_keys") == ["v2_grid"]
		and str(main.get("path")) == "campaigns/Witchwood Road/01 Chapter 1/01 Goblin Ambush/WWR 1.1 Goblin Ambush.jpg",
		"…with the detected grid as its size (%s)" % JSON.stringify(main))
	check(maps.has("WWR 1.1 Goblin Ambush.player.jpg") and maps["WWR 1.1 Goblin Ambush.player.jpg"]["w"] == 20
		and (folders["campaigns"]["tokens"] as Array).is_empty(), "the player version is a V1 map with the same grid; no image is taken for a token")
	var loaded: Dictionary = out["encounters"].get(enc_dir, {})
	var cs: Array = loaded.get("creatures", [])
	check(cs.size() == 3 and cs[0]["name"] == "Goblin 1" and cs[0]["is_visible"] == false and cs[0]["position"] == [3, 4]
		and cs[2]["is_player"] == true, "V1's loader (DNDApp._load_encounter) reads the prepared goblins (hidden, placed) and the PC")
	# V1's viewer save keeps encounter.json and V2's keys; its launcher rewrite keeps campaigns/config.json's maps
	var before_enc := read_text(enc_dir.path_join("encounter.json"))
	var saved := _python(CONFIG_PROBE, [v1, enc_dir, "[[2, 2], [9, 9]]"])
	var cfg := _json(enc_dir.path_join("config.json"))
	check(not saved.is_empty() and saved["creatures"] == 3 and read_text(enc_dir.path_join("encounter.json")) == before_enc
		and cfg.has("walls_by_map") and (cfg["creatures"][2]["character_sheet"] as Dictionary).get("character_id") == "c_12345678",
		"V1's viewer save: encounter.json untouched, walls_by_map and the character link kept")
	var lr := _python(CONFIG_PROBE, [v1, "--launcher", base, "campaigns", "WWR 1.1 Goblin Ambush.jpg"])
	var adv := _json(base.path_join("campaigns/config.json"))
	check(not lr.is_empty() and adv["maps"]["WWR 1.1 Goblin Ambush.jpg"]["scan_data"].has("v2_grid")
		and adv["maps"]["WWR 1.1 Goblin Ambush.jpg"]["w"] == 20 and Array(adv.keys()).all(func(k: String) -> bool:
			return k in ["maps", "tokens", "player_sprites", "creatures"]),
		"V1's launcher rewrites campaigns/config.json keeping the maps and their grids (keys: %s)" % ", ".join(adv.keys()))
	var again := _python(PROBE, [v1, base, enc_dir])
	check(not again.is_empty() and (again["encounters"][enc_dir]["creatures"] as Array).size() == 3,
		"…and V1's loader still reads them (its viewer then keeps only its own launcher rows: the checklist warns, Reset restores)")
