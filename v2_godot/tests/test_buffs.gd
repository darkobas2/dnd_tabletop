extends "res://tests/lib/assertions.gd"

## Buffs (src/core/rules/buffs.gd): what they change in the rolls (AC, attack and save dice, Advantage, the caster's extra
## damage, attackers' Disadvantage), that the creature's own numbers stay, who BuffTargetsDialog ticks, and that they end
## with the caster's Concentration, their duration and a rest.

var db24: RulesDB


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	db24 = RulesDB.load_ruleset("srd-5.2.1", "-")
	_test_numbers()
	_test_dialog()
	_test_ending()
	_test_custom()
	_test_phone()
	finish()


func _c(nm: String, cell: Vector2i, player: bool = true) -> CreatureState:
	var c := CreatureState.create(nm, 30)
	c.position = cell
	c.is_player = player
	c.ac = 14
	return c


func _test_numbers() -> void:
	section("what buffs change")
	var enc := EncounterState.new()
	var mira := _c("Mira", Vector2i(1, 1))
	var zed := CreatureState.from_dict(MonsterFields.creature_fields(db24.monster("zombie"), "srd-5.2.1"))
	zed.position = Vector2i(2, 1)
	enc.add_creature(mira, false)
	enc.add_creature(zed, false)
	Buffs.add(enc, mira, "bless", {"by": mira.id})
	Buffs.add(enc, mira, "shield-of-faith")
	check(Buffs.ac(mira) == 16 and mira.ac == 14, "Shield of Faith: AC 16 in the rolls, the creature's own AC stays 14")
	check(Buffs.attack_dice(mira) == "+1d4" and Buffs.save_dice(mira, "WIS") == "+1d4", "Bless: +1d4 on attacks and saves")
	check(Buffs.names(mira) == "Bless, Shield of Faith" and Buffs.text(mira).contains("+2 AC"), "named and explained")
	Buffs.add(enc, mira, "bless", {"by": mira.id})
	check(Buffs.list(mira).size() == 2, "a second Bless from the same caster replaces the first")
	var rng := RandomNumberGenerator.new()
	var o := {"name": "Mace", "bonus": 3, "kind": "melee", "damage": [{"dice": "1d6+1", "type": "bludgeoning"}]}
	var higher := 0
	for i in 200:
		rng.seed = i
		var plain := AttackMath.roll_attack(o, 10, "", rng)
		rng.seed = i
		var blessed := AttackMath.roll_attack(o, 10, "", rng, 0, 0, 0, false, 20, Buffs.attack_dice(mira))
		if int(blessed["total"]) > int(plain["total"]):
			higher += 1
	check(higher == 200, "a blessed attack roll is always 1 to 4 higher (%d of 200)" % higher)
	var typed := AttackMath.roll_attack(o, 10, "", rng, 0, 0, 12, false, 20, "+1d4")
	check(int(typed["total"]) >= 16 and int(typed["total"]) <= 19 and int(typed["d20"]) == 12, "with a real d20 12: 12 + 3 + 1d4")
	var save_hi := 0
	for i in 100:
		rng.seed = i
		var s := AttackMath.roll_save(mira, "WIS", 30, {}, rng)
		Buffs.remove_where(enc, mira, func(b: Dictionary) -> bool: return str(b["id"]) == "bless")
		rng.seed = i
		var p := AttackMath.roll_save(mira, "WIS", 30, {}, rng)
		Buffs.add(enc, mira, "bless", {"by": mira.id})
		if int(s["total"]) > int(p["total"]) and int(s["d20"]) == int(p["d20"]):
			save_hi += 1
	check(save_hi == 100, "a blessed save rolls the same d20 plus 1d4 (%d of 100)" % save_hi)
	Buffs.add(enc, mira, "haste")
	check(Buffs.ac(mira) == 18 and Buffs.save_advantage(mira, "DEX") and not Buffs.save_advantage(mira, "WIS"), "Haste: +2 AC more, Advantage on DEX saves")
	Buffs.add(enc, mira, "barkskin")
	check(Buffs.ac(mira, "srd-5.2.1") == 18 and Buffs.ac(mira, "srd-5.1") == 18, "Barkskin's minimum does not lower a higher AC")
	Buffs.remove_where(enc, mira, func(b: Dictionary) -> bool: return str(b["id"]) != "barkskin")
	check(Buffs.ac(mira, "srd-5.2.1") == 17 and Buffs.ac(mira, "srd-5.1") == 16, "Barkskin alone: AC 17 (2024), 16 (2014)")
	Buffs.remove_where(enc, mira, func(_b: Dictionary) -> bool: return true)
	Buffs.add(enc, zed, "hunters-mark", {"by": mira.id})
	var bo := _c("Bo", Vector2i(3, 1))
	enc.add_creature(bo, false)
	check(Buffs.damage_parts(mira, zed).size() == 1 and Buffs.damage_parts(bo, zed).is_empty(), "Hunter's Mark: +1d6 only on the caster's hits")
	check((Buffs.with_damage(o, mira, zed)["damage"] as Array).size() == 2 and (o["damage"] as Array).size() == 1, "added to a copy of the attack")
	Buffs.add(enc, mira, "blur")
	var sit := AttackMath.situation(zed, mira, o)
	check(str(sit["mode"]) == "dis" and str(sit["dis"]).contains("Blur"), "Blur: attackers have Disadvantage")
	Buffs.remove_where(enc, mira, func(_b: Dictionary) -> bool: return true)
	Buffs.add(enc, mira, "protection-from-evil-and-good")
	check(str(AttackMath.situation(zed, mira, o)["dis"]).contains("protected from undead") and AttackMath.situation(bo, mira, o)["dis"].is_empty(),
		"Protection from Evil and Good: the zombie (undead) has Disadvantage, Bo does not")
	Buffs.add(enc, bo, "slow")
	check(Buffs.ac(bo) == 12 and Buffs.save_dice(bo, "DEX") == "-2" and Buffs.save_dice(bo, "CON") == "", "Slow: -2 AC and DEX saves")
	Buffs.add(enc, bo, "bane")
	check(Buffs.attack_dice(bo) == "-1d4", "Bane: -1d4")
	check(enc.log.get_entries().any(func(e: Dictionary) -> bool: return str(e["text"]).begins_with("Bo: Slow")), "putting one on is logged")


func _test_dialog() -> void:
	section("who a buff lands on")
	var enc := EncounterState.new()
	var cleric := _c("Cleric", Vector2i(1, 1))
	var a := _c("Ana", Vector2i(2, 1))
	var b := _c("Bo", Vector2i(3, 1))
	var c := _c("Cy", Vector2i(9, 9))
	var d := _c("Di", Vector2i(12, 12))
	var gob := _c("Goblin", Vector2i(2, 2), false)
	for x in [cleric, a, b, c, d, gob]:
		enc.add_creature(x, false)
	var dlg := BuffTargetsDialog.new()
	root.add_child(dlg)
	check(dlg.open_for(enc, "bless", {"name": "Bless", "caster": cleric.id, "cast_id": "c1", "concentration": true, "ends_round": 11}), "opens for Bless")
	var names := dlg.chosen().map(func(id: String) -> String: return enc.get_creature(id).name)
	check(names == ["Cleric", "Ana", "Bo"], "the caster's side nearest first, up to 3: %s" % [names])
	check(dlg.apply() == 3 and Buffs.list(a)[0]["by"] == cleric.id and bool(Buffs.list(a)[0]["concentration"]) and int(Buffs.list(a)[0]["ends_round"]) == 11,
		"applied with the caster, Concentration and the end round")
	dlg.queue_free()
	var bane := BuffTargetsDialog.new()
	root.add_child(bane)
	bane.open_for(enc, "bane", {"name": "Bane", "caster": cleric.id})
	check(bane.chosen().is_empty(), "a curse ticks nobody")
	bane.queue_free()
	var sh := BuffTargetsDialog.new()
	root.add_child(sh)
	sh.open_for(enc, "shield", {"name": "Shield", "caster": a.id})
	check(sh.chosen() == [a.id], "Shield: the caster")
	sh.queue_free()
	check(not BuffTargetsDialog.new().open_for(enc, "fireball", {}), "Fireball is no buff")


func _test_ending() -> void:
	section("buffs end")
	var enc := EncounterState.new()
	var tr := SpellTracker.new()
	tr.attach(enc, null)
	var cleric := _c("Cleric", Vector2i(1, 1))
	var ana := _c("Ana", Vector2i(2, 1))
	enc.add_creature(cleric, false)
	enc.add_creature(ana, false)
	enc.set_condition(cleric.id, SpellTracker.CONDITION, true)
	Buffs.add(enc, ana, "bless", {"name": "Bless", "by": cleric.id, "concentration": true})
	Buffs.add(enc, ana, "longstrider", {"name": "Longstrider", "by": cleric.id})
	enc.set_condition(cleric.id, SpellTracker.CONDITION, false)
	check(Buffs.names(ana) == "Longstrider", "the caster's Concentration ends: Bless goes, Longstrider stays")
	enc.initiative.add_combatant(cleric)
	enc.initiative.add_combatant(ana)
	cleric.initiative = 20
	cleric.initiative_rolled = true
	ana.initiative = 10
	ana.initiative_rolled = true
	enc.initiative.start_combat()
	Buffs.add(enc, ana, "shield", {"name": "Shield", "by": ana.id, "ends_round": enc.initiative.round_number + 1})
	for i in 3:
		if Buffs.names(ana).contains("Shield"):
			enc.initiative.next_turn()
	check(not Buffs.names(ana).contains("Shield") and enc.initiative.round_number == 2, "Shield ends when its caster's next turn starts (round %d)" % enc.initiative.round_number)
	tr.pass_time(0, PackedStringArray(), true)
	check(Buffs.list(ana).is_empty(), "a Long Rest ends the rest")
	tr.detach()


## A temporary bonus the DM types (✨ Buffs → ＋ Temporary bonus…): AC, attack, saves, damage on its hits, for N rounds.
func _test_custom() -> void:
	section("a temporary bonus")
	var enc := EncounterState.new()
	var mira := _c("Mira", Vector2i(1, 1))
	var gob := _c("Goblin", Vector2i(2, 1), false)
	enc.add_creature(mira, false)
	enc.add_creature(gob, false)
	var r := Buffs.custom_rule(2, "1", "1d4", "2", "fire")
	check(r["text"] == "+2 AC, +1 to attack rolls, +1d4 to saving throws, +2 fire damage on its hits", "its text: %s" % r["text"])
	Buffs.add(enc, mira, Buffs.CUSTOM, {"name": "Ring of Protection", "rule": r})
	check(Buffs.ac(mira) == 16 and Buffs.attack_dice(mira) == "+1" and Buffs.save_dice(mira, "CON") == "+1d4", "AC 16, +1 to hit, +1d4 saves")
	var parts := Buffs.damage_parts(mira, gob)
	check(parts.size() == 1 and parts[0]["dice"] == "2" and parts[0]["type"] == "fire" and Buffs.damage_parts(gob, mira).is_empty(),
		"+2 fire on Mira's own hits, nobody else's")
	Buffs.add(enc, mira, Buffs.CUSTOM, {"name": "Cursed", "rule": Buffs.custom_rule(-1, "", "", "")})
	check(Buffs.list(mira).size() == 2 and Buffs.ac(mira) == 15, "a second one with another name stacks (-1 AC)")
	check(Buffs.custom_rule(0, "x", "", "")["text"] == "no change", "nonsense is no bonus")
	var d := CustomBuffDialog.new()
	root.add_child(d)
	check(d.open_for(enc, gob), "the dialog opens")
	check(d.validate().contains("at least one"), "nothing entered: refused")
	d.attack_edit.text = "abc"
	check(d.validate().contains("Not a number"), "bad dice: refused")
	d.attack_edit.text = "+2"
	d.ac_spin.value = 1
	d.rounds_spin.value = 3
	d.name_edit.text = "Potion"
	check(d.add() and Buffs.names(gob) == "Potion" and Buffs.ac(gob) == 15 and int(Buffs.list(gob)[0]["rounds_left"]) == 3,
		"added: Potion, +1 AC, for 3 rounds (out of a fight)")
	d.queue_free()


## The phones see them: the own character's buffs with what they do and how long, its AC with them, and buff names on
## the characters' tokens (never a monster's) in the public snapshot.
func _test_phone() -> void:
	section("the phones show buffs")
	var enc := EncounterState.new()
	var mira := _c("Mira", Vector2i(1, 1))
	var gob := _c("Goblin", Vector2i(2, 1), false)
	enc.add_creature(mira, false)
	enc.add_creature(gob, false)
	var me := PlayerProjection.me(enc, mira, {"ruleset": "srd-5.2.1"}, {}, PackedStringArray())
	check((me["character"]["buffs"] as Array).is_empty() and int(me["character"]["ac_buffed"]) == 14, "no buffs: AC 14")
	check(not PlayerViewState.creature_entry(mira).has("buffs"), "no buffs: no key on the token")
	Buffs.add(enc, mira, "shield-of-faith", {"by": mira.id, "concentration": true})
	Buffs.add(enc, mira, Buffs.CUSTOM, {"name": "Potion", "rule": Buffs.custom_rule(0, "1", "", ""), "rounds_left": 3})
	me = PlayerProjection.me(enc, mira, {"ruleset": "srd-5.2.1"}, {}, PackedStringArray())
	var b: Array = me["character"]["buffs"]
	check(b.size() == 2 and b[0]["name"] == "Shield of Faith" and str(b[0]["text"]).contains("+2 AC") and b[0]["left"] == "while the caster concentrates",
		"Shield of Faith with its text and duration: %s" % [b])
	check(b[1]["left"] == "3 rounds" and int(me["character"]["ac_buffed"]) == 16 and int(me["character"]["ac"]) == 14, "Potion 3 rounds; AC 16 with buffs, 14 own")
	Buffs.add(enc, gob, "bane", {"by": mira.id})
	check(PlayerViewState.creature_entry(mira)["buffs"] == ["Shield of Faith", "Potion"], "a character's buff names in the snapshot")
	check(not PlayerViewState.creature_entry(gob).has("buffs"), "a monster's buffs stay with the DM")
