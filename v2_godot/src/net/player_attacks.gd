class_name PlayerAttacks
extends RefCounted

## A phone's attack (ROADMAP §6.4): the player picks one of the character's attacks (AttackMath.character_attacks) and a
## visible creature; the table rolls the d20 against its AC (or the target's save) and the damage at once, so the roll is
## never taken back. It then waits for the DM ("Ask me first"), who may change the target or the numbers and confirms it
## (AttackDialog.open_review), or lands at once ("attacks" policy). The phone learns hit or miss and the damage once
## it counts, never the AC. A real d20 and what the player's damage dice show are used as given, the bonuses added.

const MAX_DAMAGE := 999


## {ok, t: "attack", target, target_name, key, name, kind, hit, crit, total, d20, damage, text, public, warnings} or a
## refusal.
static func check(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	var enc: EncounterState = ctx.get("enc")
	var c: CreatureState = ctx.get("creature")
	if enc == null or c == null:
		return PlayerActions.refuse("not_on_map")
	if c.is_down():
		return PlayerActions.refuse("cannot_attack")
	var tid := PlayerActions.text_of(msg.get("target"))
	var target := enc.get_creature(tid)
	if target == null or not target.is_visible or target == c:
		return PlayerActions.refuse("no_target")
	if target.is_dead():
		return PlayerActions.refuse("dead")
	var rec: Dictionary = ctx.get("rec", {})
	if rec.is_empty():
		return PlayerActions.refuse("no_sheet")
	var model := CharacterModel.new(rec)
	var key := PlayerActions.text_of(msg.get("key"))
	var o := {}
	for x in AttackMath.character_attacks(model):
		if str(x["key"]) == key:
			o = x
	if o.is_empty():
		return PlayerActions.refuse("no_attack")
	var dist := AttackMath.distance_ft(c, target)
	var rr := AttackMath.in_range(o, dist)
	if not rr["ok"]:
		var r := PlayerActions.refuse("attack_range")
		r["msg"] = "%s is %d ft away: %s." % [target.name, dist, rr["why"]]
		return r
	var warnings := PackedStringArray()
	if enc.initiative.in_combat:
		var active := enc.initiative.get_active()
		if active != null and active != c and active.summoned_by != c.id:
			warnings.append("not their turn")
	if AttackMath.same_side(c, target):
		warnings.append("%s is on their side" % target.name)
	var turns: TurnEconomy = ctx.get("turns")
	if turns != null:
		warnings.append_array(turns.attack_warnings(c.id, o))
	var rng: RandomNumberGenerator = ctx.get("rng")
	var real_d20: Variant = PlayerActions._int_in(msg.get("d20"), 1, 20)
	var real_dmg: Variant = PlayerActions._int_in(msg.get("damage"), 0, MAX_DAMAGE)
	var a := {"ok": true, "t": "attack", "target": target.id, "target_name": target.name, "key": key, "name": o["name"],
		"kind": o["kind"], "warnings": warnings, "manual": real_d20 != null, "missile": AttackMath.missile(o),
		"bonus_action": bool(o.get("bonus_action", false))}
	if str(o["kind"]) == "save":
		return _save_attack(a, o, target, rng, real_dmg)
	var exh := model.exhaustion_effects()
	var sit := AttackMath.situation(c, target, o, AttackMath.foes_of(enc, c), exh, enc.effects)
	var cover := AttackMath.cover_between(c, target, enc.walls, enc.creatures)
	if cover != "":
		warnings.append("%s has %s cover" % [target.name, cover])
	if str(sit["blocked"]) != "":
		return PlayerActions.refuse("cannot_attack")
	var asked := PlayerActions.text_of(msg.get("adv"))
	var mode := AttackMath.combine(asked == "adv" or not (sit["adv"] as Array).is_empty(),
		asked == "dis" or not (sit["dis"] as Array).is_empty())
	var roll := AttackMath.roll_attack(o, Buffs.ac(target, model.ruleset_id()), mode, rng, int(AttackMath.COVER.get(cover, 5)), int(exh.get("d20_penalty", 0)),
		int(real_d20) if real_d20 != null else 0, bool(sit["auto_crit"]), AttackMath.crit_range(model),
		Buffs.attack_dice(c))
	var dmg := {"parts": [], "total": 0}
	var after := {"total": 0, "notes": []}
	if roll["hit"]:
		dmg = AttackMath.roll_damage(Buffs.with_damage(o, c, target), roll["crit"], rng, "advantage" if mode == "adv" else "")
		if real_dmg != null:
			dmg = AttackMath.typed_damage(Buffs.with_damage(o, c, target), roll["crit"], int(real_dmg), "advantage" if mode == "adv" else "")
		after = AttackMath.after_defenses(target, dmg["parts"], model.ruleset_id())
	a["hit"] = roll["hit"]
	a["crit"] = roll["crit"]
	a["total"] = roll["total"]
	a["d20"] = roll["d20"]
	a["mode"] = mode
	a["damage"] = int(after["total"])
	a["types"] = types_of(dmg)
	a["ruleset"] = model.ruleset_id()
	a["dmg"] = dmg
	a["shown"] = int(real_dmg) if real_dmg != null else 0
	a["extra"] = int(roll["total"]) - int(roll["d20"]) - int(o.get("bonus", 0)) + int(exh.get("d20_penalty", 0))
	var why := PackedStringArray()
	for x: Variant in sit["adv"]:
		why.append("▲ " + str(x))
	for x: Variant in sit["dis"]:
		why.append("▼ " + str(x))
	a["ask"] = "%s at %s, rolled %d" % [o["name"], target.name, int(roll["total"])]
	a.merge(attack_texts(o, target.name, roll, dmg, int(after["total"]), after["notes"], why))
	return a


## {text: the DM's line with the AC, public: everyone's}.
static func attack_texts(o: Dictionary, target_name: String, roll: Dictionary, dmg: Dictionary, amount: int, notes: Array,
		why: PackedStringArray) -> Dictionary:
	return {"text": AttackMath.result_text(o, target_name, roll, dmg, amount) + (" (%s)" % ", ".join(notes) if not notes.is_empty() else "")
		+ (" — %s" % ", ".join(why) if not why.is_empty() else ""), "public": _public(o, target_name, roll, amount, types_of(dmg))}


static func save_texts(o: Dictionary, target_name: String, s: Dictionary, dc: int, amount: int, types: PackedStringArray) -> Dictionary:
	var verdict := "saves" if s["saved"] else "fails"
	return {"text": "%s: %s %s the DC %d %s save (%d) — %d %s damage" % [o["name"], target_name, verdict, dc, o["save"]["ability"],
		int(s["total"]), amount, "/".join(types)],
		"public": "%s: %s %s the save — %d %s damage" % [o["name"], target_name, verdict, amount, "/".join(types)]}


static func _save_attack(a: Dictionary, o: Dictionary, target: CreatureState, rng: RandomNumberGenerator,
		real_dmg: Variant) -> Dictionary:
	var sv: Dictionary = o["save"]
	var s := AttackMath.roll_save(target, str(sv["ability"]), int(sv["dc"]), {}, rng)
	var dmg := AttackMath.roll_damage(o, false, rng)
	if real_dmg != null:
		dmg = AttackMath.typed_damage(o, false, int(real_dmg))
	var full := int(AttackMath.after_defenses(target, dmg["parts"]).get("total", 0))
	var amount := full
	if bool(s["saved"]):
		amount = floori(full / 2.0) if bool(sv.get("half", false)) else 0
	a["hit"] = amount > 0
	a["crit"] = false
	a["total"] = int(s["total"])
	a["d20"] = int(s["d20"])
	a["damage"] = amount
	a["types"] = types_of(dmg)
	a["saved"] = bool(s["saved"])
	a["dmg"] = dmg
	a["shown"] = int(real_dmg) if real_dmg != null else 0
	a["ask"] = "%s at %s" % [o["name"], target.name]
	a.merge(save_texts(o, target.name, s, int(sv["dc"]), amount, a["types"]))
	return a


static func types_of(dmg: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for p: Dictionary in dmg.get("parts", []):
		if str(p.get("type", "")) != "" and not str(p["type"]) in out:
			out.append(str(p["type"]))
	return out


## What everyone sees: the roll and hit or miss, never the AC.
static func _public(o: Dictionary, target_name: String, roll: Dictionary, amount: int, types: PackedStringArray) -> String:
	if not roll["hit"]:
		return "%s at %s: %d — miss%s" % [o["name"], target_name, int(roll["total"]), " (natural 1)" if roll["fumble"] else ""]
	return "%s at %s: %d — %s %d %s damage" % [o["name"], target_name, int(roll["total"]), "CRITICAL HIT!" if roll["crit"] else "hit,",
		amount, "/".join(types)]


## Before the DM's tap is applied: the target is still on the map and alive.
static func recheck(ctx: Dictionary, a: Dictionary) -> Dictionary:
	var enc: EncounterState = ctx.get("enc")
	var t := enc.get_creature(str(a.get("target", ""))) if enc != null else null
	if t == null:
		var r := PlayerActions.refuse("no_target")
		r["msg"] = "%s is no longer on the map." % a.get("target_name", "The target")
		return r
	if t.is_dead():
		return PlayerActions.refuse("dead")
	return a


## Applies the damage to the target: {ok, undo, what}.
static func apply(ctx: Dictionary, a: Dictionary) -> Dictionary:
	var enc: EncounterState = ctx.get("enc")
	var t := enc.get_creature(str(a.get("target", ""))) if enc != null else null
	if t == null:
		return PlayerActions.refuse("no_target")
	var before := PlayerEdits._fields(t, PlayerEdits.HP_FIELDS)
	var amount := int(a.get("damage", 0))
	var fort := AttackMath.fortitude(t, amount, a.get("types", []) if a.get("types") is Array else [], bool(a.get("crit", false)),
		str(a.get("ruleset", RulesDB.DEFAULT_RULESET)))
	if bool(fort["applies"]):
		enc.log_event("dice", "%s: %s" % [t.name, fort["text"]], {"id": t.id})
	amount = int(fort["amount"])
	if amount > 0:
		enc.damage(t.id, amount, bool(a.get("crit", false)))
	return {"ok": true, "what": describe(a),
		"undo": {"kind": "table", "creature": t.id, "before": before, "after": PlayerEdits._fields(t, PlayerEdits.HP_FIELDS)}}


## A weapon not in hand is drawn with the attack.
static func draw(ctx: Dictionary, key: String) -> void:
	var rec: Dictionary = ctx.get("rec", {})
	if rec.is_empty():
		return
	for o in AttackMath.character_attacks(CharacterModel.new(rec)):
		if str(o["key"]) == key:
			AttackMath.draw_weapon(ctx.get("sync"), str(ctx.get("cid", "")), o)
			return


static func describe(a: Dictionary) -> String:
	return "%d %s damage to %s (%s)" % [int(a.get("damage", 0)), "/".join(a.get("types", PackedStringArray())),
		a.get("target_name", ""), a.get("name", "")]


## The character's attacks for its phone: {key, name, kind, summary, reach, range, save, note, mastery, hand}.
static func sheet_part(model: CharacterModel) -> Array:
	var out: Array = []
	for o in AttackMath.character_attacks(model):
		out.append({"key": o["key"], "name": o["name"], "kind": o["kind"], "summary": AttackMath.summary(o),
			"reach": int(o.get("reach", 0)), "range": o.get("range", []), "note": str(o.get("note", "")),
			"save": str((o.get("save", {}) as Dictionary).get("ability", "")), "mastery": str(o.get("mastery", "")),
			"hand": str(o.get("hand", ""))})
	return out


## What the character holds and can take in hand: {main, off, weapons: [{key, name, two_handed}], shield (one is listed)}.
static func hands_part(model: CharacterModel) -> Dictionary:
	var hold := AttackMath.wielding(model)
	var weapons: Array = []
	var seen := {}
	for w in AttackMath.weapons_of(model):
		var k := AttackMath.weapon_key(w)
		if seen.has(k):
			continue
		seen[k] = true
		var nm := str(model.db.weapon(str(w["id"])).get("name", w.get("name", w["id"])))
		var bonus := Coerce.to_int(w.get("bonus"), 0)
		weapons.append({"key": k, "name": nm + (" %+d" % bonus if bonus != 0 else ""), "two_handed": AttackMath.two_handed(model, k)})
	return {"main": hold["main"], "off": hold["off"], "weapons": weapons,
		"shield": AttackMath.shield_listed(model) or hold["off"] == "shield"}


## A phone puts [param msg].key ("" empties it, "shield" in the off hand) in [param msg].hand: {ok, t: "wield", patch,
## before, noop}.
static func check_wield(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	var rec: Dictionary = ctx.get("rec", {})
	if rec.is_empty():
		return PlayerActions.refuse("no_sheet")
	var hand := PlayerActions.text_of(msg.get("hand"))
	var key := PlayerActions.text_of(msg.get("key"))
	var model := CharacterModel.new(rec)
	var hands := hands_part(model)
	var ok := key == "" or (key == "shield" and hand == "off" and bool(hands["shield"]))
	for w: Dictionary in hands["weapons"]:
		ok = ok or str(w["key"]) == key
	if not hand in ["main", "off"] or not ok:
		return PlayerActions.refuse("bad_request")
	var now := AttackMath.wielding(model)
	var hold := AttackMath.wield(model, now, hand, key)
	return {"ok": true, "t": "wield", "hand": hand, "name": hand_name(model, key), "patch": {"wielding": hold},
		"before": {"wielding": now}, "noop": hold == now}


static func hand_name(model: CharacterModel, key: String) -> String:
	if key == "shield":
		return "the shield"
	for w: Dictionary in hands_part(model)["weapons"]:
		if str(w["key"]) == key:
			return "the " + str(w["name"])
	return ""
