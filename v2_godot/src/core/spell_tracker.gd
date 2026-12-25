class_name SpellTracker
extends RefCounted

## Spells at the open table (owned by the Session next to CharacterSync): a cast spends its slot, starts Concentration
## (ending the one before) and gives the area as a MapEffect; the Constitution save after damage; Concentration ends on a
## failed save, at 0 HP or with an incapacitating condition, taking its areas along; durations run out by initiative round;
## an emanation moves with its creature.

## A concentrating creature took damage: info = {creature_id, name, dc, damage, spell, bonus (int, or null when unknown),
## disadvantage}.
signal concentration_check(info: Dictionary)
## A spell ran out or a concentration ended on its own (the HUD toasts it).
signal message(text: String, kind: StringName)
## [param creature_id] cast a spell taking [param cast] ("action", "bonus_action", "reaction", ...) in a fight.
signal cast_noted(creature_id: String, cast: String)

const CONDITION := "Concentrating"

var encounter: EncounterState = null
var sync: CharacterSync = null
var last_error: String = ""

var _concentrating: Dictionary = {} # creature id -> true while it has the condition
var _turn_casts: Dictionary = {} # creature id -> {turn: "round:active id", casts: [{slot, bonus, action_cantrip}]}
var _last_round := 0
var _ending_logged := false
var _table := ""


func attach(enc: EncounterState, p_sync: CharacterSync) -> void:
	detach()
	if enc == null:
		return
	encounter = enc
	sync = p_sync
	_table = CharacterLink.folder_key(enc.folder)
	for c in enc.creatures:
		if c.has_condition(CONDITION):
			_concentrating[c.id] = true
	_last_round = enc.initiative.round_number
	enc.creature_changed.connect(_on_creature_changed)
	enc.creature_removed.connect(_on_creature_removed)
	enc.concentration_check.connect(_on_check)
	enc.initiative.turn_changed.connect(_on_turn)
	enc.initiative.combat_state_changed.connect(_on_combat_state)
	enc.concentration_dc_rule = concentration_dc


func detach() -> void:
	if encounter != null:
		for pair: Array in [[encounter.creature_changed, _on_creature_changed], [encounter.creature_removed, _on_creature_removed],
				[encounter.concentration_check, _on_check], [encounter.initiative.turn_changed, _on_turn],
				[encounter.initiative.combat_state_changed, _on_combat_state]]:
			var sig: Signal = pair[0]
			if sig.is_connected(pair[1]):
				sig.disconnect(pair[1])
		encounter.concentration_dc_rule = Callable()
	encounter = null
	sync = null
	_concentrating.clear()
	_turn_casts.clear()
	_last_round = 0
	_table = ""


## The ruleset of the table's monsters: the one most of the linked characters use, else the default.
func table_ruleset() -> String:
	var counts := {}
	if sync != null:
		for cid: String in sync.links:
			var rs := Coerce.to_str(sync.record(str(sync.links[cid])).get("ruleset"), RulesDB.DEFAULT_RULESET)
			counts[rs] = int(counts.get(rs, 0)) + 1
	var best := RulesDB.DEFAULT_RULESET
	for rs: String in counts:
		if int(counts[rs]) > int(counts.get(best, 0)):
			best = rs
	return best


## The Constitution save DC to keep concentrating after [param damage]: max(10, half the damage), capped at 30 under the
## creature's 2024 rules.
func concentration_dc(c: CreatureState, damage: int) -> int:
	var db := _db_for(c)
	var dc := maxi(Coerce.to_int(db.rule("concentration_dc_min"), 10), floori(damage / 2.0))
	var cap: Variant = db.rule("concentration_dc_max")
	return mini(dc, Coerce.to_int(cap, dc)) if cap != null else dc


## Casts a spell. [param spec]: {character_id (its creature on the table, if any, is the caster) | creature_id (any
## creature: the DM gives dc, attack, mod, char_level, ruleset), spell (id), option ({kind, level} from
## SpellMath.cast_options, or kind "free"), class (optional)}. Spends the slot, ends the caster's Concentration on another
## spell and starts this one, logs the cast. Returns {ok, error, effect: the area to place (null: none; an emanation is
## already on the map, "placed" true), info: the spell details, self: the area starts at the caster}.
func cast(spec: Dictionary) -> Dictionary:
	var cid := Coerce.to_str(spec.get("character_id"), "")
	var cs: CharacterSync = sync if sync != null else CharacterSync.new()
	var creature: CreatureState = null
	if encounter != null:
		if cid != "":
			creature = cs.creature_for(cid)
		elif spec.has("creature_id"):
			creature = encounter.get_creature(str(spec["creature_id"]))
	var rec: Dictionary = {}
	if cid != "":
		rec = cs.live_record(cid)
		if rec.is_empty():
			return _fail(cs.last_error)
	var ruleset := Coerce.to_str(rec.get("ruleset"), Coerce.to_str(spec.get("ruleset"), table_ruleset()))
	var db := RulesDB.load_ruleset(ruleset)
	var spell := db.spell(Coerce.to_str(spec.get("spell"), ""))
	if spell.is_empty():
		return _fail("unknown spell %s" % spec.get("spell", ""))
	var option: Dictionary = spec.get("option", {}) if typeof(spec.get("option")) == TYPE_DICTIONARY else {}
	var base := Coerce.to_int(spell.get("level"), 0)
	var level := maxi(base, Coerce.to_int(option.get("level"), base))
	var who := creature.name if creature != null else Coerce.to_str(rec.get("name"), "")
	var info := {"id": str(spell["id"]), "ruleset": db.id, "name": str(spell.get("name", spell["id"])), "level": level,
		"base_level": base, "caster": creature.id if creature != null else "", "character": cid,
		"cast_id": CreatureState.generate_uuid().left(8), "concentration": Coerce.to_bool(spell.get("concentration"), false),
		"duration": duration_text(spell), "char_level": maxi(1, Coerce.to_int(spec.get("char_level"), 1)),
		"dc": Coerce.to_int(spec.get("dc"), 13), "attack": Coerce.to_int(spec.get("attack"), 5),
		"mod": Coerce.to_int(spec.get("mod"), 0), "caster_name": who}
	if not rec.is_empty():
		var model := CharacterModel.new(rec, db)
		var sc := SpellMath.casting_for(model, str(spell["id"]), Coerce.to_str(spec.get("class"), ""))
		info["char_level"] = maxi(1, model.total_level())
		if not sc.is_empty():
			info["dc"] = int(sc["save_dc"])
			info["attack"] = int(sc["attack"])
			info["mod"] = model.ability_mod(str(sc["ability"]))
			info["class"] = str(sc["class"])
	var rounds := SpellMath.duration_rounds(spell)
	if rounds > 0:
		if encounter != null and encounter.initiative.in_combat:
			info["ends_round"] = encounter.initiative.round_number + rounds
		else:
			info["rounds_left"] = rounds
	var line := "%s casts %s (%s)" % [who if who != "" else "Someone", info["name"], _how(option, level)]
	if bool(info["concentration"]):
		if creature != null and creature.has_condition(CONDITION):
			end_concentration(creature.id, "casting %s" % info["name"])
	if cid != "":
		var conc := _concentration_entry(info) if bool(info["concentration"]) else {}
		var change := func(r: Dictionary) -> Dictionary:
			var paid := spent(r, option, CharacterModel.new(r, db))
			return with_concentration(paid, conc) if not conc.is_empty() else paid
		var changed := JSON.stringify(change.call(rec.duplicate(true))) != JSON.stringify(rec)
		var err := cs.edit(cid, change, line, "spell")
		if err != OK:
			return _fail(cs.last_error)
		if not changed and encounter != null and creature != null:
			encounter.log_event("spell", line, {"id": creature.id, "spell": info["id"], "level": level})
	elif encounter != null:
		encounter.log_event("spell", line, {"id": creature.id if creature != null else "", "spell": info["id"], "level": level})
	if bool(info["concentration"]) and creature != null and not creature.has_condition(CONDITION):
		encounter.set_condition(creature.id, CONDITION, true)
	_note_cast(creature, spell, option)
	var area := SpellMath.area_of(spell)
	var out := {"ok": true, "error": "", "effect": null, "placed": false, "info": info, "self": bool(area.get("self", false)),
		"buff": Buffs.is_buff(str(info["id"]))}
	if encounter != null and SpellSummons.conjures(info["id"]):
		out["summon"] = SpellSummons.summon(encounter, creature, info)
	if area.is_empty():
		return out
	var center := Vector2.ZERO
	if creature != null:
		center = Vector2(creature.position) + Vector2.ONE * (creature.get_footprint() * 0.5)
	var e := SpellMath.make_effect(spell, info, center)
	e.name = str(info["name"])
	if str(area["shape"]) == MapEffect.EMANATION and creature != null and encounter != null:
		e.anchor_to(creature)
		if not bool(area["anchored"]):
			# A stationary emanation (Tiny Hut, Globe of Invulnerability) keeps the caster's space but stays put.
			e.anchor_id = ""
		encounter.add_effect(e)
		out["placed"] = true
	out["effect"] = e
	return out


## The edition's limits on casting [param spell] with [param option] now, as warnings (decision D6: never a block): 2024
## one spell slot per turn; 2014 a bonus-action spell allows only an action cantrip besides it in the same turn.
func turn_warnings(creature_id: String, spell: Dictionary, option: Dictionary, db: RulesDB) -> PackedStringArray:
	var out := PackedStringArray()
	if encounter == null or creature_id == "" or not encounter.initiative.in_combat:
		return out
	var mine: Dictionary = _turn_casts.get(creature_id, {})
	if str(mine.get("turn", "")) != _turn_key():
		return out
	var casts: Array = mine.get("casts", [])
	var slot := str(option.get("kind", "")) in ["slot", "pact"]
	if Coerce.to_int(db.rule("spell_slots_per_turn"), 0) == 1 and slot \
			and casts.any(func(c: Dictionary) -> bool: return bool(c["slot"])):
		out.append("a spell slot was spent this turn already: one per turn")
	if Coerce.to_bool(db.rule("bonus_action_spell_rule"), false):
		var action_cantrip := Coerce.to_int(spell.get("level"), 0) == 0 and str(spell.get("cast", "")) == "action"
		if casts.any(func(c: Dictionary) -> bool: return bool(c["bonus"])) and not action_cantrip:
			out.append("a bonus-action spell was cast this turn: only a cantrip with a casting time of an action now")
		elif str(spell.get("cast", "")) == "bonus_action" \
				and casts.any(func(c: Dictionary) -> bool: return not bool(c["action_cantrip"])):
			out.append("a spell was cast this turn: a bonus-action spell allows only an action cantrip besides it")
	return out


## The spells cast this turn and the last round seen, for TableHistory.
func turn_casts() -> Dictionary:
	return _turn_casts.duplicate(true)


func last_round() -> int:
	return _last_round


func restore(casts: Dictionary, p_last_round: int) -> void:
	_turn_casts = casts
	_last_round = p_last_round
	_concentrating.clear()
	for c in encounter.creatures:
		if c.has_condition(CONDITION):
			_concentrating[c.id] = true


func _turn_key() -> String:
	var active := encounter.initiative.get_active()
	return "%d:%s" % [encounter.initiative.round_number, active.id if active != null else ""]


func _note_cast(c: CreatureState, spell: Dictionary, option: Dictionary) -> void:
	if c == null or encounter == null or not encounter.initiative.in_combat:
		return
	var key := _turn_key()
	var mine: Dictionary = _turn_casts.get(c.id, {})
	if str(mine.get("turn", "")) != key:
		mine = {"turn": key, "casts": []}
	(mine["casts"] as Array).append({"slot": str(option.get("kind", "")) in ["slot", "pact"],
		"bonus": str(spell.get("cast", "")) == "bonus_action",
		"action_cantrip": Coerce.to_int(spell.get("level"), 0) == 0 and str(spell.get("cast", "")) == "action"})
	_turn_casts[c.id] = mine
	cast_noted.emit(c.id, str(spell.get("cast", "action")))


## A copy of [param rec] with the slot of [param option] spent (a cantrip, ritual or free cast spends nothing).
static func spent(rec: Dictionary, option: Dictionary, model: CharacterModel) -> Dictionary:
	var st: Dictionary = rec.get("state", {}) if typeof(rec.get("state")) == TYPE_DICTIONARY else {}
	var lvl := Coerce.to_int(option.get("level"), 0)
	match str(option.get("kind", "")):
		"slot":
			var used := CharacterEdits.nine(st.get("slots_used"))
			return CharacterEdits.with_slots_used(rec, lvl, int(used[clampi(lvl - 1, 0, 8)]) + 1, model) if lvl >= 1 else rec
		"pact":
			return CharacterEdits.with_pact_used(rec, Coerce.to_int(st.get("pact_used"), 0) + 1, model)
		"arcanum":
			return CharacterEdits.with_arcanum_used(rec, lvl, true)
	return rec


## state.concentration set ({} clears it).
static func with_concentration(rec: Dictionary, entry: Dictionary) -> Dictionary:
	var out := rec.duplicate(true)
	var st: Dictionary = out.get("state", {}) if typeof(out.get("state")) == TYPE_DICTIONARY else {}
	if entry.is_empty():
		st["concentration"] = null
	else:
		st["concentration"] = entry.duplicate(true)
	out["state"] = st
	return out


## The character's concentration ({} when none): {cast_id, spell, name, level, ends_round | rounds_left, table, creature}.
static func concentration_of(rec: Dictionary) -> Dictionary:
	var st: Dictionary = rec.get("state", {}) if typeof(rec.get("state")) == TYPE_DICTIONARY else {}
	var c: Variant = st.get("concentration")
	return c if typeof(c) == TYPE_DICTIONARY else {}


## The spell [param creature_id] concentrates on here ("" when unknown).
func concentration_spell(creature_id: String) -> String:
	var cid := sync.character_of(creature_id) if sync != null else ""
	if cid != "":
		var conc := concentration_of(sync.record(cid))
		if not conc.is_empty() and str(conc.get("table", "")) in [_table, ""]:
			return str(conc.get("name", ""))
	if encounter != null:
		for e in encounter.effects:
			var s := e.spell()
			if str(s.get("caster", "")) == creature_id and Coerce.to_bool(s.get("concentration"), false):
				return str(s.get("name", e.name))
	return ""


## Ends [param creature_id]'s Concentration (its spell's areas go too); [param why] is logged ("casting Haste").
func end_concentration(creature_id: String, why: String = "") -> bool:
	var c := encounter.get_creature(creature_id) if encounter != null else null
	if c == null or not c.has_condition(CONDITION):
		return false
	var spell := concentration_spell(creature_id)
	encounter.log_event("spell", "%s ends concentration%s%s" % [c.name, " on " + spell if spell != "" else "",
		" (%s)" % why if why != "" else ""], {"id": creature_id, "spell": spell})
	_ending_logged = true
	encounter.set_condition(creature_id, CONDITION, false)
	_ending_logged = false
	return true


## The Constitution save after damage: [param kept] or not, with the roll's [param total] (-1: ticked by the DM).
func resolve_check(creature_id: String, kept: bool, total: int = -1, dc: int = 0) -> void:
	var c := encounter.get_creature(creature_id) if encounter != null else null
	if c == null:
		return
	var spell := concentration_spell(creature_id)
	var on := " on " + spell if spell != "" else ""
	var vs := " (%d vs DC %d)" % [total, dc] if total >= 0 and dc > 0 else (" (DC %d)" % dc if dc > 0 else "")
	if kept:
		encounter.log_event("spell", "%s keeps concentrating%s%s" % [c.name, on, vs], {"id": creature_id, "dc": dc, "roll": total})
		return
	encounter.log_event("spell", "%s loses concentration%s%s" % [c.name, on, vs], {"id": creature_id, "dc": dc, "roll": total})
	if c.has_condition(CONDITION):
		_ending_logged = true
		encounter.set_condition(creature_id, CONDITION, false)
		_ending_logged = false


## Applies a resolved area spell: [param rows] [{id, amount, heal, saved (null: no save), condition}] through the
## encounter (one log line per creature), then one summary line; [param remove] takes the area off the map.
func apply_resolve(effect_id: String, rows: Array, summary: String, remove: bool = false) -> int:
	if encounter == null:
		return 0
	var n := 0
	for r: Variant in rows:
		if typeof(r) != TYPE_DICTIONARY:
			continue
		var id := str(r.get("id", ""))
		var amount := Coerce.to_int(r.get("amount"), 0)
		if encounter.get_creature(id) == null:
			continue
		if Coerce.to_bool(r.get("heal"), false):
			if amount > 0 and not encounter.heal(id, amount).is_empty():
				n += 1
		elif amount > 0 and not encounter.damage(id, amount).is_empty():
			n += 1
		var cond := Coerce.to_str(r.get("condition"), "")
		if cond != "" and encounter.get_creature(id) != null and not encounter.get_creature(id).is_dead():
			encounter.set_condition(id, cond, true)
	if summary != "":
		encounter.log_event("spell", summary, {"effect": effect_id})
	if remove:
		encounter.remove_effect(effect_id)
	return n


## Rounds left of a spell entry (an effect's spell details or a character's concentration): rounds_left, else ends_round
## minus the current round; -1 when its time is not counted (until dispelled, special).
func rounds_left(entry: Dictionary) -> int:
	if Coerce.to_num(entry.get("rounds_left")) != null:
		return maxi(0, Coerce.to_int(entry["rounds_left"], 0))
	if Coerce.to_num(entry.get("ends_round")) != null:
		var now := encounter.initiative.round_number if encounter != null else 0
		return maxi(0, Coerce.to_int(entry["ends_round"], 0) - now)
	return -1


## [param rounds] pass on the table (a rest: 600 for a Short Rest, 4800 for a Long Rest): spells whose time runs out end
## (their areas and Concentration go), and the resting characters [param resting] stop concentrating where the rest ends
## it ([param long]: always, they sleep).
func pass_time(rounds: int, resting: PackedStringArray, long: bool) -> void:
	if encounter == null:
		return
	var why := "Long Rest" if long else "Short Rest"
	Buffs.remove_everywhere(encounter, func(b: Dictionary) -> bool:
		return long or (b.has("rounds_left") and int(b["rounds_left"]) <= rounds) or b.has("ends_round"))
	for e: MapEffect in encounter.effects.duplicate():
		var left := rounds_left(e.spell())
		if left >= 0 and left <= rounds and encounter.get_effect(e.id) != null:
			_expire_effect(e)
	var cs: CharacterSync = sync if sync != null else CharacterSync.new()
	for id in resting:
		var c := cs.creature_for(id)
		if c == null or not c.has_condition(CONDITION):
			continue
		var left := rounds_left(concentration_of(cs.record(id)))
		if long or (left >= 0 and left <= rounds):
			end_concentration(c.id, why)


## Ends the character's concentration (the sheet's End button): at the table through its creature, else in the file.
func end_character_concentration(character_id: String, p_sync: CharacterSync = null) -> Error:
	var cs: CharacterSync = p_sync if p_sync != null else (sync if sync != null else CharacterSync.new())
	var c := cs.creature_for(character_id)
	if c != null and encounter != null and c.has_condition(CONDITION):
		return OK if end_concentration(c.id) else FAILED
	return cs.edit(character_id, func(r: Dictionary) -> Dictionary: return with_concentration(r, {}), "", "spell", true)


func _on_check(c: CreatureState, dc: int, damage: int) -> void:
	var rec := _record_of(c)
	concentration_check.emit({"creature_id": c.id, "name": c.name, "dc": dc, "damage": damage,
		"spell": concentration_spell(c.id), "bonus": SaveRolls.bonus(c, "CON", rec),
		"disadvantage": SaveRolls.has_disadvantage(rec)})


func _on_creature_changed(c: CreatureState, what: StringName) -> void:
	if encounter.restoring:
		return
	match what:
		&"conditions":
			var has := c.has_condition(CONDITION)
			if has:
				_concentrating[c.id] = true
			elif _concentrating.has(c.id):
				_concentrating.erase(c.id)
				_concentration_ended(c)
		&"position", &"stats":
			_follow(c)


func _on_creature_removed(c: CreatureState) -> void:
	_concentrating.erase(c.id)
	if encounter.restoring:
		return
	SpellSummons.dismiss(encounter, c.id)
	for e: MapEffect in encounter.effects.duplicate():
		var s := e.spell()
		if (e.shape == MapEffect.EMANATION and e.anchor_id == c.id) \
				or (str(s.get("caster", "")) == c.id and Coerce.to_bool(s.get("concentration"), false)):
			encounter.remove_effect(e.id)


## The creature lost Concentrating: its concentration spell's areas go and its character forgets the spell.
func _concentration_ended(c: CreatureState) -> void:
	var spell := concentration_spell(c.id)
	var gone := Buffs.remove_everywhere(encounter, func(b: Dictionary) -> bool:
		return str(b.get("by", "")) == c.id and bool(b.get("concentration", false)))
	if not gone.is_empty():
		encounter.log_event("spell", "Ends: " + ", ".join(gone), {"id": c.id})
	for e: MapEffect in encounter.effects.duplicate():
		var s := e.spell()
		if str(s.get("caster", "")) == c.id and Coerce.to_bool(s.get("concentration"), false):
			encounter.remove_effect(e.id)
	SpellSummons.dismiss(encounter, c.id, "", true)
	var cid := sync.character_of(c.id) if sync != null else ""
	if cid != "" and not concentration_of(sync.record(cid)).is_empty():
		sync.edit(cid, func(r: Dictionary) -> Dictionary: return with_concentration(r, {}), "", "spell", true)
	if not _ending_logged and spell != "":
		encounter.log_event("spell", "%s's concentration on %s ends" % [c.name, spell], {"id": c.id, "spell": spell})
		message.emit("%s's concentration on %s ends." % [c.name, spell], &"info")


## Emanations move (and resize) with their creature.
func _follow(c: CreatureState) -> void:
	var n := c.get_footprint()
	var center := Vector2(c.position) + Vector2.ONE * (n * 0.5)
	for e in encounter.effects:
		if e.shape == MapEffect.EMANATION and e.anchor_id == c.id and (e.get_center() != center or e.anchor_size != n):
			encounter.update_effect(e.id, {"position": center - Vector2(0.5, 0.5),
				MapEffect.EMANATION_KEY: {"creature": c.id, "footprint": n}}, false)


## Durations end at the start of the caster's turn of the last round (or that round's first turn when the caster is out
## of the fight).
func _on_turn(active: CreatureState, round_num: int) -> void:
	if encounter == null or round_num <= 0 or encounter.restoring:
		return
	_last_round = round_num
	for e: MapEffect in encounter.effects.duplicate():
		var s := e.spell()
		if Coerce.to_num(s.get("ends_round")) != null and _due(Coerce.to_int(s["ends_round"], 0), round_num, active,
				str(s.get("caster", ""))):
			_expire_effect(e)
	var ended := Buffs.remove_everywhere(encounter, func(b: Dictionary) -> bool:
		return b.has("ends_round") and _due(int(b["ends_round"]), round_num, active, str(b.get("by", ""))))
	if not ended.is_empty():
		encounter.log_event("spell", "Ends: " + ", ".join(ended), {})
		message.emit("Ends: %s." % ", ".join(ended), &"info")
	for pair: Array in SpellSummons.active(encounter):
		var sc: CreatureState = pair[0]
		var entry: Dictionary = pair[1]
		if Coerce.to_num(entry.get("ends_round")) != null and _due(Coerce.to_int(entry["ends_round"], 0), round_num, active,
				sc.summoned_by):
			encounter.log_event("spell", "%s ends" % sc.name, {"id": sc.id, "spell": entry.get("spell", "")})
			encounter.remove_creature(sc.id)
	if sync == null:
		return
	for creature_id: String in sync.links.keys():
		var c := encounter.get_creature(creature_id)
		var conc := concentration_of(sync.record(str(sync.links[creature_id])))
		if c == null or conc.is_empty() or str(conc.get("table", "")) != _table or Coerce.to_num(conc.get("ends_round")) == null:
			continue
		if _due(Coerce.to_int(conc["ends_round"], 0), round_num, active, c.id):
			_expire_concentration(c, conc)


## Spells cast out of combat count their rounds from the fight's first round; when it ends, what is left is kept.
func _on_combat_state(on: bool) -> void:
	if encounter == null or encounter.restoring:
		return
	_turn_casts.clear()
	for e: MapEffect in encounter.effects.duplicate():
		var s := e.spell()
		var moved := _rebased(s, on)
		if moved.is_empty():
			continue
		if Coerce.to_int(moved.get("rounds_left"), 1) <= 0:
			_expire_effect(e)
		else:
			encounter.update_effect(e.id, {MapEffect.SPELL_KEY: moved}, false)
	for pair: Array in SpellSummons.active(encounter):
		var moved := _rebased(pair[1], on)
		if moved.is_empty():
			continue
		if Coerce.to_int(moved.get("rounds_left"), 1) <= 0:
			encounter.remove_creature((pair[0] as CreatureState).id)
		else:
			encounter.update_creature((pair[0] as CreatureState).id, {SpellSummons.KEY: moved}, &"dm", false)
	for c in encounter.creatures:
		var buffs := Buffs.list(c)
		if buffs.is_empty():
			continue
		var kept: Array = []
		var changed := false
		for b: Dictionary in buffs:
			var moved := _rebased(b, on)
			if moved.is_empty():
				kept.append(b)
			elif Coerce.to_int(moved.get("rounds_left"), 1) > 0:
				kept.append(moved)
				changed = true
			else:
				changed = true
		if changed:
			encounter.update_creature(c.id, {Buffs.KEY: null if kept.is_empty() else kept}, &"dm", false)
	if sync != null:
		for creature_id: String in sync.links.keys():
			var c := encounter.get_creature(creature_id)
			var cid := str(sync.links[creature_id])
			var conc := concentration_of(sync.record(cid))
			if c == null or conc.is_empty() or str(conc.get("table", "")) != _table:
				continue
			var moved := _rebased(conc, on)
			if moved.is_empty():
				continue
			if Coerce.to_int(moved.get("rounds_left"), 1) <= 0:
				_expire_concentration(c, conc)
			else:
				sync.edit(cid, func(r: Dictionary) -> Dictionary: return with_concentration(r, moved), "", "spell", true)
	if not on:
		_last_round = 0


## [param entry]'s round fields at the start ([param on]) or end of a fight; {} when nothing changes.
func _rebased(entry: Dictionary, on: bool) -> Dictionary:
	var out := entry.duplicate(true)
	if on and Coerce.to_num(entry.get("rounds_left")) != null and Coerce.to_num(entry.get("ends_round")) == null:
		out["ends_round"] = Coerce.to_int(entry["rounds_left"], 0)
		out.erase("rounds_left")
		return out
	if not on and Coerce.to_num(entry.get("ends_round")) != null:
		out["rounds_left"] = Coerce.to_int(entry["ends_round"], 0) - _last_round
		out.erase("ends_round")
		return out
	return {}


func _due(ends: int, round_num: int, active: CreatureState, caster_id: String) -> bool:
	if round_num > ends:
		return true
	if round_num < ends:
		return false
	var caster := encounter.get_creature(caster_id) if caster_id != "" else null
	var fighting := caster != null and encounter.initiative.has_combatant(caster) and not caster.is_dead()
	return not fighting or (active != null and active.id == caster_id)


func _expire_effect(e: MapEffect) -> void:
	var s := e.spell()
	var caster := str(s.get("caster", ""))
	var c := encounter.get_creature(caster) if caster != "" else null
	var text := "%s ends%s" % [e.name, " (%s)" % s["duration"] if str(s.get("duration", "")) != "" else ""]
	if Coerce.to_bool(s.get("concentration"), false) and c != null and c.has_condition(CONDITION):
		encounter.log_event("spell", text, {"effect": e.id, "spell": s.get("id", "")})
		_ending_logged = true
		encounter.set_condition(c.id, CONDITION, false)
		_ending_logged = false
	else:
		encounter.log_event("spell", text, {"effect": e.id, "spell": s.get("id", "")})
	if encounter.get_effect(e.id) != null:
		encounter.remove_effect(e.id)
	message.emit(text + ".", &"info")


func _expire_concentration(c: CreatureState, conc: Dictionary) -> void:
	var text := "%s ends on %s%s" % [conc.get("name", "The spell"), c.name,
		" (%s)" % conc["duration"] if str(conc.get("duration", "")) != "" else ""]
	encounter.log_event("spell", text, {"id": c.id, "spell": conc.get("spell", "")})
	if c.has_condition(CONDITION):
		_ending_logged = true
		encounter.set_condition(c.id, CONDITION, false)
		_ending_logged = false
	else:
		sync.edit(sync.character_of(c.id), func(r: Dictionary) -> Dictionary: return with_concentration(r, {}), "", "spell", true)
	message.emit(text + ".", &"info")


func _concentration_entry(info: Dictionary) -> Dictionary:
	var out := {"cast_id": info["cast_id"], "spell": info["id"], "name": info["name"], "level": info["level"],
		"duration": info["duration"], "table": _table if encounter != null else "", "creature": info["caster"]}
	for k: String in ["ends_round", "rounds_left"]:
		if info.has(k):
			out[k] = info[k]
	return out


func _record_of(c: CreatureState) -> Dictionary:
	var cid := sync.character_of(c.id) if sync != null else ""
	return sync.live_record(cid) if cid != "" else {}


func _db_for(c: CreatureState) -> RulesDB:
	var rec := _record_of(c) if c != null else {}
	return RulesDB.load_ruleset(Coerce.to_str(rec.get("ruleset"), table_ruleset()))


## "3rd level", "cantrip", "ritual", "pact slot, 3rd level", "Mystic Arcanum".
static func _how(option: Dictionary, level: int) -> String:
	match str(option.get("kind", "")):
		"cantrip": return "cantrip"
		"ritual": return "ritual"
		"pact": return "pact slot, %s level" % SpellMath.ordinal(level)
		"arcanum": return "Mystic Arcanum, %s level" % SpellMath.ordinal(level)
	return "cantrip" if level == 0 else "%s level" % SpellMath.ordinal(level)


## "1 minute" from "Concentration, up to 1 minute"; "" for instantaneous spells.
static func duration_text(spell: Dictionary) -> String:
	var d: Variant = spell.get("duration")
	var text := str((d as Dictionary).get("text", "")) if typeof(d) == TYPE_DICTIONARY else ""
	text = text.trim_prefix("Concentration, up to ").trim_prefix("Concentration, ")
	return "" if text.to_lower().begins_with("instant") else text


func _fail(error: String) -> Dictionary:
	last_error = error
	return {"ok": false, "error": error, "effect": null, "placed": false, "info": {}, "self": false}
