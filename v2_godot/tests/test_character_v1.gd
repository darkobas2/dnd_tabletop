extends "res://tests/lib/assertions.gd"

## Characters next to the classic app (V1): what a session played only in V1 left on a map comes back into the character
## (or is asked), never reverted; a character file that cannot be written blocks leaving and the next launch takes the
## map's values; V1's sheet dialog quirks (a class it cannot show, its 1 HP minimum); the DM's answers line by line with
## backups first; adoption from a V1 sheet the DM filled in; notes stay out of config.json.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const PROBE := "res://tests/io/v1_config_probe.py"
const FOREST_MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const CASTLE_MAP := "Castle/Keep - 20x14.jpg"
const COAST_MAP := "Coast/Cove - 20x14.jpg"
const READ_ONLY := 292 # 0444
const WRITABLE := 420 # 0644

var S: Node
var base := ""
var lib := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	S = root.get_node("Session")
	reset_sandbox()
	_test_v1_session()
	_test_conflicts()
	_test_unwritable_character()
	_test_v1_dialog_quirks()
	_test_answers_line_by_line()
	_test_adopt_v1_sheet()
	_test_v1_alongside()
	S.end_encounter(true)
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


## The frozen fixture with Castle and Coast copies of the Forest folder (same party, untouched), the party adopted.
## [param sheets]: sprite -> a V1 sheet the DM filled in on the Forest map before adopting.
func _setup(name: String, sheets: Dictionary = {}) -> void:
	S.end_encounter(true)
	base = Fixture.build(self, name, false)
	lib = base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	var cfg: Dictionary = JsonCodec.parse(read_text(lib.path_join("Forest/config.json")))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	for c: Dictionary in cfg["creatures"]:
		if str(c["token_path"]).ends_with("/Elf_Cleric.png"):
			c["hp"] = 20
			c["hp_max"] = 20
	var copy := cfg.duplicate(true)
	for c: Dictionary in cfg["creatures"]:
		var sprite := str(c["token_path"]).get_file()
		if sheets.has(sprite):
			c["character_sheet"] = sheets[sprite]
	ConfigManager.write_json_atomic(lib.path_join("Forest/config.json"), cfg)
	for map: String in [CASTLE_MAP, COAST_MAP]:
		ConfigManager.write_json_atomic(lib.path_join(map.get_base_dir()).path_join("config.json"), copy)
		copy_file(lib.path_join(FOREST_MAP), lib.path_join(map))
	CharacterStore.adopt_party(lib)


func _party() -> Array[Dictionary]:
	var scanner := AssetScanner.new(base)
	scanner.scan_all()
	var roster := AdventureRoster.new()
	roster.load(ConfigManager.load_adventure(lib), scanner, ConfigManager.load_encounter(lib.path_join("Forest")).creatures)
	return roster.launch_party()


func _launch(map_rel: String) -> EncounterState:
	S.start_encounter(lib.path_join(map_rel), Vector2i.ZERO, [], _party(), true)
	return S.encounter


func _close() -> void:
	check(S.flush_save() == OK and S.end_encounter() == OK, "saved and closed")


func _pc(sprite: String) -> CreatureState:
	for c: CreatureState in S.encounter.creatures:
		if c.token_path.get_file() == sprite:
			return c
	return null


func _rec(sprite: String) -> Dictionary:
	return CharacterStore.find_by_sprite(sprite, CharacterStore.list())


func _cfg_path(map_rel: String) -> String:
	return lib.path_join(map_rel.get_base_dir()).path_join("config.json")


## What V1 writes for [param sprite]'s creature on [param map_rel]: creature [param fields] (its viewer) and, with
## [param sheet_edits], the sheet rebuilt from V1's 11 keys without character_id (its sheet dialog).
func _v1_edit(map_rel: String, sprite: String, fields: Dictionary, sheet_edits: Variant = null) -> void:
	var path := _cfg_path(map_rel)
	var cfg: Dictionary = JsonCodec.parse(read_text(path))["data"]
	for c: Dictionary in cfg["creatures"]:
		if str(c["token_path"]).get_file() != sprite:
			continue
		for k: String in fields:
			c[k] = fields[k]
		if typeof(sheet_edits) == TYPE_DICTIONARY:
			var old: Dictionary = c["character_sheet"] if typeof(c["character_sheet"]) == TYPE_DICTIONARY else {}
			var sheet := {}
			for k in CharacterLink.V1_SHEET_KEYS:
				sheet[k] = (sheet_edits as Dictionary).get(k, old.get(k))
			c["character_sheet"] = sheet
	ConfigManager.write_json_atomic(path, cfg)


func _asked(character_id: String) -> Dictionary:
	var out := {}
	for p in S.pending_character_edits():
		if p["character_id"] == character_id:
			for ch: Dictionary in p["changes"]:
				out[ch["key"]] = ch
	return out


func _log_has(text: String) -> bool:
	return S.encounter.log.get_entries().any(func(e: Dictionary) -> bool: return str(e["text"]).contains(text))


func _test_v1_session() -> void:
	section("a session played only in V1: its HP and deaths go into the characters, not back")
	_setup("v1play")
	_launch(FOREST_MAP)
	var link: Dictionary = _rec("Artificer.png")["links"]["map_library/Forest"]
	check(link.has("state") and int(link["state"]["hp"]) == 20 and link["state"]["conditions"] == [],
		"the character remembers what the map showed of HP and lasting conditions")
	_close()
	_v1_edit(FOREST_MAP, "Artificer.png", {"hp": 3})
	_v1_edit(FOREST_MAP, "Elf_Cleric2.png", {"hp": 0, "conditions": ["Dead"]})
	_v1_edit(FOREST_MAP, "Elf_Cleric3.png", {"hp": 0, "conditions": ["Unconscious"], "death_saves": {"successes": 1, "failures": 2}})
	_launch(FOREST_MAP)
	var art := _pc("Artificer.png")
	var ec2 := _pc("Elf_Cleric2.png")
	var ec3 := _pc("Elf_Cleric3.png")
	check(art.hp == 3 and ec2.hp == 0 and ec2.is_dead() and ec3.hp == 0 and ec3.has_condition("Unconscious")
		and int(ec3.death_saves["failures"]) == 2, "the map keeps V1's results: 3 HP, dead, dying with 2 failed death saves")
	var ra := _rec("Artificer.png")
	var r2 := _rec("Elf_Cleric2.png")
	var r3 := _rec("Elf_Cleric3.png")
	check(int(ra["state"]["hp"]) == 3 and r2["state"]["conditions"] == ["Dead"] and int(r2["state"]["hp"]) == 0
		and r3["state"]["conditions"] == ["Unconscious"] and int(r3["state"]["death_saves"]["failures"]) == 2,
		"the characters take them: the map was the last place they were played")
	check(_asked(str(ra["id"])).is_empty() and _asked(str(r2["id"])).is_empty(), "nothing is asked for them")
	check(_log_has("Artificer: this map's values go into the character (HP: 20 → 3)"), "a log line says so")
	_close()
	_launch(CASTLE_MAP)
	check(_pc("Artificer.png").hp == 3 and _pc("Elf_Cleric2.png").is_dead(), "the next map starts from them")
	_close()


func _test_conflicts() -> void:
	section("the map changed in V1 after the character was played elsewhere: asked, never reverted")
	_setup("conflict")
	_launch(FOREST_MAP)
	_close()
	_launch(CASTLE_MAP)
	S.encounter.damage(_pc("Artificer.png").id, 5)
	_close()
	var rid := str(_rec("Artificer.png")["id"])
	check(int(_rec("Artificer.png")["state"]["hp"]) == 15 and _rec("Artificer.png")["state"]["from"] == "map_library/Castle",
		"played at the Castle: 15 HP")
	_v1_edit(FOREST_MAP, "Artificer.png", {"hp": 9})
	_launch(FOREST_MAP)
	var asked := _asked(rid)
	check(asked.has("hp") and int(asked["hp"]["table"]) == 9 and int(asked["hp"]["character"]) == 15
		and CharacterLink.describe(asked["hp"]) == "HP: 15 → 9", "asked: \"HP: 15 → 9\" (the character, then this map)")
	check(_pc("Artificer.png").hp == 9 and int(_rec("Artificer.png")["state"]["hp"]) == 15, "undecided: each keeps its value")
	S.encounter.damage(_pc("Artificer.png").id, 1)
	S.flush_save()
	check(int(_rec("Artificer.png")["state"]["hp"]) == 15, "play on this map does not overwrite the undecided HP")
	S.end_encounter()
	_launch(FOREST_MAP)
	check(_asked(rid).has("hp") and _pc("Artificer.png").hp == 8, "Decide later: asked again at the next launch (8 HP now)")
	check(S.resolve_character_choices({rid: {"hp": false}}) == OK and _pc("Artificer.png").hp == 15
		and int(_rec("Artificer.png")["state"]["hp"]) == 15, "Keep: this map gets the character's 15 HP")
	_close()
	_launch(FOREST_MAP)
	check(_asked(rid).is_empty() and _pc("Artificer.png").hp == 15, "settled: nothing asked")
	_close()
	# A map never opened in this app since the character exists, its creature hurt in V1: asked too.
	_v1_edit(COAST_MAP, "Elf_Cleric3.png", {"hp": 4})
	var id3 := str(_rec("Elf_Cleric3.png")["id"])
	_launch(COAST_MAP)
	var a3 := _asked(id3)
	check(a3.has("hp") and int(a3["hp"]["table"]) == 4 and _pc("Elf_Cleric3.png").hp == 4,
		"a map not opened here before: its hurt creature is asked about, not reset")
	check(S.resolve_character_choices({id3: {"hp": true}}) == OK and int(_rec("Elf_Cleric3.png")["state"]["hp"]) == 4
		and _rec("Elf_Cleric3.png")["state"]["from"] == "map_library/Coast", "Take over: the character has 4 HP from the Coast")
	check(_pc("Artificer.png").hp == 15, "untouched creatures there start from the characters")
	_close()


func _test_unwritable_character() -> void:
	section("a character file that cannot be written: leaving is held, the next launch takes the map's values")
	_setup("unwritable")
	var fails := []
	var on_fail := func(e: String) -> void: fails.append(e)
	S.character_sync_failed.connect(on_fail)
	_launch(FOREST_MAP)
	S.flush_save()
	var id3 := str(_rec("Elf_Cleric3.png")["id"])
	var path := CharacterStore.path_for(id3)
	FileAccess.set_unix_permissions(path, READ_ONLY)
	S.encounter.damage(_pc("Elf_Cleric3.png").id, 7)
	var err: Error = S.end_encounter()
	check(err == ERR_FILE_CANT_WRITE and S.encounter != null and str(S.last_error).contains("character file")
		and str(S.last_error).contains("read-only"), "end_encounter refuses: the map stays open, the error names the file")
	check(fails.size() == 1, "character_sync_failed was emitted once")
	var cfg_hp := -1
	for c: Dictionary in JsonCodec.parse(read_text(_cfg_path(FOREST_MAP)))["data"]["creatures"]:
		if str(c["token_path"]).ends_with("/Elf_Cleric3.png"):
			cfg_hp = int(c["hp"])
	check(cfg_hp == 13 and int(CharacterStore.load_record(id3)["data"]["state"]["hp"]) == 20 and RecoveryStore.list_for(S.encounter.folder).is_empty(),
		"the map was saved (13 HP); the character still says 20; no emergency copy of a saved map")
	var blocked := []
	var on_block := func(e: String) -> void: blocked.append(e)
	S.quit_blocked.connect(on_block)
	S.request_quit()
	S.quit_blocked.disconnect(on_block)
	check(blocked.size() == 1 and str(blocked[0]).contains("character file"), "closing the window is held the same way")
	check(S.end_encounter(true) == OK and S.encounter == null, "Discard closes the map")
	FileAccess.set_unix_permissions(path, WRITABLE)
	_launch(FOREST_MAP)
	check(_pc("Elf_Cleric3.png").hp == 13 and int(_rec("Elf_Cleric3.png")["state"]["hp"]) == 13 and _asked(id3).is_empty()
		and _log_has("Elf Cleric: this map's values go into the character (HP: 20 → 13)"),
		"the next launch keeps 13 HP and gives them to the character")
	S.character_sync_failed.disconnect(on_fail)
	_close()


func _test_v1_dialog_quirks() -> void:
	section("V1's sheet dialog: a class it cannot show, its 1 HP minimum")
	_setup("quirks")
	_launch(FOREST_MAP)
	var art := _pc("Artificer.png")
	check(art.character_sheet["character_class"] == "Artificer" and CharacterLink.v1_combo_fallback("character_class") == "Barbarian"
		and CharacterLink.v1_combo_fallback("race") == "Aasimar", "the mirror says Artificer; V1's combo falls back to Barbarian")
	S.encounter.damage(_pc("Elf_Cleric2.png").id, 20)
	_close()
	var aid := str(_rec("Artificer.png")["id"])
	_v1_edit(FOREST_MAP, "Artificer.png", {}, {"character_class": "Barbarian", "spell_slots_used": [1, 0, 0, 0, 0, 0, 0, 0, 0]})
	_v1_edit(FOREST_MAP, "Elf_Cleric2.png", {"hp": 1}, {"level": 1})
	_launch(FOREST_MAP)
	check(not _asked(aid).has("character_class") and _rec("Artificer.png")["classes"][0]["id"] == "artificer",
		"V1's Barbarian fallback is not a change: still an Artificer, nothing asked")
	check(_rec("Artificer.png")["state"]["slots_used"] == [1, 0, 0, 0, 0, 0, 0, 0, 0],
		"V1's slot edit is taken over although the custom class has no slot table")
	check(_pc("Artificer.png").character_sheet["character_class"] == "Artificer", "the map shows Artificer again")
	var a2 := _asked(str(_rec("Elf_Cleric2.png")["id"]))
	check(a2.has("hp") and a2["hp"]["kind"] == "ask" and _pc("Elf_Cleric2.png").hp == 1 and int(_rec("Elf_Cleric2.png")["state"]["hp"]) == 0,
		"0 → 1 HP after V1's dialog (its spin box minimum) is asked, never taken over unseen")
	var v1 := _v1_root()
	if v1 == "":
		skip("V1's code is not next to the project (set DND_V1_ROOT): its real sheet dialog on the Artificer did not run")
		_close()
		return
	S.resolve_character_choices({str(_rec("Elf_Cleric2.png")["id"]): {"hp": false}})
	_close()
	var edits := sandbox_abs("v1_edits.json")
	write_text(edits, JSON.stringify({"spell_slots_used": [0, 1, 0, 0, 0, 0, 0, 0, 0]}))
	var out := []
	var code := OS.execute("python3", ["-B", ProjectSettings.globalize_path(PROBE), v1, "--sheet-dialog", lib.path_join("Forest"),
		art.id, "@" + edits], out, true)
	var sheet: Variant = JsonCodec.parse(str(out[0]).strip_edges().split("\n")[-1])["data"].get("sheets", {}).get(art.id) if code == 0 else null
	check(typeof(sheet) == TYPE_DICTIONARY and (sheet as Dictionary).get("character_class") == "Barbarian", "V1's real dialog saved Barbarian")
	_launch(FOREST_MAP)
	check(not _asked(aid).has("character_class") and _rec("Artificer.png")["classes"][0]["id"] == "artificer"
		and _rec("Artificer.png")["state"]["slots_used"] == [0, 1, 0, 0, 0, 0, 0, 0, 0], "…and the Artificer stays one, with V1's slots")
	_close()


func _test_answers_line_by_line() -> void:
	section("the DM answers line by line; backups come first")
	_setup("answers")
	_launch(FOREST_MAP)
	_close()
	var r2 := _rec("Elf_Cleric2.png")
	var id2 := str(r2["id"])
	_v1_edit(FOREST_MAP, "Elf_Cleric2.png", {"ac": 17}, {"level": 4, "backstory": "Raised by wood elves", "equipment": "Mace"})
	var cfg_backups := ConfigManager.list_backups(_cfg_path(FOREST_MAP)).size()
	var rec_backups := ConfigManager.list_backups(CharacterStore.path_for(id2)).size()
	_launch(FOREST_MAP)
	var asked := _asked(id2)
	check(asked.has("level") and asked.has("ac") and not asked.has("backstory") and _rec("Elf_Cleric2.png")["backstory"] == "Raised by wood elves"
		and _rec("Elf_Cleric2.png")["equipment"] == "Mace", "level and AC are asked; V1's backstory and equipment are taken over")
	check(S.resolve_character_choices({id2: {"level": true}}) == OK, "answer one line")
	var r := _rec("Elf_Cleric2.png")
	check(CharacterModel.new(r).total_level() == 4 and int(r["overrides"]["ac"]) == 12 and _asked(id2).keys() == ["ac"]
		and _pc("Elf_Cleric2.png").ac == 17, "the level goes into the character; the AC stays undecided on the map (17)")
	check(ConfigManager.list_backups(CharacterStore.path_for(id2)).size() == rec_backups + 1
		and ConfigManager.list_backups(_cfg_path(FOREST_MAP)).size() == cfg_backups, "the character file was backed up first")
	check(S.resolve_character_choices({id2: {"ac": false}}) == OK and _pc("Elf_Cleric2.png").ac == 12 and _asked(id2).is_empty(),
		"Keep: the map gets the character's AC 12")
	check(ConfigManager.list_backups(_cfg_path(FOREST_MAP)).size() == cfg_backups + 1, "config.json was backed up before")
	_close()


## V1's own code next to the project (or DND_V1_ROOT); "" when absent.
func _v1_root() -> String:
	var v1_dir := OS.get_environment("DND_V1_ROOT")
	if v1_dir == "":
		v1_dir = ProjectSettings.globalize_path("res://").rstrip("/").get_base_dir()
	for f in ["main.py", "viewer/viewer_2d.py", "core/game_state.py", "ui/widgets/character_sheet.py"]:
		if not FileAccess.file_exists(v1_dir.path_join(f)):
			return ""
	return v1_dir


func _test_adopt_v1_sheet() -> void:
	section("adopting a party member the DM already gave a V1 sheet; Keep after that")
	var sheet := {"race": "Elf (Wood)", "character_class": "Cleric", "level": 5,
		"ability_scores": {"STR": 10, "DEX": 14, "CON": 14, "INT": 10, "WIS": 18, "CHA": 12},
		"skill_proficiencies": ["Insight", "Medicine"], "save_proficiencies": ["WIS", "CHA"],
		"spell_slots_used": [1, 0, 0, 0, 0, 0, 0, 0, 0], "hit_dice_used": 2, "features": "Disciple of Life",
		"equipment": "Mace, chain mail", "backstory": "Raised by wood elves; long story"}
	var art_sheet := sheet.duplicate(true)
	art_sheet["character_class"] = "Barbarian"
	art_sheet["race"] = "Human"
	var untouched := {"race": "Human", "character_class": "Fighter", "level": 2,
		"ability_scores": {"STR": 10, "DEX": 10, "CON": 10, "INT": 10, "WIS": 10, "CHA": 10}, "skill_proficiencies": [],
		"save_proficiencies": [], "spell_slots_used": [0, 0, 0, 0, 0, 0, 0, 0, 0], "hit_dice_used": 0, "features": "",
		"equipment": "Rope", "backstory": ""}
	_setup("adopt_sheet", {"Elf_Cleric2.png": sheet, "Artificer.png": art_sheet, "Elf_Cleric3.png": untouched})
	var r := _rec("Elf_Cleric2.png")
	var m := CharacterModel.new(r)
	check(r["species"]["id"] == "elf" and r["species"]["lineage"] == "wood-elf" and m.primary_class() == "cleric" and m.total_level() == 5
		and m.ability_score("WIS") == 18 and m.ability_score("DEX") == 14, "race, class, level and scores come from the V1 sheet")
	check(r["proficiencies"]["skills"] == ["insight", "medicine"] and r["equipment"] == "Mace, chain mail"
		and r["backstory"] == "Raised by wood elves; long story" and r["features_text"] == "Disciple of Life"
		and r["state"]["slots_used"] == [1, 0, 0, 0, 0, 0, 0, 0, 0] and r["notes"] == "", "skills, texts and used slots too (notes stay empty)")
	check(_rec("Artificer.png")["classes"][0]["id"] == "artificer" and _rec("Artificer.png")["species"]["id"] == "human",
		"a V1 sheet showing V1's Barbarian fallback leaves the Artificer one (its Human is taken)")
	var m3 := CharacterModel.new(_rec("Elf_Cleric3.png"))
	check(_rec("Elf_Cleric3.png")["species"]["id"] == "elf" and m3.primary_class() == "cleric" and m3.total_level() == 2
		and _rec("Elf_Cleric3.png")["equipment"] == "Rope", "V1's untouched Human Fighter does not replace the sprite's Elf Cleric")
	_launch(FOREST_MAP)
	var id2 := str(r["id"])
	check(not _asked(id2).has("level") and not _asked(id2).has("ability_scores") and _pc("Elf_Cleric2.png").character_sheet["level"] == 5,
		"the first launch asks nothing about the sheet: it is the character's now")
	_close()
	_v1_edit(FOREST_MAP, "Elf_Cleric2.png", {}, {"level": 7, "equipment": "Mace, shield"})
	var backups := ConfigManager.list_backups(_cfg_path(FOREST_MAP)).size()
	_launch(FOREST_MAP)
	check(_asked(id2).keys() == ["level"] and _rec("Elf_Cleric2.png")["equipment"] == "Mace, shield",
		"V1's level 7 is asked; its equipment is taken over")
	check(S.resolve_character_edits(false) == OK and S.flush_save() == OK, "Keep all characters")
	var saved: Dictionary = {}
	for c: Dictionary in JsonCodec.parse(read_text(_cfg_path(FOREST_MAP)))["data"]["creatures"]:
		if str(c["token_path"]).ends_with("/Elf_Cleric2.png"):
			saved = c["character_sheet"]
	check(int(saved["level"]) == 5 and int(saved["ability_scores"]["WIS"]) == 18 and saved["backstory"] == "Raised by wood elves; long story"
		and saved["equipment"] == "Mace, shield", "the map shows the character again: level 5, WIS 18, V1's texts kept")
	check(ConfigManager.list_backups(_cfg_path(FOREST_MAP)).size() == backups + 1, "config.json was backed up before")
	_close()


func _test_v1_alongside() -> void:
	section("the classic app running at the same time: its HP reaches the character, its sheet edit is still asked")
	_setup("alongside")
	_launch(FOREST_MAP)
	S.flush_save()
	var id2 := str(_rec("Elf_Cleric2.png")["id"])
	var path := _cfg_path(FOREST_MAP)
	var cfg: Dictionary = JsonCodec.parse(read_text(path))["data"]
	for c: Dictionary in cfg["creatures"]:
		if str(c["token_path"]).ends_with("/Elf_Cleric2.png"):
			c["hp"] = 6
			var sheet := {}
			for k in CharacterLink.V1_SHEET_KEYS:
				sheet[k] = (c["character_sheet"] as Dictionary).get(k)
			sheet["level"] = 3
			c["character_sheet"] = sheet
	write_text(path, JSON.stringify(cfg, "    "))
	S.check_external_now()
	check(_pc("Elf_Cleric2.png").hp == 6 and int(_rec("Elf_Cleric2.png")["state"]["hp"]) == 6,
		"V1's HP change is pulled in and reaches the character while both apps run")
	_close()
	_launch(FOREST_MAP)
	check(_asked(id2).has("level") and not _asked(id2).has("hp") and _pc("Elf_Cleric2.png").hp == 6,
		"its sheet edit (level 3) is asked at the next launch; the HP stays 6")
	_close()
