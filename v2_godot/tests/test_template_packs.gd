extends "res://tests/lib/campaign_checks.gd"

## Ready-made campaigns with their own maps, tokens and characters (tests/lib/template_fixtures.gd, made in a sandbox from
## shipped templates): the checks, the rules engine on the characters, installing into a sandbox BASE (own maps linked
## with the library map beside them, template tokens, the characters as the party with sprites of their own), V1's
## scanner and loader on the result, the table, the phones' lobby, the 📚 picker and Install all
## (tests/suites/template_packs_suite.gd), and the art tools against the local Gemini mock and a sandbox spend ledger.

const Fx := preload("res://tests/lib/template_fixtures.gd")
const Mock := preload("res://tests/media/gemini_mock.gd")
const SUITE := "res://tests/suites/template_packs_suite.gd"
const PROBE := "res://tests/io/v1_campaign_probe.py"
const RUNNER := "res://tools/campaign_templates/template_art_run.gd"
const LEDGER := "res://tests/media/spend_ledger.py"

var base := ""
var templates := ""
var fx := {}
var dbs := {}
## The installs of _test_install(): template id -> TemplateInstaller.install() result.
var installs := {}
var mock: RefCounted = null


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	base = _use_base("packs_base")
	templates = sandbox_abs("packs_templates")
	fx = Fx.build(templates, base)
	CampaignTemplate.dir_override = templates
	dbs = {"srd-5.2.1": RulesDB.load_ruleset("srd-5.2.1", "-"), "srd-5.1": RulesDB.load_ruleset("srd-5.1", "-")}
	_test_check_own_maps()
	_test_check_tokens_and_features()
	_test_characters_made()
	_test_characters_checked()
	var md5 := _md5_of([fx["own"], fx["own_lodge"], fx["token"], fx["library"]])
	_test_install()
	_test_characters_installed()
	_test_v1()
	await run_suite(SUITE)
	check(_md5_of([fx["own"], fx["own_lodge"], fx["token"], fx["library"]]) == md5,
		"the template's own map and token and the library map keep their MD5 (nothing is written through a link)")
	_test_art_texts()
	await _test_tools()
	CampaignTemplate.dir_override = ""
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _opts() -> Dictionary:
	return {"dbs": dbs, "sprites": base.path_join("player_sprites"), "cache_dir": sandbox_abs("grid_cache")}


func _errors(t: Dictionary) -> PackedStringArray:
	return TemplateCheck.check(t, _opts())["errors"]


func _template(id: String) -> Dictionary:
	return CampaignTemplate.load_template(id)["data"]


## The template's only encounter (the fixtures have one each).
func _only_enc(t: Dictionary) -> Dictionary:
	return t["chapters"][0]["encounters"][0]


func _has(errors: PackedStringArray, part: String) -> bool:
	return Array(errors).any(func(e: String) -> bool: return e.contains(part))


func _md5_of(paths: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for p: Variant in paths:
		out.append(FileAccess.get_md5(str(p)))
	return out


func _test_check_own_maps() -> void:
	section("own maps: a picture of the template on its exact grid")
	var t := _template(Fx.PACK)
	var res := TemplateCheck.check(t, _opts())
	var info: Dictionary = res["encounters"][0]
	var cal: Dictionary = info["cal"]
	check((res["errors"] as PackedStringArray).is_empty(), "the fixture with its own map, token, feature and characters passes (%s)" % "; ".join(res["errors"]))
	check(info["own"] and str(info["map_path"]) == fx["own"] and int(cal["cols"]) == 23 and int(cal["rows"]) == 15
		and is_equal_approx(float(cal["cell_px"]), Fx.OWN_CELL) and cal["origin"] == Vector2.ZERO,
		"the encounter opens on its own map: 23 × 15 squares of 40 px from the corner")
	var lib: Dictionary = info["library"]
	check(str(lib.get("path", "")) == fx["library"] and int(lib["cal"]["cols"]) == 22 and not (lib["walls"] as Array).is_empty(),
		"the library map beside it is checked too: 22 × 15, the same walls")
	check(_errors(_template(Fx.LODGE)).is_empty(), "an encounter with its own map needs no library map (its library map is missing)")
	var bad := t.duplicate(true)
	(_only_enc(bad)["own_map"] as Dictionary)["cols"] = 22
	check(_has(_errors(bad), "22 × 15 squares do not fit its 920 × 600 pixels"), "cols and rows must fill the picture with square cells")
	bad = t.duplicate(true)
	(_only_enc(bad)["own_map"] as Dictionary)["file"] = "maps/gone.jpg"
	check(_has(_errors(bad), "own map maps/gone.jpg is not in the template"), "a missing picture is refused")
	bad = t.duplicate(true)
	(_only_enc(bad)["own_map"] as Dictionary)["file"] = "../escape.jpg"
	check(_has(_errors(bad), "a file of the template's maps/"), "a path that leaves maps/ is refused")
	bad = t.duplicate(true)
	(_only_enc(bad)["own_map"] as Dictionary).erase("file")
	check(_has(_errors(bad), "own_map needs its file"), "an own_map without its file is refused")
	bad = t.duplicate(true)
	(_only_enc(bad)["monsters"][0]["positions"] as Array)[0] = [23, 3]
	var errs := _errors(bad)
	check(_has(errs, "outside the 23 × 15 grid (its own map)") and _has(errs, "outside the 22 × 15 grid"),
		"a creature off the grid is named for each map")
	bad = t.duplicate(true)
	var party: Array = _only_enc(bad)["party_cells"]
	(_only_enc(bad)["own_map"] as Dictionary)["walls"] = {"add": [party[0]]}
	check(_has(_errors(bad), "party cell (%d, %d) is a wall (its own map)" % [party[0][0], party[0][1]]),
		"the own map's own walls are checked against the party and the creatures")
	bad = t.duplicate(true)
	var spec: Dictionary = _only_enc(bad)["walls"]
	spec["suggest"] = true
	check(_has(_errors(bad), "the walls are suggested from the library map; give the own map walls of its own"),
		"walls suggested from the library map do not carry over to a painting: the own map needs its own")
	var cells: Array = TemplateCheck.check(t, _opts())["encounters"][0]["walls"]
	var entry := TemplateArt.own_map_entry(_only_enc(bad), "x.jpg", {"cols": 23, "rows": 15}, cells)
	var back := CampaignTemplate.spec_wall_cells(entry["walls"], "", {"cols": 23, "rows": 15})["cells"] as Array
	check(entry["file"] == "maps/x.jpg" and back == cells and (entry["walls"]["add_rects"] as Array).size() < cells.size(),
		"generate_map's own_map entry carries them as rows of add_rects (%d cells in %d runs)" % [cells.size(), (entry["walls"]["add_rects"] as Array).size()])
	var side := str(fx["own"]).get_basename() + ".json"
	var kept := read_text(side)
	write_text(side, JSON.stringify({"cols": 24, "rows": 15}))
	check(_has(_errors(t), "is 24 × 15 squares by its sidecar, not 23 × 15"), "the sidecar's grid must be the template's")
	write_text(side, kept)
	var ignore := str(fx["own"]).get_base_dir().path_join(CampaignTemplate.IGNORE_FILE)
	DirAccess.remove_absolute(ignore)
	check(_has(_errors(t), "maps/ has no .gdignore"), "maps/ needs its .gdignore (Godot would import the maps)")
	write_text(ignore, "")
	check(_errors(t).is_empty(), "…and passes again")


func _test_check_tokens_and_features() -> void:
	section("template tokens, layout features and the style line")
	var t := _template(Fx.PACK)
	var bad := t.duplicate(true)
	(_only_enc(bad)["monsters"][0] as Dictionary)["token"] = "tokens/gone.png"
	check(_has(_errors(bad), "token tokens/gone.png is not in the template"), "a template token must be in tokens/")
	(_only_enc(bad)["monsters"][0] as Dictionary)["token"] = "../monster_tokens/Wolf.png"
	check(_has(_errors(bad), "a file of the DM's token folders, or tokens/<file>"), "any other token is a bare file name")
	bad = t.duplicate(true)
	(_only_enc(bad)["features"] as Array).append({"kind": "volcano", "cells": [[3, 3]]})
	(_only_enc(bad)["features"] as Array).append({"kind": "pit", "rects": [[30, 3, 31, 4]]})
	errs_check(_errors(bad))
	bad = t.duplicate(true)
	bad["map_style"] = "x".repeat(TemplateCheck.MAP_STYLE_MAX + 1)
	check(_has(_errors(bad), "map_style is one line"), "the campaign's style line is one line")


func errs_check(errs: PackedStringArray) -> void:
	check(_has(errs, "feature \"volcano\": one of water, pit") and _has(errs, "feature pit at (30, 3) is outside the 23 × 15 grid"),
		"a feature is a known kind on cells of the grid")


func _test_characters_made() -> void:
	section("ready-made characters: made by the rules engine")
	var list := TemplatePregens.characters(TemplatePregens.load_for(Fx.PACK)["data"])
	check(list.size() == 5, "five characters in pregens.json")
	var all_ok := true
	var problems := PackedStringArray()
	for c in list:
		for rs: String in dbs:
			var made := TemplatePregens.make("c_test0001", c, rs, dbs[rs], str(c["sprite"]))
			var rec: Dictionary = made["record"]
			var m := CharacterModel.new(rec, dbs[rs])
			var b := TemplatePregens.build_of(c, rs)
			var ok: bool = (made["problems"] as PackedStringArray).is_empty() and m.total_level() == 3 and m.hp_max() == int(b["hp"]) \
				and m.armor_class() == int(b["ac"]) and int(rec["state"]["hp"]) == m.hp_max() and (rec["level_log"] as Array).size() == 3 \
				and m.subclass_of(str(b["class"])) == str(b["subclass"]) and rec["ruleset"] == rs and not rec.has(LevelUp.UNDO_KEY)
			if not ok:
				problems.append("%s %s: %s" % [c["name"], rs, "; ".join(made["problems"])])
			all_ok = all_ok and ok
	check(all_ok, "every build of every character is legal, level 3 with its subclass, and its HP and AC are the rules' (%s)" % "; ".join(problems))
	var db: RulesDB = dbs["srd-5.2.1"]
	var brannoc := TemplatePregens.make("c_test0002", list[0], "srd-5.2.1", db)["record"] as Dictionary
	var bm := CharacterModel.new(brannoc, db)
	check(bm.hp_max() == 28 and brannoc["overrides"]["ac"] == 19 and "defense" in bm.feat_ids() and bm.skill_rank("perception") == 1
		and bm.skill_rank("athletics") == 1, "Brannoc: 28 HP, chain mail and shield with Defense = AC 19 (entered), soldier and fighter skills")
	var ilsa := TemplatePregens.make("c_test0003", list[1], "srd-5.2.1", db)["record"] as Dictionary
	var spells: Dictionary = ilsa["spells"]["wizard"]
	check((spells["spellbook"] as Array).size() == 10 and (spells["prepared"] as Array).size() == 6 and (spells["cantrips"] as Array).size() == 3
		and ilsa["spells"]["magic-initiate"]["list"] == "wizard" and ilsa["overrides"]["ac"] == null
		and CharacterModel.new(ilsa, db).skill_rank("arcana") == 2, "Ilsa: her spellbook, prepared spells and cantrips, Magic Initiate, Scholar's expertise, no entered AC")
	var mara14 := CharacterModel.new(TemplatePregens.make("c_test0004", list[2], "srd-5.1", dbs["srd-5.1"])["record"], dbs["srd-5.1"])
	check(mara14.hp_max() == 27 and mara14.armor_class() == 18 and mara14.ability_mod("DEX") == -1,
		"Mara (2014): 27 HP with a hill dwarf's toughness; chain mail ignores her DEX -1: AC 18")
	var oskar := CharacterModel.new(TemplatePregens.make("c_test0005", list[4], "srd-5.2.1", db)["record"], db)
	check(oskar.armor_class() == 16 and TemplatePregens.armor_class(oskar, "", false) == 14 and TemplatePregens.armor_class(oskar, "hide", false) == 14,
		"Oskar: Unarmored Defense 14, 16 with a shield; hide armor adds at most +2 DEX")
	var lines := TemplatePregens.outline(list[3], "srd-5.2.1", db)
	check(lines[0].contains("expertise ×2 of") and lines[0].contains("weapon_mastery ×2 of club") and str(lines[-1]).begins_with("HP 24"),
		"the outline names each level's choices with their options, then HP and AC (%s)" % lines[0].left(80))


func _test_characters_checked() -> void:
	section("ready-made characters: every rule checked")
	var t := _template(Fx.PACK)
	var list := TemplatePregens.characters(TemplatePregens.load_for(Fx.PACK)["data"])
	var cases := [
		["unknown class \"bard-king\"", func(c: Array) -> void: c[0]["builds"]["srd-5.2.1"]["class"] = "bard-king"],
		["skills: the character has Athletics already", func(c: Array) -> void: c[0]["builds"]["srd-5.2.1"]["picks"]["1"]["skills"] = ["athletics", "survival"]],
		["Arcana is not one of its options", func(c: Array) -> void: c[0]["builds"]["srd-5.2.1"]["picks"]["1"]["skills"] = ["arcana", "survival"]],
		["weapon_mastery: longsword is chosen twice", func(c: Array) -> void: c[0]["builds"]["srd-5.2.1"]["picks"]["1"]["weapon_mastery"] = ["longsword", "longsword", "javelin"]],
		["skills: 1 chosen, 2 expected", func(c: Array) -> void: c[0]["builds"]["srd-5.2.1"]["picks"]["1"]["skills"] = ["survival"]],
		["HP 30 stated, the rules give 28", func(c: Array) -> void: c[0]["builds"]["srd-5.2.1"]["hp"] = 30],
		["AC 18 stated, the rules give 19", func(c: Array) -> void: c[0]["builds"]["srd-5.2.1"]["ac"] = 18],
		["Chain Mail needs heavy armor training", func(c: Array) -> void: c[1]["builds"]["srd-5.2.1"]["armor"] = "chain-mail"],
		["Chain Mail needs Strength 13", func(c: Array) -> void: c[1]["builds"]["srd-5.1"]["armor"] = "chain-mail"],
		["Wizard cantrips: 2 of 3 chosen", func(c: Array) -> void: (c[1]["builds"]["srd-5.2.1"]["spells"]["wizard"]["cantrips"] as Array).pop_back()],
		["Cure Wounds is not on the list", func(c: Array) -> void: c[1]["builds"]["srd-5.2.1"]["spells"]["wizard"]["spellbook"][0] = "cure-wounds"],
		["Elf needs one of its lineages", func(c: Array) -> void: c[1]["builds"]["srd-5.2.1"]["lineage"] = ""],
		["background increases: +2 and +1", func(c: Array) -> void: c[0]["builds"]["srd-5.2.1"]["background_increases"] = {"STR": 2, "DEX": 2}],
		["background increases are no rule of srd-5.1", func(c: Array) -> void: c[0]["builds"]["srd-5.1"]["background_increases"] = {"STR": 2}],
		["the standard array uses 15, 14, 13, 12, 10 and 8", func(c: Array) -> void: c[0]["builds"]["srd-5.2.1"]["scores"]["DEX"] = 15],
		["ability scores by \"manual\"", func(c: Array) -> void: c[0]["builds"]["srd-5.2.1"]["method"] = "manual"],
		["level 2, the template starts at 3", func(c: Array) -> void: c[3]["builds"]["srd-5.1"]["level"] = 2],
		["picks for level 4, which the character does not take", func(c: Array) -> void: c[3]["builds"]["srd-5.2.1"]["picks"]["4"] = {}],
		["champion is no wizard subclass", func(c: Array) -> void: c[1]["builds"]["srd-5.2.1"]["subclass"] = "champion"],
		["no build for srd-5.1", func(c: Array) -> void: (c[2]["builds"] as Dictionary).erase("srd-5.1")],
		["another ready-made character has the same sprite", func(c: Array) -> void: c[4]["sprite"] = c[0]["sprite"]],
		["is not in player_sprites", func(c: Array) -> void: c[4]["sprite"] = "Nobody.png"],
		["4 ready-made characters for parties of up to 5", func(c: Array) -> void: c.pop_back()],
	]
	var missed := PackedStringArray()
	for case: Array in cases:
		var copy: Array = []
		for c in list:
			copy.append(c.duplicate(true))
		(case[1] as Callable).call(copy)
		var typed: Array[Dictionary] = []
		for c: Dictionary in copy:
			typed.append(c)
		var found := PackedStringArray()
		TemplatePregens.check_characters(t, typed, dbs, base.path_join("player_sprites"), found)
		if not _has(found, str(case[0])):
			missed.append("%s (got: %s)" % [case[0], "; ".join(found.slice(0, 3))])
	check(missed.is_empty(), "%d broken builds refused, each with its reason%s" % [cases.size(), (": missed " + "; ".join(missed)) if not missed.is_empty() else ""])
	var npc := t.duplicate(true)
	(_only_enc(npc)["monsters"][0] as Dictionary)["token"] = Fx.SPRITES[0]
	var errors := PackedStringArray()
	TemplatePregens.check_characters(npc, list, dbs, base.path_join("player_sprites"), errors)
	check(_has(errors, "%s is a creature's token in The Brood Chambers" % Fx.SPRITES[0]), "a character's sprite is never a creature's token in the campaign")


func _test_install() -> void:
	section("install: an own map linked, the library map beside it")
	var r := TemplateInstaller.install(Fx.PACK, {"ruleset": "srd-5.2.1", "party_size": 4, "characters": true})
	installs[Fx.PACK] = r
	check(r["ok"] and (r["warnings"] as PackedStringArray).is_empty() and int(r["own_maps"]) == 1 and int(r["linked"]) == 1,
		"installed with its own map (%s)" % (str(r["error"]) if not r["ok"] else "; ".join(r["warnings"])))
	if not r["ok"]:
		return
	var e: Dictionary = CampaignScanner.encounters(CampaignScanner.scan(str(r["dir"])))[0]
	var data: Dictionary = e["data"]
	var main := str(e["map_path"])
	var variant := str(e["path"]).path_join(str((data["variants"] as Array)[0]["file"])) if not (data.get("variants", []) as Array).is_empty() else ""
	check(SafeFiles.is_link(main) and DirAccess.open(main.get_base_dir()).read_link(main) == fx["own"] and str(e["map_file"]).ends_with(" - 23x15.jpg")
		and FileAccess.get_md5(main) == FileAccess.get_md5(fx["own"]), "its map is a link to the template's maps/ file, named with its 23 × 15 grid")
	check(data["map_source"]["kind"] == "ai" and data["map_source"]["template"] == Fx.PACK and data["map_source"]["file"] == _only_enc(_template(Fx.PACK))["own_map"]["file"]
		and data["map_source"]["model"] == "gemini-3.1-flash-image" and CampaignStore.rights_of(main) == "ai",
		"map_source names the template and its file (AI-made: Veo may animate it)")
	check(variant != "" and data["variants"][0]["label"] == TemplateInstaller.LIBRARY_LABEL and data["variants"][0]["source"]["kind"] == "library"
		and SafeFiles.is_link(variant) and DirAccess.open(variant.get_base_dir()).read_link(variant).ends_with(Fx.PACK_MAP.get_file())
		and CampaignStore.rights_of(variant) == CampaignStore.PRIVATE_RIGHTS and (e["maps"] as PackedStringArray).size() == 2,
		"the library map is linked beside it as the variant \"%s\" the DM can switch to (private)" % TemplateInstaller.LIBRARY_LABEL)
	var adv := ConfigManager.load_adventure(CampaignStore.root_dir())
	var own_cal := MapCalibration.from_saved(adv["maps"][e["map_file"]], Vector2(920, 600))
	var lib_cal := MapCalibration.from_saved(adv["maps"][variant.get_file()], Vector2(795, 555))
	check(int(own_cal["cols"]) == 23 and int(own_cal["rows"]) == 15 and is_equal_approx(float(own_cal["cell_px"]), 40.0)
		and int(lib_cal["cols"]) == 22 and absf(float(lib_cal["cell_px"]) - 36.136) < 0.01 and adv["maps"][e["map_file"]]["w"] == 23,
		"both grids are registered (V1's w/h too)")
	var tw: Dictionary = TemplateCheck.check(_template(Fx.PACK), _opts())["encounters"][0]
	var own_state := ConfigManager.load_encounter(str(e["path"]), str(e["map_file"]))
	var lib_state := ConfigManager.load_encounter(str(e["path"]), variant.get_file())
	check(own_state.get_walls() == (tw["walls"] as Array) and lib_state.get_walls() == (tw["library"]["walls"] as Array)
		and own_state.creatures.size() > 0 and e["status"] == "ready", "each map has its own walls; the encounter is prepared and ready")
	var ankheg := (data["creatures"] as Array).filter(func(row: Dictionary) -> bool: return row["srd"] == "ankheg")
	var tok := str(ankheg[0]["token"]) if not ankheg.is_empty() else ""
	var tok_path := str(e["path"]).path_join(tok)
	check(tok.begins_with(TemplateInstaller.TOKEN_PREFIX) and SafeFiles.is_link(tok_path) and FileAccess.get_md5(tok_path) == FileAccess.get_md5(fx["token"])
		and own_state.creatures.filter(func(c: CreatureState) -> bool: return c.token_path.get_file() == tok).size() == 2,
		"the ankhegs wear the template's token: a hidden link to tokens/ in the encounter folder (%s)" % tok)
	var lodge := TemplateInstaller.install(Fx.LODGE, {"ruleset": "srd-5.1"})
	installs[Fx.LODGE] = lodge
	var le: Dictionary = CampaignScanner.encounters(CampaignScanner.scan(str(lodge["dir"])))[0] if lodge["ok"] else {}
	check(lodge["ok"] and (lodge["warnings"] as PackedStringArray).is_empty() and not le.is_empty() and (le["data"]["variants"] as Array).is_empty()
		and SafeFiles.is_link(str(le["map_path"])) and le["status"] == "ready",
		"an encounter whose library map is missing installs on its own map alone, without a warning")
	var plain := TemplateInstaller.install(Fx.PLAIN, {"ruleset": "srd-5.2.1"})
	installs[Fx.PLAIN] = plain
	var pe: Dictionary = CampaignScanner.encounters(CampaignScanner.scan(str(plain["dir"])))[0] if plain["ok"] else {}
	check(plain["ok"] and not pe.is_empty() and pe["data"]["map_source"]["kind"] == "library" and int(plain["own_maps"]) == 0
		and (plain["characters"] as PackedStringArray).is_empty(), "a template without own maps or characters installs as before")
	check(TemplateInstaller.installed().keys().size() == 3 and (TemplateInstaller.installed()[Fx.PACK] as Array).has(r["dir"]),
		"installed() names the campaigns made from each template")
	check(not _links_to_folders(sandbox_abs()), "the sandbox holds no link to a folder")


func _test_characters_installed() -> void:
	section("ready-made characters: the campaign's party")
	var r: Dictionary = installs.get(Fx.PACK, {})
	if not check(not r.is_empty() and r["ok"], "the fixture was installed"):
		return
	var ids: PackedStringArray = r["characters"]
	var scan := CampaignScanner.scan(str(r["dir"]))
	var records := CharacterStore.list()
	var mine := records.filter(func(x: Dictionary) -> bool: return ids.has(str(x["id"])))
	var names := mine.map(func(x: Dictionary) -> String: return str(x["name"]))
	names.sort()
	check(ids.size() == 4 and scan["party"] == ids and names == ["Brannoc Hale", "Ilsa Marrow", "Mara Stonebrow", "Tam Reedwhistle"],
		"the first four of five characters (the party size) are created and form the party")
	var ordinary := mine.all(func(x: Dictionary) -> bool:
		return (x["ruleset"] == "srd-5.2.1" and x["template"]["id"] == Fx.PACK and str(x["sprite"]) in Fx.SPRITES
			and int(x["rev"]) == 1 and x["advancement"]["mode"] == "milestone"))
	check(ordinary, "each is an ordinary character file: the campaign's rules, its library sprite, where it came from")
	var e: Dictionary = CampaignScanner.encounters(scan)[0]
	var starts: Dictionary = e["data"]["party_start"]
	var cells: Array = _only_enc(_template(Fx.PACK))["party_cells"]
	check(starts.get(ids[0]) == cells[0] and starts.get(ids[3]) == cells[3], "each has its start cell on the map")
	var rows := CampaignRun.party_rows(scan["party"], records, starts)
	check((rows["problems"] as PackedStringArray).is_empty() and (rows["rows"] as Array).size() == 4
		and (rows["rows"] as Array).all(func(row: Dictionary) -> bool: return FileAccess.file_exists(str(row["token_path"]))),
		"Run places all four with their sprites")
	var again := TemplateInstaller.install(Fx.PACK, {"ruleset": "srd-5.1", "party_size": 5, "characters": true, "title": "Warrens again"})
	var ids2: PackedStringArray = again["characters"]
	records = CharacterStore.list()
	var sprites := {}
	var unique := true
	for x in records:
		unique = unique and not sprites.has(str(x["sprite"]))
		sprites[str(x["sprite"])] = true
	var copies := records.filter(func(x: Dictionary) -> bool: return ids2.has(str(x["id"])) and str(x["sprite"]).begins_with(PortraitFiles.PREFIX))
	check(again["ok"] and ids2.size() == 5 and copies.size() == 4 and unique
		and copies.all(func(x: Dictionary) -> bool: return FileAccess.file_exists(PortraitFiles.sprites_dir().path_join(str(x["sprite"])))),
		"installed again: every character still has a sprite of its own (four pc_ copies, the fifth sprite was free)")
	var scan2 := CampaignScanner.scan(str(again["dir"]))
	var rows2 := CampaignRun.party_rows(scan2["party"], records, CampaignScanner.encounters(scan2)[0]["data"]["party_start"])
	var linked := CharacterSync.party_rows(rows2["rows"], [] as Array[CreatureState], records)
	check(linked.size() == 5 and linked.all(func(row: Dictionary) -> bool: return ids2.has(str(row.get("character_id", "")))),
		"its party's tokens find its own characters, never the first campaign's")
	var three := TemplateInstaller.install(Fx.PACK, {"ruleset": "srd-5.2.1", "party_size": 3, "characters": true, "title": "Warrens for three"})
	var none := TemplateInstaller.install(Fx.PACK, {"ruleset": "srd-5.2.1", "title": "Warrens, own party"})
	check((three["characters"] as PackedStringArray).size() == 3 and (none["characters"] as PackedStringArray).is_empty()
		and (CampaignScanner.scan(str(none["dir"]))["party"] as PackedStringArray).is_empty(),
		"the party size decides how many are added; without the option none are")


func _test_v1() -> void:
	section("V1's own scanner and loader on the own maps")
	var v1 := _v1_root()
	if v1 == "":
		skip("V1's code is not next to the project (set DND_V1_ROOT): its scanner and loader did not run")
		return
	var dirs := []
	var expect := {}
	for id: String in installs:
		var r: Dictionary = installs[id]
		if not r["ok"]:
			continue
		for e in CampaignScanner.encounters(CampaignScanner.scan(str(r["dir"]))):
			dirs.append(str(e["path"]))
			expect[str(e["path"])] = ConfigManager.load_encounter(str(e["path"]), str(e["map_file"])).creatures.size()
	var out := _python(PROBE, [v1, base] + dirs)
	if not check(not out.is_empty(), "V1's scanner and loader ran on the sandbox"):
		return
	var maps := {}
	for mp: Dictionary in out["folders"].get("campaigns", {}).get("maps", []):
		maps[mp["name"]] = mp
	var adv := ConfigManager.load_adventure(CampaignStore.root_dir())
	var listed := true
	for f: String in adv["maps"]:
		listed = listed and maps.has(f) and maps[f]["w"] == adv["maps"][f]["w"] and maps[f]["h"] == adv["maps"][f]["h"]
	check(listed and maps.size() == (adv["maps"] as Dictionary).size() and maps.keys().any(func(k: String) -> bool: return k.ends_with(" - 23x15.jpg")),
		"V1 lists every own map and library variant with its grid (%d maps)" % maps.size())
	check((out["folders"].get("campaigns", {}).get("tokens", []) as Array).is_empty(), "…and no template token as a token or map of its own")
	var ok := true
	for d: String in dirs:
		ok = ok and (out["encounters"].get(d, {}).get("creatures", []) as Array).size() == int(expect[d])
	check(ok, "V1's loader reads the creatures of all %d encounters" % dirs.size())


func _test_art_texts() -> void:
	section("the art's texts: the map brief and a token's sentences")
	var enc := {"title": "The Far Turn", "read_aloud": [
			{"title": "The turn", "text": "Dust boils over the track. The stands roar."},
			{"title": "The leader", "text": "A rider in red leads the race. Hyenas lope after her."}],
		"notes": {"tactics": ("A great jaguar's head glares from the gate. The jaguars, golden with black rosettes, stalk the "
			+ "riders. Tahra's axe beak carries Tahra, a rider in a red headscarf. Every racing axe beak carries a jockey.")},
		"monsters": [{"srd": "axe-beak", "name": "Tahra's Axe Beak"}, {"srd": "axe-beak", "name": "Racing Axe Beak"},
			{"srd": "panther", "name": "Jaguar"}]}
	check(Array(TemplateArt.brief(enc)["read_aloud"]) == ["Dust boils over the track. The stands roar."],
		"the map's brief takes the first read-aloud text only: the later ones bring the creatures")
	var beak := {"name": "Axe Beak", "size": "Large", "type": "Monstrosity"}
	var tahra := TemplateArt.token_prompt(enc, {"label": "Tahra's Axe Beak"}, beak)
	var racing := TemplateArt.token_prompt(enc, {"label": "Racing Axe Beak"}, beak)
	var jaguar := TemplateArt.token_prompt(enc, {"label": "Jaguar"}, {"name": "Panther", "size": "Medium", "type": "Beast"})
	check(tahra.contains("red headscarf") and not tahra.contains("a jockey") and racing.contains("a jockey")
		and not racing.contains("red headscarf"), "a sentence naming another creature of the encounter by its name is that one's")
	check(jaguar.contains("black rosettes") and not jaguar.contains("glares"),
		"a name owning something (\"the jaguar's head\", a carving) does not make the sentence the creature's")
	check(tahra.contains("simple, uncluttered ground"), "the token asks for a plain ground that sets the creature off")


func _test_tools() -> void:
	section("the art tools: generate_map and generate_token against the mock")
	mock = Mock.new()
	if not check(await mock.call("start", self, sandbox_abs("packs_mock")), "the local Gemini mock started (python3)"):
		return
	var ledger_file := sandbox_abs("packs_ledger.json")
	OS.set_environment("AI_LEDGER", ledger_file)
	OS.set_environment("AI_CAP_USD", "1")
	var ledger := ProjectSettings.globalize_path(LEDGER)
	var png := sandbox_abs("mock_map.png")
	var pic := Image.create(1264, 848, false, Image.FORMAT_RGB8)
	pic.fill(Color(0.4, 0.5, 0.3))
	pic.save_png(png)
	await mock.call("scenario", "png", png)
	var runner: Object = load(RUNNER).new()
	var before: int = (await mock.call("requests")).size()
	var dry := sandbox_abs("packs_dry")
	var code: int = await runner.call("run_map", self, {"template": Fx.PACK, "encounter": "1.1", "sketch": "true", "dry-run": "true", "out": dry})
	var prompt := read_text(dry.path_join("1.1 The Brood Chambers - 23x15.prompt.txt"))
	var sketch := Image.load_from_file(dry.path_join("1.1 The Brood Chambers - 23x15.layout.png"))
	check(code == 0 and (await mock.call("requests")).size() == before and prompt.contains(TemplateArt.MAP_STYLE)
		and prompt.contains("warm amber glow in dark rock") and prompt.contains("The pool in the south-west is 8 feet deep")
		and prompt.contains("23 by 15 squares of 5 feet") and prompt.contains("diagonal hatching is water") and prompt.contains("Features: water (the freezing pool)"),
		"--dry-run: the brief (style line, the campaign's style, terrain, features, the planned 23 × 15 grid), nothing sent")
	check(sketch != null and sketch.get_size() == StandInGrid.expected_px("3:2", "1K") and sketch.get_pixel(5, 50).r < 0.1
		and sketch.get_pixel(sketch.get_width() - 5, 400).r > 0.9, "the layout sketch: the walls black on white, at the 1K size of 3:2")
	runner = load(RUNNER).new()
	code = await runner.call("run_map", self, {"template": Fx.PLAIN, "encounter": "1.1"})
	check(code == 2 and (await mock.call("requests")).size() == before and str(runner.get("lines")[-1]).contains("no spend ledger"),
		"without a ledger nothing is sent")
	OS.set_environment("AI_CAP_USD", "0.05")
	runner = load(RUNNER).new()
	code = await runner.call("run_map", self, {"template": Fx.PLAIN, "encounter": "1.1", "ledger": ledger})
	check(code == 2 and (await mock.call("requests")).size() == before and str(runner.get("lines")[-1]).contains("Refused by the spend ledger: REFUSED"),
		"a ledger that refuses the reservation stops the call")
	OS.set_environment("AI_CAP_USD", "1")
	runner = load(RUNNER).new()
	code = await runner.call("run_map", self, {"template": Fx.PLAIN, "encounter": "1.1", "ledger": ledger})
	var reqs: Array = await mock.call("requests")
	var req: Dictionary = reqs[-1] if reqs.size() > before else {}
	var file := templates.path_join(Fx.PLAIN).path_join("maps/1.1 Raiders at the Far Turn - 47x31.jpg")
	var side := TemplateCheck.sidecar(file)
	var made := Image.load_from_file(file)
	check(code == 0 and reqs.size() == before + 1 and req.get("model") == TemplateArt.MAP_MODEL and req.get("size") == "2K"
		and req.get("aspect") == "3:2" and (req.get("images", []) as Array).is_empty() and req.get("store") == false,
		"one call: Nano Banana 2 at 2K, 3:2, not stored")
	check(made != null and absf(made.get_width() / 47.0 - made.get_height() / 31.0) < 1.0 and MediaFiles.sniff(file)["format"] == "jpeg"
		and FileAccess.file_exists(file.get_base_dir().path_join(CampaignTemplate.IGNORE_FILE)),
		"the JPEG is cut to whole squares (47 × 31) in maps/, which gets its .gdignore")
	var cost := snappedf(StandInCatalog.actual_cost_usd(TemplateArt.MAP_MODEL, {"promptTokenCount": 818, "candidatesTokenCount": 1120,
		"thoughtsTokenCount": 412, "candidatesTokensDetails": [{"modality": "IMAGE", "tokenCount": 1120}]}), 0.0001)
	check(side.get("model") == TemplateArt.MAP_MODEL and int(side.get("cols", 0)) == 47 and int(side.get("rows", 0)) == 31
		and str(side.get("prompt", "")).contains(TemplateArt.MAP_STYLE) and is_equal_approx(float(side.get("cost_usd", -1)), cost)
		and (side.get("calls", []) as Array).size() == 1, "its sidecar: prompt, model, cost ($%.4f) and grid" % cost)
	var entries: Array = JsonCodec.parse(read_text(ledger_file))["data"]["entries"]
	check(entries.size() == 1 and is_equal_approx(float(entries[0]["actual"]), cost) and str(entries[0]["label"]) == "%s/1.1 Raiders at the Far Turn map" % Fx.PLAIN
		and Array(runner.get("lines")).any(func(l: String) -> bool: return l.contains("Spend ledger: $0.07 spent, $0.00 reserved, cap $1.00")),
		"reserved first, committed with the real cost, the ledger's total printed")
	runner = load(RUNNER).new()
	code = await runner.call("run_map", self, {"template": Fx.PLAIN, "encounter": "1.1", "ledger": ledger})
	check(code == 2 and str(runner.get("lines")[-1]).contains("exists. Make it once more with --again"), "an existing map is not made again without --again")
	await _test_tool_again(ledger, png)
	await _test_tool_token(ledger)
	await _test_tool_guard(ledger)
	var leaks := PackedStringArray()
	_scan_for(sandbox_abs(), str(mock.get("key")), leaks)
	_scan_for(templates, str(mock.get("key")), leaks)
	check(leaks.is_empty(), "the API key is in no file the tools wrote (%s)" % ", ".join(leaks))
	mock.call("stop")
	OS.unset_environment("AI_LEDGER")
	OS.unset_environment("AI_CAP_USD")


## The own map of PACK made again with its layout sketch: once more with --again, then no more; failures are counted.
func _test_tool_again(ledger: String, png: String) -> void:
	var before: int = (await mock.call("requests")).size()
	var runner: Object = load(RUNNER).new()
	var code: int = await runner.call("run_map", self, {"template": Fx.PACK, "encounter": "1.1", "ledger": ledger, "sketch": "true", "again": "true"})
	var reqs: Array = await mock.call("requests")
	var req: Dictionary = reqs[-1] if reqs.size() > before else {}
	var images: Array = req.get("images", [])
	check(code == 0 and images.size() == 1 and images[0]["kind"] == "PNG" and str(req.get("prompt", "")).contains("Layout: the attached black-and-white diagram"),
		"--again with --sketch: the layout picture goes along")
	check(TemplateCheck.check(_template(Fx.PACK), _opts())["errors"].is_empty(), "the new own map passes the template's check")
	await mock.call("scenario", "bad_request", png)
	runner = load(RUNNER).new()
	code = await runner.call("run_map", self, {"template": Fx.PACK, "encounter": "1.1", "ledger": ledger, "again": "true"})
	var entries: Array = JsonCodec.parse(read_text(OS.get_environment("AI_LEDGER")))["data"]["entries"]
	check(code == 1 and float(entries[-1]["actual"]) == 0.0 and (TemplateCheck.sidecar(fx["own"]).get("calls", []) as Array).size() == 1,
		"a refused request (HTTP 400) is committed at $0 and is no attempt")
	await mock.call("scenario", "image_safety", png)
	runner = load(RUNNER).new()
	code = await runner.call("run_map", self, {"template": Fx.PACK, "encounter": "1.1", "ledger": ledger, "again": "true"})
	check(code == 1 and (TemplateCheck.sidecar(fx["own"]).get("calls", []) as Array).size() == 2 and FileAccess.file_exists(fx["own"]),
		"a billed answer without a picture counts as the second attempt; the map stays")
	await mock.call("scenario", "png", png)
	before = (await mock.call("requests")).size()
	runner = load(RUNNER).new()
	code = await runner.call("run_map", self, {"template": Fx.PACK, "encounter": "1.1", "ledger": ledger, "again": "true"})
	check(code == 2 and (await mock.call("requests")).size() == before and str(runner.get("lines")[-1]).contains("requested 2 times already"),
		"no third request")


func _test_tool_token(ledger: String) -> void:
	var sq := sandbox_abs("mock_token.png")
	var pic := Image.create(1024, 1024, false, Image.FORMAT_RGB8)
	pic.fill(Color(0.9, 0.9, 0.9))
	pic.fill_rect(Rect2i(200, 200, 624, 624), Color(0.6, 0.2, 0.2))
	pic.save_png(sq)
	await mock.call("scenario", "png", sq)
	var before: int = (await mock.call("requests")).size()
	var runner: Object = load(RUNNER).new()
	var code: int = await runner.call("run_token", self, {"template": Fx.PACK, "encounter": "1.1", "creature": "Brood Mother", "ledger": ledger})
	var reqs: Array = await mock.call("requests")
	var req: Dictionary = reqs[-1] if reqs.size() > before else {}
	var path := templates.path_join(Fx.PACK).path_join("tokens/ankheg.png")
	var tok := Image.load_from_file(path)
	check(code == 0 and req.get("aspect") == "1:1" and req.get("size") == TemplateArt.TOKEN_SIZE and str(req.get("prompt", "")).contains("Ankheg")
		and str(req.get("prompt", "")).contains("Brood Mother"), "the token's prompt: the creature, its stat block and what the adventure says of it")
	check(tok != null and tok.get_width() == TemplateArt.TOKEN_PX and tok.get_pixel(2, 2).a == 0.0 and tok.get_pixel(256, 256).a == 1.0
		and tok.get_pixel(256, 3).a > 0.5, "a round %d px token: transparent outside its circle" % TemplateArt.TOKEN_PX)
	var side := TemplateCheck.sidecar(path)
	check(side.get("creature") == "Ankheg" and side.get("model") == TemplateArt.TOKEN_MODEL and float(side.get("cost_usd", 0.0)) > 0.0,
		"its sidecar: creature, prompt, model, cost")


## While DND_ASSETS_READONLY is set, the tools never write into the shipped templates.
func _test_tool_guard(ledger: String) -> void:
	if not OS.has_environment(ConfigManager.ASSETS_READONLY_ENV):
		skip("DND_ASSETS_READONLY is not set (run through tests/run_tests.sh): the shipped-templates guard did not run")
		return
	CampaignTemplate.dir_override = ""
	var runner: Object = load(RUNNER).new()
	var r: Dictionary = await runner.call("_paid_call", self, {"ledger": ledger}, "/nowhere/x.jpg", TemplateArt.MAP_MODEL, "2K", "x", [],
		"3:2", 0.1, "x")
	var code := int(r["code"])
	CampaignTemplate.dir_override = templates
	check(code == 2 and str(runner.get("lines")[-1]).contains("nothing is written into the shipped templates"),
		"test runs never write into the shipped templates")


func _scan_for(dir: String, needle: String, out: PackedStringArray) -> void:
	if needle.length() < 8 or not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		if FileAccess.get_file_as_string(dir.path_join(f)).contains(needle):
			out.append(f)
	for d in SafeFiles.subfolders(dir):
		_scan_for(dir.path_join(d), needle, out)


## Whether a folder link exists under [param dir] (a recursive delete would follow it).
func _links_to_folders(dir: String) -> bool:
	var da := DirAccess.open(dir)
	if da == null:
		return false
	da.include_hidden = true
	for d in da.get_directories():
		if da.is_link(dir.path_join(d)) or _links_to_folders(dir.path_join(d)):
			return true
	return false
