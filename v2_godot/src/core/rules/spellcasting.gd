class_name Spellcasting
extends RefCounted

## Spell slots and spell counts per edition: a class's own table, the Multiclass Spellcaster table (each class's
## share rounded on its own, as Foundry and D&D Beyond do) and Warlock pact magic.

const SLOT_PROGRESSIONS := ["full", "half", "third", "artificer"]


## The class's "casting" record; {} for classes without spells.
static func casting(db: RulesDB, class_id: String) -> Dictionary:
	var c: Variant = db.class_record(class_id).get("casting")
	return c if typeof(c) == TYPE_DICTIONARY else {}


## True once the class has its Spellcasting feature (2014 Paladins and Rangers start at level 2).
static func casts_at(db: RulesDB, class_id: String, level: int) -> bool:
	var c := casting(db, class_id)
	return not c.is_empty() and level >= Coerce.to_int(c.get("from_level"), 1)


## {class id: level} of the classes whose spellcasting gives leveled slots.
static func slot_casters(db: RulesDB, class_levels: Dictionary) -> Dictionary:
	var out := {}
	for cid: String in class_levels:
		var lv := int(class_levels[cid])
		var c := casting(db, cid)
		if lv > 0 and casts_at(db, cid, lv) and str(c.get("progression", "")) in SLOT_PROGRESSIONS:
			out[cid] = lv
	return out


## A class's share of the combined caster level: level / divisor, rounded per the ruleset (2024 rounds half
## casters up, 2014 down) unless the class's casting record sets its own "divisor"/"round".
static func caster_share(db: RulesDB, class_id: String, level: int) -> int:
	var c := casting(db, class_id)
	var prog: Dictionary = ((db.info.get("multiclass", {}) as Dictionary).get("progressions", {}) as Dictionary) \
		.get(str(c.get("progression", "")), {})
	var divisor := maxi(1, Coerce.to_int(c.get("divisor", prog.get("divisor")), 1))
	var up := str(c.get("round", prog.get("round", "down"))) == "up"
	return ceili(float(level) / divisor) if up else floori(float(level) / divisor)


## Combined caster level for the Multiclass Spellcaster table.
static func multiclass_caster_level(db: RulesDB, class_levels: Dictionary) -> int:
	var total := 0
	var casters := slot_casters(db, class_levels)
	for cid: String in casters:
		total += caster_share(db, cid, int(casters[cid]))
	return total


## Spell slots per level 1..9. One spellcasting class uses its own table; two or more use the Multiclass
## Spellcaster table at the combined caster level. Pact slots are separate ([method pact]).
static func slots(db: RulesDB, class_levels: Dictionary) -> PackedInt32Array:
	var casters := slot_casters(db, class_levels)
	if casters.is_empty():
		return PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0])
	if casters.size() == 1:
		var cid: String = casters.keys()[0]
		var lv := int(casters[cid])
		var row := db.level_row(cid, lv)
		if typeof(row.get("slots")) == TYPE_ARRAY and (row["slots"] as Array).size() == 9:
			return PackedInt32Array(row["slots"])
		# A class without its own table (custom content): Foundry's single-class rule.
		if caster_share(db, cid, lv) == 0:
			return PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0])
		var c := casting(db, cid)
		var prog: Dictionary = ((db.info.get("multiclass", {}) as Dictionary).get("progressions", {}) as Dictionary) \
			.get(str(c.get("progression", "")), {})
		var divisor := maxi(1, Coerce.to_int(c.get("divisor", prog.get("divisor")), 1))
		return db.multiclass_slots(ceili(float(lv) / divisor))
	return db.multiclass_slots(multiclass_caster_level(db, class_levels))


## {count, level} of Pact Magic slots ({0, 0} without a pact caster).
static func pact(db: RulesDB, class_levels: Dictionary) -> Dictionary:
	for cid: String in class_levels:
		if str(casting(db, cid).get("progression", "")) != "pact":
			continue
		var row := db.level_row(cid, int(class_levels[cid]))
		var p: Variant = row.get("pact")
		if typeof(p) == TYPE_ARRAY and (p as Array).size() == 2:
			return {"count": int(p[0]), "level": int(p[1])}
	return {"count": 0, "level": 0}


## Spell lists the class's new leveled spells may come from at [param level]: its own, or the casting record's
## "lists" from a class level on (2024 Bard Magical Secrets: Bard, Cleric, Druid and Wizard from level 10).
static func spell_lists(db: RulesDB, class_id: String, level: int) -> PackedStringArray:
	var out := PackedStringArray([class_id])
	var by_level: Variant = casting(db, class_id).get("lists")
	if typeof(by_level) != TYPE_DICTIONARY:
		return out
	var best := 0
	for k: String in by_level:
		if k.to_int() <= level and k.to_int() > best and typeof(by_level[k]) == TYPE_ARRAY:
			best = k.to_int()
			out = PackedStringArray(by_level[k])
	return out


static func cantrips(db: RulesDB, class_id: String, level: int) -> int:
	return Coerce.to_int(db.level_row(class_id, level).get("cantrips"), 0)


## How many leveled spells the class has ready: the table's Prepared Spells (2024) or Spells Known column, or
## ability modifier + level / divisor (2014 Clerics, Druids, Wizards; Paladins with half their level), min 1.
static func prepared_limit(db: RulesDB, class_id: String, level: int, ability_mod: int) -> int:
	var row := db.level_row(class_id, level)
	if row.has("prepared"):
		return int(row["prepared"])
	if row.has("known"):
		return int(row["known"])
	var c := casting(db, class_id)
	var f: Variant = c.get("prepared_formula")
	if typeof(f) != TYPE_DICTIONARY or not casts_at(db, class_id, level):
		return 0
	var div := maxi(1, Coerce.to_int(f.get("level_divisor"), 1))
	return maxi(Coerce.to_int(f.get("min"), 1), ability_mod + floori(float(level) / div))


## "table" (prepared count from the class table), "known" (spells known) or "formula".
static func prepared_kind(db: RulesDB, class_id: String) -> String:
	var row := db.level_row(class_id, 20)
	if row.has("prepared"):
		return "table"
	if row.has("known"):
		return "known"
	return "formula" if casting(db, class_id).has("prepared_formula") else ""


## Spells in a Wizard's spellbook from leveling alone (6 at level 1, +2 per level).
static func spellbook_size(db: RulesDB, class_id: String, level: int) -> int:
	var book: Variant = casting(db, class_id).get("spellbook")
	if typeof(book) != TYPE_DICTIONARY or level < 1:
		return 0
	return Coerce.to_int(book.get("start"), 6) + Coerce.to_int(book.get("per_level"), 2) * (level - 1)


## Highest spell level the class can prepare at that class level (its own table, not the multiclass slots).
static func max_spell_level(db: RulesDB, class_id: String, level: int) -> int:
	var row := db.level_row(class_id, level)
	var p: Variant = row.get("pact")
	if typeof(p) == TYPE_ARRAY and (p as Array).size() == 2:
		return int(p[1])
	var s: Variant = row.get("slots")
	if typeof(s) == TYPE_ARRAY:
		for i in range((s as Array).size() - 1, -1, -1):
			if int(s[i]) > 0:
				return i + 1
		return 0
	if not casts_at(db, class_id, level):
		return 0
	# Custom class without a table: its single-class slots.
	var own := slots(db, {class_id: level})
	for i in range(8, -1, -1):
		if own[i] > 0:
			return i + 1
	return 0
