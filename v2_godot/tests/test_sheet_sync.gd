extends "res://tests/lib/assertions.gd"

## The character sheet's writes through the Session (CharacterSync.edit): slots, pact slots, Hit Point Dice, resources,
## Exhaustion, entered numbers and texts reach the character file and the creature's V1 mirror at once; unwritten table
## state is kept; edits away from a table and the next launch; the party's rests and awards at the table; V1's own loader,
## viewer save and sheet dialog on the files (python3 + V1's code, else SKIP).

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const PROBE := "res://tests/io/v1_config_probe.py"
const FOREST_MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const NINE_ZERO := [0, 0, 0, 0, 0, 0, 0, 0, 0]

var S: Node
var base := ""
var lib := ""
## "mira" (2024 wizard 5), "bram" (2014 fighter 3), "vex" (2024 warlock 5) -> character id
var ids := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	S = root.get_node("Session")
	reset_sandbox()
	_setup()
	_test_table_edits()
	_test_unwritten_state()
	_test_read_only()
	_test_away_and_relaunch()
	_test_rests()
	_test_awards()
	_test_v1()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _setup() -> void:
	S.end_encounter()
	base = Fixture.build(self, "sheet_sync", false)
	lib = base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	var cfg: Dictionary = JsonCodec.parse(read_text(lib.path_join("Forest/config.json")))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	ConfigManager.write_json_atomic(lib.path_join("Forest/config.json"), cfg)
	var db24 := RulesDB.load_ruleset("srd-5.2.1")
	var db14 := RulesDB.load_ruleset("srd-5.1")
	ids["mira"] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "sprite": "Elf_Cleric2.png",
		"species": "elf", "lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1},
		"class": "wizard", "subclass": "evoker", "level": 5,
		"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, db24))
	ids["bram"] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": "Bram", "sprite": "Artificer.png",
		"species": "dwarf", "lineage": "hill-dwarf", "background": "acolyte", "class": "fighter", "subclass": "champion",
		"level": 3, "scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, db14))
	ids["vex"] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": "Vex", "sprite": "Elf_Cleric3.png",
		"species": "tiefling", "background": "criminal", "background_increases": {"CHA": 2, "DEX": 1}, "class": "warlock",
		"subclass": "fiend-patron", "level": 5, "scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 12, "WIS": 10, "CHA": 15}}, db24))
	_launch()


## Stamped state: the maps take the character's state, not their old creatures'.
func _create(rec: Dictionary) -> String:
	rec["state"]["updated"] = CharacterStore.now_iso()
	var written := CharacterStore.create(rec)
	check(not written.is_empty(), "created %s" % rec.get("name"))
	return str(written.get("id", ""))


## The Forest map; its old party creatures take the characters' values.
func _launch() -> EncounterState:
	S.start_encounter(lib.path_join(FOREST_MAP), Vector2i.ZERO, [], [], true)
	S.resolve_character_edits(false)
	return S.encounter


func _pc(key: String) -> CreatureState:
	var cid: String = S.characters.creature_of(ids[key])
	return S.encounter.get_creature(cid) if cid != "" else null


func _rec(key: String) -> Dictionary:
	return CharacterStore.load_record(ids[key])["data"]


func _file_pc(creature_id: String) -> Dictionary:
	var cfg: Dictionary = JsonCodec.parse(read_text(lib.path_join("Forest/config.json")))["data"]
	for c: Dictionary in cfg["creatures"]:
		if c["id"] == creature_id:
			return c
	return {}


func _last_log() -> String:
	var e: Array = S.encounter.log.get_entries()
	return str(e[-1]["text"]) if not e.is_empty() else ""


func _edit(key: String, change: Callable, text: String = "") -> Error:
	return S.characters.edit(ids[key], change, text)


func _test_table_edits() -> void:
	section("sheet edits at the table: the character file and the creature at once")
	var mira := _pc("mira")
	var bram := _pc("bram")
	var vex := _pc("vex")
	check(mira != null and bram != null and vex != null and mira.name == "Mira" and S.pending_character_edits().is_empty(),
		"three characters linked to the Forest's party creatures by their sprites")
	var n: int = S.encounter.log.size()
	var err := _edit("mira", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(r, 2, 1, CharacterModel.new(r)),
		"Mira: 2nd-level spell slots 2/3 left")
	check(err == OK and _rec("mira")["state"]["slots_used"] == [0, 1, 0, 0, 0, 0, 0, 0, 0], "a 2nd-level slot spent in the file")
	check(mira.character_sheet["spell_slots_used"] == [0, 1, 0, 0, 0, 0, 0, 0, 0] and CharacterLink.sheet_id(mira) == ids["mira"],
		"the creature's V1 mirror shows it (character_id kept)")
	check(S.encounter.log.size() == n + 1 and _last_log() == "Mira: 2nd-level spell slots 2/3 left",
		"one log line, the sheet's (no generic \"updated from the character\")")
	_edit("vex", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_pact_used(r, 1, CharacterModel.new(r)))
	check(_rec("vex")["state"]["pact_used"] == 1 and vex.character_sheet["spell_slots_used"] == [0, 0, 1, 0, 0, 0, 0, 0, 0],
		"a pact slot (level 3) spent: V1's mirror counts it at its level")
	_edit("bram", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_hit_dice_used(r, "d10", 2, CharacterModel.new(r)))
	_edit("bram", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_resource_used(r, "second-wind", 1, CharacterModel.new(r)))
	check(_rec("bram")["state"]["hit_dice_used"] == {"d10": 2} and bram.character_sheet["hit_dice_used"] == 2
		and _rec("bram")["state"]["resources_used"] == {"second-wind": 1}, "Hit Point Dice (mirror: 2) and Second Wind")
	_edit("bram", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_exhaustion(r, 2))
	check(int(_rec("bram")["state"]["exhaustion"]) == 2 and bram.has_condition("Exhaustion"), "Exhaustion 2: the creature shows it")
	S.encounter.set_condition(bram.id, "Exhaustion", true)
	S.flush_save()
	check(int(_rec("bram")["state"]["exhaustion"]) == 2, "the table's Exhaustion toggle keeps the level")
	_edit("bram", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_exhaustion(r, 0))
	check(not bram.has_condition("Exhaustion") and int(_rec("bram")["state"]["exhaustion"]) == 0, "level 0: the condition goes")
	_edit("mira", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_override(r, "ac", 15))
	check(mira.ac == 15 and _rec("mira")["overrides"]["ac"] == 15, "an entered AC: the creature's AC")
	_edit("bram", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_text(r, "name", "Bram the Bold"))
	check(bram.name == "Bram the Bold" and _last_log().contains("Bram the Bold (was Bram)"), "renamed on the sheet: the creature too (logged)")
	_edit("mira", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_text(r, "notes", "the secret door is behind the well"))
	_edit("mira", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_text(r, "equipment", "Staff, spellbook"))
	check(S.flush_save() == OK, "saved")
	var cfg_text := read_text(lib.path_join("Forest/config.json"))
	check(not cfg_text.contains("secret door") and _rec("mira")["notes"] == "the secret door is behind the well",
		"the DM's notes stay in the character file (config.json is public)")
	var fm := _file_pc(mira.id)
	check(fm["character_sheet"]["equipment"] == "Staff, spellbook" and fm["character_sheet"]["spell_slots_used"] == [0, 1, 0, 0, 0, 0, 0, 0, 0]
		and fm.keys() == Array(CreatureState.V1_KEYS), "config.json: equipment and slots in the mirror, only V1 creature keys")
	var link: Dictionary = _rec("mira")["links"]["map_library/Forest"]
	check(link["fields"]["ac"] == 15 and link["sheet"]["equipment"] == "Staff, spellbook", "links[Forest] remembers what the table shows now")


func _test_unwritten_state() -> void:
	section("the table's unwritten state is written first")
	var mira := _pc("mira")
	S.encounter.damage(mira.id, 6)
	var hp := mira.hp
	check(S.characters.has_pending_writes() and int(_rec("mira")["state"]["hp"]) != hp, "damage not written yet")
	_edit("mira", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(r, 1, 1, CharacterModel.new(r)))
	check(mira.hp == hp and int(_rec("mira")["state"]["hp"]) == hp, "a sheet edit keeps the damage (written first, not reverted)")
	S.encounter.update_creature(mira.id, {"ac": 17})
	check(int(S.characters.live_record(ids["mira"])["overrides"]["ac"]) == 17, "live_record: the DM's table edit as the next flush writes it")
	_edit("mira", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(r, 1, 0, CharacterModel.new(r)))
	check(mira.ac == 17 and int(_rec("mira")["overrides"]["ac"]) == 17, "…and a sheet edit keeps it")


func _test_read_only() -> void:
	section("a newer character file is only read")
	S.end_encounter()
	var path := CharacterStore.path_for(ids["vex"])
	var text := read_text(path).replace("\"v2-character/1\"", "\"v2-character/2\"")
	write_text(path, text)
	ConfigManager.forget(path)
	_launch()
	var err := _edit("vex", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_pact_used(r, 2, CharacterModel.new(r)))
	check(err == ERR_UNAVAILABLE and read_text(path) == text and S.characters.is_read_only(ids["vex"]), "refused, the file untouched")
	write_text(path, text.replace("\"v2-character/2\"", "\"v2-character/1\""))
	ConfigManager.forget(path)
	_launch()


func _test_away_and_relaunch() -> void:
	section("away from a table: the file only; the next launch shows it")
	S.flush_save()
	S.end_encounter()
	var away := CharacterSync.new()
	var before: Dictionary = _rec("bram")["state"]
	check(away.edit(ids["bram"], func(r: Dictionary) -> Dictionary:
		return CharacterEdits.with_resource_used(r, "action-surge", 1, CharacterModel.new(r))) == OK, "written without a table")
	check(_rec("bram")["state"]["updated"] == before["updated"], "a feature use is no travelling state: no stamp")
	away.edit(ids["bram"], func(r: Dictionary) -> Dictionary: return CharacterEdits.with_hp(r, 7, CharacterModel.new(r)))
	var st: Dictionary = _rec("bram")["state"]
	check(int(st["hp"]) == 7 and before["from"] == "map_library/Forest" and st["from"] == "" and st["updated"] != "",
		"HP: stamped with no table (it came from the Forest before)")
	_launch()
	var bram := _pc("bram")
	check(bram.hp == 7 and bram.character_sheet["hit_dice_used"] == 2 and S.pending_character_edits().is_empty(),
		"relaunch: the creature has the character's 7 HP; nothing asked")
	check(_pc("mira").character_sheet["spell_slots_used"] == [0, 1, 0, 0, 0, 0, 0, 0, 0] and _pc("mira").ac == 17,
		"the slots and AC edited at the table are still there")


func _test_rests() -> void:
	section("the party's rests at the table")
	var bram := _pc("bram")
	var con := CharacterModel.new(_rec("bram")).ability_mod("CON")
	var spend := [{"die": "d10", "roll": 6}]
	var text := "Short Rest — " + str(PartyRest.short_rest(S.characters.live_record(ids["bram"]), spend)["text"])
	_edit("bram", func(r: Dictionary) -> Dictionary: return PartyRest.short_rest(r, spend)["record"], text)
	check(bram.hp == 7 + 6 + con and _rec("bram")["state"]["hit_dice_used"] == {"d10": 3} and _last_log() == text,
		"Bram spends a d10 (6 + CON): HP, the third die spent, one log line")
	check(_rec("bram")["state"]["resources_used"] == {}, "Second Wind and Action Surge back (2014: on a Short Rest)")
	_edit("vex", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_pact_used(r, 2, CharacterModel.new(r)))
	_edit("vex", func(r: Dictionary) -> Dictionary: return PartyRest.short_rest(r, [])["record"])
	check(_rec("vex")["state"]["pact_used"] == 0 and _pc("vex").character_sheet["spell_slots_used"] == NINE_ZERO,
		"Vex's pact slots come back on a Short Rest; the mirror shows them")
	var mira := _pc("mira")
	S.encounter.set_temp_hp(mira.id, 4)
	_edit("mira", func(r: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(r, 3, 2, CharacterModel.new(r)))
	_edit("mira", func(r: Dictionary) -> Dictionary: return PartyRest.long_rest(r)["record"])
	var ms: Dictionary = _rec("mira")["state"]
	check(mira.hp == mira.hp_max and mira.hp_temp == 0 and ms["slots_used"] == NINE_ZERO and mira.character_sheet["spell_slots_used"] == NINE_ZERO,
		"Mira's Long Rest: full HP, temp HP gone, every slot back (file and mirror)")
	_edit("bram", func(r: Dictionary) -> Dictionary: return PartyRest.long_rest(r)["record"])
	check(_rec("bram")["state"]["hit_dice_used"] == {"d10": 2} and bram.hp == bram.hp_max,
		"2014 Long Rest: half of the 3 Hit Point Dice back (1), full HP")


func _test_awards() -> void:
	section("XP and milestones at the table")
	var each := int(Advancement.split(900, 2)["each"])
	for key in ["mira", "vex"]:
		_edit(key, func(r: Dictionary) -> Dictionary: return Advancement.award_xp(r, CharacterModel.new(r), each),
			"%s gains %d XP" % [key, each])
	check_eq([Advancement.xp_of(_rec("mira")), Advancement.xp_of(_rec("vex")), _last_log()], [6950, 6950, "vex gains 450 XP"],
		"900 XP between two: 450 each on top of level 5's 6,500, logged")
	_edit("bram", func(r: Dictionary) -> Dictionary: return Advancement.grant_milestone(r, CharacterModel.new(r)))
	var b := _rec("bram")
	check(Advancement.levels_available(b, CharacterModel.new(b)) == 1 and Advancement.available_text(b, CharacterModel.new(b)) == "Level 4 available",
		"a milestone: Bram may take level 4")
	check(_pc("bram").character_sheet["level"] == 3, "the level itself waits for the level-up")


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


func _test_v1() -> void:
	section("V1's own code on the files the sheet wrote")
	if _v1_root() == "":
		skip("V1's code is not next to the project (set DND_V1_ROOT): its loader, viewer save and sheet dialog did not run")
		return
	_edit("mira", func(x: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(x, 1, 3, CharacterModel.new(x)))
	_edit("mira", func(x: Dictionary) -> Dictionary: return CharacterEdits.with_hit_dice_used(x, "d6", 2, CharacterModel.new(x)))
	var mira_id := _pc("mira").id
	S.flush_save()
	S.end_encounter()
	var forest := lib.path_join("Forest")
	var r := _probe([forest])
	var sheet: Dictionary = r.get("sheets", {}).get(mira_id, {})
	check(int(r.get("creatures", 0)) == 9 and sheet.get("spell_slots_used") == [3, 0, 0, 0, 0, 0, 0, 0, 0] and int(sheet.get("hit_dice_used", -1)) == 2
		and sheet.get("character_id") == ids["mira"], "V1's loader reads the sheet's slots and hit dice, character_id included")
	r = _probe([forest, JSON.stringify(JsonCodec.parse(read_text(forest.path_join("config.json")))["data"].get("walls", []))])
	check((r.get("sheets", {}).get(mira_id, {}) as Dictionary).get("character_id") == ids["mira"], "V1's viewer save keeps it")
	var edits := sandbox_abs("v1_sheet_edits.json")
	write_text(edits, JSON.stringify({"spell_slots_used": [1, 1, 0, 0, 0, 0, 0, 0, 0], "hit_dice_used": 0}))
	r = _probe(["--sheet-dialog", forest, mira_id, "@" + edits])
	check((r.get("sheets", {}).get(mira_id, {}) as Dictionary).keys() == Array(CharacterLink.V1_SHEET_KEYS),
		"a player spends slots in V1's sheet dialog (it drops character_id)")
	_launch()
	var st: Dictionary = _rec("mira")["state"]
	check(st["slots_used"] == [1, 1, 0, 0, 0, 0, 0, 0, 0] and st["hit_dice_used"] == {} and CharacterLink.sheet_id(_pc("mira")) == ids["mira"],
		"the next launch takes V1's slots and hit dice into the character (the sheet shows them) and restores the mirror")
