class_name Advancement
extends RefCounted

## Experience and milestone levels (decision D16): XP awards split among the characters who took part, the edition's XP
## thresholds, and the levels a character may take now ("level up available"). Records are copied, never changed.

const MODES: PackedStringArray = ["milestone", "xp"]


static func mode_of(rec: Dictionary) -> String:
	return "xp" if Coerce.to_str(_adv(rec).get("mode"), "") == "xp" else "milestone"


static func xp_of(rec: Dictionary) -> int:
	return maxi(0, Coerce.to_int(_adv(rec).get("xp"), 0))


## Equal shares of [param total] XP, rounded down: {each, remainder}.
static func split(total: int, count: int) -> Dictionary:
	if count <= 0 or total <= 0:
		return {"each": 0, "remainder": maxi(0, total)}
	var each := floori(float(total) / count)
	return {"each": each, "remainder": total - each * count}


## XP needed for the level after [param level]; -1 at the highest level.
static func next_threshold(db: RulesDB, level: int) -> int:
	if level >= db.max_level():
		return -1
	return db.xp_for_level(maxi(1, level) + 1)


## The level the character may reach: its XP's level or what milestones granted, whichever is higher (at most 20).
static func allowed_level(rec: Dictionary, model: CharacterModel) -> int:
	var by_xp := model.db.level_for_xp(xp_of(rec))
	var by_milestone := Coerce.to_int(_adv(rec).get("milestone_level"), 0)
	return clampi(maxi(by_xp, by_milestone), 1, model.db.max_level())


## Levels the character can take now; above 0 = "level up available". A character without a class has none.
static func levels_available(rec: Dictionary, model: CharacterModel) -> int:
	var level := model.total_level()
	if level < 1:
		return 0
	return maxi(0, allowed_level(rec, model) - level)


## A copy with [param amount] XP more. XP below the current level's threshold count from that threshold (a character
## leveled by milestones that starts earning XP).
static func award_xp(rec: Dictionary, model: CharacterModel, amount: int) -> Dictionary:
	if amount <= 0:
		return rec.duplicate(true)
	var out := rec.duplicate(true)
	var adv := _adv(out).duplicate()
	var floor_xp := model.db.xp_for_level(maxi(1, model.total_level()))
	adv["xp"] = maxi(xp_of(rec), floor_xp) + amount
	if not adv.has("mode"):
		adv["mode"] = "milestone"
	out["advancement"] = adv
	return out


## A copy allowed one level more than it may reach now (a milestone); unchanged at the highest level.
static func grant_milestone(rec: Dictionary, model: CharacterModel) -> Dictionary:
	var out := rec.duplicate(true)
	var adv := _adv(out).duplicate()
	var reach := maxi(allowed_level(rec, model), model.total_level())
	adv["milestone_level"] = mini(model.db.max_level(), reach + 1)
	if not adv.has("mode"):
		adv["mode"] = "milestone"
	out["advancement"] = adv
	return out


## A copy with the mode ("milestone" | "xp") and the XP total as entered.
static func with_values(rec: Dictionary, mode: String, xp: int) -> Dictionary:
	var out := rec.duplicate(true)
	var adv := _adv(out).duplicate()
	adv["mode"] = mode if mode in MODES else "milestone"
	adv["xp"] = maxi(0, xp)
	out["advancement"] = adv
	return out


## {mode, xp, level, next (-1 at 20), progress 0..1 towards the next level, allowed, available}.
static func status(rec: Dictionary, model: CharacterModel) -> Dictionary:
	var level := maxi(1, model.total_level())
	var xp := xp_of(rec)
	var next := next_threshold(model.db, level)
	var base := model.db.xp_for_level(level)
	var progress := 1.0
	if next > base:
		progress = clampf(float(xp - base) / float(next - base), 0.0, 1.0)
	return {"mode": mode_of(rec), "xp": xp, "level": level, "next": next, "progress": progress,
		"allowed": allowed_level(rec, model), "available": levels_available(rec, model)}


## "Level 4 available" / "Levels 4–5 available" / "".
static func available_text(rec: Dictionary, model: CharacterModel) -> String:
	var n := levels_available(rec, model)
	if n <= 0:
		return ""
	var first := model.total_level() + 1
	return "Level %d available" % first if n == 1 else "Levels %d–%d available" % [first, first + n - 1]


## 1234567 -> "1,234,567".
static func format_xp(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.right(3) + out
		s = s.left(s.length() - 3)
	return ("-" if n < 0 else "") + s + out


static func _adv(rec: Dictionary) -> Dictionary:
	var a: Variant = rec.get("advancement")
	return a if typeof(a) == TYPE_DICTIONARY else {}
