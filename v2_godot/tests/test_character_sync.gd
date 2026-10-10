extends "res://tests/lib/assertions.gd"

## Characters at the table (ROADMAP §5.3) through the Session: the launch links the adopted party's creatures (no
## duplicates, V1 sheet mirror with character_id, the first table seeds the state), live state goes back to the store
## and the next map starts from it, the DM's edits of a character's fields, V1's sheet dialog stripping the mirror
## (re-link by sprite, live fields taken over, the rest asked: apply or discard), read-only and failing stores, and V1's
## own loader / viewer save / sheet dialog / launcher rewrite on the files (python3 + V1's code, else SKIP).

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const PROBE := "res://tests/io/v1_config_probe.py"
const FOREST_MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const CASTLE_MAP := "Castle/Keep - 20x14.jpg"
const READ_ONLY := 292 # 0444
const WRITABLE := 420 # 0644

var S: Node
var base := ""
var lib := ""
var sync_failures: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	S = root.get_node("Session")
	S.character_sync_failed.connect(func(e: String) -> void: sync_failures.append(e))
	reset_sandbox()
	_setup("sync")
	_test_launch_links()
	_test_carry_over()
	_test_table_edits()
	_test_v1_dialog()
	_test_v1_code()
	_test_fresh_and_resume()
	_test_read_only_and_failures()
	_test_every_config()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


## The frozen fixture (map_library/config.json with the 5 party rows, Forest with 9 creatures) plus a Castle folder
## holding the same party (its first Elf Cleric Grappled and Paralyzed); the party adopted.
func _setup(name: String) -> void:
	S.end_encounter()
	base = Fixture.build(self, name, false)
	lib = base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	var cfg: Dictionary = JsonCodec.parse(read_text(lib.path_join("Forest/config.json")))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	ConfigManager.write_json_atomic(lib.path_join("Forest/config.json"), cfg)
	for c: Dictionary in cfg["creatures"]:
		if str(c["token_path"]).ends_with("/Elf_Cleric.png"):
			c["conditions"] = ["Grappled", "Paralyzed"]
			c["hp"] = 20
			c["hp_max"] = 20
	ConfigManager.write_json_atomic(lib.path_join("Castle/config.json"), cfg)
	copy_file(lib.path_join(FOREST_MAP), lib.path_join(CASTLE_MAP))
	CharacterStore.adopt_party(lib)


## The launcher's party rows (AdventureRoster on the adventure config, as the launch passes them).
func _party() -> Array[Dictionary]:
	var scanner := AssetScanner.new(base)
	scanner.scan_all()
	var roster := AdventureRoster.new()
	roster.load(ConfigManager.load_adventure(lib), scanner, ConfigManager.load_encounter(lib.path_join("Forest")).creatures)
	return roster.launch_party()


func _launch(map_rel: String, party: bool = true) -> EncounterState:
	S.start_encounter(lib.path_join(map_rel), Vector2i.ZERO, [], _party() if party else [], true)
	return S.encounter


func _pc(sprite: String) -> CreatureState:
	for c: CreatureState in S.encounter.creatures:
		if c.token_path.get_file() == sprite:
			return c
	return null


func _rec(sprite: String) -> Dictionary:
	return CharacterStore.find_by_sprite(sprite, CharacterStore.list())


func _file(folder: String) -> Dictionary:
	return JsonCodec.parse(read_text(lib.path_join(folder).path_join("config.json")))["data"]


func _file_pc(folder: String, sprite: String) -> Dictionary:
	for c: Dictionary in _file(folder)["creatures"]:
		if str(c["token_path"]).get_file() == sprite:
			return c
	return {}


func _test_launch_links() -> void:
	section("launch: the adopted party's creatures are linked, not duplicated")
	var enc := _launch(FOREST_MAP)
	check(enc.creatures.size() == 9, "still 9 creatures: the 5 party rows reused their saved creatures (%d)" % enc.creatures.size())
	check(S.characters.links.size() == 5, "5 creatures linked to 5 characters")
	var all_ok := true
	for sprite in ["Artificer.png", "Aasimar_Cleric.png", "Elf_Cleric.png", "Elf_Cleric2.png", "Elf_Cleric3.png"]:
		var c := _pc(sprite)
		var rec := _rec(sprite)
		all_ok = all_ok and c != null and CharacterLink.sheet_id(c) == rec.get("id") and S.characters.character_of(c.id) == rec.get("id")
	check(all_ok, "each creature's character_sheet names its own character (the three Elf Clerics apart)")
	var ec2 := _pc("Elf_Cleric2.png")
	check_eq((ec2.character_sheet as Dictionary).keys(), Array(CharacterLink.V1_SHEET_KEYS) + ["character_id"], "the mirror: V1's 11 keys, then character_id")
	check(ec2.character_sheet["character_class"] == "Cleric" and ec2.character_sheet["level"] == 1 and ec2.character_sheet["race"] == "Custom"
		and ec2.character_sheet["save_proficiencies"] == ["WIS", "CHA"], "V1 spellings: Cleric, level 1, an Elf without lineage is Custom")
	var ec1 := _pc("Elf_Cleric.png")
	var pending: Array = S.pending_character_edits()
	check(pending.size() == 1 and pending[0]["creature_id"] == ec1.id and pending[0]["changes"].size() == 1
		and pending[0]["changes"][0]["key"] == "hp_max", "the Forest Elf Cleric's own max HP (15, the character has 20) is asked, not overwritten")
	check(ec1.hp_max == 15 and ec1.hp == 15, "…it keeps 15/15 meanwhile")
	var r1 := _rec("Elf_Cleric.png")
	check(int(r1["state"]["hp"]) == 15 and r1["state"]["from"] == "map_library/Forest" and str(r1["state"]["updated"]) != "",
		"the first table a character is played on gives its live state (HP 15)")
	var lines := enc.log.get_entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains("updated from the character"))
	check(lines.size() == 5, "one log line per creature the characters changed (%d)" % lines.size())
	check(S.is_dirty() and S.flush_save() == OK, "the launch is a change: saved")
	var fc := _file_pc("Forest", "Elf_Cleric3.png")
	check(CharacterLink.sheet_id(CreatureState.from_dict(fc)) == _rec("Elf_Cleric3.png")["id"] and fc.keys() == Array(CreatureState.V1_KEYS),
		"config.json: the mirror with character_id, no other creature keys")
	var link: Dictionary = _rec("Elf_Cleric3.png")["links"]["map_library/Forest"]
	check(link["creature"] == _pc("Elf_Cleric3.png").id and link["fields"]["ac"] == 12 and (link["sheet"] as Dictionary).size() == 11,
		"the character remembers what V2 wrote into this table's creature")
	var revs := {}
	for r in CharacterStore.list():
		revs[r["id"]] = r["rev"]
	_launch(FOREST_MAP)
	var same := true
	for r in CharacterStore.list():
		same = same and revs[r["id"]] == r["rev"]
	var synced: Array = S.encounter.log.get_entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains("updated from the character"))
	check(same and synced.size() == 5 and not S.is_dirty(), "launching again changes nothing: no character write, no new log line, nothing to save")
	check(S.pending_character_edits().size() == 1, "the undecided max HP is asked again")


func _test_carry_over() -> void:
	section("carry-over: the store follows the table, the next map starts from it")
	var enc: EncounterState = S.encounter
	var art := _pc("Artificer.png")
	var aas := _pc("Aasimar_Cleric.png")
	var ec2 := _pc("Elf_Cleric2.png")
	var ec3 := _pc("Elf_Cleric3.png")
	enc.damage(art.id, 7)
	enc.set_condition(aas.id, "Exhaustion", true)
	enc.set_condition(aas.id, "Frightened", true)
	enc.damage(ec2.id, 20)
	enc.set_temp_hp(ec3.id, 5)
	check(ec2.hp == 0 and ec2.has_condition("Unconscious"), "Elf Cleric 2 drops to 0 HP")
	check(S.flush_save() == OK, "autosave")
	var ra := _rec("Artificer.png")
	check(int(ra["state"]["hp"]) == 13 and ra["state"]["from"] == "map_library/Forest", "the Artificer's 13 HP are in its file")
	check(int(_rec("Aasimar_Cleric.png")["state"]["exhaustion"]) == 1 and _rec("Aasimar_Cleric.png")["state"]["conditions"] == [],
		"Exhaustion level 1 travels; Frightened stays on the map")
	var r2 := _rec("Elf_Cleric2.png")
	check(int(r2["state"]["hp"]) == 0 and r2["state"]["conditions"] == ["Unconscious"], "0 HP and Unconscious travel")
	check(int(_rec("Elf_Cleric3.png")["state"]["hp_temp"]) == 5, "temp HP travel")
	var rev := int(_rec("Elf_Cleric3.png")["rev"])
	enc.move_creature(ec3.id, ec3.position + Vector2i(1, 0))
	S.flush_save()
	check(int(_rec("Elf_Cleric3.png")["rev"]) == rev, "a move stays on the map (no character write)")
	var castle := _launch(CASTLE_MAP)
	check(castle.creatures.size() == 9 and S.characters.links.size() == 5, "Castle: the same party, linked")
	check(_pc("Artificer.png").hp == 13 and _pc("Aasimar_Cleric.png").has_condition("Exhaustion")
		and not _pc("Aasimar_Cleric.png").has_condition("Frightened"), "the Castle starts from the store: 13 HP, Exhaustion (not Frightened)")
	var c2 := _pc("Elf_Cleric2.png")
	check(c2.hp == 0 and c2.has_condition("Unconscious") and _pc("Elf_Cleric3.png").hp_temp == 5, "0 HP + Unconscious, temp HP 5")
	var c1 := _pc("Elf_Cleric.png")
	check(c1.has_condition("Grappled") and c1.has_condition("Paralyzed") and c1.hp == 15 and c1.hp_max == 20,
		"the Castle's own conditions stay; HP 15 from the store within its max of 20")
	castle.heal(c2.id, 5)
	S.flush_save()
	check(int(_rec("Elf_Cleric2.png")["state"]["hp"]) == 5 and _rec("Elf_Cleric2.png")["state"]["conditions"] == []
		and _rec("Elf_Cleric2.png")["state"]["from"] == "map_library/Castle", "healed at the Castle: 5 HP, conscious")
	_launch(FOREST_MAP)
	var f2 := _pc("Elf_Cleric2.png")
	check(f2.hp == 5 and not f2.has_condition("Unconscious"), "back in the Forest: 5 HP and awake")
	S.encounter.damage(_pc("Artificer.png").id, 60)
	check(_pc("Artificer.png").is_dead(), "the Artificer dies in the Forest")
	S.flush_save()
	_launch(CASTLE_MAP)
	check(_pc("Artificer.png").is_dead() and _pc("Artificer.png").hp == 0, "…and is dead at the Castle")
	S.encounter.heal(_pc("Artificer.png").id, 5)
	S.encounter.set_condition(_pc("Artificer.png").id, "Dead", false)
	S.encounter.set_hp(_pc("Artificer.png").id, 20)
	S.flush_save()
	_launch(FOREST_MAP)
	check(not _pc("Artificer.png").is_dead() and _pc("Artificer.png").hp == 20, "revived at the Castle: alive in the Forest")


func _test_table_edits() -> void:
	section("the DM's edits of a character's fields at the table go to the character")
	var aas := _pc("Aasimar_Cleric.png")
	S.encounter.update_creature(aas.id, {"ac": 15, "name": "Seraphine", "speed": 35})
	S.flush_save()
	var r := _rec("Aasimar_Cleric.png")
	check(r["name"] == "Seraphine" and r["overrides"]["ac"] == 15 and r["overrides"]["speed"] == 40 and r["state"]["exhaustion"] == 1
		and _pc("Aasimar_Cleric.png").speed == 35, "name, AC and speed are the character's now (35 ft with Exhaustion 1: 40 without)")
	check(r["links"]["map_library/Forest"]["fields"]["ac"] == 15, "…and what this table shows")
	_launch(FOREST_MAP)
	check(S.pending_character_edits().filter(func(p: Dictionary) -> bool: return p["character_id"] == r["id"]).is_empty()
		and _pc("Aasimar_Cleric.png").ac == 15, "relaunch: nothing asked, AC 15")
	_launch(CASTLE_MAP)
	check(_pc("Aasimar_Cleric.png").name == "Seraphine" and _pc("Aasimar_Cleric.png").ac == 15, "the Castle shows Seraphine, AC 15")
	var sera := _pc("Aasimar_Cleric.png")
	S.encounter.update_creature(sera.id, {"token_path": base.path_join("player_sprites/Half_Elf_Bard.png")})
	S.flush_save()
	r = CharacterStore.load_record(r["id"])["data"]
	check(r["sprite"] == "Half_Elf_Bard.png" and r["sprite_aliases"] == ["Aasimar_Cleric.png"], "another player sprite picked at the table becomes the character's")
	S.encounter.update_creature(sera.id, {"token_path": base.path_join("player_sprites/Elf_Cleric3.png")})
	S.flush_save()
	check(CharacterStore.load_record(r["id"])["data"]["sprite"] == "Half_Elf_Bard.png", "…not one another character uses")
	S.encounter.update_creature(sera.id, {"token_path": base.path_join("player_sprites/Aasimar_Cleric.png")})
	S.flush_save()
	r = CharacterStore.load_record(r["id"])["data"]
	check(r["sprite"] == "Aasimar_Cleric.png" and r["sprite_aliases"] == ["Half_Elf_Bard.png"], "back to the first sprite")


## What V1's sheet dialog writes for [param sprite]'s creature in [param folder]: V1's 11 keys rebuilt from the current
## sheet (no character_id) with [param edits], creature fields from [param fields].
func _v1_dialog_edit(folder: String, sprite: String, edits: Dictionary, fields: Dictionary = {}) -> void:
	var path := lib.path_join(folder).path_join("config.json")
	var cfg: Dictionary = JsonCodec.parse(read_text(path))["data"]
	for c: Dictionary in cfg["creatures"]:
		if str(c["token_path"]).get_file() != sprite:
			continue
		var sheet := {}
		var old: Dictionary = c["character_sheet"] if typeof(c["character_sheet"]) == TYPE_DICTIONARY else {}
		for k in CharacterLink.V1_SHEET_KEYS:
			sheet[k] = edits.get(k, old.get(k))
		c["character_sheet"] = sheet
		for k: String in fields:
			c[k] = fields[k]
	ConfigManager.write_json_atomic(path, cfg)


func _test_v1_dialog() -> void:
	section("V1's sheet dialog strips the mirror: re-linked by sprite, live fields taken over, the rest asked")
	S.end_encounter()
	var id3: String = _rec("Elf_Cleric3.png")["id"]
	_v1_dialog_edit("Forest", "Elf_Cleric3.png", {"level": 2, "spell_slots_used": [1, 0, 0, 0, 0, 0, 0, 0, 0], "hit_dice_used": 1,
		"equipment": "Mace and shield"}, {"ac": 16})
	var enc := _launch(FOREST_MAP)
	var c3 := _pc("Elf_Cleric3.png")
	check(enc.creatures.size() == 9 and S.characters.character_of(c3.id) == id3, "the creature is found again by its sprite (no duplicate)")
	var r := _rec("Elf_Cleric3.png")
	check(r["state"]["slots_used"] == [1, 0, 0, 0, 0, 0, 0, 0, 0] and r["state"]["hit_dice_used"] == {"d8": 1} and r["equipment"] == "Mace and shield",
		"V1's slot, hit die and equipment edits are taken over (V2 knows what it wrote there)")
	var mine: Array = S.pending_character_edits().filter(func(p: Dictionary) -> bool: return p["character_id"] == id3)
	var keys := []
	if mine.size() == 1:
		for ch: Dictionary in mine[0]["changes"]:
			keys.append(ch["key"])
	keys.sort()
	check(keys == ["ac", "level"], "level and AC are asked (%s)" % str(keys))
	check(c3.ac == 16 and CharacterLink.sheet_id(c3) == "" and c3.character_sheet["level"] == 2, "until then the table keeps V1's values")
	check(mine.size() == 1 and CharacterLink.describe(mine[0]["changes"][0]).begins_with("AC: 12 → 16"), "a line for the DM: \"AC: 12 → 16\"")
	check(S.resolve_character_edits(true, id3) == OK, "apply")
	r = _rec("Elf_Cleric3.png")
	check(r["classes"][0]["level"] == 2 and r["overrides"]["ac"] == 16, "the character is level 2 with AC 16")
	check(CharacterLink.sheet_id(c3) == id3 and c3.character_sheet["level"] == 2 and c3.ac == 16
		and c3.character_sheet["spell_slots_used"] == [1, 0, 0, 0, 0, 0, 0, 0, 0], "the mirror is back, with V1's numbers")
	S.flush_save()
	_launch(FOREST_MAP)
	check(S.pending_character_edits().filter(func(p: Dictionary) -> bool: return p["character_id"] == id3).is_empty(), "relaunch: nothing asked")
	S.end_encounter()
	_v1_dialog_edit("Forest", "Elf_Cleric3.png", {"level": 5}, {"ac": 18})
	_launch(FOREST_MAP)
	check(S.resolve_character_edits(false, id3) == OK, "discard")
	c3 = _pc("Elf_Cleric3.png")
	check(c3.ac == 16 and c3.character_sheet["level"] == 2 and CharacterLink.sheet_id(c3) == id3, "the table shows the character again (AC 16, level 2)")
	check(_rec("Elf_Cleric3.png")["classes"][0]["level"] == 2, "the character is unchanged")
	S.flush_save()


## V1's code next to the project (or DND_V1_ROOT); "" when absent.
func _v1_root() -> String:
	var v1_dir := OS.get_environment("DND_V1_ROOT")
	if v1_dir == "":
		v1_dir = ProjectSettings.globalize_path("res://").rstrip("/").get_base_dir()
	for f in ["main.py", "viewer/viewer_2d.py", "core/game_state.py", "ui/widgets/character_sheet.py"]:
		if not FileAccess.file_exists(v1_dir.path_join(f)):
			return ""
	return v1_dir


func _probe(args: Array) -> Dictionary:
	var argv := PackedStringArray(["-B", ProjectSettings.globalize_path(PROBE), _v1_root()])
	for a: Variant in args:
		argv.append(str(a))
	var out := []
	var code := OS.execute("python3", argv, out, true)
	var parsed := JsonCodec.parse(str(out[0] if out.size() > 0 else "").strip_edges().split("\n")[-1])
	if code != 0 or not parsed["ok"] or typeof(parsed["data"]) != TYPE_DICTIONARY:
		print("  v1 probe (exit %d): %s" % [code, str(out).left(600)])
		return {}
	return parsed["data"]


func _test_v1_code() -> void:
	section("V1's own code: loader, viewer save, sheet dialog, launcher rewrite")
	if _v1_root() == "":
		skip("V1's code is not next to the project (set DND_V1_ROOT to V1's folder): its loader, viewer save, sheet dialog and launcher rewrite did not run")
		return
	S.end_encounter()
	var forest := lib.path_join("Forest")
	var r := _probe([forest])
	var ids := {}
	for rec in CharacterStore.list():
		ids[rec["id"]] = true
	var named := 0
	for cid: String in r.get("sheets", {}):
		var sh: Variant = r["sheets"][cid]
		if typeof(sh) == TYPE_DICTIONARY and ids.has(str((sh as Dictionary).get("character_id", ""))):
			named += 1
	check(int(r.get("creatures", 0)) == 9 and named == 5, "V1's loader reads the 9 creatures; 5 sheets name a character (%d)" % named)
	r = _probe([forest, JSON.stringify(_file("Forest").get("walls", []))])
	named = 0
	for cid: String in r.get("sheets", {}):
		var sh: Variant = r["sheets"][cid]
		if typeof(sh) == TYPE_DICTIONARY and ids.has(str((sh as Dictionary).get("character_id", ""))):
			named += 1
	check(named == 5, "V1's viewer save keeps every character_id")
	var ec2 := CreatureState.from_dict(_file_pc("Forest", "Elf_Cleric2.png"))
	var id2: String = _rec("Elf_Cleric2.png")["id"]
	var edits := sandbox_abs("v1_dialog_edits.json")
	write_text(edits, JSON.stringify({"level": 3, "hit_dice_used": 1, "ac": 14}))
	r = _probe(["--sheet-dialog", forest, ec2.id, "@" + edits])
	var rebuilt: Variant = r.get("sheets", {}).get(ec2.id)
	check(typeof(rebuilt) == TYPE_DICTIONARY and (rebuilt as Dictionary).keys() == Array(CharacterLink.V1_SHEET_KEYS),
		"V1's sheet dialog rebuilt the sheet with its 11 keys (character_id gone)")
	_launch(FOREST_MAP)
	var c2 := _pc("Elf_Cleric2.png")
	var mine: Array = S.pending_character_edits().filter(func(p: Dictionary) -> bool: return p["character_id"] == id2)
	var keys := []
	if mine.size() == 1:
		for ch: Dictionary in mine[0]["changes"]:
			keys.append(ch["key"])
	keys.sort()
	check(S.encounter.creatures.size() == 9 and S.characters.character_of(c2.id) == id2, "re-linked by sprite after V1's real dialog")
	check(keys == ["ac", "level"] and _rec("Elf_Cleric2.png")["state"]["hit_dice_used"] == {"d8": 1},
		"its level and AC are asked, its hit die is taken over (%s)" % str(keys))
	S.resolve_character_edits(true, id2)
	S.flush_save()
	S.end_encounter()
	copy_file(lib.path_join(FOREST_MAP), lib.path_join("Root Hall - 20x14.jpg"))
	_launch("Root Hall - 20x14.jpg")
	S.flush_save()
	S.end_encounter()
	var before: Dictionary = _file(".")
	r = _probe(["--launcher", base, "map_library", "Root Hall - 20x14.jpg"])
	var after: Dictionary = _file(".")
	check(not r.is_empty() and after.get("creatures") == before.get("creatures"), "V1's launcher rewrite keeps the creatures and their sheets verbatim")
	var rows_ok := true
	for f: Variant in after.get("player_sprites", {}):
		rows_ok = rows_ok and (after["player_sprites"][f] as Dictionary).keys() == ["enabled", "name", "level", "hp", "ac", "size", "familiar"]
	check(rows_ok, "the party rows keep V1's 7 keys")


func _test_fresh_and_resume() -> void:
	section("start fresh and resume")
	S.end_encounter()
	S.start_fresh_encounter(lib.path_join(FOREST_MAP), Vector2i.ZERO, [], _party())
	var art := _pc("Artificer.png")
	check(S.encounter.creatures.size() == 5 and art != null and S.characters.character_of(art.id) == _rec("Artificer.png")["id"],
		"start fresh: new creatures, each linked to its character")
	check(art.hp == int(_rec("Artificer.png")["state"]["hp"]) and _pc("Elf_Cleric2.png").hp == 5, "…with the characters' HP, not full HP")
	S.flush_save()
	S.end_encounter()
	check(S.resume_last_encounter() == OK and S.characters.links.size() == 5, "a resumed table (no rows) links its creatures too")


func _test_read_only_and_failures() -> void:
	section("a newer character file is only read; failed writes are reported")
	var id: String = _rec("Elf_Cleric3.png")["id"]
	var path := CharacterStore.path_for(id)
	var text := read_text(path).replace("\"v2-character/1\"", "\"v2-character/2\"")
	write_text(path, text)
	_launch(FOREST_MAP)
	var c3 := _pc("Elf_Cleric3.png")
	check(S.characters.character_of(c3.id) == id, "still linked")
	S.encounter.damage(c3.id, 2)
	S.flush_save()
	check(read_text(path) == text, "its file is never written")
	write_text(path, text.replace("\"v2-character/2\"", "\"v2-character/1\""))
	ConfigManager.forget(path)
	_launch(FOREST_MAP)
	var art := _pc("Artificer.png")
	var apath := CharacterStore.path_for(_rec("Artificer.png")["id"])
	FileAccess.set_unix_permissions(apath, READ_ONLY)
	sync_failures.clear()
	S.encounter.damage(art.id, 3)
	S.flush_save()
	S.encounter.damage(art.id, 1)
	S.flush_save()
	check(sync_failures.size() == 1 and str(sync_failures[0]).contains("read-only"), "a read-only file: character_sync_failed once (%d)" % sync_failures.size())
	FileAccess.set_unix_permissions(apath, WRITABLE)
	S.flush_save()
	check(int(_rec("Artificer.png")["state"]["hp"]) == art.hp, "the next save catches up")


## The live configs of every folder (a sandbox copy): adopted, every folder launched with the party, V1's loader reads
## every creature back and no creature gained a key.
func _test_every_config() -> void:
	section("every live config: V2 links, V1 still reads every creature")
	var world := world_file("map_library")
	if not FileAccess.file_exists(world.path_join("config.json")):
		skip("no map_library next to the project")
		return
	S.end_encounter()
	base = sandbox_abs("every")
	lib = base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	var folders := ["."]
	copy_file(world.path_join("config.json"), lib.path_join("config.json"))
	for d in DirAccess.get_directories_at(world):
		if FileAccess.file_exists(world.path_join(d).path_join("config.json")):
			copy_file(world.path_join(d).path_join("config.json"), lib.path_join(d).path_join("config.json"))
			folders.append(d)
	var before := {}
	for f: String in folders:
		before[f] = _creature_keys(_file(f))
	var made: Array = CharacterStore.adopt_party(lib)["created"]
	check(not made.is_empty(), "the live party adopted (%d characters)" % made.size())
	var v1 := _v1_root() != ""
	for f: String in folders:
		var map := ("Probe Map - 20x14.jpg" if f == "." else f.path_join("Probe Map - 20x14.jpg"))
		S.start_encounter(lib.path_join(map), Vector2i.ZERO, [], [], true)
		var n: int = S.encounter.creatures.size()
		var linked: int = S.characters.links.size()
		S.flush_save()
		S.end_encounter()
		var now := _creature_keys(_file(f))
		var only_v1 := true
		for cid: String in now:
			for k: String in now[cid]:
				only_v1 = only_v1 and (k in CreatureState.V1_KEYS or k in before[f].get(cid, []))
		check(now.size() == n and now.keys() == before[f].keys() and only_v1,
			"%s: %d creatures, %d linked, no creature gained a key V1 does not know" % [f, n, linked])
		if v1:
			var r := _probe([lib.path_join(f)])
			check(int(r.get("creatures", -1)) == n, "%s: V1's loader reads all %d" % [f, n])
	if not v1:
		skip("V1's code is not next to the project (set DND_V1_ROOT): V1's loader was not run on the live configs")


## creature id -> its keys (sorted).
func _creature_keys(cfg: Dictionary) -> Dictionary:
	var out := {}
	for c: Variant in cfg.get("creatures", []):
		if typeof(c) == TYPE_DICTIONARY:
			var keys := (c as Dictionary).keys()
			keys.sort()
			out[str((c as Dictionary).get("id"))] = keys
	return out
