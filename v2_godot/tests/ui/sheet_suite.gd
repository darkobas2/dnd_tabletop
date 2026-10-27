extends RefCounted

## The character sheet (header, tiles, slot / pact / Hit Point Dice / resource / Exhaustion pips, skills, saves, scores,
## entered numbers, notes, HP and conditions at the table, away from it, read only), how the HUD opens it (token menu,
## initiative row), the ⋯ menu's Short / Long Rest and XP award dialogs (rolled and typed dice, the 0 HP override,
## the split, milestones, End combat), the new-character picker and the launcher's Characters tab.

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


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	_setup()
	hud = TabletopHUD.new()
	t.root.add_child(hud)
	await _frames(3)
	await _test_menus()
	await _test_sheet_caster()
	await _test_spells_editor()
	await _test_sheet_martial()
	await _test_sheet_texts_and_hp()
	await _test_sheet_away_and_read_only()
	await _test_short_rest()
	await _test_short_rest_extras()
	await _test_long_rest()
	await _test_xp_award()
	await _test_new_character()
	await _test_closing_with_the_table()
	S.end_encounter()
	await _test_launcher()
	ConfigManager.base_dir_override = ""


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _setup() -> void:
	S.end_encounter()
	base = Fixture.build(t, "sheet_ui", false)
	lib = base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	var cfg: Dictionary = JsonCodec.parse(t.read_text(lib.path_join("Forest/config.json")))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	ConfigManager.write_json_atomic(lib.path_join("Forest/config.json"), cfg)
	var db24 := RulesDB.load_ruleset("srd-5.2.1")
	var db14 := RulesDB.load_ruleset("srd-5.1")
	ids["mira"] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "sprite": "Elf_Cleric2.png",
		"species": "elf", "lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1},
		"class": "wizard", "subclass": "evoker", "level": 5,
		"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, db24))
	ids["bram"] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": "Bram", "sprite": "Artificer.png",
		"species": "dwarf", "lineage": "hill-dwarf", "background": "acolyte", "class": "fighter", "subclass": "champion",
		"level": 3, "scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, db14))
	ids["vex"] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": "Vex", "sprite": "Elf_Cleric3.png",
		"species": "tiefling", "background": "criminal", "background_increases": {"CHA": 2, "DEX": 1}, "class": "warlock",
		"subclass": "fiend-patron", "level": 5, "scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 12, "WIS": 10, "CHA": 15}}, db24))
	S.start_encounter(lib.path_join(FOREST_MAP), Vector2i.ZERO, [], [], true)
	S.resolve_character_edits(false)
	enc = S.encounter
	t.check(enc != null and S.characters.links.size() == 3, "fixture: the Forest with three characters linked")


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


func _dialog() -> Window:
	return hud._dialog if hud.has_open_dialog() else null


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


## The pip row of the spells tab's slot row [param key] ("slot_1", "pact", "arcanum_6").
static func _slot_pips(d: CharacterSheetDialog, key: String) -> PipRow:
	for row in d.spells_tab.slots_box.get_children():
		if row.has_meta("key") and str(row.get_meta("key")) == key and not row.is_queued_for_deletion():
			return row.get_node("Pips") as PipRow
	return null


static func _resource_row(d: CharacterSheetDialog, rid: String) -> Node:
	for row in d.combat_tab.resources_box.get_children():
		if row.has_meta("resource") and str(row.get_meta("resource")) == rid and not row.is_queued_for_deletion():
			return row
	return null


static func _dice_pips(d: CharacterSheetDialog, die: String) -> PipRow:
	for row in d.combat_tab.dice_box.get_children():
		if row.has_meta("die") and str(row.get_meta("die")) == die and not row.is_queued_for_deletion():
			return row.get_node_or_null("Pips") as PipRow
	return null


func _open_sheet(key: String) -> CharacterSheetDialog:
	hud.open_character_sheet(ids[key])
	await _frames(2)
	return _dialog() as CharacterSheetDialog


func _test_menus() -> void:
	t.section("opening the sheet: token menu, initiative row; the ⋯ menu's party entries")
	var mira := _pc("mira")
	hud.open_token_menu(mira.id, Vector2(300, 300))
	await _frames(1)
	var m: PopupMenu = hud._menu
	var i := _index(m, "Character sheet…")
	t.check(i >= 0 and not m.is_item_disabled(i), "a linked player creature's menu offers its character sheet")
	m.id_pressed.emit(TabletopHUD.TM_SHEET)
	var d := _dialog() as CharacterSheetDialog
	t.check(d != null and d.character_id == ids["mira"] and d.creature == mira, "…which opens it for that character, on this map")
	t.check(hud.is_text_input_focused(), "the table's hotkeys wait while it is open")
	d.hide()
	m.hide()
	await _frames(2)
	var stranger := _by_name("Elf Cleric")
	hud.open_token_menu(stranger.id, Vector2(300, 300))
	await _frames(1)
	m = hud._menu
	i = _index(m, "Character sheet…")
	t.check(i >= 0 and m.is_item_disabled(i) and m.get_item_tooltip(i).contains("adopt"), "a player creature without a character: disabled, says why")
	m.hide()
	hud.open_token_menu(_by_name("Cultist").id, Vector2(300, 300))
	await _frames(1)
	t.check(_index(hud._menu, "Character sheet…") < 0, "monsters have no sheet entry")
	hud._menu.hide()
	var panel := hud.dock.initiative_panel
	panel.open_row_menu(_pc("bram").id, Vector2(300, 300))
	t.check(panel._menu.get_item_index(InitiativePanel.RM_SHEET) >= 0, "the initiative row menu offers the sheet")
	panel._menu.id_pressed.emit(InitiativePanel.RM_SHEET)
	t.check(_dialog() is CharacterSheetDialog and (_dialog() as CharacterSheetDialog).character_id == ids["bram"], "…and opens it")
	_dialog().hide()
	panel._menu.hide()
	await _frames(2)
	var bar := hud.top_bar
	bar._fill_more_menu()
	var more := bar.more_button.get_popup()
	var found := PackedStringArray()
	for text in ["Short rest…", "Long rest…", "Award XP / milestone…"]:
		if _index(more, text) >= 0:
			found.append(text)
	t.check(found.size() == 3, "⋯ menu: Short rest…, Long rest…, Award XP / milestone… (%s)" % ", ".join(found))
	more.id_pressed.emit(more.get_item_id(_index(more, "Short rest…")))
	t.check(_dialog() is RestDialog and (_dialog() as RestDialog).rest_kind == RestDialog.SHORT and (_dialog() as RestDialog).rows.size() == 3,
		"⋯ ▸ Short rest… opens it for the three characters on this map")
	_dialog().hide()
	await _frames(2)


func _test_sheet_caster() -> void:
	t.section("the sheet of a 2024 wizard at the table: numbers, slot pips, Hit Point Dice, Exhaustion")
	var d: CharacterSheetDialog = await _open_sheet("mira")
	var mira := _pc("mira")
	t.check(d.name_edit.text == "Mira" and d.classes_label.text.begins_with("Wizard 5 (Evoker)") and d.identity_label.text.contains("Sage"),
		"header: name, class and subclass, background")
	t.check((d.stat_tiles["ac"]["value"] as Label).text == "12" and (d.stat_tiles["proficiency"]["value"] as Label).text == "+3"
		and (d.stat_tiles["spell"]["value"] as Label).text == "14" and (d.stat_tiles["spell"]["tile"] as Control).visible,
		"tiles: AC 12 (10 + DEX), proficiency +3, spell save DC 14")
	t.check((d.ability_tiles["INT"]["mod"] as Label).text == "+3" and (d.ability_tiles["INT"]["save"] as Button).text.contains("● Save +6"),
		"INT 17: +3, proficient save +6")
	var pips := _slot_pips(d, "slot_1")
	t.check(pips != null and pips.total == 4 and pips.filled == 4 and _slot_pips(d, "slot_3").total == 2 and _slot_pips(d, "pact") == null,
		"slots: 4 first-level, 2 third-level, no pact row")
	pips.press(3)
	await _frames(1)
	t.check(_rec("mira")["state"]["slots_used"] == [1, 0, 0, 0, 0, 0, 0, 0, 0] and mira.character_sheet["spell_slots_used"][0] == 1
		and _last_log() == "Mira: 1st-level spell slots 3/4 left", "the last filled pip spends a slot: file, mirror and log")
	t.check(_slot_pips(d, "slot_1").filled == 3, "the row shows 3 left")
	_slot_pips(d, "slot_1").press(3)
	t.check(_rec("mira")["state"]["slots_used"] == [0, 0, 0, 0, 0, 0, 0, 0, 0], "…the empty pip gives it back")
	var dice := _dice_pips(d, "d6")
	dice.press(4)
	t.check(_rec("mira")["state"]["hit_dice_used"] == {"d6": 1} and mira.character_sheet["hit_dice_used"] == 1, "a Hit Point Die marked spent")
	d.combat_tab.exhaustion_pips.press(1)
	t.check(int(_rec("mira")["state"]["exhaustion"]) == 2 and mira.has_condition("Exhaustion") and d.banner.text.contains("Exhaustion 2")
		and (d.stat_tiles["speed"]["value"] as Label).text == "20 ft", "Exhaustion 2 (2024): the creature shows it, speed 30 → 20 ft")
	d.combat_tab.exhaustion_pips.press(0)
	t.check(not mira.has_condition("Exhaustion"), "back to 0")
	var arcana: Button = d.skill_rows["arcana"]["rank"]
	arcana.pressed.emit()
	t.check("arcana" in _rec("mira")["proficiencies"]["expertise"] and (d.skill_rows["arcana"]["bonus"] as Label).text == "+9",
		"Arcana (from the background) → expertise: +3 + 2 × 3")
	(d.ability_tiles["CON"]["save"] as Button).pressed.emit()
	t.check("CON" in _rec("mira")["proficiencies"]["saves"] and mira.character_sheet["save_proficiencies"] == ["CON", "INT", "WIS"],
		"CON save proficiency added (V1's mirror lists it)")
	(d.ability_tiles["INT"]["score"] as SpinBox).value = 18
	t.check(d.has_pending("score_INT"), "a score waits for the typing to stop")
	d.flush_pending()
	t.check(CharacterModel.new(_rec("mira")).ability_score("INT") == 18 and (d.stat_tiles["spell"]["value"] as Label).text == "15",
		"INT 18: spell save DC 15")
	d.hide()
	await _frames(2)


func _test_spells_editor() -> void:
	t.section("the Spells editor: lists from the class tables, Magic Initiate, one log line")
	var d: CharacterSheetDialog = await _open_sheet("mira")
	t.check(not d.spells_tab.edit_button.disabled, "the Spells tab offers Spells…")
	var e := d.open_spells_editor()
	await _frames(2)
	t.check(e != null and e.sections.map(func(sec: Dictionary) -> String: return sec["id"]) == ["wizard", "magic-initiate"],
		"a wizard with the Sage's Magic Initiate: two sections")
	var book: SpellPicker = e.pickers["wizard"]["spellbook"]
	var prep: SpellPicker = e.pickers["wizard"]["prepared"]
	t.check(e.pickers["wizard"]["cantrips"].count == 4 and book.count == 14 and book.at_least and prep.count == 9 and prep._ids.is_empty(),
		"4 cantrips, at least 14 spellbook spells, 9 prepared from an empty spellbook")
	e.set_picks("wizard", "spellbook", PackedStringArray(["magic-missile", "shield", "fireball", "detect-magic"]))
	t.check(Array(prep._ids) == ["detect-magic", "magic-missile", "shield", "fireball"], "the spellbook feeds the prepared list")
	e.set_picks("wizard", "prepared", PackedStringArray(["shield", "fireball"]))
	e.set_picks("wizard", "cantrips", PackedStringArray(["fire-bolt", "light", "mage-hand", "ray-of-frost"]))
	e.set_picks("magic-initiate", "cantrips", PackedStringArray(["guidance", "prestidigitation"]))
	t.check(e.warnings_label.text.contains("Wizard spellbook: 4, at least 14") and e.warnings_label.text.contains("Guidance is not on the list"),
		"soft warnings: a short spellbook, a cleric cantrip on the wizard list (%s)" % e.warnings_label.text)
	e.set_picks("magic-initiate", "cantrips", PackedStringArray(["minor-illusion", "prestidigitation"]))
	e.get_ok_button().pressed.emit()
	await _frames(2)
	var rec := _rec("mira")
	t.check(Array(rec["spells"]["wizard"]["prepared"]) == ["shield", "fireball"] and Array(rec["spells"]["magic-initiate"]["cantrips"]).size() == 2
		and rec["spells"]["magic-initiate"]["list"] == "wizard", "saved into the character file")
	t.check(_logs_with("Mira's spells: Wizard cantrips +Fire Bolt") == 1, "one log line: %s" % _last_log())
	var cast := d.open_cast()
	await _frames(1)
	var ids_ready := []
	for it in cast.tree.get_root().get_children():
		ids_ready.append(str(it.get_metadata(0)))
	t.check(ids_ready.has("fireball") and ids_ready.has("minor-illusion") and ids_ready.has("detect-magic"),
		"the cast dialog has them ready (Detect Magic as a ritual from the spellbook)")
	cast.select_spell("detect-magic")
	t.check(str(cast.options_box.get_children().filter(func(b: Node) -> bool: return (b as Button).button_pressed)[0]
		.get_meta("option")["kind"]) == "ritual", "an unprepared spellbook ritual is cast as a ritual by default")
	cast.hide()
	d.hide()
	await _frames(2)


func _test_sheet_martial() -> void:
	t.section("a 2014 fighter's sheet: resources; a warlock's pact slots")
	var d: CharacterSheetDialog = await _open_sheet("bram")
	var bram := _pc("bram")
	t.check(not (d.stat_tiles["spell"]["tile"] as Control).visible and d.spells_tab.none_label.visible, "no spellcasting: no spell tile")
	t.check((d.ability_tiles["STR"]["save"] as Button).text.begins_with("●") and (d.ability_tiles["CON"]["save"] as Button).text.begins_with("●"),
		"fighter saves: STR and CON")
	var sw := _resource_row(d, "second-wind")
	var surge := _resource_row(d, "action-surge")
	t.check(sw != null and surge != null and (sw.get_node("Pips") as PipRow).total == 1, "Second Wind and Action Surge listed")
	(surge.get_node("Pips") as PipRow).press(0)
	t.check(_rec("bram")["state"]["resources_used"] == {"action-surge": 1} and _last_log() == "Bram: Action Surge 0/1 left",
		"Action Surge used (logged)")
	(d.combat_tab.ac_rules_check as CheckBox).button_pressed = false
	t.check(_rec("bram")["overrides"]["ac"] == 11 and d.combat_tab.ac_spin.editable, "\"from the rules\" off: the rules' AC becomes the entered one")
	d.combat_tab.ac_spin.value = 18
	d.flush_pending()
	t.check(bram.ac == 18 and (d.stat_tiles["ac"]["value"] as Label).text == "18", "AC 18 entered: the creature too")
	(d.combat_tab.ac_rules_check as CheckBox).button_pressed = true
	t.check(_rec("bram")["overrides"]["ac"] == null and bram.ac == 11, "back to the rules")
	d.hide()
	await _frames(2)
	d = await _open_sheet("vex")
	var pact := _slot_pips(d, "pact")
	t.check(pact != null and pact.total == 2 and _slot_pips(d, "slot_1") == null, "warlock 5: two pact slots, apart from spell slots")
	pact.press(1)
	t.check(_rec("vex")["state"]["pact_used"] == 1 and _pc("vex").character_sheet["spell_slots_used"][2] == 1, "a pact slot spent (V1 sees it at level 3)")
	d.hide()
	await _frames(2)


func _test_sheet_texts_and_hp() -> void:
	t.section("texts, HP and conditions at the table")
	var d: CharacterSheetDialog = await _open_sheet("mira")
	var mira := _pc("mira")
	var notes: TextEdit = d.notes_tab.edits["notes"]
	notes.text = "knows the vault code"
	notes.text_changed.emit()
	var equip: TextEdit = d.notes_tab.edits["equipment"]
	equip.text = "Staff, spellbook"
	equip.text_changed.emit()
	d.player_edit.text = "Ana"
	d.player_edit.text_submitted.emit("Ana")
	d.hp_spin.value = 9
	d.temp_spin.value = 3
	d.hide() # closing writes what is pending
	await _frames(2)
	var r := _rec("mira")
	t.check(r["notes"] == "knows the vault code" and r["equipment"] == "Staff, spellbook" and r["player"] == "Ana", "notes, equipment, player written")
	t.check(mira.hp == 9 and mira.hp_temp == 3 and _logs_with("Mira HP set to 9") == 1, "HP set at the table (logged), temp HP")
	S.flush_save()
	var cfg_text: String = t.read_text(lib.path_join("Forest/config.json"))
	t.check(not cfg_text.contains("vault code") and cfg_text.contains("Staff, spellbook"), "config.json: equipment (V1's sheet), never the notes")
	d = await _open_sheet("mira")
	(d.combat_tab.cond_checks["Poisoned"] as CheckBox).button_pressed = true
	t.check(mira.has_condition("Poisoned") and _last_log() == "Mira gained Poisoned", "a condition at the table")
	(d.combat_tab.cond_checks["Poisoned"] as CheckBox).button_pressed = false
	d.name_edit.text = "Mira Vell"
	d.name_edit.text_submitted.emit("Mira Vell")
	t.check(mira.name == "Mira Vell" and _rec("mira")["name"] == "Mira Vell" and d.title.ends_with("Mira Vell"), "renamed: creature, file, title")
	enc.damage(mira.id, 5)
	await _frames(2)
	t.check(int(d.hp_spin.value) == 7 and int(d.temp_spin.value) == 0, "damage at the table (temp HP first) shows on the open sheet")
	d.hide()
	await _frames(2)


func _test_sheet_away_and_read_only() -> void:
	t.section("away from a table; a newer file is read only")
	var d := CharacterSheetDialog.new()
	t.check(d.open_for(ids["bram"], CharacterSync.new()), "opened without a table")
	t.root.add_child(d)
	d.popup_centered()
	await _frames(1)
	t.check(not d.is_at_table() and not d.combat_tab.cond_grid.visible and d.banner.text.contains("Not on an open map"), "no table: no condition grid")
	d.hp_spin.value = 5
	d.flush_pending()
	t.check(int(_rec("bram")["state"]["hp"]) == 5 and _rec("bram")["state"]["from"] == "", "HP into the file, stamped with no table")
	t.check(SheetUI.portrait_of(_rec("bram")) != null and d.portrait.texture != null, "the sprite as the portrait")
	d.hide()
	await _frames(2)
	var path := CharacterStore.path_for(ids["vex"])
	var text: String = t.read_text(path)
	t.write_text(path, text.replace("\"v2-character/1\"", "\"v2-character/2\""))
	ConfigManager.forget(path)
	d = CharacterSheetDialog.new()
	d.open_for(ids["vex"], CharacterSync.new())
	t.root.add_child(d)
	d.popup_centered()
	await _frames(1)
	t.check(d.read_only and not d.hp_spin.editable and d.banner.text.contains("read only"), "read only: inputs off, said in the banner")
	t.check(d.commit(func(x: Dictionary) -> Dictionary: return CharacterEdits.with_temp_hp(x, 4)) == ERR_UNAVAILABLE
		and t.read_text(path).contains("v2-character/2"), "nothing is written")
	d.hide()
	await _frames(2)
	t.write_text(path, text)
	ConfigManager.forget(path)


func _test_short_rest() -> void:
	t.section("Short Rest dialog: typed and rolled Hit Point Dice, pact slots")
	var bram := _pc("bram")
	var mira := _pc("mira")
	S.characters.edit(ids["vex"], func(r: Dictionary) -> Dictionary: return CharacterEdits.with_pact_used(r, 2, CharacterModel.new(r)))
	enc.set_hp(bram.id, 10)
	hud.open_rest_dialog(RestDialog.SHORT)
	var d := _dialog() as RestDialog
	var rows := {}
	for row in d.rows:
		rows[row["character_id"]] = row
	var bd: Dictionary = rows[ids["bram"]]["dice"]["d10"]
	(bd["edit"] as LineEdit).text = "7"
	(bd["edit"] as LineEdit).text_changed.emit("7")
	t.check(int((bd["spin"] as SpinBox).value) == 1 and (rows[ids["bram"]]["info"] as Label).text.contains("regains 10 HP"),
		"typed physical die: spend 1, the preview heals 7 + CON 3 (hill dwarf)")
	var md: Dictionary = rows[ids["mira"]]["dice"]["d6"]
	(md["spin"] as SpinBox).value = 2
	t.check((rows[ids["mira"]]["info"] as Label).text.contains("2 Hit Point Dice (rolled when you rest)"), "chosen, not rolled yet")
	var dice_logs := _logs_with("Mira Vell (Hit Point Dice): 2d6")
	var mira_before := mira.hp
	t.check(hud.accept_dialog(), "Rest")
	await _frames(1)
	t.check(bram.hp == 20 and _rec("bram")["state"]["hit_dice_used"] == {"d10": 1} and _logs_with("Short Rest — Bram spends 1 Hit Point Die (d10: 7)") == 1,
		"Bram: +10 HP, one d10 spent, one log line")
	t.check(_logs_with("Mira Vell (Hit Point Dice): 2d6") == dice_logs + 1 and mira.hp > mira_before
		and _rec("mira")["state"]["hit_dice_used"] == {"d6": 3}, "Mira's two dice rolled at the rest (logged), HP up, 3 of 5 spent")
	t.check(_rec("vex")["state"]["pact_used"] == 0 and _logs_with("Short Rest — Vex spends no Hit Point Dice; pact slots back (2)") == 1,
		"Vex's pact slots back")
	await _frames(2)


func _test_short_rest_extras() -> void:
	t.section("Short Rest dialog: 2024 needs 1 HP (override), Arcane Recovery")
	var mira := _pc("mira")
	S.characters.edit(ids["mira"], func(r: Dictionary) -> Dictionary:
		var out := CharacterEdits.with_slots_used(r, 1, 2, CharacterModel.new(r))
		return CharacterEdits.with_slots_used(out, 2, 1, CharacterModel.new(out)))
	enc.set_hp(mira.id, 0)
	hud.open_rest_dialog(RestDialog.SHORT)
	var d := _dialog() as RestDialog
	var row: Dictionary = {}
	for r in d.rows:
		if r["character_id"] == ids["mira"]:
			row = r
	t.check(not (row["check"] as CheckBox).button_pressed and bool(row["force"])
		and (row["info"] as Label).text.contains("At 0 HP a Short Rest gives nothing"), "2024 Mira at 0 HP: unticked, the override offered")
	var rec_row: Dictionary = row["recover"]["arcane-recovery"]
	t.check(rec_row["spins"].has(1) and rec_row["spins"].has(2) and not rec_row["spins"].has(3), "Arcane Recovery: her spent 1st and 2nd")
	(row["check"] as CheckBox).button_pressed = true
	(rec_row["spins"][1] as SpinBox).value = 1
	(rec_row["spins"][2] as SpinBox).value = 1
	t.check((row["info"] as Label).text.begins_with("Rests anyway (0 HP)") and (row["info"] as Label).text.contains("Arcane Recovery: 1st, 2nd-level slots back"),
		"the preview: %s" % (row["info"] as Label).text)
	(rec_row["spins"][2] as SpinBox).value = 1
	(rec_row["spins"][1] as SpinBox).value = 2
	t.check((row["info"] as Label).text.contains("4 slot levels chosen, 3 allowed"), "over the budget: a warning")
	(rec_row["spins"][1] as SpinBox).value = 1
	for r in d.rows:
		if r != row:
			(r["check"] as CheckBox).button_pressed = false
	hud.accept_dialog()
	await _frames(1)
	var st: Dictionary = _rec("mira")["state"]
	t.check(mira.hp >= 1 and st["slots_used"] == [1, 0, 0, 0, 0, 0, 0, 0, 0] and st["resources_used"].get("arcane-recovery") == 1
		and _logs_with("Arcane Recovery: 1st, 2nd-level slots back") == 1, "rested anyway: awake, two slots back, the feature used")
	await _frames(2)


func _test_long_rest() -> void:
	t.section("Long Rest dialog: per edition, the 0 HP override")
	var vex := _pc("vex")
	enc.set_hp(vex.id, 0)
	hud.open_rest_dialog(RestDialog.LONG)
	var d := _dialog() as RestDialog
	var rows := {}
	for row in d.rows:
		rows[row["character_id"]] = row
	var vr: Dictionary = rows[ids["vex"]]
	t.check(not (vr["check"] as CheckBox).button_pressed and bool(vr["force"]) and (vr["info"] as Label).text.contains("tick to rest anyway"),
		"Vex at 0 HP: not ticked, the warning says how to override")
	(vr["check"] as CheckBox).button_pressed = true
	t.check((vr["info"] as Label).text.begins_with("Rests anyway (0 HP)"), "ticked: rests anyway")
	t.check((rows[ids["bram"]]["info"] as Label).text.contains("1 Hit Point Die back"), "2014 Bram: half his 3 dice (1) back")
	t.check(rows[ids["mira"]].has("prepare") and not rows[ids["bram"]].has("prepare"), "Mira (a wizard) may change her prepared spells")
	var ed := d.open_spells(rows[ids["mira"]])
	await _frames(2)
	t.check(ed != null and ed.title.begins_with("📖 Change prepared spells") and ed.tabs.current_tab == 0, "…in the Spells editor")
	ed.hide()
	await _frames(1)
	hud.accept_dialog()
	await _frames(1)
	t.check(vex.hp == vex.hp_max and not vex.has_condition("Unconscious") and _pc("bram").hp == _pc("bram").hp_max, "everyone at full HP")
	t.check(_rec("mira")["state"]["hit_dice_used"] == {} and _rec("bram")["state"]["hit_dice_used"] == {}, "2024 Mira: every die back; Bram's one die too")
	t.check(_logs_with("Long Rest — ") == 3, "one log line each")
	await _frames(2)


func _test_xp_award() -> void:
	t.section("XP award and milestones; after combat")
	hud.open_xp_award()
	var d := _dialog() as XpAwardDialog
	t.check(d != null and d.award_kind == XpAwardDialog.MILESTONE and d.rows.size() == 3, "milestone characters: opens on the milestone")
	d.set_kind(XpAwardDialog.XP)
	d.amount_spin.value = 900
	t.check(d.share() == 300 and d.share_label.text.begins_with("300 XP each for 3"), "900 XP for three: 300 each")
	(d.rows[2]["check"] as CheckBox).button_pressed = false
	t.check(d.share() == 450, "one left out: 450 each")
	var left_out := str(d.rows[2]["character_id"])
	var before := Advancement.xp_of(CharacterStore.load_record(left_out)["data"])
	hud.accept_dialog()
	await _frames(1)
	t.check(Advancement.xp_of(CharacterStore.load_record(left_out)["data"]) == before and _logs_with("gains 450 XP") == 2,
		"two gain 450 XP each (logged), the third nothing")
	hud.open_xp_award()
	d = _dialog() as XpAwardDialog
	d.set_kind(XpAwardDialog.MILESTONE)
	t.check((d.rows[0]["info"] as Label).text.contains("available"), "the milestone preview shows the level it allows")
	hud.accept_dialog()
	await _frames(1)
	var b := _rec("bram")
	t.check(Advancement.available_text(b, CharacterModel.new(b)) == "Level 4 available" and _logs_with("reaches a milestone") == 3,
		"a milestone for all three")
	S.characters.edit(ids["mira"], func(r: Dictionary) -> Dictionary: return Advancement.with_values(r, "xp", Advancement.xp_of(r)))
	enc.start_combat()
	var fighters := enc.initiative.combatants.filter(func(c: CreatureState) -> bool: return c.is_player).size()
	hud.dock.initiative_panel._on_combat_pressed()
	d = _dialog() as XpAwardDialog
	t.check(not enc.initiative.in_combat and d != null and d.award_kind == XpAwardDialog.XP and d.chosen_ids().size() == 3 and fighters == 5,
		"End combat with a character on XP: the award opens with the characters who fought")
	d.hide()
	await _frames(2)


func _test_new_character() -> void:
	t.section("new character at level N")
	var d := NewCharacterDialog.new()
	t.root.add_child(d)
	var made: Array = []
	d.created.connect(func(record: Dictionary, join: bool) -> void: made.append([record, join]))
	d.open({"Elf_Cleric2.png": "Mira"}, base.path_join("player_sprites"))
	await _frames(1)
	for spec: Array in [[d.class_option, "fighter"], [d.species_option, "dwarf"], [d.background_option, "soldier"]]:
		for i in (spec[0] as OptionButton).item_count:
			if str((spec[0] as OptionButton).get_item_metadata(i)) == spec[1]:
				(spec[0] as OptionButton).select(i)
	d._on_species_changed()
	d._on_background_changed()
	d.level_spin.value = 4
	d._on_class_changed()
	t.check(not d.subclass_option.disabled, "2024 fighter 4 picks its subclass at 3: the picker is on")
	t.check(d.validate().contains("name"), "a name first")
	d.name_edit.text = "Hilde"
	t.check(d.validate().contains("sprite"), "then a sprite")
	d.select_sprite(base.path_join("player_sprites/Elf_Cleric2.png"))
	t.check(d.validate().contains("Mira's sprite"), "another character's sprite is refused")
	d.select_sprite(base.path_join("player_sprites/Human_Fighter.png"))
	t.check(d.validate() == "", "valid")
	d.method_option.select(0)
	d._on_method_changed()
	var rec := d.build_record("c_test0001")
	var m := CharacterModel.new(rec)
	t.check(m.total_level() == 4 and m.class_level("fighter") == 4 and Advancement.xp_of(rec) == 2700 and rec["feats"] == ["savage-attacker"],
		"fighter 4 with level 4's 2,700 XP and the soldier's origin feat")
	t.check(m.ability_score("STR") == 17 and (rec["level_log"] as Array).size() == 4 and int(rec["state"]["hp"]) == m.hp_max(),
		"standard array 15 + 2 (soldier) STR, a level log, full HP")
	d._on_ok()
	t.check(made.size() == 1 and (made[0][0] as Dictionary)["name"] == "Hilde" and made[0][1] == true, "Create: the record, joining the party")
	await _frames(2)


func _test_closing_with_the_table() -> void:
	t.section("the table closes with the sheet open: what was typed is written")
	var d: CharacterSheetDialog = await _open_sheet("vex")
	var notes: TextEdit = d.notes_tab.edits["player_notes"]
	notes.text = "Vex owes Mira 20 gp"
	notes.text_changed.emit()
	t.check(d.has_pending("player_notes"), "typed, not written yet")
	t.check(d.dice_label.text == "Hit dice 5/5 d8", "the HP tile lists the Hit Point Dice left")
	hud.queue_free()
	await _frames(2)
	t.check(_rec("vex")["player_notes"] == "Vex owes Mira 20 gp", "written when the HUD (and the sheet) left the tree")


func _test_launcher() -> void:
	t.section("launcher: the Characters tab's sheet, new character and party actions")
	var launcher: LauncherUI = load("res://scenes/launcher.tscn").instantiate()
	t.root.add_child(launcher)
	await _frames(3)
	var tab := launcher.characters_tab
	t.check(tab.tree.columns == 6 and tab.new_btn != null and tab.sheet_btn != null and tab.add_btn != null and launcher.party_tab.party_btn != null,
		"columns incl. Advancement; New…, Sheet…, Party ▾")
	var row: TreeItem = null
	for item in tab.tree.get_root().get_children():
		if str(item.get_metadata(0)) == ids["bram"]:
			row = item
	t.check(row != null and row.get_text(5) == "▲ Level 4 available", "Bram's row: level 4 available")
	tab.select_id(ids["bram"])
	tab.sheet_btn.pressed.emit()
	var sheet := launcher.party_dialog as CharacterSheetDialog
	t.check(sheet != null and sheet.character_id == ids["bram"] and not sheet.is_at_table(), "Sheet… opens it away from a table")
	sheet.hide()
	await _frames(2)
	launcher.party_tab.party_requested.emit(&"long_rest")
	t.check(launcher.party_dialog is RestDialog and (launcher.party_dialog as RestDialog).rest_kind == RestDialog.LONG,
		"Party tab ▸ Long rest…")
	launcher.party_dialog.hide()
	await _frames(2)
	var in_party := launcher.party_tab.cards.size()
	tab.select_id(ids["bram"])
	var bram_sprite := ""
	for r: Dictionary in launcher.characters:
		if str(r["id"]) == ids["bram"]:
			bram_sprite = str(r.get("sprite", ""))
	var was_in := bram_sprite in launcher.party_tab.cards
	if was_in:
		launcher.party_tab.remove_requested.emit(bram_sprite)
		t.check(not launcher.party_tab.cards.has(bram_sprite) and not tab.add_btn.disabled, "✕ Remove takes Bram out of the party")
	tab.add_btn.pressed.emit()
	t.check(launcher.party_tab.cards.has(bram_sprite) and tab.add_btn.disabled and tab.add_btn.text == "✓ In the party"
		and launcher.party_tab.cards.size() == in_party + (0 if was_in else 1), "➕ Add to party puts Bram on the Party tab")
	var rec := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Hilde", "sprite": "Human_Fighter.png", "class": "fighter",
		"level": 2, "species": "human", "scores": {}}, RulesDB.load_ruleset("srd-5.2.1"))
	launcher._create_character(rec, true)
	t.check(not CharacterStore.find_by_sprite("Human_Fighter.png", CharacterStore.list()).is_empty()
		and not launcher.roster_model.find_row("Human_Fighter.png", "party").is_empty() and tab.selected_id() == rec["id"],
		"created: listed, selected, and its sprite joined the party rows")
	var wiz := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Odile", "sprite": "Human_Wizard.png", "class": "wizard",
		"level": 5, "species": "human", "background": "sage", "scores": {"INT": 16}}, RulesDB.load_ruleset("srd-5.2.1"))
	launcher._create_character(wiz, false)
	var editor := launcher.party_dialog as SpellsEditorDialog
	t.check(editor != null and editor.character_id == wiz["id"] and editor.pickers["wizard"]["spellbook"].count == 14,
		"a new wizard 5 picks its spells next (at least 14 in the spellbook)")
	editor.hide()
	await _frames(1)
	t.root.remove_child(launcher)
	launcher.free()
	await _frames(1)
