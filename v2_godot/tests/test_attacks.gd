extends "res://tests/lib/assertions.gd"

## Attacks (AttackMath): stat block attacks and Multiattack, a character's weapons, unarmed strike and cantrips (both
## editions), reach and range, Advantage and Disadvantage, the d20 against AC, critical dice and damage defenses.

const Rules := preload("res://tests/test_rules.gd")

var db24: RulesDB
var db14: RulesDB


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	db24 = RulesDB.load_ruleset("srd-5.2.1", "-")
	db14 = RulesDB.load_ruleset("srd-5.1", "-")
	_test_weapons_data()
	_test_monster_attacks()
	_test_character_weapons()
	_test_wielding()
	_test_cantrips()
	_test_distance_and_range()
	_test_situation()
	_test_areas_and_cover()
	_test_rolls()
	_test_defenses()
	_test_saves()
	_test_traits()
	finish()


func _creature(nm: String, cell: Vector2i, player: bool = false, size: String = "Medium") -> CreatureState:
	var c := CreatureState.new()
	c.id = nm.to_lower().replace(" ", "_")
	c.name = nm
	c.position = cell
	c.is_player = player
	c.size_category = size
	c.ac = 15
	return c


func _monster(nm: String, cell: Vector2i, db: RulesDB = null) -> CreatureState:
	var d := db if db != null else db24
	var m := d.monster(nm)
	var c := _creature(nm, cell)
	c.apply_fields(MonsterFields.creature_fields(m, d.id))
	c.position = cell
	return c


func _test_weapons_data() -> void:
	section("SRD weapons")
	check_eq([db24.weapon_ids().size(), db14.weapon_ids().size()], [38, 36], "38 weapons (2024), 36 (2014: no firearms)")
	check_eq([db24.weapon("longsword")["damage"], db24.weapon("longsword")["versatile"], db24.weapon("longsword")["mastery"]],
		["1d8", "1d10", "Sap"], "Longsword: 1d8, versatile 1d10, Sap")
	check_eq([db14.weapon("trident")["damage"], db14.weapon("lance")["damage"], db14.weapon("war-pick").has("versatile")],
		["1d6", "1d12", false], "2014 differences: Trident 1d6, Lance 1d12, War Pick not versatile")
	check(not db14.weapon("dagger").has("mastery"), "2014 weapons have no mastery")


func _test_monster_attacks() -> void:
	section("stat block attacks")
	var gob := db24.monster("goblin-warrior") if not db24.monster("goblin-warrior").is_empty() else db24.monster("Goblin Warrior")
	var list := AttackMath.monster_attacks(gob)
	var names := list.map(func(o: Dictionary) -> String: return o["name"])
	check("Scimitar" in names and "Shortbow" in names, "Goblin Warrior: Scimitar and Shortbow (%s)" % ", ".join(names))
	var sc: Dictionary = list[names.find("Scimitar")]
	check_eq([sc["kind"], sc["bonus"], sc["reach"], sc["damage"][0]["dice"], sc["damage"][0]["type"]],
		["melee", 4, 5, "1d6+2", "slashing"], "Scimitar: melee +4, reach 5 ft, 1d6+2 slashing")
	var bow: Dictionary = list[names.find("Shortbow")]
	check_eq([bow["kind"], bow["range"]], ["ranged", [80, 320]], "Shortbow: ranged 80/320 ft")
	var dragon := db24.monster("Young Red Dragon")
	var dl := AttackMath.monster_attacks(dragon)
	var rend: Dictionary = dl.filter(func(o: Dictionary) -> bool: return o["name"] == "Rend")[0]
	check_eq([rend["count"], rend["reach"], rend["damage"].size()], [3, 10, 2], "Rend: three per Multiattack, reach 10 ft, slashing + fire")
	var breath: Array = dl.filter(func(o: Dictionary) -> bool: return str(o["name"]).begins_with("Fire Breath"))
	check(breath.size() == 1 and breath[0]["kind"] == "save" and breath[0]["save"]["dc"] == 17 and breath[0]["save"]["half"]
		and breath[0]["recharge"] == 5 and breath[0]["area"]["shape"] == "cone", "Fire Breath: DC 17 DEX save, half, recharge 5–6, cone")
	var multi := AttackMath.multiattack(db24.monster("Goblin Boss"))
	check(multi["text"] != "", "Goblin Boss has a Multiattack (%s)" % multi["text"])
	check_eq(AttackMath.base_name("Goblin 3"), "Goblin", "numbered names find their stat block")
	var g := _creature("Goblin 2", Vector2i.ZERO)
	check_eq(str(AttackMath.monster_of(g).get("name", "")), "Goblin Warrior", "an unlinked Goblin: the 2024 Goblin Warrior")
	check_eq(str(AttackMath.monster_of(g, "srd-5.1").get("name", "")), "Goblin", "...the 2014 Goblin")
	var ogre := _creature("Ogre 1", Vector2i.ZERO)
	check_eq(str(AttackMath.monster_of(ogre).get("name", "")), "Ogre", "Ogre 1: Ogre")
	g.is_player = true
	check(AttackMath.monster_of(g).is_empty(), "never for a player character")


func _test_character_weapons() -> void:
	section("character weapons")
	var fighter := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["fighter", 5]], {"STR": 16, "DEX": 14},
		{"equipment": "Chain mail, a +1 longsword, 2 handaxes, light crossbow and 20 bolts"}), db24)
	var w := AttackMath.weapons_of(fighter)
	check_eq(w.map(func(x: Dictionary) -> String: return x["id"]), ["light-crossbow", "longsword", "handaxe"],
		"weapons read from the equipment text (no handaxe from 'light crossbow')")
	check_eq(w[1]["bonus"], 1, "a +1 before the name is the magic bonus")
	var opts := AttackMath.character_attacks(fighter)
	var by := {}
	for o in opts:
		by[o["name"]] = o
	check_eq([by["+1 Longsword"]["bonus"], by["+1 Longsword"]["damage"][0]["dice"]], [7, "1d8+4"],
		"+1 Longsword: STR 3 + PB 3 + 1 to hit, 1d8+4")
	check_eq(by["+1 Longsword (two-handed)"]["damage"][0]["dice"], "1d10+4", "versatile two-handed")
	check_eq([by["Handaxe (thrown)"]["kind"], by["Handaxe (thrown)"]["range"]], ["ranged", [20, 60]], "thrown handaxe 20/60")
	check_eq([by["Light Crossbow"]["bonus"], by["Light Crossbow"]["damage"][0]["dice"]], [5, "1d8+2"], "crossbow uses DEX")
	check_eq([by["Unarmed Strike"]["bonus"], by["Unarmed Strike"]["damage"][0]["dice"]], [6, "4"], "unarmed strike 1 + STR")
	var listed := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["fighter", 1]], {"DEX": 16},
		{"weapons": [{"id": "rapier", "bonus": 0}, {"id": "nope"}], "equipment": "longsword"}), db24)
	check_eq(AttackMath.weapons_of(listed).map(func(x: Dictionary) -> String: return x["id"]), ["rapier"],
		"the record's weapons list wins over the text; unknown ids are skipped")
	var wiz24 := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["wizard", 1]], {"STR": 10}), db24)
	check(not AttackMath.is_proficient(wiz24, db24.weapon("longsword")) and AttackMath.is_proficient(wiz24, db24.weapon("dagger")),
		"a wizard: simple weapons, not martial")
	var rogue24 := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["rogue", 1]]), db24)
	check(AttackMath.is_proficient(rogue24, db24.weapon("rapier")) and not AttackMath.is_proficient(rogue24, db24.weapon("longsword")),
		"2024 rogue: martial weapons with Finesse or Light only")
	var bard14 := CharacterModel.new(Rules.char_rec("srd-5.1", [["bard", 1]]), db14)
	check(AttackMath.is_proficient(bard14, db14.weapon("longsword")) and not AttackMath.is_proficient(bard14, db14.weapon("greataxe")),
		"2014 bard: longswords yes, greataxes no")
	var monk := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["monk", 5]], {"STR": 10, "DEX": 16}), db24)
	var u := AttackMath.unarmed(monk)
	check_eq([u["bonus"], u["damage"][0]["dice"]], [6, "1d8+3"], "monk 5: DEX, martial arts die 1d8")
	var not_prof := AttackMath.weapon_options(wiz24, {"id": "greatsword"})[0]
	check_eq([not_prof["bonus"], not_prof["note"]], [0, "not proficient"], "no proficiency bonus without proficiency")


func _test_wielding() -> void:
	section("weapons in hand")
	var fighter := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["fighter", 5]], {"STR": 16, "DEX": 14},
		{"equipment": "Chain mail, a +1 longsword, 2 handaxes, light crossbow and 20 bolts"}), db24)
	check_eq(AttackMath.wielding(fighter), {"main": "w:longsword:1", "off": ""}, "by default the first melee weapon is in hand")
	var opts := AttackMath.character_attacks(fighter)
	check_eq([opts[0]["name"], opts[0]["hand"]], ["+1 Longsword", "main"], "...and its attacks come first")
	var bow: Dictionary = opts.filter(func(o: Dictionary) -> bool: return o["name"] == "Light Crossbow")[0]
	check(str(bow["note"]).begins_with("not in hand: drawn with the attack"), "2024: another weapon is drawn as part of the attack")
	var r14 := Rules.char_rec("srd-5.1", [["fighter", 1]], {"STR": 16}, {"equipment": "longsword, shield, javelin",
		"overrides": {"ac": 18}})
	var shielded := CharacterModel.new(r14, db14)
	check_eq(AttackMath.wielding(shielded)["off"], "shield", "a listed shield is held")
	check_eq([shielded.armor_class(), shielded.effective_ac()], [18, 18], "an entered AC already counts the listed shield")
	var two: Dictionary = AttackMath.character_attacks(shielded).filter(func(o: Dictionary) -> bool:
		return o["name"] == "Longsword (two-handed)")[0]
	check(str(two["note"]).contains("stow the shield"), "a two-handed grip needs the shield put away")
	var jav: Dictionary = AttackMath.character_attacks(shielded).filter(func(o: Dictionary) -> bool: return o["name"] == "Javelin")[0]
	check(str(jav["note"]).contains("free interaction"), "2014: drawing another weapon takes the free object interaction")
	r14["wielding"] = {"main": "w:longsword:0", "off": ""}
	var stowed := CharacterModel.new(r14, db14)
	check_eq(stowed.effective_ac(), 16, "the shield put away: -2")
	check_eq(stowed.without_exhaustion("ac", 16), 18, "the table's AC goes back to the record as the AC with the shield")
	var bare := CharacterModel.new(Rules.char_rec("srd-5.1", [["fighter", 1]], {"DEX": 14},
		{"equipment": "mace", "wielding": {"main": "w:mace:0", "off": "shield"}}), db14)
	check_eq(bare.effective_ac(), bare.armor_class() + 2, "a shield picked up adds 2 to the rules AC")
	r14["wielding"] = {"main": "w:greatsword:0", "off": "shield"}
	r14["weapons"] = [{"id": "greatsword"}]
	check_eq(AttackMath.wielding(CharacterModel.new(r14, db14))["off"], "", "a two-handed weapon leaves no hand for the shield")
	var rogue := Rules.char_rec("srd-5.1", [["rogue", 3]], {"DEX": 16},
		{"weapons": [{"id": "shortsword"}, {"id": "dagger"}, {"id": "shortbow"}]})
	var rm := CharacterModel.new(rogue, db14)
	check_eq(AttackMath.wielding(rm), {"main": "w:shortsword:0", "off": "w:dagger:0"}, "a second light weapon goes in the off hand")
	var ro := AttackMath.character_attacks(rm)
	var off: Dictionary = ro.filter(func(o: Dictionary) -> bool: return str(o["key"]).ends_with(":offhand"))[0]
	check_eq([off["name"], off["damage"][0]["dice"], off["note"], off["bonus"]], ["Dagger (off hand)", "1d4", "bonus action", 5],
		"two light weapons: the off-hand attack, no DEX to damage")
	check_eq(ro.map(func(o: Dictionary) -> String: return o["hand"]).slice(0, 4), ["main", "off", "off", "off"],
		"main hand, off hand, then the off-hand attack")
	rogue["level_log"][0]["choices"] = {"fighting_style": "two-weapon-fighting"}
	rogue["classes"] = [{"id": "fighter", "subclass": ""}]
	rogue["level_log"][0]["class"] = "fighter"
	var styled := CharacterModel.new(rogue, db14)
	var off2: Dictionary = AttackMath.character_attacks(styled).filter(func(o: Dictionary) -> bool:
		return str(o["key"]).ends_with(":offhand"))[0]
	check_eq(off2["damage"][0]["dice"], "1d4+3", "Two-Weapon Fighting adds the modifier")
	var r24 := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["rogue", 1]], {"DEX": 16},
		{"weapons": [{"id": "shortsword"}, {"id": "dagger"}]}), db24)
	var nick: Dictionary = AttackMath.character_attacks(r24).filter(func(o: Dictionary) -> bool:
		return str(o["key"]).ends_with(":offhand"))[0]
	check_eq(nick["note"], "Nick: part of the Attack action", "2024 dagger: Nick")
	check_eq(AttackMath.drawn_for(fighter, bow), {"main": "w:light-crossbow:0", "off": ""}, "the crossbow is drawn into the hands")
	check(AttackMath.drawn_for(fighter, opts[0]).is_empty(), "a weapon in hand stays")
	var fresh := CharacterModel.new(Rules.char_rec("srd-5.1", [["fighter", 1]], {"STR": 16}, {"equipment": "longsword, shield, javelin"}), db14)
	check_eq(AttackMath.drawn_for(fresh, jav), {"main": "w:javelin:0", "off": "shield"}, "a javelin drawn keeps the shield")
	check_eq(AttackMath.wield(rm, AttackMath.wielding(rm), "main", "w:shortbow:0"), {"main": "w:shortbow:0", "off": ""},
		"a two-handed bow in the main hand empties the off hand")


func _test_cantrips() -> void:
	section("cantrips")
	var wiz := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["wizard", 5]], {"INT": 16},
		{"spells": {"wizard": {"cantrips": ["fire-bolt", "shocking-grasp", "mage-hand"]}}}), db24)
	var c := AttackMath.cantrip_options(wiz)
	var by := {}
	for o in c:
		by[o["name"]] = o
	check(by.has("Fire Bolt") and by.has("Shocking Grasp") and not by.has("Mage Hand"), "attack cantrips only (%s)" % ", ".join(by.keys()))
	check_eq([by["Fire Bolt"]["kind"], by["Fire Bolt"]["bonus"], by["Fire Bolt"]["range"], by["Fire Bolt"]["damage"][0]["dice"]],
		["ranged", 6, [120, 120], "2d10"], "Fire Bolt at level 5: +6, 120 ft, 2d10")
	check_eq([by["Shocking Grasp"]["kind"], by["Shocking Grasp"]["reach"]], ["melee", 5], "Shocking Grasp: touch")
	var cleric := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["cleric", 1]], {"WIS": 16},
		{"spells": {"cleric": {"cantrips": ["sacred-flame"]}}}), db24)
	var sf := AttackMath.cantrip_options(cleric)
	check(sf.size() == 1 and sf[0]["kind"] == "save" and sf[0]["save"]["ability"] == "DEX" and sf[0]["save"]["dc"] == 13
		and not sf[0]["save"]["half"], "Sacred Flame: DEX save DC 13, nothing on a success")
	check_eq([AttackMath.range_feet("120 feet"), AttackMath.range_feet("Touch"), AttackMath.range_feet("Self")], [120, 5, 0], "ranges")


func _test_distance_and_range() -> void:
	section("distance, reach and range")
	var a := _creature("A", Vector2i(0, 0))
	var b := _creature("B", Vector2i(1, 1))
	var ogre := _creature("Ogre", Vector2i(3, 0), false, "Large")
	check_eq([AttackMath.distance_ft(a, b), AttackMath.distance_ft(a, ogre), AttackMath.distance_ft(b, ogre)], [5, 15, 10],
		"diagonal neighbours 5 ft; a Large creature is measured from its nearest square")
	check_eq(AttackMath.distance_ft(a, ogre, Vector2i(2, 0)), 5, "from another square")
	var sword := {"kind": "melee", "reach": 5, "range": []}
	check(AttackMath.in_range(sword, 5)["ok"] and not AttackMath.in_range(sword, 10)["ok"], "reach 5 ft")
	var bow := {"kind": "ranged", "range": [80, 320]}
	check(AttackMath.in_range(bow, 80)["ok"] and not AttackMath.in_range(bow, 80)["long"], "normal range")
	check(AttackMath.in_range(bow, 100)["long"] and not AttackMath.in_range(bow, 325)["ok"], "long range, then out of range")


func _test_situation() -> void:
	section("Advantage and Disadvantage")
	var a := _creature("Thorin", Vector2i(0, 0), true)
	var g := _creature("Goblin", Vector2i(1, 0))
	var sword := {"kind": "melee", "reach": 5, "range": []}
	check_eq(AttackMath.situation(a, g, sword)["mode"], "", "nothing special")
	g.add_condition("Prone")
	check_eq(AttackMath.situation(a, g, sword)["mode"], "adv", "a Prone target within 5 ft: Advantage")
	var bow := {"kind": "ranged", "range": [80, 320]}
	var far := _creature("Archer", Vector2i(5, 0), true)
	check_eq(AttackMath.situation(far, g, bow)["mode"], "dis", "a Prone target farther away: Disadvantage")
	g.remove_condition("Prone")
	a.add_condition("Poisoned")
	check_eq(AttackMath.situation(a, g, sword)["mode"], "dis", "a Poisoned attacker: Disadvantage")
	g.add_condition("Restrained")
	check_eq(AttackMath.situation(a, g, sword)["mode"], "", "Advantage and Disadvantage cancel")
	a.remove_condition("Poisoned")
	g.remove_condition("Restrained")
	var near := AttackMath.situation(a, g, bow, [g])
	check(near["mode"] == "dis" and str(near["dis"][0]).contains("within 5 ft"), "a ranged attack with a foe next to you")
	g.add_condition("Unconscious")
	var s := AttackMath.situation(a, g, sword)
	check(s["mode"] == "adv" and s["auto_crit"], "an Unconscious target within 5 ft: Advantage, hits are critical")
	check(not AttackMath.situation(far, g, bow)["auto_crit"], "not from farther away")
	a.add_condition("Stunned")
	check(AttackMath.situation(a, g, sword)["blocked"] != "", "a Stunned attacker cannot attack")
	check(AttackMath.same_side(a, far) and not AttackMath.same_side(a, g), "sides: the party against the rest")


func _test_areas_and_cover() -> void:
	section("spell areas and cover")
	var a := _creature("Thorin", Vector2i(0, 0), true)
	var g := _creature("Goblin", Vector2i(6, 0))
	var bow := {"kind": "ranged", "range": [80, 320]}
	var ff := MapEffect.create("Faerie Fire", "cube", Vector2(6.5, 0.5), 2)
	var s := AttackMath.situation(a, g, bow, [], {}, [ff])
	check(s["mode"] == "adv" and str(s["adv"][0]).contains("Faerie Fire"), "a target in Faerie Fire: Advantage")
	var dark := MapEffect.create("Darkness", "circle", Vector2(6.5, 0.5), 2)
	s = AttackMath.situation(a, g, bow, [], {}, [dark])
	check(s["mode"] == "" and s["adv"].size() == 1 and s["dis"].size() == 1, "a target in Darkness: unseen both ways, they cancel")
	s = AttackMath.situation(a, g, bow, [], {}, [dark, ff])
	check(s["mode"] == "", "...Faerie Fire on top still cancels (Advantage does not stack)")
	var named := MapEffect.create("Gloom", "circle", Vector2(6.5, 0.5), 2)
	named.extra[MapEffect.SPELL_KEY] = {"name": "Fog Cloud"}
	check(AttackMath.effect_kind(named) == "fog cloud", "an area's spell name counts")
	var hidden := MapEffect.create("Darkness", "circle", Vector2(6.5, 0.5), 2)
	hidden.visible = false
	check(AttackMath.situation(a, g, bow, [], {}, [hidden])["mode"] == "", "a hidden area does nothing")
	check(AttackMath.cover_between(a, g, {}, []) == "", "open ground: no cover")
	check(AttackMath.cover_between(a, g, {Vector2i(3, 0): true}, []) == "half", "a wall square in the way: half cover")
	var wall := {}
	for y in range(-2, 3):
		wall[Vector2i(3, y)] = true
	check(AttackMath.cover_between(a, g, wall, []) == "total", "a whole wall: total cover")
	var ogre := _creature("Ogre", Vector2i(3, 0))
	check(AttackMath.cover_between(a, g, {}, [ogre]) == "half", "a creature in the way: half cover")


func _test_rolls() -> void:
	section("attack and damage rolls")
	var o := {"name": "Scimitar", "kind": "melee", "bonus": 4, "damage": [{"dice": "1d6+2", "type": "slashing", "cond": ""},
		{"dice": "1d4", "type": "slashing", "cond": "if the attack roll had Advantage"}]}
	var r := AttackMath.roll_attack(o, 15, "", null, 0, 0, 11)
	check_eq([r["total"], r["hit"], r["crit"]], [15, true, false], "a real d20 of 11 +4 = 15 hits AC 15")
	check(not AttackMath.roll_attack(o, 15, "", null, 2, 0, 11)["hit"], "half cover: +2 AC")
	check(AttackMath.roll_attack(o, 30, "", null, 0, 0, 20)["crit"], "a natural 20 always hits, critically")
	check(not AttackMath.roll_attack(o, 2, "", null, 0, 0, 1)["hit"], "a natural 1 always misses")
	check(AttackMath.roll_attack(o, 15, "", null, 0, 0, 12, true)["crit"], "auto-crit on a hit")
	check(AttackMath.roll_attack(o, 15, "", null, 0, 0, 19, false, 19)["crit"], "Improved Critical: 19 or 20")
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var adv := AttackMath.roll_attack(o, 15, "adv", rng)
	check(adv["dice"].size() == 2 and adv["d20"] == adv["dice"].max() and adv["expr"] == "2d20kh1+4", "Advantage keeps the higher d20")
	check_eq([AttackMath.crit_dice("2d6+3"), AttackMath.crit_dice("1d8+1d6-1"), AttackMath.crit_dice("4")], ["4d6+3", "2d8+2d6-1", "4"],
		"critical hits double the dice, not the modifier")
	var plain := AttackMath.roll_damage(o, false, rng)
	check(plain["parts"].size() == 1 and plain["total"] >= 3 and plain["total"] <= 8, "the Advantage bonus is left out by default")
	var with_adv := AttackMath.roll_damage(o, false, rng, "advantage")
	check(with_adv["parts"].size() == 2, "...and counted with Advantage")
	var crit := AttackMath.roll_damage(o, true, rng)
	check(crit["parts"][0]["dice"] == "2d6+2" and crit["total"] >= 4, "a critical hit rolls 2d6+2")
	check(AttackMath.result_text(o, "Thorin", r, plain).begins_with("Scimitar hits Thorin (15 vs AC 15) for"), "result text")


func _test_defenses() -> void:
	section("resistances, immunities, vulnerabilities")
	var sk := _monster("Skeleton", Vector2i.ZERO)
	var d := AttackMath.after_defenses(sk, [{"type": "bludgeoning", "total": 7}, {"type": "poison", "total": 5}])
	check_eq([d["total"], d["notes"].size()], [14, 2], "Skeleton: bludgeoning doubled, poison stopped")
	var fe := _monster("Fire Elemental", Vector2i.ZERO)
	check_eq(AttackMath.after_defenses(fe, [{"type": "slashing", "total": 9}])["total"], 4, "resisted damage rounds down")
	var pc := _creature("Thorin", Vector2i.ZERO, true)
	check_eq(AttackMath.after_defenses(pc, [{"type": "fire", "total": 9}])["total"], 9, "a character: as rolled")
	pc.add_condition("Petrified")
	check_eq(AttackMath.after_defenses(pc, [{"type": "fire", "total": 9}])["total"], 4, "Petrified: resistance to all damage")


func _test_saves() -> void:
	section("saving throws against an action")
	var g := _monster("Goblin", Vector2i.ZERO)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var s := AttackMath.roll_save(g, "DEX", 12, {}, rng)
	check(s["bonus"] != null and s["total"] == s["d20"] + int(s["bonus"]) and s["saved"] == (s["total"] >= 12),
		"the stat block's DEX save (%s)" % str(s))
	g.add_condition("Paralyzed")
	check(AttackMath.roll_save(g, "DEX", 12, {}, rng)["auto_fail"], "Paralyzed: DEX saves fail")
	var summary := AttackMath.summary(AttackMath.monster_attacks(db24.monster("Young Red Dragon"))[0])
	check(summary.contains("+10") and summary.contains("reach 10 ft") and summary.contains("×3"), "summary: %s" % summary)


## Traits that change the outcome: Undead Fortitude (not against Radiant or a critical hit), Magic Resistance.
func _test_traits() -> void:
	section("traits: Undead Fortitude, Magic Resistance")
	var z := _monster("zombie", Vector2i.ZERO)
	check("Undead Fortitude" in AttackMath.trait_names(z, "srd-5.2.1") and AttackMath.has_trait(z, "Undead", "srd-5.2.1"), "the zombie's trait")
	z.hp = 6
	var rng := RandomNumberGenerator.new()
	var saves := 0
	var falls := 0
	var ok := true
	for i in 200:
		rng.seed = i
		var f := AttackMath.fortitude(z, 8, ["bludgeoning"], false, "srd-5.2.1", rng)
		ok = ok and bool(f["applies"]) and int(f["dc"]) == 13
		if f["saved"]:
			saves += 1
			ok = ok and int(f["amount"]) == 5 and str(f["text"]).contains("stays at 1 HP")
		else:
			falls += 1
			ok = ok and int(f["amount"]) == 8
	check(ok and saves > 0 and falls > 0, "8 bludgeoning on 6 HP: CON save vs DC 13; saved = left at 1 HP (%d saved, %d fell)" % [saves, falls])
	var rad := AttackMath.fortitude(z, 8, ["radiant"], false, "srd-5.2.1", rng)
	check(not rad["applies"] and int(rad["amount"]) == 8 and str(rad["text"]).contains("Radiant"), "Sacred Flame's Radiant damage: no save, it falls")
	var crit := AttackMath.fortitude(z, 8, ["slashing"], true, "srd-5.2.1", rng)
	check(not crit["applies"] and str(crit["text"]).contains("critical"), "a critical hit: no save")
	check(not AttackMath.fortitude(z, 3, ["slashing"], false, "srd-5.2.1", rng)["applies"], "not when it stays above 0 HP")
	var gob := _monster("goblin-warrior", Vector2i.ZERO)
	check(not AttackMath.fortitude(gob, 50, ["slashing"], false, "srd-5.2.1", rng)["applies"], "a goblin has no Undead Fortitude")
	var mage := _monster("archmage", Vector2i.ZERO)
	check(AttackMath.has_trait(mage, "Magic Resistance", "srd-5.2.1"), "the archmage has Magic Resistance")
	var hi := 0
	for i in 100:
		rng.seed = i
		var a := AttackMath.roll_save(mage, "DEX", 15, {}, rng, true)
		rng.seed = i
		var n := AttackMath.roll_save(mage, "DEX", 15, {}, rng, false)
		if int(a["total"]) > int(n["total"]):
			hi += 1
	check(hi > 20, "a save with Advantage rolls higher often (%d of 100)" % hi)
