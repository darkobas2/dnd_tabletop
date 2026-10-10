extends "res://tests/lib/assertions.gd"

## Spells in both editions: areas built from the spell data (spheres, cylinders, cubes, squares, cones, lines with their
## width, walls, emanations around the caster), upcast and cantrip dice, the ways to cast (slots, pact, Mystic Arcanum,
## rituals), ready spells, and at a sandbox table: casting (slots spent in the file and the V1 mirror), resolving an area,
## Concentration (the save after damage, its DC per edition, a new spell ending the old, 0 HP, incapacitating
## conditions), durations by round (also across fights), emanations following their creature, and V1's loader and viewer
## save on the effects V2 wrote.

const Rules := preload("res://tests/test_rules.gd")
const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const PROBE := "res://tests/io/v1_config_probe.py"
const FOREST_MAP := "Forest/Witchs Herbgarden - 32x22.jpg"

var db24: RulesDB
var db14: RulesDB
var S: Node
var base := ""
var lib := ""
## "mira" (2024 wizard 5), "bram" (2014 fighter 3), "vex" (2024 warlock 5) -> character id
var ids := {}
var checks: Array[Dictionary] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	db24 = RulesDB.load_ruleset("srd-5.2.1", "-")
	db14 = RulesDB.load_ruleset("srd-5.1", "-")
	_test_areas_from_data()
	_test_shapes()
	_test_drawing()
	_test_dice()
	_test_cast_options()
	_test_ready_spells()
	S = root.get_node("Session")
	reset_sandbox()
	_setup()
	_test_cast_at_table()
	_test_resolve()
	_test_concentration()
	_test_npc_and_emanation()
	_test_durations()
	_test_stationary_and_time()
	_test_turn_limits()
	_test_v1_files()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _test_areas_from_data() -> void:
	section("spell areas from the data")
	for db: RulesDB in [db14, db24]:
		var shapes := {}
		var placeable := 0
		for sid in db.spell_ids():
			var a := SpellMath.area_of(db.spell(sid))
			if a.is_empty():
				continue
			placeable += 1
			shapes[a["shape"]] = int(shapes.get(a["shape"], 0)) + 1
		check(placeable >= 80 and placeable <= 100, "%s: %d SRD spells can be placed as areas" % [db.edition, placeable])
		check(shapes.has("circle") and shapes.has("cube") and shapes.has("cone") and shapes.has("line")
			and shapes.has(MapEffect.EMANATION), "%s: circles, cubes, cones, lines and emanations %s" % [db.edition, shapes])
	var fb := SpellMath.area_of(db24.spell("fireball"))
	check_eq([fb["shape"], fb["radius"], fb["self"], fb["anchored"]], ["circle", 4, false, false], "Fireball: a 20-ft sphere is a 4-square circle")
	check_eq([SpellMath.area_of(db14.spell("moonbeam"))["shape"], SpellMath.area_of(db14.spell("moonbeam"))["radius"]],
		["circle", 1], "Moonbeam: a 5-ft cylinder is a 1-square circle")
	check_eq([SpellMath.area_of(db24.spell("thunderwave"))["shape"], SpellMath.area_of(db24.spell("thunderwave"))["radius"]],
		["cube", 3], "Thunderwave: a 15-ft cube")
	check_eq([SpellMath.area_of(db24.spell("entangle"))["shape"], SpellMath.area_of(db24.spell("entangle"))["radius"]],
		["cube", 4], "Entangle: a 20-ft square is a 4-square cube")
	var bh := SpellMath.area_of(db14.spell("burning-hands"))
	check_eq([bh["shape"], bh["radius"], bh["self"]], ["cone", 3, true], "Burning Hands: a 15-ft cone from the caster")
	var lb := SpellMath.area_of(db24.spell("lightning-bolt"))
	check_eq([lb["shape"], lb["radius"], lb["width"], lb["self"]], ["line", 20, 1, true], "Lightning Bolt: 100 ft x 5 ft from the caster")
	check_eq(SpellMath.area_of(db24.spell("gust-of-wind"))["width"], 2, "2024 Gust of Wind: a line 10 ft wide")
	var wall := SpellMath.area_of(db14.spell("wall-of-fire"))
	check_eq([wall["shape"], wall["radius"], wall["width"]], ["line", 12, 1], "2014 Wall of Fire: a 60-ft wall is a line")
	var sg := SpellMath.area_of(db24.spell("spirit-guardians"))
	check_eq([sg["shape"], sg["radius"], sg["anchored"]], [MapEffect.EMANATION, 3, true], "Spirit Guardians: a 15-ft emanation")
	check(SpellMath.area_of(db24.spell("magic-missile")).is_empty(), "Magic Missile has no area")
	var e := SpellMath.make_effect(db24.spell("fireball"), {"id": "fireball", "level": 4}, Vector2(10, 10))
	check(e != null and e.shape == "circle" and e.radius == 4 and e.color == SpellMath.DAMAGE_COLORS["fire"]
		and e.spell()["level"] == 4 and e.animation == "flicker", "make_effect: shape, size, fire color, the spell details")
	check_eq([SpellMath.duration_rounds(db24.spell("bless")), SpellMath.duration_rounds(db24.spell("fireball")),
		SpellMath.duration_rounds(db24.spell("fog-cloud"))], [10, 0, 600], "durations: 1 minute = 10 rounds, 1 hour = 600")
	section("areas and rolls checked against the SRD text")
	check_eq(SpellMath.area_of(db14.spell("gust-of-wind"))["width"], 2, "2014 Gust of Wind: 10 ft wide too")
	for db: RulesDB in [db14, db24]:
		var cl := SpellMath.area_of(db.spell("call-lightning"))
		check_eq([cl["shape"], cl["radius"]], ["circle", 1], "%s Call Lightning: the bolt's 5 feet, not the 60-ft cloud" % db.edition)
		check_eq(SpellMath.default_rolls(db.spell("call-lightning")), [0], "%s Call Lightning: one bolt pre-ticked" % db.edition)
	check_eq(SpellMath.default_rolls(db24.spell("ice-knife")), [1], "Ice Knife: the burst's cold for everyone, not the hit's piercing")
	check_eq(SpellMath.default_rolls(db14.spell("sleep")), [], "2014 Sleep: its 5d8 pool is no damage")
	check_eq(SpellMath.default_rolls(db14.spell("flame-strike")), [0, 1], "Flame Strike: fire and radiant together")
	check_eq(SpellMath.dice_at(db14.spell("flame-strike")["rolls"][0], 5, 7), "6d6", "2014 Flame Strike: +1d6 per slot level above 5th")
	var hut := SpellMath.area_of(db24.spell("tiny-hut"))
	check_eq([hut["shape"], hut["anchored"], hut["self"]], [MapEffect.EMANATION, false, true],
		"2024 Tiny Hut: an emanation that stays where it was cast")
	check(not SpellMath.area_of(db14.spell("globe-of-invulnerability"))["anchored"]
		and not SpellMath.area_of(db24.spell("globe-of-invulnerability"))["anchored"], "Globe of Invulnerability is immobile")
	check(SpellMath.area_of(db14.spell("control-weather")).is_empty(), "2014 Control Weather (5 miles) is no map area")


func _test_shapes() -> void:
	section("line width and emanations")
	var line1 := MapEffect.create("Bolt", "line", Vector2(10, 10), 4)
	var line2 := MapEffect.create("Gust", "line", Vector2(10, 10), 4)
	line2.width = 2
	check_eq([line1.affected_cells(40, 40).size(), line2.affected_cells(40, 40).size()], [4, 8],
		"a 4-square line east of an intersection covers 4 cells, 2 wide covers 8")
	var c := CreatureState.create("Cleric", 20)
	c.position = Vector2i(10, 10)
	var em := MapEffect.create("Spirit Guardians", "circle", Vector2.ZERO, 3)
	em.anchor_to(c)
	check_eq([em.shape, em.get_center(), em.anchor_size], [MapEffect.EMANATION, Vector2(10.5, 10.5), 1], "anchored on the creature's center")
	check_eq(em.affected_cells(40, 40).size(), 45, "a 15-ft emanation around a Medium creature: 7 x 7 squares without the corners")
	check(em.contains_cell(Vector2i(13, 12)) and not em.contains_cell(Vector2i(13, 13)) and not em.contains_cell(Vector2i(14, 10)),
		"within 15 ft of the creature's space (Euclidean)")
	var big := CreatureState.create("Ogre", 30)
	big.size_category = "Large"
	big.position = Vector2i(4, 4)
	var em2 := MapEffect.create("Aura", "circle", Vector2.ZERO, 1)
	em2.anchor_to(big)
	check_eq([em2.get_center(), em2.affected_cells(40, 40).size()], [Vector2(5, 5), 16], "a Large creature: centered on its 2 x 2 space, 4 x 4 squares")
	var d := em.to_dict()
	check(d["shape"] == "circle" and d["radius"] == 3 and d["position"] == [10, 10] and d["emanation"] == {"creature": c.id, "footprint": 1},
		"written as V1's circle plus an \"emanation\" key")
	var back := MapEffect.from_dict(d)
	check(back.shape == MapEffect.EMANATION and back.anchor_id == c.id and not back.extra.has("emanation"), "read back as an emanation")
	var v1 := d.duplicate()
	v1.erase("emanation")
	check_eq(MapEffect.from_dict(v1).shape, "circle", "V1 drops the key on its save: a plain circle again")
	check(not line1.to_dict().has("width") and line2.to_dict()["width"] == 2 and MapEffect.from_dict(line2.to_dict()).width == 2,
		"width is written only when it is not V1's 1")
	var keys := back.apply_fields({MapEffect.EMANATION_KEY: null})
	check(back.shape == "circle" and keys.has("emanation"), "apply_fields: emanation null makes it a circle")
	check_eq(EffectShapes.outline_of(em, 10.0).size(), 4 * (EffectShapes.CORNER_SEGMENTS + 1), "the emanation outline: a square with round corners")
	var enc := EncounterState.new()
	enc.load_from_config({"creatures": [c.to_dict(), _at("Goblin", Vector2i(12, 11)).to_dict(), _at("Far", Vector2i(20, 20)).to_dict()]})
	enc.add_effect(em.duplicate_effect())
	var inside := enc.creatures_in_effect(em.id).map(func(x: CreatureState) -> String: return x.name)
	check_eq(inside, ["Goblin"], "creatures in an emanation leave out its own creature")


func _test_drawing() -> void:
	section("drawing: 2D, 3D, the players' view")
	var c := _at("Cleric", Vector2i(10, 10))
	var em := MapEffect.create("Spirit Guardians", "circle", Vector2.ZERO, 3)
	em.anchor_to(c)
	var item := AreaEffectItem.new(em)
	item.setup(GridGeometry.new(20, Vector2(2000, 2000)))
	var b := EffectShapes.bounds(item._outline)
	check(b.size.is_equal_approx(Vector2(700, 700)) and item.position.is_equal_approx(Vector2(1050, 1050)),
		"2D: the emanation's outline is 3.5 squares from the center each way (%s)" % b)
	item.free()
	var gust := MapEffect.create("Gust", "line", Vector2(4, 4), 12)
	gust.width = 2
	check(EffectShapes.bounds(EffectShapes.outline_of(gust, 10.0)).size.is_equal_approx(Vector2(120, 20)), "a 2-square line is 2 squares wide")
	var fx := AreaEffect3D.new()
	fx.setup(em)
	check(fx._fill.mesh != null and is_equal_approx(fx.bounding_radius(), 3.0 + 0.5 * sqrt(2.0)) and fx.contains_point(Vector2(13.5, 12.5)),
		"3D: the emanation's mesh and reach")
	var fx_line := AreaEffect3D.new()
	fx_line.setup(gust)
	check(fx_line._fill.mesh != null and fx_line._built_key.contains("|2|"), "3D: the line's width is in its mesh")
	fx.free()
	fx_line.free()
	var web := PlayerViewState.effect_entry(em)
	check_eq([web["shape"], web["radius"], web["position"]], ["circle", 3.5, [10, 10]],
		"players' view: a circle around the creature's space (V1's 8 keys)")
	check(PlayerViewState.effect_entry(gust)["width"] == 2 and not PlayerViewState.effect_entry(MapEffect.create("Bolt", "line",
		Vector2(1, 1), 4)).has("width"), "a wider line tells the client its width")
	var big := _at("Ogre", Vector2i(4, 4))
	big.size_category = "Large"
	var aura := MapEffect.create("Aura", "circle", Vector2.ZERO, 2)
	aura.anchor_to(big)
	check_eq(PlayerViewState.effect_entry(aura)["radius"], 3, "a Large creature's 10-ft aura reaches 3 squares from its center")


func _at(n: String, cell: Vector2i) -> CreatureState:
	var c := CreatureState.create(n, 10)
	c.position = cell
	return c


func _test_dice() -> void:
	section("dice at a slot level")
	var fb: Dictionary = db24.spell("fireball")["rolls"][0]
	check_eq([SpellMath.dice_at(fb, 3, 3), SpellMath.dice_at(fb, 3, 5)], ["8d6", "10d6"], "Fireball 8d6, +1d6 per level above 3rd")
	var bolt: Dictionary = db24.spell("fire-bolt")["rolls"][0]
	var tiers := [5, 11, 17]
	check_eq([SpellMath.dice_at(bolt, 0, 0, 1, tiers), SpellMath.dice_at(bolt, 0, 0, 5, tiers), SpellMath.dice_at(bolt, 0, 0, 11, tiers),
		SpellMath.dice_at(bolt, 0, 0, 17, tiers)], ["1d10", "2d10", "3d10", "4d10"], "Fire Bolt grows at levels 5, 11 and 17")
	var cure24: Dictionary = db24.spell("cure-wounds")["rolls"][0]
	var cure14: Dictionary = db14.spell("cure-wounds")["rolls"][0]
	check_eq([SpellMath.dice_at(cure24, 1, 2, 5, tiers, 3), SpellMath.dice_at(cure14, 1, 1, 5, tiers, 3)], ["4d8+3", "1d8+3"],
		"Cure Wounds: 2024 2d8 (+2d8 per level), 2014 1d8, plus the spellcasting modifier")
	check_eq(SpellMath.dice_at(db24.spell("magic-missile")["rolls"][0], 1, 3), "1d4+1", "Magic Missile's dart keeps its dice")
	check_eq([SpellMath.add_dice("1d4+4", "5", 2), SpellMath.add_dice("8d6", "2d4", 1), SpellMath.add_dice("50", "10", 1),
		SpellMath.add_dice("3d8", "(@item.level - 2) * 5", 3)], ["1d4+14", "8d6+2d4", "60", "3d8"],
		"constants add up, another die is appended, a formula of the source data is ignored")
	check_eq(SpellMath.default_rolls(db24.spell("ice-storm")), [0, 1], "Ice Storm's bludgeoning and cold land together")
	check_eq(SpellMath.default_rolls(db14.spell("call-lightning")), [0], "Call Lightning's storm bolt is an alternative")
	check_eq(SpellMath.roll_label(fb, "8d6"), "8d6 fire", "label")
	check_eq([SpellMath.damage_after_save(31, true, "half"), SpellMath.damage_after_save(31, true, "none"),
		SpellMath.damage_after_save(31, false, "half")], [15, 0, 31], "half on a success (rounded down), none, full on a failure")
	check(DiceRoller.is_valid(SpellMath.dice_at(cure24, 1, 9, 20, tiers, -1)), "every expression rolls (%s)" % SpellMath.dice_at(cure24, 1, 9, 20, tiers, -1))


func _test_cast_options() -> void:
	section("ways to cast")
	var wiz := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["wizard", 5]], {"INT": 16},
		{"state": {"slots_used": [1, 3, 0, 0, 0, 0, 0, 0, 0]}}), db24)
	var opts := SpellMath.cast_options(wiz, db24.spell("magic-missile"))
	check_eq(opts.map(func(o: Dictionary) -> Array: return [o["kind"], o["level"], o["left"]]),
		[["slot", 1, 3], ["slot", 2, 0], ["slot", 3, 2]], "Magic Missile: every slot level from 1st, the empty one too")
	check_eq(SpellMath.option_label(opts[1]), "2nd-level slot (none left)", "an empty level says so")
	check_eq(SpellMath.cast_options(wiz, db24.spell("fire-bolt")).map(func(o: Dictionary) -> String: return o["kind"]), ["cantrip"],
		"a cantrip needs no slot")
	var dm := SpellMath.cast_options(wiz, db24.spell("detect-magic"))
	check(dm[-1]["kind"] == "ritual" and str(dm[-1].get("warning", "")).contains("in the spellbook"),
		"a ritual can be cast without a slot (a Wizard's from the spellbook: this one has none, a warning)")
	var booked := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["wizard", 5]], {"INT": 16}, {"spells": {"wizard": {
		"spellbook": ["detect-magic"]}}}), db24)
	check(not SpellMath.cast_options(booked, db24.spell("detect-magic"))[-1].has("warning"), "…in the spellbook: no warning")
	var sorc14 := CharacterModel.new(Rules.char_rec("srd-5.1", [["sorcerer", 5]], {"CHA": 16}, {"spells": {"sorcerer": {
		"known": ["detect-magic"]}}}), db14)
	check(str(SpellMath.cast_options(sorc14, db14.spell("detect-magic"))[-1].get("warning", "")).contains("casts rituals"),
		"a 2014 sorcerer has no Ritual Casting: a warning")
	var cleric14 := CharacterModel.new(Rules.char_rec("srd-5.1", [["cleric", 5]], {"WIS": 16}, {"spells": {"cleric": {
		"prepared": ["detect-magic"]}}}), db14)
	check(not SpellMath.cast_options(cleric14, db14.spell("detect-magic"))[-1].has("warning"), "a 2014 cleric with it prepared: fine")
	var lock := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["warlock", 5]], {"CHA": 16}, {"state": {"pact_used": 1}}), db24)
	var hex := SpellMath.cast_options(lock, db24.spell("hex"))
	check_eq(hex.map(func(o: Dictionary) -> Array: return [o["kind"], o["level"], o["left"]]), [["pact", 3, 1]],
		"a warlock 5 casts Hex with a pact slot of 3rd level")
	var lock11 := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["warlock", 11]], {"CHA": 16}, {"state": {"arcanum_used": [6]},
		"spells": {"warlock": {"arcanum": ["circle-of-death"]}}}), db24)
	var arcanum := SpellMath.cast_options(lock11, db24.spell("circle-of-death"))
	check(arcanum.size() == 1 and arcanum[0]["kind"] == "arcanum" and arcanum[0]["left"] == 0, "Mystic Arcanum 6th: once per Long Rest (used)")
	check(SpellMath.cast_options(lock11, db24.spell("eyebite")).is_empty(), "…only for the spell chosen as the arcanum")
	var mc := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["warlock", 3], ["sorcerer", 3]], {"CHA": 16}), db24)
	var both := SpellMath.cast_options(mc, db24.spell("shatter"))
	check(both.any(func(o: Dictionary) -> bool: return o["kind"] == "pact") and both.any(func(o: Dictionary) -> bool: return o["kind"] == "slot"),
		"a warlock / sorcerer may use either kind of slot")
	var cast := SpellTracker.spent(wiz.data, {"kind": "slot", "level": 3}, wiz)
	check_eq(cast["state"]["slots_used"], [1, 3, 1, 0, 0, 0, 0, 0, 0], "casting spends one slot of that level")
	check_eq(SpellTracker.spent(lock.data, {"kind": "pact", "level": 3}, lock)["state"]["pact_used"], 2, "or a pact slot")
	var arc := SpellTracker.spent(lock11.data, {"kind": "arcanum", "level": 7}, lock11)
	check_eq(arc["state"]["arcanum_used"], [6, 7], "or the Mystic Arcanum of its level")
	check_eq(SpellTracker.spent(wiz.data, {"kind": "ritual", "level": 1}, wiz), wiz.data, "a ritual spends nothing")


func _test_ready_spells() -> void:
	section("ready spells")
	var wiz := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["wizard", 5]], {"INT": 16}, {"spells": {"wizard": {
		"cantrips": ["fire-bolt"], "spellbook": ["shield", "fireball", "sleep"], "prepared": ["shield", "fireball"]}}}), db24)
	var ready := SpellMath.ready_spells(wiz)
	check_eq(ready.map(func(r: Dictionary) -> String: return "%s:%s" % [r["id"], r["kind"]]),
		["fire-bolt:cantrip", "shield:prepared", "fireball:prepared", "sleep:spellbook"],
		"cantrips and prepared spells in level order, then the rest of the spellbook")
	wiz.data["spells"]["wizard"]["spellbook"].append("identify")
	check_eq(SpellMath.ready_spells(wiz)[-1], {"id": "identify", "class": "wizard", "kind": "ritual"},
		"a Ritual spell in the spellbook is ready as a ritual (Ritual Adept)")
	var life := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["cleric", 3, "life-domain"]], {"WIS": 16},
		{"spells": {"cleric": {"prepared": ["guiding-bolt"]}}}), db24)
	var ids_ready := SpellMath.ready_spells(life).map(func(r: Dictionary) -> String: return r["id"])
	check(ids_ready.has("guiding-bolt") and ids_ready.has("bless") and ids_ready.has("cure-wounds"), "the domain's spells are always ready")
	var all := SpellMath.list_spells(wiz)
	check(all.size() > 60 and all.all(func(r: Dictionary) -> bool: return int(db24.spell(r["id"])["level"]) <= 3),
		"the whole Wizard list up to 3rd level (%d spells)" % all.size())
	check_eq(SpellMath.casting_for(CharacterModel.new(Rules.char_rec("srd-5.2.1", [["cleric", 3], ["wizard", 2]]), db24),
		"magic-missile")["class"], "wizard", "a multiclass caster casts Magic Missile as a wizard")


func _setup() -> void:
	S.end_encounter()
	base = Fixture.build(self, "spells", false)
	lib = base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	var cfg: Dictionary = JsonCodec.parse(read_text(lib.path_join("Forest/config.json")))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	ConfigManager.write_json_atomic(lib.path_join("Forest/config.json"), cfg)
	ids["mira"] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "sprite": "Elf_Cleric2.png",
		"species": "elf", "lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1},
		"class": "wizard", "subclass": "evoker", "level": 5,
		"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, RulesDB.load_ruleset("srd-5.2.1")))
	ids["bram"] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": "Bram", "sprite": "Artificer.png",
		"species": "dwarf", "lineage": "hill-dwarf", "background": "acolyte", "class": "fighter", "subclass": "champion",
		"level": 3, "scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, RulesDB.load_ruleset("srd-5.1")))
	ids["vex"] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": "Vex", "sprite": "Elf_Cleric3.png",
		"species": "tiefling", "background": "criminal", "background_increases": {"CHA": 2, "DEX": 1}, "class": "warlock",
		"subclass": "fiend-patron", "level": 5, "scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 12, "WIS": 10, "CHA": 15}},
		RulesDB.load_ruleset("srd-5.2.1")))
	S.start_encounter(lib.path_join(FOREST_MAP), Vector2i.ZERO, [], [], true)
	S.resolve_character_edits(false)
	S.spells.concentration_check.connect(func(info: Dictionary) -> void: checks.append(info))
	check(S.encounter != null and S.characters.links.size() == 3, "fixture: the Forest with three characters linked")


func _create(rec: Dictionary) -> String:
	rec["state"]["updated"] = CharacterStore.now_iso()
	return str(CharacterStore.create(rec).get("id", ""))


func _pc(key: String) -> CreatureState:
	return S.characters.creature_for(ids[key])


func _rec(key: String) -> Dictionary:
	return CharacterStore.load_record(ids[key])["data"]


func _by_name(n: String) -> CreatureState:
	for c: CreatureState in S.encounter.creatures:
		if c.name == n:
			return c
	return null


func _logs_with(text: String) -> int:
	return S.encounter.log.get_entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(text)).size()


func _cast(key: String, spell: String, kind: String, level: int) -> Dictionary:
	return S.spells.cast({"character_id": ids[key], "spell": spell, "option": {"kind": kind, "level": level}})


func _test_cast_at_table() -> void:
	section("casting at the table")
	var enc: EncounterState = S.encounter
	var mira := _pc("mira")
	var logs_before := enc.log.size()
	var r := _cast("mira", "fireball", "slot", 3)
	check(r["ok"] and r["effect"] != null and not r["placed"], "Fireball: an area to place")
	var e: MapEffect = r["effect"]
	var info: Dictionary = r["info"]
	check_eq([info["dc"], info["attack"], info["mod"], info["level"], info["caster"], info["character"]],
		[14, 6, 3, 3, mira.id, ids["mira"]], "the wizard's DC 14, +6, INT +3 at 3rd level")
	check_eq(_rec("mira")["state"]["slots_used"], [0, 0, 1, 0, 0, 0, 0, 0, 0], "a 3rd-level slot is spent in the character file")
	check_eq(mira.character_sheet["spell_slots_used"], [0, 0, 1, 0, 0, 0, 0, 0, 0], "and in V1's sheet mirror on the map")
	check(_logs_with("Mira casts Fireball (3rd level)") == 1 and enc.log.size() == logs_before + 1, "one log line for the cast")
	check(e.get_center() == Vector2(mira.position) + Vector2(0.5, 0.5) and e.spell()["cast_id"] != "", "the area starts on the caster")
	var r2 := _cast("mira", "fire-bolt", "cantrip", 0)
	check(r2["ok"] and r2["effect"] == null and _logs_with("Mira casts Fire Bolt (cantrip)") == 1
		and _rec("mira")["state"]["slots_used"] == [0, 0, 1, 0, 0, 0, 0, 0, 0], "a cantrip: logged, nothing spent")
	var r3 := _cast("vex", "hex", "pact", 3)
	check(r3["ok"] and _rec("vex")["state"]["pact_used"] == 1 and _pc("vex").has_condition("Concentrating")
		and SpellTracker.concentration_of(_rec("vex"))["name"] == "Hex", "Hex: a pact slot, Concentration in the file and on the token")
	var none: Dictionary = S.spells.cast({"character_id": ids["mira"], "spell": "no-such-spell", "option": {}})
	check(not none["ok"] and none["error"] != "", "an unknown spell is refused")
	enc.add_effect(e)
	check(enc.get_effect(e.id) != null and _logs_with("Fireball (4 sq) placed at") == 1, "placed like any effect")


func _test_resolve() -> void:
	section("resolving an area")
	var enc: EncounterState = S.encounter
	var rat := _by_name("Giant Rat")
	var cultist := _by_name("Cultist")
	var e := SpellMath.make_effect(RulesDB.load_ruleset("srd-5.2.1").spell("fireball"), {"id": "fireball", "level": 3,
		"caster": _pc("mira").id}, Vector2(rat.position) + Vector2(0.5, 0.5))
	enc.add_effect(e)
	var inside := enc.creatures_in_effect(e.id)
	check(inside.has(rat), "the Giant Rat stands in the Fireball")
	var hp_before := rat.hp
	var n: int = S.spells.apply_resolve(e.id, [{"id": rat.id, "amount": SpellMath.damage_after_save(8, true, "half")},
		{"id": cultist.id, "amount": 0}], "Fireball (3rd level): 8 fire, DEX DC 14 — Giant Rat saved", true)
	check(n == 1 and rat.hp == hp_before - 4, "half damage on a successful save, through EncounterState.damage")
	check(_logs_with("Giant Rat takes 4 damage") == 1 and _logs_with("Giant Rat saved") == 1, "a damage line per creature and a summary")
	check(enc.get_effect(e.id) == null, "an instantaneous spell's area can go once resolved")
	var heal := SpellMath.make_effect(RulesDB.load_ruleset("srd-5.2.1").spell("conjure-celestial"), {}, Vector2(5, 5))
	enc.add_effect(heal)
	var bram := _pc("bram")
	enc.damage(bram.id, 5)
	S.spells.apply_resolve(heal.id, [{"id": bram.id, "amount": 3, "heal": true}], "")
	check(bram.hp == bram.hp_max - 2, "healing rows heal")
	enc.remove_effect(heal.id)


func _test_concentration() -> void:
	section("concentration")
	var enc: EncounterState = S.encounter
	var mira := _pc("mira")
	var web := _cast("mira", "web", "slot", 2)
	var web_e: MapEffect = web["effect"]
	enc.add_effect(web_e)
	check(mira.has_condition("Concentrating") and _logs_with("Mira gained Concentrating") == 1, "Web: Mira concentrates")
	check_eq(SpellTracker.concentration_of(_rec("mira"))["name"], "Web", "the file knows the spell")
	var fog := _cast("mira", "fog-cloud", "slot", 1)
	check(enc.get_effect(web_e.id) == null and _logs_with("Mira ends concentration on Web (casting Fog Cloud)") == 1,
		"a new concentration spell ends the old one and takes its area away")
	check(mira.has_condition("Concentrating") and SpellTracker.concentration_of(_rec("mira"))["name"] == "Fog Cloud", "now on Fog Cloud")
	enc.add_effect(fog["effect"])
	checks.clear()
	enc.damage(mira.id, 22)
	check(checks.size() == 1 and checks[0]["dc"] == 11 and checks[0]["spell"] == "Fog Cloud" and checks[0]["bonus"] == 2,
		"22 damage: DC 11 Constitution save, her CON save +2 (%s)" % [checks])
	check(_logs_with("Mira must make a DC 11 Constitution save") == 1, "the log names the DC")
	S.spells.resolve_check(mira.id, true, 15, 11)
	check(mira.has_condition("Concentrating") and _logs_with("Mira keeps concentrating on Fog Cloud (15 vs DC 11)") == 1, "a success keeps it")
	S.spells.resolve_check(mira.id, false, 7, 11)
	check(not mira.has_condition("Concentrating") and enc.get_effect((fog["effect"] as MapEffect).id) == null
		and SpellTracker.concentration_of(_rec("mira")).is_empty(), "a failure ends it: the condition, the area and the file entry go")
	check(_logs_with("Mira loses concentration on Fog Cloud (7 vs DC 11)") == 1 and _logs_with("concentration on Fog Cloud ends") == 0,
		"one line says why")
	check_eq([S.spells.concentration_dc(mira, 80), S.spells.concentration_dc(_pc("bram"), 80), S.spells.concentration_dc(mira, 9)],
		[30, 40, 10], "the DC: half the damage, at least 10; 2024 caps it at 30, 2014 does not")
	var vex := _pc("vex")
	check(vex.has_condition("Concentrating"), "Vex still concentrates on Hex")
	enc.set_condition(vex.id, "Stunned", true)
	check(not vex.has_condition("Concentrating") and _logs_with("Vex lost Concentrating") == 1
		and _logs_with("Vex's concentration on Hex ends") == 1 and SpellTracker.concentration_of(_rec("vex")).is_empty(),
		"Stunned (incapacitated) ends Concentration")
	enc.set_condition(vex.id, "Stunned", false)
	_cast("vex", "hex", "pact", 3)
	checks.clear()
	enc.damage(vex.id, vex.hp + vex.hp_temp)
	check(vex.hp == 0 and not vex.has_condition("Concentrating") and checks.is_empty()
		and SpellTracker.concentration_of(_rec("vex")).is_empty(), "0 HP ends Concentration without a save")
	enc.heal(vex.id, 10)
	enc.set_condition(mira.id, "Concentrating", true)
	enc.set_condition(mira.id, "Concentrating", false)
	check(_logs_with("Mira lost Concentrating") >= 2, "the DM may still toggle the condition by hand")


func _test_npc_and_emanation() -> void:
	section("monsters cast; emanations follow")
	var enc: EncounterState = S.encounter
	var cultist := _by_name("Cultist")
	var r: Dictionary = S.spells.cast({"creature_id": cultist.id, "spell": "spirit-guardians", "ruleset": "srd-5.2.1",
		"option": {"kind": "free", "level": 4}, "dc": 13, "attack": 5, "char_level": 7})
	var e: MapEffect = r["effect"]
	check(r["ok"] and r["placed"] and e.shape == MapEffect.EMANATION and enc.get_effect(e.id) == e, "placed around the Cultist at once")
	check(e.spell()["dc"] == 13 and e.spell()["level"] == 4 and cultist.has_condition("Concentrating")
		and _logs_with("Cultist casts Spirit Guardians (4th level)") == 1, "the DM's DC, the slot level, Concentration")
	check(not enc.creatures_in_effect(e.id).has(cultist), "the Cultist is not inside its own emanation")
	var logs := enc.log.size()
	var to := cultist.position + Vector2i(2, 0)
	enc.move_creature(cultist.id, to)
	check(e.get_center() == Vector2(to) + Vector2(0.5, 0.5) and enc.log.size() == logs + 1, "it moves with the Cultist (no extra log line)")
	checks.clear()
	enc.damage(cultist.id, 4)
	check(checks.size() == 1 and checks[0]["bonus"] == null and checks[0]["spell"] == "Spirit Guardians",
		"a monster's save bonus is unknown")
	S.spells.resolve_check(cultist.id, false, -1, 10)
	check(enc.get_effect(e.id) == null and _logs_with("Cultist loses concentration on Spirit Guardians (DC 10)") == 1,
		"ticked as failed: the emanation goes")
	var r2: Dictionary = S.spells.cast({"creature_id": cultist.id, "spell": "spirit-guardians", "ruleset": "srd-5.2.1",
		"option": {"kind": "free", "level": 3}})
	enc.remove_creature(cultist.id)
	check(enc.get_effect((r2["effect"] as MapEffect).id) == null, "removing the caster removes its emanation")


func _test_durations() -> void:
	section("durations by round")
	var enc: EncounterState = S.encounter
	var mira := _pc("mira")
	var order := {mira.id: 20, _pc("vex").id: 12, _pc("bram").id: 10}
	var v := 9
	for c: CreatureState in enc.creatures:
		enc.set_initiative(c.id, order.get(c.id, v))
		v -= 1
	enc.start_combat()
	check(enc.initiative.get_active() == mira and enc.initiative.round_number == 1, "round 1, Mira first")
	var hold := _cast("mira", "hold-person", "slot", 2)
	check(SpellTracker.concentration_of(_rec("mira"))["ends_round"] == 11, "Hold Person (1 minute) cast in round 1 lasts to round 11")
	var grease: Dictionary = _cast("mira", "grease", "slot", 1)
	var g: MapEffect = grease["effect"]
	g.set_center(Vector2(20, 20))
	enc.add_effect(g)
	check_eq(g.spell()["ends_round"], 11, "Grease too")
	var ended_at := Vector2i(-1, -1)
	for i in 400:
		enc.next_turn()
		if not mira.has_condition("Concentrating") and ended_at.x < 0:
			ended_at = Vector2i(enc.initiative.round_number, 1 if enc.initiative.get_active() == mira else 0)
			break
	check_eq(ended_at, Vector2i(11, 1), "both end when Mira's turn comes in round 11")
	check(enc.get_effect(g.id) == null and _logs_with("Grease ends (1 minute)") == 1 and _logs_with("Hold Person ends on Mira (1 minute)") == 1
		and SpellTracker.concentration_of(_rec("mira")).is_empty(), "logged; the area and the file entry go")
	check(hold["ok"], "cast")
	var vex := _pc("vex")
	var fog: Dictionary = _cast("vex", "darkness", "pact", 3)
	enc.add_effect(fog["effect"])
	var fog_e: MapEffect = fog["effect"]
	check_eq(fog_e.spell()["ends_round"], 111, "Darkness (10 minutes) in round 11 lasts to round 111")
	for i in 3 * enc.initiative.combatants.size():
		enc.next_turn()
	var at := enc.initiative.round_number
	enc.end_combat()
	check(fog_e.spell().get("rounds_left") == 111 - at and not fog_e.spell().has("ends_round"), "after the fight: the rounds left are kept")
	check(SpellTracker.concentration_of(_rec("vex"))["rounds_left"] == 111 - at, "also in the caster's file")
	enc.start_combat()
	check(fog_e.spell()["ends_round"] == 111 - at and SpellTracker.concentration_of(_rec("vex"))["ends_round"] == 111 - at,
		"the next fight counts them from its first round")
	S.spells.end_concentration(vex.id)
	check(enc.get_effect(fog_e.id) == null and _logs_with("Vex ends concentration on Darkness") == 1, "ended by hand")
	enc.end_combat()


func _test_stationary_and_time() -> void:
	section("stationary emanations; time passing in a rest")
	var enc: EncounterState = S.encounter
	var rat := _by_name("Giant Rat")
	var r: Dictionary = S.spells.cast({"creature_id": rat.id, "spell": "tiny-hut", "ruleset": "srd-5.2.1",
		"option": {"kind": "free", "level": 3}})
	var hut: MapEffect = r["effect"]
	var at := hut.get_center()
	check(r["placed"] and hut.shape == MapEffect.EMANATION and hut.anchor_id == "" and enc.get_effect(hut.id) == hut,
		"Tiny Hut is placed around the caster at once, anchored to nobody")
	enc.move_creature(rat.id, rat.position + Vector2i(3, 0))
	check(hut.get_center() == at and enc.creatures_in_effect(hut.id).is_empty(), "it stays when the caster walks out")
	check_eq(hut.spell().get("rounds_left"), 4800, "8 hours out of a fight")
	var hex := _cast("vex", "hex", "pact", 3)
	check(hex["ok"] and _pc("vex").has_condition("Concentrating"), "Vex concentrates on Hex (1 hour)")
	S.spells.pass_time(PartyRest.SHORT_ROUNDS, PackedStringArray([ids["vex"]]), false)
	check(not _pc("vex").has_condition("Concentrating") and _logs_with("Vex ends concentration on Hex (Short Rest)") == 1
		and SpellTracker.concentration_of(_rec("vex")).is_empty() and enc.get_effect(hut.id) != null,
		"a Short Rest (1 hour) ends Hex; the 8-hour hut stays")
	S.spells.pass_time(PartyRest.LONG_ROUNDS, PackedStringArray(), true)
	check(enc.get_effect(hut.id) == null and _logs_with("Tiny Hut ends (8 hours)") == 1, "a Long Rest's 8 hours end the hut")
	var bless := _cast("mira", "bless", "slot", 1)
	check(bless["ok"] and _pc("mira").has_condition("Concentrating"), "Mira concentrates on Bless")
	var res := PartyRest.long_rest(_rec("mira"))
	check(SpellTracker.concentration_of(res["record"]).is_empty() and str(res["text"]).ends_with("concentration on Bless ends"),
		"away from the table a Long Rest ends it in the file too")
	S.spells.pass_time(PartyRest.LONG_ROUNDS, PackedStringArray([ids["mira"]]), true)
	check(not _pc("mira").has_condition("Concentrating") and _logs_with("Mira ends concentration on Bless (Long Rest)") == 1,
		"at the table a Long Rest ends it on the token")


func _test_turn_limits() -> void:
	section("casting limits per turn: warnings, never a block")
	var enc: EncounterState = S.encounter
	var mira := _pc("mira")
	var rat := _by_name("Giant Rat")
	for c: CreatureState in enc.creatures:
		enc.set_initiative(c.id, 25 if c == mira else (24 if c == rat else 3))
	enc.start_combat()
	var mm: Dictionary = db24.spell("magic-missile")
	check(enc.initiative.get_active() == mira and S.spells.turn_warnings(mira.id, mm, {"kind": "slot", "level": 1}, db24).is_empty(),
		"Mira's turn, nothing cast yet")
	_cast("mira", "magic-missile", "slot", 1)
	var w: PackedStringArray = S.spells.turn_warnings(mira.id, mm, {"kind": "slot", "level": 1}, db24)
	check(w.size() == 1 and w[0].contains("one per turn"), "2024: a second spell slot in the same turn warns")
	check(S.spells.turn_warnings(mira.id, db24.spell("fire-bolt"), {"kind": "cantrip", "level": 0}, db24).is_empty(),
		"a cantrip does not")
	enc.next_turn()
	check(S.spells.turn_warnings(mira.id, mm, {"kind": "slot", "level": 1}, db24).is_empty(), "the next turn starts afresh")
	S.spells.cast({"creature_id": rat.id, "spell": "healing-word", "ruleset": "srd-5.1", "option": {"kind": "free", "level": 1}})
	var w14: PackedStringArray = S.spells.turn_warnings(rat.id, db14.spell("magic-missile"), {"kind": "free", "level": 1}, db14)
	check(w14.size() == 1 and w14[0].contains("only a cantrip"), "2014: after a bonus-action spell, only an action cantrip")
	check(S.spells.turn_warnings(rat.id, db14.spell("fire-bolt"), {"kind": "free", "level": 0}, db14).is_empty(), "Fire Bolt is fine")
	enc.end_combat()


func _test_v1_files() -> void:
	section("V1 reads the effects V2 wrote")
	var enc: EncounterState = S.encounter
	var bram := _pc("bram")
	var r: Dictionary = S.spells.cast({"creature_id": bram.id, "spell": "spirit-guardians", "ruleset": "srd-5.1",
		"option": {"kind": "free", "level": 3}})
	var gust := SpellMath.make_effect(RulesDB.load_ruleset("srd-5.2.1").spell("gust-of-wind"), {"id": "gust-of-wind"}, Vector2(4, 12))
	enc.add_effect(gust)
	check(S.flush_save() == OK, "saved")
	var cfg: Dictionary = JsonCodec.parse(read_text(lib.path_join("Forest/config.json")))["data"]
	var by_name := {}
	for d: Dictionary in cfg["effects"]:
		by_name[d["name"]] = d
	var sg: Dictionary = by_name.get("Spirit Guardians", {})
	check(sg.get("shape") == "circle" and sg.get("emanation", {}).get("creature") == bram.id and sg.has("spell")
		and Array(sg.keys()).slice(0, 10) == Array(MapEffect.V1_KEYS), "the file: V1's keys in V1's order, a circle, then the V2 keys")
	check(by_name.get("Gust of Wind", {}).get("width") == 2, "the line's width is in the file")
	if _v1_root() == "":
		skip("V1's code is not next to the project (set DND_V1_ROOT): its loader and viewer save did not run")
		return
	var forest := lib.path_join("Forest")
	var v1 := _probe([forest])
	var shapes := {}
	for d: Dictionary in v1.get("effect_dicts", []):
		shapes[d["name"]] = [d["shape"], d["radius"]]
	check(shapes.get("Spirit Guardians") == ["circle", 3] and shapes.get("Gust of Wind") == ["line", 12],
		"V1 loads them: the emanation as a circle of 3 squares, the gust as a line (%s)" % shapes)
	S.end_encounter()
	var saved := _probe([forest, JSON.stringify(cfg.get("walls", []))])
	check(saved.get("effects", 0) == cfg["effects"].size(), "V1's viewer saves them back")
	var after: Dictionary = JsonCodec.parse(read_text(forest.path_join("config.json")))["data"]
	var back := {}
	for d: Dictionary in after["effects"]:
		back[d["name"]] = MapEffect.from_dict(d)
	check((back["Spirit Guardians"] as MapEffect).shape == "circle" and not (back["Spirit Guardians"] as MapEffect).extra.has("spell")
		and (back["Gust of Wind"] as MapEffect).width == 1, "after V1's save: a plain circle and a V1 line (V1 drops the V2 keys)")
	check(r["ok"], "cast")


func _v1_root() -> String:
	var v1_dir := OS.get_environment("DND_V1_ROOT")
	if v1_dir == "":
		v1_dir = ProjectSettings.globalize_path("res://").rstrip("/").get_base_dir()
	for f in ["main.py", "viewer/viewer_2d.py", "core/game_state.py"]:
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
