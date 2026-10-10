extends "res://tests/lib/assertions.gd"

## The character sheet's rules, both editions: XP and milestone advancement, sheet edits as record changes (slot pips,
## pact slots, Mystic Arcanum, Hit Point Dice, resources, Exhaustion, HP, proficiencies, scores, entered numbers) and
## the party's Short and Long Rests (the classic app's rest bugs fixed).

const Rules := preload("res://tests/test_rules.gd")

var db24: RulesDB
var db14: RulesDB


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	db24 = RulesDB.load_ruleset("srd-5.2.1", "-")
	db14 = RulesDB.load_ruleset("srd-5.1", "-")
	_test_class_saves()
	_test_thresholds()
	_test_xp_awards()
	_test_milestones()
	_test_pips()
	_test_state_edits()
	_test_proficiency_edits()
	_test_scores_and_overrides()
	_test_stamping()
	_test_short_rest()
	_test_rest_extras()
	_test_long_rest()
	_test_exhaustion_numbers()
	_test_hit_die_rolls()
	_test_builder()
	finish()


func rec(ruleset: String, plan: Array, base: Dictionary = {}, extra: Dictionary = {}) -> Dictionary:
	var r := Rules.char_rec(ruleset, plan, base, extra)
	r["name"] = "Mira"
	return r


func model(r: Dictionary) -> CharacterModel:
	return CharacterModel.new(r, db24 if r.get("ruleset") == "srd-5.2.1" else db14)


func _test_class_saves() -> void:
	section("saving throw proficiencies per class")
	var want := {"barbarian": ["STR", "CON"], "bard": ["DEX", "CHA"], "cleric": ["WIS", "CHA"], "druid": ["INT", "WIS"],
		"fighter": ["STR", "CON"], "monk": ["STR", "DEX"], "paladin": ["WIS", "CHA"], "ranger": ["STR", "DEX"],
		"rogue": ["DEX", "INT"], "sorcerer": ["CON", "CHA"], "warlock": ["WIS", "CHA"], "wizard": ["INT", "WIS"]}
	for db: RulesDB in [db24, db14]:
		var got := {}
		for cid: String in want:
			got[cid] = db.class_record(cid).get("saves")
		check_eq(got, want, "%s: as the SRD's class tables say (2024 Fighter: STR and CON, Monk: STR and DEX)" % db.id)


func _test_thresholds() -> void:
	section("XP thresholds per edition")
	for db: RulesDB in [db24, db14]:
		check_eq([db.xp_for_level(2), db.xp_for_level(5), db.xp_for_level(11), db.xp_for_level(20)], [300, 6500, 85000, 355000],
			"%s: the XP to reach levels 2, 5, 11 and 20" % db.id)
		check_eq([Advancement.next_threshold(db, 1), Advancement.next_threshold(db, 4), Advancement.next_threshold(db, 20)],
			[300, 6500, -1], "%s: the next level's threshold (none at 20)" % db.id)
	check_eq(Advancement.split(1000, 3), {"each": 333, "remainder": 1}, "1000 XP among 3: 333 each, 1 left over")
	check_eq([Advancement.split(0, 4), Advancement.split(90, 0)], [{"each": 0, "remainder": 0}, {"each": 0, "remainder": 90}],
		"nothing to split, nobody to split among")
	check_eq([Advancement.format_xp(999), Advancement.format_xp(1000), Advancement.format_xp(355000)], ["999", "1,000", "355,000"],
		"XP with thousands separators")


func _test_xp_awards() -> void:
	section("XP awards")
	var l1 := rec("srd-5.2.1", [["fighter", 1]])
	check_eq([Advancement.mode_of(l1), Advancement.xp_of(l1), Advancement.levels_available(l1, model(l1))], ["milestone", 0, 0],
		"a new character: milestone mode, no XP, no level up")
	var a := Advancement.award_xp(l1, model(l1), 300)
	check_eq([Advancement.xp_of(a), Advancement.levels_available(a, model(a)), Advancement.available_text(a, model(a))],
		[300, 1, "Level 2 available"], "300 XP: level 2 available")
	check_eq(Advancement.xp_of(l1), 0, "the input record is not changed")
	var l3 := rec("srd-5.1", [["wizard", 3]])
	var b := Advancement.award_xp(l3, model(l3), 300)
	check_eq([Advancement.xp_of(b), Advancement.levels_available(b, model(b))], [1200, 0],
		"a level 3 character without XP counts from level 3's 900: 1,200 XP, no level up yet")
	var c := Advancement.award_xp(b, model(b), 6000)
	check_eq([Advancement.xp_of(c), Advancement.levels_available(c, model(c)), Advancement.available_text(c, model(c))],
		[7200, 2, "Levels 4–5 available"], "7,200 XP at level 3: levels 4 and 5")
	var st := Advancement.status(Advancement.with_values(l3, "xp", 1800), model(l3))
	check_eq([st["mode"], st["xp"], st["next"], st["progress"], st["available"]], ["xp", 1800, 2700, 0.5, 0],
		"status: XP mode, half way from 900 to 2,700")
	check_eq(Advancement.levels_available({"ruleset": "srd-5.2.1", "advancement": {"xp": 9000}}, CharacterModel.new({}, db24)), 0,
		"a character without a class has no level to take")
	var top := Advancement.award_xp(rec("srd-5.2.1", [["rogue", 20]]), model(rec("srd-5.2.1", [["rogue", 20]])), 99999)
	check_eq([Advancement.levels_available(top, model(top)), Advancement.status(top, model(top))["next"]], [0, -1], "nothing above 20")


func _test_milestones() -> void:
	section("milestone levels")
	var l3 := rec("srd-5.2.1", [["cleric", 3]])
	var m := Advancement.grant_milestone(l3, model(l3))
	check_eq([m["advancement"]["milestone_level"], Advancement.levels_available(m, model(m))], [4, 1], "a milestone: level 4 available")
	var m2 := Advancement.grant_milestone(m, model(m))
	check_eq(Advancement.levels_available(m2, model(m2)), 2, "two milestones: two levels")
	var up := LevelUpPlan.apply(m2, "cleric", {"method": "fixed"})
	check_eq(Advancement.levels_available(up, model(up)), 1, "taking a level uses one up, however it was taken")
	var xp4 := Advancement.with_values(l3, "xp", 2700)
	var both := Advancement.grant_milestone(xp4, model(xp4))
	check_eq(Advancement.levels_available(both, model(both)), 2, "a milestone on top of XP that allow level 4: one more level")
	var top := rec("srd-5.1", [["fighter", 20]])
	check_eq(Advancement.levels_available(Advancement.grant_milestone(top, model(top)), model(top)), 0, "no milestone above 20")


func _test_pips() -> void:
	section("slot pips")
	check_eq([CharacterEdits.pip_click(1, 4, 2), CharacterEdits.pip_click(1, 4, 0), CharacterEdits.pip_click(1, 4, 3)], [2, 4, 0],
		"3 of 4 left: the last filled pip spends one, the first spends all, the spent pip gives it back")
	check_eq([CharacterEdits.pip_click(4, 4, 0), CharacterEdits.pip_click(0, 4, 3), CharacterEdits.pip_click(2, 4, 9)], [3, 1, 2],
		"none left: the first pip comes back; all left: the last is spent; outside the row nothing changes")
	check_eq(CharacterEdits.pip_click(7, 4, 1), 2, "a stored count above the maximum counts as all spent")
	var wiz := rec("srd-5.2.1", [["wizard", 5]], {"INT": 16})
	var w := CharacterEdits.with_slots_used(wiz, 2, 2, model(wiz))
	w = CharacterEdits.with_slots_used(w, 3, 9, model(w))
	check_eq(w["state"]["slots_used"], [0, 2, 2, 0, 0, 0, 0, 0, 0], "wizard 5: two 2nd-level slots spent; 3rd level clamped to its 2")
	check_eq(CharacterEdits.with_slots_used(w, 0, 1, model(w))["state"]["slots_used"], w["state"]["slots_used"], "level 0 is no slot")
	var lock := rec("srd-5.2.1", [["warlock", 5]])
	check_eq(CharacterEdits.with_pact_used(lock, 3, model(lock))["state"]["pact_used"], 2, "warlock 5: 2 pact slots at most")
	var lock13 := rec("srd-5.2.1", [["warlock", 13]])
	check_eq(CharacterEdits.arcanum_levels(model(lock13)), [6, 7] as Array[int], "warlock 13: Mystic Arcanum of levels 6 and 7")
	check_eq(CharacterEdits.arcanum_levels(model(rec("srd-5.1", [["warlock", 17]]))), [6, 7, 8, 9] as Array[int], "2014 warlock 17: 6 to 9")
	var arc := CharacterEdits.with_arcanum_used(lock13, 7, true)
	arc = CharacterEdits.with_arcanum_used(arc, 6, true)
	check_eq(arc["state"]["arcanum_used"], [6, 7], "both arcana spent")
	check_eq(CharacterEdits.with_arcanum_used(arc, 6, false)["state"]["arcanum_used"], [7], "one back")


func _test_state_edits() -> void:
	section("Hit Point Dice, resources, Exhaustion, HP")
	var mc := rec("srd-5.2.1", [["fighter", 2], ["wizard", 3]])
	var h := CharacterEdits.with_hit_dice_used(mc, "d10", 5, model(mc))
	h = CharacterEdits.with_hit_dice_used(h, "d6", 1, model(h))
	check_eq(h["state"]["hit_dice_used"], {"d10": 2, "d6": 1}, "multiclass dice per size, each within its pool")
	check_eq(CharacterEdits.with_hit_dice_used(h, "d10", 0, model(h))["state"]["hit_dice_used"], {"d6": 1}, "none spent: the entry goes")
	var f := rec("srd-5.1", [["fighter", 5]])
	var r := CharacterEdits.with_resource_used(f, "action-surge", 3, model(f))
	check_eq(r["state"]["resources_used"], {"action-surge": 1}, "Action Surge: one use at most")
	check_eq(CharacterEdits.with_resource_used(r, "rage", 1, model(r))["state"]["resources_used"], {"action-surge": 1},
		"a resource the character lacks is not counted")
	check_eq(CharacterEdits.with_resource_used(r, "action-surge", 0, model(r))["state"]["resources_used"], {}, "used up again: gone")
	check_eq([CharacterEdits.with_exhaustion(f, 9)["state"]["exhaustion"], CharacterEdits.with_exhaustion(f, -2)["state"]["exhaustion"]],
		[6, 0], "Exhaustion 0 to 6")
	var hurt := rec("srd-5.2.1", [["fighter", 3]], {"CON": 14}, {"state": {"hp": 4, "conditions": [],
		"death_saves": {"successes": 0, "failures": 0}}})
	var down := CharacterEdits.with_hp(hurt, -5, model(hurt))
	check_eq([down["state"]["hp"], down["state"]["conditions"]], [0, ["Unconscious"]], "0 HP away from the table: Unconscious")
	down = CharacterEdits.with_death_saves(down, 2, 5)
	check_eq(down["state"]["death_saves"], {"successes": 2, "failures": 3}, "death saves 0 to 3")
	var up := CharacterEdits.with_hp(down, 99, model(down))
	check_eq([up["state"]["hp"], up["state"]["conditions"], up["state"]["death_saves"]], [model(up).hp_max(), [],
		{"successes": 0, "failures": 0}], "healed: within the maximum, awake, death saves reset")
	check_eq(CharacterEdits.with_temp_hp(up, 7)["state"]["hp_temp"], 7, "temp HP")


func _test_proficiency_edits() -> void:
	section("skills and saving throws")
	var w := rec("srd-5.2.1", [["wizard", 4]], {"INT": 16}, {"proficiencies": {"skills": ["arcana"], "expertise": []}})
	var e := CharacterEdits.with_skill_rank(w, "arcana", 2)
	check_eq([e["proficiencies"]["skills"], e["proficiencies"]["expertise"], model(e).skill_bonus("arcana")], [["arcana"], ["arcana"], 3 + 4],
		"expertise: INT +3 and twice the proficiency bonus")
	var n := CharacterEdits.with_skill_rank(e, "arcana", 0)
	check_eq([n["proficiencies"]["skills"], n["proficiencies"]["expertise"]], [[], []], "no proficiency")
	check_eq(CharacterEdits.with_skill_rank(n, "history", 1)["proficiencies"]["skills"], ["history"], "a new skill")
	var s := CharacterEdits.with_save(w, "CON", true, model(w))
	check_eq(s["proficiencies"]["saves"], ["CON", "INT", "WIS"], "the class's saves plus CON, in ability order")
	check_eq(model(CharacterEdits.with_save(s, "WIS", false, model(s))).save_proficiencies(), PackedStringArray(["CON", "INT"]),
		"WIS cleared")


func _test_scores_and_overrides() -> void:
	section("ability scores and entered numbers")
	var w := rec("srd-5.2.1", [["wizard", 4]], {"INT": 15}, {"background": {"id": "sage", "increases": {"INT": 2, "WIS": 1}}})
	check_eq(model(w).ability_score("INT"), 17, "15 + 2 from the background")
	var s := CharacterEdits.with_score(w, "INT", 18, db24)
	check_eq([s["abilities"]["base"]["INT"], model(s).ability_score("INT")], [16, 18], "INT 18: the base score moves to 16")
	var capped := CharacterEdits.with_score(rec("srd-5.2.1", [["wizard", 4]], {"INT": 19},
		{"background": {"id": "sage", "increases": {"INT": 2}}}), "INT", 21, db24)
	check_eq([model(capped).ability_score("INT"), capped["abilities"]["increases"][-1]["source"]], [21, "sheet"],
		"above the cap of 20: an increase from the sheet")
	var o := CharacterEdits.with_override(w, "ac", 16)
	o = CharacterEdits.with_override(o, "hp_max", 0)
	o = CharacterEdits.with_override(o, "speed", 999)
	check_eq([model(o).armor_class(), o["overrides"]["hp_max"], model(o).speed()], [16, 1, 200], "AC 16; max HP at least 1; speed at most 200")
	var back := CharacterEdits.with_override(o, "ac", null)
	back = CharacterEdits.with_override(back, "initiative_bonus", null)
	check_eq([back["overrides"]["ac"], back["overrides"]["initiative_bonus"], model(back).armor_class()], [null, 0, 10],
		"from the rules again: 10 + DEX")
	check_eq(CharacterEdits.with_override(w, "level", 5), w, "only entered numbers")
	check_eq([CharacterEdits.with_text(w, "name", "  Ilse ")["name"], CharacterEdits.with_text(w, "notes", "a\n")["notes"]], ["Ilse", "a\n"],
		"names are trimmed, notes kept as typed")
	check_eq(CharacterEdits.with_text(w, "id", "x"), w, "only text keys")


func _test_stamping() -> void:
	section("state stamps")
	var w := rec("srd-5.2.1", [["wizard", 3]], {}, {"state": {"hp": 10, "slots_used": [0, 0, 0, 0, 0, 0, 0, 0, 0], "updated": "", "from": "map_library/Forest"}})
	var slots := CharacterEdits.with_slots_used(w, 1, 1, model(w))
	check_eq(CharacterEdits.stamped(w, slots, "", false)["state"]["updated"], "", "away from a table a slot is no travelling state: no stamp")
	var at_table := CharacterEdits.stamped(w, slots, "map_library/Castle", true)
	check(at_table["state"]["updated"] != "" and at_table["state"]["from"] == "map_library/Castle", "at a table every state change is stamped")
	var hp := CharacterEdits.stamped(w, CharacterEdits.with_hp(w, 3, model(w)), "", false)
	check(hp["state"]["updated"] != "" and hp["state"]["from"] == "", "HP away from a table: stamped with no table")


func _test_short_rest() -> void:
	section("Short Rest")
	var f := rec("srd-5.2.1", [["fighter", 3]], {"CON": 14}, {"state": {"hp": 5, "hit_dice_used": {}, "resources_used": {"second-wind": 2, "action-surge": 1}}})
	var r := PartyRest.short_rest(f, [{"die": "d10", "roll": 3}, {"die": "d10", "roll": 9}])
	var s: Dictionary = r["record"]["state"]
	check_eq([r["ok"], s["hp"], s["hit_dice_used"], s["resources_used"]], [true, 21, {"d10": 2}, {"second-wind": 1}],
		"2024 fighter: 3 + 2 and 9 + 2 HP, two dice spent, Action Surge back, one Second Wind back")
	check_eq(r["text"], "Mira spends 2 Hit Point Dice (d10: 3, 9) and regains 16 HP (21/28); Second Wind +1; Action Surge back",
		"one line for the log")
	var wiz := rec("srd-5.1", [["wizard", 5]], {}, {"state": {"hp": 20, "hit_dice_used": {"d6": 3}, "slots_used": [2, 1, 0, 0, 0, 0, 0, 0, 0]}})
	var w := PartyRest.short_rest(wiz, [])
	check_eq([w["record"]["state"]["hit_dice_used"], w["record"]["state"]["slots_used"]], [{"d6": 3}, [2, 1, 0, 0, 0, 0, 0, 0, 0]],
		"a Short Rest recovers no Hit Point Dice and no spell slots (the classic app gave half the level's dice back)")
	check_eq(w["text"], "Mira spends no Hit Point Dice", "nothing spent")
	for ruleset in ["srd-5.2.1", "srd-5.1"]:
		var lock := rec(ruleset, [["warlock", 5]], {}, {"state": {"hp": 30, "pact_used": 2}})
		var l := PartyRest.short_rest(lock, [])
		check(l["record"]["state"]["pact_used"] == 0 and str(l["text"]).contains("pact slots back (2)"),
			"%s warlock: pact slots come back on a Short Rest (never in the classic app)" % ruleset)
	var down := rec("srd-5.1", [["fighter", 3]], {"CON": 10}, {"state": {"hp": 0, "conditions": ["Unconscious", "Stable"],
		"death_saves": {"successes": 3, "failures": 1}}})
	var d := PartyRest.short_rest(down, [{"die": "d10", "roll": 4}])
	check_eq([d["record"]["state"]["hp"], d["record"]["state"]["conditions"], d["record"]["state"]["death_saves"]],
		[4, [], {"successes": 0, "failures": 0}], "spending a die at 0 HP wakes the character up")
	var dead := rec("srd-5.2.1", [["fighter", 3]], {}, {"state": {"hp": 0, "conditions": ["Dead"]}})
	check(not PartyRest.short_rest(dead, [{"die": "d10", "roll": 4}])["ok"], "the dead do not rest")


func _test_rest_extras() -> void:
	section("Short Rest: 1 HP in 2024, recovery features, Concentration")
	var down := rec("srd-5.2.1", [["fighter", 3]], {"CON": 10}, {"state": {"hp": 0, "conditions": ["Unconscious"],
		"death_saves": {"successes": 1, "failures": 0}}})
	var no := PartyRest.short_rest(down, [{"die": "d10", "roll": 4}])
	check(not no["ok"] and no["record"] == down and str(no["text"]).contains("a Short Rest needs at least 1 HP")
		and PartyRest.short_rest_blocked(down), "2024: no Short Rest at 0 HP")
	var forced := PartyRest.short_rest(down, [{"die": "d10", "roll": 4}], null, true)
	check_eq([forced["ok"], forced["record"]["state"]["hp"], forced["record"]["state"]["conditions"],
		forced["record"]["state"]["death_saves"]], [true, 5, [], {"successes": 0, "failures": 0}],
		"the DM's override: as if at 1 HP (1 + 4), awake, death saves reset")
	var wiz := rec("srd-5.2.1", [["wizard", 6]], {"INT": 16}, {"state": {"hp": 20, "slots_used": [2, 1, 1, 0, 0, 0, 0, 0, 0]}})
	var back := PartyRest.short_rest(wiz, [], null, false, [{"id": "arcane-recovery", "pick": [1, 2]}])
	check_eq([back["record"]["state"]["slots_used"], back["record"]["state"]["resources_used"]],
		[[1, 0, 1, 0, 0, 0, 0, 0, 0], {"arcane-recovery": 1}], "Arcane Recovery: a 1st- and a 2nd-level slot (3 levels allowed)")
	check(str(back["text"]).ends_with("Arcane Recovery: 1st, 2nd-level slots back"), "…in the log line: " + str(back["text"]))
	var over := RestRules.recover(model(wiz), "arcane-recovery", [3, 1])
	check(not over["ok"] and over["warnings"][0] == "4 slot levels chosen, 3 allowed", "over the budget: refused")
	check(not RestRules.recover(model(wiz), "arcane-recovery", [1, 1, 1])["ok"], "only two 1st-level slots were spent")
	var sorc := rec("srd-5.2.1", [["sorcerer", 6]], {"CHA": 16}, {"state": {"hp": 30, "resources_used": {"sorcery-points": 5}}})
	var pts := PartyRest.short_rest(sorc, [], null, false, [{"id": "sorcerous-restoration", "pick": 3}])
	check_eq(pts["record"]["state"]["resources_used"], {"sorcery-points": 2, "sorcerous-restoration": 1},
		"Sorcerous Restoration: 3 Sorcery Points back (half the sorcerer level)")
	check(not RestRules.recover(model(sorc), "sorcerous-restoration", 4)["ok"], "4 is more than half the level")
	var conc := rec("srd-5.1", [["cleric", 5]], {}, {"state": {"hp": 20, "concentration": {"spell": "bless", "name": "Bless",
		"rounds_left": 10}}})
	var c := PartyRest.short_rest(conc, [])
	check(SpellTracker.concentration_of(c["record"]).is_empty() and str(c["text"]).ends_with("concentration on Bless ends"),
		"a Short Rest (1 hour) ends a 1-minute spell")
	conc["state"]["concentration"]["rounds_left"] = 4800
	check(not SpellTracker.concentration_of(PartyRest.short_rest(conc, [])["record"]).is_empty(), "…not an 8-hour one")
	check(SpellTracker.concentration_of(PartyRest.long_rest(conc)["record"]).is_empty(), "a Long Rest ends any")


func _test_exhaustion_numbers() -> void:
	section("Exhaustion in the numbers the table uses")
	var f24 := rec("srd-5.2.1", [["fighter", 5]], {"DEX": 14, "CON": 14}, {"state": {"hp": 40, "exhaustion": 3}})
	var m24 := model(f24)
	check_eq([m24.effective_speed(), m24.effective_initiative(), m24.effective_hp_max()], [15, 2 - 6, m24.hp_max()],
		"2024 Exhaustion 3: 15 ft slower, initiative -6, max HP as it is")
	var c := CreatureState.create("Bram", 44)
	var fields := CharacterLink.fields_for(f24, m24, c)
	check_eq([fields["speed"], fields["initiative_modifier"]], [15, -4], "the token gets them")
	var taken := CharacterLink.apply_changes(f24, [{"key": "speed", "table": 20}, {"key": "initiative_modifier", "table": -2}], db24)
	var tm := model(taken)
	check_eq([taken["overrides"]["speed"], tm.effective_speed(), tm.effective_initiative()], [35, 20, -2],
		"the DM's table edits: 20 ft shown = 35 ft without Exhaustion; initiative as typed")
	var f14 := rec("srd-5.1", [["fighter", 5]], {"CON": 14}, {"state": {"hp": 44, "exhaustion": 3}})
	check_eq([model(f14).effective_speed(), model(f14).effective_hp_max()], [15, 44], "2014 Exhaustion 3: speed halved")
	var four := CharacterEdits.with_exhaustion(f14, 4)
	check_eq([model(four).effective_hp_max(), four["state"]["hp"]], [22, 22], "2014 Exhaustion 4: max HP halved, the HP follow")
	check_eq(CharacterEdits.with_hp(four, 40, model(four))["state"]["hp"], 22, "healing stops at the halved maximum")
	check_eq(model(CharacterEdits.with_exhaustion(f14, 5)).effective_speed(), 0, "Exhaustion 5: speed 0")
	var halved := CharacterLink.apply_changes(four, [{"key": "hp_max", "table": 30}], db14)
	check_eq(halved["overrides"]["hp_max"], 60, "a max HP typed at the table under Exhaustion 4 is half the character's")
	var rested := PartyRest.long_rest(four)
	check_eq([rested["record"]["state"]["exhaustion"], rested["record"]["state"]["hp"]], [3, 44],
		"a Long Rest: Exhaustion 3, so HP to the full maximum")


func _test_long_rest() -> void:
	section("Long Rest")
	var state := {"hp": 3, "hp_temp": 5, "slots_used": [3, 2, 1, 0, 0, 0, 0, 0, 0], "pact_used": 1, "arcanum_used": [6],
		"resources_used": {"arcane-recovery": 1}, "hit_dice_used": {"d6": 8}, "exhaustion": 2,
		"death_saves": {"successes": 1, "failures": 2}, "conditions": []}
	var w14 := rec("srd-5.1", [["wizard", 8]], {"CON": 12}, {"state": state.duplicate(true)})
	var r := PartyRest.long_rest(w14)
	var s: Dictionary = r["record"]["state"]
	check_eq([s["hp"], s["hp_temp"], s["slots_used"], s["pact_used"], s["arcanum_used"], s["resources_used"], s["exhaustion"]],
		[model(w14).hp_max(), 0, [0, 0, 0, 0, 0, 0, 0, 0, 0], 0, [], {}, 1], "2014: HP, temp HP, slots, features, Exhaustion −1")
	check_eq(s["hit_dice_used"], {"d6": 4}, "2014: half the Hit Point Dice back (4 of 8)")
	check(str(r["text"]).contains("4 Hit Point Dice back") and str(r["text"]).contains("Exhaustion 2 → 1")
		and str(r["text"]).contains("spell slots back") and str(r["text"]).contains("temporary HP gone"), "the log line: " + str(r["text"]))
	var w24 := rec("srd-5.2.1", [["wizard", 8]], {"CON": 12}, {"state": state.duplicate(true)})
	check_eq(PartyRest.long_rest(w24)["record"]["state"]["hit_dice_used"], {}, "2024: every Hit Point Die back")
	var zero := rec("srd-5.2.1", [["wizard", 8]], {}, {"state": {"hp": 0, "conditions": ["Unconscious"]}})
	var z := PartyRest.long_rest(zero)
	check(not z["ok"] and z["record"] == zero and str(z["text"]).contains("needs at least 1 HP"), "no benefit at 0 HP")


func _test_hit_die_rolls() -> void:
	section("Hit Point Die rolls")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var seen: Array[String] = []
	var roller := func(expr: String) -> DiceRoller.RollResult:
		seen.append(expr)
		return DiceRoller.roll(expr, rng, "Mira")
	var rolls := PartyRest.roll_hit_dice("d8", 3, roller)
	check(rolls.size() == 3 and rolls.all(func(v: int) -> bool: return v >= 1 and v <= 8) and seen == ["3d8"],
		"three d8 in one logged roll: %s" % str(rolls))
	check_eq([PartyRest.roll_hit_dice("d8", 0).size(), PartyRest.roll_hit_dice("x", 2).size()], [0, 0], "nothing to roll")
	check_eq([PartyRest.parse_rolls("5, 3", 8), PartyRest.parse_rolls("5 3", 8), PartyRest.parse_rolls("9", 8), PartyRest.parse_rolls("a", 8)],
		[[5, 3], [5, 3], [], []], "physical dice typed in: values 1 to the die's size")


func _test_builder() -> void:
	section("a new character at level N")
	var eights := {"STR": 8, "DEX": 8, "CON": 8, "INT": 8, "WIS": 8, "CHA": 8}
	var buy := {"STR": 15, "DEX": 15, "CON": 15, "INT": 8, "WIS": 8, "CHA": 8}
	check_eq([CharacterBuilder.point_cost(eights), CharacterBuilder.point_cost(buy), CharacterBuilder.point_cost({"STR": 16})],
		[0, 27, -1], "point buy: 8s cost nothing, three 15s cost 27, 16 is out")
	var array := {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}
	check(CharacterBuilder.score_problems("standard", array).is_empty(), "the standard array once each: fine")
	check(not CharacterBuilder.score_problems("standard", buy).is_empty(), "…anything else warns")
	var over := buy.duplicate()
	over["INT"] = 10
	check(CharacterBuilder.score_problems("point_buy", over)[0].contains("29 points"), "29 points warn")
	check(not CharacterBuilder.score_problems("manual", {"STR": 19}).is_empty() and CharacterBuilder.score_problems("manual", array).is_empty(),
		"manual: 3 to 18 before bonuses")
	var rolls: Array[int] = []
	var roll := func(die: int) -> int:
		rolls.append(die)
		return 6
	var cleric := CharacterBuilder.build("c_cleric01", {"name": "Tova", "class": "cleric", "subclass": "life-domain", "level": 3,
		"species": "dwarf", "lineage": "hill-dwarf", "background": "acolyte", "hp_method": "roll",
		"scores": {"STR": 10, "DEX": 8, "CON": 14, "INT": 10, "WIS": 15, "CHA": 12}}, db14, roll)
	var cm := model(cleric)
	check_eq([cm.total_level(), cm.subclass_of("cleric"), rolls, cleric["level_log"][1]["hp"], cleric["level_log"][0]["hp"]],
		[3, "life-domain", [8, 8], {"method": "roll", "die": 6}, {"method": "max"}],
		"2014 cleric 3: the domain at level 1, levels 2 and 3 rolled (kept in the level log), level 1 at the maximum")
	check_eq([cm.ability_score("CON"), cm.ability_score("WIS"), cm.hp_max(), int(cleric["state"]["hp"]), Advancement.xp_of(cleric)],
		[16, 16, 8 + 3 + 2 * (6 + 3) + 3, cm.hp_max(), 900],
		"hill dwarf: CON 16, WIS 16; HP 8 + 6 + 6 + CON and Dwarven Toughness; full HP; level 3's 900 XP")
	check_eq(cleric["proficiencies"]["skills"], ["insight", "religion"], "the acolyte's skills")
	var wiz := CharacterBuilder.build("c_wizard01", {"name": "Ilse", "class": "wizard", "level": 1, "species": "elf",
		"background": "sage", "background_increases": {"INT": 2, "WIS": 1}, "scores": array}, db24)
	var wm := model(wiz)
	check_eq([wm.ability_score("INT"), wm.ability_score("WIS"), wiz["feats"], wiz["proficiencies"]["skills"], wm.hp_max()],
		[17, 13, ["magic-initiate"], ["arcana", "history"], 6 + 1],
		"2024 sage wizard: +2 INT +1 WIS, the origin feat, the background's skills, 6 + CON HP")
	check_eq(CharacterBuilder.subclass_level(db14, "wizard"), 2, "2014 wizards pick their tradition at 2")
