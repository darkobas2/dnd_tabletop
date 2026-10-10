class_name SaveRolls
extends RefCounted

## Saving throws at the table: a creature's bonus when it is known — its character's (with Exhaustion), its stat block's
## (a monster made from SRD data), else the classic app's sheet of a player creature (scores, save proficiencies,
## level) — and the d20 expression to roll it.

const ABILITY_NAMES := {"STR": "Strength", "DEX": "Dexterity", "CON": "Constitution", "INT": "Intelligence",
	"WIS": "Wisdom", "CHA": "Charisma"}


## The save bonus of [param c] for [param ability], from its character record [param rec] when it has one; null when
## nothing tells it (a monster without stat block: the DM types it or ticks the result).
static func bonus(c: CreatureState, ability: String, rec: Dictionary = {}) -> Variant:
	if not rec.is_empty():
		var m := CharacterModel.new(rec)
		return m.save_bonus(ability) - int(m.exhaustion_effects().get("d20_penalty", 0))
	var monster_save: Variant = MonsterFields.save_bonus(c, ability)
	if monster_save != null:
		return monster_save
	if c == null or typeof(c.character_sheet) != TYPE_DICTIONARY:
		return null
	var sheet: Dictionary = c.character_sheet
	var scores: Variant = sheet.get("ability_scores")
	if typeof(scores) != TYPE_DICTIONARY or not (scores as Dictionary).has(ability):
		return null
	var b := CharacterModel.modifier(Coerce.to_int(scores[ability], 10))
	var saves: Array = sheet.get("save_proficiencies") if typeof(sheet.get("save_proficiencies")) == TYPE_ARRAY else []
	if saves.is_empty():
		# V1: an empty list means the class's saves.
		var cls := RulesDB.load_ruleset("srd-5.1").class_record(Coerce.to_str(sheet.get("character_class"), "").to_lower())
		saves = cls.get("saves", [])
	if ability in saves:
		b += 2 + floori((maxi(1, Coerce.to_int(sheet.get("level"), 1)) - 1) / 4.0)
	return b


## 2014 Exhaustion 3 or more: Disadvantage on saving throws.
static func has_disadvantage(rec: Dictionary) -> bool:
	if rec.is_empty():
		return false
	var fx := CharacterModel.new(rec).exhaustion_effects()
	return fx.has("effects") and int(fx.get("level", 0)) >= 3


## "1d20+5", "1d20-1", "2d20kl1+3" (Disadvantage).
static func expr(save_bonus: int, disadvantage: bool = false) -> String:
	var die := "2d20kl1" if disadvantage else "1d20"
	return die + ("%+d" % save_bonus if save_bonus != 0 else "")


static func ability_name(ability: String) -> String:
	return str(ABILITY_NAMES.get(ability, ability))
