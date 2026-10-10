class_name LevelUp
extends RefCounted

## Taking a level with the DM's picks and undoing it. What a level changes is kept in the record ("level_undo", the last
## few levels), the current HP rise with the maximum, and every pick is written into the level log. Also the options each
## kind of choice offers (subclasses, fighting styles, invocations, metamagic, feats, languages, weapon masteries, …).

const UNDO_KEY := "level_undo"
const MAX_UNDO := 5
## The record keys a level changes (restored by an undo).
const SNAPSHOT_KEYS: PackedStringArray = ["classes", "level_log", "abilities", "proficiencies", "feats", "spells"]
const LANGUAGES: PackedStringArray = ["Common", "Common Sign Language", "Draconic", "Dwarvish", "Elvish", "Giant", "Gnomish",
	"Goblin", "Halfling", "Orc", "Abyssal", "Celestial", "Deep Speech", "Druidic", "Infernal", "Primordial", "Sylvan",
	"Thieves' Cant", "Undercommon"]
## SRD 5.2.1 weapons and their mastery property.
const WEAPON_MASTERIES := {"Club": "Slow", "Dagger": "Nick", "Greatclub": "Push", "Handaxe": "Vex", "Javelin": "Slow",
	"Light Hammer": "Nick", "Mace": "Sap", "Quarterstaff": "Topple", "Sickle": "Nick", "Spear": "Sap", "Dart": "Vex",
	"Light Crossbow": "Slow", "Shortbow": "Vex", "Sling": "Slow", "Battleaxe": "Topple", "Flail": "Sap", "Glaive": "Graze",
	"Greataxe": "Cleave", "Greatsword": "Graze", "Halberd": "Cleave", "Lance": "Topple", "Longsword": "Sap", "Maul": "Topple",
	"Morningstar": "Sap", "Pike": "Push", "Rapier": "Vex", "Scimitar": "Nick", "Shortsword": "Vex", "Trident": "Topple",
	"Warhammer": "Push", "War Pick": "Sap", "Whip": "Slow", "Blowgun": "Vex", "Hand Crossbow": "Vex", "Heavy Crossbow": "Push",
	"Longbow": "Slow", "Musket": "Slow", "Pistol": "Vex"}
const FAVORED_ENEMIES: PackedStringArray = ["Aberrations", "Beasts", "Celestials", "Constructs", "Dragons", "Elementals",
	"Fey", "Fiends", "Giants", "Monstrosities", "Oozes", "Plants", "Undead", "Two humanoid races"]
const ABILITY_WORDS := {"Strength": "STR", "Dexterity": "DEX", "Constitution": "CON", "Intelligence": "INT",
	"Wisdom": "WIS", "Charisma": "CHA"}
## Tools an Expertise choice may take besides skills (its "tools"; 2014 Rogue: thieves' tools).
const TOOLS := {"thieves-tools": "Thieves' Tools"}


## [param rec] with one more level as [param the_plan] describes it (LevelUpPlan.plan): [param hp] {method: fixed | roll |
## manual | max, die}, [param picks] keyed like the plan's choices. The level's hit points (as the rules count them) raise an
## entered max HP too; the current HP rise by the gain (a creature at 0 HP stays there) and an undo entry is kept. A record
## at the highest level comes back unchanged: there is no rules table beyond it.
static func take(rec: Dictionary, the_plan: Dictionary, hp: Dictionary, picks: Dictionary, db: RulesDB = null) -> Dictionary:
	var rules := db if db != null else RulesDB.load_ruleset(Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET))
	var before := CharacterModel.new(rec, rules)
	if at_max_level(before):
		return rec.duplicate(true)
	var snap := {}
	for k in SNAPSHOT_KEYS:
		snap[k] = Coerce.deep_copy(rec.get(k)) if rec.has(k) else null
	var cid := str(the_plan.get("class", ""))
	var clean := {}
	for k: Variant in picks:
		var v: Variant = picks[k]
		if v == null or (typeof(v) == TYPE_ARRAY and (v as Array).is_empty()) or (typeof(v) == TYPE_STRING and str(v) == "") \
				or (typeof(v) == TYPE_DICTIONARY and (v as Dictionary).is_empty()):
			continue
		clean[str(k)] = Coerce.deep_copy(v)
	var out := LevelUpPlan.apply(rec, cid, hp, clean, the_plan)
	# 2024: a Fighting Style is a feat.
	for c: Variant in the_plan.get("choices", []):
		if typeof(c) == TYPE_DICTIONARY and str(c.get("type", "")) == "fighting_style":
			var fid := Coerce.to_str(clean.get(str(c.get("key", "fighting_style"))), "")
			if fid != "" and not rules.feat(fid).is_empty():
				var feats: Array = out.get("feats", []) if typeof(out.get("feats")) == TYPE_ARRAY else []
				if not fid in feats:
					feats.append(fid)
				out["feats"] = feats
	var entries: Array = out["level_log"]
	(entries[-1] as Dictionary)["at"] = CharacterStore.now_iso()
	var after := CharacterModel.new(out, rules)
	var gain := after.rules_hp_max() - before.rules_hp_max() if before.total_level() > 0 else 0
	var entered_gain := 0
	if before.total_level() > 0 and after.is_hp_max_entered():
		var over: Dictionary = out["overrides"]
		over["hp_max"] = maxi(1, Coerce.to_int(over["hp_max"], 1) + gain)
		entered_gain = gain
		after.refresh()
	var st: Dictionary = out.get("state", {}) if typeof(out.get("state")) == TYPE_DICTIONARY else {}
	var now := Coerce.to_int(st.get("hp"), before.effective_hp_max())
	if before.total_level() == 0:
		st["hp"] = after.effective_hp_max()
	elif now > 0:
		st["hp"] = clampi(now + gain, 1, after.effective_hp_max())
	out["state"] = st
	var stack: Array = rec.get(UNDO_KEY, []) if typeof(rec.get(UNDO_KEY)) == TYPE_ARRAY else []
	stack = stack.duplicate(true)
	var entry := {"level": after.total_level(), "class": cid, "hp_gain": gain, "at": CharacterStore.now_iso(), "before": snap}
	if entered_gain != 0:
		entry["hp_max_entered"] = entered_gain
	stack.append(entry)
	out[UNDO_KEY] = stack.slice(maxi(0, stack.size() - MAX_UNDO))
	return out


static func can_undo(rec: Dictionary) -> bool:
	return not last(rec).is_empty()


static func at_max_level(model: CharacterModel) -> bool:
	return model.total_level() >= model.db.max_level()


## The newest undo entry: {level, class, hp_gain, hp_max_entered (what the entered max HP rose by), at, before} ({} when
## none).
static func last(rec: Dictionary) -> Dictionary:
	var stack: Variant = rec.get(UNDO_KEY)
	if typeof(stack) != TYPE_ARRAY or (stack as Array).is_empty() or typeof(stack[-1]) != TYPE_DICTIONARY:
		return {}
	return stack[-1]


## [param rec] as it was before its last level: the class, picks, scores, proficiencies, feats and spells come back, the
## HP gained is taken off again (never below 1 for a creature that is up), spent slots, dice and uses fit the new maximums.
static func undo(rec: Dictionary, db: RulesDB = null) -> Dictionary:
	var entry := last(rec)
	if entry.is_empty():
		return rec.duplicate(true)
	var out := rec.duplicate(true)
	var before: Dictionary = entry.get("before", {}) if typeof(entry.get("before")) == TYPE_DICTIONARY else {}
	for k in SNAPSHOT_KEYS:
		if before.get(k) == null:
			out.erase(k)
		else:
			out[k] = Coerce.deep_copy(before[k])
	var undo_list: Array = (out[UNDO_KEY] as Array).duplicate(true)
	undo_list.pop_back()
	if undo_list.is_empty():
		out.erase(UNDO_KEY)
	else:
		out[UNDO_KEY] = undo_list
	var over: Dictionary = out["overrides"] if typeof(out.get("overrides")) == TYPE_DICTIONARY else {}
	var entered := Coerce.to_int(entry.get("hp_max_entered"), 0)
	if entered != 0 and Coerce.to_num(over.get("hp_max")) != null:
		over["hp_max"] = maxi(1, Coerce.to_int(over["hp_max"], 1) - entered)
	var rules := db if db != null else RulesDB.load_ruleset(Coerce.to_str(out.get("ruleset"), RulesDB.DEFAULT_RULESET))
	var m := CharacterModel.new(out, rules)
	var st: Dictionary = out.get("state", {}) if typeof(out.get("state")) == TYPE_DICTIONARY else {}
	var hp := Coerce.to_int(st.get("hp"), m.effective_hp_max())
	st["hp"] = clampi(hp - Coerce.to_int(entry.get("hp_gain"), 0), 1 if hp > 0 else 0, m.effective_hp_max()) if hp > 0 else 0
	var slots := m.spell_slots()
	var used := CharacterEdits.nine(st.get("slots_used"))
	for i in 9:
		used[i] = mini(int(used[i]), slots[i])
	st["slots_used"] = used
	st["pact_used"] = mini(Coerce.to_int(st.get("pact_used"), 0), int(m.pact_slots()["count"]))
	var pool := m.hit_dice()
	var dice: Dictionary = st.get("hit_dice_used", {}) if typeof(st.get("hit_dice_used")) == TYPE_DICTIONARY else {}
	var dice_out := {}
	for die: String in dice:
		if pool.has(die):
			dice_out[die] = mini(Coerce.to_int(dice[die], 0), int(pool[die]))
	st["hit_dice_used"] = dice_out
	var res_used: Dictionary = st.get("resources_used", {}) if typeof(st.get("resources_used")) == TYPE_DICTIONARY else {}
	var res_out := {}
	for r in m.resources():
		if res_used.has(r["id"]):
			res_out[r["id"]] = mini(Coerce.to_int(res_used[r["id"]], 0), int(r["max"])) if int(r["max"]) >= 0 else Coerce.to_int(res_used[r["id"]], 0)
	st["resources_used"] = res_out
	out["state"] = st
	return out


## What the DM may pick for [param choice] (a LevelUpPlan choice): [{id, name, text, note}] — note is a warning (an
## invocation's level prerequisite). Spell choices are picked from spell lists instead (SpellMath, the wizard's Spells step).
static func options(model: CharacterModel, choice: Dictionary, class_id: String) -> Array[Dictionary]:
	var db := model.db
	var out: Array[Dictionary] = []
	var t := str(choice.get("type", ""))
	match t:
		"subclass":
			for sid in db.subclass_ids_for(class_id):
				var sub := db.subclass_record(sid)
				out.append({"id": sid, "name": str(sub.get("name", sid)), "text": _subclass_text(db, sub), "note": ""})
		"fighting_style":
			for opt: Variant in choice.get("options", []):
				var fid := str(opt)
				var feat := db.feat(fid)
				var feature := db.feature("%s-fighting-style-%s" % [class_id, fid])
				var text := feat_text(feat) if not feat.is_empty() else str(feature.get("text", ""))
				var name := str(feat.get("name", feature.get("name", pretty(fid))))
				out.append({"id": fid, "name": name, "text": text, "note": ""})
		"option", "land_type", "favored_terrain":
			var parent := db.feature(str(choice.get("feature", "")))
			for opt: Variant in choice.get("options", []):
				var oid := str(opt)
				var own := db.feature("%s-%s" % [str(choice.get("feature", "")), oid])
				var name := str(own.get("name", pretty(oid)))
				var text := str(own.get("text", "")) if not own.is_empty() else option_text(str(parent.get("text", "")), name)
				out.append({"id": oid, "name": name, "text": text, "note": ""})
		"invocations", "metamagic":
			out = _named_options(model, class_id, "warlock-eldritch-invocation" if t == "invocations" else "sorcerer-metamagic")
		"feat", "asi":
			out = _feat_options(model, str(choice.get("category", "general")), Coerce.to_int(choice.get("total_level"), model.total_level() + 1))
		"skills", "expertise":
			var from: Variant = choice.get("from", "any")
			var ids: Array = Array(db.skill_ids()) if typeof(from) != TYPE_ARRAY else from
			if t == "expertise" and typeof(from) != TYPE_ARRAY:
				ids = ids.filter(func(s: Variant) -> bool: return model.skill_rank(str(s)) == 1)
			for sid: Variant in ids:
				out.append({"id": str(sid), "name": db.skill_name(str(sid)), "text": "", "note": ""})
			if t == "expertise":
				out.append_array(tool_options(model, choice))
		"languages":
			for lang in LANGUAGES:
				out.append({"id": CharacterRecord.slug(lang), "name": lang, "text": "", "note": ""})
		"weapon_mastery":
			for w: String in WEAPON_MASTERIES:
				out.append({"id": CharacterRecord.slug(w), "name": "%s (%s)" % [w, WEAPON_MASTERIES[w]], "text": "", "note": ""})
		"favored_enemy":
			for f in FAVORED_ENEMIES:
				out.append({"id": CharacterRecord.slug(f), "name": f, "text": "", "note": ""})
		"mystic_arcanum":
			var lvl := Coerce.to_int(choice.get("spell_level"), 6)
			for sp in db.spells_for_class(class_id, lvl):
				if int(sp.get("level", 0)) == lvl:
					out.append({"id": str(sp["id"]), "name": str(sp.get("name", sp["id"])), "text": str(sp.get("text", "")), "note": ""})
		"spell_mastery", "signature_spells":
			var levels: Array = choice.get("spell_levels", [Coerce.to_int(choice.get("spell_level"), 3)])
			var spells: Dictionary = model.data.get("spells", {}) if typeof(model.data.get("spells")) == TYPE_DICTIONARY else {}
			var book: Array = ((spells.get(class_id, {}) as Dictionary).get("spellbook", [])) if typeof(spells.get(class_id)) == TYPE_DICTIONARY else []
			for sid: Variant in book:
				var sp := db.spell(str(sid))
				if int(sp.get("level", -1)) in levels:
					out.append({"id": str(sid), "name": str(sp.get("name", sid)), "text": str(sp.get("text", "")), "note": ""})
	return out


## The tools an Expertise [param choice] offers ("tools"), the ones the character has Expertise in already left out.
static func tool_options(model: CharacterModel, choice: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var tools: Variant = choice.get("tools")
	for tid: Variant in (tools if typeof(tools) == TYPE_ARRAY else []):
		if model.skill_rank(str(tid)) < 2:
			out.append({"id": str(tid), "name": tool_name(str(tid)), "text": "", "note": ""})
	return out


## "thieves-tools" -> "Thieves' Tools".
static func tool_name(id: String) -> String:
	return str(TOOLS.get(id, pretty(id)))


## "colossus-slayer" -> "Colossus Slayer".
static func pretty(id: String) -> String:
	var words := PackedStringArray()
	for w in id.replace("_", "-").split("-", false):
		words.append(w.capitalize())
	return " ".join(words)


## The option's paragraph ("**Colossus Slayer.** …") of a feature's text; "" when it has none.
static func option_text(text: String, option_name: String) -> String:
	var at := text.find("**%s.**" % option_name)
	if at < 0:
		return ""
	var rest := text.substr(at + option_name.length() + 5).strip_edges()
	var next := rest.find("\n\n**")
	return rest.left(next) if next >= 0 else rest


## The abilities a feat's "Ability Score Increase" lets the character raise and its maximum: {abilities, max}; {} when it
## has none ("Increase your Strength or Dexterity score by 1, to a maximum of 20.").
static func feat_increase(feat: Dictionary) -> Dictionary:
	for b: Variant in feat.get("benefits", []):
		if typeof(b) != TYPE_DICTIONARY or not str((b as Dictionary).get("name", "")).begins_with("Ability Score Increase"):
			continue
		var text := str(b.get("text", ""))
		var abilities := PackedStringArray()
		if text.contains("one ability score of your choice"):
			abilities = PackedStringArray(CharacterModel.ABILITIES)
		else:
			for word: String in ABILITY_WORDS:
				if text.contains(word):
					abilities.append(ABILITY_WORDS[word])
		var m := RegEx.create_from_string("maximum of (\\d+)").search(text)
		if not abilities.is_empty():
			return {"abilities": abilities, "max": m.get_string(1).to_int() if m != null else 20}
	return {}


static func _feat_options(model: CharacterModel, category: String, level: int) -> Array[Dictionary]:
	var db := model.db
	var order := {"general": 1, "origin": 2, "fighting_style": 3, "epic_boon": 4}
	order[category] = 0
	var out: Array[Dictionary] = []
	for fid in db.ids_of("feats"):
		var f := db.feat(fid)
		var note := ""
		if Coerce.to_int(f.get("min_level"), 1) > level:
			note = "needs level %d" % Coerce.to_int(f.get("min_level"), 1)
		var mins: Dictionary = f.get("min_scores", {}) if typeof(f.get("min_scores")) == TYPE_DICTIONARY else {}
		for ab: String in mins:
			if model.ability_score(ab) < int(mins[ab]):
				note = "needs %s %d" % [ab, int(mins[ab])]
		if fid in model.feat_ids() and not Coerce.to_bool(f.get("repeatable"), false):
			note = "already taken"
		out.append({"id": fid, "name": str(f.get("name", fid)), "text": feat_text(f), "note": note,
			"category": str(f.get("category", "")), "rank": int(order.get(str(f.get("category", "")), 5))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["rank"] < b["rank"] or (a["rank"] == b["rank"] and str(a["name"]) < str(b["name"])))
	return out


## 2014: features marked option_of the class feature; 2024: the "### Name" sections of its options feature, with the level
## prerequisite as a note.
static func _named_options(model: CharacterModel, class_id: String, prefix: String) -> Array[Dictionary]:
	var db := model.db
	var out: Array[Dictionary] = []
	var parent := prefix + ("s" if prefix.ends_with("invocation") else "")
	for fid in db.ids_of("features"):
		var f := db.feature(fid)
		if str(f.get("option_of", "")) == parent:
			out.append({"id": fid, "name": str(f.get("name", fid)), "text": str(f.get("text", "")), "note": ""})
	if not out.is_empty():
		return out
	var text := str(db.feature(prefix + "-options").get("text", ""))
	var level := model.class_level(class_id) + 1
	var parts := text.split("\n### ")
	for i in range(1, parts.size()):
		var lines := parts[i].split("\n", false)
		var name := lines[0].replace("*", "").strip_edges()
		var body := "\n".join(lines.slice(1)).strip_edges()
		var note := ""
		var need := RegEx.create_from_string("Prerequisite: Level (\\d+)\\+").search(body)
		if need != null and need.get_string(1).to_int() > level:
			note = "needs level %s" % need.get_string(1)
		out.append({"id": CharacterRecord.slug(name), "name": name, "text": body, "note": note})
	return out


static func feat_text(f: Dictionary) -> String:
	var lines := PackedStringArray()
	if str(f.get("prerequisite", "")) != "":
		lines.append("Prerequisite: %s" % f["prerequisite"])
	for b: Variant in f.get("benefits", []):
		if typeof(b) == TYPE_DICTIONARY:
			var bn := str((b as Dictionary).get("name", ""))
			lines.append(("%s. %s" % [bn, b.get("text", "")]) if bn != "" else str(b.get("text", "")))
	if lines.is_empty():
		lines.append(str(f.get("text", "")))
	return "\n".join(lines)


static func _subclass_text(db: RulesDB, sub: Dictionary) -> String:
	var names := PackedStringArray()
	for row: Variant in sub.get("levels", []):
		if typeof(row) == TYPE_DICTIONARY:
			for fid: Variant in (row as Dictionary).get("features", []):
				names.append("%s (%d)" % [str(db.feature(str(fid)).get("name", fid)), int(row.get("level", 0))])
	return ", ".join(names)
