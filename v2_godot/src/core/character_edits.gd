class_name CharacterEdits
extends RefCounted

## The character sheet's edits as record changes (copies; CharacterSync.edit writes them): spell, pact and arcanum
## slots, Hit Point Dice, resources, Exhaustion, death saves, HP, proficiencies, ability scores, entered numbers, texts.

## State keys that travel with the character from table to table (CharacterLink.carry).
const TRAVELLING: PackedStringArray = ["hp", "hp_temp", "conditions", "death_saves", "exhaustion"]
const TEXT_KEYS: PackedStringArray = ["name", "player", "equipment", "features_text", "backstory", "notes", "player_notes"]
## Entered numbers (null = from the rules) and their ranges.
const OVERRIDES := {"ac": [0, 30], "speed": [0, 200], "hp_max": [1, 999], "initiative_bonus": [-10, 20]}
const MAX_EXHAUSTION := 6


## Pips show what is left (filled), then what was spent: clicking a filled pip spends it and the ones after it, clicking
## a spent pip gives it back with the ones before it. Returns the new number spent.
static func pip_click(used: int, total: int, index: int) -> int:
	var spent := clampi(used, 0, maxi(0, total))
	if total <= 0 or index < 0 or index >= total:
		return spent
	var left := total - spent
	return total - (index if index < left else index + 1)


static func with_slots_used(rec: Dictionary, level: int, used: int, model: CharacterModel) -> Dictionary:
	var out := rec.duplicate(true)
	if level < 1 or level > 9:
		return out
	var st := _state(out)
	var list := nine(st.get("slots_used"))
	list[level - 1] = clampi(used, 0, model.spell_slots()[level - 1])
	st["slots_used"] = list
	out["state"] = st
	return out


static func with_pact_used(rec: Dictionary, used: int, model: CharacterModel) -> Dictionary:
	var out := rec.duplicate(true)
	var st := _state(out)
	st["pact_used"] = clampi(used, 0, int(model.pact_slots()["count"]))
	out["state"] = st
	return out


## Mystic Arcanum: each spell level once per Long Rest (state.arcanum_used lists the spent ones).
static func with_arcanum_used(rec: Dictionary, spell_level: int, used: bool) -> Dictionary:
	var out := rec.duplicate(true)
	var st := _state(out)
	var list: Array = []
	for v: Variant in (st.get("arcanum_used") if typeof(st.get("arcanum_used")) == TYPE_ARRAY else []):
		if Coerce.to_int(v, 0) != spell_level:
			list.append(Coerce.to_int(v, 0))
	if used:
		list.append(spell_level)
	list.sort()
	st["arcanum_used"] = list
	out["state"] = st
	return out


## Mystic Arcanum spell levels the character has (2024 and 2014 Warlock, levels 11, 13, 15, 17).
static func arcanum_levels(model: CharacterModel) -> Array[int]:
	var out: Array[int] = []
	for cid in model.class_ids():
		for i in range(1, model.class_level(cid) + 1):
			for c: Variant in model.db.level_row(cid, i).get("choices", []):
				if typeof(c) == TYPE_DICTIONARY and str((c as Dictionary).get("type", "")) == "mystic_arcanum":
					var lvl := Coerce.to_int((c as Dictionary).get("spell_level"), 0)
					if lvl > 0 and not lvl in out:
						out.append(lvl)
	out.sort()
	return out


static func with_hit_dice_used(rec: Dictionary, die: String, used: int, model: CharacterModel) -> Dictionary:
	var out := rec.duplicate(true)
	var st := _state(out)
	var hd: Dictionary = (st.get("hit_dice_used") if typeof(st.get("hit_dice_used")) == TYPE_DICTIONARY else {}).duplicate()
	var n := clampi(used, 0, int(model.hit_dice().get(die, 0)))
	if n > 0:
		hd[die] = n
	else:
		hd.erase(die)
	st["hit_dice_used"] = hd
	out["state"] = st
	return out


## [param used] uses of a limited feature (an unlimited one has no count).
static func with_resource_used(rec: Dictionary, resource_id: String, used: int, model: CharacterModel) -> Dictionary:
	var out := rec.duplicate(true)
	var r := model.resource(resource_id)
	if r.is_empty():
		return out
	var st := _state(out)
	var res: Dictionary = (st.get("resources_used") if typeof(st.get("resources_used")) == TYPE_DICTIONARY else {}).duplicate()
	var n := maxi(0, used) if int(r["max"]) < 0 else clampi(used, 0, int(r["max"]))
	if n > 0:
		res[resource_id] = n
	else:
		res.erase(resource_id)
	st["resources_used"] = res
	out["state"] = st
	return out


## The current HP follow a lower maximum (2014 Exhaustion 4 halves it).
static func with_exhaustion(rec: Dictionary, level: int) -> Dictionary:
	var out := rec.duplicate(true)
	var st := _state(out)
	st["exhaustion"] = clampi(level, 0, MAX_EXHAUSTION)
	var top := CharacterModel.new(out).effective_hp_max()
	if Coerce.to_int(st.get("hp"), top) > top:
		st["hp"] = top
	return out


static func with_death_saves(rec: Dictionary, successes: int, failures: int) -> Dictionary:
	var out := rec.duplicate(true)
	var st := _state(out)
	st["death_saves"] = {"successes": clampi(successes, 0, 3), "failures": clampi(failures, 0, 3)}
	out["state"] = st
	return out


## HP away from the table: 0 HP makes the character Unconscious (unless Dead), any HP ends Unconscious / Stable and resets
## the death saves, as at the table.
static func with_hp(rec: Dictionary, hp: int, model: CharacterModel) -> Dictionary:
	var out := rec.duplicate(true)
	var st := _state(out)
	var before := Coerce.to_int(st.get("hp"), model.effective_hp_max())
	var now := clampi(hp, 0, model.effective_hp_max())
	st["hp"] = now
	var conds: Array = []
	for c: Variant in (st.get("conditions") if typeof(st.get("conditions")) == TYPE_ARRAY else []):
		if now > 0 and str(c) in ["Unconscious", "Stable"]:
			continue
		conds.append(str(c))
	if now == 0 and not "Dead" in conds and not "Unconscious" in conds:
		conds.append("Unconscious")
	if now > 0 and before <= 0:
		st["death_saves"] = {"successes": 0, "failures": 0}
	st["conditions"] = conds
	out["state"] = st
	return out


static func with_temp_hp(rec: Dictionary, temp: int) -> Dictionary:
	var out := rec.duplicate(true)
	var st := _state(out)
	st["hp_temp"] = clampi(temp, 0, 999)
	out["state"] = st
	return out


## 0 = none, 1 = proficient, 2 = expertise.
static func with_skill_rank(rec: Dictionary, skill_id: String, rank: int) -> Dictionary:
	var out := rec.duplicate(true)
	var prof := _sub(out, "proficiencies")
	var skills := _list(prof.get("skills"))
	var expertise := _list(prof.get("expertise"))
	skills.erase(skill_id)
	expertise.erase(skill_id)
	if rank >= 1:
		skills.append(skill_id)
	if rank >= 2:
		expertise.append(skill_id)
	prof["skills"] = skills
	prof["expertise"] = expertise
	return out


## Saving throw proficiency: the stored list, else the first class's saves, with [param ability] set or cleared.
static func with_save(rec: Dictionary, ability: String, on: bool, model: CharacterModel) -> Dictionary:
	var out := rec.duplicate(true)
	var prof := _sub(out, "proficiencies")
	var saves: Array = []
	if typeof(prof.get("saves")) == TYPE_ARRAY:
		saves = _list(prof["saves"])
	elif not model.class_ids().is_empty():
		saves = _list(model.db.class_record(model.class_ids()[0]).get("saves", []))
	saves.erase(ability)
	if on:
		saves.append(ability)
	var ordered: Array = []
	for ab in CharacterModel.ABILITIES:
		if ab in saves:
			ordered.append(ab)
	prof["saves"] = ordered
	return out


## The derived score of [param ability] becomes [param score]: the base score moves; what a cap keeps out goes in as an
## increase from the sheet.
static func with_score(rec: Dictionary, ability: String, score: int, db: RulesDB) -> Dictionary:
	var out := rec.duplicate(true)
	if not ability in CharacterModel.ABILITIES:
		return out
	var want := clampi(score, 1, 30)
	var abilities := _sub(out, "abilities")
	var base: Dictionary = (abilities.get("base") if typeof(abilities.get("base")) == TYPE_DICTIONARY else {}).duplicate()
	var now := CharacterModel.new(out, db).ability_score(ability)
	base[ability] = clampi(Coerce.to_int(base.get(ability), 10) + want - now, 1, 30)
	abilities["base"] = base
	var after := CharacterModel.new(out, db)
	var rest := want - after.ability_score(ability)
	if rest != 0:
		var incs: Array = abilities["increases"] if typeof(abilities.get("increases")) == TYPE_ARRAY else []
		incs.append({"level": maxi(1, after.total_level()), "source": "sheet", "max": 30, ability: rest})
		abilities["increases"] = incs
	return out


## An entered number ([param value] null = from the rules), clamped to its range.
static func with_override(rec: Dictionary, key: String, value: Variant) -> Dictionary:
	var out := rec.duplicate(true)
	if not OVERRIDES.has(key):
		return out
	var over := _sub(out, "overrides")
	if (value == null or Coerce.to_num(value) == null) and key == "initiative_bonus":
		over[key] = 0
	elif value == null or Coerce.to_num(value) == null:
		over[key] = null
	else:
		var r: Array = OVERRIDES[key]
		over[key] = clampi(Coerce.to_int(value, 0), int(r[0]), int(r[1]))
	return out


static func with_text(rec: Dictionary, key: String, text: String) -> Dictionary:
	var out := rec.duplicate(true)
	if key in TEXT_KEYS:
		out[key] = text.strip_edges() if key in ["name", "player"] else text
	return out


## Stamps state.updated (and state.from = [param from]) when [param after] changed the state: any key at a table, only
## the travelling keys away from one ([param any_key] false), so a table's next launch asks before it overrides them.
static func stamped(before: Dictionary, after: Dictionary, from: String, any_key: bool) -> Dictionary:
	var a := _dict(before.get("state"))
	var b := _dict(after.get("state"))
	var changed := false
	for k: Variant in (b.keys() if any_key else Array(TRAVELLING)):
		if str(k) in ["updated", "from"]:
			continue
		if JSON.stringify(a.get(k)) != JSON.stringify(b.get(k)):
			changed = true
			break
	if not changed:
		return after
	var out := after.duplicate(true)
	var st := _state(out)
	st["updated"] = CharacterStore.now_iso()
	st["from"] = from
	out["state"] = st
	return out


## Nine non-negative counts.
static func nine(v: Variant) -> Array:
	var list: Array = v if typeof(v) == TYPE_ARRAY else []
	var out := []
	for i in 9:
		out.append(maxi(0, Coerce.to_int(list[i], 0)) if i < list.size() else 0)
	return out


static func _state(rec: Dictionary) -> Dictionary:
	return _sub(rec, "state")


static func _sub(rec: Dictionary, key: String) -> Dictionary:
	if typeof(rec.get(key)) != TYPE_DICTIONARY:
		rec[key] = {}
	return rec[key]


static func _dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}


static func _list(v: Variant) -> Array:
	var out: Array = []
	for x: Variant in (v if typeof(v) == TYPE_ARRAY or typeof(v) == TYPE_PACKED_STRING_ARRAY else []):
		if not str(x) in out:
			out.append(str(x))
	return out
