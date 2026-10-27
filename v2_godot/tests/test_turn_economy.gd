extends "res://tests/lib/assertions.gd"

## TurnEconomy: action, bonus action, reaction and movement per turn, reset at the creature's turn start; Extra
## Attack by class level; movement by path cost, free moves not counted; conditions that stop movement.

const Rules := preload("res://tests/test_rules.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_extra_attack()
	_test_turns()
	finish()


func _test_extra_attack() -> void:
	section("Extra Attack")
	var db24 := RulesDB.load_ruleset("srd-5.2.1", "-")
	var db14 := RulesDB.load_ruleset("srd-5.1", "-")
	var per := func(db: RulesDB, plan: Array) -> int:
		return CharacterModel.new(Rules.char_rec(db.id, plan), db).attacks_per_action()
	check_eq([per.call(db24, [["fighter", 4]]), per.call(db24, [["fighter", 5]]), per.call(db24, [["fighter", 11]]),
		per.call(db24, [["fighter", 20]])], [1, 2, 3, 4], "2024 fighter: 1, 2 at 5th, 3 at 11th, 4 at 20th")
	check_eq([per.call(db14, [["fighter", 11]]), per.call(db14, [["ranger", 5]]), per.call(db14, [["wizard", 20]])], [3, 2, 1],
		"2014: fighter 11th 3, ranger 5th 2, wizard none")
	check_eq(per.call(db24, [["fighter", 5], ["paladin", 5]]), 2, "two classes' Extra Attack do not add up")
	var f := CharacterModel.new(Rules.char_rec("srd-5.2.1", [["fighter", 5]], {"STR": 16}, {"equipment": "longsword, 2 handaxes"}), db24)
	var by := {}
	for o in AttackMath.character_attacks(f):
		by[o["name"]] = o
	check_eq([by["Longsword"]["count"], by["Unarmed Strike"]["count"]], [2, 2], "a fighter's weapon attacks roll twice")


func _pc(nm: String, cell: Vector2i, speed: int, init: int) -> CreatureState:
	var c := CreatureState.create(nm, 20, 15)
	c.id = nm.to_lower()
	c.position = cell
	c.speed = speed
	c.set_initiative(init)
	return c


func _test_turns() -> void:
	section("turns")
	var enc := EncounterState.new()
	var list := []
	for c in [_pc("Ana", Vector2i(2, 2), 30, 20), _pc("Bo", Vector2i(10, 2), 25, 10)]:
		list.append(c.to_dict())
	enc.load_from_config({"creatures": list})
	enc.geometry = GridGeometry.new(20, Vector2(1000, 1000))
	enc.walls[Vector2i(3, 1)] = true
	enc.walls[Vector2i(3, 2)] = true
	enc.walls[Vector2i(3, 3)] = true
	var t := TurnEconomy.new()
	t.attach(enc, null)
	var seen := []
	t.changed.connect(func(id: String) -> void: seen.append(id))
	check_eq(t.movement_left("ana"), 30, "outside a fight: the full speed")
	enc.start_combat()
	check_eq(t.active_id(), "ana", "Ana acts first")
	var s := t.state_of("ana")
	check_eq([s["action"], s["bonus"], s["reaction"], s["left"]], [false, false, false, 30], "a fresh turn")

	enc.move_creature("ana", Vector2i(4, 2))
	check_eq(t.state_of("ana")["moved"], 25, "around the wall: 25 ft by the path (straight it would be 10)")
	enc.move_creature("ana", Vector2i(10, 10), &"free")
	check_eq(t.state_of("ana")["moved"], 25, "a free move (Shift) costs nothing")
	enc.move_creature("bo", Vector2i(11, 2))
	check_eq(t.state_of("bo")["moved"], 0, "another creature moved by the DM is not counted")
	check(t.move_refusal("ana", Vector2i(10, 11)) == "", "5 ft away with 5 left: allowed")
	check(t.move_refusal("ana", Vector2i(10, 12)) != "", "10 ft away with 5 left: refused")
	check_eq(t.move_refusal("bo", Vector2i(19, 19)), "", "not its turn: no movement limit")

	enc.log_event("attack", "Ana hits", {"id": "ana", "count": 1})
	s = t.state_of("ana")
	check_eq([s["action"], s["attacks"]], [true, 1], "an attack spends the action")
	check_eq(t.attack_warnings("ana", {}), PackedStringArray(["all 1 attacks of the action were made this turn"]),
		"a second attack warns")
	check_eq(t.attack_warnings("ana", {"bonus_action": true}), PackedStringArray(), "the bonus action is still there")
	enc.log_event("attack", "Ana off hand", {"id": "ana", "bonus_action": true})
	check(bool(t.state_of("ana")["bonus"]), "an off-hand attack spends the bonus action")
	t.note_cast("bo", "reaction")
	check(bool(t.state_of("bo")["reaction"]), "a reaction spell off-turn spends the reaction")
	check_eq(t.cast_warnings("bo", "reaction"), PackedStringArray(["the reaction was used this round"]), "a second one warns")
	t.note_cast("bo", "action")
	check(not bool(t.state_of("bo")["action"]), "an action spell off-turn is not counted")
	check(not t.dash("ana") and t.state_of("ana")["dash"] == 0, "no Dash after the action was used to attack")
	t.set_spent("ana", TurnEconomy.ACTION, false)
	check_eq([t.state_of("ana")["action"], t.state_of("ana")["attacks"]], [false, 0], "the DM gives the action back")
	check(t.dash("ana"), "Dash with the action")
	s = t.state_of("ana")
	check_eq([s["left"], s["dash"]], [35, 1], "Dash: another 30 ft")
	check(not t.dash("ana") and t.state_of("ana")["dash"] == 1 and t.state_of("ana")["left"] == 35,
		"pressing Dash again adds nothing")
	check(seen.has("ana") and seen.has("bo"), "changes are signalled per creature")

	enc.next_turn()
	check_eq(t.active_id(), "bo", "Bo's turn")
	check(bool(t.state_of("ana")["bonus"]), "Ana keeps what she spent until her own turn")
	check_eq([t.state_of("bo")["reaction"], t.movement_left("bo")], [false, 25], "Bo's turn start gives his reaction back")
	enc.set_condition("bo", "Grappled", true)
	check_eq(t.movement_left("bo"), 0, "grappled: speed 0")
	enc.set_condition("bo", "Grappled", false)
	enc.next_turn()
	check_eq([t.state_of("ana")["bonus"], t.state_of("ana")["moved"]], [false, 0], "round 2: Ana fresh again")
	enc.end_combat()
	check_eq(t.state_of("ana")["moved"], 0, "ending the fight clears everything")
	var ana := enc.get_creature("ana")
	var start := ana.position
	enc.start_combat()
	enc.move_creature("ana", start + Vector2i(3, 1))
	enc.next_turn()
	check_eq(enc.reset_combat(), 1, "Reset combat moves Ana back")
	check(ana.position == start and not enc.initiative.in_combat and enc.initiative.round_number == 0
		and enc.creatures.all(func(c: CreatureState) -> bool: return not c.initiative_rolled),
		"back at her starting cell, the fight over, every initiative roll cleared")
	t.detach()
