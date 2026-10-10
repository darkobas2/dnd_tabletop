class_name CharacterBuilder
extends RefCounted

## A new character at level N: species, background, class, subclass, level, ability scores (standard array, point buy or
## manual) and HP fixed or rolled per level (kept in the level log). Skills are set on the sheet; spells are not picked here.

const STANDARD_ARRAY: Array[int] = [15, 14, 13, 12, 10, 8]
const POINT_BUY_BUDGET := 27
const POINT_COST := {8: 0, 9: 1, 10: 2, 11: 3, 12: 4, 13: 5, 14: 7, 15: 9}
const METHODS: PackedStringArray = ["standard", "point_buy", "manual"]
const METHOD_LABELS := {"standard": "Standard array", "point_buy": "Point buy (27)", "manual": "Manual"}


## Points [param scores] cost; -1 when one is outside 8..15.
static func point_cost(scores: Dictionary) -> int:
	var total := 0
	for ab: String in CharacterModel.ABILITIES:
		var v := Coerce.to_int(scores.get(ab), 8)
		if not POINT_COST.has(v):
			return -1
		total += int(POINT_COST[v])
	return total


## What does not follow the method (warnings, never blocking; decision D6).
static func score_problems(method: String, scores: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var values: Array[int] = []
	for ab: String in CharacterModel.ABILITIES:
		values.append(Coerce.to_int(scores.get(ab), 10))
	match method:
		"standard":
			var sorted := values.duplicate()
			sorted.sort()
			var want := STANDARD_ARRAY.duplicate()
			want.sort()
			if sorted != want:
				out.append("the standard array uses 15, 14, 13, 12, 10 and 8 once each")
		"point_buy":
			var cost := point_cost(scores)
			if cost < 0:
				out.append("point buy scores go from 8 to 15")
			elif cost > POINT_BUY_BUDGET:
				out.append("%d points spent, %d allowed" % [cost, POINT_BUY_BUDGET])
		_:
			if values.any(func(v: int) -> bool: return v < 3 or v > 18):
				out.append("scores are usually 3 to 18 before bonuses")
	return out


## The class level at which [param class_id] picks its subclass (2024: 3; 2014: per class).
static func subclass_level(db: RulesDB, class_id: String) -> int:
	return Coerce.to_int(db.class_record(class_id).get("subclass_level"), Coerce.to_int(db.rule("subclass_level"), 3))


## [param f]: {name, player, sprite, species, lineage, background, background_increases (2024), class, subclass, level,
## scores, hp_method "fixed" | "roll"}; [param roll] (Callable(die) -> int) rolls the levels after the first.
static func build(id: String, f: Dictionary, db: RulesDB, roll: Callable = Callable()) -> Dictionary:
	var level := clampi(Coerce.to_int(f.get("level"), 1), 1, db.max_level())
	var scores := {}
	for ab: String in CharacterModel.ABILITIES:
		scores[ab] = clampi(Coerce.to_int(_dict(f.get("scores")).get(ab), 10), 1, 30)
	var bg_id := Coerce.to_str(f.get("background"), "")
	var bg := db.background(bg_id)
	var increases := {}
	if str(db.rule("origin_bonuses", "background")) == "background":
		for ab: Variant in _dict(f.get("background_increases")):
			if str(ab) in CharacterModel.ABILITIES and Coerce.to_int(f["background_increases"][ab], 0) > 0:
				increases[str(ab)] = Coerce.to_int(f["background_increases"][ab], 0)
	var rec := CharacterRecord.create(id, {
		"ruleset": db.id, "name": Coerce.to_str(f.get("name"), "").strip_edges(),
		"player": Coerce.to_str(f.get("player"), "").strip_edges(), "sprite": Coerce.to_str(f.get("sprite"), ""),
		"species": {"id": Coerce.to_str(f.get("species"), ""), "lineage": Coerce.to_str(f.get("lineage"), "")},
		"background": {"id": bg_id, "increases": increases},
		"abilities": {"base": scores, "increases": []},
		"advancement": {"mode": "milestone", "xp": db.xp_for_level(level)},
	})
	var skills: Array = []
	for s: Variant in bg.get("skills", []):
		skills.append(str(s))
	rec["proficiencies"]["skills"] = skills
	var feat: Variant = _dict(bg.get("feat")).get("id")
	if str(db.rule("feats", "")) == "core" and typeof(feat) == TYPE_STRING and str(feat) != "":
		rec["feats"] = [str(feat)]
	var cid := Coerce.to_str(f.get("class"), "")
	var sub := Coerce.to_str(f.get("subclass"), "")
	var die := Coerce.to_int(db.class_record(cid).get("hit_die"), 8)
	var rolled := Coerce.to_str(f.get("hp_method"), "fixed") == "roll"
	if cid != "":
		for lv in range(1, level + 1):
			var hp := {"method": "max"}
			if lv > 1:
				hp = {"method": "roll", "die": clampi(int(roll.call(die)) if roll.is_valid() else randi_range(1, die), 1, die)} \
					if rolled else {"method": "fixed"}
			var choices := {}
			if sub != "" and lv == subclass_level(db, cid):
				choices["subclass"] = sub
			rec = LevelUpPlan.apply(rec, cid, hp, choices)
	rec["state"] = CharacterRecord.empty_state(CharacterModel.new(rec, db).hp_max())
	return rec


static func _dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}
