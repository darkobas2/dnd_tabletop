extends "res://tests/lib/assertions.gd"

## The character store (BASE/_characters/<id>/character.json): lossless atomic writes, format versions, protection of
## unreadable files, the .gitignore guard; records and their basics; adoption of the party rows (the frozen fixture and
## a copy of the live map_library/config.json); creature matching and the roster merge of character rows.
## Session links, carry-over and V1's edits: test_character_sync.gd.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const ID_RX := "^c_[0-9a-f]{8}$"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	_test_store()
	_test_lossless()
	_test_protection()
	_test_privacy()
	_test_basics()
	_test_adoption()
	_test_adoption_live_rows()
	_test_match()
	_test_roster_merge()
	_test_mirror()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _use_base(name: String) -> String:
	var base := sandbox_abs(name)
	DirAccess.make_dir_recursive_absolute(base)
	ConfigManager.base_dir_override = base
	return base


func _test_store() -> void:
	section("store: create, list, load, modify")
	ConfigManager.base_dir_override = ""
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV):
		check(not CharacterStore.is_enabled() and CharacterStore.list().is_empty() and CharacterStore.create({"name": "x"}).is_empty(),
			"while the test run protects the asset tree, the DM's real character store is neither read nor written")
	var base := _use_base("store")
	check(CharacterStore.is_enabled() and CharacterStore.list().is_empty(), "a redirected base: enabled, no characters yet")
	var rec := CharacterStore.create({"name": "Mira", "player": "Ana", "ruleset": "srd-5.1", "sprite": "Elf_Cleric2.png"})
	var id := str(rec.get("id", ""))
	var path := base.path_join("_characters").path_join(id).path_join("character.json")
	check(RegEx.create_from_string(ID_RX).search(id) != null, "a random id c_ + 8 hex digits (%s)" % id)
	check(FileAccess.file_exists(path) and CharacterStore.path_for(id) == path, "written to BASE/_characters/<id>/character.json")
	var text := read_text(path)
	check(text.begins_with("{\n    \"format\": \"v2-character/1\",\n    \"rev\": 1,\n    \"id\": \"%s\"" % id),
		"Python-style JSON (indent 4) that starts with the format, rev 1 and the id")
	check(rec["ruleset"] == "srd-5.1" and rec["name"] == "Mira" and rec["player"] == "Ana", "the ruleset is stored per character")
	for k in ["species", "background", "abilities", "advancement", "classes", "level_log", "proficiencies", "feats", "spells",
			"overrides", "equipment", "features_text", "notes", "player_notes", "state", "sprite_aliases"]:
		if not check(rec.has(k), "the record has the §5.2 key %s" % k):
			break
	check(not (rec["proficiencies"] as Dictionary).has("saves"), "no saves list: the first class's saving throws apply")
	var loaded := CharacterStore.load_record(id)
	check(loaded["ok"] and not loaded["read_only"], "load_record reads it back")
	check_eq(loaded["data"], rec, "the round trip is exact")
	var other := CharacterStore.create({"name": "aldo"})
	var listed := CharacterStore.list()
	check(listed.size() == 2 and listed[0]["name"] == "aldo" and listed[1]["name"] == "Mira", "list() sorts by name (case-insensitive)")
	check(CharacterStore.create({"id": id}).is_empty() and CharacterStore.last_error.contains("already exists"), "an existing id is never overwritten by create")
	var mtime := FileAccess.get_modified_time(path)
	check(CharacterStore.modify(id, func(r: Dictionary) -> Dictionary: return r) == OK and read_text(path) == text
		and FileAccess.get_modified_time(path) == mtime, "an unchanged record is not written (rev stays)")
	check(CharacterStore.update(id, {"player": "Ana B.", "notes": null}) == OK, "update() patches top-level keys")
	var after: Dictionary = CharacterStore.load_record(id)["data"]
	check(int(after["rev"]) == 2 and after["player"] == "Ana B." and not after.has("notes"), "rev + 1, null removes a key")
	check(CharacterStore.update_state(id, {"hp": 9, "hp_temp": 3}, "map_library/Forest") == OK, "update_state() merges into state")
	var st: Dictionary = CharacterStore.load_record(id)["data"]["state"]
	check(int(st["hp"]) == 9 and int(st["hp_temp"]) == 3 and st["from"] == "map_library/Forest" and str(st["updated"]).ends_with("Z")
		and (st as Dictionary).has("slots_used"), "…stamped with the table and a UTC time; the other state keys stay")
	check(CharacterStore.modify("c_00000000", func(r: Dictionary) -> Dictionary: return r) == ERR_FILE_NOT_FOUND, "modify() of a missing character: ERR_FILE_NOT_FOUND")
	check(CharacterStore.load_record("../../etc").get("ok") == false and CharacterStore.create({"id": "../x"}).is_empty(),
		"ids that are not plain folder names are refused")
	check(CharacterStore.backup(id) == OK and ConfigManager.list_backups(path).size() == 1, "backup() keeps a rolling character.json.bak-<unix>")
	var leftovers := Array(DirAccess.get_files_at(path.get_base_dir())).filter(func(f: String) -> bool: return f.ends_with(".tmp"))
	check(leftovers.is_empty(), "atomic writes leave no temp files")
	check_eq(CharacterStore.find_by_sprite("Elf_Cleric2.png", CharacterStore.list())["id"], id, "find_by_sprite() by the current sprite")
	CharacterStore.update(other["id"], {"sprite": "pc_aldo_1234.png", "sprite_aliases": ["Human_Fighter.png"]})
	check_eq(CharacterStore.find_by_sprite("Human_Fighter.png", CharacterStore.list())["id"], other["id"], "…and by an earlier sprite")
	check(CharacterStore.find_by_sprite("Nobody.png", CharacterStore.list()).is_empty(), "…{} for an unknown sprite")


func _test_lossless() -> void:
	section("store: unknown keys and number literals survive")
	var base := _use_base("lossless")
	var id := "c_0badf00d"
	var path := base.path_join("_characters/%s/character.json" % id)
	var custom := "    \"homebrew\": {\n        \"ratio\": 0.1,\n        \"tiny\": 1e-07,\n        \"huge\": 123456789012345678901234567890,\n        \"tags\": [\n            \"x\"\n        ]\n    },"
	write_text(path, "{\n    \"format\": \"v2-character/1\",\n    \"rev\": 7,\n    \"id\": \"%s\",\n    \"name\": \"Kara\",\n%s\n    \"state\": {\n        \"hp\": 12,\n        \"mystery\": true,\n        \"speed_mult\": 1.10\n    }\n}" % [id, custom])
	check(CharacterStore.update_state(id, {"hp": 5}) == OK, "update_state on a hand-written file")
	var text := read_text(path)
	check(text.contains(custom), "an unknown block keeps its exact text (0.1, 1e-07 and a 30-digit integer)")
	check(text.contains("\"speed_mult\": 1.10") and text.contains("\"mystery\": true"), "unknown state keys keep their literal text")
	var r: Dictionary = CharacterStore.load_record(id)["data"]
	check(int(r["rev"]) == 8 and int(r["state"]["hp"]) == 5 and r["name"] == "Kara", "rev 7 -> 8, the change is there")


func _test_protection() -> void:
	section("store: unreadable, newer and foreign files are never written")
	var base := _use_base("protect")
	var bad := base.path_join("_characters/c_deadbeef/character.json")
	write_text(bad, "{\"format\": \"v2-character/1\", \"name\": ")
	var good := CharacterStore.create({"name": "Fine"})
	var listed := CharacterStore.list()
	check(listed.size() == 1 and listed[0]["id"] == good["id"] and CharacterStore.last_errors.size() == 1,
		"list() skips an unreadable file and reports it")
	check(CharacterStore.modify("c_deadbeef", func(r: Dictionary) -> Dictionary: return r) == ERR_FILE_CORRUPT
		and read_text(bad) == "{\"format\": \"v2-character/1\", \"name\": ", "modify() refuses it and leaves the bytes alone")
	check(Array(DirAccess.get_files_at(bad.get_base_dir())).any(func(f: String) -> bool: return f.begins_with("character.json.corrupt-")),
		"a .corrupt-<unix> copy was kept")
	var newer := base.path_join("_characters/c_0000aaaa/character.json")
	var newer_text := "{\n    \"format\": \"v2-character/2\",\n    \"rev\": 3,\n    \"name\": \"Future\"\n}"
	write_text(newer, newer_text)
	var lr := CharacterStore.load_record("c_0000aaaa")
	check(lr["ok"] and lr["read_only"], "a newer format is read, marked read-only")
	check(CharacterStore.update("c_0000aaaa", {"name": "x"}) == ERR_UNAVAILABLE and read_text(newer) == newer_text,
		"…and never written")
	write_text(base.path_join("_characters/c_0000bbbb/character.json"), "{\"format\": \"something-else/1\"}")
	check(CharacterStore.update("c_0000bbbb", {"name": "x"}) == ERR_FILE_UNRECOGNIZED, "a foreign file: ERR_FILE_UNRECOGNIZED")
	check(CharacterStore.list().size() == 2, "list(): the readable characters only (the newer one included)")


func _test_privacy() -> void:
	section("store: never writes into a public checkout that does not ignore _characters/")
	var base := _use_base("privacy")
	DirAccess.make_dir_recursive_absolute(base.path_join(".git"))
	write_text(base.path_join(".gitignore"), "__pycache__/\ncampaigns/\n")
	check(CharacterStore.create({"name": "Leak"}).is_empty() and CharacterStore.last_error.contains(".gitignore")
		and not DirAccess.dir_exists_absolute(base.path_join("_characters")), "no .gitignore rule: nothing is written")
	write_text(base.path_join(".gitignore"), "__pycache__/\n# private\n/_characters/\n")
	check(not CharacterStore.create({"name": "Safe"}).is_empty(), "with /_characters/ ignored the write goes ahead")
	write_text(base.path_join(".gitignore"), "_characters\n")
	check(CharacterStore.privacy_error() == "", "\"_characters\" counts too")


func _test_basics() -> void:
	section("records: the basics the launcher edits")
	var db := RulesDB.load_ruleset("srd-5.2.1", "-")
	var rec := CharacterRecord.create("c_11112222", {"name": "Vex", "sprite": "Elf_Cleric2.png",
		"species": {"id": "elf", "lineage": "wood-elf"}, "classes": [{"id": "cleric", "subclass": "life-domain", "level": 3}]})
	var b := CharacterRecord.basics(rec, CharacterModel.new(rec, db))
	check(b["class"] == "cleric" and b["level"] == 3 and not b["level_locked"] and b["species"] == "elf" and b["lineage"] == "wood-elf"
		and b["hp_max"] == -1 and b["ac"] == -1, "basics(): class, level, species; -1 = from the rules")
	var out := CharacterRecord.with_basics(rec, {"name": " Vex the Bold ", "sprite": "pc_vex_1111.png", "class": "cleric", "level": 5,
		"species": "dwarf", "hp_max": 31, "ac": -1})
	check(out["name"] == "Vex the Bold" and out["sprite"] == "pc_vex_1111.png" and out["sprite_aliases"] == ["Elf_Cleric2.png"],
		"a new sprite moves the old one to sprite_aliases")
	check(out["classes"] == [{"id": "cleric", "subclass": "life-domain", "level": 5}], "the level changes, the subclass stays with its class")
	check(out["species"] == {"id": "dwarf", "lineage": ""} and out["overrides"]["hp_max"] == 31 and out["overrides"]["ac"] == null,
		"a new species drops the lineage; HP entered, AC from the rules")
	var back := CharacterRecord.with_basics(out, {"sprite": "Elf_Cleric2.png", "class": "wizard"})
	check(back["sprite_aliases"] == ["pc_vex_1111.png"] and back["classes"][0]["subclass"] == "", "switching back swaps the alias; a new class drops the subclass")
	var logged := rec.duplicate(true)
	logged["level_log"] = [{"n": 1, "class": "cleric", "hp": {"method": "max"}}]
	check(CharacterRecord.basics(logged, CharacterModel.new(logged, db))["level_locked"]
		and CharacterRecord.with_basics(logged, {"level": 9})["classes"] == logged["classes"], "a level log decides the level: not edited here")
	check(CharacterRecord.version_of({}) == 1 and CharacterRecord.version_of({"format": "v2-character/3"}) == 3
		and CharacterRecord.version_of({"format": "x"}) == -1, "format versions")
	check(CharacterRecord.slug("Elf (Wood)") == "elf-wood" and CharacterRecord.slug(" Half-Elf ") == "half-elf"
		and CharacterRecord.display_name("half-elf") == "Half-Elf", "slugs and display names")


func _test_adoption() -> void:
	section("adopt the party: one character per party row (frozen fixture)")
	var base := Fixture.build(self, "adopt", false)
	ConfigManager.base_dir_override = base
	var lib := base.path_join("map_library")
	var adv_before := read_text(lib.path_join("config.json"))
	var forest_before := read_text(lib.path_join("Forest/config.json"))
	var rows := CharacterStore.adoptable_rows(lib, CharacterStore.list())
	check(rows.size() == 5, "5 party rows to adopt (%d)" % rows.size())
	var res := CharacterStore.adopt_party(lib)
	var made: Array = res["created"]
	check(res["error"] == "" and made.size() == 5, "5 characters created")
	var by_sprite := {}
	var ids := {}
	for r: Dictionary in made:
		by_sprite[r["sprite"]] = r
		ids[r["id"]] = true
	check(ids.size() == 5 and ids.keys().all(func(i: String) -> bool: return RegEx.create_from_string(ID_RX).search(i) != null),
		"5 distinct random ids")
	var elves := ["Elf_Cleric.png", "Elf_Cleric2.png", "Elf_Cleric3.png"]
	check(elves.all(func(f: String) -> bool: return by_sprite.has(f) and by_sprite[f]["name"] == "Elf Cleric"),
		"the three \"Elf Cleric\" rows are three characters, one per sprite file")
	var elf: Dictionary = by_sprite["Elf_Cleric2.png"]
	check(elf["classes"] == [{"id": "cleric", "subclass": "", "level": 1}] and elf["species"]["id"] == "elf"
		and elf["overrides"]["hp_max"] == 20 and elf["overrides"]["ac"] == 12 and elf["state"]["hp"] == 20
		and elf["ruleset"] == "srd-5.2.1" and elf["state"]["updated"] == "", "name, level, HP and AC copied; class and species from the file name")
	check(by_sprite["Artificer.png"]["classes"][0]["id"] == "artificer" and by_sprite["Aasimar_Cleric.png"]["species"]["id"] == "aasimar",
		"names outside the SRD become custom ids (Artificer, Aasimar)")
	check_eq(elf["links"], {"*": {"fields": {"name": "Elf Cleric", "hp_max": 20, "ac": 12, "speed": 30, "initiative_modifier": 0}}},
		"what the row gave every table is remembered: a table whose creature differs was edited there")
	var model := CharacterModel.new(elf)
	check(model.total_level() == 1 and model.hp_max() == 20 and model.armor_class() == 12, "the rules engine reads the adopted record")
	check(read_text(lib.path_join("config.json")) == adv_before and read_text(lib.path_join("Forest/config.json")) == forest_before,
		"adoption writes no config.json")
	check(CharacterStore.adopt_party(lib)["created"].is_empty(), "adopting again creates nothing")
	CharacterStore.update(elf["id"], {"name": "Lia"})
	check(CharacterStore.list().filter(func(r: Dictionary) -> bool: return r["name"] == "Elf Cleric").size() == 2,
		"each one is renamed on its own")


func _test_adoption_live_rows() -> void:
	section("adopt the party: a copy of the live map_library/config.json")
	var live := world_file("map_library/config.json")
	if not FileAccess.file_exists(live):
		skip("no map_library/config.json next to the project")
		return
	var base := _use_base("adopt_live")
	var lib := base.path_join("map_library")
	copy_file(live, lib.path_join("config.json"))
	var sprites: Variant = JsonCodec.parse(read_text(live))["data"].get("player_sprites")
	var enabled := {}
	if typeof(sprites) == TYPE_DICTIONARY:
		for f: Variant in sprites:
			if typeof(sprites[f]) == TYPE_DICTIONARY and Coerce.to_bool(sprites[f].get("enabled"), true):
				enabled[str(f)] = sprites[f]
	var made: Array = CharacterStore.adopt_party(lib)["created"]
	check(made.size() == enabled.size(), "one character per enabled party row (%d)" % enabled.size())
	var ok := true
	for r: Dictionary in made:
		var row: Dictionary = enabled.get(r["sprite"], {})
		var name := Coerce.to_str(row.get("name"), "")
		ok = ok and not row.is_empty() and r["name"] == (name if name != "" else NameUtils.extract_creature_name(r["sprite"])) \
			and int(r["classes"][0]["level"]) == clampi(Coerce.to_int(row.get("level"), 1), 1, 20) \
			and int(r["overrides"]["hp_max"]) == maxi(1, Coerce.to_int(row.get("hp"), 20)) \
			and int(r["overrides"]["ac"]) == clampi(Coerce.to_int(row.get("ac"), 10), 0, 30)
	check(ok, "every character carries its row's name, level, HP and AC")
	var elves := made.filter(func(r: Dictionary) -> bool: return str(r["sprite"]).begins_with("Elf_Cleric"))
	if elves.size() >= 2:
		var distinct := {}
		for r: Dictionary in elves:
			distinct[r["id"]] = r["sprite"]
		check(distinct.size() == elves.size(), "the %d Elf Cleric rows are %d distinct characters" % [elves.size(), distinct.size()])


func _creature(name: String, sprite: String, is_player: bool = true, sheet: Variant = null) -> CreatureState:
	var c := CreatureState.create(name, 20)
	c.is_player = is_player
	c.token_path = "/somewhere/player_sprites/" + sprite
	c.character_sheet = sheet
	return c


func _test_match() -> void:
	section("which creature is which character")
	var a := {"id": "c_aaaaaaaa", "sprite": "pc_a.png", "sprite_aliases": ["Old_A.png"]}
	var b := {"id": "c_bbbbbbbb", "sprite": "Old_A.png", "sprite_aliases": []}
	var c := {"id": "c_cccccccc", "sprite": "C.png", "sprite_aliases": []}
	var recs: Array[Dictionary] = [a, b, c]
	var by_id := _creature("Renamed", "Whatever.png", false, {"character_id": "c_aaaaaaaa"})
	var dup := _creature("Copy", "pc_a.png", true, {"character_id": "c_aaaaaaaa"})
	var old := _creature("Old art", "Old_A.png")
	var cc := _creature("C", "C.png", true, {"character_id": "c_99999999"})
	var npc := _creature("Statue", "C.png", false)
	var m := CharacterLink.match([by_id, dup, old, cc, npc] as Array[CreatureState], recs)
	check(m.get(by_id.id) == "c_aaaaaaaa", "the sheet's character_id wins over token and is_player")
	check(not m.has(dup.id), "a second creature naming the same character stays unlinked")
	check(m.get(old.id) == "c_bbbbbbbb", "a sprite that is another character's current sprite goes to that character, not to the alias")
	check(m.get(cc.id) == "c_cccccccc", "a sheet naming an unknown character is found again by its sprite")
	check(not m.has(npc.id), "a non-player creature is never taken by its sprite")
	var only_alias := _creature("Old", "Old_A.png")
	check(CharacterLink.match([only_alias] as Array[CreatureState], [a] as Array[Dictionary]).get(only_alias.id) == "c_aaaaaaaa",
		"an earlier sprite finds the character")


func _test_roster_merge() -> void:
	section("roster merge: party rows of characters")
	var linked := _creature("Mira", "Elf_Cleric2.png", true, {"character_id": "c_aaaaaaaa"})
	var plain := _creature("Elf Cleric", "Elf_Cleric3.png")
	var gob := _creature("Goblin", "Goblin.png", false)
	var saved: Array[CreatureState] = [gob, linked, plain]
	var rec := CharacterRecord.create("c_aaaaaaaa", {"name": "Mira", "sprite": "pc_mira_aaaa.png", "sprite_aliases": ["Elf_Cleric2.png"],
		"classes": [{"id": "cleric", "subclass": "", "level": 3}], "overrides": {"ac": 16, "hp_max": 24}})
	var rec2 := CharacterRecord.create("c_bbbbbbbb", {"name": "Bo", "sprite": "Human_Fighter.png",
		"classes": [{"id": "fighter", "subclass": "", "level": 2}]})
	var recs: Array[Dictionary] = [rec, rec2]
	var party: Array[Dictionary] = [
		{"token_path": "/lib/player_sprites/pc_mira_aaaa.png", "enabled": true, "name": "row name", "hp": 20, "ac": 12, "level": 1},
		{"token_path": "/lib/player_sprites/Elf_Cleric2.png", "enabled": true, "name": "old row", "hp": 20, "ac": 12, "level": 1},
		{"token_path": "/lib/player_sprites/Human_Fighter.png", "enabled": true, "name": "", "hp": 20, "ac": 12, "level": 1},
		{"token_path": "/somewhere/player_sprites/Elf_Cleric3.png", "enabled": true, "name": "Elf Cleric", "hp": 20, "ac": 12},
	]
	var rows := CharacterSync.party_rows(party, saved, recs)
	check(rows.size() == 3, "a second row of the same character (its old sprite) is dropped")
	check(rows[0]["character_id"] == "c_aaaaaaaa" and rows[0]["creature_id"] == linked.id and rows[0]["name"] == "Mira"
		and rows[0]["ac"] == 16 and rows[0]["hp"] == 24 and rows[0]["level"] == 3, "a character row: id, its creature here, name, AC, HP, level")
	check(rows[1]["character_id"] == "c_bbbbbbbb" and rows[1]["creature_id"] == "" and rows[1]["character_sheet"] == {"character_id": "c_bbbbbbbb"},
		"a character without a creature here: a sheet naming it for the new one")
	check(not rows[2].has("character_id"), "a row without a character is unchanged")
	var monsters: Array[Dictionary] = [{"token_path": linked.token_path, "count": 2, "name": "Thief"}]
	var merged := RosterMerge.merge(saved, monsters, rows)
	check(merged.slice(0, 3) == [gob, linked, plain], "the saved creatures stay in saved order")
	var fresh := merged.slice(3)
	check(fresh.size() == 3, "new: 2 thieves (the character's creature is not theirs to take) and Bo (%d)" % fresh.size())
	var bo: CreatureState = fresh.filter(func(x: CreatureState) -> bool: return x.name == "Bo")[0] if fresh.any(func(x: CreatureState) -> bool: return x.name == "Bo") else null
	check(bo != null and bo.is_player and bo.hp_max == CharacterModel.new(rec2).hp_max() and CharacterLink.sheet_id(bo) == "c_bbbbbbbb",
		"Bo's new creature: the character's HP, a sheet naming the character")
	check(not fresh.any(func(x: CreatureState) -> bool: return x.token_path.get_file() == "Elf_Cleric3.png"),
		"a plain party row still reuses its saved creature by token")
	var again := RosterMerge.merge([gob, linked, plain] as Array[CreatureState], [] as Array[Dictionary], rows.slice(0, 1) as Array[Dictionary], false)
	check(again == [linked], "complete roster: the character's creature survives although its token is not the row's")
	var bare: Array[Dictionary] = [{"token_path": "/lib/pc_mira_aaaa.png", "character_id": "c_aaaaaaaa", "name": "Mira"},
		{"token_path": "/other/Elf_Cleric3.png", "character_id": "c_cccccccc", "name": "Cel"},
		{"token_path": "/other/Goblin.png", "character_id": "c_dddddddd", "name": "Gob PC"}]
	var m2 := RosterMerge.merge(saved, [] as Array[Dictionary], bare)
	check(m2.size() == 4 and m2[3].name == "Gob PC", "without creature_id: the sheet's character_id, then an unlinked player creature of the token; a monster of the token is not taken")


func _test_mirror() -> void:
	section("the V1 sheet mirror")
	var db := RulesDB.load_ruleset("srd-5.2.1", "-")
	var rec := CharacterRecord.create("c_12345678", {"name": "Wren", "species": {"id": "elf", "lineage": "wood-elf"},
		"classes": [{"id": "warlock", "subclass": "", "level": 3}], "abilities": {"base": {"STR": 8, "DEX": 14, "CON": 13, "INT": 10, "WIS": 12, "CHA": 16}, "increases": []},
		"proficiencies": {"skills": ["stealth", "arcana", "sleight-of-hand"]}, "equipment": "Rapier", "backstory": "Raised by owls",
		"notes": "SECRET: works for the villain", "player_notes": "my own notes"})
	rec["state"]["pact_used"] = 1
	rec["state"]["hit_dice_used"] = {"d8": 2}
	var model := CharacterModel.new(rec, db)
	var m := CharacterLink.mirror(rec, model, {"race": "x", "legacy_note": "kept"})
	check_eq(m.keys(), Array(CharacterLink.V1_SHEET_KEYS) + ["character_id", "legacy_note"], "V1's 11 keys in V1's order, then character_id, then unknown keys")
	check(m["race"] == "Elf (Wood)" and m["character_class"] == "Warlock" and m["level"] == 3, "V1 spellings: race, class, total level")
	check(m["skill_proficiencies"] == ["Arcana", "Sleight of Hand", "Stealth"] and m["save_proficiencies"] == ["WIS", "CHA"],
		"V1 skill names in V1's order; saves in ability order")
	check(m["spell_slots_used"] == [0, 1, 0, 0, 0, 0, 0, 0, 0] and m["hit_dice_used"] == 2, "a pact slot counts at its level (2nd at Warlock 3)")
	check(m["ability_scores"] == {"STR": 8, "DEX": 14, "CON": 13, "INT": 10, "WIS": 12, "CHA": 16} and m["equipment"] == "Rapier"
		and m["backstory"] == "Raised by owls" and str(m["features"]).contains("Pact Magic"), "scores, texts, feature names")
	check(not JSON.stringify(m).contains("SECRET") and not JSON.stringify(m).contains("my own notes"),
		"the DM's notes and the player's notes never go into the sheet (config.json is in the public repository)")
	var aas := CharacterRecord.create("c_1", {"species": {"id": "aasimar"}, "classes": [{"id": "artificer", "level": 2}]})
	var am := CharacterLink.mirror(aas, CharacterModel.new(aas, db))
	check(am["race"] == "Aasimar" and am["character_class"] == "Artificer", "names V1 knows by spelling (Aasimar); others as written")
	check(CharacterLink.describe({"key": "ability_scores", "character": m["ability_scores"],
		"table": {"STR": 8, "DEX": 15, "CON": 13, "INT": 10, "WIS": 12, "CHA": 18}}) == "Ability scores: DEX 14 → 15, CHA 16 → 18",
		"the DM's line lists only the abilities that differ")
	var plain_elf := CharacterRecord.create("c_2", {"species": {"id": "elf", "lineage": ""}})
	check(CharacterLink.mirror(plain_elf, CharacterModel.new(plain_elf, db))["race"] == "Custom", "an Elf without a lineage: V1's \"Custom\"")
	var v1_dir := _v1_root()
	if v1_dir == "":
		skip("V1's code is not next to the project (set DND_V1_ROOT): its race, class and skill lists were not compared")
		return
	var out := []
	OS.execute("python3", ["-B", ProjectSettings.globalize_path("res://tests/io/v1_config_probe.py"), v1_dir, "--v1-tables"], out, true)
	var t: Variant = JsonCodec.parse(str(out[0]).strip_edges().split("\n")[-1])["data"]
	check(typeof(t) == TYPE_DICTIONARY and t["sheet_keys"] == Array(CharacterLink.V1_SHEET_KEYS) and t["races"] == Array(CharacterLink.V1_RACES)
		and t["classes"] == Array(CharacterLink.V1_CLASSES), "the sheet keys, races and classes are V1's own")
	var names := []
	for sid in db.skill_ids():
		names.append(db.skill_name(sid))
	names.sort()
	check(typeof(t) == TYPE_DICTIONARY and t["skills"] == names, "the ruleset's skill names are V1's")


func _v1_root() -> String:
	var v1_dir := OS.get_environment("DND_V1_ROOT")
	if v1_dir == "":
		v1_dir = ProjectSettings.globalize_path("res://").rstrip("/").get_base_dir()
	for f in ["main.py", "core/character.py", "core/game_state.py"]:
		if not FileAccess.file_exists(v1_dir.path_join(f)):
			return ""
	return v1_dir
