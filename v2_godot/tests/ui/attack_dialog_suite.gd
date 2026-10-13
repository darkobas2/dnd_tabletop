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
