extends "res://tests/lib/assertions.gd"

## Level-up plans, applying a level, Short and Long Rests and the custom content overlay, both editions.

const Rules := preload("res://tests/test_rules.gd")

var db24: RulesDB
var db14: RulesDB


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	db24 = RulesDB.load_ruleset("srd-5.2.1", "-")
	db14 = RulesDB.load_ruleset("srd-5.1", "-")
	_test_prerequisites()
	_test_first_level()
	_test_level_choices()
	_test_spell_choices()
	_test_plan_numbers()
	_test_validate()
	_test_apply()
	_test_short_rest()
	_test_long_rest()
	_test_slot_recovery()
	_test_custom_content()
	finish()


func model(ruleset: String, plan: Array, base: Dictionary = {}, extra: Dictionary = {}) -> CharacterModel:
	return CharacterModel.new(Rules.char_rec(ruleset, plan, base, extra), db24 if ruleset == "srd-5.2.1" else db14)


func types_of(the_plan: Dictionary) -> Array:
	return (the_plan["choices"] as Array).map(func(c: Dictionary) -> String: return c["type"])


func choice(the_plan: Dictionary, type: String) -> Dictionary:
	for c: Dictionary in the_plan["choices"]:
		if c["type"] == type:
			return c
	return {}


func _test_prerequisites() -> void:
	section("multiclass prerequisites")
	var wiz := model("srd-5.2.1", [["wizard", 3]], {"INT": 15, "STR": 8, "DEX": 8})
	var pre := LevelUpPlan.prerequisites(wiz, "fighter")
	check(not pre["ok"] and (pre["missing"] as Dictionary).has("fighter"), "fighter needs STR or DEX 13")
	check(LevelUpPlan.prerequisites(model("srd-5.2.1", [["wizard", 3]], {"INT": 15, "DEX": 13}), "fighter")["ok"],
		"DEX 13 is enough for fighter")
	var weak := model("srd-5.1", [["wizard", 3]], {"INT": 12, "CHA": 16})
	pre = LevelUpPlan.prerequisites(weak, "sorcerer")
	check(not pre["ok"] and (pre["missing"] as Dictionary).has("wizard"), "the current class's minimum counts too")
	check(not LevelUpPlan.prerequisites(model("srd-5.2.1", [["fighter", 2]], {"STR": 14, "DEX": 13, "WIS": 12}), "monk")["ok"],
		"monk needs DEX and WIS 13")
	var opts := LevelUpPlan.options(wiz)
	check_eq(opts.size(), 12, "every class is an option")
	var f: Dictionary = opts.filter(func(o: Dictionary) -> bool: return o["class"] == "fighter")[0]
	check(not f["ok"] and (f["warnings"] as PackedStringArray).size() == 1 and f["level"] == 1, "illegal multiclass warns, never hides")
	var w: Dictionary = opts.filter(func(o: Dictionary) -> bool: return o["class"] == "wizard")[0]
	check(w["ok"] and w["level"] == 4 and not w["new_class"], "same class is always allowed")
	var plan := LevelUpPlan.plan(wiz, "fighter")
	check(plan["warnings"].size() > 0 and plan.has("multiclass"), "plan carries the prerequisite warning")
	check(not LevelUpPlan.plan(model("srd-5.2.1", [["wizard", 20]], {"INT": 15}), "wizard")["warnings"].is_empty(),
		"no level 21")


func _test_first_level() -> void:
	section("first level")
	var blank := CharacterModel.new({"ruleset": "srd-5.2.1", "abilities": {"base": {"CON": 14}}}, db24)
	var p := LevelUpPlan.plan(blank, "wizard")
	check_eq([p["level"], p["total_level"], p["hp"]["first_level"], p["hp"]["gain_fixed"]], [1, 1, true, 8],
		"level 1 takes the hit die's maximum + CON")
	check_eq(choice(p, "skills")["count"], 2, "class skills at character creation")
	check_eq([choice(p, "cantrips")["count"], choice(p, "spellbook")["count"]], [3, 6], "3 cantrips, 6 spellbook spells")
	var cleric := LevelUpPlan.plan(CharacterModel.new({"ruleset": "srd-5.2.1"}, db24), "cleric")
	check(choice(cleric, "spells").is_empty() and choice(cleric, "cantrips")["count"] == 3,
		"2024 cleric prepares from the whole list (no spells pick)")
	check(choice(cleric, "option")["feature"] == "cleric-divine-order", "Divine Order at cleric 1")
	var sorc := LevelUpPlan.plan(CharacterModel.new({"ruleset": "srd-5.2.1"}, db24), "sorcerer")
	check_eq([choice(sorc, "cantrips")["count"], choice(sorc, "spells")["count"]], [4, 2], "2024 sorcerer 1: 4 cantrips, 2 spells")
	var pal24 := LevelUpPlan.plan(CharacterModel.new({"ruleset": "srd-5.2.1"}, db24), "paladin")
	check_eq([choice(pal24, "spells")["count"], choice(pal24, "weapon_mastery")["count"]], [2, 2], "2024 paladin 1 spells and masteries")
	var pal14 := LevelUpPlan.plan(CharacterModel.new({"ruleset": "srd-5.1"}, db14), "paladin")
	check(choice(pal14, "spells").is_empty() and choice(pal14, "cantrips").is_empty(), "2014 paladin 1 has no spells")
	var war14 := LevelUpPlan.plan(CharacterModel.new({"ruleset": "srd-5.1"}, db14), "warlock")
	check_eq([choice(war14, "subclass").is_empty(), choice(war14, "cantrips")["count"], choice(war14, "spells")["count"]],
		[false, 2, 2], "2014 warlock 1: patron, 2 cantrips, 2 spells")
	var fighter := LevelUpPlan.plan(CharacterModel.new({"ruleset": "srd-5.2.1"}, db24), "fighter")
	check_eq([choice(fighter, "weapon_mastery")["count"], choice(fighter, "fighting_style")["options"].size()], [3, 4],
		"2024 fighter 1: 3 masteries, 4 SRD fighting styles")


func _test_level_choices() -> void:
	section("choices by level")
	for cid in db24.class_ids():
		var p := LevelUpPlan.plan(model("srd-5.2.1", [[cid, 2]]), cid)
		check("subclass" in types_of(p), "2024 %s chooses a subclass at 3" % cid)
	var sub14 := {"cleric": 1, "sorcerer": 1, "warlock": 1, "druid": 2, "wizard": 2, "barbarian": 3, "fighter": 3, "rogue": 3}
	for cid: String in sub14:
		var lv: int = sub14[cid]
		var p := LevelUpPlan.plan(model("srd-5.1", [[cid, lv - 1]]) if lv > 1 else CharacterModel.new({"ruleset": "srd-5.1"}, db14), cid)
		check("subclass" in types_of(p), "2014 %s chooses a subclass at %d" % [cid, lv])
	check(not "subclass" in types_of(LevelUpPlan.plan(model("srd-5.2.1", [["wizard", 2, "evoker"]]), "wizard")),
		"no subclass choice once one is set")
	var asi24 := LevelUpPlan.plan(model("srd-5.2.1", [["wizard", 3]]), "wizard")
	check_eq(choice(asi24, "feat")["category"], "general", "2024 level 4: a general feat (ASI is one)")
	check("asi" in types_of(LevelUpPlan.plan(model("srd-5.1", [["wizard", 3]]), "wizard")), "2014 level 4: ASI")
	check_eq(choice(LevelUpPlan.plan(model("srd-5.2.1", [["rogue", 18]]), "rogue"), "feat")["category"], "epic_boon", "2024 level 19: Epic Boon")
	check("asi" in types_of(LevelUpPlan.plan(model("srd-5.1", [["rogue", 18]]), "rogue")), "2014 level 19: ASI")
	check("feat" in types_of(LevelUpPlan.plan(model("srd-5.2.1", [["fighter", 5]]), "fighter")), "2024 fighter 6 extra ASI")
	check("asi" in types_of(LevelUpPlan.plan(model("srd-5.1", [["rogue", 9]]), "rogue")), "2014 rogue 10 extra ASI")
	check_eq(choice(LevelUpPlan.plan(model("srd-5.2.1", [["warlock", 1]]), "warlock"), "invocations")["count"], 2,
		"2024 warlock 2: invocations 1 -> 3")
	check_eq(choice(LevelUpPlan.plan(model("srd-5.1", [["warlock", 1]]), "warlock"), "invocations")["count"], 2,
		"2014 warlock 2: two invocations")
	check(choice(LevelUpPlan.plan(model("srd-5.1", [["warlock", 3]]), "warlock"), "invocations").is_empty(),
		"2014 warlock 4: no new invocation (SRD table, not 5e-database)")
	check_eq(choice(LevelUpPlan.plan(model("srd-5.2.1", [["fighter", 3]]), "fighter"), "weapon_mastery")["count"], 1,
		"2024 fighter 4: one more mastery")
	check_eq(choice(LevelUpPlan.plan(model("srd-5.2.1", [["bard", 1]]), "bard"), "expertise")["count"], 2, "2024 bard 2 expertise")
	check_eq(choice(LevelUpPlan.plan(model("srd-5.2.1", [["warlock", 10]]), "warlock"), "mystic_arcanum")["spell_level"], 6,
		"Mystic Arcanum at warlock 11")
	var hunter := LevelUpPlan.plan(model("srd-5.2.1", [["ranger", 2]]), "ranger")
	check("subclass" in types_of(hunter), "ranger 3 subclass")
	var hunter3 := LevelUpPlan.plan(model("srd-5.2.1", [["ranger", 2, "hunter"]]), "ranger")
	check_eq(choice(hunter3, "option")["feature"], "hunter-hunters-prey", "subclass choices join the plan")
	check(hunter3["features"].has("hunter-hunters-prey"), "subclass features join the plan")
	var picking := LevelUpPlan.plan(model("srd-5.2.1", [["ranger", 2]]), "ranger", "hunter")
	check("subclass" in types_of(picking) and choice(picking, "option").get("feature") == "hunter-hunters-prey"
		and picking["features"].has("hunter-hunters-prey") and picking["subclass"] == "hunter",
		"the subclass picked at this level brings its same-level choices and features (Hunter's Prey)")
	var land24 := LevelUpPlan.plan(model("srd-5.2.1", [["druid", 2]], {"WIS": 16}), "druid", "circle-of-the-land")
	check(not choice(land24, "land_type").is_empty() and "subclass" in types_of(land24), "2024 druid 3: the land type with the circle")
	var land14 := LevelUpPlan.plan(model("srd-5.1", [["druid", 1]], {"WIS": 16}), "druid", "circle-of-the-land")
	check(not choice(land14, "land_type").is_empty() and choice(land14, "cantrips").get("feature") == "circle-of-the-land-bonus-cantrip",
		"2014 druid 2: land type and bonus cantrip with the circle")
	var cantrips_of := func(m: CharacterModel) -> int:
		for sc in m.spellcasting():
			if sc["class"] == "druid":
				return int(sc["cantrips"])
		return -1
	check_eq([cantrips_of.call(model("srd-5.1", [["druid", 1]])), cantrips_of.call(model("srd-5.1", [["druid", 2, "circle-of-the-land"]])),
		cantrips_of.call(model("srd-5.1", [["druid", 4, "circle-of-the-land"]])), land14["spells"]["cantrips"]["after"]], [2, 3, 4, 3],
		"2014 Circle of the Land: its bonus cantrip counts from druid 2 (2, then 3; 4 at druid 4), in the plan's numbers too")
	var new14 := CharacterModel.new({"ruleset": "srd-5.1"}, db14)
	var rogue14 := LevelUpPlan.plan(new14, "rogue")
	var tools: Array = LevelUp.options(new14, choice(rogue14, "expertise"), "rogue").filter(
		func(o: Dictionary) -> bool: return o["id"] == "thieves-tools")
	var new24 := CharacterModel.new({"ruleset": "srd-5.2.1"}, db24)
	check(tools.size() == 1 and tools[0]["name"] == "Thieves' Tools"
		and LevelUp.tool_options(new24, choice(LevelUpPlan.plan(new24, "rogue"), "expertise")).is_empty(),
		"2014 rogue Expertise may take thieves' tools; the 2024 one is skills only")
	var picks14 := {choice(rogue14, "skills")["key"]: ["stealth", "perception", "investigation", "acrobatics"],
		choice(rogue14, "expertise")["key"]: ["investigation", "thieves-tools"]}
	var taken := LevelUpPlan.apply({"ruleset": "srd-5.1"}, "rogue", {"method": "fixed"}, picks14, rogue14)
	check(LevelUpPlan.validate(new14, rogue14, picks14).is_empty()
		and Array(taken["proficiencies"]["expertise"]) == ["investigation", "thieves-tools"],
		"…and a pick of it is no problem and lands in the record's expertise")
	var lore := LevelUpPlan.plan(model("srd-5.1", [["bard", 2]], {"CHA": 16}), "bard", "college-of-lore")
	check(choice(lore, "skills").get("feature") == "college-of-lore-bonus-proficiencies", "2014 bard 3: Lore's Bonus Proficiencies")
	var evoker := LevelUpPlan.plan(model("srd-5.2.1", [["wizard", 2]], {"INT": 16}), "wizard", "evoker")
	check(choice(evoker, "spellbook").get("type") == "spellbook" and (evoker["choices"] as Array).any(func(c: Dictionary) -> bool:
		return c.get("feature") == "evoker-evocation-savant"), "2024 wizard 3: Evocation Savant with the Evoker")
	var dragon := LevelUpPlan.plan(CharacterModel.new({"ruleset": "srd-5.1"}, db14), "sorcerer", "draconic-bloodline")
	check(choice(dragon, "option").get("feature") == "draconic-bloodline-dragon-ancestor" and dragon["hp"]["hp_max_after_fixed"] == 7,
		"2014 sorcerer 1: Dragon Ancestor, and Draconic Resilience's HP in the numbers")
	check(LevelUpPlan.plan(model("srd-5.2.1", [["ranger", 3]]), "ranger", "hunter")["subclass"] == "",
		"no subclass is taken at a level that does not pick one")
	var dev := LevelUpPlan.plan(model("srd-5.2.1", [["paladin", 2]], {"CHA": 16}), "paladin", "oath-of-devotion")
	check_eq(Array(dev["spells"]["always_prepared_new"]), ["protection-from-evil-and-good", "shield-of-faith"],
		"the oath's spells of the level count in the plan")
	var mc := LevelUpPlan.plan(model("srd-5.2.1", [["fighter", 3]], {"DEX": 14, "STR": 14}), "rogue")
	check_eq([mc["new_class"], choice(mc, "skills")["count"], (mc["multiclass"]["proficiencies"]["tools"] as Array)],
		[true, 1, ["thieves-tools"]], "multiclass rogue: one skill and thieves' tools")
	check(not "skills" in types_of(LevelUpPlan.plan(model("srd-5.2.1", [["fighter", 3]], {"WIS": 14}), "cleric")),
		"multiclass cleric gains no skill")


func _test_spell_choices() -> void:
	section("spell choices")
	var bard := LevelUpPlan.plan(model("srd-5.2.1", [["bard", 4]], {"CHA": 16}), "bard")
	check_eq([choice(bard, "spells")["count"], choice(bard, "spells")["max_level"]], [2, 3], "2024 bard 5: two more spells up to level 3")
	check(not choice(bard, "spell_swap").is_empty() and not choice(bard, "cantrip_swap").is_empty(), "bard may swap a spell and a cantrip")
	var wiz := LevelUpPlan.plan(model("srd-5.2.1", [["wizard", 4]], {"INT": 16}), "wizard")
	check_eq([choice(wiz, "spellbook")["count"], wiz["spells"]["prepared"]["before"], wiz["spells"]["prepared"]["after"]], [2, 7, 9],
		"2024 wizard 5: 2 spellbook spells, prepared 7 -> 9")
	check(choice(wiz, "spell_swap").is_empty(), "wizards change prepared spells after a Long Rest instead")
	var cleric14 := LevelUpPlan.plan(model("srd-5.1", [["cleric", 4]], {"WIS": 16}), "cleric")
	check_eq([cleric14["spells"]["prepared"]["before"], cleric14["spells"]["prepared"]["after"]], [7, 8], "2014 cleric prepared = WIS + level")
	check(choice(cleric14, "spells").is_empty(), "2014 cleric picks no spells at level-up")
	var ranger14 := LevelUpPlan.plan(model("srd-5.1", [["ranger", 1]], {"WIS": 14}), "ranger")
	check_eq([choice(ranger14, "spells")["count"], choice(ranger14, "spell_swap")], [2, {}], "2014 ranger 2 learns 2 spells")
	var ranger14b := LevelUpPlan.plan(model("srd-5.1", [["ranger", 2]], {"WIS": 14}), "ranger")
	check_eq(choice(ranger14b, "spells")["count"], 1, "2014 ranger 3 learns 1 more")
	check(not choice(ranger14b, "spell_swap").is_empty(), "2014 ranger may swap one on level-up")
	var pal24 := LevelUpPlan.plan(model("srd-5.2.1", [["paladin", 4]], {"CHA": 16}), "paladin")
	check_eq(choice(pal24, "spells")["count"], 1, "2024 paladin 5: prepared 5 -> 6")
	var life := LevelUpPlan.plan(model("srd-5.2.1", [["cleric", 4, "life-domain"]]), "cleric")
	check_eq(Array(life["spells"]["always_prepared_new"]), ["mass-healing-word", "revivify"], "new Life Domain spells at 5")
	var war := LevelUpPlan.plan(model("srd-5.2.1", [["warlock", 2]]), "warlock")
	check_eq([war["pact"]["before"]["level"], war["pact"]["after"]["level"], choice(war, "spells")["max_level"]], [1, 2, 2],
		"warlock 3: pact slots become level 2")
	for lv in [9, 13, 17]:
		var secrets := LevelUpPlan.plan(model("srd-5.1", [["bard", lv, "college-of-lore"]], {"CHA": 16}), "bard")
		var asked := 0
		for c: Dictionary in secrets["choices"]:
			if c["type"] == "spells" and not c.get("fill", false):
				asked += int(c["count"])
		check(asked == secrets["spells"]["prepared"]["after"] - secrets["spells"]["prepared"]["before"] and asked == 2
			and choice(secrets, "spells")["lists"] == "any", "2014 bard %d: Magical Secrets are the 2 new known spells, not 2 more" % (lv + 1))
	var rec := Rules.char_rec("srd-5.1", [["bard", 9, "college-of-lore"]], {"CHA": 16})
	var after := LevelUpPlan.apply(rec, "bard", {"method": "fixed"}, {"bard-magical-secrets": ["fireball", "counterspell"]},
		LevelUpPlan.plan(CharacterModel.new(rec, db14), "bard"))
	check_eq(after["spells"]["bard"]["known"], ["fireball", "counterspell"], "…and go into the known spells")
	var b24 := LevelUpPlan.plan(model("srd-5.2.1", [["bard", 9]], {"CHA": 16}), "bard")
	check(choice(b24, "spells")["lists"] == ["bard", "cleric", "druid", "wizard"] and choice(b24, "spell_swap")["lists"] == choice(b24, "spells")["lists"]
		and choice(b24, "cantrips").get("list") == "bard", "2024 bard 10 Magical Secrets: new and swapped spells from four lists, cantrips the bard's")
	var picks := {choice(b24, "spells")["key"]: ["cure-wounds"], choice(b24, "cantrips")["key"]: ["vicious-mockery"]}
	var b24_warn := LevelUpPlan.validate(model("srd-5.2.1", [["bard", 9]], {"CHA": 16}), b24, picks)
	check(b24_warn.is_empty(), "a Cleric spell is fine for a 2024 bard 10" + ("" if b24_warn.is_empty() else ": " + ", ".join(b24_warn)))
	var b9 := LevelUpPlan.plan(model("srd-5.2.1", [["bard", 8]], {"CHA": 16}), "bard")
	check(choice(b9, "spells").get("list") == "bard" and not choice(b9, "spells").has("lists"), "…a bard 9 only from the bard list")


func _test_plan_numbers() -> void:
	section("plan numbers")
	var rs := model("srd-5.2.1", [["ranger", 4], ["sorcerer", 2]], {"DEX": 14, "WIS": 14, "CHA": 14})
	var p := LevelUpPlan.plan(rs, "sorcerer")
	check_eq([p["slots"]["before"], p["slots"]["after"]], [[4, 3, 0, 0, 0, 0, 0, 0, 0], [4, 3, 2, 0, 0, 0, 0, 0, 0]],
		"2024 Ranger 4 / Sorcerer 2 -> 3 adds 3rd-level slots")
	check_eq([p["spells"]["max_spell_level"]["after"], choice(p, "spells")["max_level"]], [2, 2],
		"but the sorcerer can only prepare up to level 2")
	var ps := model("srd-5.2.1", [["paladin", 3]], {"STR": 13, "CHA": 13})
	var p24 := LevelUpPlan.plan(ps, "sorcerer")
	var p14 := LevelUpPlan.plan(model("srd-5.1", [["paladin", 3]], {"STR": 13, "CHA": 13}), "sorcerer")
	check_eq([p24["slots"]["after"], p14["slots"]["after"]], [[4, 2, 0, 0, 0, 0, 0, 0, 0], [3, 0, 0, 0, 0, 0, 0, 0, 0]],
		"Paladin 3 / Sorcerer 1: 4/2 in 2024, three 1st-level slots in 2014")
	var f := LevelUpPlan.plan(model("srd-5.2.1", [["fighter", 4]], {"CON": 14}), "fighter")
	check_eq([f["proficiency_bonus"]["before"], f["proficiency_bonus"]["after"], f["hp"]["gain_fixed"], f["hp"]["roll"]],
		[2, 3, 8, "1d10"], "fighter 5: PB 3, fixed HP 6 + 2")
	var res := LevelUpPlan.plan(model("srd-5.2.1", [["barbarian", 2]]), "barbarian")
	check(res["resources"].any(func(r: Dictionary) -> bool: return r["id"] == "rage" and r["before"] == 2 and r["after"] == 3),
		"barbarian 3: rages 2 -> 3")
	var surge := LevelUpPlan.plan(model("srd-5.1", [["fighter", 1]]), "fighter")
	check(surge["resources"].any(func(r: Dictionary) -> bool: return r["id"] == "action-surge" and r["after"] == 1),
		"fighter 2 gains Action Surge")
	check_eq(LevelUpPlan.plan(model("srd-5.2.1", [["wizard", 1]], {"CON": 1}), "wizard")["hp"]["gain_fixed"], 1, "HP gain at least 1")


func _test_validate() -> void:
	section("validation warns")
	var m := model("srd-5.2.1", [["wizard", 3]], {"INT": 19})
	var p := LevelUpPlan.plan(m, "wizard")
	var ok := LevelUpPlan.validate(m, p, {"feat": "ability-score-improvement", "asi": {"INT": 1, "CON": 1},
		"cantrips": ["light"], "spellbook": ["shield", "misty-step"]})
	check_eq(ok, PackedStringArray(), "a legal level-up has no warnings")
	var bad := LevelUpPlan.validate(m, p, {"feat": "ability-score-improvement", "asi": {"INT": 2},
		"cantrips": ["fireball"], "spellbook": ["cure-wounds"]})
	check(bad.size() >= 3, "over 20, a spell as a cantrip and a cleric spell: %s" % ", ".join(bad))
	check(LevelUpPlan.validate(m, p, {"feat": "boon-of-fate"}).size() > 0, "Epic Boon at level 4 warns")
	check(LevelUpPlan.validate(m, p, {}).size() > 0, "missing picks warn")
	var sub := LevelUpPlan.plan(model("srd-5.2.1", [["wizard", 2]]), "wizard")
	check(LevelUpPlan.validate(model("srd-5.2.1", [["wizard", 2]]), sub, {"subclass": "champion", "spellbook": ["shield", "sleep"]})
		.size() > 0, "a fighter subclass for a wizard warns")
	var g14 := model("srd-5.1", [["fighter", 3]], {"STR": 12})
	check(LevelUpPlan.validate(g14, LevelUpPlan.plan(g14, "fighter"), {"feat": "grappler"}).size() > 0,
		"2014 Grappler needs STR 13")
	var lore := LevelUpPlan.plan(model("srd-5.2.1", [["bard", 5, "college-of-lore"]]), "bard")
	check_eq((lore["choices"] as Array).map(func(c: Dictionary) -> String: return c["key"]).filter(
		func(k: String) -> bool: return k in ["spells", "college-of-lore-magical-discoveries"]).size(), 2,
		"two spell picks with their own keys")
	var picks := LevelUpPlan.validate(model("srd-5.2.1", [["bard", 5, "college-of-lore"]]), lore,
		{"spells": ["fear"], "college-of-lore-magical-discoveries": ["fireball", "revivify"]})
	check_eq(picks, PackedStringArray(), "Magical Discoveries may pick from the cleric, druid and wizard lists")
	var wrong := LevelUpPlan.validate(model("srd-5.2.1", [["bard", 5, "college-of-lore"]]), lore,
		{"spells": ["fireball"], "college-of-lore-magical-discoveries": ["eldritch-blast", "revivify"]})
	check_eq(wrong.size(), 2, "Fireball is no bard spell; Eldritch Blast is on none of the three lists")
	_test_validate_picks()


func _test_validate_picks() -> void:
	section("validation: picks the level does not offer, a feat's +1, the spellbook, options")
	var wiz := model("srd-5.2.1", [["wizard", 5, "evoker"]], {"INT": 16}, {"spells": {"wizard": {"spellbook": ["shield",
		"magic-missile", "fireball", "web"], "prepared": ["shield", "magic-missile", "fireball", "web"]}}})
	var w6 := LevelUpPlan.plan(wiz, "wizard")
	var odd := LevelUpPlan.validate(wiz, w6, {"spellbook": ["haste", "fly"], "asi": {"INT": 2}, "feat": "alert",
		"feat_increase": {"STR": 30, "max": 30}})
	check(odd.size() == 3 and odd[0] == "An ability score increase is no choice at this level" and odd[1] == "A feat is no choice at this level"
		and odd[2] == "A feat's ability increase is no choice at this level", "wizard 6 offers no ASI or feat: each pick warns (%s)" % ", ".join(odd))
	var book := LevelUpPlan.validate(wiz, w6, {"spellbook": ["haste", "fly"], "prepared": ["shield", "magic-missile", "fireball", "web",
		"haste", "counterspell", "lightning-bolt"]})
	check_eq(book, PackedStringArray(["Counterspell is not in the spellbook", "Lightning Bolt is not in the spellbook"]),
		"preparing spells the spellbook lacks warns; this level's new spellbook spells may be prepared")
	var adopted := model("srd-5.2.1", [["wizard", 5]], {"INT": 16}, {"spells": {"wizard": {"spellbook": ["shield"],
		"prepared": ["shield", "fireball"]}}})
	check_eq(LevelUpPlan.validate(adopted, LevelUpPlan.plan(adopted, "wizard"), {"spellbook": ["haste", "fly"], "prepared": ["shield", "fireball"]}),
		PackedStringArray(), "a spell prepared before (a spellbook not fully recorded) is no warning")
	var f3 := model("srd-5.2.1", [["fighter", 3, "champion"]], {"STR": 15, "DEX": 13})
	var f4 := LevelUpPlan.plan(f3, "fighter")
	var wm := {"weapon_mastery": ["longsword", "dagger", "spear"]}
	var picks := {"feat": "grappler", "feat_increase": {"DEX": 1, "max": 20}}
	picks.merge(wm)
	check_eq(LevelUpPlan.validate(f3, f4, picks), PackedStringArray(), "Grappler with its +1 to DEX: no warning")
	picks = {"feat": "grappler"}
	picks.merge(wm)
	check_eq(LevelUpPlan.validate(f3, f4, picks), PackedStringArray(["Grappler: the ability its +1 raises is not chosen"]),
		"Grappler without its +1 warns")
	var again := model("srd-5.2.1", [["fighter", 3, "champion"]], {"STR": 15, "DEX": 13}, {"feats": ["grappler"]})
	picks = {"feat": "grappler", "feat_increase": {"DEX": 1, "max": 20}}
	picks.merge(wm)
	check_eq(LevelUpPlan.validate(again, LevelUpPlan.plan(again, "fighter"), picks), PackedStringArray(["Grappler is taken already"]),
		"a feat that is not repeatable, taken again, warns")
	picks = {"feat": "ability-score-improvement", "asi": {"STR": 2}}
	picks.merge(wm)
	check_eq(LevelUpPlan.validate(again, LevelUpPlan.plan(again, "fighter"), picks), PackedStringArray(),
		"...the repeatable Ability Score Improvement does not")
	picks = {"feat": "alert", "feat_increase": {"CHA": 2, "WIS": 2, "max": 30}}
	picks.merge(wm)
	check_eq(LevelUpPlan.validate(f3, f4, picks), PackedStringArray(["Alert gives no ability score increase (CHA +2, WIS +2)"]),
		"Alert with +2 CHA and +2 WIS warns")
	picks = {"feat": "grappler", "feat_increase": {"CHA": 1, "max": 20}}
	picks.merge(wm)
	check_eq(LevelUpPlan.validate(f3, f4, picks), PackedStringArray(["Grappler raises STR or DEX by 1 up to 20, not CHA +1"]),
		"Grappler's +1 to an ability it does not raise warns")
	picks = {"feat": "alert", "asi": {"STR": 2}}
	picks.merge(wm)
	check_eq(LevelUpPlan.validate(f3, f4, picks), PackedStringArray(["an ability score increase comes with the Ability Score Improvement feat only"]),
		"an ASI next to another feat warns")
	picks = {"feat": "grappler", "feat_increase": {"DEX": 1, "max": 20}, "weapon_mastery": ["longsword", "dagger", "rapier-of-doom"]}
	check_eq(LevelUpPlan.validate(f3, f4, picks), PackedStringArray(["Weapon Mastery: Rapier Of Doom is not one of its options"]),
		"a weapon mastery that is none of the options warns")
	var g14 := model("srd-5.1", [["fighter", 3]], {"STR": 15})
	check_eq(LevelUpPlan.validate(g14, LevelUpPlan.plan(g14, "fighter"), {"asi": {"STR": 2}, "feat": "grappler"}),
		PackedStringArray(["both an ability score increase and a feat chosen"]), "2014: an ASI and a feat at once warns")
	var bard := model("srd-5.2.1", [["bard", 1]], {"CHA": 16}, {"proficiencies": {"skills": ["performance", "persuasion", "deception"]}})
	var b2 := LevelUpPlan.plan(bard, "bard")
	var lacks := Array(LevelUpPlan.validate(bard, b2, {choice(b2, "expertise")["key"]: ["performance", "stealth"]})).filter(
		func(x: String) -> bool: return x.begins_with("Expertise"))
	check(lacks == ["Expertise: Stealth is not one of its options"], "Expertise in a skill the bard lacks warns (%s)" % str(lacks))
	var mc := model("srd-5.2.1", [["fighter", 3]], {"STR": 15, "DEX": 14})
	var rogue := LevelUpPlan.plan(mc, "rogue")
	var rp := {choice(rogue, "skills")["key"]: ["stealth"], choice(rogue, "expertise")["key"]: ["stealth", "athletics"]}
	var rw := Array(LevelUpPlan.validate(mc, rogue, rp))
	check(not rw.any(func(x: String) -> bool: return x.contains("Stealth")) and rw.any(func(x: String) -> bool: return x.contains("Athletics")),
		"a skill picked at this level may take Expertise at once, one not proficient may not (%s)" % str(rw))
	var lock := model("srd-5.2.1", [["warlock", 10]], {"CHA": 18})
	var l11 := LevelUpPlan.plan(lock, "warlock")
	var key: String = choice(l11, "mystic_arcanum")["key"]
	check(LevelUpPlan.validate(lock, l11, {key: "fireball"}).has("Mystic Arcanum: Fireball is not one of its options")
		and not Array(LevelUpPlan.validate(lock, l11, {key: "circle-of-death"})).any(func(x: String) -> bool: return x.contains("Mystic Arcanum")),
		"Mystic Arcanum takes a 6th-level warlock spell, not Fireball")


func _test_apply() -> void:
	section("apply")
	var rec := Rules.char_rec("srd-5.2.1", [["wizard", 3]], {"INT": 16})
	var out := LevelUpPlan.apply(rec, "wizard", {"method": "roll", "die": 5},
		{"feat": "ability-score-improvement", "asi": {"INT": 2}, "cantrips": ["light"], "spellbook": ["shield"]})
	var m := CharacterModel.new(out, db24)
	check_eq([m.total_level(), m.class_level("wizard"), m.ability_score("INT")], [4, 4, 18], "level 4, INT 18")
	check_eq((out["level_log"] as Array).size(), 4, "a log entry per level")
	check_eq(out["level_log"][3]["hp"], {"method": "roll", "die": 5}, "the HP roll is logged")
	check(out["feats"].has("ability-score-improvement") and out["spells"]["wizard"]["spellbook"].has("shield"), "picks applied")
	check_eq((rec["level_log"] as Array).size(), 3, "the input record is not changed")
	var mc := LevelUpPlan.apply(out, "fighter", {"method": "fixed"}, {"skills": ["athletics"]})
	var mm := CharacterModel.new(mc, db24)
	check_eq([mm.class_levels(), mm.total_level(), Array(mm.class_ids())], [{"wizard": 4, "fighter": 1}, 5, ["wizard", "fighter"]],
		"a new class is added after the first")
	check_eq(mm.hp_max(), 6 + 4 + 4 + 5 + 6, "the new class's first level is not the maximum")
	var adopted := {"ruleset": "srd-5.1", "classes": [{"id": "rogue", "level": 3}], "abilities": {"base": {}}}
	var up := LevelUpPlan.apply(adopted, "rogue", {"method": "fixed"}, {"asi": {"DEX": 2}})
	check_eq([CharacterModel.new(up, db14).total_level(), (up["level_log"] as Array).size()], [4, 4],
		"an adopted record gets its level log first")
	var sub := LevelUpPlan.apply(Rules.char_rec("srd-5.2.1", [["cleric", 2]]), "cleric", {"method": "fixed"}, {"subclass": "life-domain"})
	check_eq(CharacterModel.new(sub, db24).subclass_of("cleric"), "life-domain", "subclass stored on the class")
	var evo_rec := Rules.char_rec("srd-5.2.1", [["wizard", 2, "evoker"]])
	var evo_plan := LevelUpPlan.plan(CharacterModel.new(evo_rec, db24), "wizard")
	var evo := LevelUpPlan.apply(evo_rec, "wizard", {"method": "fixed"},
		{"spellbook": ["shield", "sleep"], "evoker-evocation-savant": ["burning-hands", "shatter"]}, evo_plan)
	check_eq(Array(evo["spells"]["wizard"]["spellbook"]), ["shield", "sleep", "burning-hands", "shatter"],
		"Evocation Savant spells go into the spellbook")
	var lore_rec := Rules.char_rec("srd-5.2.1", [["bard", 2, "college-of-lore"]], {}, {"proficiencies": {"skills": ["performance"]}})
	var lore_plan := LevelUpPlan.plan(CharacterModel.new(lore_rec, db24), "bard")
	var lore_up := LevelUpPlan.apply(lore_rec, "bard", {"method": "fixed"},
		{"college-of-lore-bonus-proficiencies": ["arcana", "history", "nature"]}, lore_plan)
	check_eq(Array(lore_up["proficiencies"]["skills"]), ["performance", "arcana", "history", "nature"], "Bonus Proficiencies add skills")


func _test_short_rest() -> void:
	section("short rest")
	var hurt := model("srd-5.2.1", [["fighter", 3]], {"CON": 14}, {"state": {"hp": 5, "hit_dice_used": {}}})
	var r := RestRules.short_rest(hurt, [{"die": "d10", "roll": 3}, {"die": "d10", "roll": 9}])
	check_eq([r["hp_gained"], r["state"]["hp"], r["state"]["hit_dice_used"]], [16, 21, {"d10": 2}], "spent dice heal roll + CON")
	var r2 := RestRules.short_rest(hurt, [{"die": "d10", "roll": 10}, {"die": "d10", "roll": 10}, {"die": "d10", "roll": 10},
		{"die": "d10", "roll": 10}])
	check_eq([r2["state"]["hp"], r2["spent"].size(), r2["warnings"].size()], [hurt.hp_max(), 3, 1], "no more dice than the pool; HP capped")
	var frail24 := model("srd-5.2.1", [["wizard", 2]], {"CON": 4}, {"state": {"hp": 1}})
	var frail14 := model("srd-5.1", [["wizard", 2]], {"CON": 4}, {"state": {"hp": 1}})
	check_eq([RestRules.short_rest(frail24, [{"die": "d6", "roll": 1}])["hp_gained"],
		RestRules.short_rest(frail14, [{"die": "d6", "roll": 1}])["hp_gained"]], [1, 0], "2024 heals at least 1 per die, 2014 not")
	var lock := model("srd-5.2.1", [["warlock", 5]], {}, {"state": {"pact_used": 2, "slots_used": [0, 0, 0, 0, 0, 0, 0, 0, 0]}})
	var lr := RestRules.short_rest(lock)
	check_eq([lr["state"]["pact_used"], lr["recovered"]["pact"]], [0, 2], "pact slots come back on a Short Rest")
	var wiz := model("srd-5.2.1", [["wizard", 5]], {}, {"state": {"slots_used": [2, 1, 0, 0, 0, 0, 0, 0, 0], "hit_dice_used": {"d6": 2}}})
	var wr := RestRules.short_rest(wiz)
	check_eq([wr["state"]["slots_used"], wr["state"]["hit_dice_used"]], [[2, 1, 0, 0, 0, 0, 0, 0, 0], {"d6": 2}],
		"a Short Rest restores no spell slots and no Hit Point Dice")
	var cl24 := model("srd-5.2.1", [["cleric", 6]], {}, {"state": {"resources_used": {"channel-divinity": 3}}})
	var cl14 := model("srd-5.1", [["cleric", 6]], {}, {"state": {"resources_used": {"channel-divinity": 2}}})
	check_eq([RestRules.short_rest(cl24)["state"]["resources_used"]["channel-divinity"],
		RestRules.short_rest(cl14)["state"]["resources_used"]["channel-divinity"]], [2, 0],
		"Channel Divinity: one use back in 2024, all in 2014")
	var barb24 := model("srd-5.2.1", [["barbarian", 3]], {}, {"state": {"resources_used": {"rage": 3}}})
	var barb14 := model("srd-5.1", [["barbarian", 3]], {}, {"state": {"resources_used": {"rage": 3}}})
	check_eq([RestRules.short_rest(barb24)["state"]["resources_used"]["rage"],
		RestRules.short_rest(barb14)["state"]["resources_used"]["rage"]], [2, 3], "Rage: one back in 2024, none in 2014")
	var bard4 := model("srd-5.1", [["bard", 4]], {"CHA": 14}, {"state": {"resources_used": {"bardic-inspiration": 2}}})
	var bard5 := model("srd-5.1", [["bard", 5]], {"CHA": 14}, {"state": {"resources_used": {"bardic-inspiration": 2}}})
	check_eq([RestRules.short_rest(bard4)["state"]["resources_used"]["bardic-inspiration"],
		RestRules.short_rest(bard5)["state"]["resources_used"]["bardic-inspiration"]], [2, 0], "Font of Inspiration from bard 5")
	var tired := model("srd-5.2.1", [["ranger", 10]], {}, {"state": {"exhaustion": 2}})
	check_eq(RestRules.short_rest(tired)["state"]["exhaustion"], 1, "Tireless: a Short Rest removes one Exhaustion level")
	check_eq(RestRules.short_rest(model("srd-5.2.1", [["ranger", 9]], {}, {"state": {"exhaustion": 2}}))["state"]["exhaustion"], 2,
		"only from ranger 10")
	check(not hurt.data["state"].has("pact_used") and hurt.data["state"]["hp"] == 5, "rests never change the input record")


func _test_long_rest() -> void:
	section("long rest")
	var state := {"hp": 3, "hp_temp": 5, "slots_used": [3, 2, 1, 0, 0, 0, 0, 0, 0], "pact_used": 1,
		"resources_used": {"rage": 2}, "hit_dice_used": {"d10": 8}, "exhaustion": 2, "death_saves": {"successes": 1, "failures": 2}}
	var f14 := model("srd-5.1", [["fighter", 8]], {"CON": 12}, {"state": state.duplicate(true)})
	var r := RestRules.long_rest(f14)
	var s: Dictionary = r["state"]
	check(r["ok"], "a Long Rest at 3 HP works")
	check_eq([s["hp"], s["hp_temp"], s["slots_used"], s["pact_used"], s["resources_used"], s["exhaustion"], s["death_saves"]],
		[f14.hp_max(), 0, [0, 0, 0, 0, 0, 0, 0, 0, 0], 0, {}, 1, {"successes": 0, "failures": 0}],
		"HP, temp HP, slots, features, Exhaustion -1, death saves")
	check_eq(s["hit_dice_used"], {"d10": 4}, "2014: half the Hit Point Dice back (4 of 8)")
	var f24 := model("srd-5.2.1", [["fighter", 8]], {"CON": 12}, {"state": state.duplicate(true)})
	check_eq(RestRules.long_rest(f24)["state"]["hit_dice_used"], {}, "2024: every Hit Point Die back")
	var one := model("srd-5.1", [["wizard", 1]], {}, {"state": {"hp": 2, "hit_dice_used": {"d6": 1}}})
	check_eq(RestRules.long_rest(one)["state"]["hit_dice_used"], {}, "2014: at least one die back")
	var mc := model("srd-5.1", [["fighter", 2], ["wizard", 2]], {}, {"state": {"hp": 5, "hit_dice_used": {"d10": 2, "d6": 2}}})
	check_eq(RestRules.long_rest(mc)["state"]["hit_dice_used"], {"d6": 2}, "2014: the largest dice come back first")
	var down := model("srd-5.2.1", [["fighter", 3]], {}, {"state": {"hp": 0}})
	check(not RestRules.long_rest(down)["ok"], "no Long Rest benefit at 0 HP")


func _test_slot_recovery() -> void:
	section("slot recovery")
	var wiz := model("srd-5.2.1", [["wizard", 5]], {}, {"state": {"slots_used": [2, 2, 1, 0, 0, 0, 0, 0, 0]}})
	var opts := RestRules.recovery_options(wiz)
	check_eq([opts.size(), opts[0]["id"], opts[0]["budget"]], [1, "arcane-recovery", 3], "Arcane Recovery: half the wizard level, rounded up")
	var ok := RestRules.recover_slots(wiz, "arcane-recovery", [1, 2])
	check_eq([ok["ok"], ok["state"]["slots_used"], ok["state"]["resources_used"]], [true, [1, 1, 1, 0, 0, 0, 0, 0, 0], {"arcane-recovery": 1}],
		"recovered a 1st and a 2nd")
	check(not RestRules.recover_slots(wiz, "arcane-recovery", [3, 1])["ok"], "over the budget")
	check(not RestRules.recover_slots(wiz, "arcane-recovery", [4])["ok"], "no spent slot of that level")
	var spent := model("srd-5.2.1", [["wizard", 5]], {}, {"state": {"resources_used": {"arcane-recovery": 1}}})
	check(RestRules.recovery_options(spent).is_empty(), "once per Long Rest")
	var land := model("srd-5.1", [["druid", 3, "circle-of-the-land"]], {}, {"state": {"slots_used": [1, 1, 0, 0, 0, 0, 0, 0, 0]}})
	check_eq(RestRules.recovery_options(land)[0]["budget"], 2, "Natural Recovery: half the druid level, rounded up")
	var lock := model("srd-5.2.1", [["warlock", 5]])
	check_eq(RestRules.recovery_options(lock)[0]["kind"], "pact", "Magical Cunning recovers pact slots")


func _test_custom_content() -> void:
	section("custom content")
	reset_sandbox()
	var dir := sandbox_abs("base/_rules_custom")
	DirAccess.make_dir_recursive_absolute(dir)
	write_text(dir.path_join("artificer.json"), JSON.stringify({
		"classes": [{"id": "artificer", "name": "Artificer (custom)", "hit_die": 8, "saves": ["CON", "INT"],
			"casting": {"ability": "INT", "progression": "half", "round": "up", "prepare": "long_rest_all"},
			"multiclass": {"min": {"INT": 13}}, "subclass_level": 3,
			"levels": [{"level": 1, "features": [], "cantrips": 2, "prepared": 2}]}],
		"subclasses": [{"id": "armorer", "name": "Armorer", "class": "artificer", "levels": [{"level": 3, "features": []}]}],
		"species": [{"id": "aasimar", "name": "Aasimar", "size": ["Medium"], "speed": 30, "darkvision": 60}],
		"spells": [{"id": "aura-of-vitality", "name": "Aura of Vitality", "level": 3, "classes": ["artificer", "paladin"]}],
	}))
	write_text(dir.path_join("knight.json"), JSON.stringify({"classes": [{"id": "spell-knight", "name": "Spell Knight",
		"hit_die": 10, "casting": {"ability": "INT", "progression": "third", "from_level": 3, "prepare": "known"}}]}))
	write_text(dir.path_join("old_rules.json"), JSON.stringify({"rulesets": ["srd-5.1"], "races": [{"id": "tabaxi", "name": "Tabaxi"}]}))
	write_text(dir.path_join("broken.json"), "{ not json")
	var db := RulesDB.load_ruleset("srd-5.2.1", dir)
	check(db.class_record("artificer")["custom"] == true and db.class_record("artificer")["source"] == "artificer.json",
		"custom class marked with its file")
	check_eq((db.class_record("artificer")["levels"] as Array).size(), 20, "custom class levels padded to 20")
	check(db.class_record("artificer")["subclasses"].has("armorer"), "custom subclass joins its class")
	check(not db.species_record("aasimar").is_empty() and db.species_record("tabaxi").is_empty(), "rulesets filter custom files")
	check(db.errors.size() == 1 and db.errors[0].contains("broken.json"), "a broken file is reported and skipped")
	check(db.spells_for_class("paladin", 3).any(func(s: Dictionary) -> bool: return s["id"] == "aura-of-vitality"),
		"custom spell on the paladin list")
	check(db.spell("fireball").has("rolls"), "SRD data still there")
	var art := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["artificer", 1]]), db)
	check_eq(Array(art.spell_slots()), [2, 0, 0, 0, 0, 0, 0, 0, 0], "custom half caster rounding up: slots at level 1")
	var art3 := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["artificer", 3], ["wizard", 1]]), db)
	check_eq(Array(art3.spell_slots()), [4, 2, 0, 0, 0, 0, 0, 0, 0], "artificer rounds up in a multiclass: 2 + 1")
	var knight := func(lv: int) -> Array:
		return Array(CharacterModel.new(Rules.char_rec("srd-5.2.1", [["spell-knight", lv]]), db).spell_slots())
	check_eq([knight.call(2), knight.call(3), knight.call(7)],
		[[0, 0, 0, 0, 0, 0, 0, 0, 0], [2, 0, 0, 0, 0, 0, 0, 0, 0], [4, 2, 0, 0, 0, 0, 0, 0, 0]],
		"a custom third caster without a table: slots from level 3, a third of the level rounded up")
	check_eq(Array(CharacterModel.new(Rules.char_rec("srd-5.2.1", [["spell-knight", 4], ["wizard", 2]]), db).spell_slots()),
		[4, 2, 0, 0, 0, 0, 0, 0, 0], "third caster in a multiclass: a third rounded down (1 + 2)")
	var db14c := RulesDB.load_ruleset("srd-5.1", dir)
	check(not db14c.species_record("tabaxi").is_empty(), "a 2014-only file loads for SRD 5.1")
	var art14 := CharacterModel.new(Rules.char_rec("srd-5.1", [["artificer", 3], ["wizard", 1]]), db14c)
	check_eq(Array(art14.spell_slots()), [4, 2, 0, 0, 0, 0, 0, 0, 0], "the class's own rounding wins over the edition's")
	write_text(dir.path_join("override.json"), JSON.stringify({"spells": [{"id": "fireball", "name": "Fireball", "level": 3,
		"classes": ["sorcerer", "wizard"], "text": "House rule."}]}))
	var db2 := RulesDB.load_ruleset("srd-5.2.1", dir)
	check(db2 != db and db2.spell("fireball")["text"] == "House rule." and db2.spell("fireball")["custom"], "a changed folder reloads; ids override")
	var saved := ConfigManager.base_dir_override
	ConfigManager.base_dir_override = sandbox_abs("base")
	check_eq(RulesDB.default_custom_dir(), sandbox_abs("base").path_join("_rules_custom"), "default folder is BASE/_rules_custom")
	check(not RulesDB.load_ruleset("srd-5.2.1").class_record("artificer").is_empty(), "the default load reads BASE/_rules_custom")
	ConfigManager.base_dir_override = saved
	RulesDB.clear_cache()
	reset_sandbox()
