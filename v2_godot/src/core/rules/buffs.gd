class_name Buffs
extends RefCounted

## Spells that change a creature's numbers while they last (Bless, Shield of Faith, Haste, Hunter's Mark ...): kept in
## the creature's extra[KEY] as [{id, name, by (the caster's creature id, "" = unknown), cast_id, concentration,
## ends_round (in a fight: ends when the caster's turn in that round starts), rounds_left (out of one)}]. Nothing is
## written into the creature's own numbers (the table's AC goes back into the character file): the rolls ask here —
## ac(), attack_dice(), save_dice(), save_advantage(), damage_parts(), situation() — so the DM's dialogs, the AI DM and
## the phones all count them. SpellTracker ends them with the caster's Concentration or their duration.

const KEY := "buffs"
## A temporary bonus the DM types (a magic item, a blessing of the story): its own "rule" in the entry.
const CUSTOM := "custom"

## spell id -> what it does: ac (+/-), ac_min {ruleset: AC} (Barkskin), attack / save / check (dice added, "-1d4" takes
## away), save_adv / save_dis (abilities), dex_save (flat), attacked_dis (attackers have Disadvantage), damage (+dice on the
## caster's hits against the creature: "by" = the caster), damage_type, speed (+ft), targets (how many), foe (cast on foes),
## self (only the caster), text (what the DM is reminded of).
const TABLE := {
	"bless": {"attack": "1d4", "save": "1d4", "targets": 3, "text": "+1d4 to attack rolls and saving throws"},
	"bane": {"attack": "-1d4", "save": "-1d4", "targets": 3, "foe": true, "text": "-1d4 to attack rolls and saving throws"},
	"shield-of-faith": {"ac": 2, "targets": 1, "text": "+2 AC"},
	"haste": {"ac": 2, "save_adv": ["DEX"], "targets": 1,
		"text": "+2 AC, Advantage on DEX saves, speed doubled, one extra action (Attack, Dash, Disengage, Hide or Utilize)"},
	"slow": {"ac": -2, "dex_save": -2, "targets": 6, "foe": true,
		"text": "-2 AC and DEX saves, half speed, no reactions, an action or a bonus action (not both)"},
	"shield": {"ac": 5, "self": true, "targets": 1, "text": "+5 AC until the start of its next turn, no damage from Magic Missile"},
	"blur": {"attacked_dis": true, "self": true, "targets": 1, "text": "attackers have Disadvantage (unless they see without sight)"},
	"guidance": {"check": "1d4", "targets": 1, "text": "+1d4 to one ability check"},
	"resistance": {"save": "1d4", "targets": 1, "text": "+1d4 to one saving throw"},
	"hunters-mark": {"damage": "1d6", "damage_type": "force", "foe": true, "targets": 1,
		"text": "the caster's attacks deal +1d6 damage to it"},
	"hex": {"damage": "1d6", "damage_type": "necrotic", "foe": true, "targets": 1,
		"text": "the caster's attacks deal +1d6 necrotic damage to it; Disadvantage on checks with one ability"},
	"longstrider": {"speed": 10, "targets": 1, "text": "+10 ft speed"},
	"barkskin": {"ac_min": {"srd-5.1": 16, "srd-5.2.1": 17}, "targets": 1, "text": "AC at least 16 (2014) / 17 (2024)"},
	"protection-from-evil-and-good": {"attacked_dis_types": ["aberration", "celestial", "elemental", "fey", "fiend", "undead"],
		"targets": 1, "text": "aberrations, celestials, elementals, fey, fiends and undead have Disadvantage attacking it; it cannot be charmed, frightened or possessed by them"},
	"heroism": {"targets": 1, "text": "immune to Frightened; temporary HP equal to the caster's modifier at the start of each of its turns"},
	"sanctuary": {"targets": 1, "text": "attackers must make a WIS save or choose another target"},
	"stoneskin": {"targets": 1, "text": "resistance to bludgeoning, piercing and slashing damage"},
	"mage-armor": {"targets": 1, "text": "base AC 13 + DEX modifier while it wears no armor"},
}


## The creature's buffs (a copy).
static func list(c: CreatureState) -> Array:
	if c == null:
		return []
	var v: Variant = c.extra.get(KEY)
	return (v as Array).duplicate(true) if v is Array else []


## The spell's name in the rules ("Shield of Faith"), else from its id.
static func display_name(spell_id: String) -> String:
	for rs in [RulesDB.DEFAULT_RULESET, "srd-5.1"]:
		var n := str(RulesDB.load_ruleset(rs).spell(spell_id).get("name", ""))
		if n != "":
			return n
	return spell_id.replace("-", " ").capitalize()


## What entry [param b] does: a custom bonus's own rule, else its spell's.
static func of(b: Dictionary) -> Dictionary:
	return b["rule"] if b.get("rule") is Dictionary else TABLE.get(str(b.get("id", "")), {})


## A custom bonus's rule: [param ac] (+/-), [param attack] / [param save] ("+1", "-2", "1d4", "" = none) on the creature's
## own rolls, [param damage] extra dice or a number on its own hits ([param damage_type]); its text says it all.
static func custom_rule(ac_bonus: int, attack: String, save: String, damage: String, damage_type: String = "") -> Dictionary:
	var out := {}
	var bits := PackedStringArray()
	if ac_bonus != 0:
		out["ac"] = ac_bonus
		bits.append("%+d AC" % ac_bonus)
	for pair: Array in [["attack", attack, "attack rolls"], ["save", save, "saving throws"]]:
		var v := _signed(str(pair[1]))
		if v != "":
			out[pair[0]] = v.trim_prefix("+")
			bits.append("%s to %s" % [v, pair[2]])
	var dmg := _signed(damage)
	if dmg != "":
		out["own_damage"] = dmg.trim_prefix("+")
		out["damage_type"] = damage_type.strip_edges().to_lower()
		bits.append("%s%s damage on its hits" % [dmg, " " + out["damage_type"] if out["damage_type"] != "" else ""])
	out["text"] = ", ".join(bits) if not bits.is_empty() else "no change"
	return out


## "+2", "-1", "+1d4" from what the DM typed ("2", "+1d4", "-1"); "" when it is empty or no dice expression.
static func _signed(v: String) -> String:
	var t := v.strip_edges().replace(" ", "")
	if t == "" or t == "0" or t == "+0" or t == "-0":
		return ""
	if not (t.begins_with("+") or t.begins_with("-")):
		t = "+" + t
	return t if DiceRoller.is_valid("0" + t) else ""


static func is_buff(spell_id: String) -> bool:
	return TABLE.has(spell_id)


static func rule(spell_id: String) -> Dictionary:
	return TABLE.get(spell_id, {})


## Puts buff [param spell_id] on [param c] (one of each spell per caster: a second cast replaces it).
## [param info]: {name, by, cast_id, concentration, ends_round, rounds_left}.
static func add(enc: EncounterState, c: CreatureState, spell_id: String, info: Dictionary = {}) -> void:
	if enc == null or c == null or not (TABLE.has(spell_id) or (spell_id == CUSTOM and info.get("rule") is Dictionary)):
		return
	var by := str(info.get("by", ""))
	var label := str(info.get("name", display_name(spell_id) if spell_id != CUSTOM else "Bonus"))
	var keep := list(c).filter(func(b: Dictionary) -> bool:
		return not (str(b.get("id")) == spell_id and str(b.get("by", "")) == by and (spell_id != CUSTOM or str(b.get("name")) == label)))
	var entry := {"id": spell_id, "name": label, "by": by,
		"cast_id": str(info.get("cast_id", "")), "concentration": bool(info.get("concentration", false))}
	for k in ["ends_round", "rounds_left"]:
		if info.has(k):
			entry[k] = int(info[k])
	if spell_id == CUSTOM:
		entry["rule"] = (info["rule"] as Dictionary).duplicate(true)
	keep.append(entry)
	_store(enc, c, keep)
	enc.log_event("spell", "%s: %s (%s)" % [c.name, entry["name"], of(entry).get("text", "")], {"id": c.id, "buff": spell_id})


## Takes off the buffs of [param c] that [param pred] (func(entry) -> bool) picks; how many went.
static func remove_where(enc: EncounterState, c: CreatureState, pred: Callable) -> int:
	if enc == null or c == null:
		return 0
	var all := list(c)
	var keep := all.filter(func(b: Dictionary) -> bool: return not pred.call(b))
	if keep.size() != all.size():
		_store(enc, c, keep)
	return all.size() - keep.size()


## Every creature's buffs [param pred] picks go; the names taken off ("Bless on Mira").
static func remove_everywhere(enc: EncounterState, pred: Callable) -> PackedStringArray:
	var out := PackedStringArray()
	if enc == null:
		return out
	for c in enc.creatures:
		for b: Dictionary in list(c):
			if pred.call(b):
				out.append("%s on %s" % [b["name"], c.name])
		remove_where(enc, c, pred)
	return out


static func _store(enc: EncounterState, c: CreatureState, entries: Array) -> void:
	enc.update_creature(c.id, {KEY: null if entries.is_empty() else entries}, &"dm", false)


## AC with the buffs ([param ruleset] for Barkskin's minimum).
static func ac(c: CreatureState, ruleset: String = RulesDB.DEFAULT_RULESET) -> int:
	if c == null:
		return 10
	var out := c.ac
	var floor_ac := 0
	for b: Dictionary in list(c):
		var r := of(b)
		out += int(r.get("ac", 0))
		if r.get("ac_min") is Dictionary:
			floor_ac = maxi(floor_ac, int((r["ac_min"] as Dictionary).get(ruleset, 16)))
	return maxi(out, floor_ac)


## The dice [param c]'s buffs add to its attack rolls ("+1d4", "+1d4-1d4"; "" = none).
static func attack_dice(c: CreatureState) -> String:
	return _dice(c, "attack")


## The dice [param c]'s buffs add to its saving throws of [param ability] ("" = none; Slow's -2 on DEX saves too).
static func save_dice(c: CreatureState, ability: String) -> String:
	var out := _dice(c, "save")
	if ability == "DEX":
		var flat := 0
		for b: Dictionary in list(c):
			flat += int(of(b).get("dex_save", 0))
		if flat != 0:
			out += "%+d" % flat
	return out


## The dice for [param c]'s ability checks (Guidance).
static func check_dice(c: CreatureState) -> String:
	return _dice(c, "check")


static func _dice(c: CreatureState, key: String) -> String:
	var out := ""
	for b: Dictionary in list(c):
		var d := str(of(b).get(key, ""))
		if d != "":
			out += d if d.begins_with("-") else "+" + d
	return out


## True when a buff gives [param c] Advantage on saves of [param ability] (Haste: DEX).
static func save_advantage(c: CreatureState, ability: String) -> bool:
	for b: Dictionary in list(c):
		if ability in (of(b).get("save_adv", []) as Array):
			return true
	return false


## The extra damage parts [param attacker]'s hits deal to [param target] (Hunter's Mark, Hex: the caster's marks).
static func damage_parts(attacker: CreatureState, target: CreatureState) -> Array:
	var out: Array = []
	if attacker == null or target == null:
		return out
	for b: Dictionary in list(target):
		var r := of(b)
		if str(r.get("damage", "")) != "" and str(b.get("by", "")) == attacker.id:
			out.append({"dice": str(r["damage"]), "type": str(r.get("damage_type", "")), "from": str(b["name"])})
	for b: Dictionary in list(attacker):
		var r := of(b)
		if str(r.get("own_damage", "")) != "":
			out.append({"dice": str(r["own_damage"]), "type": str(r.get("damage_type", "")), "from": str(b["name"])})
	return out


## [param o] with the extra damage of [param attacker]'s marks on [param target] (a copy; o itself when none).
static func with_damage(o: Dictionary, attacker: CreatureState, target: CreatureState) -> Dictionary:
	var extra := damage_parts(attacker, target)
	if extra.is_empty():
		return o
	var out := o.duplicate(true)
	var parts: Array = (out.get("damage", []) as Array).duplicate(true)
	parts.append_array(extra)
	out["damage"] = parts
	return out


## Disadvantage reasons on attacks against [param target] from its buffs (Blur; Protection from Evil and Good against
## the creature types it names, [param attacker_type] from the attacker's stat block).
static func situation(attacker: CreatureState, target: CreatureState, dis: Array, ruleset: String = RulesDB.DEFAULT_RULESET) -> void:
	if target == null:
		return
	for b: Dictionary in list(target):
		var r := of(b)
		if bool(r.get("attacked_dis", false)):
			dis.append("%s is under %s" % [target.name, b["name"]])
		var types: Array = r.get("attacked_dis_types", [])
		if not types.is_empty() and attacker != null:
			var t := str(AttackMath.monster_of(attacker, ruleset).get("type", "")).to_lower()
			for x: Variant in types:
				if t.begins_with(str(x)):
					dis.append("%s is protected from %ss (%s)" % [target.name, x, b["name"]])
					break


## "Bless (+1d4 to attack rolls and saving throws), Shield of Faith (+2 AC)" — "" without buffs.
static func text(c: CreatureState) -> String:
	var parts := PackedStringArray()
	for b: Dictionary in list(c):
		parts.append("%s (%s)" % [b["name"], of(b).get("text", "")])
	return ", ".join(parts)


## What a phone shows of [param c]'s buffs: [{name, text, left}] — left is "2 rounds", "until the end of round 4",
## "while the caster concentrates" or "" (until taken off).
static func phone_entries(c: CreatureState, enc: EncounterState = null) -> Array:
	var out: Array = []
	for b: Dictionary in list(c):
		var left := ""
		if b.has("ends_round"):
			var n := int(b["ends_round"]) - (enc.initiative.round_number if enc != null and enc.initiative.in_combat else 0)
			left = ("%d round%s" % [n, "s" if n != 1 else ""]) if enc != null and enc.initiative.in_combat and n > 0 \
				else "until round %d" % int(b["ends_round"])
		elif b.has("rounds_left"):
			left = "%d round%s" % [int(b["rounds_left"]), "s" if int(b["rounds_left"]) != 1 else ""]
		elif bool(b.get("concentration", false)):
			left = "while the caster concentrates"
		out.append({"name": str(b.get("name", "")), "text": str(of(b).get("text", "")), "left": left})
	return out


## "Bless, Shield of Faith" — "" without buffs.
static func names(c: CreatureState) -> String:
	return ", ".join(list(c).map(func(b: Dictionary) -> String: return str(b["name"])))
