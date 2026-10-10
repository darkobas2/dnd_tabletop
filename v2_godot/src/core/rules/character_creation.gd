class_name CharacterCreation
extends RefCounted

## A new character from the creation wizard: CharacterBuilder's species, background, scores and level, the first level
## taken like a level-up with its picks (class skills, a fighting style, expertise, weapon masteries…) and the starting
## spells of the character's level (SpellLists). Levels after the first add their hit points and the subclass; their other
## picks come from the level-up wizard.

const SPELL_TYPES: PackedStringArray = ["cantrips", "spells", "spellbook", "prepared", "spell_swap", "cantrip_swap"]


## The record without class levels: name, player, sprite, species, background (skills, 2024 increases and feat), scores.
static func base_record(id: String, f: Dictionary, db: RulesDB) -> Dictionary:
	var g := f.duplicate(true)
	g["class"] = ""
	return CharacterBuilder.build(id, g, db)


## The subclass picked at the class's first level (a 2014 Cleric, Sorcerer or Warlock), else "".
static func first_level_subclass(f: Dictionary, db: RulesDB) -> String:
	var cid := Coerce.to_str(f.get("class"), "")
	return Coerce.to_str(f.get("subclass"), "") if cid != "" and CharacterBuilder.subclass_level(db, cid) <= 1 else ""


## The first level's plan (LevelUpPlan.plan of the base record); {} without a class.
static func first_level_plan(f: Dictionary, db: RulesDB) -> Dictionary:
	var cid := Coerce.to_str(f.get("class"), "")
	if cid == "":
		return {}
	return LevelUpPlan.plan(CharacterModel.new(base_record("preview", f, db), db), cid, first_level_subclass(f, db))


## The first level's choices other than spells and the subclass (spells come from the character's whole level).
static func feature_choices(the_plan: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Variant in the_plan.get("choices", []):
		if c is Dictionary and str(c.get("type", "")) != "subclass" and not str(c.get("type", "")) in SPELL_TYPES:
			out.append(c)
	return out


## [param f]: CharacterBuilder.build's fields; [param picks]: the first level's choices keyed like the plan;
## [param spells]: SpellLists picks for the record at its level; [param roll] (Callable(die) -> int) rolls the hit points
## of the levels after the first when f.hp_method is "roll".
static func build(id: String, f: Dictionary, db: RulesDB, picks: Dictionary = {}, spells: Dictionary = {},
		roll: Callable = Callable()) -> Dictionary:
	var cid := Coerce.to_str(f.get("class"), "")
	if cid == "":
		return CharacterBuilder.build(id, f, db, roll)
	var level := clampi(Coerce.to_int(f.get("level"), 1), 1, db.max_level())
	var sub := Coerce.to_str(f.get("subclass"), "")
	var first_sub := first_level_subclass(f, db)
	var rec := base_record(id, f, db)
	var the_plan := LevelUpPlan.plan(CharacterModel.new(rec, db), cid, first_sub)
	var first := {}
	for c in feature_choices(the_plan):
		var key := str(c.get("key", c.get("type", "")))
		if picks.has(key):
			first[key] = Coerce.deep_copy(picks[key])
	if first_sub != "":
		first["subclass"] = first_sub
	rec = LevelUp.take(rec, the_plan, {"method": "max"}, first, db)
	rec.erase(LevelUp.UNDO_KEY)
	var die := Coerce.to_int(db.class_record(cid).get("hit_die"), 8)
	var rolled := Coerce.to_str(f.get("hp_method"), "fixed") == "roll"
	var at := CharacterBuilder.subclass_level(db, cid)
	for lv in range(2, level + 1):
		var hp := {"method": "fixed"}
		if rolled:
			hp = {"method": "roll", "die": clampi(int(roll.call(die)) if roll.is_valid() else randi_range(1, die), 1, die)}
		var choices := {}
		if sub != "" and lv == at:
			choices["subclass"] = sub
		rec = LevelUpPlan.apply(rec, cid, hp, choices)
	if not spells.is_empty():
		rec = SpellLists.apply(rec, spells)
	rec["state"] = CharacterRecord.empty_state(CharacterModel.new(rec, db).hp_max())
	return rec
