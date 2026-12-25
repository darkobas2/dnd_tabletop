class_name AttackMath
extends RefCounted

## Attacks at the table: what a creature can attack with (a stat block's actions, a character's weapons, unarmed strike
## and attack or save cantrips), the distance and range, Advantage and Disadvantage from conditions and range, the d20
## against the target's AC, damage (dice doubled on a critical hit) and the target's resistances, immunities and
## vulnerabilities.
##
## An attack option: {key, name, source (monster|weapon|unarmed|cantrip|custom), kind (melee|ranged|save), bonus,
## reach (ft), range [normal, long] (ft, [] for melee), damage [{dice, type, cond}], save {ability, dc, half},
## area {shape, size_ft}, recharge, uses, count (attacks per use), mastery, note, text}.

const FEET := 5
## Conditions that give the attacker Disadvantage / the attacks against the creature Advantage (both editions).
const ATTACKER_DIS: PackedStringArray = ["Blinded", "Frightened", "Poisoned", "Prone", "Restrained"]
const TARGET_ADV: PackedStringArray = ["Blinded", "Paralyzed", "Petrified", "Restrained", "Stunned", "Unconscious"]
## A hit from within 5 feet is a critical hit.
const AUTO_CRIT: PackedStringArray = ["Paralyzed", "Unconscious"]
const INCAPACITATED: PackedStringArray = ["Incapacitated", "Paralyzed", "Petrified", "Stunned", "Unconscious"]
const COVER := {"": 0, "half": 2, "three-quarters": 5}
## Spell areas that change attack rolls (by the effect's or its spell's name): heavily obscured areas make everyone
## inside unseen and unseeing; Faerie Fire outlines the creatures in it.
const OBSCURING: PackedStringArray = ["darkness", "fog cloud", "sleet storm", "hunger of hadar", "cloudkill",
	"stinking cloud", "cloud of daggers"]
const OUTLINING: PackedStringArray = ["faerie fire"]
## 2014 classes proficient with single weapons beyond their categories (2024 lists them by property instead).
const PROF_2014 := {
	"bard": ["hand-crossbow", "longsword", "rapier", "shortsword"],
	"rogue": ["hand-crossbow", "longsword", "rapier", "shortsword"],
	"monk": ["shortsword"],
	"druid": ["club", "dagger", "dart", "javelin", "mace", "quarterstaff", "scimitar", "sickle", "sling", "spear"],
	"sorcerer": ["dagger", "dart", "sling", "quarterstaff", "light-crossbow"],
	"wizard": ["dagger", "dart", "sling", "quarterstaff", "light-crossbow"],
}
## 2024: martial weapons a class is proficient with by property.
const PROF_2024_MARTIAL := {"monk": ["light"], "rogue": ["finesse", "light"]}
const MASTERY := {
	"Cleave": "on a hit, a second melee attack against another creature within 5 ft of the first (no ability modifier to damage)",
	"Graze": "on a miss, damage equal to the ability modifier",
	"Nick": "the Light weapon's extra attack is part of the Attack action",
	"Push": "on a hit, push a Large or smaller target 10 ft away",
	"Sap": "on a hit, the target has Disadvantage on its next attack roll",
	"Slow": "on a hit with damage, the target's Speed drops by 10 ft until your next turn",
	"Topple": "on a hit, the target makes a CON save (DC 8 + mod + PB) or has the Prone condition",
	"Vex": "on a hit with damage, Advantage on your next attack roll against that creature",
}
const COUNT_WORDS := {"one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "twice": 2, "thrice": 3}

static var _rx_number: RegEx = null


# --- what a creature attacks with ------------------------------------------------------------------------------------

## The stat block a creature was made from: its link (MonsterFields.KEY), else a monster named like it ("Goblin 3"), for
## creatures that are no player character. {} when there is none.
static func monster_of(c: CreatureState, ruleset: String = RulesDB.DEFAULT_RULESET) -> Dictionary:
	if c == null:
		return {}
	var link: Variant = c.extra.get(MonsterFields.KEY)
	if typeof(link) == TYPE_DICTIONARY and str((link as Dictionary).get("id", "")) != "":
		var db := RulesDB.load_ruleset(Coerce.to_str((link as Dictionary).get("ruleset"), ruleset))
		var m := db.monster(str(link["id"]))
		if not m.is_empty():
			return m
	if c.is_player:
		return {}
	return monster_named(base_name(c.name), ruleset)


## A stat block by name: in [param ruleset], then the 2024 "<name> Warrior" (Goblin, Kobold, Bugbear...), then the other
## SRD. {} when none is called that.
static func monster_named(nm: String, ruleset: String = RulesDB.DEFAULT_RULESET) -> Dictionary:
	var other := "srd-5.1" if ruleset != "srd-5.1" else RulesDB.DEFAULT_RULESET
	for pick: Array in [[ruleset, nm], [ruleset, nm + " Warrior"], [other, nm]]:
		var m := RulesDB.load_ruleset(str(pick[0])).monster(str(pick[1]))
		if not m.is_empty() and str(m.get("name", "")).to_lower() == str(pick[1]).to_lower():
			return m
	return {}


## "Goblin 3" -> "Goblin", "Goblin_Archer" -> "Goblin Archer".
static func base_name(n: String) -> String:
	var s := n.replace("_", " ").strip_edges()
	var parts := s.rsplit(" ", true, 1)
	return parts[0] if parts.size() == 2 and parts[1].is_valid_int() else s


## The attacks of a stat block (actions and bonus actions with an attack roll or a saving throw and damage).
static func monster_attacks(m: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var multi := multiattack(m)
	for sec: String in ["actions", "bonus_actions"]:
		var list: Array = m.get(sec, []) if typeof(m.get(sec)) == TYPE_ARRAY else []
		for a: Variant in list:
			if typeof(a) != TYPE_DICTIONARY:
				continue
			var act: Dictionary = a
			var o := _monster_option(act, sec == "bonus_actions")
			if o.is_empty():
				continue
			o["count"] = int((multi["counts"] as Dictionary).get(_plain(str(act.get("name", ""))), 1))
			out.append(o)
	return out


static func _monster_option(a: Dictionary, bonus_action: bool) -> Dictionary:
	var nm := str(a.get("name", ""))
	var o := {"key": "m:" + CharacterRecord.slug(nm), "name": nm, "source": "monster", "text": str(a.get("text", "")),
		"bonus": 0, "reach": FEET, "range": [], "damage": [], "save": {}, "area": {}, "count": 1,
		"recharge": Coerce.to_int(a.get("recharge"), 0), "uses": Coerce.to_int(a.get("uses"), 0), "bonus_action": bonus_action}
	if typeof(a.get("attack")) == TYPE_DICTIONARY:
		var at: Dictionary = a["attack"]
		var t := str(at.get("type", "melee"))
		o["kind"] = "ranged" if t == "ranged" else "melee"
		o["bonus"] = Coerce.to_int(at.get("bonus"), 0)
		o["reach"] = Coerce.to_int(at.get("reach"), FEET) if t != "ranged" else 0
		if at.has("range"):
			var n := Coerce.to_int(at.get("range"), 0)
			o["range"] = [n, Coerce.to_int(at.get("long"), n)]
		o["damage"] = _parts(a.get("hit"))
		return o
	if typeof(a.get("save")) == TYPE_DICTIONARY and typeof(a.get("damage")) == TYPE_ARRAY:
		var sv: Dictionary = a["save"]
		o["kind"] = "save"
		o["save"] = {"ability": str(sv.get("ability", "DEX")), "dc": Coerce.to_int(sv.get("dc"), 10),
			"half": Coerce.to_bool(sv.get("half"), false)}
		o["damage"] = _parts(a.get("damage"))
		if typeof(a.get("area")) == TYPE_DICTIONARY:
			o["area"] = (a["area"] as Dictionary).duplicate()
		o["reach"] = 0
		return o
	return {}


static func _parts(v: Variant) -> Array:
	var out: Array = []
	for p: Variant in (v if typeof(v) == TYPE_ARRAY else []):
		if typeof(p) == TYPE_DICTIONARY and DiceRoller.is_valid(str((p as Dictionary).get("dice", ""))):
			out.append({"dice": str(p["dice"]), "type": str(p.get("type", "")), "cond": str(p.get("cond", ""))})
	return out


## The Multiattack action: {text, counts: {attack name (lower case): attacks per Multiattack}}.
static func multiattack(m: Dictionary) -> Dictionary:
	var out := {"text": "", "counts": {}}
	for a: Variant in (m.get("actions", []) if typeof(m.get("actions")) == TYPE_ARRAY else []):
		if typeof(a) == TYPE_DICTIONARY and str((a as Dictionary).get("name", "")) == "Multiattack":
			out["text"] = str(a.get("text", ""))
	var text := str(out["text"]).to_lower()
	if text == "":
		return out
	var names := PackedStringArray()
	for a: Variant in m.get("actions", []):
		if typeof(a) == TYPE_DICTIONARY and (typeof(a.get("attack")) == TYPE_DICTIONARY or typeof(a.get("save")) == TYPE_DICTIONARY):
			names.append(_plain(str(a.get("name", ""))))
	# "makes three Rend attacks", "two Claw attacks and one Bite attack"
	var rx := RegEx.create_from_string("(one|two|three|four|five|six|\\d+)\\s+([a-z' -]+?)\\s+attacks?")
	for hit in rx.search_all(text):
		var n := _count_word(hit.get_string(1))
		var what := hit.get_string(2).strip_edges()
		for nm in names:
			if what.ends_with(nm) and not (out["counts"] as Dictionary).has(nm):
				out["counts"][nm] = n
	# "makes two attacks, using Scimitar or Shortbow in any combination"
	var any := RegEx.create_from_string("makes (one|two|three|four|five|six|\\d+) attacks").search(text)
	if any != null:
		for nm in names:
			if text.contains(nm) and not (out["counts"] as Dictionary).has(nm):
				out["counts"][nm] = _count_word(any.get_string(1))
	return out


static func _count_word(w: String) -> int:
	return w.to_int() if w.is_valid_int() else int(COUNT_WORDS.get(w, 1))


## "Fire Breath (Recharge 5–6)" -> "fire breath".
static func _plain(n: String) -> String:
	return n.get_slice(" (", 0).strip_edges().to_lower()


## A character's attacks: its weapons (the record's "weapons", else the weapons named in its equipment text), unarmed
## strike, and the cantrips it has ready that make an attack roll or a saving throw against one target. The weapons in
## hand (wielding) come first, each option's "hand" says "main", "off" or "" (not in hand); two light weapons in hand add
## the off-hand bonus-action attack.
static func character_attacks(model: CharacterModel) -> Array[Dictionary]:
	var hold := wielding(model)
	var main_opts: Array[Dictionary] = []
	var off_opts: Array[Dictionary] = []
	var rest: Array[Dictionary] = []
	var used := {}
	for w in weapons_of(model):
		var key := weapon_key(w)
		var hand := ""
		for h in ["main", "off"]:
			if hand == "" and key == hold[h] and not used.has(h):
				hand = h
				used[h] = true
		for o in weapon_options(model, w):
			o["hand"] = hand
			_hand_note(model, o, hold)
			if hand == "main":
				main_opts.append(o)
			elif hand == "off":
				off_opts.append(o)
			else:
				rest.append(o)
	var out: Array[Dictionary] = main_opts + off_opts
	var second := off_hand_attack(model, hold)
	if not second.is_empty():
		out.append(second)
	out.append_array(rest)
	out.append(unarmed(model))
	var per_action := model.attacks_per_action()
	for o in out:
		if not bool(o.get("bonus_action", false)):
			o["count"] = per_action
	out.append_array(cantrip_options(model))
	for o in out:
		if not o.has("hand"):
			o["hand"] = ""
	return out


## "w:<weapon id>:<magic bonus>", the key of a weapon's attack options and of what wielding holds.
static func weapon_key(w: Dictionary) -> String:
	return "w:%s:%d" % [str(w.get("id", "")), Coerce.to_int(w.get("bonus"), 0)]


## True when the character's equipment text names a shield.
static func shield_listed(model: CharacterModel) -> bool:
	return RegEx.create_from_string("\\bshields?\\b").search(Coerce.to_str(model.data.get("equipment"), "").to_lower()) != null


## What the character holds: {main: weapon key or "", off: weapon key, "shield" or ""}. The record's "wielding" while
## its weapons are still the character's; else the first melee weapon, with a listed shield or a second light weapon.
static func wielding(model: CharacterModel) -> Dictionary:
	var keys := {}
	var light := {}
	var two_handed := {}
	var first_melee := ""
	var first := ""
	for w in weapons_of(model):
		var rec := model.db.weapon(str(w["id"]))
		var k := weapon_key(w)
		var props: Array = rec.get("properties", [])
		keys[k] = true
		if "light" in props and str(rec.get("kind", "")) == "melee":
			light[k] = true
		if "two-handed" in props:
			two_handed[k] = true
		if first == "":
			first = k
		if first_melee == "" and str(rec.get("kind", "")) == "melee":
			first_melee = k
	var raw: Variant = model.data.get("wielding")
	if typeof(raw) == TYPE_DICTIONARY:
		var main := Coerce.to_str((raw as Dictionary).get("main"), "")
		var off := Coerce.to_str((raw as Dictionary).get("off"), "")
		if main != "" and not keys.has(main):
			main = ""
		if off != "shield" and off != "" and not keys.has(off):
			off = ""
		if two_handed.has(main):
			off = ""
		return {"main": main, "off": off}
	var main := first_melee if first_melee != "" else first
	var off := ""
	if two_handed.has(main):
		pass
	elif shield_listed(model):
		off = "shield"
	elif light.has(main):
		for k: String in light:
			if k != main:
				off = k
				break
	return {"main": main, "off": off}


## [param hold] with [param key] put in [param hand] ("main" or "off"): a weapon in the off hand empties a two-handed
## main hand, a two-handed weapon in the main hand empties the off hand.
static func wield(model: CharacterModel, hold: Dictionary, hand: String, key: String) -> Dictionary:
	var out := {"main": str(hold.get("main", "")), "off": str(hold.get("off", ""))}
	if not hand in ["main", "off"]:
		return out
	out[hand] = key
	if hand == "off" and key != "" and two_handed(model, out["main"]):
		out["main"] = ""
	if hand == "main" and two_handed(model, key):
		out["off"] = ""
	return out


static func two_handed(model: CharacterModel, key: String) -> bool:
	var p := key.split(":")
	return p.size() > 1 and "two-handed" in (model.db.weapon(p[1]).get("properties", []) as Array)


## What the character holds after attacking with [param o], a weapon not in hand: drawn into the main hand (a two-handed
## grip empties the off hand). {} when nothing changes.
static func drawn_for(model: CharacterModel, o: Dictionary) -> Dictionary:
	if str(o.get("hand", "")) != "" or str(o.get("weapon", "")) == "":
		return {}
	var k := str(o["key"])
	var key := ":".join(k.split(":").slice(0, 3)) if k.begins_with("w:") else ""
	if key == "":
		return {}
	var hold := wield(model, wielding(model), "main", key)
	if k.ends_with(":2h"):
		hold["off"] = ""
	if str(hold["off"]) == key:
		hold["off"] = ""
	return hold


## Records the weapon [param o] drew into the character's hands (DM or phone attack); true when it changed.
static func draw_weapon(sync: CharacterSync, cid: String, o: Dictionary) -> bool:
	var rec := sync.record(cid) if sync != null and cid != "" else {}
	if rec.is_empty():
		return false
	var model := CharacterModel.new(rec)
	var hold := drawn_for(model, o)
	if hold.is_empty():
		return false
	return sync.edit(cid, func(r: Dictionary) -> Dictionary:
			var out := r.duplicate(true)
			out["wielding"] = hold
			return out,
		"%s draws the %s" % [str(rec.get("name", "")), str(o.get("name", ""))]) == OK


## The bonus-action attack with the off-hand light weapon while the main hand holds another light melee weapon: no
## ability modifier to the damage (unless negative) without the Two-Weapon Fighting style.
static func off_hand_attack(model: CharacterModel, hold: Dictionary) -> Dictionary:
	var main_w := {}
	var off_w := {}
	for w in weapons_of(model):
		if weapon_key(w) == hold["main"] and main_w.is_empty():
			main_w = w
		elif weapon_key(w) == hold["off"] and off_w.is_empty():
			off_w = w
	if off_w.is_empty() and hold["off"] == hold["main"]:
		off_w = main_w  # one entry, a pair of them ("2 handaxes")
	if main_w.is_empty() or off_w.is_empty():
		return {}
	for w: Dictionary in [main_w, off_w]:
		var rec := model.db.weapon(str(w["id"]))
		if str(rec.get("kind", "")) != "melee" or not "light" in (rec.get("properties", []) as Array):
			return {}
	var o: Dictionary = weapon_options(model, off_w)[0].duplicate(true)
	var rec := model.db.weapon(str(off_w["id"]))
	var magic := Coerce.to_int(off_w.get("bonus"), 0)
	var mod := int(o["bonus"]) - magic - (model.proficiency_bonus() if bool(o["proficient"]) else 0)
	var style := has_two_weapon_style(model)
	o["key"] = str(o["key"]) + ":offhand"
	o["name"] = "%s (off hand)" % o["name"]
	o["hand"] = "off"
	o["damage"][0]["dice"] = _plus(str(rec["damage"]), magic + (mod if style or mod < 0 else 0))
	var nick := model.db.edition == "2024" and str(o["mastery"]).to_lower() == "nick"
	o["bonus_action"] = not nick
	var notes := PackedStringArray(["bonus action" if not nick else "Nick: part of the Attack action"])
	if str(o["note"]) != "":
		notes.append(str(o["note"]))
	o["note"] = " · ".join(notes)
	return o


## Fighting Style: Two-Weapon Fighting (2014 class choice, 2024 feat).
static func has_two_weapon_style(model: CharacterModel) -> bool:
	if "two-weapon-fighting" in model.feat_ids():
		return true
	for cid in model.class_ids():
		if Coerce.to_str(model.choice(cid, "fighting_style"), "") == "two-weapon-fighting":
			return true
	return false


## A weapon option's note about hands: drawing one not in hand, both hands for a two-handed grip.
static func _hand_note(model: CharacterModel, o: Dictionary, hold: Dictionary) -> void:
	var notes := PackedStringArray()
	var rec := model.db.weapon(str(o["weapon"]))
	var both := "two-handed" in (rec.get("properties", []) as Array) or str(o["key"]).ends_with(":2h")
	if str(o["hand"]) == "":
		notes.append("not in hand: drawn with the attack" if model.db.edition == "2024"
			else "not in hand: drawing it takes the free interaction")
	elif both and str(o["hand"]) == "main" and str(hold["off"]) != "":
		notes.append("needs both hands: stow the shield" if str(hold["off"]) == "shield" else "needs both hands")
	if str(o["note"]) != "":
		notes.append(str(o["note"]))
	o["note"] = " · ".join(notes)


## [{id, name, bonus}] from the record's "weapons" list, else found by name in its equipment text.
static func weapons_of(model: CharacterModel) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var raw: Variant = model.data.get("weapons")
	if typeof(raw) == TYPE_ARRAY:
		for w: Variant in raw:
			if typeof(w) == TYPE_DICTIONARY and not model.db.weapon(str((w as Dictionary).get("id", ""))).is_empty():
				out.append({"id": str(w["id"]), "name": Coerce.to_str(w.get("name"), ""), "bonus": Coerce.to_int(w.get("bonus"), 0)})
		return out
	return weapons_in_text(model.db, Coerce.to_str(model.data.get("equipment"), ""))


## The SRD weapons a free text names ("Longsword, 2 handaxes, a +1 dagger"); a "+N" just before the name is kept.
static func weapons_in_text(db: RulesDB, text: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var low := " " + text.to_lower().replace("\n", " ") + " "
	var ids := Array(db.weapon_ids())
	# longest names first: "light crossbow" before "crossbow", "hand crossbow" before "light hammer"
	ids.sort_custom(func(a: String, b: String) -> bool: return db.weapon(a)["name"].length() > db.weapon(b)["name"].length())
	var taken := {}
	for wid: String in ids:
		var nm := str(db.weapon(wid)["name"]).to_lower()
		var rx := RegEx.create_from_string("(\\+(\\d)\\s+)?\\b%ss?\\b" % _rx_escape(nm))
		for hit in rx.search_all(low):
			var span := Vector2i(hit.get_start(), hit.get_end())
			var overlap := false
			for s: Vector2i in taken.values():
				if span.x < s.y and s.x < span.y:
					overlap = true
			if overlap:
				continue
			taken[wid + str(span.x)] = span
			out.append({"id": wid, "name": "", "bonus": hit.get_string(2).to_int()})
			break
	return out


static func _rx_escape(s: String) -> String:
	var out := ""
	for ch in s:
		out += "\\" + ch if ch in ".+*?()[]{}|^$\\" else ch
	return out


## One weapon's options: one-handed, two-handed (Versatile) and thrown, each with its own damage or range.
static func weapon_options(model: CharacterModel, w: Dictionary) -> Array[Dictionary]:
	var rec := model.db.weapon(str(w.get("id", "")))
	if rec.is_empty():
		return []
	var props: Array = rec.get("properties", [])
	var magic := Coerce.to_int(w.get("bonus"), 0)
	var nm := Coerce.to_str(w.get("name"), "")
	if nm == "":
		nm = str(rec["name"]) if magic == 0 else "+%d %s" % [magic, rec["name"]]
	var ranged := str(rec.get("kind", "melee")) == "ranged"
	var str_mod := model.ability_mod("STR")
	var dex_mod := model.ability_mod("DEX")
	var mod := dex_mod if ranged else str_mod
	if "finesse" in props or (is_monk_weapon(model, rec)):
		mod = maxi(str_mod, dex_mod)
	var prof := model.proficiency_bonus() if is_proficient(model, rec) else 0
	var base := {"key": "w:%s:%d" % [rec["id"], magic], "name": nm, "source": "weapon", "weapon": str(rec["id"]),
		"kind": "ranged" if ranged else "melee", "bonus": mod + prof + magic, "reach": 0 if ranged else (10 if "reach" in props else FEET),
		"range": (rec.get("range", []) as Array).duplicate() if ranged else [], "save": {}, "area": {}, "count": 1,
		"damage": [{"dice": _plus(str(rec["damage"]), mod + magic), "type": str(rec.get("type", "")), "cond": ""}],
		"mastery": Coerce.to_str(rec.get("mastery"), ""), "proficient": prof > 0,
		"note": "" if prof > 0 else "not proficient"}
	var out: Array[Dictionary] = [base]
	if rec.has("versatile"):
		var two := base.duplicate(true)
		two["key"] += ":2h"
		two["name"] = nm + " (two-handed)"
		two["damage"][0]["dice"] = _plus(str(rec["versatile"]), mod + magic)
		out.append(two)
	if "thrown" in props and not ranged:
		var th := base.duplicate(true)
		th["key"] += ":thrown"
		th["name"] = nm + " (thrown)"
		th["kind"] = "ranged"
		th["reach"] = 0
		th["range"] = (rec.get("range", [20, 60]) as Array).duplicate()
		out.append(th)
	return out


static func unarmed(model: CharacterModel) -> Dictionary:
	var mod := model.ability_mod("STR")
	var die := "1"
	var lvl := model.class_level("monk")
	if lvl > 0:
		mod = maxi(mod, model.ability_mod("DEX"))
		var dice: Array = ["1d6", "1d8", "1d10", "1d12"] if model.db.edition == "2024" else ["1d4", "1d6", "1d8", "1d10"]
		die = str(dice[SpellMath.tier_of(lvl, [5, 11, 17])])
	return {"key": "unarmed", "name": "Unarmed Strike", "source": "unarmed", "kind": "melee",
		"bonus": mod + model.proficiency_bonus(), "reach": FEET, "range": [], "save": {}, "area": {}, "count": 1,
		"damage": [{"dice": _plus(die, mod), "type": "bludgeoning", "cond": ""}], "mastery": "", "note": ""}


## Monks use Dexterity with their monk weapons (2024: simple melee and martial melee with Light; 2014: shortswords and
## simple melee weapons without Two-Handed or Heavy).
static func is_monk_weapon(model: CharacterModel, rec: Dictionary) -> bool:
	if model.class_level("monk") <= 0 or str(rec.get("kind", "")) != "melee":
		return false
	var props: Array = rec.get("properties", [])
	if model.db.edition == "2024":
		return str(rec.get("category")) == "simple" or "light" in props
	return str(rec.get("id")) == "shortsword" or (str(rec.get("category")) == "simple" and not "two-handed" in props and not "heavy" in props)


static func is_proficient(model: CharacterModel, rec: Dictionary) -> bool:
	var cat := str(rec.get("category", "simple"))
	var wid := str(rec.get("id", ""))
	var props: Array = rec.get("properties", [])
	for cls in model.class_ids():
		var crec := model.db.class_record(cls)
		var cats: Array = crec.get("weapons", []) if typeof(crec.get("weapons")) == TYPE_ARRAY else []
		if model.db.edition == "2024" and cat == "martial" and PROF_2024_MARTIAL.has(cls):
			for p: String in PROF_2024_MARTIAL[cls]:
				if p in props:
					return true
			continue
		if cat in cats or wid in cats or wid in PROF_2014.get(cls, []):
			return true
	return false


## Ready cantrips with a spell attack or a save against one target (no area).
static func cantrip_options(model: CharacterModel) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var lvl := maxi(1, model.total_level())
	var tiers: Array = model.db.rule("cantrip_scaling_levels") if typeof(model.db.rule("cantrip_scaling_levels")) == TYPE_ARRAY else [5, 11, 17]
	for p in SpellMath.ready_spells(model):
		var sp := model.db.spell(str(p["id"]))
		if sp.is_empty() or int(sp.get("level", 0)) != 0 or typeof(sp.get("area")) == TYPE_DICTIONARY:
			continue
		var has_attack := str(sp.get("attack", "")) in ["melee", "ranged"]
		var save: Dictionary = sp.get("save", {}) if typeof(sp.get("save")) == TYPE_DICTIONARY else {}
		if not has_attack and save.is_empty():
			continue
		var damage: Array = []
		for r: Variant in (sp.get("rolls", []) if typeof(sp.get("rolls")) == TYPE_ARRAY else []):
			if typeof(r) == TYPE_DICTIONARY and str((r as Dictionary).get("kind", "damage")) == "damage":
				var types: Array = r.get("types", []) if typeof(r.get("types")) == TYPE_ARRAY else []
				damage.append({"dice": SpellMath.dice_at(r, 0, 0, lvl, tiers), "type": str(types[0]) if not types.is_empty() else "", "cond": ""})
				break
		if damage.is_empty():
			continue
		var sc := SpellMath.casting_for(model, str(sp["id"]), str(p.get("class", "")))
		var ft := range_feet(str(sp.get("range", "")))
		var o := {"key": "c:" + str(sp["id"]), "name": str(sp.get("name", sp["id"])), "source": "cantrip", "spell": str(sp["id"]),
			"bonus": int(sc.get("attack", 0)), "reach": 0, "range": [], "save": {}, "area": {}, "damage": damage,
			"count": 1 + SpellMath.tier_of(lvl, tiers) if str(sp["id"]) == "eldritch-blast" else 1, "mastery": "", "note": ""}
		if has_attack:
			o["kind"] = str(sp["attack"])
			if str(sp["attack"]) == "melee" or ft <= FEET:
				o["kind"] = "melee"
				o["reach"] = FEET
			else:
				o["range"] = [ft, ft]
		else:
			o["kind"] = "save"
			o["save"] = {"ability": str(save.get("ability", "DEX")), "dc": int(sc.get("save_dc", 10)),
				"half": str(save.get("success", "")) == "half"}
			o["range"] = [maxi(ft, FEET), maxi(ft, FEET)]
		out.append(o)
	return out


## "120 feet" -> 120, "Touch" -> 5, "Self" -> 0.
static func range_feet(text: String) -> int:
	var t := text.to_lower()
	if t.begins_with("touch"):
		return FEET
	if _rx_number == null:
		_rx_number = RegEx.create_from_string("(\\d+)\\s*(feet|foot|ft)")
	var m := _rx_number.search(t)
	if m != null:
		return m.get_string(1).to_int()
	return 0


static func _plus(dice: String, mod: int) -> String:
	if mod == 0:
		return dice
	if dice.is_valid_int():
		return str(maxi(1, dice.to_int() + mod))
	return dice + "%+d" % mod


## Champion: Improved Critical (19) at fighter 3, Superior Critical (18) at 15.
static func crit_range(m: CharacterModel) -> int:
	if m.subclass_of("fighter") != "champion":
		return 20
	var lvl := m.class_level("fighter")
	return 18 if lvl >= 15 else (19 if lvl >= 3 else 20)


## A typed attack ("Custom"): bonus and damage dice from the DM.
static func custom(bonus: int, dice: String, type: String, kind: String = "melee", reach: int = FEET) -> Dictionary:
	return {"key": "custom", "name": "Attack", "source": "custom", "kind": kind, "bonus": bonus, "reach": reach,
		"range": [] if kind == "melee" else [reach, reach], "save": {}, "area": {}, "count": 1,
		"damage": [{"dice": dice, "type": type, "cond": ""}], "mastery": "", "note": ""}


# --- where they stand ------------------------------------------------------------------------------------------------

## Feet between the nearest squares of two creatures (diagonals count 5 ft, as reach does); [param from] places the
## attacker elsewhere than its token.
static func distance_ft(a: CreatureState, b: CreatureState, from: Variant = null) -> int:
	if a == null or b == null:
		return 0
	var cells_a := a.footprint_cells_at(from) if typeof(from) == TYPE_VECTOR2I else a.footprint_cells()
	var best := 1 << 30
	for p in cells_a:
		for q in b.footprint_cells():
			best = mini(best, maxi(absi(p.x - q.x), absi(p.y - q.y)))
	return best * FEET


## {ok, long (Disadvantage), why}: melee within reach, ranged within the long range, a save within its range.
static func in_range(o: Dictionary, dist: int) -> Dictionary:
	var r: Array = o.get("range", [])
	if str(o.get("kind")) == "melee":
		var reach := maxi(FEET, int(o.get("reach", FEET)))
		if dist <= reach:
			return {"ok": true, "long": false, "why": ""}
		return {"ok": false, "long": false, "why": "out of reach (%d ft, reach %d ft)" % [dist, reach]}
	if r.is_empty():
		return {"ok": true, "long": false, "why": ""}
	var normal := int(r[0])
	var long := int(r[1]) if r.size() > 1 else normal
	if dist <= normal:
		return {"ok": true, "long": false, "why": ""}
	if dist <= long:
		return {"ok": true, "long": true, "why": "long range (%d ft)" % dist}
	return {"ok": false, "long": false, "why": "out of range (%d ft, range %d ft)" % [dist, long]}


## What flies from attacker to target on the 3D table: "bolt" (a spell), "arrow" (any other ranged attack), "" (melee).
static func missile(o: Dictionary) -> String:
	if str(o.get("kind", "")) != "ranged" and not str(o.get("key", "")).ends_with(":thrown"):
		return ""
	var text := str(o.get("text", "")).to_lower()
	return "bolt" if str(o.get("source", "")) == "cantrip" or text.contains("spell attack") else "arrow"


## The attack of [param opts] that best reaches [param dist] ft: the first at normal range, else the first at long
## range, else -1.
static func best_reaching(opts: Array, dist: int) -> int:
	var far := -1
	for i in opts.size():
		var r := in_range(opts[i], dist)
		if r["ok"] and not r["long"]:
			return i
		if r["ok"] and far < 0:
			far = i
	return far


## Advantage and Disadvantage on an attack roll: {mode ("adv", "dis", ""), adv: [reasons], dis: [reasons], auto_crit,
## blocked (the attacker cannot act)}. [param foes] are the creatures hostile to the attacker (a ranged attack with one
## of them within 5 feet has Disadvantage); [param exhaustion] the attacker's character Exhaustion effects.
static func situation(attacker: CreatureState, target: CreatureState, o: Dictionary, foes: Array = [],
		exhaustion: Dictionary = {}, effects: Array = []) -> Dictionary:
	var adv: Array = []
	var dis: Array = []
	var out := {"mode": "", "adv": adv, "dis": dis, "auto_crit": false, "blocked": ""}
	if attacker == null or target == null:
		return out
	for cnd in INCAPACITATED:
		if attacker.has_condition(cnd):
			out["blocked"] = "%s is %s" % [attacker.name, cnd]
	if str(o.get("kind")) == "save":
		return out
	var dist := distance_ft(attacker, target)
	for cnd in ATTACKER_DIS:
		if attacker.has_condition(cnd):
			dis.append("%s is %s" % [attacker.name, cnd])
	if attacker.has_condition("Invisible"):
		adv.append("%s is Invisible" % attacker.name)
	for cnd in TARGET_ADV:
		if target.has_condition(cnd):
			adv.append("%s is %s" % [target.name, cnd])
	if target.has_condition("Invisible"):
		dis.append("%s is Invisible" % target.name)
	if target.has_condition("Prone"):
		if dist <= FEET:
			adv.append("%s is Prone (within 5 ft)" % target.name)
		else:
			dis.append("%s is Prone (more than 5 ft away)" % target.name)
	if str(o.get("kind")) == "ranged":
		var rr := in_range(o, dist)
		if bool(rr["long"]):
			dis.append(str(rr["why"]))
		for f: Variant in foes:
			var foe := f as CreatureState
			if foe != null and foe != attacker and not foe.is_down() and distance_ft(attacker, foe) <= FEET \
					and not _incapacitated(foe):
				dis.append("%s is within 5 ft of %s" % [foe.name, attacker.name])
				break
	if exhaustion.has("effects") and int(exhaustion.get("level", 0)) >= 3:
		dis.append("Exhaustion %d" % int(exhaustion["level"]))
	_areas(attacker, target, effects, adv, dis)
	Buffs.situation(attacker, target, dis)
	for cnd in AUTO_CRIT:
		if target.has_condition(cnd) and dist <= FEET:
			out["auto_crit"] = true
	out["mode"] = combine(not adv.is_empty(), not dis.is_empty())
	return out


## [param effects] (MapEffect) that touch the attack: an attacker or target inside a heavily obscured area cannot see
## or be seen (Disadvantage and Advantage, which cancel); a target in Faerie Fire gives Advantage.
static func _areas(attacker: CreatureState, target: CreatureState, effects: Array, adv: Array, dis: Array) -> void:
	for e: Variant in effects:
		var fx := e as MapEffect
		if fx == null or not fx.visible:
			continue
		var kind := effect_kind(fx)
		var a_in := _inside(fx, attacker)
		var t_in := _inside(fx, target)
		if kind in OBSCURING and (a_in or t_in):
			var who := attacker.name if a_in else target.name
			dis.append("%s cannot see %s (%s is in %s)" % [attacker.name, target.name, who, fx.name])
			adv.append("%s cannot see %s (%s is in %s)" % [target.name, attacker.name, who, fx.name])
		elif kind in OUTLINING and t_in:
			adv.append("%s is outlined by %s" % [target.name, fx.name])


## The rule an area follows: its spell's name, else its own, lower case.
static func effect_kind(fx: MapEffect) -> String:
	var spell_name := str(fx.spell().get("name", "")).to_lower()
	for n in [spell_name, fx.name.to_lower()]:
		for k in OBSCURING + OUTLINING:
			if (n as String).contains(k):
				return k
	return ""


static func _inside(fx: MapEffect, c: CreatureState) -> bool:
	for cell in c.footprint_cells():
		if fx.contains_cell(cell):
			return true
	return false


## Cover from walls and creatures between them (the DMG's corner rule): from the attacker's best corner, lines to
## the four corners of a target square; 1-2 blocked = half, 3 = three-quarters, 4 = total ("" = none). A creature in
## the way gives at least half cover.
static func cover_between(attacker: CreatureState, target: CreatureState, walls: Dictionary, others: Array = []) -> String:
	if attacker == null or target == null:
		return ""
	var occupied := {}
	for o: Variant in others:
		var oc := o as CreatureState
		if oc != null and oc != attacker and oc != target and not oc.is_down():
			for cell in oc.footprint_cells():
				occupied[cell] = true
	var best := 5
	var best_creature := true
	for a_cell in attacker.footprint_cells():
		for ca in _corners(a_cell):
			for t_cell in target.footprint_cells():
				var blocked := 0
				var by_creature := false
				for ct in _corners(t_cell):
					var hit := _line_hits(ca, ct, walls, occupied)
					blocked += 1 if hit == 2 else 0
					by_creature = by_creature or hit == 1
				if blocked < best or (blocked == best and best_creature and not by_creature):
					best = blocked
					best_creature = by_creature
	if best >= 4:
		return "total"
	if best == 3:
		return "three-quarters"
	if best >= 1 or best_creature:
		return "half"
	return ""


static func _corners(c: Vector2i) -> Array[Vector2]:
	return [Vector2(c), Vector2(c.x + 1, c.y), Vector2(c.x, c.y + 1), Vector2(c.x + 1, c.y + 1)]


## 2 = the line passes through a wall square (or along an edge between two), 1 = through a creature's, 0 = clear.
static func _line_hits(a: Vector2, b: Vector2, walls: Dictionary, occupied: Dictionary) -> int:
	var n := maxi(2, ceili(a.distance_to(b) * 16.0))
	var out := 0
	for i in range(1, n):
		var p := a.lerp(b, float(i) / n)
		# the squares the point touches: one inside a square, two on an edge, four on a corner
		var xs := [floori(p.x)] if absf(p.x - roundf(p.x)) > 0.04 else [roundi(p.x) - 1, roundi(p.x)]
		var ys := [floori(p.y)] if absf(p.y - roundf(p.y)) > 0.04 else [roundi(p.y) - 1, roundi(p.y)]
		var all_wall := true
		var all_taken := true
		for x: int in xs:
			for y: int in ys:
				all_wall = all_wall and walls.has(Vector2i(x, y))
				all_taken = all_taken and (walls.has(Vector2i(x, y)) or occupied.has(Vector2i(x, y)))
		if all_wall:
			return 2
		if all_taken:
			out = 1
	return out


static func _incapacitated(c: CreatureState) -> bool:
	for cnd in INCAPACITATED:
		if c.has_condition(cnd):
			return true
	return false


static func combine(has_adv: bool, has_dis: bool) -> String:
	if has_adv == has_dis:
		return ""
	return "adv" if has_adv else "dis"


## The party (characters, their summons, allies) against everyone else.
static func same_side(a: CreatureState, b: CreatureState) -> bool:
	return _party(a) == _party(b)


static func _party(c: CreatureState) -> bool:
	return c.is_player or c.is_summon() or c.is_ally()


## Creatures hostile to [param c] on the map.
static func foes_of(enc: EncounterState, c: CreatureState) -> Array:
	var out: Array = []
	for o in enc.creatures:
		if o != c and not same_side(o, c):
			out.append(o)
	return out


# --- the rolls -------------------------------------------------------------------------------------------------------

## One attack roll: {expr, d20 (the kept die), dice (all d20s), total, hit, crit, fumble, breakdown}. [param d20] > 0 is
## a real die the player rolled (with Advantage or Disadvantage, the kept one). A natural 20 always hits, a natural 1
## always misses; [param auto_crit] turns a hit into a critical hit.
static func roll_attack(o: Dictionary, ac: int, mode: String, rng: RandomNumberGenerator = null, cover: int = 0,
		penalty: int = 0, d20: int = 0, auto_crit: bool = false, crit_min: int = 20, extra: String = "") -> Dictionary:
	var bonus := int(o.get("bonus", 0)) - penalty
	var die := "2d20kh1" if mode == "adv" else ("2d20kl1" if mode == "dis" else "1d20")
	var expr := die + ("%+d" % bonus if bonus != 0 else "")
	var natural := 0
	var dice: Array = []
	var breakdown := ""
	if d20 >= 1 and d20 <= 20:
		natural = d20
		dice = [d20]
		breakdown = "d20 %d %s" % [d20, "%+d" % bonus if bonus != 0 else ""]
	else:
		var r := DiceRoller.roll(expr, rng)
		for t: Dictionary in r.terms:
			if t["kind"] == "dice" and int(t["sides"]) == 20:
				natural = int((t["kept"] as Array)[0])
				dice = (t["rolls"] as Array).duplicate()
		breakdown = r.breakdown
	var total := natural + bonus
	if extra != "":
		# Bless, Bane ...: their dice on top (Buffs.attack_dice)
		var er := DiceRoller.roll("0" + extra, rng)
		if er.ok():
			total += er.total
			breakdown += " %s=%+d" % [extra, er.total]
	var hit := natural != 1 and (natural >= crit_min or natural == 20 or total >= ac + cover)
	var crit := hit and (natural >= crit_min or auto_crit)
	return {"expr": expr, "d20": natural, "dice": dice, "total": total, "hit": hit, "crit": crit, "fumble": natural == 1,
		"breakdown": breakdown.strip_edges(), "ac": ac + cover}


## The damage of [param o]: {parts: [{dice, type, total, breakdown}], total}; a critical hit rolls the dice twice.
## Parts with a condition count only when [param with_cond] names it ("advantage" for "if the attack roll had
## Advantage") or it is true.
static func roll_damage(o: Dictionary, crit: bool, rng: RandomNumberGenerator = null, with_cond: Variant = "") -> Dictionary:
	var parts: Array = []
	var total := 0
	for p in damage_dice(o, crit, with_cond):
		var r := DiceRoller.roll(str(p["dice"]), rng)
		if not r.ok():
			continue
		var v := maxi(0, r.total)
		parts.append({"dice": p["dice"], "type": p["type"], "total": v, "breakdown": r.breakdown})
		total += v
	return {"parts": parts, "total": total}


## What roll_damage() rolls: [{dice, type}].
static func damage_dice(o: Dictionary, crit: bool, with_cond: Variant = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p: Dictionary in o.get("damage", []):
		var cond := str(p.get("cond", ""))
		var wanted: bool = (typeof(with_cond) == TYPE_BOOL and with_cond) or (typeof(with_cond) == TYPE_STRING \
			and str(with_cond) != "" and cond.to_lower().contains(str(with_cond)))
		if cond == "" or wanted:
			out.append({"dice": crit_dice(str(p["dice"])) if crit else str(p["dice"]), "type": str(p.get("type", ""))})
	return out


## Like roll_damage() with real dice: [param shown] is the sum of what the dice show, the bonuses are added here. With
## several damage types the sum is shared out by their dice.
static func typed_damage(o: Dictionary, crit: bool, shown: int, with_cond: Variant = "") -> Dictionary:
	var dice := damage_dice(o, crit, with_cond)
	var shares := share(shown, dice.map(func(p: Dictionary) -> float: return float(split_dice(str(p["dice"]))["average"])))
	var parts: Array = []
	var total := 0
	for i in dice.size():
		var bonus := int(split_dice(str(dice[i]["dice"]))["bonus"])
		var v := maxi(0, shares[i] + bonus)
		parts.append({"dice": dice[i]["dice"], "type": dice[i]["type"], "total": v,
			"breakdown": "%d%s" % [shares[i], "%+d" % bonus if bonus != 0 else ""]})
		total += v
	return {"parts": parts, "total": total}


## "2d6+3" -> {average: 7.0 (of its dice), bonus: 3}.
static func split_dice(expr: String) -> Dictionary:
	var out := {"average": 0.0, "bonus": 0}
	var p := DiceRoller.parse(expr)
	if p["ok"]:
		for t: Dictionary in p["terms"]:
			if t["kind"] == "dice":
				out["average"] += int(t["sign"]) * int(t["count"]) * (int(t["sides"]) + 1) / 2.0
			else:
				out["bonus"] += int(t["sign"]) * int(t["value"])
	return out


## [param total] split into whole numbers in proportion to [param weights]; the parts add up to it.
static func share(total: int, weights: Array) -> Array[int]:
	var out: Array[int] = []
	var left := total
	var rest := 0.0
	for w: Variant in weights:
		rest += maxf(0.0, float(w))
	for w: Variant in weights:
		var x := maxf(0.0, float(w))
		var v := roundi(left * x / rest) if rest > 0.0 else 0
		out.append(v)
		left -= v
		rest -= x
	return out


## "2d6+3" -> "4d6+3" (a critical hit doubles the dice, not the modifier).
static func crit_dice(expr: String) -> String:
	var p := DiceRoller.parse(expr)
	if not p["ok"]:
		return expr
	var out := ""
	for i in (p["terms"] as Array).size():
		var t: Dictionary = p["terms"][i]
		var s := ""
		if t["kind"] == "dice":
			s = "%dd%d" % [int(t["count"]) * 2, int(t["sides"])]
		else:
			s = str(t["value"])
		if i > 0 or int(t["sign"]) < 0:
			out += "+" if int(t["sign"]) > 0 else "-"
		out += s
	return out


## Damage after the target's defenses: {total, notes}. Stat block resistances halve (rounded down), immunities stop and
## vulnerabilities double that type; a Petrified creature resists all damage.
static func after_defenses(target: CreatureState, parts: Array, ruleset: String = RulesDB.DEFAULT_RULESET) -> Dictionary:
	var m := monster_of(target, ruleset)
	var res: Array = _types(m.get("resistances"))
	var imm: Array = _types(m.get("immunities"))
	var vul: Array = _types(m.get("vulnerabilities"))
	var notes: Array = []
	var total := 0
	for p: Dictionary in parts:
		var t := str(p.get("type", "")).to_lower()
		var v := int(p.get("total", 0))
		if t != "" and t in imm:
			notes.append("immune to %s" % t)
			v = 0
		else:
			if t != "" and t in res or (target != null and target.has_condition("Petrified")):
				notes.append("resists %s" % (t if t != "" else "damage"))
				v = floori(v / 2.0)
			if t != "" and t in vul:
				notes.append("vulnerable to %s" % t)
				v *= 2
		total += v
	return {"total": total, "notes": notes}


static func _types(v: Variant) -> Array:
	var out: Array = []
	for x: Variant in (v if typeof(v) == TYPE_ARRAY else []):
		out.append(str(x).to_lower())
	return out


## A save against a save action: {d20, total, saved, bonus} (bonus null: unknown, the d20 alone).
static func roll_save(target: CreatureState, ability: String, dc: int, rec: Dictionary = {},
		rng: RandomNumberGenerator = null, advantage: bool = false) -> Dictionary:
	var b: Variant = SaveRolls.bonus(target, ability, rec)
	var dis := SaveRolls.has_disadvantage(rec)
	if target != null and ability in ["STR", "DEX"] and (target.has_condition("Paralyzed") or target.has_condition("Stunned")
			or target.has_condition("Unconscious") or target.has_condition("Petrified")):
		return {"d20": 0, "total": 0, "saved": false, "bonus": b, "auto_fail": true}
	if target != null and ability == "DEX" and target.has_condition("Restrained"):
		dis = true
	var expr := SaveRolls.expr(int(b) if b != null else 0, dis)
	if (advantage or Buffs.save_advantage(target, ability)) and not dis:
		expr = expr.replace("1d20", "2d20kh1")
	expr += Buffs.save_dice(target, ability)
	var r := DiceRoller.roll(expr, rng)
	var nat := 0
	for t: Dictionary in r.terms:
		if t["kind"] == "dice" and int(t.get("sides", 0)) == 20:
			nat = int((t["kept"] as Array)[0])
	return {"d20": nat, "total": r.total, "saved": r.total >= dc, "bonus": b, "auto_fail": false}


## The trait names of [param target]'s stat block ("Undead Fortitude", "Magic Resistance"), for reminders.
static func trait_names(target: CreatureState, ruleset: String = RulesDB.DEFAULT_RULESET) -> PackedStringArray:
	var out := PackedStringArray()
	var traits: Variant = monster_of(target, ruleset).get("traits")
	for t: Variant in (traits if traits is Array else []):
		if t is Dictionary:
			out.append(str((t as Dictionary).get("name", "")))
	return out


## True when [param target]'s stat block has a trait whose name starts with [param trait_name].
static func has_trait(target: CreatureState, trait_name: String, ruleset: String = RulesDB.DEFAULT_RULESET) -> bool:
	for n in trait_names(target, ruleset):
		if n.begins_with(trait_name):
			return true
	return false


## Undead Fortitude (Zombies): damage [param amount] that would drop [param target] to 0 HP calls for a Constitution save
## (DC 5 + the damage) unless it is Radiant or a critical hit; on a success it drops to 1 HP instead. {applies, saved,
## total, dc, amount (the damage to apply), text}; applies false = nothing changes.
static func fortitude(target: CreatureState, amount: int, types: Array, crit: bool, ruleset: String = RulesDB.DEFAULT_RULESET,
		rng: RandomNumberGenerator = null) -> Dictionary:
	var out := {"applies": false, "saved": false, "total": 0, "dc": 0, "amount": amount, "text": ""}
	if target == null or amount <= 0 or target.hp <= 0 or target.hp + target.hp_temp - amount > 0 \
			or not has_trait(target, "Undead Fortitude", ruleset):
		return out
	var lower: Array = types.map(func(x: Variant) -> String: return str(x).to_lower())
	if "radiant" in lower or crit:
		out["text"] = "Undead Fortitude does not help against %s" % ("a critical hit" if crit else "Radiant damage")
		return out
	var dc := 5 + amount
	var b: Variant = SaveRolls.bonus(target, "CON", {})
	var r := DiceRoller.roll(SaveRolls.expr(int(b) if b != null else 0), rng)
	var saved := r.total >= dc
	out.merge({"applies": true, "saved": saved, "total": r.total, "dc": dc,
		"amount": target.hp + target.hp_temp - 1 if saved else amount,
		"text": "Undead Fortitude: CON save %d vs DC %d, %s" % [r.total, dc, "stays at 1 HP" if saved else "falls"]}, true)
	return out


## "hits Goblin 2 (17 vs AC 15) for 9 slashing", "misses Goblin 2 (8 vs AC 15)", "critical hit on ...".
static func result_text(o: Dictionary, target_name: String, roll: Dictionary, dmg: Dictionary = {}, applied: int = -1) -> String:
	var name := str(o.get("name", "attack"))
	if not bool(roll.get("hit", false)):
		return "%s misses %s (%s%d vs AC %d)" % [name, target_name, "natural 1, " if bool(roll.get("fumble")) else "",
			int(roll["total"]), int(roll["ac"])]
	var types := PackedStringArray()
	for p: Dictionary in dmg.get("parts", []):
		if str(p.get("type", "")) != "" and not str(p["type"]) in types:
			types.append(str(p["type"]))
	var amount := applied if applied >= 0 else int(dmg.get("total", 0))
	return "%s %s %s (%d vs AC %d) for %d%s damage" % [name, "crits" if bool(roll.get("crit")) else "hits", target_name,
		int(roll["total"]), int(roll["ac"]), amount, " " + "/".join(types) if not types.is_empty() else ""]


## "+4, reach 5 ft, 1d6+2 slashing" / "DC 17 DEX save, 16d6 fire" for menus and the phone.
static func summary(o: Dictionary) -> String:
	var bits := PackedStringArray()
	if str(o.get("kind")) == "save":
		bits.append("DC %d %s save" % [int(o["save"].get("dc", 10)), o["save"].get("ability", "")])
		var ar: Dictionary = o.get("area", {})
		if not ar.is_empty():
			bits.append("%d-ft %s" % [int(ar.get("size_ft", 0)), ar.get("shape", "")])
	else:
		bits.append("%+d" % int(o.get("bonus", 0)))
		if str(o.get("kind")) == "melee":
			bits.append("reach %d ft" % maxi(FEET, int(o.get("reach", FEET))))
		var r: Array = o.get("range", [])
		if not r.is_empty():
			bits.append("range %d/%d ft" % [int(r[0]), int(r[r.size() - 1])] if r.size() > 1 and int(r[1]) != int(r[0]) else "range %d ft" % int(r[0]))
	var dmg := PackedStringArray()
	for p: Dictionary in o.get("damage", []):
		if str(p.get("cond", "")) == "":
			dmg.append(("%s %s" % [p["dice"], p.get("type", "")]).strip_edges())
	if not dmg.is_empty():
		bits.append(" + ".join(dmg))
	if int(o.get("count", 1)) > 1:
		bits.append("×%d" % int(o["count"]))
	return ", ".join(bits)
