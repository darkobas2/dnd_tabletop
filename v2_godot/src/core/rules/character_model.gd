class_name CharacterModel
extends RefCounted

## Derived numbers of one character record (BASE/_characters/<id>/character.json) under its ruleset. Nothing
## derived is stored; call [method refresh] after changing [member data].

const ABILITIES := ["STR", "DEX", "CON", "INT", "WIS", "CHA"]
## Feats that cast spells: cantrips and level-N spells from one of their lists, with the ability chosen with the feat.
const FEAT_SPELLS := {"magic-initiate": {"lists": ["cleric", "druid", "wizard"], "cantrips": 2, "spells": 1, "level": 1,
	"ability": "INT", "abilities": ["INT", "WIS", "CHA"]}}
## Level-up options that add a cantrip to their class: feature id -> option.
const EXTRA_CANTRIP_OPTIONS := {"cleric-divine-order": "thaumaturge", "druid-primal-order": "magician"}

## The character record; read, never modified.
var data: Dictionary
var db: RulesDB

var _grants: Array = []
var _grants_ready := false
var _memo: Dictionary = {}


func _init(record: Dictionary = {}, rules: RulesDB = null) -> void:
	data = record
	db = rules if rules != null else RulesDB.load_ruleset(ruleset_id())


func refresh() -> void:
	_grants_ready = false
	_memo.clear()


func ruleset_id() -> String:
	return Coerce.to_str(data.get("ruleset"), RulesDB.DEFAULT_RULESET)


## Level-log entries in level order ({n, class, hp, choices}).
func level_log() -> Array[Dictionary]:
	if _memo.has("log"):
		return (_memo["log"] as Array[Dictionary]).duplicate()
	var out: Array[Dictionary] = []
	var raw: Variant = data.get("level_log")
	if typeof(raw) == TYPE_ARRAY:
		for e: Variant in raw:
			if typeof(e) == TYPE_DICTIONARY and str((e as Dictionary).get("class", "")) != "":
				out.append(e)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return Coerce.to_int(a.get("n"), 0) < Coerce.to_int(b.get("n"), 0))
	_memo["log"] = out
	return out.duplicate()


## Classes in the order they were taken.
func class_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for e in level_log():
		if not str(e["class"]) in out:
			out.append(str(e["class"]))
	for c in _class_entries():
		if not str(c["id"]) in out:
			out.append(str(c["id"]))
	return out


## {class id: level}, counted from the level log; records without a log use classes[].level.
func class_levels() -> Dictionary:
	if _memo.has("levels"):
		return (_memo["levels"] as Dictionary).duplicate()
	var out := {}
	var entries := level_log()
	if not entries.is_empty():
		for e in entries:
			out[str(e["class"])] = int(out.get(str(e["class"]), 0)) + 1
	else:
		for c in _class_entries():
			var lv := Coerce.to_int(c.get("level"), 0)
			if lv > 0:
				out[str(c["id"])] = lv
	_memo["levels"] = out
	return out.duplicate()


func class_level(class_id: String) -> int:
	return int(class_levels().get(class_id, 0))


func total_level() -> int:
	var t := 0
	var levels := class_levels()
	for cid: String in levels:
		t += int(levels[cid])
	return clampi(t, 0, db.max_level())


func subclass_of(class_id: String) -> String:
	for c in _class_entries():
		if str(c["id"]) == class_id:
			return Coerce.to_str(c.get("subclass"), "")
	return ""


## The highest-level class (the first taken on a tie).
func primary_class() -> String:
	var best := ""
	var levels := class_levels()
	for cid in class_ids():
		if int(levels.get(cid, 0)) > int(levels.get(best, 0)):
			best = cid
	return best


func proficiency_bonus() -> int:
	return db.proficiency_bonus(maxi(1, total_level()))


## Base scores + origin bonuses (2024: background; 2014: species and subrace) + increases (ASI, feats), each
## capped at 20 unless the entry or a feature allows more; then capstone bonuses (Primal Champion).
func ability_scores() -> Dictionary:
	if _memo.has("scores"):
		return (_memo["scores"] as Dictionary).duplicate()
	var abilities: Dictionary = _dict(data.get("abilities"))
	var base: Dictionary = _dict(abilities.get("base"))
	var scores := {}
	for ab: String in ABILITIES:
		scores[ab] = Coerce.to_int(base.get(ab), 10)
	var origin := _dict(_dict(data.get("background")).get("increases")).duplicate()
	if str(db.rule("origin_bonuses", "background")) == "species":
		var sp := _dict(data.get("species"))
		_add_all(origin, _dict(db.species_record(str(sp.get("id", ""))).get("ability_bonuses")))
		_add_all(origin, _dict(db.lineage(str(sp.get("id", "")), str(sp.get("lineage", ""))).get("ability_bonuses")))
		_add_all(origin, _dict(sp.get("ability_choices")))
	for ab: String in origin:
		if scores.has(ab):
			scores[ab] = mini(int(scores[ab]) + Coerce.to_int(origin[ab], 0), maxi(20, int(scores[ab])))
	var incs: Variant = abilities.get("increases")
	for inc: Variant in (incs if typeof(incs) == TYPE_ARRAY else []):
		if typeof(inc) != TYPE_DICTIONARY:
			continue
		for ab: String in ABILITIES:
			if (inc as Dictionary).has(ab):
				var cap := Coerce.to_int(inc.get("max"), 20)
				scores[ab] = mini(int(scores[ab]) + Coerce.to_int(inc[ab], 0), maxi(cap, int(scores[ab])))
	# Capstones (Primal Champion, Body and Mind) raise only their own bonus's maximum.
	var maxes := _ability_max_grants()
	for g in grants():
		var bonus: Dictionary = _dict(g["grant"].get("ability_bonus"))
		for ab: String in bonus:
			var cap := int(maxes.get(ab, 20))
			scores[ab] = mini(int(scores[ab]) + int(bonus[ab]), maxi(cap, int(scores[ab])))
	_memo["scores"] = scores
	return scores.duplicate()


func ability_score(ability: String) -> int:
	return int(ability_scores().get(ability, 10))


static func modifier(score: int) -> int:
	return floori((score - 10) / 2.0)


func ability_mod(ability: String) -> int:
	return modifier(ability_score(ability))


## Numbers granted by class levels, subclass levels and feats: [{grant, class, level, source}].
func grants() -> Array:
	if _grants_ready:
		return _grants
	_grants = []
	var levels := class_levels()
	for cid: String in levels:
		var lv := int(levels[cid])
		for i in range(1, lv + 1):
			var g: Variant = db.level_row(cid, i).get("grants")
			if typeof(g) == TYPE_DICTIONARY:
				_grants.append({"grant": g, "class": cid, "level": i, "source": cid})
		var sid := subclass_of(cid)
		for row: Dictionary in db.subclass_record(sid).get("levels", []):
			if int(row.get("level", 99)) <= lv and typeof(row.get("grants")) == TYPE_DICTIONARY:
				_grants.append({"grant": row["grants"], "class": cid, "level": int(row["level"]), "source": sid})
	for fid in feat_ids():
		var fg: Variant = db.feat(fid).get("grants")
		if typeof(fg) == TYPE_DICTIONARY:
			_grants.append({"grant": fg, "class": "", "level": 0, "source": "feat:" + fid})
	_grants_ready = true
	return _grants


func feat_ids() -> PackedStringArray:
	var out := PackedStringArray()
	var raw: Variant = data.get("feats")
	for f: Variant in (raw if typeof(raw) == TYPE_ARRAY else []):
		var fid := str((f as Dictionary).get("id", "")) if typeof(f) == TYPE_DICTIONARY else str(f)
		if fid != "":
			out.append(fid)
	return out


## The first class's saves plus features that add some (Slippery Mind, Diamond Soul).
func save_proficiencies() -> PackedStringArray:
	var out := PackedStringArray()
	var stored: Variant = _dict(data.get("proficiencies")).get("saves")
	if typeof(stored) == TYPE_ARRAY:
		for s: Variant in stored:
			out.append(str(s))
	elif not class_ids().is_empty():
		for s: Variant in db.class_record(class_ids()[0]).get("saves", []):
			out.append(str(s))
	for g in grants():
		for s: Variant in g["grant"].get("saves", []):
			var list: Array = ABILITIES if str(s) == "all" else [str(s)]
			for ab: String in list:
				if not ab in out:
					out.append(ab)
	return out


func save_bonus(ability: String) -> int:
	var b := ability_mod(ability)
	if ability in save_proficiencies():
		b += proficiency_bonus()
	for g in grants():
		var sb: Dictionary = _dict(g["grant"].get("save_bonus"))
		if not sb.is_empty():
			b += maxi(Coerce.to_int(sb.get("min"), 0), ability_mod(str(sb.get("ability", "CHA"))))
	return b


## 2 = expertise, 1 = proficient, 0 = neither.
func skill_rank(skill_id: String) -> int:
	var prof := _dict(data.get("proficiencies"))
	if skill_id in _str_list(prof.get("expertise")):
		return 2
	return 1 if skill_id in _str_list(prof.get("skills")) else 0


## Half the proficiency bonus that features add to checks without proficiency (Jack of All Trades, 2014's
## Remarkable Athlete), for checks using [param ability]; [param skill] false = a check without a skill (Initiative),
## which 2024's Jack of All Trades ("skills_only") does not cover.
func half_proficiency(ability: String, skill: bool = true) -> int:
	var best := 0
	var pb := proficiency_bonus()
	for g in grants():
		var hp: Dictionary = _dict(g["grant"].get("half_proficiency"))
		if hp.is_empty() or (not skill and Coerce.to_bool(hp.get("skills_only"), false)):
			continue
		var abs_: Variant = hp.get("abilities", "all")
		if typeof(abs_) == TYPE_STRING and str(abs_) == "all" or typeof(abs_) == TYPE_ARRAY and ability in abs_:
			best = maxi(best, ceili(pb / 2.0) if str(hp.get("round", "down")) == "up" else floori(pb / 2.0))
	return best


func skill_bonus(skill_id: String) -> int:
	var ab := db.skill_ability(skill_id)
	var b := ability_mod(ab)
	match skill_rank(skill_id):
		2:
			return b + 2 * proficiency_bonus()
		1:
			return b + proficiency_bonus()
	return b + half_proficiency(ab)


func passive_perception() -> int:
	return 10 + skill_bonus("perception")


## Dexterity check: + proficiency with the 2024 Alert feat, else the half-proficiency features that cover checks
## without a skill (2014 Jack of All Trades and Remarkable Athlete).
func initiative_bonus() -> int:
	var b := ability_mod("DEX") + Coerce.to_int(_dict(data.get("overrides")).get("initiative_bonus"), 0)
	for g in grants():
		if Coerce.to_bool(g["grant"].get("initiative_proficiency"), false):
			return b + proficiency_bonus()
	return b + half_proficiency("DEX", false)


## Armor isn't modelled: [{source, value, shield}] for 10 + DEX and the Unarmored Defense style features.
func ac_options() -> Array[Dictionary]:
	var out: Array[Dictionary] = [{"source": "base", "value": 10 + ability_mod("DEX"), "shield": true}]
	for g in grants():
		var ua: Dictionary = _dict(g["grant"].get("unarmored_ac"))
		if ua.is_empty():
			continue
		var v := Coerce.to_int(ua.get("base"), 10)
		for ab: Variant in ua.get("abilities", []):
			v += ability_mod(str(ab))
		out.append({"source": str(g["source"]), "value": v, "shield": Coerce.to_bool(ua.get("shield"), true)})
	return out


## The DM's entered AC (overrides.ac) when set, else the best unarmored option.
func armor_class() -> int:
	var o: Variant = _dict(data.get("overrides")).get("ac")
	if Coerce.to_num(o) != null:
		return Coerce.to_int(o, 10)
	var best := 0
	for opt in ac_options():
		best = maxi(best, int(opt["value"]))
	return best


## The held shield's part of the AC: the entered AC is taken with a shield the equipment lists in hand (-2 when it is
## put away), the rules AC with none (+2 when one is held).
## [param entered] -1 = whether the AC is entered, 0 / 1 = as if it were not / were.
func shield_ac(entered: int = -1) -> int:
	var held := str(AttackMath.wielding(self)["off"]) == "shield"
	var is_entered := Coerce.to_num(_dict(data.get("overrides")).get("ac")) != null if entered < 0 else entered == 1
	return (2 if held else 0) - (2 if is_entered and AttackMath.shield_listed(self) else 0)


## AC with what the character holds (shield_ac).
func effective_ac() -> int:
	return maxi(0, armor_class() + shield_ac())


## Walking speed: species (or lineage) speed plus Fast Movement / Unarmored Movement; overrides.speed wins.
func speed() -> int:
	var o: Variant = _dict(data.get("overrides")).get("speed")
	if Coerce.to_num(o) != null:
		return Coerce.to_int(o, 30)
	var sp := _dict(data.get("species"))
	var rec := db.species_record(str(sp.get("id", "")))
	var lin := db.lineage(str(sp.get("id", "")), str(sp.get("lineage", "")))
	var v := Coerce.to_int(lin.get("speed", rec.get("speed")), 30)
	for g in grants():
		var sb: Dictionary = _dict(g["grant"].get("speed_bonus"))
		if sb.has("col"):
			var cid := str(g["class"])
			v += Coerce.to_int(_dict(db.level_row(cid, class_level(cid)).get("cols")).get(str(sb["col"])), 0)
		elif sb.has("ft"):
			v += Coerce.to_int(sb["ft"], 0)
	return v


## Hit Point Dice pool by size: {"d10": 5, "d8": 2}.
func hit_dice() -> Dictionary:
	var out := {}
	var levels := class_levels()
	for cid: String in levels:
		var key := "d%d" % hit_die(cid)
		out[key] = int(out.get(key, 0)) + int(levels[cid])
	return out


func hit_dice_remaining() -> Dictionary:
	var used := _dict(_dict(data.get("state")).get("hit_dice_used"))
	var out := hit_dice()
	for k: String in out:
		out[k] = maxi(0, int(out[k]) - Coerce.to_int(used.get(k), 0))
	return out


func hit_die(class_id: String) -> int:
	return Coerce.to_int(db.class_record(class_id).get("hit_die"), 8)


## The entered max HP (overrides.hp_max) when set, else [method rules_hp_max].
func hp_max() -> int:
	var over := _dict(data.get("overrides"))
	if is_hp_max_entered():
		return maxi(1, Coerce.to_int(over.get("hp_max"), 1))
	return rules_hp_max()


func is_hp_max_entered() -> bool:
	return Coerce.to_num(_dict(data.get("overrides")).get("hp_max")) != null


## Max HP from the level log with the current CON applied to every level (min 1 per level), plus per-level
## bonuses (Dwarven Toughness, Draconic Resilience, overrides.hp_bonus_per_level).
func rules_hp_max() -> int:
	var over := _dict(data.get("overrides"))
	var con := ability_mod("CON")
	var total := 0
	var first := true
	var entries := level_log()
	if entries.is_empty():
		for cid in class_ids():
			for _i in class_level(cid):
				entries.append({"class": cid, "hp": {"method": "fixed"}})
	for e in entries:
		var die := hit_die(str(e["class"]))
		total += maxi(1, _hp_die_part(_dict(e.get("hp")), die, first) + con)
		first = false
	var lvl := total_level()
	var sp := _dict(data.get("species"))
	var per_level := Coerce.to_int(db.species_record(str(sp.get("id", ""))).get("hp_per_level"), 0) \
		+ Coerce.to_int(db.lineage(str(sp.get("id", "")), str(sp.get("lineage", ""))).get("hp_per_level"), 0) \
		+ Coerce.to_int(over.get("hp_bonus_per_level"), 0)
	total += per_level * lvl
	for cid in class_ids():
		var sub := db.subclass_record(subclass_of(cid))
		total += Coerce.to_int(sub.get("hp_per_class_level"), 0) * class_level(cid)
	return maxi(1, total)


## The hit-die part of one level's HP: the die's maximum at character level 1, the fixed value, or the roll.
func _hp_die_part(hp: Dictionary, die: int, first_level: bool) -> int:
	if first_level:
		return die
	for key: String in ["die", "gain"]:
		if Coerce.to_num(hp.get(key)) != null:
			return clampi(Coerce.to_int(hp[key], 1), 1, die)
	if str(hp.get("method", "fixed")) == "max":
		return die
	return db.hit_die_fixed(die)


func spell_slots() -> PackedInt32Array:
	return Spellcasting.slots(db, class_levels())


func pact_slots() -> Dictionary:
	return Spellcasting.pact(db, class_levels())


## One entry per spellcasting class: ability, save DC, attack bonus, cantrips, prepared/known limit,
## highest spell level, spellbook size and the always-prepared subclass spells; then one per feat that casts (Magic
## Initiate, with "feat": true).
func spellcasting() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var levels := class_levels()
	var pb := proficiency_bonus()
	for cid in class_ids():
		var c := Spellcasting.casting(db, cid)
		var lv := int(levels.get(cid, 0))
		if c.is_empty() or lv < 1:
			continue
		var ab := str(c.get("ability", "INT"))
		var mod := ability_mod(ab)
		out.append({
			"class": cid, "ability": ab, "active": Spellcasting.casts_at(db, cid, lv),
			"save_dc": 8 + pb + mod, "attack": pb + mod,
			"cantrips": Spellcasting.cantrips(db, cid, lv) + extra_cantrips(cid),
			"prepared": Spellcasting.prepared_limit(db, cid, lv, mod),
			"prepared_kind": Spellcasting.prepared_kind(db, cid),
			"prepare": str(c.get("prepare", "")),
			"max_spell_level": Spellcasting.max_spell_level(db, cid, lv),
			"spellbook": Spellcasting.spellbook_size(db, cid, lv),
			"always_prepared": always_prepared(cid),
			"lists": Spellcasting.spell_lists(db, cid, lv),
		})
	for fid in feat_ids():
		if not FEAT_SPELLS.has(fid) or out.any(func(sc: Dictionary) -> bool: return sc["class"] == fid):
			continue
		var spec: Dictionary = FEAT_SPELLS[fid]
		var picks := _dict(_dict(data.get("spells")).get(fid))
		var ab := Coerce.to_str(picks.get("ability"), str(spec["ability"]))
		out.append({
			"class": fid, "feat": true, "ability": ab, "active": true, "save_dc": 8 + pb + ability_mod(ab),
			"attack": pb + ability_mod(ab), "cantrips": int(spec["cantrips"]), "prepared": int(spec["spells"]),
			"prepared_kind": "known", "prepare": "feat", "max_spell_level": int(spec["level"]), "spellbook": 0,
			"always_prepared": PackedStringArray(), "lists": PackedStringArray([feat_spell_list(fid)]),
		})
	return out


## The spell list a casting feat uses: the one picked (spells.<feat>.list), else the background's (2024 Sage: Wizard).
func feat_spell_list(feat_id: String) -> String:
	var picked := Coerce.to_str(_dict(_dict(data.get("spells")).get(feat_id)).get("list"), "")
	if picked != "":
		return picked
	var bg_feat := _dict(db.background(Coerce.to_str(_dict(data.get("background")).get("id"), "")).get("feat"))
	if str(bg_feat.get("id", "")) == feat_id and str(bg_feat.get("list", "")) != "":
		return str(bg_feat["list"])
	return str((FEAT_SPELLS.get(feat_id, {}) as Dictionary).get("lists", ["wizard"])[0])


## Cantrips a level-up option adds to its class (2024 Thaumaturge and Magician: one more from the class's list), and
## the subclass's cantrip choices up to the class's level (2014 Circle of the Land: one more druid cantrip at level 2).
func extra_cantrips(class_id: String) -> int:
	var n := 0
	for key: String in EXTRA_CANTRIP_OPTIONS:
		if str(choice(class_id, key)) == str(EXTRA_CANTRIP_OPTIONS[key]):
			n += 1
	var lv := class_level(class_id)
	var sub_choices := _dict(db.subclass_record(subclass_of(class_id)).get("choices"))
	for at: Variant in sub_choices:
		if str(at).to_int() > lv or typeof(sub_choices[at]) != TYPE_ARRAY:
			continue
		for c: Variant in sub_choices[at]:
			if typeof(c) != TYPE_DICTIONARY or str((c as Dictionary).get("type", "")) != "cantrips":
				continue
			var lists: Variant = (c as Dictionary).get("lists", [class_id])
			if typeof(lists) != TYPE_ARRAY or class_id in (lists as Array):
				n += Coerce.to_int((c as Dictionary).get("count"), 1)
	return n


## Save DC of [param class_id] (default: the highest-level spellcasting class); 0 without spellcasting.
func spell_save_dc(class_id: String = "") -> int:
	var sc := _casting_entry(class_id)
	return int(sc.get("save_dc", 0))


func spell_attack_bonus(class_id: String = "") -> int:
	var sc := _casting_entry(class_id)
	return int(sc.get("attack", 0))


## Subclass spells the class always has prepared at its current level (2024 subclasses; 2014 domain and oath), with
## Circle of the Land's spells for the land picked in the level log.
func always_prepared(class_id: String) -> PackedStringArray:
	var out := PackedStringArray()
	var lv := class_level(class_id)
	var sub := db.subclass_record(subclass_of(class_id))
	var tables: Array = [_dict(sub.get("spells"))]
	var by_land := _dict(sub.get("spell_lists"))
	if not by_land.is_empty():
		tables.append(_dict(by_land.get(Coerce.to_str(choice(class_id, "land_type"), ""))))
	for spells: Dictionary in tables:
		for key: String in spells:
			if key.to_int() <= lv:
				for s: Variant in spells[key]:
					if not str(s) in out:
						out.append(str(s))
	return out


## The newest level-up pick [param key] of the class (a level-log entry's choices), else null.
func choice(class_id: String, key: String) -> Variant:
	var entries := level_log()
	for i in range(entries.size() - 1, -1, -1):
		var picks := _dict(entries[i].get("choices"))
		if str(entries[i]["class"]) == class_id and picks.has(key):
			return picks[key]
	return null


## [{id, name, class, max, used, recharge}] for every limited-use feature the character has; max -1 = unlimited.
func resources() -> Array[Dictionary]:
	var by_id := {}
	var order := PackedStringArray()
	var used := _dict(_dict(data.get("state")).get("resources_used"))
	for cid in class_ids():
		var lv := class_level(cid)
		var lists: Array = [db.class_record(cid).get("resources", []),
			db.subclass_record(subclass_of(cid)).get("resources", [])]
		for list: Variant in lists:
			for r: Variant in (list if typeof(list) == TYPE_ARRAY else []):
				if typeof(r) != TYPE_DICTIONARY or lv < Coerce.to_int(r.get("level"), 1):
					continue
				var mx := resource_max_for(r, cid, lv)
				if mx == 0:
					continue
				var rid := str(r.get("id", ""))
				var prev: Dictionary = by_id.get(rid, {})
				# A feature granted by two classes gives the better count, not the sum.
				if not prev.is_empty() and not (mx < 0 or (int(prev["max"]) >= 0 and mx > int(prev["max"]))):
					continue
				if prev.is_empty():
					order.append(rid)
				by_id[rid] = {"id": rid, "name": str(r.get("name", rid)), "class": cid, "max": mx,
					"used": Coerce.to_int(used.get(rid), 0), "recharge": recharge_at(r.get("recharge"), lv)}
	var out: Array[Dictionary] = []
	for rid in order:
		out.append(by_id[rid])
	return out


func resource(resource_id: String) -> Dictionary:
	for r in resources():
		if r["id"] == resource_id:
			return r
	return {}


## A resource's maximum at a class level: a number, a table column, steps by level, per level or an ability
## modifier ({"ability", "min", "add"}); -1 = unlimited.
func resource_max_for(res: Dictionary, class_id: String, level: int) -> int:
	var m: Variant = res.get("max")
	if Coerce.to_num(m) != null:
		return Coerce.to_int(m, 0)
	var spec := _dict(m)
	if spec.has("col"):
		return Coerce.to_int(_dict(db.level_row(class_id, level).get("cols")).get(str(spec["col"])), 0)
	if spec.has("steps"):
		var steps := _dict(spec["steps"])
		return Coerce.to_int(steps.get(str(_step_key(steps, level))), 0)
	if spec.has("per_level"):
		return Coerce.to_int(spec["per_level"], 0) * level
	if spec.has("ability"):
		return maxi(Coerce.to_int(spec.get("min"), 1), ability_mod(str(spec["ability"])) + Coerce.to_int(spec.get("add"), 0))
	return 0


## "short", "short_one" or "long" at a class level (Bardic Inspiration turns short at 5).
static func recharge_at(rule: Variant, level: int) -> String:
	if typeof(rule) != TYPE_DICTIONARY:
		return Coerce.to_str(rule, "long")
	var out := "long"
	var best := 0
	for k: String in rule:
		if k.to_int() <= level and k.to_int() >= best:
			best = k.to_int()
			out = str(rule[k])
	return out


## Attacks per Attack action: Extra Attack and its later steps by class level (levels in two classes do not add up).
func attacks_per_action() -> int:
	if _memo.has("attacks"):
		return int(_memo["attacks"])
	var levels := class_levels()
	var per_class := {}
	for fid in db.ids_of("features"):
		var f := db.feature(fid)
		var nm := str(f.get("name", ""))
		if not ("Extra Attack" in nm or nm.ends_with("Extra Attacks")):
			continue
		var cid := str(f.get("class", ""))
		var at: Array = f.get("levels", [])
		if cid != "" and not at.is_empty() and int(levels.get(cid, 0)) >= int(at[0]):
			per_class[cid] = int(per_class.get(cid, 1)) + 1
	var best := 1
	for cid: String in per_class:
		best = maxi(best, int(per_class[cid]))
	_memo["attacks"] = best
	return best


func exhaustion() -> int:
	return clampi(Coerce.to_int(_dict(data.get("state")).get("exhaustion"), 0), 0, 6)


## 2024: -2 per level to D20 Tests and -5 ft speed per level; 2014: the six-level table.
func exhaustion_effects() -> Dictionary:
	var lvl := exhaustion()
	var ex: Dictionary = _dict(db.rule("exhaustion", {}))
	if str(ex.get("model", "")) == "penalty":
		return {"level": lvl, "d20_penalty": lvl * Coerce.to_int(ex.get("d20_penalty"), 2),
			"speed_penalty_ft": lvl * Coerce.to_int(ex.get("speed_penalty_ft"), 5), "dead": lvl >= 6}
	var effects: Array = ex.get("levels", [])
	return {"level": lvl, "effects": effects.slice(0, lvl), "speed_halved": lvl >= 2, "hp_max_halved": lvl >= 4,
		"speed_zero": lvl >= 5, "dead": lvl >= 6}


## Walking speed with Exhaustion (2024: -5 ft per level; 2014: halved from level 2, 0 from level 5).
func effective_speed() -> int:
	var fx := exhaustion_effects()
	var s := maxi(0, speed())
	if fx.has("speed_penalty_ft"):
		return maxi(0, s - int(fx["speed_penalty_ft"]))
	if bool(fx.get("speed_zero", false)):
		return 0
	return floori(s / 2.0) if bool(fx.get("speed_halved", false)) else s


## Initiative with 2024 Exhaustion's penalty to D20 Tests.
func effective_initiative() -> int:
	return initiative_bonus() - int(exhaustion_effects().get("d20_penalty", 0))


## Max HP with 2014 Exhaustion 4+ (halved, rounded down); [param level] -1 = the current Exhaustion level.
func effective_hp_max(level: int = -1) -> int:
	var lvl := exhaustion() if level < 0 else level
	var ex: Dictionary = _dict(db.rule("exhaustion", {}))
	var halved := str(ex.get("model", "")) == "levels" and lvl >= 4
	return maxi(1, floori(hp_max() / 2.0)) if halved else hp_max()


## The table's [param value] of an effective number (effective_speed, effective_hp_max, effective_ac) as the number
## without Exhaustion and the held shield.
func without_exhaustion(key: String, value: int) -> int:
	var fx := exhaustion_effects()
	match key:
		"speed":
			if fx.has("speed_penalty_ft"):
				return value + int(fx["speed_penalty_ft"])
			return value * 2 if bool(fx.get("speed_halved", false)) and not bool(fx.get("speed_zero", false)) else value
		"hp_max":
			return value * 2 if effective_hp_max() != hp_max() else value
		"ac":
			return value - shield_ac(1)  # it becomes the entered AC
	return value


## Constitution save DC to keep concentrating after [param damage]: max(10, half the damage), capped at 30 in 2024.
func concentration_dc(damage: int) -> int:
	var dc := maxi(Coerce.to_int(db.rule("concentration_dc_min"), 10), floori(damage / 2.0))
	var cap: Variant = db.rule("concentration_dc_max")
	return mini(dc, Coerce.to_int(cap, dc)) if cap != null else dc


## Every derived number, for sheets, phones and tests.
func summary() -> Dictionary:
	var scores := ability_scores()
	var mods := {}
	var saves := {}
	for ab: String in ABILITIES:
		mods[ab] = modifier(int(scores[ab]))
		saves[ab] = save_bonus(ab)
	var skills := {}
	for sid in db.skill_ids():
		skills[sid] = skill_bonus(sid)
	return {
		"ruleset": ruleset_id(), "total_level": total_level(), "classes": class_levels(),
		"proficiency_bonus": proficiency_bonus(), "abilities": scores, "modifiers": mods, "saves": saves,
		"save_proficiencies": save_proficiencies(), "skills": skills, "passive_perception": passive_perception(),
		"initiative": initiative_bonus(), "ac": effective_ac(), "speed": speed(), "hp_max": hp_max(),
		"hit_dice": hit_dice(), "spellcasting": spellcasting(), "slots": Array(spell_slots()),
		"pact": pact_slots(), "resources": resources(),
	}


func _casting_entry(class_id: String) -> Dictionary:
	var best := {}
	for sc in spellcasting():
		if class_id != "" and sc["class"] == class_id:
			return sc
		if class_id == "" and (best.is_empty() or class_level(sc["class"]) > class_level(best["class"])):
			best = sc
	return best


func _class_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var raw: Variant = data.get("classes")
	for c: Variant in (raw if typeof(raw) == TYPE_ARRAY else []):
		if typeof(c) == TYPE_DICTIONARY and str((c as Dictionary).get("id", "")) != "":
			out.append(c)
	return out


func _ability_max_grants() -> Dictionary:
	var out := {}
	for g in grants():
		var m: Dictionary = _dict(g["grant"].get("ability_max"))
		for ab: String in m:
			out[ab] = maxi(int(out.get(ab, 20)), int(m[ab]))
	return out


static func _step_key(steps: Dictionary, level: int) -> int:
	var best := 0
	for k: String in steps:
		if k.to_int() <= level:
			best = maxi(best, k.to_int())
	return best


static func _add_all(into: Dictionary, add: Dictionary) -> void:
	for k: String in add:
		into[k] = Coerce.to_int(into.get(k), 0) + Coerce.to_int(add[k], 0)


static func _dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}


static func _str_list(v: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	for x: Variant in (v if typeof(v) == TYPE_ARRAY else []):
		out.append(str(x))
	return out
