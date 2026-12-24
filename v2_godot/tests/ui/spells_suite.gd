extends RefCounted

## The token menu's Cast a spell… (a character's ready spells, any SRD spell for a monster), the cast dialog (slots,
## upcasting, warnings, the targets of a spell aimed at creatures rolled and applied on Cast), placing the area (2D tool), Resolve on a placed spell, the Concentration panel after damage, the
## level-up wizard from the sheet (class, hit points rolled and logged, choices, spells, review, take, undo) for a 2024
## wizard, a 2014 fighter's ASI and a multiclass with a warning, and the wizard in the launcher.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const FOREST_MAP := "Forest/Witchs Herbgarden - 32x22.jpg"

var t # the test script (assertions.gd)
var S: Node
var base := ""
var lib := ""
var hud: TabletopHUD
var enc: EncounterState
## "mira" (2024 wizard 5), "bram" (2014 fighter 3), "vex" (2024 warlock 5) -> character id
var ids := {}
var placed: Array = []


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	_setup()
	hud = TabletopHUD.new()
	t.root.add_child(hud)
	hud.place_map_effect_requested.connect(func(e: MapEffect, aim: bool) -> void: placed.append([e, aim]))
	await _frames(3)
	await _test_token_menu()
	await _test_cast_dialog()
	await _test_cast_targets()
	await _test_buff_cast()
	await _test_resolve()
	await _test_resolve_rules()
	await _test_concentration_panel()
	await _test_level_up_wizard()
	await _test_level_up_choices()
	await _test_multiclass()
	await _test_level_up_adopted()
	await _test_highest_level()
	S.end_encounter()
	await _test_launcher()
	hud.queue_free()
	ConfigManager.base_dir_override = ""


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _setup() -> void:
	S.end_encounter()
	base = Fixture.build(t, "spells_ui", false)
	lib = base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	var cfg: Dictionary = JsonCodec.parse(t.read_text(lib.path_join("Forest/config.json")))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	cfg["effects"] = []
	ConfigManager.write_json_atomic(lib.path_join("Forest/config.json"), cfg)
	var db24 := RulesDB.load_ruleset("srd-5.2.1")
	var db14 := RulesDB.load_ruleset("srd-5.1")
	var mira := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "sprite": "Elf_Cleric2.png",
		"species": "elf", "lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1},
		"class": "wizard", "subclass": "evoker", "level": 5,
		"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, db24)
	mira["spells"] = {"wizard": {"cantrips": ["fire-bolt", "light", "mage-hand"], "spellbook": ["magic-missile", "shield",
		"burning-hands", "web", "fireball", "counterspell", "misty-step", "sleep"],
		"prepared": ["magic-missile", "shield", "burning-hands", "web", "fireball", "counterspell"]}}
	ids["mira"] = _create(mira)
	ids["bram"] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": "Bram", "sprite": "Artificer.png",
		"species": "dwarf", "lineage": "hill-dwarf", "background": "acolyte", "class": "fighter", "subclass": "champion",
		"level": 3, "scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, db14))
	var vex := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Vex", "sprite": "Elf_Cleric3.png",
		"species": "tiefling", "background": "criminal", "background_increases": {"CHA": 2, "DEX": 1}, "class": "warlock",
		"subclass": "fiend-patron", "level": 5, "scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 12, "WIS": 10, "CHA": 15}}, db24)
	vex["spells"] = {"warlock": {"cantrips": ["eldritch-blast"], "known": ["hex", "hold-person", "counterspell"]}}
	ids["vex"] = _create(vex)
	S.start_encounter(lib.path_join(FOREST_MAP), Vector2i.ZERO, [], [], true)
	S.resolve_character_edits(false)
	enc = S.encounter
	t.check(enc != null and S.characters.links.size() == 3 and enc.effects.is_empty(), "fixture: the Forest with three characters linked")


func _create(rec: Dictionary) -> String:
	rec["state"]["updated"] = CharacterStore.now_iso()
	return str(CharacterStore.create(rec).get("id", ""))


func _pc(key: String) -> CreatureState:
	return S.characters.creature_for(ids[key])


func _rec(key: String) -> Dictionary:
	return CharacterStore.load_record(ids[key])["data"]


func _by_name(n: String) -> CreatureState:
	for c in enc.creatures:
		if c.name == n:
			return c
	return null


func _last_log() -> String:
	var e: Array = enc.log.get_entries()
	return str(e[-1]["text"]) if not e.is_empty() else ""


func _logs_with(text: String) -> int:
	return enc.log.get_entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(text)).size()


static func _index(m: PopupMenu, text: String) -> int:
	for i in m.item_count:
		if m.get_item_text(i).contains(text):
			return i
	return -1


func _menu_item(creature_id: String, text: String) -> int:
	hud.open_token_menu(creature_id, Vector2(300, 300))
	await _frames(1)
	var i := _index(hud._menu, text)
	var id := hud._menu.get_item_id(i) if i >= 0 else -1
	return id


func _press(id: int) -> void:
	hud._menu.id_pressed.emit(id)
	hud._menu.hide()
	await _frames(2)


func _test_token_menu() -> void:
	t.section("token menu: Cast a spell… and End concentration")
	var mira := _pc("mira")
	var cast_id: int = await _menu_item(mira.id, "Cast a spell…")
	t.check(cast_id == TabletopHUD.TM_CAST, "a character's menu offers Cast a spell…")
	t.check(_index(hud._menu, "▲ Level up…") >= 0, "…and Level up…")
	hud._menu.hide()
	await _press(await _menu_item(mira.id, "▲ Level up…"))
	t.check(hud.current_dialog() is LevelUpDialog and (hud.current_dialog() as LevelUpDialog).character_id == ids["mira"],
		"which opens the wizard for her")
	hud.current_dialog().hide()
	await _frames(2)
	var cultist := _by_name("Cultist")
	t.check(await _menu_item(cultist.id, "Cast a spell…") == TabletopHUD.TM_CAST, "…so does a monster's")
	t.check(_index(hud._menu, "End concentration") < 0, "no End concentration while it does not concentrate")
	hud._menu.hide()
	var bram := _pc("bram")
	t.check(bram.has_condition("Concentrating"), "Bram's creature concentrates (the fixture's Artificer)")
	var end_id: int = await _menu_item(bram.id, "End concentration")
	t.check(end_id == TabletopHUD.TM_END_CONCENTRATION, "End concentration on a concentrating creature")
	await _press(end_id)
	t.check(not bram.has_condition("Concentrating") and _logs_with("Bram ends concentration") == 1, "…ends it (logged)")


func _test_cast_dialog() -> void:
	t.section("the cast dialog")
	var mira := _pc("mira")
	await _press(await _menu_item(mira.id, "Cast a spell…"))
	var d := hud.current_dialog() as CastSpellDialog
	t.check(d != null and not d.is_free() and d.character_id == ids["mira"] and d.header.text.contains("DC 14"), "Mira's spells, DC 14")
	var names := []
	for it in d.tree.get_root().get_children():
		names.append(it.get_text(0))
	t.check(names.has("Fire Bolt") and names.has("Fireball") and names.has("Misty Step") and not names.has("Cure Wounds"),
		"cantrips, prepared spells and the spellbook (%d rows)" % names.size())
	d.ready_only.button_pressed = false
	t.check(d.tree.get_root().get_child_count() > names.size(), "…every Wizard spell up to 3rd level with Ready only off")
	d.ready_only.button_pressed = true
	d.select_spell("fireball")
	t.check(d.option.get("kind") == "slot" and d.option.get("level") == 3, "the lowest slot that is left is picked")
	t.check(d.effect_label.text.contains("8d6 fire") and d.effect_label.text.contains("DEX save DC 14, half on a success")
		and d.effect_label.text.contains("place it on the map"), "what it does: %s" % d.effect_label.text)
	d.select_spell("magic-missile")
	d.select_option("slot", 3)
	t.check(d.option.get("level") == 3 and d.effect_label.text.begins_with("3rd level"), "upcast Magic Missile with a 3rd-level slot")
	d.select_spell("misty-step")
	t.check(d.warn_label.text.contains("not marked as ready"), "a spellbook spell that is not prepared warns")
	d.select_spell("fireball")
	placed.clear()
	d.cast()
	await _frames(2)
	t.check(not is_instance_valid(d) and _rec("mira")["state"]["slots_used"] == [0, 0, 1, 0, 0, 0, 0, 0, 0],
		"cast: the dialog closes, the 3rd-level slot is spent")
	t.check(placed.size() == 1 and (placed[0][0] as MapEffect).name == "Fireball" and placed[0][1] == false,
		"the Fireball goes to the placement tool (follows the mouse)")
	t.check(_last_log() == "Mira casts Fireball (3rd level)", "logged")
	await _press(await _menu_item(mira.id, "Cast a spell…"))
	d = hud.current_dialog() as CastSpellDialog
	d.select_spell("burning-hands")
	placed.clear()
	d.cast()
	await _frames(2)
	t.check(placed.size() == 1 and placed[0][1] == true and (placed[0][0] as MapEffect).shape == "cone",
		"Burning Hands (Self): a cone aimed from Mira")
	var cultist := _by_name("Cultist")
	await _press(await _menu_item(cultist.id, "Cast a spell…"))
	d = hud.current_dialog() as CastSpellDialog
	t.check(d != null and d.is_free() and d.free_row.visible and not d.ready_only.visible, "a monster casts any SRD spell")
	d.select_spell("spirit-guardians")
	d.free_level.value = 4
	d.free_dc.value = 15
	t.check(d.effect_label.text.contains("4d8") and d.effect_label.text.contains("DC 15"), "4th level: 4d8, the DM's DC 15")
	placed.clear()
	d.cast()
	await _frames(2)
	var sg: MapEffect = null
	for e in enc.effects:
		if e.shape == MapEffect.EMANATION:
			sg = e
	t.check(sg != null and sg.anchor_id == cultist.id and placed.is_empty() and cultist.has_condition("Concentrating"),
		"an emanation is placed around the Cultist at once; it concentrates")
	S.spells.end_concentration(cultist.id)
	t.check(enc.get_effect(sg.id) == null, "its end takes the area away")


func _test_cast_targets() -> void:
	t.section("the cast dialog: a spell aimed at creatures")
	var cultist := _by_name("Cultist")
	var rat := _by_name("Giant Rat")
	await _press(await _menu_item(cultist.id, "Cast a spell…"))
	var d := hud.current_dialog() as CastSpellDialog
	d.select_spell("fireball")
	t.check(not d.targets_caption.visible, "an area spell lists no targets")
	d.select_spell("hideous-laughter")
	d.free_level.value = 1
	t.check(d.targets_caption.visible and d.targets_caption.text.contains("up to 1 creature within 30 ft")
		and d.targets_box.get_child_count() >= 2 and d.warn_label.text.contains("no target picked"),
		"Hideous Laughter lists the creatures on the map: %s" % d.targets_caption.text)
	d.select_targets(PackedStringArray([rat.id, _by_name("Beholder").id]))
	t.check(d.warn_label.text.contains("targets 1 creature at this level; 2 picked"), "too many only warns")
	d.select_targets(PackedStringArray([rat.id]))
	var r := d.cast()
	await _frames(2)
	var res: Dictionary = r.get("targets", {})
	var h: Dictionary = (res.get("hits", [{}]) as Array)[0]
	t.check(h.get("id") == rat.id and h.get("dc") == 13 and _logs_with("Cultist: Hideous Laughter: Giant Rat") == 1,
		"rolled against the DM's DC 13 and logged: %s" % res.get("text", ""))
	var failed := not bool(h.get("saved", true))
	t.check(rat.has_condition("Prone") == failed and rat.has_condition("Incapacitated") == failed,
		"a failed save lands Prone and Incapacitated, a made one nothing (%s)" % ("failed" if failed else "saved"))
	enc.set_condition(rat.id, "Prone", false)
	enc.set_condition(rat.id, "Incapacitated", false)
	S.spells.end_concentration(cultist.id)


func _test_resolve() -> void:
	t.section("Resolve on a placed spell")
	var rat := _by_name("Giant Rat")
	var beholder := _by_name("Beholder")
	beholder.position = rat.position + Vector2i(2, 0)
	var r: Dictionary = S.spells.cast({"character_id": ids["mira"], "spell": "fireball", "option": {"kind": "slot", "level": 3}})
	var e: MapEffect = r["effect"]
	e.set_center(Vector2(rat.position) + Vector2(1.5, 0.5))
	enc.add_effect(e)
	hud.open_effect_menu(e.id, Vector2(300, 300))
	await _frames(1)
	var i := _index(hud._menu, "Resolve Fireball…")
	t.check(i >= 0, "the area's menu offers Resolve Fireball…")
	hud._menu.id_pressed.emit(TabletopHUD.EM_RESOLVE)
	hud._menu.hide()
	await _frames(2)
	var d := hud.current_dialog() as ResolveSpellDialog
	t.check(d != null and d.header.text.contains("cast at 3rd level by Mira") and int(d.dc_spin.value) == 14
		and d.expr_edit.text == "8d6", "Fireball at 3rd level: DC 14, 8d6")
	var by_id := {}
	for row in d.rows:
		by_id[row["id"]] = row
	t.check(by_id.has(rat.id) and by_id.has(beholder.id), "the Giant Rat and the Beholder are inside")
	t.check((by_id[rat.id]["bonus"] as LineEdit).text == "" and (by_id[rat.id]["roll_button"] as Button).disabled,
		"a monster's save bonus is unknown: no roll until it is typed")
	(by_id[rat.id]["bonus"] as LineEdit).text = "+1"
	(by_id[rat.id]["bonus"] as LineEdit).text_changed.emit("+1")
	t.check(not (by_id[rat.id]["roll_button"] as Button).disabled, "…typed: it can roll")
	var rolled := d.roll_damage()
	t.check(rolled >= 8 and rolled <= 48 and _logs_with("Fireball (Mira): 8d6 = %d" % rolled) == 1, "one damage roll, logged")
	d.total_spin.value = 9
	(by_id[rat.id]["saved"] as CheckButton).button_pressed = true
	t.check((by_id[rat.id]["result"] as Label).text == "4 damage" and (by_id[beholder.id]["result"] as Label).text == "9 damage",
		"half on a success (rounded down), full on a failure")
	var hp_rat := rat.hp
	var hp_beholder := beholder.hp
	hud.accept_dialog()
	await _frames(2)
	t.check(rat.hp == hp_rat - 4 and beholder.hp == maxi(0, hp_beholder - 9), "applied through EncounterState.damage")
	var summary := enc.log.get_entries().filter(func(x: Dictionary) -> bool: return str(x["type"]) == "spell")[-1]["text"] as String
	t.check(summary.begins_with("Fireball (3rd level): 9 fire damage, DEX DC 14 — ") and summary.contains("Giant Rat saved (4)")
		and summary.contains("Beholder failed (9)"), "the summary line: %s" % summary)
	t.check(enc.get_effect(e.id) == null, "the instantaneous area is removed afterwards")
	t.check(hud.spells_ui.typed_bonuses.get(rat.id) == 1, "the typed bonus is kept for the next resolve")
	var preset := AreaEffectsCatalog.make("Fireball", Vector2(10, 10))
	enc.add_effect(preset)
	t.check(HudSpells.is_spell(preset), "a V1 preset named like an SRD spell can be resolved too")
	var lava := AreaEffectsCatalog.make("Lava", Vector2(4, 4))
	enc.add_effect(lava)
	hud.open_effect_menu(lava.id, Vector2(300, 300))
	await _frames(1)
	t.check(_index(hud._menu, "Resolve") < 0, "…a hazard is not")
	hud._menu.hide()
	enc.remove_effect(lava.id)
	enc.remove_effect(preset.id)


func _resolve_dialog(e: MapEffect) -> ResolveSpellDialog:
	hud.spells_ui.open_resolve(e.id)
	await _frames(2)
	return hud.current_dialog() as ResolveSpellDialog


func _test_resolve_rules() -> void:
	t.section("Resolve: no pool as damage, attack rolls unticked, the caster's side spared")
	var rat := _by_name("Giant Rat")
	var db14 := RulesDB.load_ruleset("srd-5.1")
	var sleep := SpellMath.make_effect(db14.spell("sleep"), {"id": "sleep", "ruleset": "srd-5.1", "name": "Sleep", "level": 1,
		"base_level": 1, "caster": "", "character": "", "dc": 13, "char_level": 5}, Vector2(rat.position) + Vector2(0.5, 0.5))
	enc.add_effect(sleep)
	var d := await _resolve_dialog(sleep)
	var hp := rat.hp
	t.check(d != null and d.expr_edit.text == "" and int(d.total_spin.value) == 0 and d.get_ok_button().text == "Apply"
		and d.rolls_box.get_child(0) is Label and (d.rolls_box.get_child(0) as Label).text.begins_with("Hit points affected: 5d8"),
		"2014 Sleep: its 5d8 pool is shown, not rolled as damage; the button applies no damage")
	hud.accept_dialog()
	await _frames(2)
	t.check(rat.hp == hp, "…so nobody is hurt")
	enc.remove_effect(sleep.id)
	var db24 := RulesDB.load_ruleset("srd-5.2.1")
	var knife := SpellMath.make_effect(db24.spell("ice-knife"), {"id": "ice-knife", "ruleset": "srd-5.2.1", "name": "Ice Knife",
		"level": 1, "base_level": 1, "caster": "", "character": "", "dc": 13, "char_level": 5}, Vector2(rat.position) + Vector2(0.5, 0.5))
	enc.add_effect(knife)
	d = await _resolve_dialog(knife)
	t.check(d.expr_edit.text == "2d6", "Ice Knife: the burst's 2d6 cold for everyone; the hit's 1d10 is not ticked")
	d.hide()
	await _frames(2)
	enc.remove_effect(knife.id)
	var vex := _pc("vex")
	var mira := _pc("mira")
	var r: Dictionary = S.spells.cast({"character_id": ids["vex"], "spell": "spirit-guardians", "option": {"kind": "pact", "level": 3}})
	var sg: MapEffect = r["effect"]
	mira.position = vex.position + Vector2i(1, 0)
	rat.position = vex.position + Vector2i(0, 1)
	d = await _resolve_dialog(sg)
	var ticked := {}
	for row in d.rows:
		ticked[row["id"]] = (row["check"] as CheckBox).button_pressed
	t.check(ticked.get(mira.id) == false and ticked.get(rat.id) == true,
		"Spirit Guardians: Vex's ally Mira starts unticked (the caster designates her), the rat ticked")
	d.hide()
	await _frames(2)
	S.spells.end_concentration(vex.id)


func _test_concentration_panel() -> void:
	t.section("the Concentration panel after damage")
	var mira := _pc("mira")
	var r: Dictionary = S.spells.cast({"character_id": ids["mira"], "spell": "web", "option": {"kind": "slot", "level": 2}})
	enc.add_effect(r["effect"])
	var panel := hud.spells_ui.concentration
	hud.open_hp_dialog([mira.id], &"damage")
	await _frames(1)
	var hp_d := hud.current_dialog() as HpDialog
	hp_d.amount_edit.text = "12"
	hud.accept_dialog()
	await _frames(3)
	t.check(panel.visible and panel.rows.size() == 1 and int(panel.rows[0]["info"]["dc"]) == 10
		and str(panel.rows[0]["info"]["spell"]) == "Web", "12 damage: the panel asks for a DC 10 save for Web")
	t.check(not hud.has_open_dialog() and not hud.is_text_input_focused(), "the table stays usable while it waits")
	t.check(not (panel.rows[0]["roll_button"] as Button).disabled, "Mira's CON save bonus is known: it can roll")
	var total := panel.roll(panel.rows[0])
	t.check(total > 0 and _logs_with("Mira: 1d20+2 = %d" % total) == 1, "rolled and logged (%d)" % total)
	t.check(mira.has_condition("Concentrating") == (total >= 10), "the result decides")
	if mira.has_condition("Concentrating"):
		S.spells.end_concentration(mira.id)
	await _frames(2)
	t.check(not panel.visible, "the panel goes once every check is answered")
	var cultist := _by_name("Cultist")
	enc.set_condition(cultist.id, "Concentrating", true)
	enc.damage(cultist.id, 2)
	await _frames(1)
	t.check(panel.visible and (panel.rows[0]["roll_button"] as Button).disabled, "a monster's bonus is unknown: tick the result")
	panel.decide(panel.rows[0], false)
	t.check(not cultist.has_condition("Concentrating") and _logs_with("Cultist loses concentration (DC 10)") == 1, "✗ Lost ends it")
	await _frames(2)
	enc.set_condition(cultist.id, "Concentrating", true)
	enc.damage(cultist.id, 1)
	await _frames(1)
	panel.dismiss()
	t.check(not panel.visible and cultist.has_condition("Concentrating"), "closing the panel keeps the Concentration")


func _test_level_up_wizard() -> void:
	t.section("the level-up wizard from the sheet: a 2024 wizard 5 -> 6")
	var mira := _pc("mira")
	var max_before := mira.hp_max
	hud.open_character_sheet(ids["mira"])
	await _frames(2)
	var sheet := hud.current_dialog() as CharacterSheetDialog
	t.check(sheet != null and sheet.level_up_button.visible and not sheet.undo_button.visible, "the sheet offers Level up…, no undo yet")
	var d := sheet.open_level_up()
	await _frames(2)
	t.check(d != null and d.visible and d.class_id == "wizard" and d.steps() == PackedStringArray(["class", "hp", "features", "spells", "review"]),
		"opens on the wizard; five steps")
	t.check(d.class_tree.get_root().get_child(0).get_text(0) == "Wizard" and d.avail_label.text.contains("No level"),
		"own class first; no level available yet (milestone) is said, not blocked")
	d.go(1)
	t.check(d.step == "hp" and d.hp_fixed_button.text.contains("+6"), "hit points: fixed +6 (4 + CON 2)")
	d.set_hp("roll")
	var die := int(d.hp.get("die", 0))
	t.check(d.hp["method"] == "roll" and die >= 1 and die <= 6 and _last_log() == "Mira: 1d6 = %d" % die, "rolled 1d6 at the table: logged")
	d.set_hp("roll", 5)
	t.check(d.hp == {"method": "manual", "die": 5}, "a real die's value can be typed instead")
	d.go(1)
	t.check(d.step == "features" and d.features_text.get_parsed_text().contains("Sculpt Spells"), "features: Sculpt Spells")
	d.go(1)
	var book: SpellPicker = d.pickers.get("spellbook")
	t.check(d.step == "spells" and book != null and book.count == 2 and d.pickers.has("prepared"), "spells: two for the spellbook, the prepared list")
	book.set_chosen(PackedStringArray(["haste", "fly"]))
	var prep: SpellPicker = d.pickers["prepared"]
	t.check("haste" in prep._ids, "the new spellbook spells can be prepared at once")
	d.go(1)
	t.check(d.step == "review" and d.review_text.get_parsed_text().contains("Spellbook Haste, Fly")
		and d.warnings_label.text.contains("no level is available"), "review: the picks, and the warning")
	d.confirmed.emit()
	await _frames(2)
	var rec := _rec("mira")
	var m := CharacterModel.new(rec)
	t.check(m.total_level() == 6 and Array(rec["spells"]["wizard"]["spellbook"]).has("haste") and rec["level_log"][-1]["hp"] == {"method": "manual", "die": 5},
		"level 6 in the file, the spells, the HP die in the log")
	t.check(mira.hp_max == max_before + 7 and mira.character_sheet["level"] == 6, "the creature follows: +7 max HP, V1 mirror level 6")
	t.check(_logs_with("Mira reaches level 6 (Wizard 6): +7 HP (rolled 5); Spellbook Haste, Fly") == 1, "one log line")
	await _frames(1)
	t.check(sheet.undo_button.visible and sheet.undo_button.text == "↶ Undo level 6", "the sheet offers the undo")
	var ask := sheet.confirm_undo_level()
	ask.get_ok_button().pressed.emit()
	await _frames(2)
	t.check(CharacterModel.new(_rec("mira")).total_level() == 5 and mira.hp_max == max_before and mira.character_sheet["level"] == 5,
		"undo: level 5 again, the creature too")
	t.check(_last_log() == "Mira's level 6 is undone (Wizard)", "logged")
	sheet.hide()
	await _frames(2)


func _test_level_up_choices() -> void:
	t.section("choices: a 2014 fighter's ASI")
	var bram := _pc("bram")
	var d: LevelUpDialog = hud.spells_ui.open_level_up(ids["bram"])
	await _frames(1)
	t.check(d != null and d.steps() == PackedStringArray(["class", "hp", "features", "review"]), "a fighter has no spells step")
	d.go(1)
	t.check(d.hp_fixed_button.text.begins_with("Fixed: +10") and d.hp_fixed_button.text.contains("CON 3 + 1"),
		"a hill dwarf's +1 per level is in the numbers: %s" % d.hp_fixed_button.text.replace("\n", " "))
	d.go(1)
	var asi: Dictionary = d.choices_ui.widgets.get("asi", {})
	t.check(not asi.is_empty(), "the ASI widget")
	(asi["first"] as OptionButton).select(0)
	(asi["first"] as OptionButton).item_selected.emit(0)
	t.check(d.picks.get("asi") == {"STR": 2}, "+2 Strength")
	(asi["mode"] as OptionButton).select(1)
	(asi["mode"] as OptionButton).item_selected.emit(1)
	(asi["second"] as OptionButton).select(2)
	(asi["second"] as OptionButton).item_selected.emit(2)
	t.check(d.picks.get("asi") == {"STR": 1, "CON": 1}, "or +1 Strength, +1 Constitution")
	d.go(1)
	d.take()
	await _frames(1)
	var m := CharacterModel.new(_rec("bram"))
	t.check(m.class_level("fighter") == 4 and m.ability_score("STR") == 16 and m.ability_score("CON") == 17
		and bram.character_sheet["ability_scores"]["STR"] == 16, "fighter 4, STR 16, CON 17 (hill dwarf), the mirror follows")


func _test_multiclass() -> void:
	t.section("multiclassing: a warning, never a block")
	var d: LevelUpDialog = hud.spells_ui.open_level_up(ids["vex"])
	await _frames(1)
	d.select_class("wizard")
	t.check(d.the_plan["new_class"] and str(d.the_plan["warnings"]).contains("wizard needs INT 13"), "Vex's INT 12 is too low for Wizard")
	t.check(d.steps().has("spells"), "a first wizard level brings cantrips and the spellbook")
	d.go(1)
	d.go(1)
	d.go(1)
	var cantrips: SpellPicker = d.pickers.get("cantrips")
	t.check(cantrips != null and cantrips.count == 3, "three wizard cantrips")
	cantrips.set_chosen(PackedStringArray(["fire-bolt", "light", "mage-hand"]))
	d.go(1)
	t.check(d.warnings_label.text.contains("multiclass prerequisites not met"), "the review repeats the warning")
	d.take()
	await _frames(1)
	var m := CharacterModel.new(_rec("vex"))
	t.check(m.class_levels() == {"warlock": 5, "wizard": 1} and Array(_rec("vex")["spells"]["wizard"]["cantrips"]).size() == 3,
		"taken anyway: warlock 5 / wizard 1 with three cantrips")


func _test_level_up_adopted() -> void:
	t.section("the level-up wizard on an adopted party character (entered max HP)")
	var db := RulesDB.load_ruleset("srd-5.2.1")
	var id := _create(CharacterRecord.from_party_row(CharacterStore.new_id(), "Human_Fighter.png",
		{"name": "Bran", "level": 3, "hp": 28, "ac": 16}, db))
	var d: LevelUpDialog = hud.spells_ui.open_level_up(id)
	await _frames(1)
	d.go(1)
	t.check(d.step == "hp" and d.hp_fixed_button.text.contains("+6") and d.hp_info.text.begins_with("Max HP 28 → 34 (+6)")
		and d.hp_info.text.contains("The entered maximum and the current HP rise"), "hit points: 28 → 34, the entered maximum too")
	t.check(d.summary_line().contains("+6 HP (fixed)"), "the log line says +6")
	d.go(3)
	t.check(d.step == "review" and d.review_text.get_parsed_text().contains("34 (+6, fixed)"), "the review: 34 (+6)")
	d.take()
	await _frames(1)
	var rec: Dictionary = CharacterStore.load_record(id)["data"]
	t.check(CharacterModel.new(rec).hp_max() == 34 and int(rec["state"]["hp"]) == 34 and int(LevelUp.last(rec)["hp_gain"]) == 6,
		"taken: max HP 34, HP 34")
	var sorc := _create(CharacterRecord.from_party_row(CharacterStore.new_id(), "Human_Sorcerer.png",
		{"name": "Sel", "level": 5, "hp": 30, "ac": 12}, db))
	var w: LevelUpDialog = hud.spells_ui.open_level_up(sorc)
	await _frames(1)
	var fill: Array = (w.the_plan["choices"] as Array).filter(func(c: Dictionary) -> bool: return c.get("fill", false))
	t.check(fill.size() == 2 and w.steps().has("spells"), "a 2024 sorcerer adopted at 5: its 5 cantrips and 9 spells can be recorded")
	w.go(3)
	var titles := PackedStringArray()
	for c: Dictionary in fill:
		titles.append(w.spells_ui.title_of(c))
	t.check(titles[0].begins_with("Not recorded yet: 5 cantrips") and titles[1].begins_with("Not recorded yet: 9 known spells"),
		"titled as such: %s" % "; ".join(titles))
	w.hide()
	await _frames(1)


func _test_highest_level() -> void:
	t.section("no level beyond 20")
	S.characters.edit(ids["bram"], func(r: Dictionary) -> Dictionary:
		var out := r.duplicate(true)
		var entries: Array = []
		for i in 20:
			entries.append({"n": i + 1, "class": "fighter", "hp": {"method": "fixed"}})
		out["level_log"] = entries
		return out)
	var bram := _pc("bram")
	var id := await _menu_item(bram.id, "Level up")
	var at := _index(hud._menu, "Level up")
	t.check(id >= 0 and hud._menu.is_item_disabled(at) and hud._menu.get_item_tooltip(at).contains("highest level"),
		"the token menu's Level up… is disabled at 20")
	hud._menu.hide()
	t.check(hud.spells_ui.open_level_up(ids["bram"]) == null, "the wizard does not open")
	var d := LevelUpDialog.new()
	t.check(not d.open_for(ids["bram"], S.characters) and d.last_error.contains("highest level"), "…and says why")
	d.free()


func _test_launcher() -> void:
	t.section("away from a table: the launcher's sheet")
	var d := CharacterSheetDialog.new()
	t.check(d.open_for(ids["mira"], S.characters), "the sheet opens in the launcher")
	t.root.add_child(d)
	d.popup_centered()
	await _frames(2)
	var w := d.open_level_up()
	t.check(w != null, "Level up… works there too")
	w.go(3)
	w.take()
	await _frames(1)
	t.check(CharacterModel.new(_rec("mira")).total_level() == 6 and LevelUp.can_undo(_rec("mira")), "written to the file only")
	var cast := d.open_cast()
	cast.select_spell("fireball")
	var r := cast.cast()
	t.check(r.get("ok", false) and r.get("effect") != null and _rec("mira")["state"]["slots_used"][2] >= 1,
		"casting there spends the slot (no map to place it on)")
	d.hide()
	await _frames(2)


## A buff spell's cast asks who it lands on (BuffTargetsDialog); the token menu lists and takes off buffs.
func _test_buff_cast() -> void:
	t.section("a buff spell asks who it lands on")
	var enc: EncounterState = S.encounter
	var cleric := CreatureState.create("Buff Cleric", 20)
	cleric.is_player = true
	cleric.position = Vector2i(4, 4)
	enc.add_creature(cleric)
	hud.spells_ui.on_cast_done({"ok": true, "buff": true, "effect": null, "info": {"id": "bless", "name": "Bless", "caster": cleric.id,
		"caster_name": cleric.name, "cast_id": "x1", "concentration": true}})
	await t.process_frame
	var d := hud.current_dialog() as BuffTargetsDialog
	t.check(d != null and d.visible and cleric.id in d.chosen(), "Bless: the dialog, the cleric ticked")
	if d == null:
		return
	d.get_ok_button().pressed.emit()
	await t.process_frame
	t.check(Buffs.names(cleric) == "Bless", "applied")
	var menu := HudMenus.buff_menu(cleric)
	t.check(menu.get_item_text(0) == "✕ Remove Bless", "the token menu's ✨ Buffs takes it off")
	menu.id_pressed.emit(0)
	t.check(Buffs.list(cleric).is_empty(), "removed")
	menu.free()
	enc.remove_creature(cleric.id)
