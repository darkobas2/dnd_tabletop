extends "res://tests/lib/assertions.gd"

## Core rules and model tests; persistence and Session tests live in test_persistence.gd.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_dice_grammar()
	_test_dice_errors()
	_test_dice_semantics()
	_test_conditions()
	_test_hp_rules()
	_test_death_saves()
	_test_creature_serialization()
	_test_name_utils()
	_test_initiative()
	_test_pathfinder()
	_test_map_effect()
	_test_grid_geometry()
	_test_combat_log()
	_test_encounter_state()
	_test_merge_roster()
	_test_tokens_from_another_computer()
	finish()


func _rolls_in(expr: String, lo: int, hi: int, n: int, rng: RandomNumberGenerator) -> Dictionary:
	var mn := 1 << 40
	var mx := -(1 << 40)
	var sum := 0.0
	var ok := true
	for i in n:
		var r := DiceRoller.roll(expr, rng)
		if not r.ok():
			ok = false
			break
		mn = mini(mn, r.total)
		mx = maxi(mx, r.total)
		sum += r.total
	return {"ok": ok and mn >= lo and mx <= hi, "min": mn, "max": mx, "mean": sum / n}


func _test_dice_grammar() -> void:
	section("dice grammar")
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	var cases := {
		"2d6+1d4+3": [6, 19], "1d20+1d4": [2, 24], "2d20kl1": [1, 20], "1d20adv+5": [6, 25],
		"2d6+3+2": [7, 17], "5+1d20": [6, 25], "4d6dl1": [3, 18], "4d6kh3": [3, 18], "-1d4": [-4, -1],
		"-1d4+2": [-2, 1], "d%": [1, 100], "2d%": [2, 200], "1d8adv": [1, 8], "d20": [1, 20],
		"1d20+5adv": [6, 25], "1d20+1d4adv": [2, 24], "4d6kl2": [2, 12], "4d6dh1": [3, 18],
		"10d10-5": [5, 95], "1d1": [1, 1], "100d6": [100, 600], "1d1000": [1, 1000], "7": [7, 7],
		"1D20 + 5": [6, 25], " 2 d 6 ": [2, 12], "+3": [3, 3], "1d20dis-2": [-1, 18],
	}
	for expr: String in cases:
		var lim: Array = cases[expr]
		var r := _rolls_in(expr, lim[0], lim[1], 400, rng)
		check(r["ok"], "%s stays in %d..%d (saw %d..%d)" % [expr, lim[0], lim[1], r["min"], r["max"]])
		check_eq(DiceRoller.bounds(expr), Vector2i(lim[0], lim[1]), "bounds(%s)" % expr)
	# advantage / disadvantage statistics (V1: 2d20kl1 mean 7.17, 2d20kh1 mean 13.82)
	var dis := _rolls_in("2d20kl1", 1, 20, 3000, rng)
	check(float(dis["mean"]) > 6.5 and float(dis["mean"]) < 7.9, "2d20kl1 mean %.2f ~ 7.17" % dis["mean"])
	var adv := _rolls_in("1d20adv", 1, 20, 3000, rng)
	check(float(adv["mean"]) > 13.1 and float(adv["mean"]) < 14.5, "1d20adv mean %.2f ~ 13.82" % adv["mean"])
	var d8 := _rolls_in("1d8adv", 1, 8, 2000, rng)
	check(float(d8["mean"]) > 5.5, "1d8adv keeps the higher of 2d8 (mean %.2f ~ 5.81)" % d8["mean"])
	# canonical forms
	var canon := {
		"1d20adv": "2d20kh1", "1d20dis": "2d20kl1", "1d20adv+5": "2d20kh1+5", "1d20+5adv": "2d20kh1+5",
		"1d20+1d4adv": "1d20+2d4kh1", "1d8adv": "2d8kh1", "2d20adv": "2d20kh1", "d%": "1d100",
		"-1d4+2": "-1d4+2", "1D20 + 5": "1d20+5", "1d4adv+1d20": "2d4kh1+1d20",
		"1d20+1d20adv": "2d20kh1+2d20kh1", "4d6dl1": "4d6dl1",
		"1d20+1d8adv": "1d20+2d8kh1", "1d8adv+1d20": "2d8kh1+1d20", "1d4+1d20adv": "1d4+2d20kh1",
	}
	for expr: String in canon:
		var p := DiceRoller.parse(expr)
		check(p["ok"] and p["canonical"] == canon[expr], "canonical(%s) = %s (got %s)" % [expr, canon[expr], p["canonical"]])
	# a suffix glued to a dice term is always term-local (V1 parity, no position dependence)
	check(DiceRoller.parse("1d20+1d8adv")["canonical"].replace("+", " ") == "1d20 2d8kh1"
		and DiceRoller.parse("1d8adv+1d20")["canonical"].replace("+", " ") == "2d8kh1 1d20", "adv on a non-d20 term is term-local first or last")
	check_eq(DiceRoller.with_advantage("1d20+1d4", "adv"), "2d20kh1+1d4", "with_advantage doubles every plain 1d20 (HUD toggle)")
	check_eq(DiceRoller.with_advantage("1d20+5", "dis"), "2d20kl1+5", "with_advantage dis")
	check_eq(DiceRoller.with_advantage("2d6+3", "adv"), "2d6kh1+3", "with_advantage without a d20 doubles the last dice term")
	check_eq(DiceRoller.with_advantage("banana", "adv"), "banana", "with_advantage leaves invalid input alone")
	check_eq(DiceRoller.with_advantage("1d20", "nope"), "1d20", "with_advantage ignores unknown modes")
	check_eq(DiceRoller.parse("1D20 + 5")["expression"], "1d20+5", "normalized expression is lower-case without spaces")
	check_eq(DiceRoller.roll_d20(3).canonical, "1d20+3", "roll_d20(+3)")
	check_eq(DiceRoller.roll_d20(-2).canonical, "1d20-2", "roll_d20(-2)")
	check_eq(DiceRoller.roll_d20(0).canonical, "1d20", "roll_d20(0)")
	var twenty := PackedStringArray()
	for i in 20:
		twenty.append("1")
	check(DiceRoller.is_valid("+".join(twenty)), "20 terms allowed")


func _test_dice_errors() -> void:
	section("dice errors")
	var bad := ["hello", "", "   ", "1d0", "0d6", "101d6", "1d1001", "1d20+", "4d6dl4", "3d6kh0",
		"1d20kh1adv", "5adv", "2d6+3adv", "1d20++5", "d", "4d6kh", "1d20x5", "2d6*2", "(1d6)",
		"1d20adv5", "adv", "1d-6", "--5", "1.5d6", "9999999d6", "1d99999999", "1d20 + banana",
		"1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1", "12345678"]
	for expr: String in bad:
		var r := DiceRoller.roll(expr)
		check(not r.ok() and r.error != "" and r.total == 0 and r.rolls.is_empty(),
			"'%s' -> error, nothing rolled (%s)" % [expr, r.error])
	check(DiceRoller.roll("hello").error.contains("Unrecognised token 'hello'"), "V1-style unrecognised-token message")
	check(not DiceRoller.is_valid("1d20adv+1d4dis+2d6kh1adv"), "keep + adv on one term is rejected")


func _test_dice_semantics() -> void:
	section("dice semantics")
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	var r := DiceRoller.roll("2d6+1d4+3", rng)
	check(r.terms.size() == 3 and r.terms[0]["kind"] == "dice" and r.terms[2]["kind"] == "const", "terms breakdown")
	var sum := 3
	for v in r.kept:
		sum += v
	check_eq(r.total, sum, "total = kept dice + constants")
	var rx := RegEx.create_from_string("^\\[\\d, \\d\\] \\[\\d\\]$")
	check(rx.search(r.details) != null, "V1 details format '%s'" % r.details)
	check(r.individual_rolls.size() == 2 and (r.individual_rolls[0] as Array).size() == 2, "V1 individual_rolls per group")
	var ok_keep := true
	var ok_drop := true
	for i in 300:
		var k := DiceRoller.roll("4d6kh3", rng)
		var t: Dictionary = k.terms[0]
		var kept: Array = t["kept"]
		var dropped: Array = t["dropped"]
		if kept.size() != 3 or dropped.size() != 1 or int(dropped[0]) > int(kept.min()):
			ok_keep = false
		var dl := DiceRoller.roll("4d6kl2", rng)
		var t2: Dictionary = dl.terms[0]
		if (t2["kept"] as Array).size() != 2 or int((t2["kept"] as Array).max()) > int((t2["dropped"] as Array).min()):
			ok_drop = false
	check(ok_keep, "kh keeps the highest dice")
	check(ok_drop, "kl keeps the lowest dice")
	# crit / fumble on a single kept d20
	var crit_ok := true
	var saw_crit := false
	var saw_fumble := false
	for i in 1500:
		var a := DiceRoller.roll("1d20+5", rng)
		var die: int = a.kept[0]
		if a.is_crit != (die == 20) or a.is_fumble != (die == 1):
			crit_ok = false
		saw_crit = saw_crit or a.is_crit
		saw_fumble = saw_fumble or a.is_fumble
		var b := DiceRoller.roll("1d20adv", rng)
		if b.is_crit != (b.kept[0] == 20):
			crit_ok = false
		var c := DiceRoller.roll("1d20+1d20", rng)
		if c.is_crit or c.is_fumble:
			crit_ok = false
		var d := DiceRoller.roll("2d6", rng)
		if d.is_crit or d.is_fumble:
			crit_ok = false
	check(crit_ok and saw_crit and saw_fumble, "is_crit/is_fumble only for a single kept natural 20/1")
	var v1 := r.to_dict()
	check(v1.has("expression") and v1.has("individual_rolls") and v1.has("total") and v1.has("timestamp") and v1.has("roller"),
		"to_dict has the V1 DiceResult fields")
	var dropped_text := DiceRoller.roll("1d20adv", rng).breakdown
	check(dropped_text.begins_with("2d20kh1 [") and dropped_text.contains("(dropped "), "breakdown shows dropped die: " + dropped_text)


func _test_conditions() -> void:
	section("conditions")
	var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/data/v1_conditions.json"))
	var expected: Array = raw["conditions"]
	var all := ConditionCatalog.all()
	check_eq(all.size(), 18, "18 conditions")
	var names := ConditionCatalog.names()
	for i in expected.size():
		var e: Dictionary = expected[i]
		var n: String = e["name"]
		check_eq(names[i], n, "V1 order #%d %s" % [i, n])
		var glyph := ""
		for cp: Variant in e["codepoints"]:
			glyph += String.chr(int(cp))
		check(ConditionCatalog.color_hex_of(n) == e["color"] and ConditionCatalog.glyph_of(n) == glyph
			and ConditionCatalog.description_of(n) == e["description"], "%s: color %s, glyph U+%X, description" % [n, e["color"], glyph.unicode_at(0)])
		check(ConditionCatalog.color_of(n).is_equal_approx(Color.html(e["color"])), "%s Color value" % n)
		check_eq(all[i]["glyph"], glyph, "%s all() entry glyph" % n)
	var sorted := ConditionCatalog.sorted_names()
	check_eq(sorted[0], "Blinded", "sorted menu starts with Blinded")
	check_eq(sorted[3], "Dead", "sorted menu: Concentrating, Dead order (V1 menu)")
	var unknown := ConditionCatalog.info("Hexed")
	check(unknown["color_hex"] == "#aaaaaa" and unknown["glyph"] == "?" and unknown["description"] == "Unknown condition",
		"unknown condition uses V1 fallbacks")
	check(ConditionCatalog.is_known("Stable") and not ConditionCatalog.is_known("stable"), "is_known is exact")


func _pc(hp: int, hp_max: int) -> CreatureState:
	var c := CreatureState.create("PC", hp, hp_max)
	c.is_player = true
	return c


func _test_hp_rules() -> void:
	section("hp rules")
	var c := _pc(10, 10)
	c.hp_temp = 5
	var r := c.apply_damage(7)
	check(c.hp_temp == 0 and c.hp == 8 and r["absorbed"] == 5 and r["hp_damage"] == 2, "temp HP absorbs first (10+5 temp, -7 -> 8)")
	check(c.apply_damage(0).get("hp_damage") == 0 and c.hp == 8, "0 damage is a no-op")
	c = _pc(6, 6)
	r = c.apply_damage(12)
	check(r["massive"] and r["died"] and c.is_dead() and not c.has_condition("Unconscious"), "massive damage (6/6 takes 12) kills a PC")
	c = _pc(6, 6)
	r = c.apply_damage(11)
	check(not r["died"] and c.has_condition("Unconscious") and c.hp == 0 and r["dropped_to_zero"], "leftover 5 < 6: PC falls unconscious")
	r = c.apply_damage(3)
	check(int(c.death_saves["failures"]) == 1 and r["death_save_failures"] == 1 and not c.is_dead(), "damage at 0 HP = 1 death-save failure")
	r = c.apply_damage(2, true)
	check(c.is_dead() and int(c.death_saves["failures"]) == 3, "critical hit at 0 HP = 2 failures -> dead (3 total)")
	c = _pc(0, 20)
	c.add_condition("Unconscious")
	r = c.apply_damage(20)
	check(c.is_dead() and r["massive"], "damage >= hp_max at 0 HP kills")
	var npc := CreatureState.create("Goblin", 7, 7)
	npc.apply_damage(9)
	check(npc.is_dead() and npc.hp == 0 and not npc.has_condition("Unconscious"), "NPC at 0 HP dies")
	var summon := CreatureState.create("Owl", 1, 1)
	summon.summoned_by = "pc-1"
	summon.apply_damage(1)
	check(summon.is_dead(), "summon at 0 HP dies")
	c = _pc(0, 10)
	c.add_condition("Unconscious")
	check(c.stabilize() and c.has_condition("Stable") and c.has_condition("Unconscious"), "stabilize keeps Unconscious")
	c.apply_damage(1)
	check(not c.has_condition("Stable") and int(c.death_saves["failures"]) == 1, "damage removes Stable and adds a failure")
	# healing
	c = _pc(0, 10)
	c.add_condition("Unconscious")
	c.add_condition("Stable")
	c.death_saves = {"successes": 2, "failures": 1}
	r = c.apply_healing(4)
	check(c.hp == 4 and not c.has_condition("Unconscious") and not c.has_condition("Stable")
		and c.death_saves == {"successes": 0, "failures": 0} and r["revived"], "healing from 0 wakes, clears Stable, resets saves")
	c.apply_healing(100)
	check_eq(c.hp, 10, "healing caps at hp_max")
	var dead := _pc(0, 10)
	dead.add_condition("Dead")
	r = dead.apply_healing(5)
	check(dead.hp == 0 and r["blocked"] == "dead", "healing never revives the Dead")
	var over := _pc(10, 10)
	over.hp = 15
	over.apply_healing(3)
	check_eq(over.hp, 15, "healing never lowers HP above max (V1 editor allows hp > hp_max)")
	# set_hp
	c = _pc(5, 10)
	c.set_hp(99)
	check_eq(c.hp, 10, "set_hp clamps to hp_max")
	c.set_hp(-3)
	check(c.hp == 0 and c.has_condition("Unconscious"), "set_hp(<=0) on a PC -> Unconscious")
	c.set_hp(4)
	check(c.hp == 4 and not c.has_condition("Unconscious"), "set_hp above 0 wakes the PC")
	npc = CreatureState.create("Orc", 10, 10)
	npc.set_hp(0)
	check(npc.is_dead(), "set_hp(0) on an NPC -> Dead")
	check(c.set_temp_hp(7) and c.hp_temp == 7 and not c.set_temp_hp(7), "set_temp_hp")
	check(not c.gain_temp_hp(3) and c.hp_temp == 7 and c.gain_temp_hp(9) and c.hp_temp == 9, "gain_temp_hp keeps the higher value")
	# concentration
	c = _pc(40, 40)
	c.add_condition("Concentrating")
	check_eq(c.apply_damage(8)["concentration_dc"], 10, "concentration DC 10 for 8 damage")
	check_eq(c.apply_damage(30)["concentration_dc"], 15, "concentration DC = half of 30")
	c.apply_damage(50)
	check(not c.has_condition("Concentrating"), "dropping to 0 HP ends concentration")
	# queries + signals
	c = _pc(3, 10)
	var events: Array[StringName] = []
	c.changed.connect(func(what: StringName) -> void: events.append(what))
	c.apply_damage(5)
	check(events.has(&"hp") and events.has(&"conditions"), "apply_damage emits changed(&\"hp\") and changed(&\"conditions\")")
	check(c.is_down() and c.is_dying(), "is_down / is_dying at 0 HP")
	# footprints
	var fp := {"Tiny": [1.0, 1], "Small": [3.0, 1], "Medium": [1.0, 1], "Large": [1.0, 2], "Huge": [1.0, 3],
		"Gargantuan": [1.0, 4], "large": [1.0, 2]}
	for size: String in fp:
		var f := CreatureState.new()
		f.size_category = size
		f.token_scale = fp[size][0]
		check_eq(f.get_footprint(), fp[size][1], "footprint %s scale %s" % [size, str(fp[size][0])])
	var scaled := CreatureState.new()
	for pair in [[1.49, 1], [1.53, 1], [1.72, 1], [1.99, 1], [2.0, 2], [2.5, 3], [3.0, 3], [7.0, 4]]:
		scaled.token_scale = pair[0]
		check_eq(scaled.get_footprint(), pair[1], "Medium with token_scale %s -> footprint %d (party art at 150-199 %% stays 1x1)" % [str(pair[0]), pair[1]])
	var large_small_art := CreatureState.new()
	large_small_art.size_category = "Large"
	large_small_art.token_scale = 1.0
	check_eq(large_small_art.get_footprint(), 2, "an explicit Large wins over a 100 % token_scale")
	var big := CreatureState.new()
	big.size_category = "Large"
	big.position = Vector2i(3, 4)
	check_eq(big.footprint_cells(), [Vector2i(3, 4), Vector2i(4, 4), Vector2i(3, 5), Vector2i(4, 5)] as Array[Vector2i], "Large footprint cells")


func _test_death_saves() -> void:
	section("death saves")
	var c := _pc(0, 10)
	c.add_condition("Unconscious")
	check_eq(c.death_save_success(), "success", "1st success")
	check_eq(c.death_save_success(), "success", "2nd success")
	check_eq(c.death_save_success(), "stable", "3rd success -> stable")
	check(c.has_condition("Stable") and c.has_condition("Unconscious") and int(c.death_saves["successes"]) == 0,
		"stable: Unconscious kept, saves reset (5e)")
	check_eq(c.death_save_failure(), "invalid", "a stable creature makes no death saves")
	c = _pc(0, 10)
	c.add_condition("Unconscious")
	check_eq(c.death_save_failure(2), "failure", "natural 1 = 2 failures")
	check_eq(c.death_save_failure(), "dead", "3rd failure -> dead")
	check(c.is_dead() and not c.has_condition("Unconscious"), "dead removes Unconscious")
	var up := _pc(5, 10)
	check_eq(up.death_save_success(), "invalid", "no death saves above 0 HP")
	c = _pc(0, 10)
	c.add_condition("Unconscious")
	var r := c.roll_death_save(20)
	check(r["result"] == "revived" and c.hp == 1 and not c.has_condition("Unconscious"), "natural 20 -> 1 HP and conscious")
	c = _pc(0, 10)
	c.add_condition("Unconscious")
	check(c.roll_death_save(1)["result"] == "failure" and int(c.death_saves["failures"]) == 2, "natural 1 roll -> 2 failures")
	check(c.roll_death_save(10)["result"] == "success" and int(c.death_saves["successes"]) == 1, "10 is a success")


func _test_creature_serialization() -> void:
	section("creature serialization")
	var nulls := {"name": null, "hp": null, "hp_max": null, "hp_temp": null, "ac": null, "speed": null,
		"conditions": null, "initiative": null, "initiative_modifier": null, "is_visible": null, "is_player": null,
		"size_category": null, "position": null, "token_path": null, "token_scale": null, "notes": null,
		"summoned_by": null, "summon_color": null, "character_sheet": null, "death_saves": null}
	var c := CreatureState.from_dict(nulls)
	check(c != null and c.name == "Creature" and c.hp_max == 10 and not c.initiative_rolled and c.is_visible
		and c.position == Vector2i.ZERO and c.token_scale == 1.0 and c.death_saves == {"successes": 0, "failures": 0},
		"every null field falls back to V1 defaults (no crash)")
	var d := c.to_dict()
	check(d["initiative"] == null and d.has("summoned_by") and d.has("summon_color") and d.has("character_sheet"),
		"to_dict writes initiative null and the V1 summon/sheet keys")
	check_eq(Array(d.keys()), Array(CreatureState.V1_KEYS), "to_dict uses V1 key order")
	var v1 := {"id": "6f1c2d9e-aaaa-4bbb-8ccc-0123456789ab", "name": "Goblin 2", "hp": 4, "hp_max": 7, "hp_temp": 0,
		"ac": 15, "speed": 30, "conditions": ["Prone"], "initiative": null, "initiative_modifier": 2,
		"is_visible": true, "is_player": false, "size_category": "Medium", "position": [3, 4],
		"token_path": "/x/monster_tokens/Goblin.png", "token_scale": 1.0, "notes": "", "summoned_by": "",
		"summon_color": "", "character_sheet": null, "death_saves": {"successes": 0, "failures": 0}}
	check_eq(CreatureState.from_dict(v1).to_dict(), v1, "V1 creature round-trips exactly")
	var extra := v1.duplicate(true)
	extra["mood"] = "angry"
	extra["character_sheet"] = {"level": 5, "ability_scores": {"STR": 8, "DEX": 14}, "spell_slots_used": [2, 1, 0]}
	extra["initiative"] = 14.0
	var back := CreatureState.from_dict(extra).to_dict()
	check_eq(back, extra, "unknown keys, character_sheet and float initiative preserved")
	check_eq(back.keys()[-1], "mood", "unknown keys are re-emitted after the V1 keys")
	var odd := CreatureState.from_dict({"name": 12, "hp": "15", "hp_max": 0, "position": [2.0, 3.0], "initiative": 7,
		"is_player": 1, "conditions": ["Prone", null, 5]})
	check(odd.name == "12" and odd.hp == 15 and odd.hp_max == 1 and odd.position == Vector2i(2, 3)
		and odd.initiative_rolled and odd.initiative == 7.0 and odd.is_player and odd.conditions == (["Prone", "5"] as Array[String]),
		"lenient types: numeric strings, float cells, hp_max >= 1 guard")
	var no_id := CreatureState.from_dict({"name": "X", "hp": 1, "hp_max": 1})
	check(RegEx.create_from_string("^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$").search(no_id.id) != null,
		"missing id -> uuid4 " + no_id.id)
	var copy := CreatureState.from_dict(extra).clone_as_new()
	check(copy.id != extra["id"] and copy.name == "Goblin 2", "clone_as_new gets a fresh id")
	var ed := CreatureState.from_dict(v1)
	var keys := ed.apply_fields({"hp_max": 12, "ac": 16, "id": "hacked", "mood": "calm", "initiative": 11})
	check(ed.id == v1["id"] and ed.hp_max == 12 and ed.ac == 16 and ed.extra["mood"] == "calm" and ed.initiative == 11.0
		and keys.has("hp_max") and keys.has("ac") and keys.has("initiative") and not keys.has("id"), "apply_fields (editor) ignores id")


func _test_name_utils() -> void:
	section("name utils (V1 parity)")
	var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/data/v1_name_cases.json"))
	var cases: Array = raw["cases"]
	var bad := PackedStringArray()
	for pair: Array in cases:
		var got := NameUtils.extract_creature_name(pair[0])
		if got != pair[1]:
			bad.append("%s -> %s (V1: %s)" % [pair[0], got, pair[1]])
	check(bad.is_empty(), "%d/%d token filenames named exactly like V1 %s" % [cases.size() - bad.size(), cases.size(), str(bad.slice(0, 5))])
	check_eq(NameUtils.split_compound("RedDragonWyrmling"), "Red Dragon Wyrmling", "CamelCase branch (direct call)")
	check_eq(NameUtils.numbered("Goblin", 2, 3), "Goblin 3", "numbered i+1 when count > 1")
	check_eq(NameUtils.numbered("Goblin", 0, 1), "Goblin", "no number when count == 1")


func _mk(n: String, ini: Variant, mod: int = 0, pc: bool = false) -> CreatureState:
	var c := CreatureState.create(n, 10, 10)
	c.set_initiative(ini)
	c.initiative_modifier = mod
	c.is_player = pc
	return c


func _order(t: InitiativeTracker) -> PackedStringArray:
	var out := PackedStringArray()
	for c in t.combatants:
		out.append(c.name)
	return out


func _test_initiative() -> void:
	section("initiative")
	var t := InitiativeTracker.new()
	var a := _mk("A", 15, 2)
	var b := _mk("B", 15, 3)
	var pc := _mk("Pia", 12, 1, true)
	var npc := _mk("Nob", 12, 1)
	var g10 := _mk("Goblin 10", 5)
	var g2 := _mk("Goblin 2", 5)
	var un := _mk("Unrolled", null, 9)
	for c in [un, g10, npc, a, pc, g2, b]:
		t.add_combatant(c)
	check_eq(_order(t), PackedStringArray(["B", "A", "Pia", "Nob", "Goblin 2", "Goblin 10", "Unrolled"]),
		"sort: init desc -> modifier desc -> PCs first -> natural name; un-rolled last")
	check(t.get_active() == null and t.next_turn() == null and t.round_number == 0, "no turns outside combat")
	var starts: Array = []
	t.combat_state_changed.connect(func(on: bool) -> void: starts.append(on))
	var turns: Array = []
	t.turn_changed.connect(func(c: CreatureState, r: int) -> void: turns.append([c.name if c else "", r]))
	var pending := t.start_combat()
	check(un.initiative_rolled and pending.is_empty(), "start_combat auto-rolls NPCs without initiative")
	check(t.in_combat and t.round_number == 1 and t.get_active() == t.combatants[0] and starts == [true], "combat starts at round 1 with the top creature")
	t.set_initiative(g2, 30)
	check(t.combatants[0] == g2 and t.get_active() == g2 and turns[-1] == ["Goblin 2", 1],
		"before anyone acted, a roll entered after Start re-seats round 1 on the new top creature")
	check(t.next_turn() == t.combatants[1], "…and the turn order continues from there")
	var active_before := t.get_active()
	t.set_initiative(a, 40)
	check(t.combatants[0] == a and t.get_active() == active_before, "once a turn was taken, re-sorting never moves the turn")
	# the DM's default flow: Start (NPCs auto-rolled, PCs pending) -> the players' rolls come in higher
	var tf := InitiativeTracker.new()
	var gob := _mk("Goblin", null, 0)
	var wiz := _mk("Wizard", null, 2, true)
	var rog := _mk("Rogue", null, 4, true)
	for c in [gob, wiz, rog]:
		tf.add_combatant(c)
	check(tf.start_combat().size() == 2 and tf.get_active() == gob, "Start: the auto-rolled NPC is active while the PCs are pending")
	tf.set_initiative(wiz, 25)
	tf.set_initiative(rog, 24)
	check_eq(_order(tf), PackedStringArray(["Wizard", "Rogue", "Goblin"]), "the PCs' rolls sort them on top")
	check(tf.get_active() == wiz and tf.round_number == 1, "…and round 1 starts on the highest roll, not on the NPC")
	tf.next_turn()
	tf.set_initiative(gob, 40)
	check(tf.get_active() == rog and tf.combatants[0] == gob, "after the first turn the pointer stays put when the order changes")
	# next/prev with skip-dead and rounds
	var t2 := InitiativeTracker.new()
	var x := _mk("X", 20)
	var y := _mk("Y", 15)
	var z := _mk("Z", 10)
	for c in [x, y, z]:
		t2.add_combatant(c)
	t2.start_combat()
	y.add_condition("Dead")
	check(t2.next_turn() == z, "next_turn skips Dead")
	check(t2.next_turn() == x and t2.round_number == 2, "wrap -> round 2")
	check(t2.prev_turn() == z and t2.round_number == 1, "prev wraps back -> round 1")
	check(t2.prev_turn() == x and t2.round_number == 1, "prev skips Dead")
	check(t2.prev_turn() == z and t2.round_number == 1, "prev below round 1 stays at 1")
	y.remove_condition("Dead")
	var u := _mk("U", 18, 0, true)
	u.add_condition("Unconscious")
	t2.add_combatant(u)
	t2.next_turn() # z -> x
	check(t2.next_turn() == u, "Unconscious PCs keep their turn (death saves)")
	# removal (V1 semantics fixed)
	var t3 := InitiativeTracker.new()
	var ca := _mk("A", 20)
	var cb := _mk("B", 15)
	var cc := _mk("C", 10)
	var cd := _mk("D", 5)
	for c in [ca, cb, cc, cd]:
		t3.add_combatant(c)
	t3.start_combat()
	t3.next_turn() # B
	turns.clear()
	t3.turn_changed.connect(func(c: CreatureState, r: int) -> void: turns.append([c.name if c else "", r]))
	t3.remove_combatant(cb)
	check(t3.get_active() == cc and turns == [["C", 1]], "removing the active creature passes the turn to the NEXT one")
	t3.remove_combatant(ca)
	check(t3.get_active() == cc, "removing someone else never changes the turn")
	t3.next_turn() # D
	t3.remove_combatant(cd)
	check(t3.get_active() == cc and t3.round_number == 2, "removing the last active creature wraps to the top (+1 round)")
	var late := _mk("Late", 25)
	t3.add_combatant(late)
	check(t3.get_active() == cc and t3.combatants[0] == late, "adding mid-combat sorts in but keeps the turn")
	var saved := t3.to_dict()
	check(saved == {"in_combat": true, "round": 2, "active_id": cc.id}, "to_dict")
	var t4 := InitiativeTracker.new()
	t4.set_combatants(t3.combatants)
	t4.from_dict(saved)
	check(t4.in_combat and t4.round_number == 2 and t4.get_active() == cc, "from_dict restores combat, round and turn")
	t4.from_dict({"in_combat": true, "round": 0, "active_id": "missing"})
	check(t4.get_active() == t4.combatants[0] and t4.round_number == 1, "unknown active id -> first living creature, round >= 1")
	t3.remove_combatant(cc)
	t3.remove_combatant(late)
	check(not t3.in_combat and t3.get_active() == null, "combat ends when nobody is left")
	# the only living combatant is removed while the others are Dead: no turn lands on a corpse
	var t6 := InitiativeTracker.new()
	var hero := _mk("Hero", 15, 0, true)
	var corpse1 := _mk("Corpse1", 12)
	var corpse2 := _mk("Corpse2", 8)
	corpse1.add_condition("Dead")
	corpse2.add_condition("Dead")
	for c in [hero, corpse1, corpse2]:
		t6.add_combatant(c)
	t6.start_combat()
	var dead_turns: Array = []
	t6.turn_changed.connect(func(c: CreatureState, r: int) -> void: dead_turns.append([c, r]))
	t6.remove_combatant(hero)
	check(t6.in_combat and t6.get_active() == null and t6.active_id == "" and dead_turns == [[null, 1]],
		"removing the last living active: combat stays, no active creature, turn_changed(null, round)")
	check(t6.next_turn() == null, "next_turn with only Dead combatants stays without an active creature")
	corpse1.remove_condition("Dead")
	check(t6.next_turn() == corpse1, "a revived creature can take the turn again")
	var t7 := InitiativeTracker.new()
	var d1 := _mk("D1", 15)
	d1.add_condition("Dead")
	t7.add_combatant(d1)
	t7.start_combat()
	check(t7.in_combat and t7.get_active() == null, "start_combat with only Dead combatants: no active creature")
	t7.from_dict({"in_combat": true, "round": 2, "active_id": "ghost"})
	check(t7.in_combat and t7.active_id == "" and t7.round_number == 2, "from_dict never picks a Dead creature as active")
	# end combat
	turns.clear()
	t2.turn_changed.connect(func(c: CreatureState, r: int) -> void: turns.append([c, r]))
	t2.end_combat()
	check(not t2.in_combat and t2.round_number == 0 and t2.get_active() == null and turns == [[null, 0]], "end_combat resets round/turn and emits (null, 0)")
	check(x.initiative_rolled, "end_combat keeps initiative values (V1)")
	# PCs pending + roll_npcs
	var t5 := InitiativeTracker.new()
	var p1 := _mk("P1", null, 2, true)
	var n1 := _mk("N1", null, 1)
	t5.add_combatant(p1)
	t5.add_combatant(n1)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	t5.rng = rng
	var pend := t5.start_combat()
	check(pend.size() == 1 and pend[0] == p1 and not p1.initiative_rolled and n1.initiative_rolled, "PCs without initiative are pending, not auto-rolled")
	t5.set_initiative(p1, 17)
	check(t5.get_pending_players().is_empty() and p1.initiative == 17.0, "entering a PC roll clears pending")
	var before := p1.initiative
	t5.roll_npcs()
	check(p1.initiative == before, "roll_npcs never rolls PCs")
	var how: Array = []
	t5.initiative_changed.connect(func(c: CreatureState, h: StringName, _d: String) -> void: how.append([c.name, h]))
	var roll := t5.roll_for(n1)
	check(roll.ok() and n1.initiative == float(roll.total) and how == [["N1", &"roll"]], "roll_for = 1d20 + modifier")
	t5.clear_initiatives()
	check(not p1.initiative_rolled and not n1.initiative_rolled, "clear_initiatives")


func _test_pathfinder() -> void:
	section("pathfinder")
	var pf := TabletopPathfinder.new(20, 20, {})
	pf.compute(Vector2i(0, 0), 60)
	var expect_5105 := {Vector2i(1, 1): 5, Vector2i(2, 2): 15, Vector2i(3, 3): 20, Vector2i(4, 4): 30,
		Vector2i(1, 2): 10, Vector2i(1, 6): 30, Vector2i(3, 5): 30, Vector2i(6, 1): 30}
	for cell: Vector2i in expect_5105:
		check_eq(pf.cost_to(cell), expect_5105[cell], "5-10-5 cost to %s" % str(cell))
	pf.diagonal_rule = TabletopPathfinder.DiagonalRule.FIVE_FEET
	pf.compute(Vector2i(0, 0), 60)
	check_eq(pf.cost_to(Vector2i(3, 3)), 15, "PHB: 3 diagonals = 15 ft")
	check_eq(pf.cost_to(Vector2i(6, 6)), 30, "PHB: 6 diagonals = 30 ft")
	check_eq(TabletopPathfinder.distance_ft(Vector2i(0, 0), Vector2i(3, 3)), 20, "distance_ft 3 diagonals (5-10-5)")
	check_eq(TabletopPathfinder.distance_ft(Vector2i(0, 0), Vector2i(3, 3), TabletopPathfinder.DiagonalRule.FIVE_FEET), 15, "distance_ft PHB")
	# the open-grid Dijkstra equals the closed-form distance everywhere
	var mismatch := 0
	for rule in [TabletopPathfinder.DiagonalRule.FIVE_TEN_FIVE, TabletopPathfinder.DiagonalRule.FIVE_FEET]:
		var open := TabletopPathfinder.new(25, 25, {}, rule)
		open.compute(Vector2i(12, 12), 200)
		for yy in 25:
			for xx in 25:
				if open.cost_to(Vector2i(xx, yy)) != TabletopPathfinder.distance_ft(Vector2i(12, 12), Vector2i(xx, yy), rule):
					mismatch += 1
	check_eq(mismatch, 0, "Dijkstra == closed-form distance on an open grid (both rules)")
	var speed30 := TabletopPathfinder.new(20, 20, {})
	var reach := speed30.compute(Vector2i(10, 10), 30)
	check(reach.has(Vector2i(11, 16)) and reach.has(Vector2i(13, 15)) and reach.has(Vector2i(14, 14)) and not reach.has(Vector2i(15, 15)),
		"speed 30: (+1,+6), (+3,+5) and 4 diagonals (5+10+5+10) legal; 5 diagonals (35 ft) not")
	check(reach.has(Vector2i(10, 10)) and reach[Vector2i(10, 10)] == 0, "start cell is included with cost 0")
	# walls
	var walls := {}
	for yy in 20:
		if yy != 10:
			walls[Vector2i(10, yy)] = true
	var wpf := TabletopPathfinder.new(20, 20, walls)
	wpf.compute(Vector2i(8, 2), 200)
	check(wpf.cost_to(Vector2i(12, 2)) > TabletopPathfinder.distance_ft(Vector2i(8, 2), Vector2i(12, 2)), "walls force a detour through the gap")
	var path := wpf.path_to(Vector2i(12, 2))
	check(path.has(Vector2i(10, 10)) and path[0] == Vector2i(8, 2) and path[-1] == Vector2i(12, 2), "path goes through the gap")
	check_eq(TabletopPathfinder.path_length_ft(path), wpf.cost_to(Vector2i(12, 2)), "path length equals its cost")
	var contiguous := true
	for i in range(1, path.size()):
		var dstep := path[i] - path[i - 1]
		if absi(dstep.x) > 1 or absi(dstep.y) > 1 or dstep == Vector2i.ZERO or walls.has(path[i]):
			contiguous = false
	check(contiguous, "path steps are adjacent and wall-free")
	walls.erase(Vector2i(10, 10))
	walls[Vector2i(10, 10)] = true
	wpf.walls = walls
	wpf.compute(Vector2i(8, 2), 500)
	check(wpf.cost_to(Vector2i(12, 2)) == -1 and wpf.path_to(Vector2i(12, 2)).is_empty(), "sealed wall: unreachable")
	# corner cutting
	var diag := {}
	for i in 12:
		diag[Vector2i(i, i)] = true
	var cpf := TabletopPathfinder.new(12, 12, diag)
	cpf.compute(Vector2i(1, 0), 300)
	check(cpf.cost_to(Vector2i(0, 1)) == -1, "cannot squeeze between two diagonal walls (staircase)")
	var two := TabletopPathfinder.new(5, 5, {Vector2i(1, 0): true, Vector2i(0, 1): true})
	two.compute(Vector2i(0, 0), 100)
	check(two.cost_to(Vector2i(1, 1)) == -1 and two.get_reachable().size() == 1, "corner squeeze blocked (BLOCK_IF_BOTH)")
	var one := TabletopPathfinder.new(5, 5, {Vector2i(1, 0): true})
	one.compute(Vector2i(0, 0), 100)
	check_eq(one.cost_to(Vector2i(1, 1)), 5, "single wall corner may be passed diagonally (BLOCK_IF_BOTH)")
	one.corner_rule = TabletopPathfinder.CornerRule.BLOCK_IF_ANY
	one.compute(Vector2i(0, 0), 100)
	check_eq(one.cost_to(Vector2i(1, 1)), 10, "BLOCK_IF_ANY forbids touching a wall corner (10 ft around)")
	# footprints
	var gap := {}
	for yy in 12:
		if yy != 5:
			gap[Vector2i(6, yy)] = true
	var large := TabletopPathfinder.new(12, 12, gap)
	large.footprint = 2
	large.compute(Vector2i(2, 4), 300)
	check(large.cost_to(Vector2i(8, 4)) == -1, "a 2x2 creature cannot pass a 1-square gap")
	var medium := TabletopPathfinder.new(12, 12, gap)
	medium.compute(Vector2i(2, 4), 300)
	check(medium.cost_to(Vector2i(8, 4)) > 0, "a 1x1 creature can")
	gap.erase(Vector2i(6, 6))
	large.walls = gap
	large.compute(Vector2i(2, 4), 300)
	check(large.cost_to(Vector2i(8, 4)) > 0, "a 2x2 creature passes a 2-square gap")
	check(large.cost_to(Vector2i(11, 4)) == -1 and not large.can_end_at(Vector2i(11, 4)), "a 2x2 anchor in the last column is out of bounds")
	# no-stop cells
	var ns := TabletopPathfinder.new(10, 3, {})
	ns.no_stop = {Vector2i(2, 1): "goblin"}
	var r2 := ns.compute(Vector2i(0, 1), 30)
	check(not r2.has(Vector2i(2, 1)) and ns.cost_to(Vector2i(2, 1)) == 10 and r2.has(Vector2i(3, 1)), "occupied cells: passable, not a valid end")
	var big_ns := TabletopPathfinder.new(10, 10, {})
	big_ns.footprint = 2
	big_ns.no_stop = {Vector2i(5, 5): true}
	var r3 := big_ns.compute(Vector2i(0, 0), 100)
	check(not r3.has(Vector2i(4, 4)) and not r3.has(Vector2i(5, 4)) and r3.has(Vector2i(6, 6)), "2x2 footprint overlapping an occupied cell cannot end there")
	# off-grid start
	var off := TabletopPathfinder.new(10, 10, {})
	var r4 := off.compute(Vector2i(-1, 5), 30)
	check(r4.has(Vector2i(0, 5)) and off.path_to(Vector2i(2, 5))[0] == Vector2i(-1, 5), "a token outside the grid can walk back in")
	check_eq(off.nearest_reachable(Vector2i(50, 5)), Vector2i(5, 5), "nearest_reachable clamps a drop")
	var far_off := TabletopPathfinder.new(10, 10, {})
	var r5 := far_off.compute(Vector2i(-2, 5), 30)
	check(r5.size() > 1 and r5.has(Vector2i(0, 5)) and r5[Vector2i(0, 5)] == 10 and far_off.path_to(Vector2i(1, 5))[0] == Vector2i(-2, 5),
		"a token 2 cells outside walks back for the straight-line distance (%d cells)" % r5.size())
	var corner_off := TabletopPathfinder.new(10, 10, {})
	var r6 := corner_off.compute(Vector2i(-3, -3), 30)
	check(r6.has(Vector2i(0, 0)) and r6[Vector2i(0, 0)] == 20 and r6.has(Vector2i(1, 0)) and r6[Vector2i(1, 0)] == 25,
		"far off-grid start: nearest anchor costs 3 diagonals (20 ft), then 5 ft per step")
	var blocked_edge := TabletopPathfinder.new(10, 10, {Vector2i(0, 5): true, Vector2i(0, 4): true, Vector2i(0, 6): true})
	var r7 := blocked_edge.compute(Vector2i(-2, 5), 60)
	check(r7.size() > 1 and not r7.has(Vector2i(0, 5)), "the nearest FITTING anchor is used when the clamped cell is a wall")
	# performance: 61x36 grid, 120 ft
	var perf := TabletopPathfinder.new(61, 36, {})
	var times: Array[float] = []
	for i in 5:
		var t0 := Time.get_ticks_usec()
		perf.compute(Vector2i(30, 18), 120)
		times.append((Time.get_ticks_usec() - t0) / 1000.0)
	times.sort()
	check(times[2] < 30.0, "61x36 @ 120 ft median %.2f ms (< 30 ms; all %s)" % [times[2], str(times)])


func _test_map_effect() -> void:
	section("map effects")
	var v1 := {"id": "e1", "name": "Web", "shape": "cube", "position": [3, 4], "radius": 4, "color": "#f5f5f5",
		"opacity": 0.3, "animation": null, "rotation": 90.0, "visible": false}
	var e := MapEffect.from_dict(v1)
	check(e.animation == "" and e.rotation == 90.0 and not e.visible, "animation null is safe; rotation/visibility kept")
	check_eq(e.to_dict(), v1, "V1 effect round-trips exactly (animation null, int position)")
	var old := {"animation": "none", "color": "#ff4500", "id": "910177739", "name": "Fireball", "opacity": 0.38,
		"position": [2.99999976158142, 6.0], "radius": 4.0, "rotation": 0.0, "shape": "circle", "visible": true, "glow": 2}
	var od := MapEffect.from_dict(old).to_dict()
	check(od["animation"] == null and od["position"] == [3, 6] and typeof(od["radius"]) == TYPE_INT and od["glow"] == 2,
		"early V2 effect: 'none' -> null, float noise healed, radius int, unknown key kept")
	check_eq(Array(od.keys()).slice(0, 10), Array(MapEffect.V1_KEYS), "V1 key order")
	# containment (5e: square affected when its center is inside)
	var fireball := MapEffect.create("Fireball", "circle", Vector2(10, 10), 4)
	check_eq(fireball.affected_cells(40, 40).size(), 52, "20-ft sphere on an intersection covers 52 squares")
	check(fireball.contains_cell(Vector2i(9, 9)) and not fireball.contains_cell(Vector2i(13, 13)), "circle contains")
	var cube4 := MapEffect.create("Web", "cube", Vector2(10, 10), 4)
	check_eq(cube4.affected_cells(40, 40).size(), 16, "20-ft cube on an intersection = 4x4")
	var cube3 := MapEffect.create("Water", "cube", Vector2(10.5, 10.5), 3)
	check_eq(cube3.affected_cells(40, 40).size(), 9, "15-ft cube on a cell center = 3x3")
	var cube1 := MapEffect.create("Daggers", "cube", Vector2(4.5, 4.5), 1)
	check_eq(cube1.affected_cells(40, 40), [Vector2i(4, 4)] as Array[Vector2i], "5-ft cube = its cell")
	# a cube of side N always covers N x N cells, whatever its center parity (half-open rule)
	var parity_ok := true
	for side in range(1, 7):
		for center: Vector2 in [Vector2(20, 20), Vector2(20.5, 20.5)]:
			var cube := MapEffect.create("Cube", "cube", center, side)
			if cube.affected_cells(60, 60).size() != side * side:
				parity_ok = false
	check(parity_ok, "cubes of side 1-6 cover N x N cells on intersections AND cell centers")
	var v1_web := MapEffect.from_dict({"name": "Web", "shape": "cube", "position": [3, 4], "radius": 4})
	check_eq(v1_web.affected_cells(20, 20).size(), 16, "V1 legacy even cube at an integer position covers 16 cells (not 25)")
	var cube4_cells := MapEffect.create("Web", "cube", Vector2(10, 10), 4).affected_cells(40, 40)
	check(cube4_cells.has(Vector2i(8, 8)) and cube4_cells.has(Vector2i(11, 11)) and not cube4_cells.has(Vector2i(12, 12)) and not cube4_cells.has(Vector2i(7, 7)),
		"20-ft cube on (10,10) covers cells 8..11 on both axes")
	for r in [24, 30, 40]:
		var big := MapEffect.create("Big", "cone", Vector2(100, 100), r, "#fff", 0.3, "", rad_to_deg(atan(0.5)))
		var brute := 0
		for y in 200:
			for x in 200:
				if big.contains_cell(Vector2i(x, y)):
					brute += 1
		check_eq(big.affected_cells(200, 200).size(), brute, "cone r=%d: affected_cells == brute force over the grid (%d)" % [r, brute])
	var cone := MapEffect.create("Burning Hands", "cone", Vector2(10, 10), 3)
	check_eq(cone.affected_cells(40, 40), [Vector2i(11, 9), Vector2i(12, 9), Vector2i(11, 10), Vector2i(12, 10)] as Array[Vector2i],
		"15-ft cone east from an intersection (53 deg, origin excluded)")
	cone.rotation = 180.0
	check(cone.contains_cell(Vector2i(8, 9)) and not cone.contains_cell(Vector2i(11, 9)), "cone rotation (180 = west)")
	var line := MapEffect.create("Bolt", "line", Vector2(10, 10), 4)
	check_eq(line.affected_cells(40, 40), [Vector2i(10, 10), Vector2i(11, 10), Vector2i(12, 10), Vector2i(13, 10)] as Array[Vector2i],
		"line along a grid line covers exactly one row")
	var line2 := MapEffect.create("Bolt", "line", Vector2(10.5, 10.5), 4)
	line2.rotation = 90.0
	check_eq(line2.affected_cells(40, 40), [Vector2i(10, 11), Vector2i(10, 12), Vector2i(10, 13), Vector2i(10, 14)] as Array[Vector2i],
		"line south from a cell center excludes the origin cell")
	check_eq(MapEffect.create("F", "circle", Vector2(1, 1), 4).affected_cells(3, 3).size(), 9, "affected_cells clamps to the grid")
	check_eq(MapEffect.snapped_center("circle", 4, Vector2(3.3, 4.8)), Vector2(3, 5), "circles snap to intersections")
	check_eq(MapEffect.snapped_center("cube", 4, Vector2(3.3, 4.8)), Vector2(3, 5), "even cubes snap to intersections")
	check_eq(MapEffect.snapped_center("cube", 3, Vector2(3.3, 4.8)), Vector2(3.5, 4.5), "odd cubes snap to cell centers")
	var placed := MapEffect.create("F", "circle", Vector2(3, 5), 4)
	check(placed.position == Vector2(2.5, 4.5) and placed.to_dict()["position"] == [2.5, 4.5], "intersection center -> x.5 position")
	var changed := placed.apply_fields({"radius": 6, "visible": false, "id": "nope"})
	check(changed.has("radius") and changed.has("visible") and placed.radius == 6 and placed.id != "nope", "apply_fields")


func _test_grid_geometry() -> void:
	section("grid geometry")
	var g := GridGeometry.new(20, Vector2(795, 555))
	check(is_equal_approx(g.cell_px, 39.75) and g.rows == 14, "square cells: 795x555 / 20 cols -> 39.75 px, 14 rows")
	check_eq(g.cell_center(Vector2i(1, 2)), Vector2(1.5, 2.5) * 39.75, "cell_center")
	check_eq(g.cell_origin(Vector2i(1, 2)), Vector2(39.75, 79.5), "cell_origin")
	check_eq(g.footprint_center(Vector2i(1, 2), 2), Vector2(2, 3) * 39.75, "footprint_center 2x2")
	check_eq(g.world_to_cell(Vector2(-1, 40)), Vector2i(-1, 1), "world_to_cell floors, unclamped")
	check_eq(g.clamp_cell(Vector2i(25, -3), 2), Vector2i(18, 0), "clamp_cell with footprint")
	check(g.in_bounds(Vector2i(18, 12), 2) and not g.in_bounds(Vector2i(19, 12), 2) and not g.in_bounds(Vector2i(-1, 0)), "in_bounds")
	check(is_equal_approx(g.cells_to_px(2.0), 79.5) and is_equal_approx(g.feet_to_px(10.0), 79.5), "cells_to_px / feet_to_px")
	check_eq(GridGeometry.FEET_PER_CELL, 5, "5 ft per cell")
	var river := GridGeometry.new(44, Vector2(795, 555))
	check(river.rows == 31 and is_equal_approx(river.cell_px, 795.0 / 44.0), "Endless River - 44x16 on its 795x555 image: square cells, 31 visible rows (not 16)")
	var maps := {"Victorian Ballroom.jpg": {"w": 20, "h": 13, "scale": 1.0, "scan_data": {}},
		"Only W.jpg": {"w": 30}, "Empty.jpg": {}, "Bad - 22x16.jpg": {"w": "x"}}
	check_eq(GridGeometry.resolve_dims("Victorian Ballroom.jpg", maps, Vector2(795, 555)), Vector2i(20, 13), "adventure maps[] override first")
	check_eq(GridGeometry.resolve_dims("Only W.jpg", maps, Vector2(800, 400)), Vector2i(30, 15), "override w + rows from aspect")
	check_eq(GridGeometry.resolve_dims("Living Depths Pt.1 - 61x36.jpg", maps, Vector2(795, 555)), Vector2i(61, 36), "filename WxH")
	check_eq(GridGeometry.resolve_dims("Map 22 x 16.jpg", {}, Vector2.ZERO), Vector2i(22, 16), "filename W x H with spaces")
	check_eq(GridGeometry.resolve_dims("Empty.jpg", maps, Vector2(800, 600)), Vector2i(20, 15), "empty entry ignored (V1 'if cfg'): 20 cols, rows from aspect")
	check_eq(GridGeometry.resolve_dims("Bad - 22x16.jpg", maps, Vector2.ZERO), Vector2i(22, 16), "invalid override falls through to the filename")
	check_eq(GridGeometry.resolve_dims("Upper 61X36.jpg", {}, Vector2.ZERO), Vector2i(20, 20), "upper-case X is not a size (V1 regex)")
	var ph := GridGeometry.placeholder(Vector2i(22, 16))
	check(ph.cols == 22 and ph.rows == 16 and ph.cell_px == 64.0, "placeholder geometry (64 px cells)")
	# a calibrated grid: its own cell size and an origin (the pixel corner of cell (0,0))
	var cg := GridGeometry.calibrated(34.686, Vector2(15.1, 0.2), 22, 16, Vector2(795, 555))
	check(cg.is_calibrated() and not g.is_calibrated() and cg.cols == 22 and cg.rows == 16 and cg.map_px == Vector2(795, 555),
		"calibrated grid: cols/rows from the caller, is_calibrated only for it")
	check_eq(cg.cell_origin(Vector2i(0, 0)), Vector2(15.1, 0.2), "cell (0,0) starts at the origin")
	check(cg.cell_center(Vector2i(2, 1)).is_equal_approx(Vector2(15.1 + 2.5 * 34.686, 0.2 + 1.5 * 34.686)), "cell_center adds the origin")
	check(cg.footprint_center(Vector2i(2, 1), 2).is_equal_approx(Vector2(15.1 + 3.0 * 34.686, 0.2 + 2.0 * 34.686)), "footprint_center adds the origin")
	check(cg.cell_rect(Vector2i(3, 3), 2).is_equal_approx(Rect2(Vector2(15.1, 0.2) + Vector2(3, 3) * 34.686, Vector2(2, 2) * 34.686)), "cell_rect")
	check_eq(cg.world_to_cell(Vector2(15.1, 0.2)), Vector2i(0, 0), "world_to_cell(origin) is (0,0)")
	check_eq(cg.world_to_cell(Vector2(14.0, 100.0)), Vector2i(-1, 2), "a point left of the origin is column -1 (unclamped)")
	check_eq(cg.clamp_cell(cg.world_to_cell(Vector2(14.0, 100.0))), Vector2i(0, 2), "...clamp_cell brings it back")
	check(cg.world_to_cells(cg.cells_to_world(Vector2(3.5, 4.0))).is_equal_approx(Vector2(3.5, 4.0)), "world_to_cells / cells_to_world round-trip through the origin")
	check_eq(cg.world_to_anchor(cg.footprint_center(Vector2i(5, 6), 2) + Vector2(3, -3), 2), Vector2i(5, 6), "world_to_anchor with an origin (2x2 footprint, off-center point)")
	check(cg.grid_rect().is_equal_approx(Rect2(15.1, 0.2, 22 * 34.686, 16 * 34.686)) and cg.map_rect() == Rect2(0, 0, 795, 555), "grid_rect is the lattice, map_rect the image")
	var neg := GridGeometry.calibrated(40.0, Vector2(-12.0, -8.0), 20, 14, Vector2(795, 555))
	check_eq(neg.world_to_cell(Vector2(0.0, 0.0)), Vector2i(0, 0), "a negative origin: the image corner lies inside cell (0,0)")
	check_eq(neg.world_to_cell(Vector2(27.9, 31.9)), Vector2i(0, 0), "...up to origin + cell")
	check_eq(neg.world_to_cell(Vector2(28.1, 32.1)), Vector2i(1, 1), "...then cell (1,1)")
	check(neg.in_bounds(Vector2i(19, 13)) and not neg.in_bounds(Vector2i(20, 13)) and neg.in_bounds(Vector2i(18, 12), 2) and not neg.in_bounds(Vector2i(19, 12), 2),
		"in_bounds counts cells, not pixels")
	var dup := cg.duplicate_geometry()
	check(dup.equals(cg) and dup.origin == cg.origin and not dup.equals(g) and not cg.equals(neg), "duplicate_geometry keeps the origin; equals compares everything")
	check_eq(GridGeometry.filename_dims("Ant Colony - 16x22.jpg"), Vector2i(16, 22), "filename_dims")
	check_eq(GridGeometry.filename_dims("Mana Tree.jpg"), Vector2i.ZERO, "filename_dims without a size")


func _test_combat_log() -> void:
	section("combat log")
	var clog := CombatLog.new()
	var seen: Array = []
	clog.entry_added.connect(func(entry: Dictionary) -> void: seen.append(entry))
	var e := clog.add("damage", "Goblin takes 5 damage (2/7 HP)", {"cell": Vector2i(1, 2), "details": "[5]"})
	check(e["type"] == "damage" and typeof(e["t"]) == TYPE_FLOAT and seen.size() == 1, "add() emits entry_added")
	check_eq(e["data"]["cell"], [1, 2], "data is made JSON-safe")
	var line := CombatLog.format_entry(e)
	check(RegEx.create_from_string("^\\[\\d\\d:\\d\\d:\\d\\d\\] \\[DAMAGE\\] Goblin takes 5 damage \\(2/7 HP\\) \\(\\[5\\]\\)$").search(line) != null,
		"V1 line format: " + line)
	for i in 1005:
		clog.add("dice", "roll %d" % i)
	check(clog.size() == 1000 and clog.get_entries()[0]["text"] == "roll 5", "ring buffer keeps the last 1000")
	var arr := clog.to_array()
	check(arr.size() == 200 and arr[-1]["text"] == "roll 1004", "to_array() = last 200")
	var log2 := CombatLog.new()
	log2.from_array([{"t": 5.5, "type": "turn", "text": "A's turn (Round 1)", "data": {}}, "garbage", {"text": "no type"}])
	check(log2.size() == 2 and log2.get_entries()[1]["type"] == "info", "from_array skips junk and fills defaults")
	check_eq(clog.filter("dice", "roll 100").size(), 6, "filter by type + search (roll 100, 1000-1004)")
	var cleared := [false]
	clog.cleared.connect(func() -> void: cleared[0] = true)
	clog.clear()
	check(clog.size() == 0 and cleared[0], "clear()")
	check_eq(CombatLog.color_hex_of("damage"), "#e74c3c", "V1 type colors")
	check_eq(CombatLog.TYPES.size(), 19, "19 log types (V1's and V2's, spells last)")


func _enc_with(creatures: Array) -> EncounterState:
	var enc := EncounterState.new()
	var list := []
	for c: CreatureState in creatures:
		list.append(c.to_dict())
	enc.load_from_config({"creatures": list})
	enc.geometry = GridGeometry.new(20, Vector2(1000, 1000))
	return enc


func _texts(enc: EncounterState) -> PackedStringArray:
	var out := PackedStringArray()
	for e in enc.log.get_entries():
		out.append(e["text"])
	return out


func _test_encounter_state() -> void:
	section("encounter state")
	var gob := CreatureState.create("Goblin", 10, 10)
	var wiz := _pc(12, 30)
	wiz.name = "Wizard"
	var enc := _enc_with([gob, wiz])
	var n_changed := [0]
	enc.changed.connect(func() -> void: n_changed[0] += 1)
	var what: Array = []
	enc.creature_changed.connect(func(_c: CreatureState, w: StringName) -> void: what.append(w))
	var gid := enc.creatures[0].id
	var wid := enc.creatures[1].id
	enc.damage(gid, 7)
	check(_texts(enc)[-1] == "Goblin takes 7 damage (3/10 HP)" and n_changed[0] > 0 and what.has(&"hp"), "damage: V1 text + signals")
	enc.heal(gid, 5)
	check_eq(_texts(enc)[-1], "Goblin healed for 5 (8/10 HP)", "heal: V1 text")
	enc.set_condition(gid, "Prone", true)
	enc.set_condition(gid, "Prone", false)
	check(_texts(enc).slice(-2) == PackedStringArray(["Goblin gained Prone", "Goblin lost Prone"]), "conditions: V1 texts")
	enc.damage(gid, 30)
	check(_texts(enc)[-1] == "Goblin has died!" and enc.get_creature(gid).is_dead(), "NPC death is logged")
	enc.set_visible(wid, false)
	check(_texts(enc)[-1] == "Wizard hidden from players" and not enc.get_creature(wid).is_visible, "visibility")
	check(enc.move_creature(wid, Vector2i(5, 5)) and _texts(enc)[-1] == "Wizard moves to (5, 5)", "move + log")
	check(not enc.move_creature(wid, Vector2i(19, 25)), "moves off the grid are refused")
	enc.move_creature(wid, Vector2i(6, 5), &"player")
	check(_texts(enc)[-1].ends_with("(player view)"), "player moves are marked")
	enc.set_hp(wid, 40)
	check(_texts(enc)[-1] == "Wizard HP set to 30/30", "set_hp log")
	enc.set_temp_hp(wid, 4)
	check(_texts(enc)[-1] == "Wizard temp HP set to 4", "temp HP log")
	var keys := enc.update_creature(wid, {"ac": 15, "name": "Wiz"})
	check(keys.has("ac") and _texts(enc)[-1].begins_with("Wiz (was Wizard) edited:"), "editor log")
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var res := enc.roll_dice("2d6+3", "DM", rng)
	check(res.ok() and _texts(enc)[-1] == "DM: 2d6+3 = %d" % res.total and enc.log.get_entries()[-1]["data"]["details"] == res.details,
		"dice log: V1 '{roller}: {expr} = {total}' + details")
	var nlog := enc.log.size()
	check(not enc.roll_dice("banana").ok() and enc.log.size() == nlog, "invalid dice are not logged")
	# combat
	enc.initiative.rng = rng
	enc.set_initiative(wid, 12)
	enc.start_combat()
	var texts := _texts(enc)
	check(texts.has("Combat started!") and texts[-1] == "Wiz's turn (Round 1)", "combat start + first turn logged")
	enc.end_combat()
	check_eq(_texts(enc)[-1], "Combat ended.", "combat end logged")
	# summon + effects + walls
	var owl := CreatureState.create("Owl", 1, 1)
	owl.summoned_by = wid
	owl.position = Vector2i(8, 8)
	enc.add_creature(owl)
	check(_texts(enc)[-1] == "Wiz summoned Owl" and enc.is_in_initiative(owl.id), "summon log; joins initiative")
	var fb := MapEffect.create("Fireball", "circle", Vector2(10.5, 5.5), 4)
	enc.add_effect(fb)
	check_eq(_texts(enc)[-1], "Fireball (4 sq) placed at (10, 5)", "effect: V1 text")
	enc.update_effect(fb.id, {"radius": 5, "visible": false})
	check(_texts(enc)[-1] == "Fireball resized to 5 sq, hidden from players", "effect update log")
	check(enc.creatures_in_effect(fb.id).has(enc.get_creature(wid)), "creatures_in_effect")
	var n_before := enc.log.size()
	enc.set_wall(Vector2i(1, 1), true)
	check(enc.log.size() == n_before and enc.has_wall(Vector2i(1, 1)), "set_wall: no log entry")
	check_eq(enc.paint_walls([Vector2i(2, 2), Vector2i(3, 2), Vector2i(1, 1)], true), 2, "paint_walls counts changes")
	check_eq(_texts(enc)[-1], "Painted 2 wall cells", "one log entry per stroke")
	check_eq(enc.get_walls(), [Vector2i(1, 1), Vector2i(2, 2), Vector2i(3, 2)] as Array[Vector2i], "walls sorted like V1")
	var occ := enc.occupied_cells(wid)
	check(not occ.has(enc.get_creature(wid).position) and not occ.has(enc.get_creature(gid).position) and occ.has(owl.position),
		"occupied_cells excludes the mover and the dead")
	var pf := enc.make_pathfinder(wid)
	check(pf.cols == 20 and pf.no_stop.has(owl.position), "make_pathfinder configured from the encounter")
	# removal of the active creature passes the turn (order: Wiz 12, Owl 5; the Goblin is dead)
	enc.set_initiative(owl.id, 5)
	enc.start_combat()
	check(enc.initiative.get_active() == enc.get_creature(wid), "dead creatures never start combat as active")
	var active := enc.initiative.get_active()
	var order := enc.initiative.combatants.duplicate()
	var idx := order.find(active)
	var nxt: CreatureState = null
	for k in range(1, order.size()):
		var cand: CreatureState = order[(idx + k) % order.size()]
		if not cand.is_dead():
			nxt = cand
			break
	enc.remove_creature(active.id)
	check(enc.initiative.get_active() == nxt and _texts(enc)[-1] == "%s's turn (Round %d)" % [nxt.name, enc.initiative.round_number],
		"removing the active creature logs the next turn")
	check(enc.get_creature(active.id) == null and not enc.initiative.has_combatant(active), "removed everywhere")
	# initiative membership persists
	enc.set_in_initiative(owl.id, false)
	var cfg := enc.to_config({"maps": {"x.jpg": {"w": 1}}, "zzz": 1})
	check(cfg["combat"]["excluded_ids"] == [owl.id] and cfg.keys()[0] == "maps" and cfg["zzz"] == 1, "to_config: excluded ids, other keys kept in place")
	var enc2 := EncounterState.new()
	var loud := [0]
	enc2.changed.connect(func() -> void: loud[0] += 1)
	enc2.load_from_config(cfg)
	check(loud[0] == 0 and not enc2.is_in_initiative(owl.id) and enc2.initiative.in_combat, "load is silent; membership + combat restored")
	check_eq(enc2.log.size(), mini(enc.log.size(), 200), "combat log restored (last 200)")
	var bad := EncounterState.new()
	bad.load_from_config({"creatures": [{"name": "ok", "hp": 1, "hp_max": 1}, "junk", null], "effects": [42], "walls": [[1, 2], [1], "x", [3, 4, 5]]})
	var out := bad.to_config({})
	check(out["creatures"].size() == 3 and out["creatures"][1] == "junk" and out["effects"] == [42] and out["walls"] == [[1, 2]],
		"unparseable entries are kept verbatim; V1 wall rules")
	var dup := EncounterState.new()
	dup.load_from_config({"creatures": [{"id": "same", "name": "A", "hp": 1, "hp_max": 1}, {"id": "same", "name": "B", "hp": 1, "hp_max": 1}]})
	check(dup.creatures.size() == 2 and dup.creatures[0].id != dup.creatures[1].id, "duplicate ids are split (both kept)")
	var dj := dup.journal()
	check((dj["creatures"]["added"] as Array) == [dup.creatures[1].id] and dup.log.size() == 1 and str(dup.log.get_entries()[0]["text"]).contains("duplicate or missing creature id"),
		"the renamed duplicate is journaled as added (so it is written back) and noted in the log")
	check_eq(dup.merge_into_config({"creatures": [{"id": "same", "name": "A", "hp": 1, "hp_max": 1}, {"id": "same", "name": "B", "hp": 1, "hp_max": 1}]})["creatures"].size(), 2,
		"merging a file with duplicate ids writes both creatures once")
	# signals: exactly one changed (and at most one combat_changed) per mutation
	var sig := _enc_with([CreatureState.create("Gob", 10, 10), _pc(10, 10)])
	var counts := {"changed": 0, "combat": 0}
	sig.changed.connect(func() -> void: counts["changed"] += 1)
	sig.combat_changed.connect(func() -> void: counts["combat"] += 1)
	var sid := sig.creatures[0].id
	sig.damage(sid, 3)
	check(counts == {"changed": 1, "combat": 0}, "damage: changed x1, no combat_changed (%s)" % str(counts))
	counts["changed"] = 0
	counts["combat"] = 0
	sig.set_condition(sid, "Prone", true)
	check(counts == {"changed": 1, "combat": 0}, "condition: changed x1 (%s)" % str(counts))
	counts["changed"] = 0
	counts["combat"] = 0
	sig.damage(sig.creatures[1].id, 10) # PC drops to 0: hp + Unconscious + 2 log lines
	check(counts == {"changed": 1, "combat": 0}, "compound damage (hp + condition + logs): changed x1 (%s)" % str(counts))
	counts["changed"] = 0
	counts["combat"] = 0
	sig.start_combat()
	check(counts == {"changed": 1, "combat": 1}, "start_combat: changed x1, combat_changed x1 (%s)" % str(counts))
	counts["changed"] = 0
	counts["combat"] = 0
	sig.remove_creature(sid)
	check(counts == {"changed": 1, "combat": 1}, "remove_creature: changed x1, combat_changed x1 (%s)" % str(counts))
	# change journal
	var jn := _enc_with([CreatureState.create("A", 10, 10), CreatureState.create("B", 10, 10)])
	var ida := jn.creatures[0].id
	var idb := jn.creatures[1].id
	check(not jn.has_pending_changes(), "a freshly loaded encounter has an empty journal")
	jn.damage(ida, 1)
	var newc := CreatureState.create("C", 5, 5)
	jn.add_creature(newc)
	jn.remove_creature(idb)
	jn.set_wall(Vector2i(1, 1), true)
	var j := jn.journal()
	check(j["creatures"]["modified"] == [ida] and j["creatures"]["added"] == [newc.id] and j["creatures"]["removed"] == [idb]
		and j["walls"]["added"] == [Vector2i(1, 1)] and j["log"] == true and j["combat"] == true, "journal records modified/added/removed ids, walls, log and combat")
	jn.remove_creature(newc.id)
	check((jn.journal()["creatures"]["added"] as Array).is_empty() and not (jn.journal()["creatures"]["removed"] as Array).has(newc.id),
		"adding then removing a creature leaves no trace in the journal")
	jn.set_wall(Vector2i(1, 1), false)
	check((jn.journal()["walls"]["added"] as Array).is_empty() and (jn.journal()["walls"]["removed"] as Array).is_empty(), "a wall painted and erased again is not journaled")
	jn.clear_journal()
	check(not jn.has_pending_changes(), "clear_journal")
	var retype := EncounterState.new()
	var float_cfg := {"creatures": [], "effects": [{"id": "fx1", "name": "Spirit Guardians", "shape": "circle",
		"position": [4, 4], "radius": 3.0, "color": "#ffffff", "opacity": 0.3, "animation": null, "rotation": 0, "visible": true},
		{"id": "fx2", "name": "Web", "shape": "cube", "position": [8, 8], "radius": 4, "color": "#ffffff", "opacity": 0.3, "animation": null, "rotation": 0, "visible": true}]}
	retype.load_from_config(float_cfg)
	check(not retype.has_pending_changes() and retype.effects[0].radius == 3, "a float radius from an earlier V2 save loads as 3 without marking anything changed")
	var merged := retype.merge_into_config(float_cfg.duplicate(true))
	check(typeof(merged["effects"][0]["radius"]) == TYPE_INT and merged["effects"][0]["radius"] == 3
		and merged["effects"][0].keys() == float_cfg["effects"][0].keys() and merged["effects"][1]["radius"] == 4,
		"…the next save writes that radius as an int (V1's editor needs one) and changes nothing else about the entry")
	# cube resize keeps the snapping of its new parity
	var cube_enc := _enc_with([])
	var cube := MapEffect.create("Deep Water", "cube", Vector2(10.5, 10.5), 3)
	cube_enc.add_effect(cube)
	cube_enc.update_effect(cube.id, {"radius": 4})
	check(cube.get_center() == Vector2(11, 11) and cube.affected_cells(40, 40).size() == 16, "growing an odd cube to 4 re-snaps its center to an intersection (16 cells)")
	cube_enc.update_effect(cube.id, {"radius": 3})
	check(cube.get_center() == Vector2(11.5, 11.5) and cube.affected_cells(40, 40).size() == 9, "shrinking back to 3 re-snaps to a cell center (9 cells)")
	cube_enc.update_effect(cube.id, {"radius": 4, "position": [20, 20]})
	check(cube.position == Vector2(20, 20), "an explicit position is never re-snapped")
	# V1 wall rules: int() truncation, junk skipped
	var wl := EncounterState.new()
	wl.load_from_config({"walls": [[1.9, 2], [3, 4.7], ["5", "6"], [-1.5, 0], [1, 2, 3], "x", [7.5, 2]]})
	check_eq(wl.get_walls(), [Vector2i(-1, 0), Vector2i(1, 2), Vector2i(3, 4), Vector2i(5, 6), Vector2i(7, 2)] as Array[Vector2i],
		"wall coordinates are truncated like Python int() (1.9 -> 1, -1.5 -> -1), junk skipped")
	# wrong-shaped V1 keys open read-only instead of being normalized
	var wrong := EncounterState.new()
	wrong.load_from_config({"creatures": {"0": {"name": "x"}}, "effects": []})
	check(wrong.load_error != "" and not wrong.can_save() and wrong.creatures.is_empty(), "creatures as a dict -> load_error, read-only: " + wrong.load_error)
	check_eq(EncounterState.shape_error({"creatures": [], "walls": 5}), "\"walls\" is not a list in config.json", "shape_error names the key")
	check_eq(EncounterState.shape_error({"creatures": [], "combat": "x"}), "", "V2 keys of the wrong shape are tolerated")


func _test_merge_roster() -> void:
	section("roster merge")
	var g_path := "/abs/monster_tokens/Goblin_Warrior.png"
	var ga := CreatureState.from_dict({"id": "ga", "name": "Goblin 1", "hp": 3, "hp_max": 7, "conditions": ["Prone"],
		"initiative": 12.0, "position": [4, 4], "token_path": g_path, "token_scale": 1.0, "notes": "boss"})
	var gb := CreatureState.from_dict({"id": "gb", "name": "Goblin 2", "hp": 7, "hp_max": 7, "token_path": g_path})
	var gc := CreatureState.from_dict({"id": "gc", "name": "Goblin 3", "hp": 7, "hp_max": 7, "token_path": g_path})
	var wiz := CreatureState.from_dict({"id": "wiz", "name": "Wizard", "hp": 5, "hp_max": 30, "is_player": true,
		"token_path": "/abs/player_sprites/Wizard.png", "character_sheet": {"level": 5}, "position": [9, 9]})
	var owl := CreatureState.from_dict({"id": "owl", "name": "Owl", "hp": 1, "hp_max": 1, "summoned_by": "wiz",
		"token_path": "/abs/summon_tokens/Owl.png"})
	var extra := CreatureState.from_dict({"id": "add", "name": "Added at table", "hp": 9, "hp_max": 9, "token_path": ""})
	var saved: Array[CreatureState] = [owl, ga, gb, wiz, gc, extra]
	var rows: Array[Dictionary] = [
		{"token_path": g_path, "count": 2, "size": 150, "name": "Goblin", "hp": 7, "ac": 15, "is_player": false},
		{"token_path": "/abs/monster_tokens/Ogre.png", "count": 2, "size": 200, "name": "", "hp": 59, "ac": 11},
	]
	var party: Array[Dictionary] = [
		{"token_path": "/abs/player_sprites/Wizard.png", "enabled": true, "name": "Wizard", "hp": 30, "ac": 12, "size": 120, "familiar": ""},
		{"token_path": "/abs/player_sprites/Elf_Cleric.png", "enabled": true, "name": "Elf Cleric", "hp": 20, "ac": 16, "size": 100,
			"familiar": "/abs/summon_tokens/Raven_Familiar.png"},
		{"token_path": "/abs/player_sprites/Skipped.png", "enabled": false, "name": "Skip", "hp": 1},
	]
	var out := EncounterState.merge_roster(saved, rows, party)
	var names := PackedStringArray()
	for c in out:
		names.append(c.name)
	check_eq(names, PackedStringArray(["Owl", "Goblin 1", "Goblin 2", "Wizard", "Goblin 3", "Added at table",
		"Ogre 1", "Ogre 2", "Elf Cleric", "Raven Familiar (Elf Cleric)"]),
		"every saved creature kept in SAVED order, then the new ones (rows -> party -> familiars)")
	check(out[1] == ga and ga.hp == 3 and ga.hp_max == 7 and ga.conditions == (["Prone"] as Array[String]) and ga.initiative == 12.0
		and ga.position == Vector2i(4, 4) and ga.notes == "boss" and ga.token_scale == 1.5, "reused creature keeps its state; only token_scale from the row")
	check(out.has(gc) and gc.token_scale == 1.5, "a saved copy beyond the row's count is KEPT (rows never delete) and gets the row's size too")
	check(out.has(owl) and out.has(extra), "saved creatures without a row (summons, added at the table) are kept")
	var ogre1: CreatureState = out[6]
	check(ogre1.hp == 59 and ogre1.hp_max == 59 and ogre1.ac == 11 and ogre1.position == Vector2i(2, 0)
		and out[7].position == Vector2i(3, 0) and ogre1.token_scale == 2.0 and not ogre1.initiative_rolled,
		"new creatures: V1 defaults, position (col_offset + i, 0)")
	var w: CreatureState = out[3]
	check(w == wiz and w.character_sheet == {"level": 5} and w.hp == 5 and is_equal_approx(w.token_scale, 1.2), "PC reused with its sheet")
	var cleric: CreatureState = out[8]
	var fam: CreatureState = out[9]
	check(cleric.is_player and cleric.position == Vector2i(5, 0), "new PC from the party row")
	check(fam.summoned_by == cleric.id and fam.summon_color == "#d2b48c" and fam.hp == 1 and fam.ac == 11 and fam.token_scale == 0.5
		and not fam.is_player, "familiar linked to its owner (V1)")
	var none := EncounterState.merge_roster(saved, [] as Array[Dictionary], [] as Array[Dictionary])
	check_eq(none.size(), saved.size(), "no rows: every saved creature is kept")
	# An unchanged, interleaved roster keeps the saved order exactly (nothing to save).
	var g1 := CreatureState.from_dict({"id": "g1", "name": "Goblin 1", "token_path": "/t/goblin.png"})
	var wolf := CreatureState.from_dict({"id": "w1", "name": "Wolf", "token_path": "/t/wolf.png", "token_scale": 2.0})
	var g2 := CreatureState.from_dict({"id": "g2", "name": "Goblin 2", "token_path": "/t/goblin.png"})
	var inter: Array[CreatureState] = [g1, wolf, g2]
	var same := EncounterState.merge_roster(inter, [{"token_path": "/t/goblin.png", "count": 2}, {"token_path": "/t/wolf.png", "count": 1}] as Array[Dictionary], [] as Array[Dictionary])
	check(same.size() == 3 and same[0] == g1 and same[1] == wolf and same[2] == g2, "interleaved token paths: saved order preserved")
	var more := EncounterState.merge_roster(inter, [{"token_path": "/t/wolf.png", "count": 2}] as Array[Dictionary], [] as Array[Dictionary])
	check(more.size() == 4 and more[3].name == "Wolf 2" and more[3].token_scale == 2.0, "a new copy without a row size inherits the saved creatures' token_scale")
	var enc_order := EncounterState.new()
	enc_order.load_from_config({"creatures": [g1.to_dict(), wolf.to_dict(), g2.to_dict()]})
	var relaunch := EncounterState.merge_roster(enc_order.creatures, [{"token_path": "/t/goblin.png", "count": 2}, {"token_path": "/t/wolf.png", "count": 1}] as Array[Dictionary], [] as Array[Dictionary])
	check(not enc_order.replace_creatures(relaunch) and not enc_order.has_pending_changes(), "replace_creatures with an unchanged roster reports nothing to save")
	# Complete roster (keep_unlisted = false): the launcher listed every saved creature.
	var only := EncounterState.merge_roster(saved, rows, party, false)
	check(not only.has(owl) and not only.has(extra) and not only.has(gc) and only.has(ga) and only.has(wiz),
		"complete roster: saved creatures without a row (and surplus copies) are dropped, listed ones reused")
	check_eq(only.size(), out.size() - 3, "complete roster: everything else as the default merge")
	var empty := EncounterState.merge_roster(saved, [] as Array[Dictionary], [] as Array[Dictionary], false)
	check(empty.is_empty(), "complete roster with no rows (Clear Roster) = no creatures")
	var one_row: Array[Dictionary] = [{"token_path": g_path, "count": 3}]
	var goblins := EncounterState.merge_roster(saved, one_row, [] as Array[Dictionary], false)
	check(goblins.size() == 3 and goblins[0] == ga and goblins[1] == gb and goblins[2] == gc and ga.token_scale == 1.5,
		"complete roster keeps the saved token_scale when the row has no size")


func _test_tokens_from_another_computer() -> void:
	section("tokens saved on another computer")
	reset_sandbox()
	var base := sandbox_abs("base")
	ConfigManager.base_dir_override = base
	DirAccess.make_dir_recursive_absolute(base.path_join("player_sprites"))
	write_text(base.path_join("player_sprites/Gnome_Bard.png"), "png")
	var here := base.path_join("player_sprites/Gnome_Bard.png")
	var enc := EncounterState.new()
	enc.load_from_config({"creatures": [
		{"id": "a", "name": "Rue", "token_path": "/elsewhere/Pictures/DND/player_sprites/Gnome_Bard.png"},
		{"id": "b", "name": "Nobody", "token_path": "/elsewhere/Pictures/DND/player_sprites/Missing.png"},
		{"id": "c", "name": "Here", "token_path": here}]})
	check_eq(enc.get_creature("a").token_path, here, "a missing path finds the file of that name in player_sprites")
	check_eq(enc.get_creature("b").token_path, "/elsewhere/Pictures/DND/player_sprites/Missing.png", "no such file anywhere: unchanged")
	check_eq(enc.get_creature("c").token_path, here, "a path that exists stays")
	ConfigManager.base_dir_override = ""
