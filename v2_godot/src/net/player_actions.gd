class_name PlayerActions
extends RefCounted

## A phone's moves and rolls (ROADMAP §6.4): the server decides ownership, the turn rule, every modifier and die.

const ROLL_VIS: PackedStringArray = ["public", "dm"]
const CHECK_KINDS: PackedStringArray = ["skill", "save", "ability", "initiative", "attack"]
const MAX_EXPR := 60
const MAX_LABEL := 40
const MANUAL_MIN := -100
const MANUAL_MAX := 1000
const ABILITY_NAMES := {"STR": "Strength", "DEX": "Dexterity", "CON": "Constitution", "INT": "Intelligence",
	"WIS": "Wisdom", "CHA": "Charisma"}
## Shown on the phone when an action is refused.
const MESSAGES := {
	"not_yours": "You can only move your own tokens.",
	"not_your_turn": "You can move only on your turn.",
	"too_far": "Not enough movement left this turn.",
	"not_on_map": "Your character is not on this map.",
	"hidden": "The DM has hidden this token.",
	"dead": "This creature is dead.",
	"outside": "That square is off the map.",
	"blocked": "A wall blocks that square.",
	"covered": "That part of the map is not revealed yet.",
	"locked": "The DM has paused your phone.",
	"no_map": "No map is open.",
	"bad_request": "That request was not understood.",
	"bad_vis": "That roll cannot be shown that way.",
	"bad_expr": "That dice expression is not valid.",
	"bad_total": "Those dice cannot roll that total; pick the dice you rolled.",
	"bad_check": "That roll is not on your sheet.",
	"no_sheet": "Your character sheet could not be read.",
	"not_available": "The DM rolls that one for now.",
	"not_allowed": "The DM does not allow that from the phone.",
	"stale": "That changed meanwhile; your phone shows the new value now.",
	"dm_only": "Only the DM sets that condition.",
	"none_left": "There is none left.",
	"all_back": "Nothing was spent, so there is nothing to get back.",
	"no_resource": "Your sheet has no such thing.",
	"bad_amount": "Type a number from 1 to 999.",
	"no_combat": "No fight is running.",
	"not_dying": "Death saves are only for a character dying at 0 HP.",
	"no_request": "The DM no longer asks for that roll.",
	"blind_manual": "The table rolls this one for you; the DM sees the result.",
	"too_many": "Wait for the DM to answer your other requests first.",
	"not_waiting": "That request is no longer waiting.",
	"empty": "Nothing to send.",
	"no_target": "Pick a creature you can see on the map.",
	"no_attack": "That attack is not on your sheet.",
	"attack_range": "That creature is out of reach.",
	"cannot_attack": "Your character cannot attack right now.",
	"paused": "The DM has paused every phone.",
	"too_long": "That text is longer than the phone can save (4000 characters).",
	"rolled": "You rolled your death save this turn.",
	"cannot_act": "Your character cannot cast now (down or incapacitated).",
	"bad_spell": "That spell is not in the rules.",
	"not_ready": "That spell is not ready: prepare it first.",
	"bad_option": "Your character cannot cast it that way.",
	"bad_area": "Place the spell's area on the map first.",
	"out_of_range": "That is out of the spell's range.",
	"too_many_targets": "That spell cannot target that many creatures at this level.",
	"no_prepare": "Your class does not prepare spells from a list.",
	"not_on_list": "That spell is not one your class can prepare.",
	"full": "You have prepared as many as you can; unprepare one first.",
	"max_level": "Your character is at the highest level.",
	"no_level": "No level is available yet; the DM awards XP or a milestone.",
	"levelup_waits": "Your level-up waits for the DM; take it back first to change it.",
	"newer_file": "Your character was saved by a newer version of the app; only the DM changes it.",
}
const _MOVE_CODES := {"id, gx and gy are required": "bad_request", "unknown creature": "not_yours",
	"only player characters and summons can be moved by players": "not_yours", "creature is hidden": "hidden",
	"creature is dead": "dead", "outside the map": "outside", "blocked by a wall": "blocked", "no encounter": "no_map",
	"not revealed yet": "covered"}


## The seat's own creature and its summons.
static func owned_ids(enc: EncounterState, creature_id: String) -> PackedStringArray:
	var out := PackedStringArray()
	if enc == null or creature_id == "":
		return out
	out.append(creature_id)
	for c in enc.creatures:
		if c.summoned_by == creature_id and c.id != creature_id:
			out.append(c.id)
	return out


## {"t": "move", "id", "cell": [x, y]} -> {ok, code, msg, id, cell}. [param creature_id]: the seat's creature on the map
## ("" when not there); [param own_turn_only]: in a fight, only while it (or the summon itself) acts.
static func move(enc: EncounterState, creature_id: String, msg: Dictionary, own_turn_only: bool, locked: bool) -> Dictionary:
	if locked:
		return refuse("locked")
	if enc == null:
		return refuse("no_map")
	var cell: Variant = msg.get("cell")
	if typeof(cell) != TYPE_ARRAY or (cell as Array).size() != 2:
		return refuse("bad_request")
	if creature_id == "":
		return refuse("not_on_map")
	var id := text_of(msg.get("id"))
	if not id in owned_ids(enc, creature_id):
		return refuse("not_yours")
	var v := PlayerViewState.validate_move(enc, {"type": "token_move", "id": id, "gx": cell[0], "gy": cell[1]})
	if not v["ok"]:
		return refuse(str(_MOVE_CODES.get(v["error"], "bad_request")))
	if own_turn_only and enc.initiative.in_combat:
		var active := enc.initiative.get_active()
		if active == null or (active.id != id and active.id != creature_id):
			return refuse("not_your_turn")
	return {"ok": true, "code": "", "msg": "", "id": id, "cell": v["cell"]}


## A roll -> {ok, code, msg, label, expr, total, detail, crit, fumble, vis, manual}: an "expr" or a "check" with the
## sheet's modifier; "manual" = real dice, {"d20": n} for a check (the modifier added here) or {"total": n}.
static func roll(msg: Dictionary, rec: Dictionary, c: CreatureState, locked: bool, rng: RandomNumberGenerator = null) -> Dictionary:
	if locked:
		return refuse("locked")
	var vis := text_of(msg.get("vis", "public"))
	if not vis in ROLL_VIS:
		return refuse("bad_vis")
	var manual: Variant = msg.get("manual")
	if manual != null and typeof(manual) != TYPE_DICTIONARY:
		return refuse("bad_request")
	var label := SeatRegistry.clean_text(text_of(msg.get("label")), MAX_LABEL)
	var expr := ""
	var mod := 0
	var is_check := msg.has("check")
	if is_check:
		var spec := check_spec(msg.get("check"), rec, c)
		if spec.has("code"):
			return refuse(str(spec["code"]))
		label = str(spec["label"])
		mod = int(spec["mod"])
		expr = d20_expr(mod, combine_adv(text_of(msg.get("adv")), str(spec.get("forced", ""))))
	else:
		expr = text_of(msg.get("expr")).strip_edges().to_lower()
		if expr.length() > MAX_EXPR or (manual == null and not DiceRoller.is_valid(expr)):
			return refuse("bad_expr")
		if manual != null and expr != "" and not DiceRoller.is_valid(expr):
			expr = ""
	var out := {"ok": true, "code": "", "msg": "", "label": label, "expr": expr, "vis": vis, "manual": manual != null,
		"crit": false, "fumble": false}
	if manual != null:
		var m: Dictionary = manual
		if m.has("d20") and is_check:
			var d20: Variant = _int_in(m.get("d20"), 1, 20)
			if d20 == null:
				return refuse("bad_request")
			out["total"] = int(d20) + mod
			out["detail"] = "real d20: %d" % int(d20)
			out["crit"] = int(d20) == 20
			out["fumble"] = int(d20) == 1
		else:
			var total: Variant = _int_in(m.get("total"), MANUAL_MIN, MANUAL_MAX)
			if total == null:
				return refuse("bad_request")
			if expr != "":
				var span := DiceRoller.bounds(expr)
				if int(total) < span.x or int(total) > span.y:
					var no := refuse("bad_total")
					no["msg"] = "%s cannot roll %d; pick the dice you rolled." % [expr, int(total)]
					return no
			out["total"] = int(total)
			out["detail"] = "real dice"
		return out
	var r := DiceRoller.roll(expr, rng)
	if not r.ok():
		return refuse("bad_expr")
	out["expr"] = r.expression
	out["total"] = r.total
	out["detail"] = r.details
	out["crit"] = r.is_crit
	out["fumble"] = r.is_fumble
	return out


## {label, mod, forced: "dis" | ""} of a check on the character's sheet, or {code} when it is not one.
static func check_spec(check: Variant, rec: Dictionary, c: CreatureState) -> Dictionary:
	if typeof(check) != TYPE_DICTIONARY:
		return {"code": "bad_request"}
	var kind := text_of((check as Dictionary).get("kind"))
	var key := text_of((check as Dictionary).get("key"))
	if kind in ["death", "hit_die"]:
		return {"code": "not_available"}
	if not kind in CHECK_KINDS:
		return {"code": "bad_check"}
	if rec.is_empty():
		return {"code": "no_sheet"}
	var m := CharacterModel.new(rec, RulesDB.load_ruleset(Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET)))
	var fx := m.exhaustion_effects()
	var penalty := int(fx.get("d20_penalty", 0))
	# 2014 Exhaustion: Disadvantage on ability checks from level 1, on attack rolls and saving throws from level 3.
	var level_2014 := int(fx.get("level", 0)) if fx.has("effects") else 0
	var check_dis := "dis" if level_2014 >= 1 else ""
	var save_dis := "dis" if level_2014 >= 3 else ""
	match kind:
		"skill":
			if not key in m.db.skill_ids():
				return {"code": "bad_check"}
			return {"label": m.db.skill_name(key), "mod": m.skill_bonus(key) - penalty, "forced": check_dis}
		"ability":
			if not ABILITY_NAMES.has(key):
				return {"code": "bad_check"}
			return {"label": "%s check" % ABILITY_NAMES[key], "mod": m.ability_mod(key) + m.half_proficiency(key, false) - penalty,
				"forced": check_dis}
		"save":
			if not ABILITY_NAMES.has(key):
				return {"code": "bad_check"}
			return {"label": "%s save" % ABILITY_NAMES[key], "mod": m.save_bonus(key) - penalty, "forced": save_dis}
		"initiative":
			# The token's value already carries Exhaustion (CharacterLink pushes the effective initiative).
			return {"label": "Initiative", "mod": c.initiative_modifier if c != null else m.effective_initiative(),
				"forced": check_dis}
		"attack":
			for sc in m.spellcasting():
				if str(sc["class"]) == key or key == "":
					return {"label": "Spell attack", "mod": int(sc["attack"]) - penalty, "forced": save_dis}
			return {"code": "bad_check"}
	return {"code": "bad_check"}


## Advantage and Disadvantage cancel out.
static func combine_adv(asked: String, forced: String) -> String:
	var a := asked if asked in ["adv", "dis"] else ""
	if forced == "":
		return a
	if a == "adv":
		return ""
	return forced


static func d20_expr(mod: int, adv: String) -> String:
	var die := "1d20"
	if adv == "adv":
		die = "2d20kh1"
	elif adv == "dis":
		die = "2d20kl1"
	return die + ("%+d" % mod if mod != 0 else "")


## The DM's combat-log line: "Mira: Perception 1d20+5 = 19", with "(real d20: 14)" and "— DM only".
static func log_text(roller: String, r: Dictionary) -> String:
	var what := str(r.get("label", ""))
	if str(r.get("expr", "")) != "":
		what = (what + " " if what != "" else "") + str(r["expr"])
	var line := "%s: %s = %d" % [roller, what if what != "" else "roll", int(r.get("total", 0))]
	if bool(r.get("manual", false)):
		line += " (%s)" % str(r.get("detail", "real dice"))
	if str(r.get("vis", "public")) == "dm":
		line += " — DM only"
	return line


static func refuse(code: String) -> Dictionary:
	return {"ok": false, "code": code, "msg": str(MESSAGES.get(code, "Refused."))}


## A client's text field: strings and plain numbers as text, anything else "" (a nested array is never stringified).
static func text_of(v: Variant) -> String:
	match typeof(v):
		TYPE_STRING, TYPE_STRING_NAME, TYPE_INT, TYPE_FLOAT, TYPE_BOOL:
			return str(v)
	return ""


static func _int_in(v: Variant, lo: int, hi: int) -> Variant:
	var ok := typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and is_finite(float(v)) and float(v) == floorf(float(v)))
	if ok and float(v) >= lo and float(v) <= hi:
		return int(v)
	return null
