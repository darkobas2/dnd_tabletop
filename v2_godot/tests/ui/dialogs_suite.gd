extends RefCounted

## The HUD dialogs on a standalone EncounterState (sandbox copy of the Forest fixture): every
## control is filled programmatically and OK/Enter pressed, then the encounter mutations and
## log entries are checked. Token folders come from a generated sandbox asset tree.

var t # the test script (assertions.gd)
var enc: EncounterState
var base: String
var _emitted: Array = []


func run(p_t) -> void:
	t = p_t
	_setup()
	await _test_hp_dialog()
	await _test_initiative_dialog()
	await _test_token_picker()
	await _test_editor_edit()
	await _test_editor_add()
	await _test_confirm_dialog()
	await _test_save_failure_dialog()
	ConfigManager.base_dir_override = ""


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _setup() -> void:
	base = t.sandbox_abs("dialogs")
	var folder := base.path_join("map_library/Forest")
	t.copy_file(t.fixture_file("map_library/Forest/config.json"), folder.path_join("config.json"))
	for rel in ["monster_tokens/Goblin.png", "monster_tokens/Orc_Warrior.png", "monster_tokens/Bandit.png",
			"player_sprites/Elf_Cleric.png", "summon_tokens/Wolf.png", "monster_tokens/Goblin.poster.jpg"]:
		var path := base.path_join(rel)
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var img := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
		img.fill(Color.RED)
		img.save_png(path)
	ConfigManager.base_dir_override = base
	enc = ConfigManager.load_encounter(folder)
	t.check(enc != null and enc.creatures.size() == 9 and enc.load_error == "", "fixture: standalone Forest encounter")


func _by_name(name: String) -> CreatureState:
	for c in enc.creatures:
		if c.name == name:
			return c
	return null


func _last_log() -> String:
	var entries := enc.log.get_entries()
	return str(entries[-1]["text"]) if not entries.is_empty() else ""


func _record(a0: Variant = null, a1: Variant = null) -> void:
	_emitted.append([a0, a1])


func _show(d: Window) -> void:
	t.root.add_child(d)
	d.popup_centered()


func _hp(ids: Array, mode: StringName) -> HpDialog:
	var d := HpDialog.new()
	d.setup(enc, ids, mode)
	_show(d)
	return d


func _test_hp_dialog() -> void:
	t.section("HpDialog: damage / heal / set / temp with numbers and dice")
	var cultist := _by_name("Cultist")
	var d := _hp([cultist.id], &"damage")
	await _frames(1)
	t.check(d.visible and d.title.begins_with("Damage") and d.hp_mode == &"damage" and d.crit_check.visible, "opens in damage mode")
	t.check(d.amount_edit.has_focus(), "the amount field has keyboard focus (type, Enter)")
	t.check(d.get_ok_button().disabled and d.error_label.visible, "an empty amount cannot be applied (error shown)")
	d.amount_edit.text = "abc"
	d._on_amount_changed("abc")
	t.check(d.get_ok_button().disabled and d.error_label.text.contains("Not a number"), "garbage is rejected with a message")
	d.amount_edit.text_submitted.emit("abc")
	await _frames(1)
	t.check(d.visible and cultist.hp == 10, "Enter with an invalid amount neither applies nor closes")
	d.amount_edit.text = "99999999999"
	d._on_amount_changed(d.amount_edit.text)
	t.check(d.get_ok_button().disabled and d.error_label.text.contains("exceed"), "absurd amounts are refused (V1 limit %d)" % HpDialog.MAX_AMOUNT)
	d.amount_edit.text = "7"
	d._on_amount_changed("7")
	t.check(not d.get_ok_button().disabled and not d.error_label.visible, "7 is accepted")
	t.check(d.preview.get_parsed_text().contains("10 → 3/10 HP"), "the preview shows the resulting HP: " + d.preview.get_parsed_text().strip_edges())
	_emitted.clear()
	d.applied.connect(_record)
	d.amount_edit.text_submitted.emit("7")
	await _frames(1)
	t.check(cultist.hp == 3 and _last_log() == "Cultist takes 7 damage (3/10 HP)", "Enter applies the damage through the encounter (logged)")
	t.check(_emitted.size() == 1 and _emitted[0][0] == &"damage" and str(_emitted[0][1]).contains("takes 7 damage"), "applied(mode, summary) for the toast")
	t.check(not is_instance_valid(d) or not d.visible, "the dialog closes")
	# dice expression, rolled through the encounter
	var rat := _by_name("Giant Rat")
	d = _hp([rat.id], &"damage")
	await _frames(1)
	d.amount_edit.text = "2d6"
	d._on_amount_changed("2d6")
	t.check(d.parse_amount()["dice"] and int(d.parse_amount()["value"]) == -1 and d.roll_label.text.contains("2–12"), "a dice amount shows its range before rolling")
	var log_n := enc.log.size()
	d._on_roll_pressed()
	t.check(d._rolled != null and d._rolled.ok() and enc.log.size() == log_n + 1 and _last_log().begins_with("DM: 2d6 ="), "Roll rolls it now (logged as dice)")
	var total := d._rolled.total
	t.check(int(d.parse_amount()["value"]) == total and d.preview.get_parsed_text().contains("10 → %d/10" % maxi(0, 10 - total)), "…and the preview uses the roll")
	d.apply()
	t.check(rat.hp == maxi(0, 10 - total), "Apply uses the rolled total (%d)" % total)
	d.hide()
	await _frames(1)
	# unrolled dice are rolled when applied
	var flayer := _by_name("Mind Flayer")
	d = _hp([flayer.id], &"damage")
	await _frames(1)
	d.amount_edit.text = "1d4"
	d._on_amount_changed("1d4")
	d.apply()
	t.check(flayer.hp >= 6 and flayer.hp <= 9 and _last_log().begins_with("Mind Flayer takes"), "an unrolled expression is rolled on Apply (%d HP)" % flayer.hp)
	d.hide()
	await _frames(1)
	# crit on a dying PC = two death-save failures
	var pc := _by_name("Aasimar Cleric")
	enc.set_hp(pc.id, 0)
	d = _hp([pc.id], &"damage")
	await _frames(1)
	d.amount_edit.text = "3"
	d._on_amount_changed("3")
	d.crit_check.button_pressed = true
	t.check(d.preview.get_parsed_text().contains("2 death save failures"), "the preview announces the crit's two failures")
	d.apply()
	t.check(int(pc.death_saves["failures"]) == 2, "crit at 0 HP: two death-save failures")
	d.hide()
	await _frames(1)
	enc.heal(pc.id, 20)
	# multi-target
	var beholder := _by_name("Beholder")
	var b0 := beholder.hp
	var f0 := flayer.hp
	d = _hp([beholder.id, flayer.id], &"damage")
	await _frames(1)
	t.check(d.title.contains("2 creatures") and d.targets_label.text.contains("Beholder") and d.targets_label.text.contains("Mind Flayer"), "multi-target title and list")
	d.amount_edit.text = "2"
	d._on_amount_changed("2")
	d.apply()
	t.check(beholder.hp == b0 - 2 and flayer.hp == f0 - 2, "damage is applied to every target")
	d.hide()
	await _frames(1)
	# heal
	d = _hp([cultist.id], &"heal")
	await _frames(1)
	t.check(not d.crit_check.visible, "no crit toggle for healing")
	d.amount_edit.text = "20"
	d._on_amount_changed("20")
	t.check(d.preview.get_parsed_text().contains("3 → 10/10 HP"), "healing is capped at max HP in the preview")
	d.apply()
	t.check(cultist.hp == 10 and _last_log() == "Cultist healed for 20 (10/10 HP)", "Heal -> encounter.heal (logged)")
	d.hide()
	await _frames(1)
	# switching modes inside the dialog, set HP and temp HP
	d = _hp([cultist.id], &"set")
	await _frames(1)
	t.check(d.amount_edit.text == "10", "Set HP is prefilled with the current HP")
	d.amount_edit.text = "4"
	d._on_amount_changed("4")
	d.apply()
	t.check(cultist.hp == 4 and _last_log() == "Cultist HP set to 4/10", "Set HP -> encounter.set_hp (logged)")
	(d.mode_buttons[&"temp"] as Button).pressed.emit()
	t.check(d.hp_mode == &"temp" and d.title.begins_with("Temporary HP") and d.amount_edit.text == "0", "the mode buttons switch the dialog (temp prefilled)")
	d.amount_edit.text = "6"
	d._on_amount_changed("6")
	d.apply()
	t.check(cultist.hp_temp == 6 and _last_log() == "Cultist temp HP set to 6", "Temp HP -> encounter.set_temp_hp (logged)")
	(d.mode_buttons[&"damage"] as Button).pressed.emit()
	d.amount_edit.text = "0"
	d._on_amount_changed("0")
	t.check(d.get_ok_button().disabled, "0 damage cannot be applied")
	d.hide()
	await _frames(1)
	# healing the dead is refused with a message
	enc.damage(cultist.id, 100)
	t.check(cultist.is_dead(), "(Cultist is dead now)")
	d = _hp([cultist.id], &"heal")
	await _frames(1)
	_emitted.clear()
	d.message.connect(_record)
	d.amount_edit.text = "5"
	d._on_amount_changed("5")
	t.check(d.preview.get_parsed_text().contains("cannot be healed"), "the preview says a dead creature cannot be healed")
	d.apply()
	t.check(cultist.hp == 0 and _emitted.size() == 1 and str(_emitted[0][0]).contains("dead"), "…and Apply reports it instead of healing")
	d.hide()
	await _frames(1)
	d = _hp([cultist.id], &"set")
	await _frames(1)
	d.amount_edit.text = "5"
	d._on_amount_changed("5")
	t.check(d.preview.get_parsed_text().contains("stays Dead"), "Set HP on a Dead creature says it stays Dead: " + d.preview.get_parsed_text().strip_edges())
	d.hide()
	await _frames(1)


func _test_initiative_dialog() -> void:
	t.section("EnterInitiativeDialog")
	var d := EnterInitiativeDialog.new()
	d.setup(enc, [])
	_show(d)
	await _frames(1)
	var pcs := 0
	for c in enc.initiative.combatants:
		if c.is_player:
			pcs += 1
	t.check(d.creature_ids.size() == pcs and d.rows.size() == pcs, "one row per PC in the initiative (%d)" % pcs)
	t.check(pcs >= 3 and d._scroll.size.y + 1.0 >= d._grid.size.y and d.size.y > d._grid.size.y,
		"every row is visible without scrolling (list %d px for %d rows of %d px)" % [int(d._scroll.size.y), pcs, int(d._grid.size.y)])
	var art := _by_name("Artificer")
	var elf := _by_name("Elf Cleric")
	enc.set_initiative(elf.id, null)
	d.setup(enc, [])
	await _frames(1)
	t.check((d.rows[elf.id]["name"] as Label).text.contains("needs a roll") and not (d.rows[art.id]["name"] as Label).text.contains("needs"),
		"PCs without a roll are highlighted")
	t.check((d.rows[elf.id]["edit"] as LineEdit).has_focus(), "…and the first pending row has keyboard focus")
	t.check(d._roll_all.text.contains("(1)"), "Roll all pending counts them")
	(d.rows[art.id]["edit"] as LineEdit).text = "15"
	(d.rows[elf.id]["edit"] as LineEdit).text = "x"
	_emitted.clear()
	d.applied.connect(_record)
	var n := d.apply()
	t.check(n == 1 and art.initiative_rolled and is_equal_approx(art.initiative, 15.0) and not elf.initiative_rolled,
		"Apply sets the typed values (garbage ignored) and reports the count")
	t.check(_last_log() == "Artificer initiative set to 15", "logged as initiative")
	(d.rows[elf.id]["edit"] as LineEdit).text = ""
	d.roll_for(elf.id)
	t.check(elf.initiative_rolled and elf.initiative >= 1 + elf.initiative_modifier and _last_log().contains("Elf Cleric rolled"),
		"🎲 rolls 1d20 + modifier through the encounter and applies it at once (logged)")
	t.check((d.rows[elf.id]["edit"] as LineEdit).text == str(int(elf.initiative)), "…and shows the result in the row")
	enc.set_initiative(art.id, null)
	d.setup(enc, [])
	d.roll_pending()
	t.check(art.initiative_rolled, "Roll all pending rolls only the pending ones")
	d.hide()
	await _frames(1)
	var single := EnterInitiativeDialog.new()
	single.setup(enc, [art.id])
	_show(single)
	await _frames(1)
	t.check(single.creature_ids == [art.id] and single.title.contains("Artificer"), "a single creature gets a titled dialog")
	single.hide()
	await _frames(1)


func _test_token_picker() -> void:
	t.section("TokenPicker")
	var p := TokenPicker.new()
	t.root.add_child(p)
	p.setup("")
	await _frames(1)
	var labels := PackedStringArray()
	for e in p.entries:
		labels.append("%s:%s" % [e["category"], e["label"]])
	t.check_eq(Array(labels), ["Monster:Bandit", "Monster:Goblin", "Monster:Orc Warrior", "Player:Elf Cleric", "Summon:Wolf"],
		"entries from the three folders, sorted, '_' -> ' ', poster sidecars skipped")
	t.check(p.list.item_count == 6 and p.list.get_item_text(0) == "(none)" and p.list.get_item_metadata(0) == "", "(none) comes first")
	p.search_edit.text = "gob"
	p._rebuild()
	t.check(p.list.item_count == 2 and p.list.get_item_text(1) == "Goblin" and p.count_label.text == "1 / 5", "search filters the grid")
	p.search_edit.text = ""
	p._rebuild()
	_emitted.clear()
	p.token_selected.connect(_record)
	var goblin := base.path_join("monster_tokens/Goblin.png")
	p.select_path(goblin)
	p._on_item_selected(p.list.get_selected_items()[0])
	t.check(p.get_selected_path() == goblin and _emitted.size() == 1 and _emitted[0][0] == goblin, "selecting an item emits token_selected")
	var custom := base.path_join("elsewhere/Dragon.png")
	p.setup(custom)
	t.check(p.entries[-1]["category"] == "Custom" and p.entries[-1]["label"] == "Dragon" and p.get_selected_path() == custom,
		"a token path outside the folders is listed as Custom and selected")
	for i in 40:
		if not p.loader.is_loading():
			break
		await _frames(1)
	t.check(p.loader.get_cached(goblin) != null and p.list.get_item_icon(p._index_by_path[goblin]) == p.loader.get_cached(goblin),
		"thumbnails arrive asynchronously and replace the placeholder")
	p.queue_free()
	await _frames(1)


func _test_editor_edit() -> void:
	t.section("CreatureEditorDialog: edit")
	var rat := _by_name("Giant Rat")
	enc.update_creature(rat.id, {"conditions": ["Poisoned", "Homebrew Curse"]})
	var d := CreatureEditorDialog.new()
	d.setup_edit(enc, rat.id)
	_show(d)
	await _frames(1)
	t.check(d.title.contains("Giant Rat") and d.name_edit.text == "Giant Rat" and int(d.hp_spin.value) == rat.hp and int(d.hp_max_spin.value) == rat.hp_max
		and int(d.ac_spin.value) == rat.ac and int(d.speed_spin.value) == rat.speed and d.size_option.get_item_text(d.size_option.selected) == "Medium"
		and int(d.scale_spin.value) == 100 and d.visible_check.button_pressed and not d.player_check.button_pressed, "the form is filled from the creature")
	t.check(d.condition_checks.size() == 18 and (d.condition_checks["Poisoned"] as CheckBox).button_pressed and not (d.condition_checks["Prone"] as CheckBox).button_pressed,
		"18 condition boxes reflect the creature")
	t.check(d.extra_conditions_label.visible and d.extra_conditions_label.text.contains("Homebrew Curse"), "conditions outside the catalog are listed and kept")
	t.check(d.token_picker.get_selected_path() == rat.token_path and d.token_label.text == rat.token_path.get_file(), "the token picker shows the creature's art")
	t.check(d.size.y >= d.get_contents_minimum_size().y and d.size.y <= 900 and d.get_child(0) is VBoxContainer,
		"the dialog wraps its content without an outer scroll bar (%d px tall)" % d.size.y)
	d.name_edit.text = "Rat King"
	d.hp_max_spin.value = 12
	d.hp_spin.value = 7
	d.temp_spin.value = 2
	d.ac_spin.value = 13
	d.speed_spin.value = 25
	d.init_mod_spin.value = 2
	d.init_edit.text = "14"
	d.size_option.select(Array(CreatureState.SIZES).find("Large"))
	d.scale_spin.value = 150
	d.player_check.button_pressed = true
	d.visible_check.button_pressed = false
	(d.condition_checks["Prone"] as CheckBox).button_pressed = true
	(d.condition_checks["Poisoned"] as CheckBox).button_pressed = false
	d.success_spin.value = 1
	d.failure_spin.value = 2
	d.notes_edit.text = "Boss of the sewers"
	d.token_picker.select_path("")
	d.token_picker._on_item_selected(0)
	var f := d.get_fields()
	t.check(f["name"] == "Rat King" and f["size_category"] == "Large" and is_equal_approx(float(f["token_scale"]), 1.5) and f["initiative"] == 14.0
		and f["conditions"] == ["Homebrew Curse", "Prone"] and f["token_path"] == "", "get_fields() is the V1 dictionary (kept condition order, new ones appended)")
	_emitted.clear()
	d.saved.connect(_record)
	d.get_ok_button().pressed.emit()
	await _frames(1)
	t.check(rat.name == "Rat King" and rat.hp == 7 and rat.hp_max == 12 and rat.hp_temp == 2 and rat.ac == 13 and rat.speed == 25 and rat.initiative_modifier == 2
		and rat.initiative_rolled and is_equal_approx(rat.initiative, 14.0) and rat.size_category == "Large" and rat.get_footprint() == 2
		and is_equal_approx(rat.token_scale, 1.5) and rat.is_player and not rat.is_visible and rat.conditions == ["Homebrew Curse", "Prone"]
		and int(rat.death_saves["successes"]) == 1 and int(rat.death_saves["failures"]) == 2 and rat.notes == "Boss of the sewers" and rat.token_path == "",
		"Save writes every field through encounter.update_creature")
	t.check(_last_log().begins_with("Rat King (was Giant Rat) edited:") and _last_log().contains("hp_max") and _last_log().contains("size_category"),
		"logged as an edit with the changed keys: " + _last_log())
	t.check(_emitted.size() == 1 and _emitted[0][0] == rat.id and (_emitted[0][1] as PackedStringArray).has("name"), "saved(id, changed_keys)")
	t.check(not is_instance_valid(d) or not d.visible, "the dialog closes")
	d = CreatureEditorDialog.new()
	d.setup_edit(enc, rat.id)
	_show(d)
	await _frames(1)
	t.check(d.init_edit.text == "14" and (d.condition_checks["Prone"] as CheckBox).button_pressed and int(d.success_spin.value) == 1, "reopening shows the saved values")
	d.init_edit.text = ""
	d.apply()
	t.check(not rat.initiative_rolled and _last_log().contains("initiative"), "an empty initiative clears it")
	d.hide()
	await _frames(1)


func _test_editor_add() -> void:
	t.section("CreatureEditorDialog: add creature here")
	var d := CreatureEditorDialog.new()
	d.setup_add(enc, Vector2i(3, 4))
	_show(d)
	await _frames(1)
	t.check(d.title == "Add creature at (3, 4)" and d.ok_button_text == "Add" and d.name_edit.text == "New Creature" and int(d.hp_spin.value) == 10
		and int(d.ac_spin.value) == 10 and int(d.speed_spin.value) == 30 and d.visible_check.button_pressed, "add mode: V1 defaults, titled with the cell")
	t.check(d.name_edit.has_focus(), "the name field has keyboard focus")
	var goblin := base.path_join("monster_tokens/Goblin.png")
	d.token_picker.select_path(goblin)
	d.token_picker._on_item_selected(d.token_picker.list.get_selected_items()[0])
	t.check(d.name_edit.text == "Goblin", "picking a token names the creature after it")
	var n := enc.creatures.size()
	_emitted.clear()
	d.added.connect(_record)
	d.get_ok_button().pressed.emit()
	await _frames(1)
	var goblin_c := _by_name("Goblin")
	t.check(enc.creatures.size() == n + 1 and goblin_c != null and goblin_c.position == Vector2i(3, 4) and goblin_c.token_path == goblin
		and goblin_c.hp == 10 and goblin_c.hp_max == 10 and goblin_c.id != "", "Add creates the creature at the cell")
	t.check(_last_log() == "Goblin added" and _emitted.size() == 1 and _emitted[0][0] == goblin_c, "logged; added(creature)")
	t.check(enc.is_in_initiative(goblin_c.id), "the new creature joins the initiative")
	d = CreatureEditorDialog.new()
	d.setup_add(enc, Vector2i(19, 19), {"token_path": goblin})
	_show(d)
	await _frames(1)
	t.check(d.name_edit.text == "Goblin 2", "a second Goblin is numbered")
	d.name_edit.text = "Goblin 2"
	d.size_option.select(Array(CreatureState.SIZES).find("Gargantuan"))
	d.apply()
	var big := _by_name("Goblin 2")
	t.check(big != null and big.get_footprint() == 4 and big.position == Vector2i(16, 16), "a 4×4 creature added near the edge is kept inside the grid")
	d.hide()
	await _frames(1)


func _test_confirm_dialog() -> void:
	t.section("ConfirmDialog")
	var hits := []
	var d := ConfirmDialog.ask(t.root, "Remove", "Really?", func() -> void: hits.append("ok"), "Remove", true)
	await _frames(1)
	t.check(d.visible and d.ok_button_text == "Remove" and d.get_ok_button().theme_type_variation == &"DangerButton" and d.theme == ThemeBuilder.create_theme(),
		"themed, danger-styled OK")
	_emitted.clear()
	d.answered.connect(_record)
	d.get_ok_button().pressed.emit()
	await _frames(2)
	t.check(hits == ["ok"] and _emitted.size() == 1 and _emitted[0][0] == true and not is_instance_valid(d), "OK runs the callable, answers true and frees the dialog")
	hits.clear()
	d = ConfirmDialog.ask(t.root, "Clear", "Sure?", func() -> void: hits.append("ok"))
	await _frames(1)
	_emitted.clear()
	d.answered.connect(_record)
	d.get_cancel_button().pressed.emit()
	await _frames(2)
	t.check(hits.is_empty() and _emitted.size() == 1 and _emitted[0][0] == false and not is_instance_valid(d), "Cancel answers false once and frees the dialog")


func _test_save_failure_dialog() -> void:
	t.section("SaveFailureDialog keeps its API and the theme")
	var calls := []
	var d := SaveFailureDialog.show_in(t.root, "disk full", "/tmp/recovery.json",
		func() -> void: calls.append("retry"), func() -> void: calls.append("discard"),
		func(path: String) -> Error: calls.append("copy:" + path); return OK)
	await _frames(1)
	t.check(d.visible and d.theme == ThemeBuilder.create_theme() and d.dialog_text.contains("disk full") and d.dialog_text.contains("/tmp/recovery.json"),
		"shows the error and the recovery path with the app theme")
	var danger := 0
	for b in [d.get_ok_button()] + d.get_ok_button().get_parent().get_children():
		if b is Button and (b as Button).theme_type_variation == &"DangerButton":
			danger += 1
	t.check(danger == 1, "Discard is the danger button")
	_emitted.clear()
	d.resolved.connect(_record)
	t.check(d.save_copy_to("/tmp/copy.json") == OK and calls == ["copy:/tmp/copy.json"] and d.dialog_text.contains("Copy saved"), "Save a copy… reports through the callable")
	d.custom_action.emit(SaveFailureDialog.ACTION_DISCARD)
	await _frames(2)
	t.check(calls[-1] == "discard" and _emitted.size() == 2 and _emitted[1][0] == &"discard" and not is_instance_valid(d), "Discard resolves and frees the dialog")
