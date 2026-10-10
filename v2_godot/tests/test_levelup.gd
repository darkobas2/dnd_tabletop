extends "res://tests/lib/assertions.gd"

## Taking levels and undoing them in both editions: HP fixed or rolled (and the current HP), feats and ASIs (Epic Boons
## beyond 20), Fighting Style feats, spells known, spellbook and prepared lists, swaps, Mystic Arcanum, multiclassing with
## its prerequisites (a warning, never a block), the options of every kind of choice, the undo stack, an adopted party
## character's entered max HP, spell lists shorter than the table and the highest level.

const Rules := preload("res://tests/test_rules.gd")

var db24: RulesDB
var db14: RulesDB


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	db24 = RulesDB.load_ruleset("srd-5.2.1", "-")
	db14 = RulesDB.load_ruleset("srd-5.1", "-")
	_test_wizard_2024()
	_test_feats_and_asi()
	_test_multiclass()
	_test_epic_boon()
	_test_spell_picks()
	_test_options()
	_test_undo_stack()
	_test_entered_hp()
	_test_short_lists()
	_test_highest_level()
	finish()


func rec(ruleset: String, plan: Array, base: Dictionary = {}, extra: Dictionary = {}) -> Dictionary:
	var r := Rules.char_rec(ruleset, plan, base, extra)
	var m := CharacterModel.new(r, _db(ruleset))
	if not r.has("state"):
		r["state"] = CharacterRecord.empty_state(m.hp_max())
	return r


func _db(ruleset: String) -> RulesDB:
	return db24 if ruleset == "srd-5.2.1" else db14


func level(r: Dictionary, class_id: String, picks: Dictionary, hp: Dictionary = {"method": "fixed"}, subclass: String = "") -> Dictionary:
	var db := _db(str(r["ruleset"]))
	var plan := LevelUpPlan.plan(CharacterModel.new(r, db), class_id, subclass)
	return LevelUp.take(r, plan, hp, picks, db)


func key_of(the_plan: Dictionary, type: String) -> String:
	for c: Dictionary in the_plan["choices"]:
		if c["type"] == type:
			return str(c["key"])
	return ""


func _test_wizard_2024() -> void:
	section("2024 wizard 5 -> 6")
	var r := rec("srd-5.2.1", [["wizard", 5, "evoker"]], {"INT": 17, "CON": 14}, {"spells": {"wizard": {
		"cantrips": ["fire-bolt", "light", "mage-hand"], "spellbook": ["shield", "sleep", "magic-missile", "web", "fireball", "misty-step"],
		"prepared": ["shield", "magic-missile"]}}})
	r["state"]["hp"] = 20
	var m := CharacterModel.new(r, db24)
	var plan := LevelUpPlan.plan(m, "wizard")
	check_eq([plan["level"], plan["hp"]["gain_fixed"], plan["hp"]["roll"]], [6, 6, "1d6"], "level 6: fixed 4 + CON 2, or 1d6 + 2")
	var prep: Dictionary = {}
	for c: Dictionary in plan["choices"]:
		if c["type"] == "prepared":
			prep = c
	check(not prep.is_empty() and prep["optional"] and prep["from"] == "spellbook" and prep["count"] == 10,
		"the prepared list (10 at 6) may be updated, from the spellbook")
	var picks := {"spellbook": ["counterspell", "haste"], "prepared": ["shield", "magic-missile", "fireball", "counterspell"]}
	check_eq(LevelUpPlan.validate(m, plan, picks), PackedStringArray(), "a legal pick has no warnings")
	var up := LevelUp.take(r, plan, {"method": "fixed"}, picks, db24)
	var um := CharacterModel.new(up, db24)
	check_eq([um.total_level(), um.hp_max() - m.hp_max(), up["state"]["hp"]], [6, 6, 26], "level 6, +6 max HP, the current HP too")
	check_eq(Array(up["spells"]["wizard"]["spellbook"]).slice(-2), ["counterspell", "haste"], "two spellbook spells")
	check_eq(up["spells"]["wizard"]["prepared"], ["shield", "magic-missile", "fireball", "counterspell"], "the prepared list is replaced")
	check(str(up["level_log"][-1].get("at", "")) != "" and up["level_log"][-1]["choices"]["spellbook"] == ["counterspell", "haste"],
		"the level log keeps the picks and when")
	check(LevelUp.can_undo(up) and LevelUp.last(up)["level"] == 6 and LevelUp.last(up)["hp_gain"] == 6, "an undo entry")
	var rolled := LevelUp.take(r, plan, {"method": "roll", "die": 1}, {}, db24)
	check_eq(CharacterModel.new(rolled, db24).hp_max() - m.hp_max(), 3, "a rolled 1 + CON 2")
	var back := LevelUp.undo(up, db24)
	var bm := CharacterModel.new(back, db24)
	check_eq([bm.total_level(), back["state"]["hp"], back["spells"], back.has(LevelUp.UNDO_KEY)], [5, 20, r["spells"], false],
		"undo: level 5, the HP gained taken off, the spells as they were")
	var down := r.duplicate(true)
	down["state"]["hp"] = 0
	check_eq(level(down, "wizard", {})["state"]["hp"], 0, "a creature at 0 HP stays there")


func _test_feats_and_asi() -> void:
	section("feats and ability score increases")
	var f := rec("srd-5.2.1", [["fighter", 3, "champion"]], {"STR": 16, "CON": 14})
	var plan := LevelUpPlan.plan(CharacterModel.new(f, db24), "fighter")
	var feat_key := key_of(plan, "feat")
	var wm_key := key_of(plan, "weapon_mastery")
	var up := LevelUp.take(f, plan, {"method": "fixed"}, {feat_key: "ability-score-improvement", "feat": "ability-score-improvement",
		"asi": {"STR": 2}, wm_key: ["longsword"]}, db24)
	var um := CharacterModel.new(up, db24)
	check_eq([um.ability_score("STR"), um.feat_ids().has("ability-score-improvement")], [18, true], "2024 level 4: the ASI feat, STR 18")
	check_eq(up["level_log"][-1]["choices"][wm_key], ["longsword"], "the new weapon mastery is in the level log")
	var g := LevelUp.take(f, plan, {"method": "fixed"}, {"feat": "grappler", "feat_increase": {"STR": 1}}, db24)
	check_eq([CharacterModel.new(g, db24).ability_score("STR"), CharacterModel.new(g, db24).feat_ids().has("grappler")], [17, true],
		"Grappler: its own +1 Strength")
	check_eq(LevelUp.feat_increase(db24.feat("grappler")), {"abilities": PackedStringArray(["STR", "DEX"]), "max": 20},
		"Grappler raises Strength or Dexterity, to 20")
	var rogue := rec("srd-5.1", [["rogue", 3]], {"DEX": 16})
	var r14 := level(rogue, "rogue", {"asi": {"DEX": 1, "CON": 1}})
	check_eq([CharacterModel.new(r14, db14).ability_score("DEX"), CharacterModel.new(r14, db14).ability_score("CON")], [17, 11],
		"2014 level 4: +1 / +1")
	var style := LevelUpPlan.plan(CharacterModel.new(rec("srd-5.2.1", [["fighter", 0]]), db24), "fighter")
	var first := LevelUp.take(rec("srd-5.2.1", [["fighter", 0]]), style, {"method": "max"}, {key_of(style, "fighting_style"): "defense"}, db24)
	check(CharacterModel.new(first, db24).feat_ids().has("defense"), "2024: a Fighting Style is a feat")
	var style14 := LevelUpPlan.plan(CharacterModel.new(rec("srd-5.1", [["fighter", 0]]), db14), "fighter")
	var first14 := LevelUp.take(rec("srd-5.1", [["fighter", 0]]), style14, {"method": "max"}, {key_of(style14, "fighting_style"): "defense"}, db14)
	check(not CharacterModel.new(first14, db14).feat_ids().has("defense") and first14["level_log"][-1]["choices"]["fighting_style"] == "defense",
		"2014: a Fighting Style is a feature option, kept in the level log")
	check_eq(first["state"]["hp"], CharacterModel.new(first, db24).hp_max(), "a first level starts at full HP")


func _test_multiclass() -> void:
	section("multiclassing")
	var mira := rec("srd-5.2.1", [["wizard", 5]], {"INT": 17, "DEX": 14, "STR": 8, "CON": 14})
	var m := CharacterModel.new(mira, db24)
	var fighter := LevelUpPlan.plan(m, "fighter")
	check(fighter["warnings"].is_empty() and fighter["new_class"], "DEX 14 is enough for Fighter")
	var up := LevelUp.take(mira, fighter, {"method": "fixed"}, {key_of(fighter, "fighting_style"): "archery",
		key_of(fighter, "weapon_mastery"): ["longbow", "shortsword", "dagger"]}, db24)
	var um := CharacterModel.new(up, db24)
	check_eq([um.class_levels(), um.hp_max() - m.hp_max(), Array(um.class_ids())], [{"wizard": 5, "fighter": 1}, 8, ["wizard", "fighter"]],
		"wizard 5 / fighter 1: d10 fixed 6 + CON 2, not the maximum")
	check_eq(Array(um.spell_slots()), [4, 3, 2, 0, 0, 0, 0, 0, 0], "the slots stay the wizard's")
	var paladin := LevelUpPlan.plan(m, "paladin")
	check(not paladin["warnings"].is_empty() and paladin["warnings"][0].contains("paladin needs STR 13"),
		"Paladin needs STR 13 and CHA 13: a warning")
	var pal := LevelUp.take(mira, paladin, {"method": "fixed"}, {}, db24)
	check_eq(CharacterModel.new(pal, db24).class_levels(), {"wizard": 5, "paladin": 1}, "…the DM may take it anyway (D6)")
	var cleric14 := rec("srd-5.1", [["cleric", 3, "life-domain"]], {"WIS": 16, "STR": 13, "CHA": 13})
	var p14 := LevelUpPlan.plan(CharacterModel.new(cleric14, db14), "paladin")
	check(p14["warnings"].is_empty(), "2014 cleric 3 with STR and CHA 13 may become a paladin")
	var cp := LevelUp.take(cleric14, p14, {"method": "fixed"}, {}, db14)
	check_eq(Array(CharacterModel.new(cp, db14).spell_slots()).slice(0, 3), [4, 2, 0],
		"2014 cleric 3 / paladin 1: caster level 3 (a paladin 1 adds nothing)")


func _test_epic_boon() -> void:
	section("Epic Boon at 19")
	var rogue := rec("srd-5.2.1", [["rogue", 18]], {"DEX": 20})
	var plan := LevelUpPlan.plan(CharacterModel.new(rogue, db24), "rogue")
	var opts := LevelUp.options(CharacterModel.new(rogue, db24), {"type": "feat", "category": "epic_boon", "total_level": 19}, "rogue")
	check(opts[0]["category"] == "epic_boon" and opts.any(func(o: Dictionary) -> bool: return o["id"] == "ability-score-improvement"),
		"Epic Boons first, then any feat the character qualifies for")
	check_eq(LevelUp.feat_increase(db24.feat("boon-of-fate")), {"abilities": PackedStringArray(CharacterModel.ABILITIES), "max": 30},
		"a boon raises any ability, to 30")
	var up := LevelUp.take(rogue, plan, {"method": "fixed"}, {"feat": "boon-of-fate", "feat_increase": {"DEX": 1, "max": 30}}, db24)
	check_eq(CharacterModel.new(up, db24).ability_score("DEX"), 21, "DEX 21 (beyond 20)")
	var lvl4 := LevelUp.options(CharacterModel.new(rec("srd-5.2.1", [["rogue", 3]]), db24), {"type": "feat", "category": "general"}, "rogue")
	var boon: Dictionary = lvl4.filter(func(o: Dictionary) -> bool: return o["id"] == "boon-of-fate")[0]
	check(boon["note"] == "needs level 19", "an Epic Boon at level 4 is marked")


func _test_spell_picks() -> void:
	section("spells known, swaps and Mystic Arcanum")
	var bard := rec("srd-5.2.1", [["bard", 4]], {"CHA": 16}, {"spells": {"bard": {"cantrips": ["vicious-mockery", "light"],
		"known": ["charm-person", "healing-word", "thunderwave", "heroism", "shatter"]}}})
	var plan := LevelUpPlan.plan(CharacterModel.new(bard, db24), "bard")
	var picks := {"spells": ["hypnotic-pattern", "fear"], "spell_swap": {"out": "charm-person", "in": "sleep"},
		"cantrip_swap": {"out": "vicious-mockery", "in": "minor-illusion"}}
	check_eq(LevelUpPlan.validate(CharacterModel.new(bard, db24), plan, picks), PackedStringArray(), "2024 bard 5: legal picks and swaps")
	var up := LevelUp.take(bard, plan, {"method": "fixed"}, picks, db24)
	check_eq([up["spells"]["bard"]["known"], up["spells"]["bard"]["cantrips"]],
		[["sleep", "healing-word", "thunderwave", "heroism", "shatter", "hypnotic-pattern", "fear"], ["minor-illusion", "light"]],
		"new spells added, the swapped ones replaced in place")
	var bad := LevelUpPlan.validate(CharacterModel.new(bard, db24), plan, {"spells": ["hypnotic-pattern", "fear"],
		"spell_swap": {"out": "fireball", "in": "sleep"}})
	check(bad.size() == 1 and bad[0].contains("fireball is not a known spell"), "swapping out a spell the bard does not know warns")
	var lock := rec("srd-5.2.1", [["warlock", 10]], {"CHA": 18})
	var lp := LevelUpPlan.plan(CharacterModel.new(lock, db24), "warlock")
	var arc := LevelUp.options(CharacterModel.new(lock, db24), {"type": "mystic_arcanum", "spell_level": 6}, "warlock")
	check(arc.any(func(o: Dictionary) -> bool: return o["id"] == "circle-of-death") and arc.all(func(o: Dictionary) -> bool:
		return int(db24.spell(o["id"])["level"]) == 6), "Mystic Arcanum: the 6th-level warlock spells")
	var lu := LevelUp.take(lock, lp, {"method": "fixed"}, {"mystic_arcanum": "circle-of-death"}, db24)
	check_eq(lu["spells"]["warlock"]["arcanum"], ["circle-of-death"], "the arcanum spell is recorded")
	var ready := SpellMath.ready_spells(CharacterModel.new(lu, db24))
	check(ready.any(func(x: Dictionary) -> bool: return x["id"] == "circle-of-death" and x["kind"] == "arcanum"), "…and ready to cast")
	var cleric := rec("srd-5.1", [["cleric", 4, "life-domain"]], {"WIS": 16})
	var cp := LevelUpPlan.plan(CharacterModel.new(cleric, db14), "cleric")
	var prep_count := 0
	for c: Dictionary in cp["choices"]:
		if c["type"] == "prepared":
			prep_count = int(c["count"])
	check_eq(prep_count, 8, "2014 cleric 5 prepares WIS 3 + 5")
	var cu := LevelUp.take(cleric, cp, {"method": "fixed"}, {"prepared": ["guiding-bolt", "spiritual-weapon", "spirit-guardians"]}, db14)
	check_eq(cu["spells"]["cleric"]["prepared"], ["guiding-bolt", "spiritual-weapon", "spirit-guardians"], "the prepared list is set")


func _test_options() -> void:
	section("choice options")
	var lock24 := CharacterModel.new(rec("srd-5.2.1", [["warlock", 4]], {"CHA": 16}), db24)
	var inv := LevelUp.options(lock24, {"type": "invocations"}, "warlock")
	var names := inv.map(func(o: Dictionary) -> String: return o["name"])
	check(inv.size() >= 25 and names.has("Agonizing Blast") and names.has("Pact of the Blade") and names.has("Lessons of the First Ones"),
		"2024 invocations from the SRD text (%d)" % inv.size())
	var witch: Dictionary = inv.filter(func(o: Dictionary) -> bool: return o["name"] == "Witch Sight")[0]
	check(witch["note"] == "needs level 15" and witch["text"].contains("Truesight"), "a level prerequisite is noted")
	var inv14 := LevelUp.options(CharacterModel.new(rec("srd-5.1", [["warlock", 1]], {"CHA": 16}), db14), {"type": "invocations"}, "warlock")
	check(inv14.size() == 32 and inv14[0]["id"].begins_with("warlock-eldritch-invocation-"), "2014: the 32 invocation features")
	var meta := LevelUp.options(CharacterModel.new(rec("srd-5.2.1", [["sorcerer", 1]]), db24), {"type": "metamagic"}, "sorcerer")
	check_eq(meta.size(), 9, "2024: nine Metamagic options")
	check_eq(LevelUp.options(CharacterModel.new(rec("srd-5.1", [["sorcerer", 2]]), db14), {"type": "metamagic"}, "sorcerer").size(), 7,
		"2014: seven")
	var subs := LevelUp.options(CharacterModel.new(rec("srd-5.2.1", [["wizard", 2]]), db24), {"type": "subclass"}, "wizard")
	check(subs.size() == 1 and subs[0]["id"] == "evoker" and subs[0]["text"].contains("Evocation Savant"), "subclasses with their features")
	var styles := LevelUp.options(CharacterModel.new(rec("srd-5.2.1", [["fighter", 0]]), db24),
		{"type": "fighting_style", "options": ["archery", "defense"]}, "fighter")
	check(styles.size() == 2 and styles[0]["name"] == "Archery" and styles[0]["text"].contains("+2"), "2024 fighting styles are feats")
	var prey := LevelUp.options(CharacterModel.new(rec("srd-5.2.1", [["ranger", 3, "hunter"]]), db24),
		{"type": "option", "feature": "hunter-hunters-prey", "options": ["colossus-slayer", "horde-breaker"]}, "ranger")
	check(prey[0]["name"] == "Colossus Slayer" and prey[0]["text"].contains("1d8"), "an option's text is read from its feature")
	var wm := LevelUp.options(CharacterModel.new(rec("srd-5.2.1", [["fighter", 0]]), db24), {"type": "weapon_mastery"}, "fighter")
	check(wm.size() == 38 and wm.any(func(o: Dictionary) -> bool: return o["name"] == "Longbow (Slow)"), "38 weapons with their mastery")
	var expertise := LevelUp.options(CharacterModel.new(rec("srd-5.2.1", [["rogue", 1]], {}, {"proficiencies": {"skills": ["stealth", "arcana"],
		"expertise": ["arcana"]}}), db24), {"type": "expertise"}, "rogue")
	check_eq(expertise.map(func(o: Dictionary) -> String: return o["id"]), ["stealth"], "expertise: skills the character is proficient in")


func _test_undo_stack() -> void:
	section("undo")
	var r := rec("srd-5.2.1", [["wizard", 4]], {"INT": 16, "CON": 12})
	r["state"]["slots_used"] = [1, 0, 0, 0, 0, 0, 0, 0, 0]
	var five := level(r, "wizard", {"spellbook": ["fireball", "counterspell"]})
	five["state"]["slots_used"] = [1, 0, 2, 0, 0, 0, 0, 0, 0]
	var six := level(five, "fighter", {})
	check_eq([CharacterModel.new(six, db24).total_level(), (six[LevelUp.UNDO_KEY] as Array).size()], [6, 2], "two levels, two undo entries")
	var back5 := LevelUp.undo(six, db24)
	check_eq(CharacterModel.new(back5, db24).class_levels(), {"wizard": 5}, "the fighter level goes first")
	var back4 := LevelUp.undo(back5, db24)
	for k in LevelUp.SNAPSHOT_KEYS:
		check_eq(back4.get(k), r.get(k), "%s as before" % k)
	check_eq(back4["state"]["slots_used"], [1, 0, 0, 0, 0, 0, 0, 0, 0], "a 3rd-level slot spent since is gone with the slots")
	check(not LevelUp.can_undo(back4) and LevelUp.undo(back4, db24) == back4, "nothing more to undo")
	var many := r
	for i in 7:
		many = level(many, "wizard", {})
	check_eq((many[LevelUp.UNDO_KEY] as Array).size(), LevelUp.MAX_UNDO, "only the last %d levels can be undone" % LevelUp.MAX_UNDO)


func _test_entered_hp() -> void:
	for db: RulesDB in [db14, db24]:
		section("an adopted character's entered max HP rises (%s)" % db.id)
		var r := CharacterRecord.from_party_row("c_adopt0", "Human_Fighter.png", {"name": "Bran", "level": 3, "hp": 28, "ac": 16}, db)
		var m := CharacterModel.new(r, db)
		check_eq([m.hp_max(), m.is_hp_max_entered()], [28, true], "the party row's HP is the entered maximum")
		var plan := LevelUpPlan.plan(m, "fighter")
		check_eq([plan["hp"]["hp_max_before"], plan["hp"]["hp_max_after_fixed"], plan["hp"]["entered"]], [28, 34, true],
			"the plan: 28 -> 34 (fixed 6 + CON 0)")
		var up := LevelUp.take(r, plan, {"method": "fixed"}, {}, db)
		var um := CharacterModel.new(up, db)
		check_eq([um.total_level(), um.hp_max(), up["overrides"]["hp_max"], up["state"]["hp"]], [4, 34, 34, 34],
			"level 4: the entered maximum and the current HP rise by 6")
		check_eq([LevelUp.last(up)["hp_gain"], LevelUp.last(up)["hp_max_entered"]], [6, 6], "the undo entry knows both")
		var rolled := LevelUp.take(r, plan, {"method": "roll", "die": 2}, {}, db)
		check_eq(CharacterModel.new(rolled, db).hp_max(), 30, "a rolled 2: +2")
		var back := LevelUp.undo(up, db)
		check_eq([CharacterModel.new(back, db).total_level(), back["overrides"]["hp_max"], back["state"]["hp"]], [3, 28, 28],
			"undo takes the 6 off the maximum and the current HP")
	section("entered max HP with per-level bonuses")
	var dwarf := CharacterRecord.from_party_row("c_adopt1", "Dwarf_Cleric.png", {"name": "Odo", "level": 2, "hp": 20, "ac": 18}, db14)
	dwarf["species"] = {"id": "dwarf", "lineage": "hill-dwarf"}
	var dm := CharacterModel.new(dwarf, db14)
	var dup := LevelUp.take(dwarf, LevelUpPlan.plan(dm, "cleric"), {"method": "fixed"}, {}, db14)
	check_eq(CharacterModel.new(dup, db14).hp_max(), 27, "a hill dwarf cleric: fixed 5 + CON 1 (dwarf CON 12) + Dwarven Toughness 1")


func _test_short_lists() -> void:
	section("spell lists shorter than the table")
	var r := CharacterRecord.from_party_row("c_adopt2", "Human_Sorcerer.png", {"name": "Vex", "level": 5, "hp": 27, "ac": 12}, db14)
	var m := CharacterModel.new(r, db14)
	var plan := LevelUpPlan.plan(m, "sorcerer")
	var grow: Dictionary = {}
	var fill_spells: Dictionary = {}
	var fill_cantrips: Dictionary = {}
	for c: Dictionary in plan["choices"]:
		if c["type"] == "spells" and not c.get("fill", false):
			grow = c
		elif c["type"] == "spells":
			fill_spells = c
		elif c["type"] == "cantrips" and c.get("fill", false):
			fill_cantrips = c
	check_eq([grow.get("count"), fill_spells.get("count"), fill_spells.get("max_level"), fill_cantrips.get("count")], [1, 6, 3, 5],
		"sorcerer 5 -> 6: 1 new spell, and the 6 known before (up to 3rd level) and 5 cantrips to record")
	check(fill_spells.get("optional", false) and fill_cantrips.get("optional", false), "recording them is optional")
	var known := ["magic-missile", "shield", "sleep", "misty-step", "web", "fireball"]
	var picks := {grow["key"]: ["haste"], fill_spells["key"]: known, fill_cantrips["key"]: ["fire-bolt", "light", "mage-hand",
		"prestidigitation", "ray-of-frost"]}
	check_eq(LevelUpPlan.validate(m, plan, picks), PackedStringArray(), "no warnings for legal picks")
	var up := LevelUp.take(r, plan, {"method": "fixed"}, picks, db14)
	check_eq([(up["spells"]["sorcerer"]["known"] as Array).size(), (up["spells"]["sorcerer"]["cantrips"] as Array).size()], [7, 5],
		"7 known spells and 5 cantrips: the table's counts")
	check(LevelUpPlan.validate(m, plan, {grow["key"]: ["haste"]}).is_empty(), "leaving them out is no warning")
	var next := LevelUpPlan.plan(CharacterModel.new(up, db14), "sorcerer")
	check(not (next["choices"] as Array).any(func(c: Dictionary) -> bool: return c.get("fill", false)), "a full list asks nothing more")
	var wiz := CharacterRecord.from_party_row("c_adopt3", "Elf_Wizard.png", {"name": "Ilse", "level": 5, "hp": 22, "ac": 12}, db24)
	var wplan := LevelUpPlan.plan(CharacterModel.new(wiz, db24), "wizard")
	var book: Array = (wplan["choices"] as Array).filter(func(c: Dictionary) -> bool: return c["type"] == "spellbook")
	check_eq(book.map(func(c: Dictionary) -> Array: return [c["count"], c.get("fill", false)]), [[2, false], [14, true]],
		"2024 wizard 5 -> 6: 2 spellbook spells, and the 14 of levels 1-5 to record")


func _test_highest_level() -> void:
	section("no 21st level")
	var r := rec("srd-5.2.1", [["wizard", 20]], {"INT": 16, "CON": 12})
	var m := CharacterModel.new(r, db24)
	check(LevelUp.at_max_level(m) and not LevelUp.at_max_level(CharacterModel.new(rec("srd-5.2.1", [["wizard", 19]]), db24)),
		"level 20 is the highest")
	var up := LevelUp.take(r, LevelUpPlan.plan(m, "wizard"), {"method": "fixed"}, {}, db24)
	check_eq([(up["level_log"] as Array).size(), CharacterModel.new(up, db24).hp_max(), up.has(LevelUp.UNDO_KEY)],
		[20, m.hp_max(), false], "taking a level at 20 changes nothing")
