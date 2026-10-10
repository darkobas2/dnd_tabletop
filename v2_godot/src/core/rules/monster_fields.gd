class_name MonsterFields
extends RefCounted

## A monster stat block as table creatures: their fields, roster and encounter rows, and the saves they keep.

## The creature's key for its stat block: {ruleset, id, saves, cr, xp}. V1 drops it when it saves the map.
const KEY := "monster"
## V2 reads V1's 200/300/400 % art and 50 % familiars as the size class itself, so V1 draws them at that size too.
const TOKEN_SCALE := {"Tiny": 0.5, "Small": 1.0, "Medium": 1.0, "Large": 2.0, "Huge": 3.0, "Gargantuan": 4.0}
const FOOTPRINT := {"Tiny": 1, "Small": 1, "Medium": 1, "Large": 2, "Huge": 3, "Gargantuan": 4}


## {name, hp, hp_max, ac, speed, initiative_modifier, size_category, token_scale, monster}; [param hp] < 1: the stat
## block's average.
static func creature_fields(monster: Dictionary, ruleset: String, hp: int = 0) -> Dictionary:
	var hp_max := hp if hp > 0 else maxi(1, Coerce.to_int(monster.get("hp"), 1))
	var size := size_category(monster)
	return {
		"name": str(monster.get("name", "")), "hp": hp_max, "hp_max": hp_max,
		"ac": Coerce.to_int(monster.get("ac"), 10), "speed": speed(monster),
		"initiative_modifier": initiative_modifier(monster), "size_category": size,
		"token_scale": TOKEN_SCALE[size], KEY: link(monster, ruleset),
	}


## What a creature keeps of its stat block.
static func link(monster: Dictionary, ruleset: String) -> Dictionary:
	return {"ruleset": ruleset, "id": str(monster.get("id", "")), "saves": save_bonuses(monster),
		"cr": str(monster.get("cr", "")), "xp": Coerce.to_int(monster.get("xp"), 0)}


## A roster row (RosterMerge) for [param count] creatures with the token at [param token_path]. A row's scale applies to
## the saved creatures of its token too, so only a size class that needs one gives it.
static func roster_row(monster: Dictionary, ruleset: String, token_path: String, count: int = 1) -> Dictionary:
	var row := creature_fields(monster, ruleset)
	row.erase("hp_max")
	if is_equal_approx(float(row["token_scale"]), 1.0):
		row.erase("token_scale")
	row["token_path"] = token_path
	row["count"] = count
	return row


## A creature row of a campaign's encounter.json: the token by file name, "srd" = the monster's id.
static func encounter_row(monster: Dictionary, ruleset: String, token: String, count: int = 1) -> Dictionary:
	var f := creature_fields(monster, ruleset)
	var row := {"token": token, "name": f["name"], "count": count, "hp": f["hp"], "ac": f["ac"],
		"srd": str(monster.get("id", "")), "size_category": f["size_category"], "speed": f["speed"],
		"initiative_modifier": f["initiative_modifier"], KEY: f[KEY]}
	if not is_equal_approx(float(f["token_scale"]), 1.0):
		row["size"] = roundi(float(f["token_scale"]) * 100.0)
	return row


## The stat block's Initiative (2024 prints it, proficiency included), else the Dexterity modifier.
static func initiative_modifier(monster: Dictionary) -> int:
	if monster.has("initiative"):
		return Coerce.to_int(monster["initiative"], 0)
	var abilities: Dictionary = monster.get("abilities", {})
	return MonsterIndex.modifier(Coerce.to_int(abilities.get("DEX"), 10))


## Feet the token moves: walking or flying, whichever is faster; a creature with neither, its best other speed.
static func speed(monster: Dictionary) -> int:
	var s: Dictionary = monster.get("speed", {}) if typeof(monster.get("speed")) == TYPE_DICTIONARY else {}
	var best := maxi(Coerce.to_int(s.get("walk"), 0), Coerce.to_int(s.get("fly"), 0))
	if best > 0:
		return best
	for k in ["swim", "climb", "burrow"]:
		best = maxi(best, Coerce.to_int(s.get(k), 0))
	return best


static func size_category(monster: Dictionary) -> String:
	var size := str(monster.get("size", "Medium"))
	return size if TOKEN_SCALE.has(size) else "Medium"


## Squares per side on the grid.
static func footprint(monster: Dictionary) -> int:
	return FOOTPRINT[size_category(monster)]


## {ABILITY: bonus} for all six abilities.
static func save_bonuses(monster: Dictionary) -> Dictionary:
	var saves: Dictionary = monster.get("saves", {}) if typeof(monster.get("saves")) == TYPE_DICTIONARY else {}
	var abilities: Dictionary = monster.get("abilities", {}) if typeof(monster.get("abilities")) == TYPE_DICTIONARY else {}
	var out := {}
	for ab in MonsterIndex.ABILITIES:
		out[ab] = Coerce.to_int(saves.get(ab), MonsterIndex.modifier(Coerce.to_int(abilities.get(ab), 10)))
	return out


## The save bonus of a creature made from a stat block; null when it has none.
static func save_bonus(c: CreatureState, ability: String) -> Variant:
	if c == null or typeof(c.extra.get(KEY)) != TYPE_DICTIONARY:
		return null
	var saves: Variant = (c.extra[KEY] as Dictionary).get("saves")
	if typeof(saves) != TYPE_DICTIONARY or not (saves as Dictionary).has(ability):
		return null
	return Coerce.to_int(saves[ability], 0)


## Hit points rolled from the stat block's dice (at least 1); the average when it has none.
static func roll_hp(monster: Dictionary, rng: RandomNumberGenerator = null) -> int:
	var dice := str(monster.get("hp_dice", ""))
	if dice == "" or not DiceRoller.is_valid(dice):
		return maxi(1, Coerce.to_int(monster.get("hp"), 1))
	return maxi(1, DiceRoller.roll(dice, rng).total)
