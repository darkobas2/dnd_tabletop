class_name SpellTargets
extends RefCounted

## A spell aimed at creatures (SpellMath.targets_of), the same for the phone's casts and the DM's: which creatures it may
## target, the save or spell attack rolled for each, its damage and a failed save's conditions applied, and taken back.

const FIELDS: PackedStringArray = ["hp", "hp_temp", "death_saves", "conditions"]
const ABILITY_NAMES := {"STR": "Strength", "DEX": "Dexterity", "CON": "Constitution", "INT": "Intelligence",
	"WIS": "Wisdom", "CHA": "Charisma"}


## {ok, ids, warnings} or a refusal {ok: false, code, msg}: [param ids] are 1..count distinct creatures on the map,
## seen, alive and within range of [param caster]. [param relaxed] (the DM decides): too many or out of range only warn,
## and a creature gone, hidden or dead is left out with a warning.
static func pick(enc: EncounterState, caster: CreatureState, spell: Dictionary, slot_level: int, ids: Variant,
		relaxed: bool) -> Dictionary:
	var t := SpellMath.targets_of(spell, slot_level)
	var spell_name := str(spell.get("name", "The spell"))
	var given: Array = ids if typeof(ids) == TYPE_ARRAY else []
	var out := PackedStringArray()
	var warnings := PackedStringArray()
	for v: Variant in given:
		var id := str(v) if typeof(v) == TYPE_STRING else ""
		var c := enc.get_creature(id) if enc != null and id != "" else null
		var why := ""
		var code := "no_target"
		if c == null or not c.is_visible:
			why = "a creature not on the map"
		elif c.is_dead():
			why = "%s is dead" % c.name
			code = "dead"
		elif c == caster:
			why = "%s cannot target themselves" % c.name
		elif id in out:
			continue
		if why != "":
			if not relaxed:
				return _refuse(code, "%s: %s." % [spell_name, why])
			warnings.append(why + " (left out)")
			continue
		var ft := AttackMath.distance_ft(caster, c) if caster != null else 0
		if caster != null and ft > int(t.get("range_ft", 0)):
			var far := "%s is %d ft away; %s reaches %d ft" % [c.name, ft, spell_name, int(t["range_ft"])]
			if not relaxed:
				return _refuse("out_of_range", far + ".")
			warnings.append(far)
		out.append(id)
	if out.is_empty() and not relaxed:
		return _refuse("no_target", "Pick who %s targets." % spell_name)
	var count := int(t.get("count", 1))
	if out.size() > count:
		var many := "%s targets %d creature%s at this level" % [spell_name, count, "" if count == 1 else "s"]
		if not relaxed:
			return _refuse("too_many_targets", many + "; %d picked." % out.size())
		warnings.append("%s; %d picked" % [many, out.size()])
	return {"ok": true, "ids": out, "warnings": warnings}


## Rolls [param spell] at [param slot_level] against each of [param ids]: a save against [param numbers].dc, or a spell
## attack with [param numbers].attack (minus .penalty) against the AC, with what the map gives (Prone, cover, a foe
## within 5 ft of a ranged attack); the damage of its first damage roll (half on a save that halves) after the target's
## defenses; the conditions of a failed save the target is not immune to. numbers: {dc, attack, penalty, ruleset,
## exhaustion}. {hits: [{id, name, kind, saved | hit, crit, total, d20, dc | ac, damage, types, conditions}], text (the
## DM's, with the AC), public}.
static func roll(enc: EncounterState, caster: CreatureState, spell: Dictionary, slot_level: int, ids: Array,
		numbers: Dictionary, rng: RandomNumberGenerator = null) -> Dictionary:
	var t := SpellMath.targets_of(spell, slot_level)
	var kind := str(t.get("kind", "save"))
	var ruleset := str(numbers.get("ruleset", RulesDB.DEFAULT_RULESET))
	var save: Dictionary = spell.get("save", {}) if typeof(spell.get("save")) == TYPE_DICTIONARY else {}
	var ability := str(save.get("ability", "WIS"))
	var dc := int(numbers.get("dc", 10))
	var conds := SpellMath.fail_conditions(spell) if kind == "save" else PackedStringArray()
	var dmg_roll := _damage_roll(spell)
	var dice := SpellMath.dice_at(dmg_roll, Coerce.to_int(spell.get("level"), 0), slot_level) if not dmg_roll.is_empty() else ""
	var types: Array = dmg_roll.get("types", []) if typeof(dmg_roll.get("types")) == TYPE_ARRAY else []
	var dtype := str(types[0]) if not types.is_empty() else ""
	var o := {"kind": str(spell.get("attack", "ranged")), "bonus": int(numbers.get("attack", 0)), "reach": AttackMath.FEET,
		"range": [int(t.get("range_ft", 0)), int(t.get("range_ft", 0))], "name": str(spell.get("name", ""))}
	var hits: Array = []
	var lines := PackedStringArray()
	var shown := PackedStringArray()
	for id: Variant in ids:
		var c := enc.get_creature(str(id)) if enc != null else null
		if c == null:
			continue
		var h := {"id": c.id, "name": c.name, "kind": kind, "damage": 0, "types": [dtype] if dtype != "" else [], "conditions": [],
			"crit": false}
		var landed := false
		if kind == "attack":
			var sit := AttackMath.situation(caster, c, o, AttackMath.foes_of(enc, caster) if caster != null else [],
				numbers.get("exhaustion", {}) as Dictionary, enc.effects)
			var cover := AttackMath.cover_between(caster, c, enc.walls, enc.creatures) if caster != null else ""
			var r := AttackMath.roll_attack(o, Buffs.ac(c), str(sit["mode"]), rng, int(AttackMath.COVER.get(cover, 0)),
				int(numbers.get("penalty", 0)), 0, bool(sit["auto_crit"]))
			landed = bool(r["hit"])
			h.merge({"hit": landed, "crit": bool(r["crit"]), "total": int(r["total"]), "d20": int(r["d20"]), "ac": int(r["ac"])})
		else:
			var s := AttackMath.roll_save(c, ability, dc, {}, rng)
			landed = not bool(s["saved"])
			h.merge({"saved": bool(s["saved"]), "total": int(s["total"]), "d20": int(s["d20"]), "dc": dc})
		var notes: Array = []
		if dice != "" and (landed or str(save.get("success", "")) == "half"):
			var d := DiceRoller.roll(AttackMath.crit_dice(dice) if bool(h["crit"]) else dice, rng)
			var after := AttackMath.after_defenses(c, [{"type": dtype, "total": maxi(0, d.total)}], ruleset)
			h["damage"] = SpellMath.damage_after_save(int(after["total"]), not landed, str(save.get("success", "none"))) \
				if kind == "save" else int(after["total"])
			notes = after["notes"]
		if landed and kind == "save":
			var imm: Variant = AttackMath.monster_of(c, ruleset).get("condition_immunities")
			var immune: Array = imm if typeof(imm) == TYPE_ARRAY else []
			for cond in conds:
				if cond in immune:
					notes.append("immune to %s" % cond)
				else:
					(h["conditions"] as Array).append(cond)
		hits.append(h)
		lines.append(_line(h, ability, notes, true))
		shown.append(_line(h, ability, notes, false))
	var nm := str(spell.get("name", ""))
	return {"hits": hits, "text": "%s: %s" % [nm, "; ".join(lines)] if not lines.is_empty() else "",
		"public": "%s: %s" % [nm, "; ".join(shown)] if not shown.is_empty() else ""}


## Damage and conditions of [param hits] (roll()) on the map: the undo entries [{id, name, before, after}] (FIELDS).
static func apply(enc: EncounterState, hits: Array) -> Array:
	var out: Array = []
	for h: Variant in hits:
		var c := enc.get_creature(str((h as Dictionary).get("id", ""))) if enc != null and typeof(h) == TYPE_DICTIONARY else null
		if c == null:
			continue
		var before := fields(c)
		if int(h.get("damage", 0)) > 0:
			enc.damage(c.id, int(h["damage"]), bool(h.get("crit", false)))
		for cond: Variant in h.get("conditions", []):
			if not c.is_dead() and not c.has_condition(str(cond)):
				enc.set_condition(c.id, str(cond), true)
		var after := fields(c)
		if after != before:
			out.append({"id": c.id, "name": c.name, "before": before, "after": after})
	return out


## Takes [param entries] (apply()) back where the creature still shows what the spell made; the names of those that
## changed since or are gone.
static func undo(enc: EncounterState, entries: Array) -> PackedStringArray:
	var missed := PackedStringArray()
	for e: Variant in entries:
		var d: Dictionary = e if typeof(e) == TYPE_DICTIONARY else {}
		var c := enc.get_creature(str(d.get("id", ""))) if enc != null else null
		if c == null or fields(c) != d.get("after"):
			missed.append(str(d.get("name", "?")))
			continue
		enc.update_creature(c.id, d["before"], &"dm", false)
	return missed


static func fields(c: CreatureState) -> Dictionary:
	var d := c.to_dict()
	var out := {}
	for k in FIELDS:
		out[k] = JSON.parse_string(JSON.stringify(d.get(k)))
	return out


## The spell's damage on the cast: its first damage roll, none for a spell whose damage comes later.
static func _damage_roll(spell: Dictionary) -> Dictionary:
	if str(spell.get("id", "")) in SpellMath.NO_CAST_DAMAGE:
		return {}
	for r: Variant in (spell.get("rolls", []) if typeof(spell.get("rolls")) == TYPE_ARRAY else []):
		if typeof(r) == TYPE_DICTIONARY and str((r as Dictionary).get("kind", "")) == "damage":
			return r
	return {}


## "Goblin fails the DC 13 Wisdom save (7) — Prone, Incapacitated", "Goblin: hit (17 vs AC 15) — 14 radiant damage";
## [param dm] false leaves the AC out.
static func _line(h: Dictionary, ability: String, notes: Array, dm: bool) -> String:
	var s := ""
	if str(h["kind"]) == "attack":
		var vs := " vs AC %d" % int(h["ac"]) if dm else ""
		s = "%s: %s (%d%s)" % [h["name"], "critical hit" if bool(h["crit"]) else ("hit" if bool(h["hit"]) else "miss"),
			int(h["total"]), vs]
	else:
		s = "%s %s the DC %d %s save (%d)" % [h["name"], "makes" if bool(h["saved"]) else "fails", int(h["dc"]),
			ABILITY_NAMES.get(ability, ability), int(h["total"])]
	var bits := PackedStringArray()
	if int(h["damage"]) > 0:
		bits.append(("%d %s damage" % [int(h["damage"]), "/".join(PackedStringArray(h["types"]))]).replace("  ", " "))
	if not (h["conditions"] as Array).is_empty():
		bits.append(", ".join(PackedStringArray(h["conditions"])))
	if not bits.is_empty():
		s += " — " + ", ".join(bits)
	if not notes.is_empty():
		s += " (%s)" % ", ".join(PackedStringArray(notes))
	return s


static func _refuse(code: String, msg: String) -> Dictionary:
	return {"ok": false, "code": code, "msg": msg}
