extends RefCounted

## AttackDialog on a map with SRD monsters: the token menu items, attacks of a stat block with Multiattack, targets by
## distance, Advantage from conditions, rolling and applying (damage logged once), a breath weapon's saves.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const FOREST_MAP := "Forest/Witchs Herbgarden - 32x22.jpg"

var t # the test script (assertions.gd)
var S: Node
var hud: TabletopHUD


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	S.end_encounter()
	var base: String = Fixture.build(t, "attack_dialog", false)
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	S.start_encounter(base.path_join("map_library").path_join(FOREST_MAP), Vector2i.ZERO, [], [], true)
	hud = TabletopHUD.new()
	t.root.add_child(hud)
	await t.process_frame
	await _test_attack()
	await _test_breath()
	await _test_real_dice()
	await _test_steps()
	await _test_review()
	_test_ring_colors()
	hud.queue_free()
	S.end_encounter()
	ConfigManager.base_dir_override = ""


func _add(db: RulesDB, id: String, cell: Vector2i) -> CreatureState:
	var c := CreatureState.from_dict(MonsterFields.creature_fields(db.monster(id), db.id))
	c.position = cell
	S.encounter.add_creature(c)
	return c


func _test_attack() -> void:
	t.section("a monster attacks")
	var enc: EncounterState = S.encounter
	for c in enc.creatures.duplicate():
		enc.remove_creature(c.id)
	var db := RulesDB.load_ruleset("srd-5.2.1", "-")
	var boss := _add(db, "goblin-boss", Vector2i(5, 5))
	var hero := CreatureState.create("Hero", 30)
	hero.is_player = true
	hero.ac = 14
	hero.position = Vector2i(6, 5)
	enc.add_creature(hero)
	var far := CreatureState.create("Far Away", 20)
	far.is_player = true
	far.position = Vector2i(20, 5)
	enc.add_creature(far)
	hud.selected_creature_id = boss.id
	var m := PopupMenu.new()
	HudMenus.fill_token_menu(hud, m, hero)
	var labels := PackedStringArray()
	for i in m.item_count:
		labels.append(m.get_item_text(i))
	t.check(("⚔ %s attacks Hero…" % boss.name) in labels and "⚔ Attack…" in labels, "token menu: the selected creature attacks this one")
	m.free()
	var d := hud.open_attack(boss.id, hero.id)
	await t.process_frame
	t.check(d != null and d.options.size() >= 2, "the Goblin Boss's attacks (%d)" % (d.options.size() if d != null else 0))
	if d == null:
		return
	t.check(d.target() == hero and d.target_option.get_item_text(0).begins_with("Hero · 5 ft · AC 14"),
		"the chosen target first, nearest first: %s" % d.target_option.get_item_text(0))
	t.check(d.target_option.get_item_text(1).contains("out of"), "the far one is marked out of reach")
	t.check(d.current()["kind"] == "melee", "a melee attack picked for the adjacent target")
	t.check_eq(int(d.count_spin.value), int(d.current().get("count", 1)), "the Multiattack count")
	hero.add_condition("Prone")
	d.select_target(hero.id)
	t.check(d.mode() == "adv" and d.reasons_label.text.contains("Prone"), "Prone within 5 ft: Advantage (%s)" % d.reasons_label.text)
	hero.remove_condition("Prone")
	d.select_target(hero.id)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	d.rng = rng
	var r := d.roll()
	t.check(r["ok"] and d.results.size() == int(d.count_spin.value), "rolled %d attack(s): %s" % [d.results.size(), d.results_label.text])
	var want := 0
	for x in d.results:
		want += int(x["after"]["total"]) if x["roll"]["hit"] else 0
	t.check_eq(int(d.total_spin.value), want, "the damage of the hits")
	var hp := hero.hp
	var before := enc.log.get_entries().size()
	var summary := d.apply()
	var attack_lines := enc.log.get_entries().slice(before).filter(func(e: Dictionary) -> bool: return str(e["type"]) == "attack")
	t.check(attack_lines.size() == 1 and summary.begins_with(boss.name), "one attack line in the log: %s" % summary)
	t.check_eq(hero.hp, maxi(0, hp - want), "the damage applied to the target")
	d.hide()
	await t.process_frame
	var d2 := hud.open_attack(boss.id, far.id)
	await t.process_frame
	t.check(d2.current()["kind"] == "ranged" or d2.reasons_label.text.contains("out of"), "a far target: a ranged attack, or warned")
	d2.hide()
	await t.process_frame


func _test_breath() -> void:
	t.section("a breath weapon")
	var enc: EncounterState = S.encounter
	for c in enc.creatures.duplicate():
		enc.remove_creature(c.id)
	var db := RulesDB.load_ruleset("srd-5.2.1", "-")
	var dragon := _add(db, "young-red-dragon", Vector2i(2, 2))
	var g1 := CreatureState.create("Ana", 150)
	g1.is_player = true
	g1.position = Vector2i(5, 2)
	enc.add_creature(g1)
	var g2 := CreatureState.create("Bo", 150)
	g2.is_player = true
	g2.position = Vector2i(6, 3)
	enc.add_creature(g2)
	var d := hud.open_attack(dragon.id)
	await t.process_frame
	t.check(d.select_attack("Fire Breath (Recharge 5–6)") or d.select_attack("m:fire-breath-recharge-5-6"), "Fire Breath chosen")
	t.check(d.save_box.visible and not d.target_box.visible and int(d.dc_spin.value) == 17, "save mode, DC 17")
	d.set_save_targets([g1.id, g2.id])
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	d.rng = rng
	d.roll()
	t.check(d.save_results.size() == 2, "both roll a DEX save")
	var expect := {}
	for id: String in d.save_results:
		expect[id] = maxi(0, 150 - int(d.save_results[id]["amount"]))
	d.apply()
	t.check(g1.hp == expect[g1.id] and g2.hp == expect[g2.id], "full or half damage each (%d, %d)" % [g1.hp, g2.hp])
	d.hide()
	await t.process_frame


## A player attacks with real dice: the dialog says what to roll, takes the d20 and the damage dice they rolled and
## applies the target's defenses; the players' saves against a breath weapon are typed in.
func _test_real_dice() -> void:
	t.section("real dice: what to roll, then the numbers rolled at the table")
	var enc: EncounterState = S.encounter
	for c in enc.creatures.duplicate():
		enc.remove_creature(c.id)
	var db := RulesDB.load_ruleset("srd-5.2.1", "-")
	var skel := _add(db, "skeleton", Vector2i(6, 5))
	var hero := CreatureState.create("Mira", 30)
	hero.is_player = true
	hero.position = Vector2i(5, 5)
	enc.add_creature(hero)
	var d := hud.open_attack(hero.id, skel.id)
	await t.process_frame
	d.record_of = func(c: CreatureState) -> Dictionary: return {"player": "Ana"} if c == hero else {}
	d.attack_option.select(d.options.size())
	d.custom_bonus.value = 5
	d.custom_dice.text = "1d8+3"
	d.custom_type.text = "bludgeoning"
	d.select_target(skel.id)
	t.check(d.ask_label.visible and d.ask_label.text.begins_with("🎲 Ask Ana (Mira) to roll d20+5 to hit")
		and d.ask_label.text.contains("1d8+3 bludgeoning"), "says who rolls what: %s" % d.ask_label.text)
	d.count_spin.value = 1
	d.d20_edit.text = "9"
	d.roll()
	t.check(d.results.size() == 1 and int(d.results[0]["roll"]["d20"]) == 9 and int(d.results[0]["roll"]["total"]) == 14
		and bool(d.results[0]["roll"]["hit"]), "their d20 9 + 5 = 14 hits AC 14")
	d.raw_edit.text = "4"
	d.raw_edit.text_changed.emit("4")
	t.check(int(d.total_spin.value) == 14 and d.defense_label.text.contains("[4+3]") and d.defense_label.text.contains("vulnerable"),
		"the die shows 4, + 3, doubled on a Skeleton: %s" % d.defense_label.text)
	var hp := skel.hp
	d.apply()
	t.check(skel.hp == maxi(0, hp - 14), "applied 14")
	d.d20_edit.text = "20"
	d.raw_edit.text = ""
	d.roll()
	t.check(bool(d.results[0]["roll"]["crit"]), "a 20 on their die is a critical hit")
	d.d20_edit.text = "1"
	d.roll()
	t.check(not bool(d.results[0]["roll"]["hit"]), "a 1 misses")
	t.check(AttackDialog.parse_d20s("17, 4 x 25") == [17, 4], "the d20s: only 1..20")
	d.hide()
	await t.process_frame
	var dragon := _add(db, "young-red-dragon", Vector2i(2, 2))
	d = hud.open_attack(dragon.id)
	await t.process_frame
	d.record_of = func(c: CreatureState) -> Dictionary: return {"player": "Ana"} if c == hero else {}
	d.select_attack("Fire Breath (Recharge 5–6)")
	d.set_save_targets([hero.id])
	d._update_ask()
	t.check(d.ask_label.text.begins_with("🎲 Ask Ana (Mira) for a Dexterity saving throw, DC 17"), "the players' save: %s" % d.ask_label.text)
	for row in d._save_rows:
		if row["id"] == hero.id:
			(row["typed"] as SpinBox).value = 18
	d.roll()
	t.check(bool(d.save_results[hero.id]["save"]["saved"]) and int(d.save_results[hero.id]["save"]["total"]) == 18, "their 18 saves")
	d.hide()
	await t.process_frame


## To hit first; the damage step and its numbers come with a hit, and the button says what it does.
func _test_steps() -> void:
	t.section("two steps")
	var enc: EncounterState = S.encounter
	for c in enc.creatures.duplicate():
		enc.remove_creature(c.id)
	var db := RulesDB.load_ruleset("srd-5.2.1", "-")
	var ogre := _add(db, "ogre", Vector2i(5, 5))
	var hero := CreatureState.create("Hero", 60)
	hero.is_player = true
	hero.ac = 14
	hero.position = Vector2i(7, 5)
	enc.add_creature(hero)
	var d := hud.open_attack(ogre.id, hero.id)
	await t.process_frame
	var ok := d.get_ok_button()
	t.check(not d.damage_step.visible and ok.disabled and ok.text == "Roll first", "at first only the to-hit step: %s" % ok.text)
	t.check(d.hit_rule.text.begins_with("d20 +") and d.hit_rule.text.contains("against AC 14"), "it says what is rolled: %s" % d.hit_rule.text)
	var hp := hero.hp
	d.confirmed.emit()
	t.check_eq(hero.hp, hp, "nothing is applied before the rolls")
	d.d20_edit.text = "2"
	d.d20_edit.text_changed.emit("2")
	t.check(not d.damage_step.visible and not ok.disabled and ok.text == "Missed: done", "a miss: no damage step, %s" % ok.text)
	d.d20_edit.text = "15"
	d.d20_edit.text_changed.emit("15")
	t.check(d.damage_step.visible and not d.deal_box.visible and ok.disabled and ok.text == "Roll the damage",
		"a hit: the damage step, still without a number")
	t.check(d.damage_rule.text.contains("2d8+4 bludgeoning"), "it says which dice: %s" % d.damage_rule.text)
	d.damage_button.pressed.emit()
	var total := int(d.total_spin.value)
	t.check(total >= 6 and d.deal_box.visible and ok.text == "Deal %d to Hero" % total and not ok.disabled, "rolled: %s" % ok.text)
	d.total_spin.value = 5
	t.check_eq(ok.text, "Deal 5 to Hero", "the DM changes it")
	d.confirmed.emit()
	t.check_eq(hero.hp, hp - 5, "and that is dealt")
	d.hide()
	await t.process_frame
	t.check_eq(AttackMath.typed_damage({"damage": [{"dice": "1d8+3", "type": "fire"}, {"dice": "2d6", "type": "cold"}]}, false, 10)["total"], 13,
		"two damage types: all dice and the bonus once")


## A phone's attack: everything filled in; the target or the numbers may change, then it is confirmed or declined.
func _test_review() -> void:
	t.section("a phone's attack to confirm")
	var enc: EncounterState = S.encounter
	for c in enc.creatures.duplicate():
		enc.remove_creature(c.id)
	var db := RulesDB.load_ruleset("srd-5.2.1", "-")
	var ogre := _add(db, "ogre", Vector2i(5, 5))
	var near := CreatureState.create("Near", 30)
	near.ac = 12
	near.position = Vector2i(7, 5)
	enc.add_creature(near)
	var steel := CreatureState.create("Steel", 30)
	steel.ac = 21
	steel.position = Vector2i(7, 6)
	enc.add_creature(steel)
	var o := AttackMath.monster_attacks(db.monster("ogre"))[0]
	var x := AttackMath.roll_attack(o, 12, "", null, 0, 0, 12)
	var dmg := AttackMath.roll_damage(o, false)
	var a := {"t": "attack", "target": near.id, "key": o["key"], "name": o["name"], "kind": o["kind"], "ruleset": db.id, "mode": "",
		"d20": 12, "total": x["total"], "hit": true, "crit": false, "dmg": dmg, "shown": 0, "extra": 0, "manual": false}
	var d := hud.open_attack_review({"creature": ogre.id, "attack": a})
	await t.process_frame
	var got := []
	d.reviewed.connect(func(outcome: Dictionary) -> void: got.append(outcome))
	var hp := near.hp
	t.check(d.target() == near and d.d20_edit.text == "12" and int(d.total_spin.value) == int(dmg["total"])
		and d.get_ok_button().text == "Deal %d to Near" % int(dmg["total"]), "target, roll and damage are there: %s" % d.get_ok_button().text)
	d.select_target(steel.id)
	t.check(d.get_ok_button().text == "Missed: done", "another target: the same d20 misses AC 21")
	d.select_target(near.id)
	t.check(int(d.total_spin.value) == int(dmg["total"]), "back: the same damage")
	d.total_spin.value = 3
	d.confirmed.emit()
	t.check(got.size() == 1 and got[0]["target"] == near.id and got[0]["damage"] == 3 and got[0]["hit"] and near.hp == hp,
		"confirmed: the outcome goes back, the window itself applies nothing")
	t.check(str(got[0]["text"]).contains("vs AC 12") and not str(got[0]["public"]).contains("AC"), "the players' line has no AC: %s" % got[0]["public"])
	d.hide()
	await t.process_frame
	d = hud.open_attack_review({"creature": ogre.id, "attack": a})
	d.reviewed.connect(func(outcome: Dictionary) -> void: got.append(outcome))
	d.custom_action.emit(&"decline")
	t.check(got.size() == 2 and got[1].is_empty(), "declined")
	await t.process_frame


func _test_ring_colors() -> void:
	var a := CreatureState.new()
	var near := CreatureState.new()
	var mid := CreatureState.new()
	var far := CreatureState.new()
	near.position = Vector2i(1, 0)
	mid.position = Vector2i(20, 0)
	far.position = Vector2i(40, 0)
	var tg := AttackTargeting.new()
	var opts: Array[Dictionary] = [{"name": "Sword", "kind": "melee"}, {"name": "Bow", "kind": "ranged", "range": [80, 150]}]
	tg.begin(S.encounter, a, opts)
	t.check(tg.ring_color(near) == AttackTargeting.OK_COLOR, "ring: in reach is green")
	t.check(tg.ring_color(mid) == AttackTargeting.WARN_COLOR, "ring: only long range (100 ft) is amber")
	t.check(tg.ring_color(far) == AttackTargeting.BAD_COLOR and not tg.reaches(far), "ring: out of range (200 ft) is red")
	var opts2: Array[Dictionary] = [{"name": "Sword", "kind": "melee"}, {"name": "Dagger", "kind": "ranged", "range": [20, 60]},
		{"name": "Bow", "kind": "ranged", "range": [80, 150]}, {"name": "Sacred Flame", "kind": "save", "range": [60]}]
	t.check(AttackDialog.first_reaching(opts2, a, mid) == 2, "the window opens on the bow at 100 ft, not the thrown dagger")
	var near2 := CreatureState.new()
	near2.position = Vector2i(4, 0)
	t.check(AttackDialog.first_reaching(opts2, a, near2) == 1, "20 ft: the dagger, first at normal range")
	var opts3: Array[Dictionary] = [{"name": "Mace", "kind": "melee"}, {"name": "Sacred Flame", "kind": "save", "range": [60]}]
	tg.options = opts3
	t.check(tg.ring_color(near2) == AttackTargeting.OK_COLOR and AttackDialog.first_reaching(opts3, a, near2) == 1,
		"a save cantrip in range counts")
	t.check(tg.ring_color(far) == AttackTargeting.BAD_COLOR, "...and not beyond its range")
	tg.end()
	tg.free()
