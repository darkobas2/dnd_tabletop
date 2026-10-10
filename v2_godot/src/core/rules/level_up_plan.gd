class_name LevelUpPlan
extends RefCounted

## What the next level brings per class and edition; rule problems are warnings the DM can override.


## Every class the character could take next: [{class, name, level, new_class, ok, warnings}].
static func options(model: CharacterModel) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var levels := model.class_levels()
	for cid in model.db.class_ids():
		var lv := int(levels.get(cid, 0)) + 1
		var warnings := PackedStringArray()
		if lv == 1 and model.total_level() > 0:
			var pre := prerequisites(model, cid)
			if not pre["ok"]:
				warnings.append(_prereq_text(pre))
		if model.total_level() >= model.db.max_level():
			warnings.append("already at the highest level")
		out.append({"class": cid, "name": str(model.db.class_record(cid).get("name", cid)), "level": lv,
			"new_class": lv == 1, "ok": warnings.is_empty(), "warnings": warnings})
	return out


## Multiclassing needs 13 in the primary abilities of the new class and of every class the character already has
## (Fighter: Strength or Dexterity). {ok, missing: {class: {ability: min}}}.
static func prerequisites(model: CharacterModel, class_id: String) -> Dictionary:
	var missing := {}
	var ids := model.class_ids()
	if not class_id in ids:
		ids.append(class_id)
	var scores := model.ability_scores()
	for cid in ids:
		var mc: Dictionary = model.db.class_record(cid).get("multiclass", {})
		var mins: Dictionary = mc.get("min", {})
		if mins.is_empty():
			continue
		var unmet := {}
		for ab: String in mins:
			if int(scores.get(ab, 10)) < int(mins[ab]):
				unmet[ab] = int(mins[ab])
		var any := Coerce.to_bool(mc.get("any"), false)
		if (any and unmet.size() == mins.size()) or (not any and not unmet.is_empty()):
			missing[cid] = unmet
	return {"ok": missing.is_empty(), "missing": missing}


## Everything that changes when the character gains a level in [param class_id]. [param subclass]: the subclass being
## picked at this level, whose features, choices and spells of the level are then included.
static func plan(model: CharacterModel, class_id: String, subclass: String = "") -> Dictionary:
	var db := model.db
	var cls := db.class_record(class_id)
	var before_levels := model.class_levels()
	var total := model.total_level()
	var lv := int(before_levels.get(class_id, 0)) + 1
	var warnings := PackedStringArray()
	var own_sub := model.subclass_of(class_id)
	var row := db.level_row(class_id, lv)
	var picks_sub := (row.get("choices", []) as Array).any(func(c: Variant) -> bool:
		return typeof(c) == TYPE_DICTIONARY and str((c as Dictionary).get("type", "")) == "subclass")
	var sub := own_sub
	if sub == "" and picks_sub and str(db.subclass_record(subclass).get("class", "")) == class_id:
		sub = subclass
	var out := {"class": class_id, "class_name": str(cls.get("name", class_id)), "level": lv,
		"total_level": total + 1, "new_class": lv == 1, "subclass": sub}
	if cls.is_empty():
		warnings.append("unknown class %s" % class_id)
		out["warnings"] = warnings
		return out
	if total >= db.max_level() or lv > db.max_level():
		warnings.append("already at the highest level")
	if lv == 1 and total > 0:
		var pre := prerequisites(model, class_id)
		var mc: Dictionary = cls.get("multiclass", {})
		out["multiclass"] = {"ok": pre["ok"], "missing": pre["missing"],
			"proficiencies": {"armor": mc.get("armor", []), "weapons": mc.get("weapons", []),
				"tools": mc.get("tools", []), "skills": Coerce.to_int(mc.get("skills"), 0)}}
		if not pre["ok"]:
			warnings.append(_prereq_text(pre))
	var after := CharacterModel.new(apply(model.data, class_id, {"method": "fixed"},
		{"subclass": sub} if own_sub == "" and sub != "" else {}), db)
	var die := Coerce.to_int(cls.get("hit_die"), 8)
	var con := model.ability_mod("CON")
	var first := total == 0
	# An entered max HP rises by the level's hit points as the rules count them (LevelUp.take).
	var after_max := model.hp_max() + after.rules_hp_max() - model.rules_hp_max() if not first else after.hp_max()
	out["hp"] = {"die": die, "con_mod": con, "first_level": first, "fixed": db.hit_die_fixed(die),
		"roll": "1d%d" % die, "gain_fixed": maxi(1, (die if first else db.hit_die_fixed(die)) + con),
		"hp_max_before": model.hp_max() if total > 0 else 0, "hp_max_after_fixed": after_max,
		"entered": model.is_hp_max_entered()}
	out["proficiency_bonus"] = {"before": model.proficiency_bonus(), "after": after.proficiency_bonus()}
	var features: Array = (row.get("features", []) as Array).duplicate()
	var sub_row := db.subclass_level_row(sub, lv)
	features.append_array(sub_row.get("features", []))
	out["features"] = features
	out["choices"] = _keyed(_choices(model, class_id, lv, row, sub, own_sub != ""))
	out["spells"] = _spell_changes(model, after, class_id)
	out["slots"] = {"before": Array(model.spell_slots()), "after": Array(after.spell_slots())}
	out["pact"] = {"before": model.pact_slots(), "after": after.pact_slots()}
	out["resources"] = _resource_changes(model.resources(), after.resources())
	out["hit_dice"] = {"before": model.hit_dice(), "after": after.hit_dice()}
	out["warnings"] = warnings
	return out


## Soft checks of the DM's picks against the plan; returns warnings (never blocks).
static func validate(model: CharacterModel, the_plan: Dictionary, choices: Dictionary) -> PackedStringArray:
	var warnings := PackedStringArray()
	var db := model.db
	var cid := str(the_plan.get("class", ""))
	var types := {}
	for c: Dictionary in the_plan.get("choices", []):
		types[str(c.get("type", ""))] = true
	for c: Dictionary in the_plan.get("choices", []):
		var t := str(c.get("type", ""))
		var count := Coerce.to_int(c.get("count"), 1)
		match t:
			"subclass":
				var sid := str(choices.get("subclass", model.subclass_of(cid)))
				if sid == "":
					warnings.append("no subclass chosen")
				elif str(db.subclass_record(sid).get("class", "")) != cid:
					warnings.append("%s is not a %s subclass" % [sid, cid])
			"prepared":
				var prepared: Array = choices.get("prepared", []) if typeof(choices.get("prepared")) == TYPE_ARRAY else []
				if prepared.size() > count:
					warnings.append("prepared: %d chosen, %d allowed" % [prepared.size(), count])
				warnings.append_array(_spell_pick_warnings(db, prepared, c, cid, false))
				if str(c.get("from", "")) == "spellbook":
					warnings.append_array(_book_warnings(model, the_plan, choices, prepared, cid))
			"spell_swap", "cantrip_swap":
				var swap := _dict_of(choices.get(str(c.get("key", t))))
				if not swap.is_empty():
					var mine := _dict_of(_dict_of(model.data.get("spells")).get(cid))
					var from: Array = mine.get("cantrips" if t == "cantrip_swap" else "known", [])
					if not str(swap.get("out", "")) in from:
						warnings.append("%s is not a %s of the character" % [swap.get("out", ""),
							"cantrip" if t == "cantrip_swap" else "known spell"])
					warnings.append_array(_spell_pick_warnings(db, [swap.get("in", "")], c, cid, t == "cantrip_swap"))
			"skills", "expertise", "cantrips", "spells", "spellbook":
				var key := str(c.get("key", t))
				var picked: Array = choices.get(key, []) if typeof(choices.get(key)) == TYPE_ARRAY else []
				if picked.size() != count and not Coerce.to_bool(c.get("optional"), false):
					warnings.append("%s: %d chosen, %d expected" % [t, picked.size(), count])
				if t in ["cantrips", "spells", "spellbook"]:
					warnings.append_array(_spell_pick_warnings(db, picked, c, cid, t == "cantrips"))
				else:
					warnings.append_array(_option_warnings(model, the_plan, c, cid, picked, choices))
			"asi":
				var asi: Dictionary = choices.get("asi", {}) if typeof(choices.get("asi")) == TYPE_DICTIONARY else {}
				if asi.is_empty() and str(choices.get("feat", "")) == "":
					warnings.append("no ability score increase or feat chosen")
				warnings.append_array(_asi_warnings(model, asi))
				if str(choices.get("feat", "")) != "":
					warnings.append_array(_feat_warnings(model, the_plan, str(choices["feat"])))
					if not asi.is_empty():
						warnings.append("both an ability score increase and a feat chosen")
			"feat":
				# "the Ability Score Improvement feat or another feat of your choice for which you qualify"
				var fid := str(choices.get("feat", ""))
				var asi: Dictionary = choices.get("asi", {}) if typeof(choices.get("asi")) == TYPE_DICTIONARY else {}
				warnings.append_array(_feat_warnings(model, the_plan, fid))
				if fid == "ability-score-improvement":
					warnings.append_array(_asi_warnings(model, asi))
				elif not asi.is_empty():
					warnings.append("an ability score increase comes with the Ability Score Improvement feat only")
			_:
				var pick: Variant = choices.get(str(c.get("key", t)))
				var picked: Array = [pick] if typeof(pick) == TYPE_STRING and str(pick) != "" else (pick if typeof(pick) == TYPE_ARRAY else [])
				warnings.append_array(_option_warnings(model, the_plan, c, cid, picked, choices))
	if types.has("feat"):
		warnings.append_array(_increase_warnings(model, choices))
	warnings.append_array(_unoffered(the_plan, choices, types))
	return warnings


## A copy of [param record] with one more level in [param class_id]. [param hp] = {"method": "fixed"|"max"|
## "roll"|"manual", "die": n}. Picks keyed like the plan's choices (subclass, asi, feat, skills, expertise, cantrips,
## spells, spellbook, or a feature id) are applied; every pick is kept in the level-log entry.
static func apply(record: Dictionary, class_id: String, hp: Dictionary, choices: Dictionary = {},
		the_plan: Dictionary = {}) -> Dictionary:
	var r: Dictionary = record.duplicate(true)
	var classes: Array = r.get("classes", []) if typeof(r.get("classes")) == TYPE_ARRAY else []
	r["classes"] = classes
	var entries: Array = r.get("level_log", []) if typeof(r.get("level_log")) == TYPE_ARRAY else []
	if entries.is_empty():
		entries = _log_from_classes(classes)
	r["level_log"] = entries
	var entry_class: Dictionary = {}
	for c: Variant in classes:
		if typeof(c) == TYPE_DICTIONARY and str(c.get("id", "")) == class_id:
			entry_class = c
	if entry_class.is_empty():
		entry_class = {"id": class_id, "subclass": ""}
		classes.append(entry_class)
	var count := 0
	for e: Variant in entries:
		if typeof(e) == TYPE_DICTIONARY and str(e.get("class", "")) == class_id:
			count += 1
	entry_class["level"] = count + 1
	entries.append({"n": entries.size() + 1, "class": class_id, "hp": hp.duplicate(), "choices": choices.duplicate(true)})
	var lvl := entries.size()
	if str(choices.get("subclass", "")) != "":
		entry_class["subclass"] = str(choices["subclass"])
	var prof := _sub_dict(r, "proficiencies")
	_append_unique(prof, "skills", choices.get("skills"))
	_append_unique(prof, "expertise", choices.get("expertise"))
	var asi: Variant = choices.get("asi")
	if typeof(asi) == TYPE_DICTIONARY and not (asi as Dictionary).is_empty():
		var inc := {"level": lvl, "source": "feat:ability-score-improvement" if str(choices.get("feat", "")) != "" else "asi"}
		inc.merge(asi)
		var abilities := _sub_dict(r, "abilities")
		var incs: Array = abilities.get("increases", []) if typeof(abilities.get("increases")) == TYPE_ARRAY else []
		incs.append(inc)
		abilities["increases"] = incs
	if str(choices.get("feat", "")) != "":
		var feats: Array = r.get("feats", []) if typeof(r.get("feats")) == TYPE_ARRAY else []
		feats.append(str(choices["feat"]))
		r["feats"] = feats
	var feat_inc: Variant = choices.get("feat_increase")
	if typeof(feat_inc) == TYPE_DICTIONARY and not (feat_inc as Dictionary).is_empty():
		# A feat's own +1 ("to a maximum of 30" for Epic Boons).
		var finc := {"level": lvl, "source": "feat:%s" % choices.get("feat", "")}
		finc.merge(feat_inc)
		var ab_dict := _sub_dict(r, "abilities")
		var list_inc: Array = ab_dict.get("increases", []) if typeof(ab_dict.get("increases")) == TYPE_ARRAY else []
		list_inc.append(finc)
		ab_dict["increases"] = list_inc
	_append_unique(prof, "languages", choices.get("languages"))
	var spells := _sub_dict(r, "spells")
	var mine: Dictionary = spells.get(class_id, {}) if typeof(spells.get(class_id)) == TYPE_DICTIONARY else {}
	for key: String in ["cantrips", "spells", "spellbook"]:
		_append_unique(mine, "known" if key == "spells" else key, choices.get(key))
	if typeof(choices.get("prepared")) == TYPE_ARRAY:
		mine["prepared"] = (choices["prepared"] as Array).duplicate()
	_swap(mine, "known", choices.get("spell_swap"))
	_swap(mine, "cantrips", choices.get("cantrip_swap"))
	if typeof(choices.get("mystic_arcanum")) == TYPE_STRING and str(choices["mystic_arcanum"]) != "":
		_append_unique(mine, "arcanum", [str(choices["mystic_arcanum"])])
	# Feature picks (Bonus Proficiencies, Magical Discoveries, Evocation Savant) go where their choice says.
	for c: Variant in the_plan.get("choices", []):
		var key := str((c as Dictionary).get("key", "")) if typeof(c) == TYPE_DICTIONARY else ""
		if key == "" or key == str(c.get("type", "")) or not choices.has(key):
			continue
		match str(c.get("type", "")):
			"skills", "expertise", "languages":
				_append_unique(prof, str(c["type"]), choices[key])
			"cantrips":
				_append_unique(mine, "cantrips", choices[key])
			"spells", "spellbook":
				_append_unique(mine, str(c.get("into", "spellbook" if c["type"] == "spellbook" else "extra")), choices[key])
	if not mine.is_empty():
		spells[class_id] = mine
	return r


## Each choice gets a "key" for its picks: its feature id, else its type.
static func _keyed(choices: Array) -> Array:
	var seen := {}
	for c: Dictionary in choices:
		var key := str(c.get("feature", c.get("type", "")))
		if seen.has(key):
			key = "%s-%d" % [key, int(seen[key]) + 1]
		seen[key] = int(seen.get(key, 0)) + 1
		c["key"] = key
	return choices


## [param has_sub]: the class already has its subclass (no subclass choice).
static func _choices(model: CharacterModel, class_id: String, lv: int, row: Dictionary, sub: String, has_sub: bool) -> Array:
	var db := model.db
	var cls := db.class_record(class_id)
	var out: Array = []
	if model.total_level() == 0:
		var sk: Dictionary = cls.get("skills", {})
		if not sk.is_empty():
			out.append({"type": "skills", "count": Coerce.to_int(sk.get("choose"), 2), "from": sk.get("from", [])})
	elif lv == 1:
		var mc: Dictionary = cls.get("multiclass", {})
		if Coerce.to_int(mc.get("skills"), 0) > 0:
			out.append({"type": "skills", "count": Coerce.to_int(mc.get("skills"), 1),
				"from": (cls.get("skills", {}) as Dictionary).get("from", []) if str(mc.get("skills_from", "")) == "class" else "any"})
	for c: Variant in row.get("choices", []):
		if typeof(c) != TYPE_DICTIONARY:
			continue
		if str(c.get("type", "")) == "subclass" and has_sub:
			continue
		out.append((c as Dictionary).duplicate(true))
	var sub_choices: Dictionary = db.subclass_record(sub).get("choices", {})
	for c: Variant in sub_choices.get(str(lv), []):
		out.append((c as Dictionary).duplicate(true))
	var casting := Spellcasting.casting(db, class_id)
	if casting.is_empty() or not Spellcasting.casts_at(db, class_id, lv):
		return out
	var mod := model.ability_mod(str(casting.get("ability", "INT")))
	var was_casting := lv > 1 and Spellcasting.casts_at(db, class_id, lv - 1)
	var c_new := Spellcasting.cantrips(db, class_id, lv) - (Spellcasting.cantrips(db, class_id, lv - 1) if lv > 1 else 0)
	if c_new > 0:
		out.append({"type": "cantrips", "count": c_new, "list": class_id})
	var prepare := str(casting.get("prepare", ""))
	var max_lvl := Spellcasting.max_spell_level(db, class_id, lv)
	var lists := Spellcasting.spell_lists(db, class_id, lv)
	if prepare in ["known", "long_rest_one"]:
		var before := Spellcasting.prepared_limit(db, class_id, lv - 1, mod) if was_casting else 0
		var gained := Spellcasting.prepared_limit(db, class_id, lv, mod) - before
		# Spells the level's own choices add to the known ones are part of that growth (2014 Magical Secrets).
		for c: Dictionary in out:
			if str(c.get("type", "")) == "spells" and str(c.get("into", "")) == "known":
				gained -= Coerce.to_int(c.get("count"), 0)
		if gained > 0:
			out.append(_with_lists({"type": "spells", "count": gained, "max_level": max_lvl}, class_id, lists))
		if prepare == "known" and was_casting:
			out.append(_with_lists({"type": "spell_swap", "count": 1, "optional": true, "max_level": max_lvl}, class_id, lists))
	if prepare == "spellbook":
		var book_new := Spellcasting.spellbook_size(db, class_id, lv) - Spellcasting.spellbook_size(db, class_id, lv - 1)
		out.append({"type": "spellbook", "count": book_new, "list": class_id, "max_level": max_lvl})
	if was_casting:
		out.append_array(_fill_choices(model, class_id, lv - 1, prepare, mod))
	if prepare in ["long_rest_all", "spellbook"] and Spellcasting.prepared_limit(db, class_id, lv, mod) > 0:
		# Optional: the prepared list can also change after any Long Rest.
		var prep := _with_lists({"type": "prepared", "count": Spellcasting.prepared_limit(db, class_id, lv, mod), "optional": true,
			"max_level": max_lvl}, class_id, lists)
		if prepare == "spellbook":
			prep["from"] = "spellbook"
		out.append(prep)
	if str(casting.get("cantrip_swap", "")) == "level_up" and lv > 1 and Spellcasting.cantrips(db, class_id, lv - 1) > 0:
		out.append({"type": "cantrip_swap", "count": 1, "optional": true, "list": class_id})
	return out


## Optional picks for spells the character had before this level but the record does not list (an adopted character,
## one made at a higher level): cantrips, known spells and spellbook spells up to the table's counts at [param level].
static func _fill_choices(model: CharacterModel, class_id: String, level: int, prepare: String, mod: int) -> Array:
	var db := model.db
	var mine := _dict_of(_dict_of(model.data.get("spells")).get(class_id))
	var top := Spellcasting.max_spell_level(db, class_id, level)
	var lists := Spellcasting.spell_lists(db, class_id, level)
	var out: Array = []
	var cantrips := Spellcasting.cantrips(db, class_id, level) - _count(mine, "cantrips")
	if cantrips > 0:
		out.append({"type": "cantrips", "count": cantrips, "list": class_id, "fill": true, "optional": true})
	if prepare in ["known", "long_rest_one"]:
		var known := Spellcasting.prepared_limit(db, class_id, level, mod) - _count(mine, "known")
		if known > 0:
			out.append(_with_lists({"type": "spells", "count": known, "max_level": top, "into": "known", "fill": true,
				"optional": true}, class_id, lists))
	if prepare == "spellbook":
		var book := Spellcasting.spellbook_size(db, class_id, level) - _count(mine, "spellbook")
		if book > 0:
			out.append({"type": "spellbook", "count": book, "list": class_id, "max_level": top, "fill": true, "optional": true})
	return out


## "list": the class, or "lists" when the class may pick from others too.
static func _with_lists(choice: Dictionary, class_id: String, lists: PackedStringArray) -> Dictionary:
	if lists.size() > 1 or (lists.size() == 1 and lists[0] != class_id):
		choice["lists"] = Array(lists)
	else:
		choice["list"] = class_id
	return choice


static func _spell_changes(model: CharacterModel, after: CharacterModel, class_id: String) -> Dictionary:
	var before := {}
	for sc in model.spellcasting():
		if sc["class"] == class_id:
			before = sc
	var now := {}
	for sc in after.spellcasting():
		if sc["class"] == class_id:
			now = sc
	if now.is_empty():
		return {}
	var out := {}
	for key: String in ["cantrips", "prepared", "max_spell_level", "spellbook", "save_dc", "attack"]:
		out[key] = {"before": int(before.get(key, 0)), "after": int(now.get(key, 0))}
	out["prepared_kind"] = now["prepared_kind"]
	var added := PackedStringArray()
	for s in now["always_prepared"]:
		if not s in before.get("always_prepared", PackedStringArray()):
			added.append(s)
	out["always_prepared_new"] = added
	return out


static func _resource_changes(before: Array[Dictionary], after: Array[Dictionary]) -> Array:
	var old := {}
	for r in before:
		old[r["id"]] = r
	var out: Array = []
	for r in after:
		var prev: Dictionary = old.get(r["id"], {})
		if prev.is_empty() or int(prev["max"]) != int(r["max"]) or str(prev["recharge"]) != str(r["recharge"]):
			out.append({"id": r["id"], "name": r["name"], "before": int(prev.get("max", 0)), "after": int(r["max"]),
				"recharge": r["recharge"]})
	return out


static func _spell_pick_warnings(db: RulesDB, picked: Array, choice: Dictionary, class_id: String,
		cantrips: bool) -> PackedStringArray:
	var w := PackedStringArray()
	var max_lvl := 0 if cantrips else Coerce.to_int(choice.get("max_level"), 9)
	var lists: Variant = choice.get("lists", [str(choice.get("list", class_id))])
	for s: Variant in picked:
		var sp := db.spell(str(s))
		if sp.is_empty():
			w.append("unknown spell %s" % s)
			continue
		var on_list := typeof(lists) == TYPE_STRING and str(lists) == "any"
		for l: Variant in (lists if typeof(lists) == TYPE_ARRAY else []):
			on_list = on_list or str(l) in sp.get("classes", [])
		var lvl := int(sp.get("level", 0))
		if not on_list:
			w.append("%s is not on the %s spell list" % [sp.get("name", s), lists])
		elif cantrips != (lvl == 0) or lvl > max_lvl:
			w.append("%s has the wrong level" % sp.get("name", s))
		elif choice.has("school") and str(sp.get("school", "")) != str(choice["school"]):
			w.append("%s is not %s" % [sp.get("name", s), choice["school"]])
	return w


static func _feat_warnings(model: CharacterModel, the_plan: Dictionary, fid: String) -> PackedStringArray:
	var w := PackedStringArray()
	var f := model.db.feat(fid)
	if f.is_empty():
		w.append("no feat chosen" if fid == "" else "unknown feat %s" % fid)
		return w
	if Coerce.to_int(f.get("min_level"), 1) > Coerce.to_int(the_plan.get("total_level"), 1):
		w.append("%s needs level %s" % [f.get("name", fid), f.get("min_level")])
	if fid in model.feat_ids() and not Coerce.to_bool(f.get("repeatable"), false):
		w.append("%s is taken already" % f.get("name", fid))
	var mins: Dictionary = f.get("min_scores", {}) if typeof(f.get("min_scores")) == TYPE_DICTIONARY else {}
	for ab: String in mins:
		if model.ability_score(ab) < int(mins[ab]):
			w.append("%s needs %s %d" % [f.get("name", fid), ab, mins[ab]])
	return w


static func _asi_warnings(model: CharacterModel, asi: Dictionary) -> PackedStringArray:
	var w := PackedStringArray()
	var total := 0
	var scores := model.ability_scores()
	for ab: String in asi:
		var n := Coerce.to_int(asi[ab], 0)
		total += n
		if not ab in CharacterModel.ABILITIES or n < 1 or n > 2:
			w.append("invalid increase %s %s" % [ab, asi[ab]])
		elif int(scores.get(ab, 10)) + n > 20:
			w.append("%s would go above 20" % ab)
	if not asi.is_empty() and total != 2:
		w.append("ability increases add up to %d, not 2" % total)
	return w


## A feat's own +1: one ability the chosen feat raises, by 1, up to the feat's maximum.
static func _increase_warnings(model: CharacterModel, choices: Dictionary) -> PackedStringArray:
	var w := PackedStringArray()
	var inc := _dict_of(choices.get("feat_increase"))
	var fid := str(choices.get("feat", ""))
	var f := model.db.feat(fid)
	var name := str(f.get("name", fid if fid != "" else "No feat"))
	var grow := LevelUp.feat_increase(f)
	if inc.is_empty():
		if not grow.is_empty():
			w.append("%s: the ability its +1 raises is not chosen" % name)
		return w
	var abilities := inc.keys().filter(func(k: Variant) -> bool: return str(k) != "max")
	var parts := PackedStringArray()
	for ab: Variant in abilities:
		parts.append("%s %+d" % [ab, Coerce.to_int(inc[ab], 0)])
	if grow.is_empty():
		w.append("%s gives no ability score increase (%s)" % [name, ", ".join(parts)])
	elif abilities.size() != 1 or not str(abilities[0]) in grow["abilities"] or Coerce.to_int(inc[abilities[0]], 0) != 1 \
			or Coerce.to_int(inc.get("max"), 20) != int(grow["max"]):
		var which := "one ability" if (grow["abilities"] as PackedStringArray).size() == 6 else " or ".join(grow["abilities"])
		w.append("%s raises %s by 1 up to %d, not %s" % [name, which, int(grow["max"]), ", ".join(parts)])
	elif model.ability_score(str(abilities[0])) + 1 > int(grow["max"]):
		w.append("%s would go above %d" % [abilities[0], int(grow["max"])])
	return w


## Spells newly prepared from a spellbook must be in it, or among this level's new spellbook spells.
static func _book_warnings(model: CharacterModel, the_plan: Dictionary, choices: Dictionary, prepared: Array,
		class_id: String) -> PackedStringArray:
	var w := PackedStringArray()
	var mine := _dict_of(_dict_of(model.data.get("spells")).get(class_id))
	var book: Array = (mine["spellbook"] as Array).duplicate() if typeof(mine.get("spellbook")) == TYPE_ARRAY else []
	var had: Array = mine["prepared"] if typeof(mine.get("prepared")) == TYPE_ARRAY else []
	for c: Dictionary in the_plan.get("choices", []):
		var picks: Variant = choices.get(str(c.get("key", "")))
		if str(c.get("type", "")) == "spellbook" and typeof(picks) == TYPE_ARRAY:
			book.append_array(picks)
	for s: Variant in prepared:
		if not s in book and not s in had:
			w.append("%s is not in the spellbook" % model.db.spell(str(s)).get("name", s))
	return w


## Picks of a list choice (skills, Expertise, a fighting style, invocations, Mystic Arcanum, …) that are none of its
## options; Expertise may take a skill this level adds.
static func _option_warnings(model: CharacterModel, the_plan: Dictionary, c: Dictionary, class_id: String, picked: Array,
		choices: Dictionary) -> PackedStringArray:
	var w := PackedStringArray()
	if picked.is_empty():
		return w
	var ok := {}
	for o in LevelUp.options(model, c, class_id):
		ok[str(o["id"])] = true
	var expertise := str(c.get("type", "")) == "expertise" and typeof(c.get("from")) != TYPE_ARRAY
	if ok.is_empty() and not expertise:
		return w
	if expertise:
		for other: Dictionary in the_plan.get("choices", []):
			var more: Variant = choices.get(str(other.get("key", "")))
			if str(other.get("type", "")) == "skills" and typeof(more) == TYPE_ARRAY:
				for s: Variant in more:
					ok[str(s)] = true
	var db := model.db
	var title := str(db.feature(str(c.get("feature", ""))).get("name", LevelUp.pretty(str(c.get("type", "")))))
	for p: Variant in picked:
		if not ok.has(str(p)):
			w.append("%s: %s is not one of its options" % [title, _name_of(db, str(p))])
	return w


## Picks under a key that is no choice of the plan (an ASI or a feat only where the level offers one, a feat's +1 only
## with a feat).
static func _unoffered(the_plan: Dictionary, choices: Dictionary, types: Dictionary) -> PackedStringArray:
	var w := PackedStringArray()
	var keys := {}
	for c: Dictionary in the_plan.get("choices", []):
		keys[str(c.get("key", c.get("type", "")))] = true
	if types.has("asi") or types.has("feat"):
		keys["asi"] = true
		keys["feat"] = true
	if types.has("feat"):
		keys["feat_increase"] = true
	for k: Variant in choices:
		var v: Variant = choices[k]
		var empty: bool = v == null or (typeof(v) == TYPE_STRING and str(v) == "") or (typeof(v) == TYPE_ARRAY and (v as Array).is_empty()) \
			or (typeof(v) == TYPE_DICTIONARY and (v as Dictionary).is_empty())
		if not keys.has(str(k)) and not empty:
			var label: String = {"asi": "An ability score increase", "feat": "A feat", "feat_increase": "A feat's ability increase"}.get(
				str(k), LevelUp.pretty(str(k)))
			w.append("%s is no choice at this level" % label)
	return w


static func _name_of(db: RulesDB, id: String) -> String:
	for rec: Dictionary in [db.spell(id), db.feat(id), db.feature(id)]:
		if rec.has("name"):
			return str(rec["name"])
	var skill := db.skill_name(id)
	return skill if skill != id else LevelUp.pretty(id)


static func _prereq_text(pre: Dictionary) -> String:
	var parts := PackedStringArray()
	var missing: Dictionary = pre["missing"]
	for cid: String in missing:
		var need := PackedStringArray()
		for ab: String in missing[cid]:
			need.append("%s %d" % [ab, missing[cid][ab]])
		parts.append("%s needs %s" % [cid, " and ".join(need)])
	return "multiclass prerequisites not met: " + "; ".join(parts)


## A level log for records that only list classes[].level (adopted characters).
static func _log_from_classes(classes: Array) -> Array:
	var out: Array = []
	for c: Variant in classes:
		if typeof(c) != TYPE_DICTIONARY:
			continue
		for _i in Coerce.to_int(c.get("level"), 0):
			out.append({"n": out.size() + 1, "class": str(c.get("id", "")), "hp": {"method": "fixed"}, "choices": {}})
	return out


## A swap pick {out, in}: the old spell leaves [param key], the new one takes its place.
static func _swap(into: Dictionary, key: String, pick: Variant) -> void:
	if typeof(pick) != TYPE_DICTIONARY or str((pick as Dictionary).get("in", "")) == "":
		return
	var list: Array = into.get(key, []) if typeof(into.get(key)) == TYPE_ARRAY else []
	var at := list.find(str(pick.get("out", "")))
	if at >= 0:
		list[at] = str(pick["in"])
	elif not str(pick["in"]) in list:
		list.append(str(pick["in"]))
	into[key] = list


static func _dict_of(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}


static func _count(lists: Dictionary, key: String) -> int:
	return (lists[key] as Array).size() if typeof(lists.get(key)) == TYPE_ARRAY else 0


static func _sub_dict(r: Dictionary, key: String) -> Dictionary:
	if typeof(r.get(key)) != TYPE_DICTIONARY:
		r[key] = {}
	return r[key]


static func _append_unique(into: Dictionary, key: String, values: Variant) -> void:
	if typeof(values) != TYPE_ARRAY or (values as Array).is_empty():
		return
	var list: Array = into.get(key, []) if typeof(into.get(key)) == TYPE_ARRAY else []
	for v: Variant in values:
		if not v in list:
			list.append(v)
	into[key] = list
