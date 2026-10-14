extends "res://tests/lib/assertions.gd"

## Spells aimed at creatures (no area): how many they target per slot level and their range (SpellMath.targets_of),
## the conditions of a failed save read from the text in both editions (fail_conditions), and at a sandbox table the
## phone's cast with targets (PlayerSpells.check_cast / apply_cast / undo_cast through SpellTargets): Hideous Laughter
## on a Cultist (a failed save gives Prone and Incapacitated, Undo takes them back; a saved one gives nothing), an
## upcast allowing two, too many or out of range refused for the phone and only warned for the DM, the rolls kept on
## approval, Guiding Bolt's spell attack dealing damage, and spells without targets unchanged.
## Run: godot --headless --path . -s res://tests/test_spell_targets.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const FOREST_MAP := "Forest/Witchs Herbgarden - 32x22.jpg"

var db24: RulesDB
var db14: RulesDB
var S: Node
var base := ""
## "mira" (2024 wizard 5), "tova" (2024 cleric 5) -> character id
var ids := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	db24 = RulesDB.load_ruleset("srd-5.2.1", "-")
	db14 = RulesDB.load_ruleset("srd-5.1", "-")
	_test_targets_of()
	_test_fail_conditions()
	S = root.get_node("Session")
	reset_sandbox()
	_setup()
	_test_laughter_fails_and_undo()
	_test_laughter_saved()
	_test_count_and_range()
	_test_approval_keeps_rolls()
	_test_guiding_bolt()
	_test_untargeted()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _test_targets_of() -> void:
	section("who a spell targets")
	check_eq(SpellMath.targets_of(db24.spell("hideous-laughter"), 1), {"count": 1, "range_ft": 30, "kind": "save"},
		"2024 Hideous Laughter: one creature within 30 ft, a save")
	check_eq(int(SpellMath.targets_of(db24.spell("hideous-laughter"), 2)["count"]), 2, "2024 Hideous Laughter at 2nd level: two")
	check_eq(int(SpellMath.targets_of(db14.spell("hideous-laughter"), 3)["count"]), 1, "2014 Hideous Laughter does not upcast")
	for db: RulesDB in [db14, db24]:
		var e := db.edition
		check_eq(int(SpellMath.targets_of(db.spell("bane"), 1)["count"]), 3, "%s Bane: up to three" % e)
		check_eq(int(SpellMath.targets_of(db.spell("bane"), 3)["count"]), 5, "%s Bane at 3rd level: five" % e)
		check_eq(int(SpellMath.targets_of(db.spell("hold-person"), 4)["count"]), 3, "%s Hold Person at 4th level: three" % e)
		check_eq(int(SpellMath.targets_of(db.spell("hold-monster"), 7)["count"]), 3, "%s Hold Monster at 7th level: three" % e)
		check_eq(int(SpellMath.targets_of(db.spell("charm-person"), 2)["count"]), 2, "%s Charm Person at 2nd level: two" % e)
		check_eq(int(SpellMath.targets_of(db.spell("banishment"), 5)["count"]), 2, "%s Banishment at 5th level: two" % e)
		check_eq(str(SpellMath.targets_of(db.spell("guiding-bolt"), 1).get("kind")), "attack", "%s Guiding Bolt: a spell attack" % e)
		check_eq(int(SpellMath.targets_of(db.spell("guiding-bolt"), 1).get("range_ft")), 120, "%s Guiding Bolt: 120 ft" % e)
		check(SpellMath.targets_of(db.spell("fireball"), 3).is_empty(), "%s Fireball: an area, no targets" % e)
		check(SpellMath.targets_of(db.spell("bless"), 1).is_empty(), "%s Bless: no save, no attack" % e)
		check(SpellMath.targets_of(db.spell("fire-bolt"), 0).is_empty(), "%s Fire Bolt: a cantrip (the attack list's)" % e)
		check(SpellMath.targets_of(db.spell("wall-of-fire"), 4).is_empty(), "%s Wall of Fire: no creature picked" % e)
		check(SpellMath.targets_of(db.spell("scorching-ray"), 2).is_empty(), "%s Scorching Ray: rays, not one roll per creature" % e)
	check_eq(int(SpellMath.targets_of(db14.spell("mass-suggestion"), 6)["count"]), 12, "2014 Mass Suggestion: up to twelve")
	check_eq(int(SpellMath.targets_of(db24.spell("mass-suggestion"), 6)["count"]), 12, "2024 Mass Suggestion: twelve or fewer")
	check_eq(str(SpellMath.targets_of(db14.spell("inflict-wounds"), 1).get("kind")), "attack", "2014 Inflict Wounds: a melee spell attack")
	check_eq(str(SpellMath.targets_of(db24.spell("inflict-wounds"), 1).get("kind")), "save", "2024 Inflict Wounds: a save")


func _test_fail_conditions() -> void:
	section("conditions of a failed save, from the text")
	var cases := [
		["hideous-laughter", ["Prone", "Incapacitated"], ["Prone", "Incapacitated"]],
		["hold-person", ["Paralyzed"], ["Paralyzed"]],
		["hold-monster", ["Paralyzed"], ["Paralyzed"]],
		["charm-person", ["Charmed"], ["Charmed"]],
		["command", [], []],
		["banishment", [], []],
		["bane", [], []],
		["flesh-to-stone", ["Restrained"], ["Restrained"]],
		["phantasmal-killer", ["Frightened"], []],
		["guiding-bolt", [], []],
		["suggestion", [], ["Charmed"]],
	]
	for row: Array in cases:
		check_eq(Array(SpellMath.fail_conditions(db14.spell(row[0]))), row[1], "2014 %s: %s" % [row[0], row[1]])
		check_eq(Array(SpellMath.fail_conditions(db24.spell(row[0]))), row[2], "2024 %s: %s" % [row[0], row[2]])
	check_eq(Array(SpellMath.fail_conditions(db14.spell("blindness-deafness"))), ["Blinded"], "2014 Blindness/Deafness: Blinded (the choice's first)")
	check_eq(Array(SpellMath.fail_conditions(db24.spell("blindnessdeafness"))), ["Blinded"], "2024 Blindness/Deafness: Blinded")
	check_eq(Array(SpellMath.fail_conditions(db14.spell("divine-word"))), [], "2014 Divine Word: by hit points, so none")
	check_eq(Array(SpellMath.fail_conditions(db24.spell("contagion"))), ["Poisoned"], "2024 Contagion: Poisoned")


func _setup() -> void:
	S.end_encounter()
	base = Fixture.build(self, "spell_targets", false)
	var lib := base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	var cfg: Dictionary = JsonCodec.parse(read_text(lib.path_join("Forest/config.json")))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	cfg["effects"] = []
	ConfigManager.write_json_atomic(lib.path_join("Forest/config.json"), cfg)
	var db := RulesDB.load_ruleset("srd-5.2.1")
	var mira := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "sprite": "Elf_Cleric2.png",
		"species": "elf", "lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1},
		"class": "wizard", "subclass": "evoker", "level": 5,
		"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, db)
	mira["spells"] = {"wizard": {"cantrips": ["fire-bolt"], "spellbook": ["hideous-laughter", "fireball", "hold-person"],
		"prepared": ["hideous-laughter", "fireball", "hold-person"]}}
	ids["mira"] = _create(mira)
	var tova := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Tova", "sprite": "Aasimar_Cleric.png",
		"species": "human", "background": "acolyte", "class": "cleric", "subclass": "life-domain", "level": 5,
		"scores": {"STR": 10, "DEX": 12, "CON": 14, "INT": 10, "WIS": 15, "CHA": 13}}, db)
	tova["spells"] = {"cleric": {"cantrips": ["sacred-flame"], "prepared": ["guiding-bolt", "bless"]}}
	ids["tova"] = _create(tova)
	S.start_encounter(lib.path_join(FOREST_MAP), Vector2i.ZERO, [], [], true)
	S.resolve_character_edits(false)
	var g := _by_name("Cultist")
	check(S.encounter != null and _pc("mira") != null and _pc("tova") != null and g != null, "fixture: Mira, Tova and a Cultist on the Forest")
	# Mira at (2, 2), the Cultist 3 squares east (15 ft), Tova next to Mira, everyone else far off
	for c in S.encounter.creatures:
		c.position = Vector2i(19, 13)
	_pc("mira").position = Vector2i(2, 2)
	_pc("tova").position = Vector2i(2, 4)
	g.position = Vector2i(5, 2)
	_by_name("Mind Flayer").position = Vector2i(5, 4)


func _create(rec: Dictionary) -> String:
	rec["state"]["updated"] = CharacterStore.now_iso()
	return str(CharacterStore.create(rec).get("id", ""))


func _pc(key: String) -> CreatureState:
	return S.characters.creature_for(ids[key])


func _by_name(n: String) -> CreatureState:
	for c: CreatureState in S.encounter.creatures:
		if c.name == n:
			return c
	return null


func _logs_with(text: String) -> int:
	return S.encounter.log.get_entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(text)).size()


func _ctx(key: String, rng: RandomNumberGenerator = null, dm: bool = false) -> Dictionary:
	var c := _pc(key)
	return {"enc": S.encounter, "sync": S.characters, "creature": c, "cid": ids[key], "rec": S.characters.live_record(ids[key]),
		"name": c.name, "who": c.name, "own": [], "rng": rng, "tracker": S.spells, "dm": dm,
		"diagonal": TabletopPathfinder.DiagonalRule.FIVE_TEN_FIVE}


## A cast checked with seeds 1.. until [param want] holds for its first target's roll (the dice decide; tests pick).
func _rolled(key: String, msg: Dictionary, want: Callable) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	for seed_n in range(1, 400):
		rng.seed = seed_n
		var a := PlayerSpells.check_cast(_ctx(key, rng), msg)
		if not a["ok"] or (a.get("hits", []) as Array).is_empty() or want.call(a["hits"][0]):
			return a
	return {}


func _used(key: String, level: int) -> int:
	return int(CharacterEdits.nine(S.characters.live_record(ids[key]).get("state", {}).get("slots_used"))[level - 1])


func _test_laughter_fails_and_undo() -> void:
	section("Hideous Laughter on a Cultist: a failed save")
	var g := _by_name("Cultist")
	var msg := {"t": "cast", "spell": "hideous-laughter", "slot": 1, "targets": [g.id]}
	var a := _rolled("mira", msg, func(h: Dictionary) -> bool: return not bool(h["saved"]))
	check(a.get("ok") == true and a["targets"] == [g.id] and (a["hits"] as Array).size() == 1, "checked with its target")
	var h: Dictionary = a["hits"][0]
	check(not bool(h["saved"]) and h["dc"] == 14 and h["conditions"] == ["Prone", "Incapacitated"], "the Cultist fails the DC 14 save")
	check(str(a["text"]).begins_with("Hideous Laughter: Cultist fails the DC 14 Wisdom save (")
		and str(a["text"]).ends_with(") — Prone, Incapacitated"), "readable: %s" % a["text"])
	check(PlayerSpells.cast_text(a).begins_with("casts Hideous Laughter (1st level) — Cultist fails the DC 14 Wisdom save"),
		"the DM's list shows it: %s" % PlayerSpells.cast_text(a))
	var r := PlayerSpells.apply_cast(_ctx("mira"), a)
	check(r["ok"] and g.has_condition("Prone") and g.has_condition("Incapacitated") and _pc("mira").has_condition("Concentrating")
		and _used("mira", 1) == 1, "applied: Prone and Incapacitated, Mira concentrates, a 1st-level slot spent")
	var u := PlayerSpells.undo_cast(_ctx("mira"), {"undo": r["undo"], "name": "Mira", "what": PlayerSpells.cast_text(a)})
	check(u["ok"] and not g.has_condition("Prone") and not g.has_condition("Incapacitated") and _used("mira", 1) == 0
		and not _pc("mira").has_condition("Concentrating"), "Undo: the conditions, the slot and the concentration are taken back")
	# A condition the Cultist had before stays after Undo.
	S.encounter.set_condition(g.id, "Prone", true)
	r = PlayerSpells.apply_cast(_ctx("mira"), a)
	PlayerSpells.undo_cast(_ctx("mira"), {"undo": r["undo"], "name": "Mira", "what": ""})
	check(g.has_condition("Prone") and not g.has_condition("Incapacitated"), "a Prone it had already stays Prone after Undo")
	S.encounter.set_condition(g.id, "Prone", false)


func _test_laughter_saved() -> void:
	section("Hideous Laughter: a saved one")
	var g := _by_name("Cultist")
	var a := _rolled("mira", {"t": "cast", "spell": "hideous-laughter", "slot": 1, "targets": [g.id]},
		func(h: Dictionary) -> bool: return bool(h["saved"]))
	check(a.get("ok") == true and bool(a["hits"][0]["saved"]) and (a["hits"][0]["conditions"] as Array).is_empty()
		and str(a["text"]).contains("Cultist makes the DC 14 Wisdom save"), "saved: %s" % a.get("text", ""))
	var r := PlayerSpells.apply_cast(_ctx("mira"), a)
	check(r["ok"] and not g.has_condition("Prone") and not g.has_condition("Incapacitated") and not r["undo"].has("targets"),
		"nothing lands on the Cultist")
	PlayerSpells.undo_cast(_ctx("mira"), {"undo": r["undo"], "name": "Mira", "what": ""})


func _test_count_and_range() -> void:
	section("how many, how far")
	var g := _by_name("Cultist")
	var cu := _by_name("Mind Flayer")
	var rat := _by_name("Giant Rat")
	var none := PlayerSpells.check_cast(_ctx("mira"), {"t": "cast", "spell": "hideous-laughter", "slot": 1})
	check(none.get("code") == "no_target" and str(none["msg"]).contains("Hideous Laughter"), "no target: refused (%s)" % none.get("msg"))
	var two := PlayerSpells.check_cast(_ctx("mira"), {"t": "cast", "spell": "hideous-laughter", "slot": 2, "targets": [g.id, cu.id]})
	check(two.get("ok") == true and (two["hits"] as Array).size() == 2, "a 2nd-level slot: two targets, two saves")
	var one := PlayerSpells.check_cast(_ctx("mira"), {"t": "cast", "spell": "hideous-laughter", "slot": 1, "targets": [g.id, cu.id]})
	check(one.get("code") == "too_many_targets", "a 1st-level slot: two are refused (%s)" % one.get("msg"))
	rat.position = Vector2i(4, 3)
	var three := PlayerSpells.check_cast(_ctx("mira"), {"t": "cast", "spell": "hideous-laughter", "slot": 2,
		"targets": [g.id, cu.id, rat.id]})
	check(three.get("code") == "too_many_targets" and str(three["msg"]).contains("2 creatures"), "three at 2nd level: refused (%s)" % three.get("msg"))
	var dm := PlayerSpells.check_cast(_ctx("mira", null, true), {"t": "cast", "spell": "hideous-laughter", "slot": 2,
		"targets": [g.id, cu.id, rat.id]})
	check(dm.get("ok") == true and (dm["hits"] as Array).size() == 3 and str(dm["warnings"]).contains("3 picked"),
		"the DM may exceed it: a warning")
	var dup := PlayerSpells.check_cast(_ctx("mira"), {"t": "cast", "spell": "hideous-laughter", "slot": 1, "targets": [g.id, g.id]})
	check(dup.get("ok") == true and (dup["hits"] as Array).size() == 1, "the same creature twice counts once")
	g.position = Vector2i(11, 2)
	var far := PlayerSpells.check_cast(_ctx("mira"), {"t": "cast", "spell": "hideous-laughter", "slot": 1, "targets": [g.id]})
	check(far.get("code") == "out_of_range" and str(far["msg"]) == "Cultist is 45 ft away; Hideous Laughter reaches 30 ft.",
		"out of range for the phone: %s" % far.get("msg"))
	var far_dm := PlayerSpells.check_cast(_ctx("mira", null, true), {"t": "cast", "spell": "hideous-laughter", "slot": 1,
		"targets": [g.id]})
	check(far_dm.get("ok") == true and str(far_dm["warnings"]).contains("45 ft away"), "only a warning for the DM")
	g.position = Vector2i(5, 2)
	rat.position = Vector2i(19, 13)
	var hidden := _by_name("Beholder")
	hidden.position = Vector2i(3, 3)
	hidden.is_visible = false
	check(PlayerSpells.check_cast(_ctx("mira"), {"t": "cast", "spell": "hideous-laughter", "slot": 1, "targets": [hidden.id]}).get("code")
		== "no_target", "a hidden creature cannot be targeted")
	check(PlayerSpells.check_cast(_ctx("mira"), {"t": "cast", "spell": "hideous-laughter", "slot": 1, "targets": [_pc("mira").id]}).get("code")
		== "no_target", "nor the caster")
	hidden.is_visible = true
	hidden.position = Vector2i(19, 13)


func _test_approval_keeps_rolls() -> void:
	section("approval keeps the rolls")
	var g := _by_name("Cultist")
	var msg := {"t": "cast", "spell": "hideous-laughter", "slot": 1, "targets": [g.id]}
	var a := _rolled("mira", msg, func(h: Dictionary) -> bool: return not bool(h["saved"]))
	var rng := RandomNumberGenerator.new()
	var same := true
	for seed_n in range(1, 30):
		rng.seed = seed_n
		var ctx := _ctx("mira", rng, true)
		ctx["rolled"] = a
		var again := PlayerSpells.check_cast(ctx, msg)
		same = same and again.get("ok") == true and again["hits"] == a["hits"] and again["text"] == a["text"]
	check(same, "checked again on approval: the same save, never rolled anew")


func _test_guiding_bolt() -> void:
	section("Guiding Bolt: a spell attack")
	var g := _by_name("Cultist")
	g.hp = 30
	g.hp_max = 30
	var a := _rolled("tova", {"t": "cast", "spell": "guiding-bolt", "slot": 1, "targets": [g.id]},
		func(h: Dictionary) -> bool: return bool(h["hit"]) and int(h["damage"]) > 0)
	var h: Dictionary = a["hits"][0]
	check(a.get("ok") == true and bool(h["hit"]) and int(h["damage"]) >= 4 and h["types"] == ["radiant"] and int(h["ac"]) > 0,
		"a hit: %d radiant damage" % int(h.get("damage", 0)))
	check(str(a["text"]).contains("vs AC") and not str(a["public"]).contains("AC"), "the DM sees the AC, the phones do not")
	var r := PlayerSpells.apply_cast(_ctx("tova"), a)
	check(r["ok"] and g.hp == 30 - int(h["damage"]), "the damage lands (%d HP left)" % g.hp)
	var u := PlayerSpells.undo_cast(_ctx("tova"), {"undo": r["undo"], "name": "Tova", "what": ""})
	check(u["ok"] and g.hp == 30 and _used("tova", 1) == 0, "Undo: the HP and the slot are back")
	var miss := _rolled("tova", {"t": "cast", "spell": "guiding-bolt", "slot": 1, "targets": [g.id]},
		func(x: Dictionary) -> bool: return not bool(x["hit"]))
	check(miss.get("ok") == true and int(miss["hits"][0]["damage"]) == 0 and str(miss["public"]).contains("miss"), "a miss: no damage")


func _test_untargeted() -> void:
	section("spells without targets are unchanged")
	var bless := PlayerSpells.check_cast(_ctx("tova"), {"t": "cast", "spell": "bless", "slot": 1})
	check(bless.get("ok") == true and not bless.has("targets") and not bless.has("hits"), "Bless needs no target")
	var fb := PlayerSpells.check_cast(_ctx("mira"), {"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [8, 6]}})
	check(fb.get("ok") == true and not fb.has("targets") and not (fb["area"] as Dictionary).is_empty(), "Fireball: its area, no targets")
	check_eq(PlayerSpells.target_part(db24.spell("hideous-laughter")), {"kind": "save", "range_ft": 30,
		"counts": [1, 2, 3, 4, 5, 6, 7, 8, 9]}, "the phone's sheet: counts per slot level")
	check(PlayerSpells.target_part(db24.spell("fireball")).is_empty(), "none for an area")
