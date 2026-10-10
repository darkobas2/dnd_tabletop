class_name LevelUpSummary
extends RefCounted

## A level-up in words for the wizard's review and the phones' requests (decision D6: warnings never block).

const MULTI_PICKS: PackedStringArray = ["invocations", "metamagic", "weapon_mastery", "languages", "favored_enemy",
	"spell_mastery", "signature_spells"]


## [[label, before, after]], the first row the header. [param after] is the character with the level taken.
static func rows(model: CharacterModel, after: CharacterModel, record: Dictionary, the_plan: Dictionary, hp: Dictionary) -> Array:
	var db := model.db
	var out: Array = [["", "Before", "After"]]
	out.append(["Level", "%d (%s)" % [model.total_level(), CharacterRecord.classes_label(model)],
		"%d (%s)" % [after.total_level(), CharacterRecord.classes_label(after)]])
	var before_max := model.hp_max() if model.total_level() > 0 else 0
	var how: String = {"fixed": "fixed", "roll": "rolled", "manual": "rolled", "max": "maximum"}.get(str(hp.get("method", "")), "")
	out.append(["Max HP", str(before_max), "%d (%+d, %s)" % [after.hp_max(), after.hp_max() - before_max, how]])
	var st := SheetUI.dict(record.get("state"))
	var cur := Coerce.to_int(st.get("hp"), before_max)
	var cur_after := Coerce.to_int(SheetUI.dict(after.data.get("state")).get("hp"), cur)
	out.append(["Current HP", str(cur), str(cur_after)])
	out.append(["Proficiency bonus", SheetUI.signed(model.proficiency_bonus()), SheetUI.signed(after.proficiency_bonus())])
	out.append(["Hit Point Dice", dice_text(model.hit_dice()), dice_text(after.hit_dice())])
	var s0 := slots_text(model.spell_slots())
	var s1 := slots_text(after.spell_slots())
	if s0 != s1 or s1 != "—":
		out.append(["Spell slots", s0, s1])
	var p0 := model.pact_slots()
	var p1 := after.pact_slots()
	if int(p1["count"]) > 0:
		out.append(["Pact slots", "%d × %s" % [int(p0["count"]), SpellMath.ordinal(int(p0["level"]))] if int(p0["count"]) > 0 else "—",
			"%d × %s" % [int(p1["count"]), SpellMath.ordinal(int(p1["level"]))]])
	for sc in after.spellcasting():
		var before := {}
		for b in model.spellcasting():
			if b["class"] == sc["class"]:
				before = b
		var label := CharacterRecord.class_label(str(sc["class"]), db)
		out.append(["%s save DC / attack" % label, "%d / %s" % [int(before.get("save_dc", 0)), SheetUI.signed(int(before.get("attack", 0)))]
			if not before.is_empty() else "—", "%d / %s" % [int(sc["save_dc"]), SheetUI.signed(int(sc["attack"]))]])
		out.append(["%s cantrips / %s" % [label, "known" if str(sc["prepared_kind"]) == "known" else "prepared"],
			"%d / %d" % [int(before.get("cantrips", 0)), int(before.get("prepared", 0))] if not before.is_empty() else "—",
			"%d / %d" % [int(sc["cantrips"]), int(sc["prepared"])]])
	for r: Dictionary in the_plan.get("resources", []):
		out.append([str(r["name"]), str(r["before"]) if int(r["before"]) != 0 else "—",
			("unlimited" if int(r["after"]) < 0 else str(r["after"])) + " (%s)" % SheetUI.recharge_text(str(r["recharge"]))])
	return out


## The picks as lines: "ASI INT +2", "Feat Grappler (DEX +1)", "Spellbook Fireball, Haste" — the subclass is told elsewhere.
static func pick_lines(db: RulesDB, picks: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var grow := increase_text(picks.get("feat_increase"))
	var told := false
	for k: String in picks:
		var v: Variant = picks[k]
		if k in ["subclass", "feat_increase"] or v == null or (typeof(v) == TYPE_ARRAY and (v as Array).is_empty()) \
				or (typeof(v) == TYPE_STRING and str(v) == "") or (typeof(v) == TYPE_DICTIONARY and (v as Dictionary).is_empty()):
			continue
		if k == "feat" and str(v) == "ability-score-improvement" and picks.has("asi"):
			continue
		var label := str(db.feature(k).get("name", LevelUp.pretty(k)))
		match typeof(v):
			TYPE_DICTIONARY:
				if (v as Dictionary).has("out"):
					out.append("%s: %s → %s" % [label, name_of(db, str(v["out"])), name_of(db, str(v["in"]))])
				else:
					out.append("%s %s" % ["ASI" if k == "asi" else label, increase_text(v)])
			TYPE_ARRAY:
				out.append("%s %s" % [label, ", ".join(PackedStringArray((v as Array).map(func(x: Variant) -> String: return name_of(db, str(x)))))])
			_:
				var line := "%s %s" % [label, name_of(db, str(v))]
				if k == "feat" and grow != "":
					line += " (%s)" % grow
					told = true
				out.append(line)
	if grow != "" and not told:
		out.append("Feat increase %s" % grow)
	return out


## "DEX +1" ("STR +1, CON +1") of an increase {ability: n}; its "max" is left out.
static func increase_text(v: Variant) -> String:
	if typeof(v) != TYPE_DICTIONARY:
		return ""
	var parts := PackedStringArray()
	for ab: Variant in v:
		if str(ab) != "max":
			parts.append("%s %+d" % [ab, Coerce.to_int(v[ab], 0)])
	return ", ".join(parts)


## "Mira reaches level 6 (Wizard 6): +6 HP (fixed); Spellbook Counterspell, Haste".
static func summary_line(model: CharacterModel, after: CharacterModel, the_plan: Dictionary, hp: Dictionary, picks: Dictionary,
		char_name: String) -> String:
	var db := model.db
	var parts := PackedStringArray()
	var gain := after.hp_max() - model.hp_max() if model.total_level() > 0 else after.hp_max()
	var how: String = {"fixed": "fixed", "roll": "rolled %s" % hp.get("die", ""), "manual": "rolled %s" % hp.get("die", ""),
		"max": "maximum"}.get(str(hp.get("method", "fixed")), "")
	parts.append("%+d HP (%s)" % [gain, how])
	var cid := str(the_plan.get("class", ""))
	var sub := str(the_plan.get("subclass", ""))
	if sub != "" and model.subclass_of(cid) == "":
		parts.append(str(db.subclass_record(sub).get("name", sub)))
	parts.append_array(pick_lines(db, picks))
	return "%s reaches level %d (%s %d): %s" % [char_name, int(the_plan.get("total_level", 1)), the_plan.get("class_name", cid),
		int(the_plan.get("level", 1)), "; ".join(parts)]


## The plan's warnings, the picks' (LevelUpPlan.validate), required choices left empty and a level the advancement does
## not allow yet.
static func warnings(model: CharacterModel, the_plan: Dictionary, picks: Dictionary, record: Dictionary) -> PackedStringArray:
	var db := model.db
	var warn := PackedStringArray(the_plan.get("warnings", []))
	warn.append_array(LevelUpPlan.validate(model, the_plan, picks))
	for c: Dictionary in the_plan.get("choices", []):
		var t := str(c.get("type", ""))
		var v: Variant = picks.get(str(c.get("key", t)))
		var empty: bool = v == null or (typeof(v) == TYPE_STRING and str(v) == "") or (typeof(v) == TYPE_ARRAY and (v as Array).is_empty())
		if (t in LevelUpChoices.SINGLE_TYPES or t in MULTI_PICKS) and empty:
			warn.append("%s: nothing chosen" % LevelUpChoices.title_of(db, c).get_slice(" — ", 0))
	if Advancement.levels_available(record, model) <= 0:
		warn.append("no level is available by XP or milestones")
	return warn


## The display name of an id of any kind (feat, spell, subclass, feature option, skill).
static func name_of(db: RulesDB, id: String) -> String:
	for rec: Dictionary in [db.feat(id), db.spell(id), db.subclass_record(id), db.feature(id)]:
		if rec.has("name"):
			return str(rec["name"])
	var skill := db.skill_name(id)
	return skill if skill != id else LevelUp.pretty(id)


static func dice_text(pool: Dictionary) -> String:
	var parts := PackedStringArray()
	for d: String in pool:
		parts.append("%d%s" % [int(pool[d]), d])
	return " + ".join(parts) if not parts.is_empty() else "—"


static func slots_text(slots: PackedInt32Array) -> String:
	var parts := PackedStringArray()
	for i in 9:
		if slots[i] > 0:
			parts.append(str(slots[i]))
	return "/".join(parts) if not parts.is_empty() else "—"
