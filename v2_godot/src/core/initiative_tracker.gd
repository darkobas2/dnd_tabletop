class_name InitiativeTracker
extends RefCounted

## Initiative order and turn flow (V1 semantics); the active turn is tracked by id, so re-sorting never moves it
## once someone has acted. Until then (round 1, right after Start) the turn follows the top of the order, so
## the players' rolls entered after Start still begin the round on the highest initiative.

signal order_changed()
## (null, 0) when combat ends.
signal turn_changed(current_creature: CreatureState, round_num: int)
signal combat_state_changed(in_combat: bool)
## how: &"roll" (details = dice breakdown), &"manual" or &"clear".
signal initiative_changed(creature: CreatureState, how: StringName, details: String)

## Current order.
var combatants: Array[CreatureState] = []
var in_combat: bool = false
var round_number: int = 0
## "" outside combat.
var active_id: String = ""
## For deterministic rolls (tests).
var rng: RandomNumberGenerator = null
## False until the first next/prev turn (or a turn passed by a removal) of this combat.
var _turn_taken: bool = false


## Never changes whose turn it is.
func add_combatant(c: CreatureState) -> bool:
	if c == null or combatants.has(c):
		return false
	combatants.append(c)
	_sort()
	order_changed.emit()
	return true


## Removing the active one passes the turn to the next living combatant (wrapping starts a new round).
func remove_combatant(c: CreatureState) -> bool:
	var idx := combatants.find(c)
	if idx == -1:
		return false
	var was_active := in_combat and c.id == active_id
	var next_c: CreatureState = null
	var wrapped := false
	if was_active:
		var n := combatants.size()
		for k in range(1, n):
			var j := idx + k
			var cand := combatants[j % n]
			if not cand.is_dead():
				next_c = cand
				wrapped = j >= n
				break
	combatants.remove_at(idx)
	if combatants.is_empty():
		order_changed.emit()
		if in_combat:
			end_combat()
		return true
	order_changed.emit()
	if was_active:
		if wrapped:
			round_number += 1
		_turn_taken = true
		active_id = next_c.id if next_c != null else ""
		turn_changed.emit(next_c, round_number)
	return true


func has_combatant(c: CreatureState) -> bool:
	return combatants.has(c)


## Silent (loading); from_dict() restores the turn afterwards.
func set_combatants(list: Array[CreatureState]) -> void:
	combatants.assign(list)
	_sort()


func clear() -> void:
	combatants.clear()
	var was := in_combat
	in_combat = false
	round_number = 0
	active_id = ""
	order_changed.emit()
	if was:
		combat_state_changed.emit(false)
		turn_changed.emit(null, 0)


## Rolls the NPCs without initiative and returns the PCs still without one (the UI prompts for them).
## No-op when there are no combatants or combat is already running.
func start_combat() -> Array[CreatureState]:
	var pending: Array[CreatureState] = []
	if combatants.is_empty() or in_combat:
		return pending
	for c in combatants:
		if not c.initiative_rolled and not c.is_player:
			_roll_one(c)
	_sort()
	in_combat = true
	round_number = 1
	_turn_taken = false
	var first := _first_alive()
	active_id = first.id if first != null else ""
	combat_state_changed.emit(true)
	order_changed.emit()
	turn_changed.emit(first, round_number)
	return get_pending_players()


## Initiative values are kept (V1).
func end_combat() -> void:
	if not in_combat:
		return
	in_combat = false
	round_number = 0
	active_id = ""
	combat_state_changed.emit(false)
	order_changed.emit()
	turn_changed.emit(null, 0)


## Skips Dead creatures (Unconscious PCs keep their turn for death saves); null outside combat.
func next_turn() -> CreatureState:
	return _step(1)


func prev_turn() -> CreatureState:
	return _step(-1)


## null outside combat, and while nobody living is left (combat stays running until someone is healed or added).
func get_active() -> CreatureState:
	if not in_combat:
		return null
	for c in combatants:
		if c.id == active_id:
			return c
	return null


func get_active_index() -> int:
	if not in_combat:
		return -1
	for i in combatants.size():
		if combatants[i].id == active_id:
			return i
	return -1


func get_pending_players() -> Array[CreatureState]:
	var out: Array[CreatureState] = []
	for c in combatants:
		if c.is_player and not c.initiative_rolled:
			out.append(c)
	return out


## null clears. Re-sorts; the turn only moves while nobody has acted yet (see _reseat_turn).
func set_initiative(c: CreatureState, value: Variant) -> void:
	if c == null:
		return
	if c.set_initiative(value):
		initiative_changed.emit(c, &"manual" if c.initiative_rolled else &"clear", "")
	if combatants.has(c):
		_sort()
		order_changed.emit()
		_reseat_turn()


## 1d20 + initiative_modifier.
func roll_for(c: CreatureState) -> DiceRoller.RollResult:
	var res := _roll_one(c)
	if combatants.has(c):
		_sort()
		order_changed.emit()
		_reseat_turn()
	return res


func roll_npcs(only_missing: bool = false) -> Array[DiceRoller.RollResult]:
	var out: Array[DiceRoller.RollResult] = []
	for c in combatants:
		if c.is_player or (only_missing and c.initiative_rolled):
			continue
		out.append(_roll_one(c))
	_sort()
	order_changed.emit()
	_reseat_turn()
	return out


func clear_initiatives() -> void:
	for c in combatants:
		if c.set_initiative(null):
			initiative_changed.emit(c, &"clear", "")
	_sort()
	order_changed.emit()
	_reseat_turn()


func sort_order() -> void:
	_sort()
	order_changed.emit()
	_reseat_turn()


## active_id is null when none.
func to_dict() -> Dictionary:
	var d := {"in_combat": in_combat, "round": round_number}
	if active_id == "":
		d["active_id"] = null
	else:
		d["active_id"] = active_id
	return d


## Silent; an unknown active id falls back to the first living combatant.
func from_dict(d: Dictionary) -> void:
	var ic: Variant = d.get("in_combat", false)
	in_combat = (typeof(ic) == TYPE_BOOL and ic) and not combatants.is_empty()
	if not in_combat:
		round_number = 0
		active_id = ""
		return
	var r: Variant = d.get("round", 1)
	round_number = maxi(1, int(r) if typeof(r) in [TYPE_INT, TYPE_FLOAT] else 1)
	var aid: Variant = d.get("active_id")
	active_id = str(aid) if typeof(aid) == TYPE_STRING else ""
	_turn_taken = true # a restored fight keeps its turn wherever it was
	if get_active() == null:
		var first := _first_alive()
		active_id = first.id if first != null else ""


func is_turn_taken() -> bool:
	return _turn_taken


## TableHistory: [param members] fight, in the turn [param d] says (to_dict() + turn_taken). False when all of it
## already was so.
func restore(members: Array[CreatureState], d: Dictionary) -> bool:
	var before := [combatants.duplicate(), to_dict(), _turn_taken]
	combatants.assign(members)
	_sort()
	from_dict(d)
	_turn_taken = bool(d.get("turn_taken", true))
	var now := to_dict()
	if before == [combatants, now, _turn_taken]:
		return false
	order_changed.emit()
	if before[1]["in_combat"] != in_combat:
		combat_state_changed.emit(in_combat)
	if before[1] != now:
		turn_changed.emit(get_active(), round_number)
	return true


func _roll_one(c: CreatureState) -> DiceRoller.RollResult:
	var res := DiceRoller.roll_d20(c.initiative_modifier, rng, c.name)
	c.set_initiative(float(res.total))
	initiative_changed.emit(c, &"roll", res.details)
	return res


func _step(direction: int) -> CreatureState:
	if not in_combat or combatants.is_empty():
		return null
	var n := combatants.size()
	var cur := get_active_index()
	if cur == -1:
		cur = -1 if direction > 0 else n
	for k in range(1, n + 1):
		var raw := cur + k * direction
		var idx := posmod(raw, n)
		var c := combatants[idx]
		if c.is_dead():
			continue
		if direction > 0 and raw >= n:
			round_number += 1
		elif direction < 0 and raw < 0:
			round_number = maxi(1, round_number - 1)
		_turn_taken = true
		active_id = c.id
		turn_changed.emit(c, round_number)
		return c
	return get_active()


## Round 1 before anyone acted: the turn follows the top of the (re-sorted) order.
func _reseat_turn() -> void:
	if not in_combat or _turn_taken or round_number != 1:
		return
	var first := _first_alive()
	var fid := first.id if first != null else ""
	if fid != active_id:
		active_id = fid
		turn_changed.emit(first, round_number)


func _first_alive() -> CreatureState:
	for c in combatants:
		if not c.is_dead():
			return c
	return null


## Stable; un-rolled creatures sink to the bottom (V1 sorts None as -999).
func _sort() -> void:
	var keyed: Array = []
	for i in combatants.size():
		keyed.append([combatants[i], i])
	keyed.sort_custom(func(a: Array, b: Array) -> bool:
		var ca: CreatureState = a[0]
		var cb: CreatureState = b[0]
		if ca.initiative_rolled != cb.initiative_rolled:
			return ca.initiative_rolled
		if ca.initiative_rolled and ca.initiative != cb.initiative:
			return ca.initiative > cb.initiative
		if ca.initiative_modifier != cb.initiative_modifier:
			return ca.initiative_modifier > cb.initiative_modifier
		if ca.is_player != cb.is_player:
			return ca.is_player
		var nc := ca.name.naturalnocasecmp_to(cb.name)
		if nc != 0:
			return nc < 0
		return int(a[1]) < int(b[1])
	)
	var sorted: Array[CreatureState] = []
	for e: Array in keyed:
		sorted.append(e[0])
	combatants = sorted
