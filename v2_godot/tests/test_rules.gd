extends "res://tests/lib/assertions.gd"

## Rules engine on the shipped SRD data: tables, spell slots (single class, multiclass, pact) and derived numbers,
## checked against values printed in the SRD 5.2.1 and 5.1 class tables. Level-ups, rests and custom content:
## test_rules_levelup.gd.

var db24: RulesDB
var db14: RulesDB


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	db24 = RulesDB.load_ruleset("srd-5.2.1", "-")
	db14 = RulesDB.load_ruleset("srd-5.1", "-")
	_test_loading()
	_test_tables()
	_test_single_class_slots()
	_test_table_consistency()
	_test_multiclass_slots()
	_test_pact_magic()
	_test_spell_counts()
	_test_abilities()
	_test_hp()
	_test_saves_skills()
	_test_ac_speed()
	_test_spellcasting_numbers()
	_test_resources()
	_test_conditions_rules()
	_test_spell_data()
	finish()


## A character record: [[class, levels], ...] in the order taken, fixed HP after level 1.
static func char_rec(ruleset: String, plan: Array, base: Dictionary = {}, extra: Dictionary = {}) -> Dictionary:
	var scores := {"STR": 10, "DEX": 10, "CON": 10, "INT": 10, "WIS": 10, "CHA": 10}
	scores.merge(base, true)
	var classes: Array = []
	var entries: Array = []
	for step: Array in plan:
		var cid: String = step[0]
		if not classes.any(func(c: Dictionary) -> bool: return c["id"] == cid):
			classes.append({"id": cid, "subclass": step[2] if step.size() > 2 else ""})
		for _i in int(step[1]):
			entries.append({"n": entries.size() + 1, "class": cid, "hp": {"method": "fixed"}})
	var rec := {"ruleset": ruleset, "abilities": {"base": scores}, "classes": classes, "level_log": entries}
	rec.merge(extra, true)
	return rec


func model(ruleset: String, plan: Array, base: Dictionary = {}, extra: Dictionary = {}) -> CharacterModel:
	return CharacterModel.new(char_rec(ruleset, plan, base, extra), db24 if ruleset == "srd-5.2.1" else db14)


func slots_of(ruleset: String, plan: Array) -> Array:
	return Array(model(ruleset, plan).spell_slots())


func _test_loading() -> void:
	section("loading")
	check(db24.is_loaded() and db14.is_loaded(), "both rulesets load")
	check_eq([db24.errors.size(), db14.errors.size()], [0, 0], "no load errors")
	check_eq([db24.edition, db14.edition], ["2024", "2014"], "editions")
	check("srd-5.2.1" in RulesDB.available() and "srd-5.1" in RulesDB.available(), "available() lists both")
	check(RulesDB.load_ruleset("srd-5.2.1", "-") == db24, "loads are cached")
	check_eq([db24.class_ids().size(), db14.class_ids().size()], [12, 12], "12 classes each")
	check_eq([db24.subclasses.size(), db14.subclasses.size()], [12, 12], "one SRD subclass per class")
	check_eq([db24.spells.size(), db14.spells.size()], [339, 319], "339 / 319 spells")
	check_eq([db24.species.size(), db14.species.size()], [9, 9], "9 species / 9 races")
	check_eq([db24.backgrounds.size(), db14.backgrounds.size(), db24.feats.size(), db14.feats.size()], [4, 1, 17, 1],
		"backgrounds and feats")
	check(db24.attribution().begins_with("This work includes material from the System Reference Document 5.2.1"),
		"2024 attribution text")
	check(db14.attribution().contains("System Reference Document 5.1"), "2014 attribution text")
	check(FileAccess.file_exists("res://data/rules/srd-5.2.1/ATTRIBUTION.md") and
		FileAccess.file_exists("res://data/rules/srd-5.1/THIRD_PARTY_NOTICES"), "attribution and notices ship with the data")
	check_eq(db24.subclass_ids_for("wizard"), PackedStringArray(["evoker"]), "Evoker is the 2024 Wizard subclass")
	check_eq(db14.subclass_ids_for("cleric"), PackedStringArray(["life-domain"]), "Life Domain is the 2014 Cleric subclass")
	check(db24.class_record("artificer").is_empty() and db24.species_record("aasimar").is_empty(), "no non-SRD content")
	check(RulesDB.load_ruleset("homebrew-9", "-").errors.size() > 0, "an unknown ruleset reports an error")


func _test_tables() -> void:
	section("tables")
	var xp := [0, 300, 900, 2700, 6500, 14000, 23000, 34000, 48000, 64000, 85000, 100000, 120000, 140000, 165000,
		195000, 225000, 265000, 305000, 355000]
	for db: RulesDB in [db24, db14]:
		var got := []
		for lv in range(1, 21):
			got.append(db.xp_for_level(lv))
		check_eq(got, xp, "%s XP thresholds" % db.id)
		var pb := []
		for lv in range(1, 21):
			pb.append(db.proficiency_bonus(lv))
		check_eq(pb, [2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 6, 6], "%s proficiency bonus" % db.id)
		check_eq([db.level_for_xp(0), db.level_for_xp(299), db.level_for_xp(300), db.level_for_xp(354999),
			db.level_for_xp(355000), db.level_for_xp(999999)], [1, 1, 2, 19, 20, 20], "%s level for XP" % db.id)
		check_eq([db.hit_die_fixed(6), db.hit_die_fixed(8), db.hit_die_fixed(10), db.hit_die_fixed(12)], [4, 5, 6, 7],
			"%s fixed hit points" % db.id)
	check_eq([db24.rule("half_caster_rounding"), db14.rule("half_caster_rounding")], ["up", "down"], "half-caster rounding switch")
	check_eq([db24.rule("long_rest_hit_dice"), db14.rule("long_rest_hit_dice")], ["all", "half"], "long-rest hit dice switch")
	check_eq([db24.rule("concentration_dc_max"), db14.rule("concentration_dc_max")], [30, null], "concentration DC cap")
	check_eq([db24.rule("subclass_level"), db14.class_record("cleric")["subclass_level"],
		db14.class_record("druid")["subclass_level"], db14.class_record("fighter")["subclass_level"]], [3, 1, 2, 3],
		"subclass levels per edition")
	check_eq([db24.rule("origin_bonuses"), db14.rule("origin_bonuses")], ["background", "species"], "origin of ability bonuses")


func _test_single_class_slots() -> void:
	section("single-class slots")
	var full := {1: [2, 0, 0], 2: [3, 0, 0], 3: [4, 2, 0], 5: [4, 3, 2], 9: [4, 3, 3, 3, 1]}
	for db_id: String in ["srd-5.2.1", "srd-5.1"]:
		for cid: String in ["bard", "cleric", "druid", "sorcerer", "wizard"]:
			for lv: int in full:
				var want: Array = (full[lv] as Array).duplicate()
				want.resize(9)
				want = want.map(func(v: Variant) -> int: return 0 if v == null else int(v))
				check_eq(slots_of(db_id, [[cid, lv]]), want, "%s %s %d" % [db_id, cid, lv])
		check_eq(slots_of(db_id, [["wizard", 20]]), [4, 3, 3, 3, 3, 2, 2, 1, 1], "%s wizard 20" % db_id)
		check_eq(slots_of(db_id, [["fighter", 20]]), [0, 0, 0, 0, 0, 0, 0, 0, 0], "%s fighter has no slots" % db_id)
	check_eq(slots_of("srd-5.2.1", [["paladin", 1]]), [2, 0, 0, 0, 0, 0, 0, 0, 0], "2024 paladin 1 has two slots")
	check_eq(slots_of("srd-5.1", [["paladin", 1]]), [0, 0, 0, 0, 0, 0, 0, 0, 0], "2014 paladin 1 has none")
	check_eq(slots_of("srd-5.2.1", [["ranger", 1]]), [2, 0, 0, 0, 0, 0, 0, 0, 0], "2024 ranger 1")
	check_eq(slots_of("srd-5.1", [["ranger", 1]]), [0, 0, 0, 0, 0, 0, 0, 0, 0], "2014 ranger 1")
	for db_id: String in ["srd-5.2.1", "srd-5.1"]:
		check_eq(slots_of(db_id, [["paladin", 2]]), [2, 0, 0, 0, 0, 0, 0, 0, 0], "%s paladin 2" % db_id)
		check_eq(slots_of(db_id, [["paladin", 5]]), [4, 2, 0, 0, 0, 0, 0, 0, 0], "%s paladin 5" % db_id)
		check_eq(slots_of(db_id, [["ranger", 9]]), [4, 3, 2, 0, 0, 0, 0, 0, 0], "%s ranger 9" % db_id)
		check_eq(slots_of(db_id, [["paladin", 20]]), [4, 3, 3, 3, 2, 0, 0, 0, 0], "%s paladin 20" % db_id)
		check_eq(slots_of(db_id, [["warlock", 5]]), [0, 0, 0, 0, 0, 0, 0, 0, 0], "%s warlock has pact slots only" % db_id)


func _test_table_consistency() -> void:
	section("class tables vs the slot rules")
	# Every class table must agree with the single-class rule: full casters read the Multiclass Spellcaster
	# row of their level, half casters the row of half their level rounded up (2014: none at level 1).
	for db: RulesDB in [db24, db14]:
		var bad := PackedStringArray()
		for cid in db.class_ids():
			var c := Spellcasting.casting(db, cid)
			var prog := str(c.get("progression", ""))
			if not prog in ["full", "half"]:
				continue
			for lv in range(1, 21):
				var own := Array(Spellcasting.slots(db, {cid: lv}))
				var row := lv if prog == "full" else ceili(lv / 2.0)
				if not Spellcasting.casts_at(db, cid, lv):
					row = 0
				if own != Array(db.multiclass_slots(row)):
					bad.append("%s %d" % [cid, lv])
		check_eq(bad, PackedStringArray(), "%s: 8 caster tables x 20 levels follow the slot rules" % db.id)


func _test_multiclass_slots() -> void:
	section("multiclass slots")
	# SRD 5.2.1 "Multiclassing": a level 4 Ranger / level 3 Sorcerer counts as a level 5 caster.
	check_eq(slots_of("srd-5.2.1", [["ranger", 4], ["sorcerer", 3]]), [4, 3, 2, 0, 0, 0, 0, 0, 0], "2024 Ranger 4 / Sorcerer 3 -> 4/3/2")
	check_eq(Spellcasting.multiclass_caster_level(db24, {"ranger": 4, "sorcerer": 3}), 5, "2024 R4/S3 caster level 5")
	# Paladin 3 / Sorcerer 1: half of 3 rounds up in 2024 (caster level 3), down in 2014 (caster level 2).
	check_eq(slots_of("srd-5.2.1", [["paladin", 3], ["sorcerer", 1]]), [4, 2, 0, 0, 0, 0, 0, 0, 0], "2024 Paladin 3 / Sorcerer 1 -> 4/2")
	check_eq(slots_of("srd-5.1", [["paladin", 3], ["sorcerer", 1]]), [3, 0, 0, 0, 0, 0, 0, 0, 0], "2014 Paladin 3 / Sorcerer 1 -> three 1st")
	check_eq([Spellcasting.multiclass_caster_level(db24, {"paladin": 3, "sorcerer": 1}),
		Spellcasting.multiclass_caster_level(db14, {"paladin": 3, "sorcerer": 1})], [3, 2], "caster levels differ by edition")
	# SRD 5.1 "Multiclassing": ranger 4 / wizard 3.
	check_eq(slots_of("srd-5.1", [["ranger", 4], ["wizard", 3]]), [4, 3, 2, 0, 0, 0, 0, 0, 0], "2014 Ranger 4 / Wizard 3 -> 4/3/2")
	check_eq(slots_of("srd-5.1", [["paladin", 1], ["wizard", 1]]), [2, 0, 0, 0, 0, 0, 0, 0, 0],
		"2014 Paladin 1 / Wizard 1: only the wizard casts")
	check_eq(slots_of("srd-5.2.1", [["paladin", 1], ["ranger", 1]]), [3, 0, 0, 0, 0, 0, 0, 0, 0], "2024 Paladin 1 / Ranger 1 -> caster level 2")
	check_eq(slots_of("srd-5.1", [["paladin", 1], ["ranger", 1]]), [0, 0, 0, 0, 0, 0, 0, 0, 0], "2014 Paladin 1 / Ranger 1 -> no slots")
	for db_id: String in ["srd-5.2.1", "srd-5.1"]:
		check_eq(slots_of(db_id, [["paladin", 2], ["ranger", 2]]), [3, 0, 0, 0, 0, 0, 0, 0, 0], "%s Paladin 2 / Ranger 2" % db_id)
		check_eq(slots_of(db_id, [["paladin", 5], ["fighter", 5]]), [4, 2, 0, 0, 0, 0, 0, 0, 0],
			"%s one spellcasting class uses its own table" % db_id)
		check_eq(slots_of(db_id, [["cleric", 6], ["paladin", 4]]), [4, 3, 3, 2, 0, 0, 0, 0, 0], "%s Cleric 6 / Paladin 4" % db_id)
		check_eq(slots_of(db_id, [["wizard", 9], ["cleric", 9], ["bard", 2]]), [4, 3, 3, 3, 3, 2, 2, 1, 1],
			"%s three full casters use the level 20 row" % db_id)
		check_eq(slots_of(db_id, [["wizard", 5], ["warlock", 3]]), [4, 3, 2, 0, 0, 0, 0, 0, 0],
			"%s warlock levels add no leveled slots" % db_id)
	check_eq(slots_of("srd-5.2.1", [["paladin", 5], ["ranger", 5]]), [4, 3, 3, 0, 0, 0, 0, 0, 0], "2024 Paladin 5 / Ranger 5 -> 3+3")
	check_eq(slots_of("srd-5.1", [["paladin", 5], ["ranger", 5]]), [4, 3, 0, 0, 0, 0, 0, 0, 0], "2014 Paladin 5 / Ranger 5 -> 2+2")


func _test_pact_magic() -> void:
	section("pact magic")
	var want := {1: [1, 1], 2: [2, 1], 3: [2, 2], 5: [2, 3], 7: [2, 4], 9: [2, 5], 11: [3, 5], 17: [4, 5], 20: [4, 5]}
	for db_id: String in ["srd-5.2.1", "srd-5.1"]:
		for lv: int in want:
			var p := model(db_id, [["warlock", lv]]).pact_slots()
			check_eq([p["count"], p["level"]], want[lv], "%s warlock %d pact slots" % [db_id, lv])
		var mc := model(db_id, [["warlock", 3], ["sorcerer", 4]])
		check_eq([mc.pact_slots()["count"], mc.pact_slots()["level"], Array(mc.spell_slots())],
			[2, 2, [4, 3, 0, 0, 0, 0, 0, 0, 0]], "%s pact and leveled slots stay separate" % db_id)
		check_eq(model(db_id, [["wizard", 3]]).pact_slots(), {"count": 0, "level": 0}, "%s no pact without warlock" % db_id)


func _test_spell_counts() -> void:
	section("cantrips, prepared and known")
	var wiz := []
	for lv in range(14, 21):
		wiz.append(Spellcasting.prepared_limit(db24, "wizard", lv, 3))
	check_eq(wiz, [18, 19, 21, 22, 23, 24, 25], "2024 wizard prepared 14-20 (SRD 5.2.1 table)")
	check_eq([Spellcasting.cantrips(db24, "druid", 7), Spellcasting.cantrips(db24, "druid", 16)], [3, 4], "2024 druid cantrips at 7 and 16")
	check_eq([Spellcasting.cantrips(db24, "sorcerer", 1), Spellcasting.prepared_limit(db24, "sorcerer", 1, 3)], [4, 2], "2024 sorcerer 1")
	check_eq([Spellcasting.prepared_limit(db24, "paladin", 1, 3), Spellcasting.prepared_limit(db24, "ranger", 1, 3)], [2, 2],
		"2024 half casters prepare 2 at level 1")
	check_eq([Spellcasting.prepared_limit(db24, "warlock", 1, 3), Spellcasting.prepared_limit(db24, "warlock", 20, 3)], [2, 15], "2024 warlock")
	check_eq(Spellcasting.prepared_limit(db14, "cleric", 5, 3), 8, "2014 cleric 5 with WIS 16 prepares 3 + 5")
	check_eq(Spellcasting.prepared_limit(db14, "paladin", 5, 2), 4, "2014 paladin 5 with CHA 14 prepares 2 + 5/2")
	check_eq(Spellcasting.prepared_limit(db14, "paladin", 1, 3), 0, "2014 paladin 1 has no spells")
	check_eq(Spellcasting.prepared_limit(db14, "cleric", 1, -1), 1, "2014 prepared minimum 1")
	check_eq(Spellcasting.prepared_limit(db14, "wizard", 1, 3), 4, "2014 wizard 1 with INT 16")
	check_eq([Spellcasting.prepared_limit(db14, "bard", 1, 0), Spellcasting.prepared_limit(db14, "bard", 10, 0),
		Spellcasting.prepared_limit(db14, "sorcerer", 1, 0), Spellcasting.prepared_limit(db14, "warlock", 1, 0),
		Spellcasting.prepared_limit(db14, "ranger", 2, 0)], [4, 14, 2, 2, 2], "2014 spells known")
	check_eq([Spellcasting.prepared_kind(db24, "cleric"), Spellcasting.prepared_kind(db14, "cleric"),
		Spellcasting.prepared_kind(db14, "bard")], ["table", "formula", "known"], "prepared models")
	check_eq([Spellcasting.spellbook_size(db24, "wizard", 1), Spellcasting.spellbook_size(db14, "wizard", 5),
		Spellcasting.spellbook_size(db24, "cleric", 5)], [6, 14, 0], "spellbook 6 + 2 per level")
	check_eq([Spellcasting.max_spell_level(db14, "ranger", 1), Spellcasting.max_spell_level(db24, "ranger", 1),
		Spellcasting.max_spell_level(db24, "warlock", 5), Spellcasting.max_spell_level(db24, "wizard", 17)], [0, 1, 3, 9],
		"highest spell level per class")
	check_eq([Spellcasting.cantrips(db14, "bard", 1), Spellcasting.cantrips(db14, "wizard", 10), Spellcasting.cantrips(db14, "cleric", 4)],
		[2, 5, 4], "2014 cantrips")


func _test_abilities() -> void:
	section("ability scores")
	check_eq([CharacterModel.modifier(1), CharacterModel.modifier(8), CharacterModel.modifier(9), CharacterModel.modifier(10),
		CharacterModel.modifier(11), CharacterModel.modifier(15), CharacterModel.modifier(20), CharacterModel.modifier(30)],
		[-5, -1, -1, 0, 0, 2, 5, 10], "modifiers round down")
	var sage := model("srd-5.2.1", [["wizard", 1]], {"INT": 15, "WIS": 12},
		{"background": {"id": "sage", "increases": {"INT": 2, "WIS": 1}}})
	check_eq([sage.ability_score("INT"), sage.ability_score("WIS")], [17, 13], "2024 background increases")
	var elf := model("srd-5.2.1", [["wizard", 1]], {"DEX": 14}, {"species": {"id": "elf", "lineage": "high-elf"}})
	check_eq(elf.ability_score("DEX"), 14, "2024 species give no ability bonus")
	var dwarf := model("srd-5.1", [["cleric", 1]], {"CON": 14, "WIS": 15}, {"species": {"id": "dwarf", "lineage": "hill-dwarf"}})
	check_eq([dwarf.ability_score("CON"), dwarf.ability_score("WIS")], [16, 16], "2014 hill dwarf +2 CON +1 WIS")
	var half := model("srd-5.1", [["bard", 1]], {"CHA": 15, "DEX": 13, "CON": 12},
		{"species": {"id": "half-elf", "ability_choices": {"DEX": 1, "CON": 1}}})
	check_eq([half.ability_score("CHA"), half.ability_score("DEX"), half.ability_score("CON")], [17, 14, 13], "2014 half-elf choices")
	var capped := model("srd-5.2.1", [["fighter", 4]], {"STR": 19},
		{"abilities": {"base": {"STR": 19}, "increases": [{"level": 4, "source": "asi", "STR": 2}]}})
	check_eq(capped.ability_score("STR"), 20, "increases stop at 20")
	var boon := model("srd-5.2.1", [["fighter", 19]], {"STR": 20},
		{"abilities": {"base": {"STR": 20}, "increases": [{"level": 19, "source": "feat:boon-of-combat-prowess", "STR": 1, "max": 30}]}})
	check_eq(boon.ability_score("STR"), 21, "an Epic Boon may exceed 20")
	var barb := model("srd-5.2.1", [["barbarian", 20]], {"STR": 20, "CON": 18})
	check_eq([barb.ability_score("STR"), barb.ability_score("CON")], [24, 22], "2024 Primal Champion +4 STR and CON")
	var barb_asi := model("srd-5.2.1", [["barbarian", 20]], {"STR": 19},
		{"abilities": {"base": {"STR": 19}, "increases": [{"level": 4, "source": "asi", "STR": 2}]}})
	check_eq(barb_asi.ability_score("STR"), 24, "ASIs stop at 20 even with Primal Champion, which then adds 4")
	var barb14 := model("srd-5.1", [["barbarian", 20]], {"STR": 20, "CON": 20})
	check_eq([barb14.ability_score("STR"), barb14.ability_score("CON")], [24, 24], "2014 Primal Champion up to 24")
	check(sage.data["background"]["increases"] == {"INT": 2, "WIS": 1}, "deriving never changes the record")


func _test_hp() -> void:
	section("hit points")
	var wiz := CharacterModel.new({"ruleset": "srd-5.2.1", "abilities": {"base": {"CON": 13}}, "classes": [{"id": "wizard"}],
		"level_log": [{"n": 1, "class": "wizard", "hp": {"method": "max"}}, {"n": 2, "class": "wizard", "hp": {"method": "fixed"}},
			{"n": 3, "class": "wizard", "hp": {"method": "roll", "die": 2}}]}, db24)
	check_eq(wiz.hp_max(), 15, "wizard 3, CON 13: (6+1) + (4+1) + (2+1)")
	var tough := model("srd-5.2.1", [["fighter", 3]], {"CON": 16})
	check_eq(tough.hp_max(), 10 + 3 + 2 * (6 + 3), "fighter 3, CON 16: 13 + 9 + 9")
	var retro := model("srd-5.2.1", [["fighter", 3]], {"CON": 18})
	check_eq(retro.hp_max() - tough.hp_max(), 3, "CON +1 adds 1 HP per level, retroactively")
	var frail := model("srd-5.2.1", [["wizard", 3]], {"CON": 1})
	check_eq(frail.hp_max(), 3, "each level gives at least 1 HP")
	var dwarf24 := model("srd-5.2.1", [["cleric", 4]], {"CON": 10}, {"species": {"id": "dwarf"}})
	check_eq(dwarf24.hp_max(), 8 + 3 * 5 + 4, "2024 Dwarven Toughness +1 per level")
	var dwarf14 := model("srd-5.1", [["cleric", 4]], {"CON": 10}, {"species": {"id": "dwarf", "lineage": "hill-dwarf"}})
	check_eq(dwarf14.hp_max(), 8 + 3 * 5 + 4 + 4, "2014 hill dwarf: CON +2 and +1 per level")
	var drac24 := model("srd-5.2.1", [["sorcerer", 3, "draconic-sorcery"]], {"CON": 10})
	check_eq(drac24.hp_max(), 6 + 4 + 4 + 3, "2024 Draconic Resilience: +3 at sorcerer 3")
	var drac14 := model("srd-5.1", [["sorcerer", 1, "draconic-bloodline"]], {"CON": 10})
	check_eq(drac14.hp_max(), 7, "2014 Draconic Resilience: +1 at sorcerer 1")
	var multi := model("srd-5.1", [["fighter", 1], ["wizard", 2]], {"CON": 12})
	check_eq(multi.hp_max(), (10 + 1) + 2 * (4 + 1), "only the first level of the first class takes the maximum")
	check_eq(multi.hit_dice(), {"d10": 1, "d6": 2}, "hit dice pooled by size")
	var adopted := CharacterModel.new({"ruleset": "srd-5.1", "abilities": {"base": {"CON": 14}},
		"classes": [{"id": "rogue", "level": 3}]}, db14)
	check_eq([adopted.total_level(), adopted.hp_max()], [3, 10 + 2 * 7], "a record without a level log uses fixed HP")
	var over := model("srd-5.2.1", [["wizard", 3]], {}, {"overrides": {"hp_max": 31}})
	check_eq(over.hp_max(), 31, "overrides.hp_max wins")
	var bonus := model("srd-5.2.1", [["wizard", 3]], {}, {"overrides": {"hp_bonus_per_level": 1}})
	check_eq(bonus.hp_max(), 6 + 4 + 4 + 3, "overrides.hp_bonus_per_level")


func _test_saves_skills() -> void:
	section("saves, skills, initiative")
	var rogue := model("srd-5.2.1", [["rogue", 5]], {"DEX": 16, "INT": 12, "WIS": 13},
		{"proficiencies": {"skills": ["stealth", "perception", "acrobatics"], "expertise": ["stealth"]}})
	check_eq(rogue.proficiency_bonus(), 3, "proficiency bonus at level 5")
	check_eq(Array(rogue.save_proficiencies()), ["DEX", "INT"], "first class's saves")
	check_eq([rogue.save_bonus("DEX"), rogue.save_bonus("WIS"), rogue.save_bonus("INT")], [6, 1, 4], "save bonuses")
	check_eq([rogue.skill_bonus("stealth"), rogue.skill_bonus("acrobatics"), rogue.skill_bonus("history")], [9, 6, 1],
		"expertise doubles the bonus")
	check_eq(rogue.passive_perception(), 10 + 1 + 3, "passive Perception")
	check_eq(rogue.initiative_bonus(), 3, "initiative = DEX modifier")
	var slip := model("srd-5.2.1", [["rogue", 15]], {"WIS": 12, "CHA": 10})
	check(slip.save_proficiencies().has("WIS") and slip.save_proficiencies().has("CHA"), "2024 Slippery Mind adds WIS and CHA")
	var slip14 := model("srd-5.1", [["rogue", 15]])
	check(slip14.save_proficiencies().has("WIS") and not slip14.save_proficiencies().has("CHA"), "2014 Slippery Mind adds WIS")
	var monk := model("srd-5.2.1", [["monk", 14]])
	check_eq(monk.save_proficiencies().size(), 6, "Disciplined Survivor: every save")
	var bard := model("srd-5.1", [["bard", 2]], {"DEX": 14}, {"proficiencies": {"skills": ["performance"]}})
	check_eq([bard.skill_bonus("athletics"), bard.skill_bonus("performance"), bard.initiative_bonus()], [1, 2, 3],
		"Jack of All Trades adds half proficiency to other checks and initiative")
	var bard24 := model("srd-5.2.1", [["bard", 5]], {"DEX": 14}, {"proficiencies": {"skills": ["performance"]}})
	check_eq([bard24.skill_bonus("athletics"), bard24.skill_bonus("performance"), bard24.initiative_bonus()], [1, 3, 2],
		"2024 Jack of All Trades: skill checks only, not Initiative (a plain Dexterity check)")
	var bard1 := model("srd-5.1", [["bard", 1]])
	check_eq(bard1.skill_bonus("athletics"), 0, "no Jack of All Trades at bard 1")
	var champ := model("srd-5.1", [["fighter", 7, "champion"]], {"STR": 10, "DEX": 12})
	check_eq([champ.skill_bonus("athletics"), champ.skill_bonus("arcana"), champ.initiative_bonus()], [2, 0, 3],
		"2014 Remarkable Athlete: half proficiency rounded up to STR/DEX/CON checks")
	var pal := model("srd-5.2.1", [["paladin", 6]], {"CHA": 16, "WIS": 10})
	check_eq([pal.save_bonus("WIS"), pal.save_bonus("STR")], [0 + 3 + 3, 0 + 3], "Aura of Protection adds CHA to saves")
	var pal_low := model("srd-5.2.1", [["paladin", 6]], {"CHA": 8})
	check_eq(pal_low.save_bonus("STR"), 1, "Aura of Protection is at least +1")
	var alert := model("srd-5.2.1", [["fighter", 1]], {"DEX": 14}, {"feats": ["alert"]})
	check_eq(alert.initiative_bonus(), 2 + 2, "2024 Alert adds proficiency to initiative")
	var multi := model("srd-5.2.1", [["wizard", 3], ["fighter", 2]])
	check_eq([multi.proficiency_bonus(), Array(multi.save_proficiencies())], [3, ["INT", "WIS"]],
		"total level sets the bonus; a second class adds no saves")


func _test_ac_speed() -> void:
	section("armor class and speed")
	var plain := model("srd-5.2.1", [["wizard", 1]], {"DEX": 14})
	check_eq(plain.armor_class(), 12, "10 + DEX")
	var barb := model("srd-5.2.1", [["barbarian", 1]], {"DEX": 14, "CON": 16})
	check_eq(barb.armor_class(), 15, "Barbarian Unarmored Defense 10 + DEX + CON")
	var monk := model("srd-5.1", [["monk", 1]], {"DEX": 16, "WIS": 14})
	check_eq(monk.armor_class(), 15, "Monk Unarmored Defense 10 + DEX + WIS")
	var drac24 := model("srd-5.2.1", [["sorcerer", 3, "draconic-sorcery"]], {"DEX": 14, "CHA": 16})
	check_eq(drac24.armor_class(), 15, "2024 Draconic Resilience 10 + DEX + CHA")
	var drac14 := model("srd-5.1", [["sorcerer", 1, "draconic-bloodline"]], {"DEX": 14})
	check_eq(drac14.armor_class(), 15, "2014 Draconic Resilience 13 + DEX")
	var armored := model("srd-5.2.1", [["fighter", 1]], {"DEX": 14}, {"overrides": {"ac": 18}})
	check_eq(armored.armor_class(), 18, "entered AC wins")
	check_eq(armored.ac_options().size(), 1, "AC options list the base formula")
	var human := model("srd-5.2.1", [["monk", 2]], {}, {"species": {"id": "human"}})
	check_eq(human.speed(), 40, "Unarmored Movement +10 at monk 2")
	check_eq(model("srd-5.2.1", [["monk", 18]], {}, {"species": {"id": "human"}}).speed(), 60, "+30 at monk 18")
	check_eq(model("srd-5.1", [["barbarian", 5]], {}, {"species": {"id": "dwarf", "lineage": "hill-dwarf"}}).speed(), 35,
		"2014 dwarf 25 + Fast Movement 10")
	check_eq(model("srd-5.2.1", [["wizard", 1]], {}, {"species": {"id": "elf", "lineage": "wood-elf"}}).speed(), 35, "wood elf 35")
	check_eq(model("srd-5.2.1", [["wizard", 1]], {}, {"species": {"id": "goliath"}}).speed(), 35, "goliath 35")
	check_eq(model("srd-5.2.1", [["wizard", 1]], {}, {"overrides": {"speed": 25}}).speed(), 25, "entered speed wins")


func _test_spellcasting_numbers() -> void:
	section("spell save DC and attack")
	var wiz := model("srd-5.2.1", [["wizard", 5]], {"INT": 18})
	check_eq([wiz.spell_save_dc(), wiz.spell_attack_bonus()], [8 + 3 + 4, 3 + 4], "DC 8 + PB + mod, attack PB + mod")
	var mc := model("srd-5.2.1", [["cleric", 3], ["sorcerer", 2]], {"WIS": 16, "CHA": 12})
	check_eq([mc.spell_save_dc("cleric"), mc.spell_save_dc("sorcerer"), mc.spell_save_dc()], [14, 12, 14],
		"each class uses its own ability; default = highest-level caster")
	check_eq(model("srd-5.2.1", [["fighter", 5]]).spell_save_dc(), 0, "no spellcasting, no DC")
	var life := model("srd-5.2.1", [["cleric", 5, "life-domain"]])
	check_eq(life.always_prepared("cleric"), PackedStringArray(["aid", "bless", "cure-wounds", "lesser-restoration",
		"mass-healing-word", "revivify"]), "Life Domain spells by cleric level")
	var life14 := model("srd-5.1", [["cleric", 3, "life-domain"]])
	check_eq(Array(life14.always_prepared("cleric")), ["bless", "cure-wounds", "lesser-restoration", "spiritual-weapon"],
		"2014 Life Domain spells")
	check(model("srd-5.1", [["cleric", 7, "life-domain"]]).always_prepared("cleric").has("guardian-of-faith"),
		"2014 Life Domain 7th: death ward and guardian of faith (the SRD table)")
	for rs: String in ["srd-5.2.1", "srd-5.1"]:
		var land := "arid" if rs == "srd-5.2.1" else "desert"
		var rec := char_rec(rs, [["druid", 5, "circle-of-the-land"]], {"WIS": 16})
		rec["level_log"][2 if rs == "srd-5.2.1" else 1]["choices"] = {"land_type": land}
		var druid := CharacterModel.new(rec, db24 if rs == "srd-5.2.1" else db14)
		var want := ["blur", "burning-hands", "fire-bolt", "fireball"] if rs == "srd-5.2.1" else \
			["blur", "silence", "create-food-and-water", "protection-from-energy"]
		check_eq(Array(druid.always_prepared("druid")), want, "%s Circle of the Land: the land picked at level-up gives its spells" % rs)
		check(CharacterModel.new(char_rec(rs, [["druid", 5, "circle-of-the-land"]]), druid.db).always_prepared("druid").is_empty(),
			"%s: no land picked, no land spells" % rs)
	var b10 := model("srd-5.2.1", [["bard", 10]])
	check_eq(Array(b10.spellcasting()[0]["lists"]), ["bard", "cleric", "druid", "wizard"], "2024 bard 10 prepares from four lists")
	check_eq(Array(model("srd-5.2.1", [["bard", 9]]).spellcasting()[0]["lists"]), ["bard"], "…not before")
	var pal14 := model("srd-5.1", [["paladin", 1]])
	check_eq(pal14.spellcasting()[0]["active"], false, "2014 paladin 1 does not cast yet")


func _test_resources() -> void:
	section("resources")
	var rage24 := []
	var rage14 := []
	for lv: int in [1, 3, 6, 12, 17, 20]:
		rage24.append(model("srd-5.2.1", [["barbarian", lv]]).resource("rage")["max"])
		rage14.append(model("srd-5.1", [["barbarian", lv]]).resource("rage")["max"])
	check_eq(rage24, [2, 3, 4, 5, 6, 6], "2024 rages")
	check_eq(rage14, [2, 3, 4, 5, 6, -1], "2014 rages, unlimited at 20")
	check_eq([model("srd-5.2.1", [["barbarian", 1]]).resource("rage")["recharge"],
		model("srd-5.1", [["barbarian", 1]]).resource("rage")["recharge"]], ["short_one", "long"], "rage recharge per edition")
	var cd24 := []
	var cd14 := []
	for lv: int in [2, 6, 18]:
		cd24.append(model("srd-5.2.1", [["cleric", lv]]).resource("channel-divinity")["max"])
		cd14.append(model("srd-5.1", [["cleric", lv]]).resource("channel-divinity")["max"])
	check_eq(cd24, [2, 3, 4], "2024 Channel Divinity uses")
	check_eq(cd14, [1, 2, 3], "2014 Channel Divinity uses")
	check(model("srd-5.2.1", [["cleric", 1]]).resource("channel-divinity").is_empty(), "no Channel Divinity at cleric 1")
	var bard := model("srd-5.2.1", [["bard", 4]], {"CHA": 16})
	check_eq([bard.resource("bardic-inspiration")["max"], bard.resource("bardic-inspiration")["recharge"]], [3, "long"],
		"Bardic Inspiration = CHA modifier, Long Rest")
	check_eq(model("srd-5.2.1", [["bard", 5]], {"CHA": 16}).resource("bardic-inspiration")["recharge"], "short",
		"Font of Inspiration: Short Rest from bard 5")
	check_eq(model("srd-5.2.1", [["bard", 1]], {"CHA": 8}).resource("bardic-inspiration")["max"], 1, "at least one use")
	check_eq(model("srd-5.2.1", [["paladin", 7]]).resource("lay-on-hands")["max"], 35, "Lay On Hands = 5 x level")
	var fighter := model("srd-5.1", [["fighter", 17]])
	check_eq([fighter.resource("action-surge")["max"], fighter.resource("indomitable")["max"],
		fighter.resource("second-wind")["max"]], [2, 3, 1], "2014 fighter 17")
	check_eq(model("srd-5.2.1", [["fighter", 10]]).resource("second-wind")["max"], 4, "2024 Second Wind column")
	check_eq([model("srd-5.1", [["monk", 5]]).resource("ki")["max"], model("srd-5.2.1", [["monk", 5]]).resource("focus")["max"],
		model("srd-5.2.1", [["sorcerer", 5]]).resource("sorcery-points")["max"]], [5, 5, 5], "ki, focus, sorcery points")
	check_eq([model("srd-5.1", [["druid", 2]]).resource("wild-shape")["max"], model("srd-5.1", [["druid", 20]]).resource("wild-shape")["max"],
		model("srd-5.2.1", [["druid", 6]]).resource("wild-shape")["max"]], [2, -1, 3], "Wild Shape per edition")
	var mc := model("srd-5.2.1", [["cleric", 2], ["paladin", 3]])
	var cds := mc.resources().filter(func(r: Dictionary) -> bool: return r["id"] == "channel-divinity")
	check_eq([cds.size(), cds[0]["max"]], [1, 2], "one Channel Divinity pool with the better count")
	var used := model("srd-5.2.1", [["wizard", 2]], {}, {"state": {"resources_used": {"arcane-recovery": 1}}})
	check_eq(used.resource("arcane-recovery")["used"], 1, "used counts come from state")
	check(model("srd-5.2.1", [["wizard", 19]]).resource("signature-spells").is_empty(), "level-gated resources")
	check_eq(model("srd-5.2.1", [["sorcerer", 14, "draconic-sorcery"]]).resource("dragon-wings")["max"], 1, "subclass resources")


func _test_conditions_rules() -> void:
	section("concentration and exhaustion")
	var m24 := model("srd-5.2.1", [["wizard", 1]])
	var m14 := model("srd-5.1", [["wizard", 1]])
	check_eq([m24.concentration_dc(4), m24.concentration_dc(22), m24.concentration_dc(100)], [10, 11, 30], "2024 DC capped at 30")
	check_eq(m14.concentration_dc(100), 50, "2014 DC is half the damage")
	var ex24 := model("srd-5.2.1", [["wizard", 1]], {}, {"state": {"exhaustion": 2}}).exhaustion_effects()
	check_eq([ex24["d20_penalty"], ex24["speed_penalty_ft"], ex24["dead"]], [4, 10, false], "2024 exhaustion -2 / -5 ft per level")
	var ex14 := model("srd-5.1", [["wizard", 1]], {}, {"state": {"exhaustion": 2}}).exhaustion_effects()
	check_eq([ex14["speed_halved"], ex14["hp_max_halved"], (ex14["effects"] as Array).size()], [true, false, 2], "2014 exhaustion table")
	check(model("srd-5.1", [["wizard", 1]], {}, {"state": {"exhaustion": 6}}).exhaustion_effects()["dead"], "level 6 is death")


func _test_spell_data() -> void:
	section("spell data")
	var fb := db24.spell("fireball")
	check_eq([fb["level"], fb["area"], fb["save"], fb["rolls"][0]["dice"], fb["rolls"][0]["per_slot"]],
		[3, {"shape": "sphere", "size_ft": 20}, {"ability": "DEX", "success": "half"}, "8d6", "1d6"], "Fireball")
	check_eq(db24.spell("cure-wounds")["rolls"][0]["dice"], "2d8", "2024 Cure Wounds heals 2d8")
	check_eq(db14.spell("cure-wounds")["rolls"][0]["dice"], "1d8", "2014 Cure Wounds heals 1d8")
	check_eq([db24.spell("spirit-guardians")["area"]["shape"], db14.spell("spirit-guardians")["area"]["shape"]],
		["emanation", "emanation"], "Spirit Guardians moves with the caster")
	check_eq(db24.spell("lightning-bolt")["area"], {"shape": "line", "size_ft": 100, "width_ft": 5}, "Lightning Bolt line")
	check(not db24.spell("befuddlement").is_empty() and db24.spell("feeblemind").is_empty(), "2024 renamed Feeblemind")
	check(not db14.spell("feeblemind").is_empty(), "2014 keeps Feeblemind")
	var cantrips := db24.spells_for_class("wizard", 0)
	check(not cantrips.is_empty() and cantrips.all(func(s: Dictionary) -> bool: return s["level"] == 0), "wizard cantrips")
	var low := db24.spells_for_class("paladin", 1)
	check(low.any(func(s: Dictionary) -> bool: return s["id"] == "divine-smite") and
		low.all(func(s: Dictionary) -> bool: return int(s["level"]) <= 1), "paladin spells up to level 1 include Divine Smite")
	var areas := 0
	for sid in db24.spell_ids():
		if db24.spell(sid).has("area"):
			areas += 1
	check(areas >= 75, "%d area spells in 2024" % areas)
	check(typeof(db24.spell("fireball")["level"]) == TYPE_INT, "numbers load as int")
