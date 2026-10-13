class_name PlayerEdits
extends RefCounted

## A phone's changes to its own character (ROADMAP §6.4): checked, applied through EncounterState or CharacterSync, and
## undone only while nobody changed the value since. ctx: {enc, sync, creature (on the open map, else null), cid, name, rec,
## own (the conditions this phone gave the creature), rng, tracker (SpellTracker), seat_id, diagonal, hp_rolls, dm (the DM
## approves it)}. Casts, prepared spells and level-ups are PlayerSpells' and PlayerLevelUp's.

const MAX_AMOUNT := 999
const MAX_TEXT := 4000
const MAX_NOTE := 120
const NOTE_KEYS: PackedStringArray = ["player_notes", "equipment"]
## Set by the table, never by a phone: they follow HP and death saves, or the sheet's Exhaustion level.
const DM_CONDITIONS: PackedStringArray = ["Dead", "Unconscious", "Stable", "Exhaustion"]
## The policy key that rules each action (PlayerPolicy).
const POLICY_KEY := {"hp": "hp", "condition": "conditions", "resource": "resources", "sheet": "notes", "end_turn": "turn",
	"death": "death_saves", "wield": "notes", "cast": "cast", "prepare": "prepared", "levelup": "levelup",
	"attack": "attacks"}
const HP_FIELDS: PackedStringArray = ["hp", "hp_temp", "death_saves", "conditions"]
## The player ends it at will (5e): never a condition the table set.
const OWN_CONDITIONS: PackedStringArray = ["Concentrating"]


## {ok, ...the action as it will be applied} or a refusal {ok: false, code, msg[, current]}.
static func check(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	match str(msg.get("t", "")):
		"hp":
			return _check_hp(ctx, msg)
		"condition":
			return _check_condition(ctx, msg)
		"resource":
			return _check_resource(ctx, msg)
		"sheet":
			return _check_sheet(ctx, msg)
		"end_turn":
			return _check_end_turn(ctx, msg)
		"death":
			return _check_death(ctx, msg)
		"cast":
			return PlayerSpells.check_cast(ctx, msg)
		"prepare":
			return PlayerSpells.check_prepare(ctx, msg)
		"levelup":
			return PlayerLevelUp.check(ctx, msg)
		"wield":
			return PlayerAttacks.check_wield(ctx, msg)
	return PlayerActions.refuse("bad_request")


## The policy key [param action] (a checked one) falls under: temporary HP and ending a condition the table set have
## their own.
static func policy_key(action: Dictionary) -> String:
	if action.get("t") == "hp" and action.get("op") == "temp":
		return "temp_hp"
	if action.get("t") == "condition" and bool(action.get("dm_set", false)):
		return "conditions_dm"
	return str(POLICY_KEY.get(action.get("t"), ""))


## Applies a checked action: {ok, undo[, what]} or a refusal. A change that ends the creature's Concentration keeps
## the spell's areas and the character's entry in its undo.
static func apply(ctx: Dictionary, a: Dictionary) -> Dictionary:
	var kept := held(ctx) if str(a.get("t", "")) in ["hp", "condition", "death"] else {}
	var r: Dictionary = PlayerActions.refuse("bad_request")
	match str(a.get("t", "")):
		"hp":
			r = _apply_hp(ctx, a)
		"condition":
			r = _apply_condition(ctx, a)
		"resource":
			r = _apply_resource(ctx, a)
		"sheet", "wield":
			r = _apply_sheet(ctx, a)
		"end_turn":
			r = _apply_end_turn(ctx, a)
		"death":
			r = _apply_death(ctx, a)
		"cast":
			r = PlayerSpells.apply_cast(ctx, a)
		"prepare":
			r = PlayerSpells.apply_prepare(ctx, a)
		"levelup":
			r = PlayerLevelUp.apply(ctx, a)
		"attack":
			r = PlayerAttacks.apply(ctx, a)
	if not kept.is_empty() and r.get("ok", false) and r.has("undo"):
		var ended := _ended(ctx, kept)
		if not ended.is_empty():
			r["undo"]["ended"] = ended
	return r


## What the action does, for the DM's list and the phone: "7 damage", "uses a 3rd-level spell slot", "Prone".
static func describe(a: Dictionary) -> String:
	match str(a.get("t", "")):
		"hp":
			var n := int(a.get("amount", 0))
			match str(a.get("op", "")):
				"damage":
					return "%d damage" % n
				"heal":
					return "%d healing" % n
				"temp":
					return "temporary HP %d" % n
				"set":
					return "HP set to %d" % n
		"condition":
			return ("%s" if bool(a.get("on", false)) else "no longer %s") % str(a.get("name", ""))
		"resource":
			return _resource_text(a)
		"sheet":
			var keys: Array = (a.get("patch", {}) as Dictionary).keys()
			return "changes %s" % " and ".join(keys.map(func(k: Variant) -> String: return "notes" if k == "player_notes" else "equipment"))
		"end_turn":
			if str(a.get("ready", "")) != "":
				return "readies an action: %s" % a["ready"]
			return "delays their turn" if bool(a.get("delay", false)) else "ends their turn"
		"death":
			if a.has("result"):
				return "rolls a death save: %d, %s" % [int(a.get("roll", 0)), death_text(int(a.get("roll", 0)), str(a["result"]))]
			if int(a.get("d20", 0)) == 20:
				return "a natural 20 on a death save: back up with 1 HP"
			return "a death save (real d20: %d)" % int(a["d20"]) if int(a.get("d20", 0)) > 0 else "a death save"
		"cast":
			return PlayerSpells.cast_text(a)
		"prepare":
			return ("prepares %s (%s)" if bool(a.get("on", false)) else "no longer prepares %s (%s)") % [a.get("name", ""), a.get("label", "")]
		"levelup":
			return PlayerLevelUp.describe(a)
		"attack":
			return PlayerAttacks.describe(a)
		"wield":
			var nm := str(a.get("name", ""))
			return "takes %s in the %s hand" % [nm, a.get("hand", "")] if nm != "" else "empties the %s hand" % a.get("hand", "")
	return "?"


## A death save's result for people: "success", "2 failures", "stable (3 successes)", ...
static func death_text(roll: int, result: String) -> String:
	match result:
		"revived":
			return "natural 20: back up with 1 HP"
		"stable":
			return "stable (3 successes)"
		"failure":
			return "2 failures" if roll == 1 else "failure"
	return result


## Takes a change back when the table still shows what it made: {ok, msg}.
static func undo(ctx: Dictionary, entry: Dictionary) -> Dictionary:
	var u: Dictionary = entry.get("undo", {})
	var enc: EncounterState = ctx.get("enc")
	match str(u.get("kind", "")):
		"table":
			var c := enc.get_creature(str(u["creature"])) if enc != null else null
			if c == null:
				return {"ok": false, "msg": "%s is no longer on the map." % entry.get("name", "")}
			if _fields(c, u["after"].keys()) != u["after"]:
				return {"ok": false, "msg": "%s changed since; nothing was undone." % c.name}
			enc.update_creature(c.id, u["before"], &"dm", false)
			var back := restore_ended(ctx, c, u.get("ended", {}))
			enc.log_event("edit", "Undone: %s %s (from the phone)%s" % [c.name, entry.get("what", ""), back], {"id": c.id})
			return {"ok": true, "msg": back.trim_prefix("; ")}
		"record":
			var sync: CharacterSync = ctx.get("sync")
			var cid := str(u["character"])
			var live := sync.live_record(cid) if sync != null else {}
			if live.is_empty():
				return {"ok": false, "msg": "The character could not be read."}
			if _record_values(live, u["after"].keys()) != u["after"]:
				return {"ok": false, "msg": "%s changed since; nothing was undone." % entry.get("name", "")}
			var err := sync.edit(cid, func(r: Dictionary) -> Dictionary: return _with_values(r, u["before"]),
				"Undone: %s %s (from the phone)" % [entry.get("name", ""), entry.get("what", "")])
			return {"ok": err == OK, "msg": "" if err == OK else sync.last_error}
		"turn":
			if enc == null or not enc.initiative.in_combat:
				return {"ok": false, "msg": "The fight is over; nothing was undone."}
			var now := enc.initiative.get_active()
			if now == null or now.id != str(u["next"]) or enc.initiative.round_number != int(u["round"]):
				return {"ok": false, "msg": "The turn moved on since; nothing was undone."}
			enc.prev_turn()
			return {"ok": true, "msg": ""}
		"cast":
			return PlayerSpells.undo_cast(ctx, entry)
		"level":
			return PlayerLevelUp.undo(ctx, entry)
	return {"ok": false, "msg": "This change cannot be undone."}


static func _check_hp(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	var op := PlayerActions.text_of(msg.get("op"))
	if not op in ["damage", "heal", "temp", "set"]:
		return PlayerActions.refuse("bad_request")
	var amount: Variant = whole(msg.get("amount"), 0, MAX_AMOUNT)
	if amount == null or (op in ["damage", "heal"] and int(amount) == 0):
		return PlayerActions.refuse("bad_amount")
	var c: CreatureState = ctx.get("creature")
	if c == null:
		return PlayerActions.refuse("not_on_map")
	if c.is_dead():
		return PlayerActions.refuse("dead")
	# Absolute values carry what the phone showed: the DM's change meanwhile wins.
	if op in ["temp", "set"]:
		var now := c.hp_temp if op == "temp" else c.hp
		if whole(msg.get("base"), 0, 1000000) != now:
			var r := PlayerActions.refuse("stale")
			r["current"] = now
			return r
	return {"ok": true, "t": "hp", "op": op, "amount": int(amount)}


static func _apply_hp(ctx: Dictionary, a: Dictionary) -> Dictionary:
	var enc: EncounterState = ctx.get("enc")
	var c: CreatureState = ctx.get("creature")
	if enc == null or c == null:
		return PlayerActions.refuse("not_on_map")
	var before := _fields(c, HP_FIELDS)
	match str(a["op"]):
		"damage":
			enc.damage(c.id, int(a["amount"]))
		"heal":
			if str(enc.heal(c.id, int(a["amount"])).get("blocked", "")) == "dead":
				return PlayerActions.refuse("dead")
		"temp":
			enc.set_temp_hp(c.id, int(a["amount"]))
		"set":
			enc.set_hp(c.id, int(a["amount"]))
	return {"ok": true, "undo": {"kind": "table", "creature": c.id, "before": before, "after": _fields(c, HP_FIELDS)}}


## Ending a condition the table set (Paralyzed by a ghoul, Grappled by the DM) is "dm_set": the DM decides.
static func _check_condition(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	var name := PlayerActions.text_of(msg.get("name"))
	var on: Variant = msg.get("on")
	if not name in ConditionCatalog.sorted_names() or typeof(on) != TYPE_BOOL:
		return PlayerActions.refuse("bad_request")
	if name in DM_CONDITIONS:
		return PlayerActions.refuse("dm_only")
	var c: CreatureState = ctx.get("creature")
	if c == null:
		return PlayerActions.refuse("not_on_map")
	if c.is_dead():
		return PlayerActions.refuse("dead")
	var own: Array = ctx.get("own", [])
	var dm_set: bool = not on and c.has_condition(name) and not name in OWN_CONDITIONS and not name in own
	return {"ok": true, "t": "condition", "name": name, "on": on, "noop": c.has_condition(name) == on, "dm_set": dm_set}


static func _apply_condition(ctx: Dictionary, a: Dictionary) -> Dictionary:
	var enc: EncounterState = ctx.get("enc")
	var c: CreatureState = ctx.get("creature")
	if enc == null or c == null:
		return PlayerActions.refuse("not_on_map")
	if c.has_condition(str(a["name"])) == bool(a["on"]):
		return {"ok": true, "noop": true}
	var before := _fields(c, ["conditions"])
	enc.set_condition(c.id, str(a["name"]), bool(a["on"]))
	return {"ok": true, "undo": {"kind": "table", "creature": c.id, "before": before, "after": _fields(c, ["conditions"])}}


## "slot:3", "pact", "hit_die:d8" or a resource id; [param delta] changes what is left (-1 spends one).
static func _check_resource(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	var key := PlayerActions.text_of(msg.get("key")).left(64)
	var delta: Variant = whole(msg.get("delta"), -20, 20)
	if key == "" or delta == null or int(delta) == 0:
		return PlayerActions.refuse("bad_request")
	var rec: Dictionary = ctx.get("rec", {})
	if rec.is_empty():
		return PlayerActions.refuse("no_sheet")
	var info := resource_info(rec, key)
	if info.is_empty():
		return PlayerActions.refuse("no_resource")
	var used := int(info["used"]) - int(delta)
	if used < 0:
		return PlayerActions.refuse("all_back")
	if used > int(info["max"]):
		return PlayerActions.refuse("none_left")
	return {"ok": true, "t": "resource", "key": key, "delta": int(delta), "label": info["label"], "max": info["max"],
		"before": int(info["used"]), "after": used}


## {label, max, used} of a counted resource of the character, {} when it has none such (unlimited ones are not counted).
static func resource_info(rec: Dictionary, key: String) -> Dictionary:
	var m := CharacterModel.new(rec, RulesDB.load_ruleset(Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET)))
	var st: Dictionary = rec.get("state", {}) if typeof(rec.get("state")) == TYPE_DICTIONARY else {}
	if key.begins_with("slot:"):
		var lvl := key.substr(5).to_int() if key.substr(5).is_valid_int() else 0
		var table := m.spell_slots()
		if lvl < 1 or lvl > table.size() or table[lvl - 1] <= 0:
			return {}
		return {"label": "%s-level spell slot" % SheetUI.ordinal(lvl), "max": table[lvl - 1],
			"used": clampi(Coerce.to_int(CharacterEdits.nine(st.get("slots_used"))[lvl - 1], 0), 0, table[lvl - 1])}
	if key == "pact":
		var count := Coerce.to_int(m.pact_slots().get("count"), 0)
		return {} if count <= 0 else {"label": "Pact slot", "max": count, "used": clampi(Coerce.to_int(st.get("pact_used"), 0), 0, count)}
	if key.begins_with("hit_die:"):
		var die := key.substr(8)
		var pool := m.hit_dice()
		if not pool.has(die):
			return {}
		var hd: Dictionary = st.get("hit_dice_used", {}) if typeof(st.get("hit_dice_used")) == TYPE_DICTIONARY else {}
		return {"label": "Hit Point Die (%s)" % die, "max": int(pool[die]), "used": clampi(Coerce.to_int(hd.get(die), 0), 0, int(pool[die]))}
	var r := m.resource(key)
	if r.is_empty() or int(r["max"]) < 0:
		return {}
	return {"label": str(r["name"]), "max": int(r["max"]), "used": clampi(int(r["used"]), 0, int(r["max"]))}


static func _apply_resource(ctx: Dictionary, a: Dictionary) -> Dictionary:
	var sync: CharacterSync = ctx.get("sync")
	var cid := str(ctx.get("cid", ""))
	if sync == null or cid == "":
		return PlayerActions.refuse("no_sheet")
	var key := str(a["key"])
	var after := int(a["after"])
	var left := int(a["max"]) - after
	var line := "%s %s (%d of %d left)" % [ctx.get("name", ""), describe(a), left, int(a["max"])]
	var err := sync.edit(cid, func(r: Dictionary) -> Dictionary: return _with_used(r, key, after), line)
	if err != OK:
		var no := PlayerActions.refuse("no_sheet")
		no["msg"] = "Not saved: %s" % sync.last_error
		return no
	return {"ok": true, "undo": {"kind": "record", "character": cid, "before": {key: int(a["before"])}, "after": {key: after}}}


## [param msg] names what the phone edited by "base_rev" (text_rev of each text, as its sheet carries them) or by "base"
## (the texts themselves). A text longer than MAX_TEXT is refused, never cut.
static func _check_sheet(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	var patch: Variant = msg.get("patch")
	var base: Variant = msg.get("base")
	var revs: Variant = msg.get("base_rev")
	if typeof(patch) != TYPE_DICTIONARY or (patch as Dictionary).is_empty() \
			or (typeof(base) != TYPE_DICTIONARY and typeof(revs) != TYPE_DICTIONARY):
		return PlayerActions.refuse("bad_request")
	var rec: Dictionary = ctx.get("rec", {})
	if rec.is_empty():
		return PlayerActions.refuse("no_sheet")
	var out := {}
	var before := {}
	for k: Variant in patch:
		if not str(k) in NOTE_KEYS or typeof(patch[k]) != TYPE_STRING:
			return PlayerActions.refuse("bad_request")
		var now := Coerce.to_str(rec.get(str(k)), "")
		var seen: Variant = (revs as Dictionary).get(k) if typeof(revs) == TYPE_DICTIONARY else (base as Dictionary).get(k)
		var same: bool = typeof(seen) == TYPE_STRING and seen == (text_rev(now) if typeof(revs) == TYPE_DICTIONARY else now)
		if not same:
			var r := PlayerActions.refuse("stale")
			r["current"] = {str(k): now}
			r["current_rev"] = {str(k): text_rev(now)}
			return r
		var text := printable(patch[k], true)
		if text.length() > MAX_TEXT:
			return PlayerActions.refuse("too_long")
		out[str(k)] = text
		before[str(k)] = now
	return {"ok": true, "t": "sheet", "patch": out, "before": before, "noop": out == before}


## What a phone's base_rev names a note text by.
static func text_rev(text: String) -> String:
	return text.sha256_text().left(16)


static func _apply_sheet(ctx: Dictionary, a: Dictionary) -> Dictionary:
	var sync: CharacterSync = ctx.get("sync")
	var cid := str(ctx.get("cid", ""))
	if sync == null or cid == "":
		return PlayerActions.refuse("no_sheet")
	var patch: Dictionary = a["patch"]
	# The text itself stays in the character file: the combat log goes into config.json.
	var err := sync.edit(cid, func(r: Dictionary) -> Dictionary: return _with_values(r, patch),
		"%s %s" % [ctx.get("name", ""), describe(a)])
	if err != OK:
		var no := PlayerActions.refuse("no_sheet")
		no["msg"] = "Not saved: %s" % sync.last_error
		return no
	return {"ok": true, "undo": {"kind": "record", "character": cid, "before": a["before"], "after": patch}}


static func _check_end_turn(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	var enc: EncounterState = ctx.get("enc")
	var c: CreatureState = ctx.get("creature")
	if c == null or enc == null:
		return PlayerActions.refuse("not_on_map")
	if not enc.initiative.in_combat:
		return PlayerActions.refuse("no_combat")
	var active := enc.initiative.get_active()
	if active == null or (active.id != c.id and active.summoned_by != c.id):
		return PlayerActions.refuse("not_your_turn")
	var ready := clean_text(PlayerActions.text_of(msg.get("ready")), MAX_NOTE, false)
	var delay: bool = msg.get("delay") == true
	if ready != "" and delay:
		return PlayerActions.refuse("bad_request")
	return {"ok": true, "t": "end_turn", "ready": ready, "delay": delay, "active": active.id}


## A death save of the creature on the map: {d20 (0: the table rolls), vis, real (a die the player rolled), announced (its
## roll was shown already), turn (the fight's turn it belongs to)}.
static func _check_death(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	var c: CreatureState = ctx.get("creature")
	if c == null or ctx.get("enc") == null:
		return PlayerActions.refuse("not_on_map")
	if not c.is_dying():
		return PlayerActions.refuse("not_dying")
	var vis := PlayerActions.text_of(msg.get("vis", "public"))
	if not vis in PlayerActions.ROLL_VIS:
		return PlayerActions.refuse("bad_vis")
	var d20: Variant = whole(msg.get("d20", 0), 0, 20)
	if d20 == null:
		return PlayerActions.refuse("bad_request")
	return {"ok": true, "t": "death", "d20": int(d20), "vis": vis, "real": msg.get("real") == true and int(d20) > 0,
		"announced": msg.get("announced") == true, "turn": PlayerActions.text_of(msg.get("turn"))}


static func _apply_death(ctx: Dictionary, a: Dictionary) -> Dictionary:
	var enc: EncounterState = ctx.get("enc")
	var c: CreatureState = ctx.get("creature")
	if enc == null or c == null:
		return PlayerActions.refuse("not_on_map")
	if not c.is_dying():
		return PlayerActions.refuse("not_dying")
	var before := _fields(c, HP_FIELDS)
	var r := enc.roll_death_save(c.id, ctx.get("rng"), int(a["d20"]))
	var done := a.duplicate()
	done["roll"] = int(r["roll"])
	done["result"] = str(r["result"])
	return {"ok": true, "roll": done["roll"], "result": done["result"], "what": describe(done),
		"undo": {"kind": "table", "creature": c.id, "before": before, "after": _fields(c, HP_FIELDS)}}


static func _apply_end_turn(ctx: Dictionary, a: Dictionary) -> Dictionary:
	var enc: EncounterState = ctx.get("enc")
	var active := enc.initiative.get_active() if enc != null else null
	if active == null or active.id != str(a["active"]):
		return PlayerActions.refuse("not_your_turn")
	var what := "delays their turn" if bool(a["delay"]) else ("readies an action" if str(a["ready"]) != "" else "ends their turn")
	enc.log_event("turn", "%s %s" % [active.name, what], {"id": active.id})
	enc.next_turn()
	var now := enc.initiative.get_active()
	if now == null:
		return {"ok": true}
	return {"ok": true, "undo": {"kind": "turn", "next": now.id, "round": enc.initiative.round_number}}


## The record with every [param values] key set: note texts, a class's prepared spells ("prepared:cleric"), or a
## resource's used count ("slot:3", "pact", ...).
static func _with_values(rec: Dictionary, values: Dictionary) -> Dictionary:
	var out := rec
	for k: String in values:
		if k in NOTE_KEYS:
			out = CharacterEdits.with_text(out, k, str(values[k]))
		elif k == "wielding":
			out = out.duplicate(true)
			out["wielding"] = (values[k] as Dictionary).duplicate()
		elif k.begins_with(PlayerSpells.PREPARED_PREFIX):
			out = PlayerSpells.with_prepared(out, k.substr(PlayerSpells.PREPARED_PREFIX.length()), values[k])
		else:
			out = _with_used(out, k, int(values[k]))
	return out


static func _with_used(rec: Dictionary, key: String, used: int) -> Dictionary:
	var m := CharacterModel.new(rec, RulesDB.load_ruleset(Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET)))
	if key.begins_with("slot:"):
		return CharacterEdits.with_slots_used(rec, key.substr(5).to_int(), used, m)
	if key == "pact":
		return CharacterEdits.with_pact_used(rec, used, m)
	if key.begins_with("hit_die:"):
		return CharacterEdits.with_hit_dice_used(rec, key.substr(8), used, m)
	return CharacterEdits.with_resource_used(rec, key, used, m)


## The record's current values of [param keys] (note texts, resource counts) as _with_values takes them.
static func _record_values(rec: Dictionary, keys: Array) -> Dictionary:
	var out := {}
	for k: Variant in keys:
		if str(k) in NOTE_KEYS:
			out[str(k)] = Coerce.to_str(rec.get(str(k)), "")
		elif str(k) == "wielding":
			out["wielding"] = AttackMath.wielding(CharacterModel.new(rec))
		elif str(k).begins_with(PlayerSpells.PREPARED_PREFIX):
			out[str(k)] = PlayerSpells.prepared_of(rec, str(k))
		else:
			out[str(k)] = int(resource_info(rec, str(k)).get("used", -1))
	return out


## What the creature's Concentration holds now: {effects (its spell's areas as dictionaries), entry (the character's
## state.concentration), character}; {} when it does not concentrate.
static func held(ctx: Dictionary) -> Dictionary:
	var enc: EncounterState = ctx.get("enc")
	var c: CreatureState = ctx.get("creature")
	if enc == null or c == null or not c.has_condition(SpellTracker.CONDITION):
		return {}
	var effects: Array = []
	for e in enc.effects:
		var s := e.spell()
		if str(s.get("caster", "")) == c.id and Coerce.to_bool(s.get("concentration"), false):
			effects.append(e.to_dict())
	var sync: CharacterSync = ctx.get("sync")
	var cid := str(ctx.get("cid", ""))
	var entry := SpellTracker.concentration_of(sync.live_record(cid)) if sync != null and cid != "" else {}
	return {"effects": effects, "entry": entry, "character": cid}


## What a change ended of [param was] (the creature no longer concentrates): {} when nothing.
static func _ended(ctx: Dictionary, was: Dictionary) -> Dictionary:
	var enc: EncounterState = ctx.get("enc")
	var c: CreatureState = ctx.get("creature")
	if c == null or c.has_condition(SpellTracker.CONDITION):
		return {}
	var gone: Array = (was["effects"] as Array).filter(func(d: Dictionary) -> bool: return enc.get_effect(str(d.get("id", ""))) == null)
	if gone.is_empty() and (was["entry"] as Dictionary).is_empty():
		return {}
	return {"effects": gone, "entry": was["entry"], "character": was["character"]}


## Puts back what an undone change ended: the spell's areas and the character's concentration; "; <spell> is back" or "".
static func restore_ended(ctx: Dictionary, c: CreatureState, ended: Dictionary) -> String:
	var enc: EncounterState = ctx.get("enc")
	if ended.is_empty() or not c.has_condition(SpellTracker.CONDITION):
		return ""
	var names := PackedStringArray()
	for d: Dictionary in ended.get("effects", []):
		if enc.get_effect(str(d.get("id", ""))) == null:
			var e := MapEffect.from_dict(d)
			enc.add_effect(e, false)
			if not e.name in names:
				names.append(e.name)
	var entry: Dictionary = ended.get("entry", {})
	var sync: CharacterSync = ctx.get("sync")
	var cid := str(ended.get("character", ""))
	if not entry.is_empty() and sync != null and cid != "" and SpellTracker.concentration_of(sync.live_record(cid)).is_empty():
		sync.edit(cid, func(r: Dictionary) -> Dictionary: return SpellTracker.with_concentration(r, entry), "", "spell", true)
		var spell := str(entry.get("name", ""))
		if spell != "" and not spell in names:
			names.append(spell)
	if names.is_empty():
		return ""
	return "; %s %s back" % [" and ".join(names), "is" if names.size() == 1 else "are"]


## Plain copies of a creature's fields (compared as JSON values).
static func _fields(c: CreatureState, keys: Array) -> Dictionary:
	var d := c.to_dict()
	var out := {}
	for k: Variant in keys:
		out[str(k)] = JSON.parse_string(JSON.stringify(d.get(str(k))))
	return out


## "uses a 3rd-level spell slot", "gets a Pact slot back", "uses Channel Divinity", "gets a use of Rage back".
static func _resource_text(a: Dictionary) -> String:
	var label := str(a.get("label", ""))
	var n := absi(int(a.get("delta", 0)))
	var key := str(a.get("key", ""))
	var counted := key.begins_with("slot:") or key == "pact" or key.begins_with("hit_die:")
	var what := label
	if n > 1:
		what = "%d × %s" % [n, label] if counted else "%d uses of %s" % [n, label]
	elif counted:
		what = ("an " if label.begins_with("8th") else "a ") + label
	if int(a.get("delta", 0)) < 0:
		return "uses %s" % what
	return "gets %s back" % (what if counted or n > 1 else "a use of " + label)


## A whole number in [lo, hi], else null (JSON numbers arrive as floats).
static func whole(v: Variant, lo: int, hi: int) -> Variant:
	var ok := typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and is_finite(float(v)) and float(v) == floorf(float(v)))
	if ok and float(v) >= lo and float(v) <= hi:
		return int(v)
	return null


## Printable text of at most [param limit] characters; [param lines] keeps line breaks and tabs.
static func clean_text(text: String, limit: int, lines: bool) -> String:
	var out := printable(text, lines)
	return out.left(limit) if lines else out.left(limit).strip_edges()


## [param text] without control characters ([param lines] keeps line breaks and tabs).
static func printable(text: String, lines: bool) -> String:
	var out := ""
	for ch in text:
		var u := ch.unicode_at(0)
		if u >= 32 and u != 127:
			out += ch
		elif lines and (u == 10 or u == 9):
			out += ch
	return out
