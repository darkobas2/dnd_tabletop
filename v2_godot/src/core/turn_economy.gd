class_name TurnEconomy
extends RefCounted

## What each creature has spent of its turn in a fight (owned by the Session next to SpellTracker): the action, the
## bonus action, the reaction, the movement and the attacks of the Attack action. A creature's own turn start resets
## all of it. Attacks and casts fill it from the log and the spell tracker; moves of the creature whose turn it is
## cost their path. Like the spell rules it warns and never blocks, except movement: the DM's drag stops at what is
## left (free move with Shift) and a phone's move past it is refused.

## Something of [param creature_id] was spent or reset (the HUD redraws its pips, phones get their "me").
signal changed(creature_id: String)

const ACTION := "action"
const BONUS := "bonus"
const REACTION := "reaction"
## Conditions that leave a creature no movement.
const NO_MOVE: PackedStringArray = ["Grappled", "Restrained", "Paralyzed", "Petrified", "Stunned", "Unconscious", "Dead"]

var encounter: EncounterState = null
var sync: CharacterSync = null
## (creature id) -> TabletopPathfinder with the table's diagonal and corner rules; unset: the encounter's own.
var pathfinder_maker: Callable = Callable()

var _state: Dictionary = {} # creature id -> {action, bonus, reaction, moved, dash, attacks}

static var _attached: TurnEconomy = null


## The tracker attached to [param enc] (the open table's), or null.
static func for_encounter(enc: EncounterState) -> TurnEconomy:
	return _attached if enc != null and _attached != null and _attached.encounter == enc else null


func attach(enc: EncounterState, p_sync: CharacterSync) -> void:
	detach()
	if enc == null:
		return
	encounter = enc
	sync = p_sync
	enc.log_added.connect(_on_log)
	enc.initiative.turn_changed.connect(_on_turn)
	enc.initiative.combat_state_changed.connect(_on_combat_state)
	_attached = self


func detach() -> void:
	if encounter != null:
		for pair: Array in [[encounter.log_added, _on_log], [encounter.initiative.turn_changed, _on_turn],
				[encounter.initiative.combat_state_changed, _on_combat_state]]:
			var sig: Signal = pair[0]
			if sig.is_connected(pair[1]):
				sig.disconnect(pair[1])
	if _attached == self:
		_attached = null
	encounter = null
	sync = null
	_state.clear()


func in_combat() -> bool:
	return encounter != null and encounter.initiative.in_combat


## Whose turn it is ("" outside a fight).
func active_id() -> String:
	if not in_combat():
		return ""
	var a := encounter.initiative.get_active()
	return a.id if a != null else ""


## {action, bonus, reaction (true = spent), moved, dash, attacks, per_action, speed, left}.
func state_of(creature_id: String) -> Dictionary:
	var s: Dictionary = _state.get(creature_id, {}).duplicate()
	for k: String in [ACTION, BONUS, REACTION]:
		s[k] = bool(s.get(k, false))
	for k: String in ["moved", "dash", "attacks"]:
		s[k] = int(s.get(k, 0))
	s["per_action"] = attacks_per_action(creature_id)
	s["speed"] = speed_of(creature_id)
	s["left"] = maxi(0, int(s["speed"]) * (1 + int(s["dash"])) - int(s["moved"]))
	return s


## Walking speed now: 0 under a condition that stops movement, a linked character's with Exhaustion.
func speed_of(creature_id: String) -> int:
	var c := encounter.get_creature(creature_id) if encounter != null else null
	if c == null:
		return 0
	for cond in NO_MOVE:
		if c.has_condition(cond):
			return 0
	var model := _model(creature_id)
	return model.effective_speed() if model != null else maxi(0, c.speed)


## The feet [param creature_id] may still move this turn; its full speed when it is not its turn.
func movement_left(creature_id: String) -> int:
	if creature_id == "" or creature_id != active_id():
		return speed_of(creature_id)
	return int(state_of(creature_id)["left"])


## How far [param c] on [param enc] may be dragged now: what is left this turn, else its speed.
static func budget_for(enc: EncounterState, c: CreatureState) -> int:
	if c == null:
		return 0
	var t := for_encounter(enc)
	return t.movement_left(c.id) if t != null and enc.get_creature(c.id) == c else maxi(0, c.speed)


func attacks_per_action(creature_id: String) -> int:
	var model := _model(creature_id)
	return model.attacks_per_action() if model != null else 1


## Marks [param what] (ACTION, BONUS, REACTION) spent or not (the DM clicking a pip).
func set_spent(creature_id: String, what: String, on: bool) -> void:
	if not what in [ACTION, BONUS, REACTION]:
		return
	var s := _mine(creature_id)
	s[what] = on
	if what == ACTION and not on:
		s["attacks"] = 0
	changed.emit(creature_id)


## Dash: the action spent for another speed's worth of movement; refused (false) while the action is used (the DM
## gives it back on its pip for a second one, e.g. Action Surge).
func dash(creature_id: String) -> bool:
	var s := _mine(creature_id)
	if bool(s.get(ACTION, false)):
		return false
	s[ACTION] = true
	s["dash"] = int(s.get("dash", 0)) + 1
	changed.emit(creature_id)
	return true


## The DM gives the movement back (or takes it: [param feet] < 0 spends more).
func refund_movement(creature_id: String, feet: int) -> void:
	var s := _mine(creature_id)
	s["moved"] = maxi(0, int(s.get("moved", 0)) - feet)
	changed.emit(creature_id)


## What an attack with [param option] would break, as warnings.
func attack_warnings(creature_id: String, option: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	if creature_id == "" or creature_id != active_id():
		return out
	var s := state_of(creature_id)
	if bool(option.get("bonus_action", false)):
		if bool(s[BONUS]):
			out.append("the bonus action was used this turn")
	elif bool(s[ACTION]) and int(s["attacks"]) >= int(s["per_action"]):
		out.append("the action was used this turn" if int(s["attacks"]) == 0 else
			"all %d attacks of the action were made this turn" % int(s["per_action"]))
	return out


## What casting a spell taking [param cast] ("action", "bonus_action", "reaction", ...) would break, as warnings.
func cast_warnings(creature_id: String, cast: String) -> PackedStringArray:
	var out := PackedStringArray()
	if creature_id == "" or not in_combat():
		return out
	var what := _cast_slot(cast)
	if what == REACTION:
		if bool(state_of(creature_id)[REACTION]):
			out.append("the reaction was used this round")
	elif creature_id == active_id() and bool(state_of(creature_id)[what]):
		out.append("the %s was used this turn" % ("bonus action" if what == BONUS else "action"))
	return out


## The spell tracker cast a spell for [param creature_id].
func note_cast(creature_id: String, cast: String) -> void:
	if creature_id == "" or not in_combat():
		return
	var what := _cast_slot(cast)
	if what != REACTION and creature_id != active_id():
		return
	_mine(creature_id)[what] = true
	changed.emit(creature_id)


## The cost in feet of moving [param creature_id] from [param from] to [param to] along the table's paths (the
## straight distance when no path is found).
func move_cost(creature_id: String, from: Vector2i, to: Vector2i) -> int:
	if from == to:
		return 0
	var pf: TabletopPathfinder = pathfinder_maker.call(creature_id) if pathfinder_maker.is_valid() \
		else encounter.make_pathfinder(creature_id)
	if pf != null:
		pf.compute(from, TabletopPathfinder.distance_ft(from, to, pf.diagonal_rule) * 4 + 30)
		var cost := pf.cost_to(to)
		if cost >= 0:
			return cost
	return TabletopPathfinder.distance_ft(from, to)


## Why a phone's move of [param creature_id] to [param to] is too far ("" when it may go): only on its own turn.
func move_refusal(creature_id: String, to: Vector2i) -> String:
	var c := encounter.get_creature(creature_id) if encounter != null else null
	if c == null or creature_id != active_id():
		return ""
	var cost := move_cost(creature_id, c.position, to)
	var left := movement_left(creature_id)
	if cost <= left:
		return ""
	return "That is %d ft away; you have %d ft of movement left." % [cost, left]


## What every creature has spent, for TableHistory: {creature id: {...}}.
func spent_state() -> Dictionary:
	var out := {}
	for id: String in _state:
		if not (_state[id] as Dictionary).is_empty():
			out[id] = (_state[id] as Dictionary).duplicate()
	return out


func restore(state: Dictionary) -> void:
	var before := spent_state()
	_state = state
	for id: String in before.merged(state):
		if before.get(id, {}) != state.get(id, {}):
			changed.emit(id)


func _cast_slot(cast: String) -> String:
	match cast:
		"bonus_action":
			return BONUS
		"reaction":
			return REACTION
	return ACTION


func _mine(creature_id: String) -> Dictionary:
	if not _state.has(creature_id):
		_state[creature_id] = {}
	return _state[creature_id]


func _model(creature_id: String) -> CharacterModel:
	if sync == null or not sync.links.has(creature_id):
		return null
	var rec := sync.record(str(sync.links[creature_id]))
	if rec.is_empty():
		return null
	return CharacterModel.new(rec, RulesDB.load_ruleset(Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET)))


func _on_log(entry: Dictionary) -> void:
	if not in_combat() or encounter.restoring:
		return
	var data: Dictionary = entry.get("data", {}) if typeof(entry.get("data")) == TYPE_DICTIONARY else {}
	var id := str(data.get("id", ""))
	if id == "" or id != active_id():
		return
	match str(entry.get("type", "")):
		"movement":
			if str(data.get("source", "")) == "free" or typeof(data.get("from")) != TYPE_ARRAY or typeof(data.get("to")) != TYPE_ARRAY:
				return
			var a: Array = data["from"]
			var b: Array = data["to"]
			var s := _mine(id)
			s["moved"] = int(s.get("moved", 0)) + move_cost(id, Vector2i(int(a[0]), int(a[1])), Vector2i(int(b[0]), int(b[1])))
			changed.emit(id)
		"attack":
			var s := _mine(id)
			if bool(data.get("bonus_action", false)):
				s[BONUS] = true
			else:
				s[ACTION] = true
				s["attacks"] = int(s.get("attacks", 0)) + maxi(1, int(data.get("count", 1)))
			changed.emit(id)


func _on_turn(active: CreatureState, _round: int) -> void:
	if active == null or encounter.restoring:
		return
	_state.erase(active.id)
	changed.emit(active.id)


func _on_combat_state(_on: bool) -> void:
	if encounter.restoring:
		return
	var ids := _state.keys()
	_state.clear()
	for id: String in ids:
		changed.emit(id)
