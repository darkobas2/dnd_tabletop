extends "res://tests/lib/assertions.gd"

## SRD monsters of both rulesets: RulesDB lookups by id, name, challenge rating and search, custom monsters, the table
## creature fields of a stat block (size, speed, initiative, saves for auto-rolled saving throws), roster and campaign
## rows, and token suggestions from the DM's token folders.

var db24: RulesDB
var db14: RulesDB


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	var t0 := Time.get_ticks_msec()
	db24 = RulesDB.load_ruleset("srd-5.2.1", "-")
	db14 = RulesDB.load_ruleset("srd-5.1", "-")
	_test_loading(t0)
	_test_lookups()
	_test_by_cr()
	_test_search()
	_test_custom_monsters()
	_test_creature_fields()
	_test_saves()
	_test_rows()
	_test_every_monster()
	_test_token_suggestions()
	finish()


func _test_loading(t0: int) -> void:
	section("loading")
	check_eq(db24.monster_ids().size(), 331, "SRD 5.2.1: 331 stat blocks")
	check_eq(db14.monster_ids().size(), 317, "SRD 5.1: 317 stat blocks")
	var ms := Time.get_ticks_msec() - t0
	check(ms < 3000, "both rulesets' monsters load in %d ms" % ms)
	check(db24.errors.is_empty() and db14.errors.is_empty(), "no load errors")
	var gw := db24.monster("goblin-warrior")
	check_eq(typeof(gw.get("hp")), TYPE_INT, "numbers are integers")
	check_eq(typeof((gw.get("abilities", {}) as Dictionary).get("DEX")), TYPE_INT, "ability scores are integers")
	check(RulesDB.load_ruleset("srd-5.2.1", "-").monster_index() == db24.monster_index(), "cached with the ruleset")


func _test_lookups() -> void:
	section("lookups")
	check_eq(db24.monster("goblin-warrior").get("name"), "Goblin Warrior", "by id")
	check_eq(db24.monster("Goblin Warrior").get("id"), "goblin-warrior", "by name")
	check_eq(db24.monster("goblin warrior").get("id"), "goblin-warrior", "by name in any case")
	check_eq(db24.monster("Will-o'-Wisp").get("id"), "will-o-wisp", "an apostrophe in the name")
	check_eq(db24.monster("Will-o\u2019-Wisp").get("id"), "will-o-wisp", "a typographic apostrophe too")
	check_eq(db14.monster("Elf, Drow").get("id"), "elf-drow", "a 2014 name with a comma")
	check(db24.monster("Beholder").is_empty(), "not an SRD monster: {}")
	check(db24.monster("goblin").is_empty() and not db14.monster("goblin").is_empty(), "2024 has no plain Goblin, 2014 has")
	var dragon := db24.monster("adult-red-dragon")
	check_eq([dragon.get("ac"), dragon.get("hp"), dragon.get("hp_dice"), dragon.get("cr"), dragon.get("xp")],
		[19, 256, "19d12+133", "17", 18000], "Adult Red Dragon's numbers")
	var rend: Dictionary = (dragon.get("actions", []) as Array).filter(func(a: Dictionary) -> bool:
		return a["name"] == "Rend")[0]
	check_eq(rend.get("attack"), {"type": "melee", "bonus": 14, "reach": 10}, "Rend: its attack")
	check_eq(rend.get("hit"), [{"dice": "1d10+8", "avg": 13, "type": "slashing"}, {"dice": "2d4", "avg": 5, "type": "fire"}],
		"Rend: its damage")
	var breath: Dictionary = (dragon.get("actions", []) as Array).filter(func(a: Dictionary) -> bool:
		return str(a["name"]).begins_with("Fire Breath"))[0]
	check_eq([breath.get("save"), breath.get("recharge"), breath.get("area")],
		[{"ability": "DEX", "dc": 21, "half": true}, 5, {"shape": "cone", "size_ft": 60}], "Fire Breath: save, recharge, area")


func _test_by_cr() -> void:
	section("by challenge rating")
	var quarter := db24.monsters_by_cr(0.25)
	check(quarter.size() > 20, "%d monsters of CR 1/4" % quarter.size())
	check(quarter.all(func(m: Dictionary) -> bool: return m["cr"] == "1/4"), "all of CR 1/4")
	check(quarter.any(func(m: Dictionary) -> bool: return m["id"] == "goblin-warrior"), "the Goblin Warrior among them")
	var span := db14.monsters_by_cr(1, 3)
	var values: Array = span.map(func(m: Dictionary) -> float: return MonsterIndex.cr_value(m["cr"]))
	var sorted_values := values.duplicate()
	sorted_values.sort()
	check(values == sorted_values and values.front() == 1.0 and values.back() == 3.0, "CR 1 to 3, by CR")
	check_eq(MonsterIndex.cr_value("1/8"), 0.125, "CR 1/8 = 0.125")
	check_eq(MonsterIndex.cr_value("30"), 30.0, "CR 30")
	check_eq(MonsterIndex.cr_value("none"), -1.0, "no CR")
	check(db24.monsters_by_cr(31).is_empty(), "nothing above CR 30")


func _test_search() -> void:
	section("search")
	var names := func(list: Array[Dictionary]) -> Array: return list.map(func(m: Dictionary) -> String: return m["name"])
	check_eq(names.call(db24.search_monsters("goblin")).slice(0, 3), ["Goblin Minion", "Goblin Warrior", "Goblin Boss"],
		"goblins first, by CR")
	check(names.call(db24.search_monsters("goblin")).has("Hobgoblin Warrior"), "hobgoblins match inside the name")
	check_eq(names.call(db24.search_monsters("red dragon")),
		["Red Dragon Wyrmling", "Young Red Dragon", "Adult Red Dragon", "Ancient Red Dragon"], "two words, every red dragon")
	check_eq(names.call(db24.search_monsters("lich")).front(), "Lich", "the exact name first")
	check_eq(names.call(db24.search_monsters("LICH")).front(), "Lich", "any case")
	var undead := db24.search_monsters("undead", {"limit": 5})
	check(undead.size() == 5 and undead.all(func(m: Dictionary) -> bool: return m["type"] == "undead"), "by type, limited")
	var wyrmlings := db24.search_monsters("", {"type": "dragon", "cr_max": 2})
	check(not wyrmlings.is_empty() and wyrmlings.all(func(m: Dictionary) -> bool:
		return m["type"] == "dragon" and MonsterIndex.cr_value(m["cr"]) <= 2.0), "filters only: dragons up to CR 2")
	var huge := db14.search_monsters("", {"size": "huge", "cr_min": 10})
	check(not huge.is_empty() and huge.all(func(m: Dictionary) -> bool: return m["size"] == "Huge"), "size filter")
	check(db24.search_monsters("zzz").is_empty(), "no match: empty")
	check_eq(names.call(db24.search_monsters("swarm rat")), ["Swarm of Rats"], "word prefixes")


func _test_custom_monsters() -> void:
	section("custom monsters")
	var dir := sandbox_abs("rules_custom")
	DirAccess.make_dir_recursive_absolute(dir)
	write_text(dir.path_join("my_monsters.json"), JSON.stringify({"rulesets": ["srd-5.2.1"], "monsters": [
		{"id": "eye-tyrant", "name": "Eye Tyrant", "size": "large", "type": "aberration", "ac": 18, "hp": 180,
			"hp_dice": "19d10+76", "speed": {"walk": 0, "fly": 20}, "abilities": {"STR": 10, "DEX": 14, "CON": 18,
			"INT": 17, "WIS": 15, "CHA": 17}, "saves": {"INT": 8, "WIS": 7}, "cr": "13"},
		{"id": "goblin-warrior", "name": "Goblin Warrior", "ac": 16, "hp": 12, "cr": "1/4"},
		{"name": "no id"}]}))
	RulesDB.clear_cache()
	var db := RulesDB.load_ruleset("srd-5.2.1", dir)
	var eye := db.monster("Eye Tyrant")
	check_eq([eye.get("custom"), eye.get("source"), eye.get("size"), eye.get("cr")], [true, "my_monsters.json", "Large", "13"],
		"a custom monster, marked")
	check_eq(eye.get("saves"), {"STR": 0, "DEX": 2, "CON": 4, "INT": 8, "WIS": 7, "CHA": 3}, "its saves completed")
	check_eq(db.monster("goblin-warrior").get("ac"), 16, "same id replaces the SRD's")
	check_eq(db.monster_ids().size(), 332, "one more monster")
	check(db.errors.has("my_monsters.json: monsters entry without an id"), "an entry without an id is reported")
	check(db.search_monsters("eye").front()["id"] == "eye-tyrant", "custom monsters are searched")
	var other := RulesDB.load_ruleset("srd-5.1", dir)
	check(other.monster("eye-tyrant").is_empty(), "the file's rulesets limit where it applies")
	RulesDB.clear_cache()
	db24 = RulesDB.load_ruleset("srd-5.2.1", "-")
	db14 = RulesDB.load_ruleset("srd-5.1", "-")


func _test_creature_fields() -> void:
	section("creature fields")
	var gw := MonsterFields.creature_fields(db24.monster("goblin-warrior"), "srd-5.2.1")
	check_eq([gw["name"], gw["hp"], gw["hp_max"], gw["ac"], gw["speed"], gw["initiative_modifier"], gw["size_category"],
		gw["token_scale"]], ["Goblin Warrior", 10, 10, 15, 30, 2, "Small", 1.0], "Goblin Warrior")
	check_eq(gw["monster"], {"ruleset": "srd-5.2.1", "id": "goblin-warrior", "saves": {"STR": -1, "DEX": 2, "CON": 0,
		"INT": 0, "WIS": -1, "CHA": -1}, "cr": "1/4", "xp": 50}, "what the creature keeps")
	var red := MonsterFields.creature_fields(db24.monster("adult-red-dragon"), "srd-5.2.1")
	check_eq([red["speed"], red["initiative_modifier"], red["size_category"], red["token_scale"]], [80, 12, "Huge", 3.0],
		"a flier moves at its flying speed; 2024 prints Initiative")
	check_eq(MonsterFields.creature_fields(db14.monster("lich"), "srd-5.1")["initiative_modifier"], 3,
		"2014: initiative from Dexterity")
	check_eq(MonsterFields.creature_fields(db14.monster("quipper"), "srd-5.1")["speed"], 40, "a swimmer's swim speed")
	check_eq(MonsterFields.creature_fields(db14.monster("shrieker"), "srd-5.1")["speed"], 0, "a shrieker does not move")
	check_eq(MonsterFields.creature_fields(db24.monster("goblin-warrior"), "srd-5.2.1", 7)["hp"], 7, "rolled HP given")
	for pair: Array in [["goblin-warrior", 1], ["ogre", 2], ["adult-red-dragon", 3], ["ancient-red-dragon", 4],
			["pseudodragon", 1]]:
		var m := db24.monster(pair[0])
		var made := CreatureState.from_dict(MonsterFields.creature_fields(m, "srd-5.2.1"))
		check_eq([MonsterFields.footprint(m), made.get_footprint()], [pair[1], pair[1]], "%s covers %d×%d squares" % [m["name"],
			pair[1], pair[1]])
	var c := CreatureState.from_dict(gw)
	check_eq(c.to_dict().get("monster"), gw["monster"], "the stat block link survives a save")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var rolls := []
	for i in 40:
		rolls.append(MonsterFields.roll_hp(db24.monster("goblin-warrior"), rng))
	check(rolls.all(func(v: int) -> bool: return v >= 3 and v <= 18) and rolls.min() < rolls.max(), "rolled HP within 3d6")
	check_eq(MonsterFields.roll_hp({"hp": 9}), 9, "no dice: the average")


func _test_saves() -> void:
	section("saving throws")
	var c := CreatureState.from_dict(MonsterFields.creature_fields(db24.monster("young-green-dragon"), "srd-5.2.1"))
	check_eq([SaveRolls.bonus(c, "DEX"), SaveRolls.bonus(c, "CON"), SaveRolls.bonus(c, "WIS")], [4, 3, 4],
		"the stat block's saves")
	check_eq(SaveRolls.expr(int(SaveRolls.bonus(c, "DEX"))), "1d20+4", "rolled as 1d20+4")
	var lich14 := CreatureState.from_dict(MonsterFields.creature_fields(db14.monster("lich"), "srd-5.1"))
	check_eq([SaveRolls.bonus(lich14, "CON"), SaveRolls.bonus(lich14, "STR")], [10, 0],
		"2014: listed saves, else the ability modifier")
	var plain := CreatureState.create("Goblin 1", 7)
	check(SaveRolls.bonus(plain, "DEX") == null, "a creature without stat block: unknown")
	var broken := CreatureState.create("Odd", 5)
	broken.apply_fields({"monster": {"saves": "none"}})
	check(SaveRolls.bonus(broken, "DEX") == null, "a broken link: unknown")
	check(MonsterFields.save_bonus(null, "DEX") == null, "no creature: unknown")


func _test_rows() -> void:
	section("roster and campaign rows")
	var token := sandbox_abs("tokens/Goblin_Warrior.png")
	DirAccess.make_dir_recursive_absolute(token.get_base_dir())
	write_text(token, "png")
	var row := MonsterFields.roster_row(db24.monster("goblin-warrior"), "srd-5.2.1", token, 3)
	var made := EncounterState.merge_roster([] as Array[CreatureState], [row] as Array[Dictionary], [] as Array[Dictionary])
	check_eq(made.map(func(x: CreatureState) -> String: return x.name), ["Goblin Warrior 1", "Goblin Warrior 2",
		"Goblin Warrior 3"], "three goblins from one row")
	check_eq([made[0].hp, made[0].hp_max, made[0].ac, made[0].speed, made[0].initiative_modifier, made[0].size_category],
		[10, 10, 15, 30, 2, "Small"], "with the stat block's numbers")
	check_eq(SaveRolls.bonus(made[2], "DEX"), 2, "and its saves")
	check(not row.has("token_scale"), "a Small or Medium row leaves the token's scale alone")
	var ogre_row := MonsterFields.roster_row(db24.monster("ogre"), "srd-5.2.1", token, 1)
	var ogre := EncounterState.merge_roster([] as Array[CreatureState], [ogre_row] as Array[Dictionary],
		[] as Array[Dictionary])[0]
	check_eq([ogre.size_category, ogre.get_footprint(), ogre.token_scale], ["Large", 2, 2.0],
		"a Large ogre takes 2×2 squares, drawn at V1's 200 %")
	check_eq(MonsterFields.encounter_row(db24.monster("ogre"), "srd-5.2.1", "Ogre.png").get("size"), 200,
		"its encounter row keeps the size for the classic app")
	var enc_dir := sandbox_abs("campaign/01 Chapter/01 Ambush")
	DirAccess.make_dir_recursive_absolute(enc_dir)
	copy_file(token, enc_dir.path_join("Goblin_Warrior.png"))
	var erow := MonsterFields.encounter_row(db24.monster("Goblin Warrior"), "srd-5.2.1", "Goblin_Warrior.png", 4)
	check_eq([erow["token"], erow["name"], erow["count"], erow["hp"], erow["ac"], erow["srd"], erow.has("size")],
		["Goblin_Warrior.png", "Goblin Warrior", 4, 10, 15, "goblin-warrior", false], "an encounter.json row")
	erow["positions"] = [[2, 3]]
	var rows: Dictionary = CampaignRun.creature_rows(enc_dir, {"creatures": [erow]})
	check_eq(rows["count"], 4, "the campaign reads it")
	var placed := EncounterState.merge_roster([] as Array[CreatureState], rows["rows"], [] as Array[Dictionary])
	check_eq([placed[0].position, placed[0].initiative_modifier], [Vector2i(2, 3), 2], "placed with its initiative")
	check_eq(SaveRolls.bonus(placed[3], "WIS"), -1, "campaign creatures keep their stat block's saves")
	copy_file(token, enc_dir.path_join("Skeleton.png"))
	var big := MonsterFields.encounter_row(db24.monster("minotaur-skeleton"), "srd-5.2.1", "Skeleton.png", 1)
	var small := MonsterFields.encounter_row(db24.monster("skeleton"), "srd-5.2.1", "Skeleton.png", 3)
	var bone_rows: Array[Dictionary] = CampaignRun.creature_rows(enc_dir, {"creatures": [big, small]})["rows"]
	var first := EncounterState.merge_roster([] as Array[CreatureState], bone_rows, [] as Array[Dictionary])
	var kept: Array[CreatureState] = []
	for c in first:
		if c.name != "Skeleton 3":
			kept.append(c)
	var again := EncounterState.merge_roster(kept, bone_rows, [] as Array[Dictionary])
	check_eq(again.map(func(c: CreatureState) -> String: return "%s %.1f" % [c.name, c.token_scale]),
		["Minotaur Skeleton 2.0", "Skeleton 1 1.0", "Skeleton 2 1.0", "Skeleton 3 1.0"],
		"a Large group sharing its token with a Medium one: merged again after a copy was removed, the skeletons stay Medium")


func _test_every_monster() -> void:
	section("every stat block")
	for pair: Array in [[db24, "srd-5.2.1"], [db14, "srd-5.1"]]:
		var db: RulesDB = pair[0]
		var bad := PackedStringArray()
		for id in db.monster_ids():
			var m := db.monster(id)
			var f := MonsterFields.creature_fields(m, pair[1])
			var saves: Dictionary = f["monster"]["saves"]
			if f["hp"] < 1 or f["ac"] < 1 or f["speed"] < 0 or saves.size() != 6 or MonsterFields.footprint(m) < 1 \
					or MonsterIndex.cr_value(m["cr"]) < 0.0:
				bad.append(id)
		check_eq(bad, PackedStringArray(), "%s: every stat block makes a creature" % pair[1])


func _test_token_suggestions() -> void:
	section("token suggestions")
	var files := PackedStringArray()
	for f in ["Bandit", "Bugbear", "Death_Knight", "Dire_Wolf", "Dragon_Black", "Dragon_Blue", "Dragon_Green", "Dragon_Red", "Dragon_White",
			"Drow", "Fire_Giant", "Frost_Giant", "Giant_Rat", "Goblin", "Goblin_Boss", "Goblin_Mob1", "Goblin_Warrior",
			"Hill_Giant", "Hobgoblin", "Iron_Golem", "Ogre", "Skeleton", "Vampire", "Zombie"]:
		files.append("monster_tokens/%s.png" % f)
	for f in ["Air_Elemental", "Bat_Familiar", "Bear", "Giant_Rat", "Giant_Spider", "Mage_Hand", "Spider_Familiar",
			"Spiritual_Weapon", "Warhorse", "Wolf"]:
		files.append("summon_tokens/%s.png" % f)
	var cases := {
		"Adult Red Dragon": "monster_tokens/Dragon_Red.png", "Red Dragon Wyrmling": "monster_tokens/Dragon_Red.png",
		"Goblin Warrior": "monster_tokens/Goblin_Warrior.png", "Goblin Minion": "monster_tokens/Goblin.png",
		"Goblin Boss": "monster_tokens/Goblin_Boss.png", "Hobgoblin Captain": "monster_tokens/Hobgoblin.png",
		"Bugbear Warrior": "monster_tokens/Bugbear.png", "Ogre Zombie": "monster_tokens/Zombie.png",
		"Warhorse Skeleton": "monster_tokens/Skeleton.png", "Vampire Spawn": "monster_tokens/Vampire.png",
		"Giant Rat": "monster_tokens/Giant_Rat.png", "Swarm of Rats": "monster_tokens/Giant_Rat.png",
		"Clay Golem": "monster_tokens/Iron_Golem.png", "Elf, Drow": "monster_tokens/Drow.png",
		"Winter Wolf": "summon_tokens/Wolf.png", "Dire Wolf": "monster_tokens/Dire_Wolf.png",
		"Brown Bear": "summon_tokens/Bear.png", "Air Elemental": "summon_tokens/Air_Elemental.png",
		"Bat": "summon_tokens/Bat_Familiar.png", "Spider": "summon_tokens/Giant_Spider.png",
		"Ancient Brass Dragon": "", "Stone Giant": "", "Mage": "", "Tough Boss": "", "Lich": "",
		"Giant Fire Beetle": "", "Knight": "", "Half-Red Dragon Veteran": "", "Rat": "monster_tokens/Giant_Rat.png",
	}
	for name: String in cases:
		check_eq(MonsterTokens.suggest(name, files), cases[name], "%s -> %s" % [name, cases[name] if cases[name] != "" else "none"])
	check_eq(MonsterTokens.words("Swarm of Wolves"), PackedStringArray(["swarm", "wolf"]), "words: singular, no 'of'")
	var base := asset_file("")
	if not DirAccess.dir_exists_absolute(base.path_join("monster_tokens")):
		skip("the DM's monster_tokens folder is not next to the project")
		return
	var red := MonsterTokens.find("Adult Red Dragon", base)
	check((red.ends_with("monster_tokens/Adult_Red_Dragon.png") or red.ends_with("monster_tokens/Dragon_Red.png"))
		and FileAccess.file_exists(red), "the DM's red dragon token (%s)" % red.get_file())
	var suggested := 0
	var effects := PackedStringArray()
	for id in db24.monster_ids():
		var path := MonsterTokens.find(str(db24.monster(id)["name"]), base)
		if path != "":
			suggested += 1
			if path.get_file() in ["Mage_Hand.png", "Spiritual_Weapon.png"]:
				effects.append(id)
	check(suggested >= 60, "%d of 331 SRD 5.2.1 monsters get a token from the DM's folders" % suggested)
	check_eq(effects, PackedStringArray(), "never a spell effect's token")
