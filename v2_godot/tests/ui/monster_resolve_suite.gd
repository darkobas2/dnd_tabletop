extends RefCounted

## Resolve on a placed Fireball over monsters made from SRD stat blocks: their save bonuses are known, shown read-only
## and rolled for them; a monster without stat block still waits for a typed bonus.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const FOREST_MAP := "Forest/Witchs Herbgarden - 32x22.jpg"

var t # the test script (assertions.gd)
var S: Node
var hud: TabletopHUD


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	S.end_encounter()
	var base: String = Fixture.build(t, "monster_resolve", false)
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	S.start_encounter(base.path_join("map_library").path_join(FOREST_MAP), Vector2i.ZERO, [], [], true)
	hud = TabletopHUD.new()
	t.root.add_child(hud)
	await t.process_frame
	await _test_resolve()
	hud.queue_free()
	S.end_encounter()
	ConfigManager.base_dir_override = ""


func _test_resolve() -> void:
	t.section("Resolve rolls the saves of SRD monsters")
	var enc: EncounterState = S.encounter
	var db := RulesDB.load_ruleset("srd-5.2.1", "-")
	var dragon := CreatureState.from_dict(MonsterFields.creature_fields(db.monster("young-green-dragon"), "srd-5.2.1"))
	dragon.position = Vector2i(20, 15)
	var goblin := CreatureState.from_dict(MonsterFields.creature_fields(db.monster("goblin-warrior"), "srd-5.2.1"))
	goblin.position = Vector2i(23, 15)
	var stranger := CreatureState.create("Stranger", 12)
	stranger.position = Vector2i(23, 16)
	for c in [dragon, goblin, stranger]:
		enc.add_creature(c)
	var fireball := SpellMath.make_effect(db.spell("fireball"), {"id": "fireball", "ruleset": "srd-5.2.1",
		"name": "Fireball", "level": 3, "base_level": 3, "caster": "", "character": "", "dc": 15, "char_level": 5},
		Vector2(22.5, 16))
	enc.add_effect(fireball)
	hud.spells_ui.open_resolve(fireball.id)
	await t.process_frame
	await t.process_frame
	var d := hud.current_dialog() as ResolveSpellDialog
	var rows := {}
	for row: Dictionary in (d.rows if d != null else []):
		rows[row["id"]] = row
	t.check(rows.has(dragon.id) and rows.has(goblin.id) and rows.has(stranger.id), "all three are inside the Fireball")
	if rows.size() < 3:
		return
	var bonus := func(c: CreatureState) -> LineEdit: return rows[c.id]["bonus"]
	t.check(bonus.call(dragon).text == "+4" and not bonus.call(dragon).editable
		and bonus.call(dragon).tooltip_text.contains("stat block"), "the dragon's DEX save +4 comes from its stat block")
	t.check(bonus.call(goblin).text == "+2" and not (rows[goblin.id]["roll_button"] as Button).disabled,
		"the Goblin Warrior's +2, ready to roll")
	t.check(bonus.call(stranger).text == "" and (rows[stranger.id]["roll_button"] as Button).disabled,
		"a creature without stat block still waits for its bonus")
	var before := enc.log.get_entries().size()
	d.roll_all_saves()
	var saves := enc.log.get_entries().slice(before).filter(func(e: Dictionary) -> bool: return str(e["type"]) == "dice")
	t.check(saves.size() == 2 and str(saves[0]["text"]).contains("1d20+4") and str(saves[1]["text"]).contains("1d20+2"),
		"Roll all: two saves logged, 1d20+4 and 1d20+2")
	var total := int((rows[goblin.id]["roll"] as SpinBox).value)
	t.check(total >= 3 and total <= 22 and (rows[goblin.id]["saved"] as CheckButton).button_pressed == (total >= 15),
		"the goblin's save %d against DC 15" % total)
	d.hide()
	enc.remove_effect(fireball.id)
