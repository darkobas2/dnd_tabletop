extends "res://tests/lib/assertions.gd"

## AdventureRoster: V1 "tokens"/"player_sprites" rows read and written exactly as V1 writes them
## (hidden rows and unknown keys preserved), saved-creature matching, launch rows for the merge,
## and a lossless round trip through ConfigManager.update_adventure.
## Run: godot --headless --path . -s res://tests/launcher/test_roster.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")

var base: String
var scanner: AssetScanner
var saved: Array[CreatureState] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	base = Fixture.build(self, "roster")
	scanner = AssetScanner.new(base)
	scanner.scan_all()
	saved = ConfigManager.load_encounter(base.path_join("map_library/Forest")).creatures
	_test_load()
	_test_edits()
	_test_launch_rows()
	_test_v1_format()
	_test_round_trip()
	reset_sandbox()
	finish()


func _cfg() -> Dictionary:
	return JsonCodec.parse(read_text(base.path_join("map_library/config.json")))["data"]


func _test_load() -> void:
	section("rows from the adventure config")
	var r := AdventureRoster.new()
	var cfg := _cfg()
	r.load(cfg, scanner, saved)
	check(r.rows.size() == 9 and r.token_rows().size() == 4 and r.party_rows().size() == 5, "4 token rows + 5 party rows (%d)" % r.rows.size())
	var beholder := r.find_row("Beholder.png", "token")
	check(beholder["name"] == "Beholder" and beholder["count"] == 1 and beholder["size"] == 134 and beholder["hp"] == 10
		and beholder["ac"] == 10 and beholder["is_player"] == false, "V1 token row fields read")
	check(beholder["token_path"] == "/home/darkobas/Pictures/DND/monster_tokens/Beholder.png" and beholder["saved"] == 1,
		"a row takes the saved creatures' own token_path (matched by file name) and counts them")
	check(beholder["art_path"] == scanner.find_token("Beholder.png").path or beholder["art_path"] == beholder["token_path"],
		"the icon comes from an existing file")
	var elf2 := r.find_row("Elf_Cleric2.png", "party")
	check(elf2["kind"] == "party" and elf2["level"] == 1 and elf2["hp"] == 20 and elf2["ac"] == 12 and elf2["size"] == 137
		and elf2["familiar"] == "" and elf2["saved"] == 1 and elf2["is_player"], "V1 party row fields read")
	check(r.new_count() == 0 and not r.dirty, "an unchanged roster adds nothing and is not dirty")
	# hidden entries, unknown keys, missing names
	cfg["tokens"]["Goblin.png"] = {"count": 0, "size": 100, "name": "Gob", "hp": 7, "ac": 15, "is_player": false}
	cfg["tokens"]["Ancient_Red_Dragon.png"] = {"count": 2, "size": 300, "name": "", "hp": 500, "ac": 22, "is_player": false, "cr": 24}
	cfg["tokens"]["Ghost_Of_A_File.png"] = {"count": 1, "size": 100, "name": "Ghost", "hp": 10, "ac": 10, "is_player": false}
	cfg["player_sprites"]["Human_Fighter.png"] = {"enabled": false, "name": "Benched", "level": 3, "hp": 30, "ac": 16, "size": 100, "familiar": ""}
	cfg["player_sprites"]["Elf_Cleric3.png"]["familiar"] = base.path_join("summon_tokens/Owl_Familiar.png")
	var r2 := AdventureRoster.new()
	r2.load(cfg, scanner, saved)
	check(r2.find_row("Goblin.png", "token").is_empty() and r2.find_row("Human_Fighter.png", "party").is_empty(),
		"count-0 token rows and disabled party rows are not shown")
	var dragon := r2.find_row("Ancient_Red_Dragon.png", "token")
	check(dragon["name"] == "Ancient Red" and dragon["count"] == 2 and dragon["extra"] == {"cr": 24},
		"empty name -> NameUtils (V1 name); unknown sub-keys kept in extra")
	var ghost := r2.find_row("Ghost_Of_A_File.png", "token")
	check(not ghost.is_empty() and ghost["token_path"] == "" and r2.missing_art_rows().size() == 1, "a row without an image is kept and flagged")
	check(r2.new_count() == 3, "2 new dragons + Elf Cleric's owl familiar (the ghost row is not launched): %d" % r2.new_count())
	var out_tokens := r2.to_tokens()
	check(out_tokens.has("Goblin.png") and out_tokens["Goblin.png"]["count"] == 0 and out_tokens["Ancient_Red_Dragon.png"]["cr"] == 24,
		"hidden rows and extra keys are written back")
	check(r2.to_player_sprites()["Human_Fighter.png"]["enabled"] == false, "disabled party rows are written back verbatim")
	check_eq(r2.to_tokens().keys(), cfg["tokens"].keys(), "token key order = file order")
	check(r2.launch_party()[4]["familiar"].ends_with("Owl_Familiar.png"), "party launch rows carry the familiar path")


func _test_edits() -> void:
	section("adding, removing, clearing")
	var r := AdventureRoster.new()
	r.load(_cfg(), scanner, saved)
	var goblin := scanner.find_token("Goblin.png")
	var row := r.add_token(goblin)
	check(row["name"] == "Goblin" and row["count"] == 1 and row["hp"] == 10 and row["ac"] == 10 and row["size"] == 100 and r.dirty,
		"a library click adds a V1-default row")
	check(r.rows[4] == row and r.rows[5]["kind"] == "party", "monster rows stay before the party")
	var again := r.add_token(goblin)
	check(again == row and row["count"] == 2 and r.new_count() == 2, "a second click raises Qty")
	var beholder := r.find_row("Beholder.png", "token")
	r.add_token(scanner.find_token("Beholder.png"))
	check(beholder["count"] == 2 and r.new_count() == 3, "adding a saved token: Qty = saved + 1, one new copy")
	var elf := scanner.find_token("Elf_Cleric.png", "player")
	check(r.add_party_member(elf).is_empty() and r.party_rows().size() == 5, "a sprite already in the party is not added twice")
	var fighter := r.add_party_member(scanner.find_token("Human_Fighter.png", "player"))
	check(fighter["name"] == "Human Fighter" and fighter["hp"] == 20 and fighter["ac"] == 12 and fighter["level"] == 1 and r.has_party_member("Human_Fighter.png"),
		"a new party member gets V1's party defaults")
	r.remove_row(row)
	check(r.find_row("Goblin.png", "token").is_empty() and not r.to_tokens().has("Goblin.png"), "removing a row drops it from the file too")
	r.dirty = false
	r.clear()
	check(r.rows.is_empty() and r.dirty and r.to_tokens().is_empty() and r.to_player_sprites().is_empty(), "clear empties both sections")
	# re-adding a hidden (count 0) token restores its saved settings with Qty 1
	var cfg := _cfg()
	cfg["tokens"]["Goblin.png"] = {"count": 0, "size": 150, "name": "Gob", "hp": 7, "ac": 15, "is_player": false}
	var r2 := AdventureRoster.new()
	r2.load(cfg, scanner, saved)
	var gob := r2.add_token(goblin)
	check(gob["count"] == 1 and gob["name"] == "Gob" and gob["hp"] == 7 and gob["size"] == 150, "re-adding a Qty-0 token restores its settings with Qty 1")


func _test_launch_rows() -> void:
	section("rows for the launch merge")
	var r := AdventureRoster.new()
	r.load(_cfg(), scanner, saved)
	var rows := r.launch_rows()
	check(rows.size() == 4 and not rows[0].has("size") and rows[0]["count"] == 1 and rows[0]["token_path"] == "/home/darkobas/Pictures/DND/monster_tokens/Beholder.png",
		"saved tokens: no size passed (their creatures keep their own scale)")
	r.find_row("Beholder.png", "token")["size_set"] = true
	check(r.launch_rows()[0]["size"] == 134, "a size picked now is passed (applies to the saved creatures too)")
	r.add_token(scanner.find_token("Goblin.png"))
	var gob_row: Dictionary = r.launch_rows()[4]
	check(gob_row["size"] == 100 and gob_row["hp"] == 10 and gob_row["name"] == "Goblin", "new tokens pass their size")
	var beholder := r.find_row("Beholder.png", "token")
	beholder["count"] = 0
	check(r.launch_rows()[0]["count"] == 1, "Qty never goes below the saved count")
	var party := r.launch_party()
	check(party.size() == 5 and party[0]["enabled"] == true and party[0]["name"] == "Artificer" and not party[0].has("size"), "party rows: enabled, no size for saved PCs")
	var no_saved := AdventureRoster.new()
	no_saved.load(_cfg(), scanner, [])
	check(no_saved.launch_rows()[0]["size"] == 134 and no_saved.launch_party()[0]["size"] == 170 and no_saved.new_count() == 9,
		"without saved creatures every row is new and carries its V1 size")
	# familiars are launched too: counted as new until a saved creature uses the summon token
	var fam := AdventureRoster.new()
	fam.load(_cfg(), scanner, saved)
	var owl_path := base.path_join("summon_tokens/Owl_Familiar.png")
	fam.find_row("Artificer.png", "party")["familiar"] = owl_path
	fam.find_row("Elf_Cleric.png", "party")["familiar"] = owl_path
	check(fam.new_count() == 2, "two party rows with a familiar: 2 new creatures (%d)" % fam.new_count())
	var owl := CreatureState.create("Owl Familiar (Artificer)", 1, 1)
	owl.token_path = owl_path
	var with_owl: Array[CreatureState] = saved.duplicate()
	with_owl.append(owl)
	fam.set_saved(with_owl, scanner)
	check(fam.new_count() == 1, "a saved familiar is reused: 1 new (%d)" % fam.new_count())


func _test_v1_format() -> void:
	section("V1 byte format")
	var r := AdventureRoster.new()
	r.load(_cfg(), scanner, saved)
	var tokens := r.to_tokens()
	var expected := "{\n    \"count\": 1,\n    \"size\": 134,\n    \"name\": \"Beholder\",\n    \"hp\": 10,\n    \"ac\": 10,\n    \"is_player\": false\n}"
	check(JsonCodec.stringify(tokens["Beholder.png"]) == expected, "token row: V1 key order and int types")
	var party := r.to_player_sprites()
	var expected_p := "{\n    \"enabled\": true,\n    \"name\": \"Elf Cleric\",\n    \"level\": 1,\n    \"hp\": 20,\n    \"ac\": 12,\n    \"size\": 137,\n    \"familiar\": \"\"\n}"
	check(JsonCodec.stringify(party["Elf_Cleric2.png"]) == expected_p, "party row: V1 key order and types")
	check(JsonCodec.stringify(tokens) == JsonCodec.stringify(_cfg()["tokens"]) and JsonCodec.stringify(party) == JsonCodec.stringify(_cfg()["player_sprites"]),
		"an unchanged roster serializes byte-identically to the V1 file")


func _test_round_trip() -> void:
	section("lossless read-modify-write of the adventure config")
	var path := base.path_join("map_library/config.json")
	var before := read_text(path)
	var r := AdventureRoster.new()
	r.load(_cfg(), scanner, saved)
	var err := ConfigManager.update_adventure(base.path_join("map_library"), {"tokens": r.to_tokens(), "player_sprites": r.to_player_sprites()})
	check(err == OK and read_text(path) == before, "writing an unchanged roster leaves the file byte-identical")
	r.add_token(scanner.find_token("Goblin.png"))
	r.find_row("Cultist.png", "token")["count"] = 3
	err = ConfigManager.update_adventure(base.path_join("map_library"), {"tokens": r.to_tokens(), "player_sprites": r.to_player_sprites()})
	var after := _cfg()
	var before_d: Dictionary = JsonCodec.parse(before)["data"]
	check(err == OK and after["tokens"]["Goblin.png"] == {"count": 1, "size": 100, "name": "Goblin", "hp": 10, "ac": 10, "is_player": false}
		and after["tokens"]["Cultist.png"]["count"] == 3, "edits land in tokens{}")
	var same := true
	for k in ["maps", "creatures", "effects", "walls", "player_sprites"]:
		same = same and after[k] == before_d[k]
	check(same and after.keys() == before_d.keys(), "maps, creatures, effects, walls and player_sprites untouched; key order kept")
	check(read_text(path).contains("\"scale\": 1.47"), "V1 float literal 1.47 re-emitted verbatim")
