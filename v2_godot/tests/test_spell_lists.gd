extends "res://tests/lib/assertions.gd"

## The Spells editor's rules (SpellLists) in both editions: the lists each class keeps with the table's counts (a Wizard's
## spellbook and its prepared spells from it, known casters, prepared casters, Mystic Arcanum), the 2024 Thaumaturge's
## extra cantrip, Magic Initiate as a spellcasting feat, soft warnings and the record change with its log text.

const Rules := preload("res://tests/test_rules.gd")

var db24: RulesDB
var db14: RulesDB


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	db24 = RulesDB.load_ruleset("srd-5.2.1", "-")
	db14 = RulesDB.load_ruleset("srd-5.1", "-")
	_test_wizard()
	_test_known_and_prepared()
	_test_arcanum_and_extra_cantrip()
	_test_magic_initiate()
	_test_warnings_and_apply()
	finish()


func model(ruleset: String, plan: Array, base: Dictionary = {}, extra: Dictionary = {}) -> CharacterModel:
	return CharacterModel.new(Rules.char_rec(ruleset, plan, base, extra), db24 if ruleset == "srd-5.2.1" else db14)


func part(sec: Dictionary, key: String) -> Dictionary:
	for p: Dictionary in sec["parts"]:
		if p["key"] == key:
			return p
	return {}


func _test_wizard() -> void:
	section("a wizard: cantrips, the spellbook and prepared spells from it")
	var m := model("srd-5.2.1", [["wizard", 5]], {"INT": 16})
	var secs := SpellLists.sections(m)
	check_eq(secs.map(func(s: Dictionary) -> String: return s["id"]), ["wizard"], "one section")
	var w: Dictionary = secs[0]
	check_eq(w["parts"].map(func(p: Dictionary) -> Array: return [p["key"], p["count"], p["at_least"]]),
		[["cantrips", 4, false], ["spellbook", 14, true], ["prepared", 9, false]],
		"2024 wizard 5: 4 cantrips, at least 14 spellbook spells, 9 prepared")
	var book := SpellLists.options(db24, part(w, "spellbook"), {})
	check(book.has("fireball") and not book.has("cone-of-cold") and not book.has("fire-bolt") and not book.has("cure-wounds"),
		"the spellbook takes wizard spells of levels 1-3")
	var prep := SpellLists.options(db24, part(w, "prepared"), {"spellbook": ["shield", "fireball", "fire-bolt"]})
	check_eq(prep, PackedStringArray(["shield", "fireball"]), "prepared spells come from the spellbook (no cantrips)")
	check(SpellLists.prepares_after_long_rest(m) and not SpellLists.prepares_after_long_rest(model("srd-5.1", [["sorcerer", 3]])),
		"a wizard changes its list after a Long Rest, a 2014 sorcerer does not")


func _test_known_and_prepared() -> void:
	section("known and prepared casters")
	var s14: Dictionary = SpellLists.sections(model("srd-5.1", [["sorcerer", 5]], {"CHA": 16}))[0]
	check_eq(s14["parts"].map(func(p: Dictionary) -> Array: return [p["key"], p["count"]]), [["cantrips", 5], ["known", 6]],
		"2014 sorcerer 5: 5 cantrips, 6 known spells")
	var c14: Dictionary = SpellLists.sections(model("srd-5.1", [["cleric", 3]], {"WIS": 16}))[0]
	check_eq(c14["parts"].map(func(p: Dictionary) -> Array: return [p["key"], p["count"]]), [["cantrips", 3], ["prepared", 6]],
		"2014 cleric 3: WIS 3 + level 3 prepared")
	var cure := SpellLists.options(db14, part(c14, "prepared"), {})
	check(cure.has("cure-wounds") and cure.has("spirit-guardians") == false and cure.has("magic-missile") == false,
		"from the cleric list, up to 2nd level")
	var b24: Dictionary = SpellLists.sections(model("srd-5.2.1", [["bard", 10]], {"CHA": 16}))[0]
	check(SpellLists.options(db24, part(b24, "known"), {}).has("fireball") and not SpellLists.options(db24, part(b24, "cantrips"), {})
		.has("fire-bolt"), "2024 bard 10: spells from four lists, cantrips from the bard's")
	check(SpellLists.prepares_after_long_rest(model("srd-5.2.1", [["paladin", 2]])), "a 2024 paladin swaps one after a Long Rest")
	check(SpellLists.sections(model("srd-5.1", [["paladin", 1]])).is_empty(), "a 2014 paladin 1 has no spells to list yet")


func _test_arcanum_and_extra_cantrip() -> void:
	section("Mystic Arcanum; the Thaumaturge's extra cantrip")
	var lock: Dictionary = SpellLists.sections(model("srd-5.2.1", [["warlock", 13]], {"CHA": 16}))[0]
	var arc := part(lock, "arcanum")
	check_eq([arc["count"], arc["exact"]], [2, [6, 7]], "warlock 13: one 6th- and one 7th-level spell")
	var opts := SpellLists.options(db24, arc, {})
	check(opts.has("circle-of-death") and not opts.has("fireball"), "of those levels only")
	var plain := model("srd-5.2.1", [["cleric", 1]], {"WIS": 16})
	var r := Rules.char_rec("srd-5.2.1", [["cleric", 1]], {"WIS": 16})
	r["level_log"][0]["choices"] = {"cleric-divine-order": "thaumaturge"}
	var thaum := CharacterModel.new(r, db24)
	check_eq([plain.spellcasting()[0]["cantrips"], thaum.spellcasting()[0]["cantrips"], thaum.extra_cantrips("cleric")], [3, 4, 1],
		"2024 cleric 1: 3 cantrips, a Thaumaturge 4")
	check_eq(part(SpellLists.sections(thaum)[0], "cantrips")["count"], 4, "the editor asks for 4")


func _test_magic_initiate() -> void:
	section("Magic Initiate (2024 Sage, Acolyte)")
	var f := CharacterBuilder.build("c_mi000001", {"name": "Bram", "class": "fighter", "level": 3, "species": "human",
		"background": "sage", "background_increases": {"INT": 2, "CON": 1},
		"scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 12, "WIS": 10, "CHA": 8}}, db24)
	var m := CharacterModel.new(f, db24)
	var sc := m.spellcasting()
	check(sc.size() == 1 and sc[0]["class"] == "magic-initiate" and sc[0]["feat"] and Array(sc[0]["lists"]) == ["wizard"],
		"a fighter with the Sage's Magic Initiate casts from the wizard list")
	check_eq([sc[0]["ability"], sc[0]["save_dc"], sc[0]["cantrips"], sc[0]["prepared"]], ["INT", 8 + 2 + 2, 2, 1],
		"INT by default: DC 12, 2 cantrips and one 1st-level spell")
	var sec: Dictionary = SpellLists.sections(m)[0]
	check_eq([sec["label"], part(sec, "cantrips")["count"], part(sec, "prepared")["min_level"], part(sec, "prepared")["max_level"]],
		["Magic Initiate", 2, 1, 1],
		"the editor: Magic Initiate, 2 cantrips, a 1st-level spell")
	var picks := SpellLists.current(f, [sec])
	check_eq([picks["magic-initiate"]["list"], picks["magic-initiate"]["ability"]], ["wizard", "INT"], "the list and ability")
	picks["magic-initiate"]["list"] = "cleric"
	picks["magic-initiate"]["ability"] = "WIS"
	picks["magic-initiate"]["cantrips"] = ["guidance", "sacred-flame"]
	picks["magic-initiate"]["prepared"] = ["bless"]
	check(SpellLists.warnings(db24, [sec], picks).is_empty(), "cleric picks fit once the list is the cleric's")
	var out := SpellLists.apply(f, picks)
	var om := CharacterModel.new(out, db24)
	check_eq([om.spellcasting()[0]["ability"], om.spellcasting()[0]["save_dc"], Array(om.spellcasting()[0]["lists"])],
		["WIS", 8 + 2 + 0, ["cleric"]], "saved: WIS, DC 10, the cleric list")
	var ready := SpellMath.ready_spells(om).map(func(r: Dictionary) -> String: return "%s:%s" % [r["id"], r["kind"]])
	check(ready.has("guidance:cantrip") and ready.has("bless:prepared"), "the spells are ready to cast " + str(ready))
	check_eq(SpellMath.casting_for(om, "bless", "magic-initiate")["save_dc"], 10, "cast with the feat's DC")


func _test_warnings_and_apply() -> void:
	section("soft limits and the record change")
	var r := Rules.char_rec("srd-5.1", [["bard", 10]], {"CHA": 16}, {"spells": {"bard": {"cantrips": ["vicious-mockery"],
		"known": ["fireball"]}}})
	var m := CharacterModel.new(r, db14)
	var secs := SpellLists.sections(m)
	var before := SpellLists.current(r, secs)
	var picks := before.duplicate(true)
	check(not Array(SpellLists.warnings(db14, secs, picks, before)).any(func(x: String) -> bool: return x.contains("Fireball")),
		"a Magical Secrets spell the bard already knows is not flagged")
	picks["bard"]["known"] = ["fireball", "magic-missile"]
	var w := Array(SpellLists.warnings(db14, secs, picks, before))
	check(w.any(func(x: String) -> bool: return x.contains("Magic Missile is not on the list")), "a new spell off the list is")
	check(w.any(func(x: String) -> bool: return x.contains("Bard known spells: 2 of 14 chosen")), "short of the table: " + str(w))
	picks["bard"]["cantrips"] = ["vicious-mockery", "minor-illusion", "light", "mage-hand", "message"]
	check(Array(SpellLists.warnings(db14, secs, picks, before)).any(func(x: String) -> bool: return x.contains("5 chosen, 4 allowed")),
		"over the table's count")
	var out := SpellLists.apply(r, {"bard": {"known": ["fireball", "healing-word"]}})
	check_eq(out["spells"]["bard"], {"cantrips": ["vicious-mockery"], "known": ["fireball", "healing-word"]},
		"only the lists given change")
	check_eq(SpellLists.changes_text(db14, r, out), "Bard known spells +Healing Word", "the log text")
	check_eq(SpellLists.changes_text(db14, r, r), "", "nothing changed")
