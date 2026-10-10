class_name SpellLists
extends RefCounted

## The spell lists a character keeps, for the Spells editor: per spellcasting class (and casting feat) its cantrips, known
## or prepared spells, spellbook and Mystic Arcanum, with the table's counts as soft limits (decision D6) and the spells
## each list may hold. Picks are {section id: {list key: [spell ids], "list": spell list, "ability": ABILITY}}.

const TITLES := {"cantrips": "Cantrips", "known": "Known spells", "prepared": "Prepared spells", "spellbook": "Spellbook",
	"arcanum": "Mystic Arcanum"}


## [{id (class or feat), label, ability, feat, lists, max_level, parts: [{key, title, count, at_least, min_level, max_level,
## exact (spell levels, when only those), lists, from: "lists" | "spellbook"}]}].
static func sections(model: CharacterModel) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var arcana := CharacterEdits.arcanum_levels(model)
	for sc in model.spellcasting():
		if not bool(sc["active"]):
			continue # a 2014 Paladin or Ranger casts from level 2
		var cid := str(sc["class"])
		var top := int(sc["max_spell_level"])
		var lists := PackedStringArray(sc["lists"])
		var feat := bool(sc.get("feat", false))
		var own := lists if feat else PackedStringArray([cid])
		var parts: Array[Dictionary] = []
		if int(sc["cantrips"]) > 0:
			parts.append(_part("cantrips", int(sc["cantrips"]), 0, 0, own))
		match str(sc["prepare"]):
			"known", "long_rest_one":
				parts.append(_part("known", int(sc["prepared"]), 1, top, lists))
			"long_rest_all":
				parts.append(_part("prepared", int(sc["prepared"]), 1, top, lists))
			"spellbook":
				var book := _part("spellbook", int(sc["spellbook"]), 1, top, own)
				book["at_least"] = true
				parts.append(book)
				var prep := _part("prepared", int(sc["prepared"]), 1, top, own)
				prep["from"] = "spellbook"
				parts.append(prep)
			"feat":
				var one := _part("prepared", int(sc["prepared"]), top, top, lists)
				one["title"] = "%s-level spell" % SpellMath.ordinal(top)
				parts.append(one)
		if str(Spellcasting.casting(model.db, cid).get("progression", "")) == "pact" and not arcana.is_empty():
			var arc := _part("arcanum", arcana.size(), arcana[0], arcana[-1], own)
			arc["exact"] = arcana
			parts.append(arc)
		if parts.is_empty():
			continue
		out.append({"id": cid, "label": CharacterRecord.class_label(cid, model.db), "ability": str(sc["ability"]), "feat": feat,
			"lists": lists, "max_level": top, "parts": parts})
	return out


## The record's current picks for [param secs] (sections()).
static func current(rec: Dictionary, secs: Array[Dictionary]) -> Dictionary:
	var spells := _dict(rec.get("spells"))
	var out := {}
	for sec in secs:
		var mine := _dict(spells.get(sec["id"]))
		var picks := {}
		for part: Dictionary in sec["parts"]:
			picks[part["key"]] = (mine[part["key"]] as Array).duplicate() if typeof(mine.get(part["key"])) == TYPE_ARRAY else []
		if bool(sec["feat"]):
			picks["list"] = str(sec["lists"][0])
			picks["ability"] = str(sec["ability"])
		out[sec["id"]] = picks
	return out


## The spells [param part] may hold, by level then name: its lists' spells of its levels, or (a Wizard's prepared spells)
## the spellbook in [param picks] (the section's picks; a feat's "list" there replaces the part's lists).
static func options(db: RulesDB, part: Dictionary, picks: Dictionary) -> PackedStringArray:
	var lists := PackedStringArray([str(picks["list"])]) if picks.has("list") else PackedStringArray(part["lists"])
	var found: Array[Dictionary] = []
	if str(part.get("from", "lists")) == "spellbook":
		for sid: Variant in (picks.get("spellbook") if typeof(picks.get("spellbook")) == TYPE_ARRAY else []):
			var sp := db.spell(str(sid))
			if not sp.is_empty() and _level_ok(part, int(sp.get("level", 0))):
				found.append(sp)
	else:
		for sid in db.spell_ids():
			var sp := db.spell(sid)
			if not _level_ok(part, int(sp.get("level", 0))):
				continue
			for l in lists:
				if l in sp.get("classes", []):
					found.append(sp)
					break
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["level"]) < int(b["level"]) or (int(a["level"]) == int(b["level"]) and str(a["name"]) < str(b["name"])))
	return PackedStringArray(found.map(func(sp: Dictionary) -> String: return str(sp["id"])))


## Soft checks (decision D6): counts against the table, and spells off the lists that were not on the character's list
## before ([param before]: current() of the record; Magical Secrets picks stay unflagged).
static func warnings(db: RulesDB, secs: Array[Dictionary], picks: Dictionary, before: Dictionary = {}) -> PackedStringArray:
	var out := PackedStringArray()
	for sec in secs:
		var mine := _dict(picks.get(sec["id"]))
		var was := _dict(before.get(sec["id"]))
		for part: Dictionary in sec["parts"]:
			var chosen: Array = mine.get(part["key"], []) if typeof(mine.get(part["key"])) == TYPE_ARRAY else []
			var kept: Array = was.get(part["key"], []) if typeof(was.get(part["key"])) == TYPE_ARRAY else []
			var count := int(part["count"])
			var label := "%s %s" % [sec["label"], str(part["title"]).to_lower()]
			if bool(part["at_least"]):
				if chosen.size() < count:
					out.append("%s: %d, at least %d at this level" % [label, chosen.size(), count])
			elif chosen.size() > count:
				out.append("%s: %d chosen, %d allowed" % [label, chosen.size(), count])
			elif chosen.size() < count:
				out.append("%s: %d of %d chosen" % [label, chosen.size(), count])
			var allowed := options(db, part, mine)
			for sid: Variant in chosen:
				if not str(sid) in allowed and not sid in kept:
					out.append("%s: %s is %s" % [label, db.spell(str(sid)).get("name", sid), "not in the spellbook"
						if str(part["from"]) == "spellbook" else "not on the list, or of a level it cannot have"])
	return out


## True when a class of the character changes its list after a Long Rest (prepared spells, 2024 Paladins and Rangers'
## one spell, a 2024 Wizard's cantrip).
static func prepares_after_long_rest(model: CharacterModel) -> bool:
	for sc in model.spellcasting():
		var c := Spellcasting.casting(model.db, str(sc["class"]))
		if str(sc["prepare"]) in ["long_rest_all", "spellbook", "long_rest_one"] or str(c.get("cantrip_swap", "")) == "long_rest":
			return true
	return false


## A copy of [param rec] with [param picks] as its lists (other lists of a class stay).
static func apply(rec: Dictionary, picks: Dictionary) -> Dictionary:
	var out := rec.duplicate(true)
	var spells := _dict(out.get("spells")).duplicate(true)
	for sid: Variant in picks:
		var mine := _dict(spells.get(str(sid))).duplicate(true)
		var p := _dict(picks[sid])
		for key: Variant in p:
			mine[str(key)] = Coerce.deep_copy(p[key])
		spells[str(sid)] = mine
	out["spells"] = spells
	return out


## "Wizard prepared spells +Fireball −Sleep; Magic Initiate cantrips +Light" ("" when nothing changed).
static func changes_text(db: RulesDB, before: Dictionary, after: Dictionary) -> String:
	var parts := PackedStringArray()
	var b := _dict(before.get("spells"))
	var a := _dict(after.get("spells"))
	for sec: Variant in a:
		var old := _dict(b.get(sec))
		var now := _dict(a[sec])
		for key: Variant in now:
			if typeof(now[key]) != TYPE_ARRAY:
				continue
			var was: Array = old.get(key, []) if typeof(old.get(key)) == TYPE_ARRAY else []
			var bits := PackedStringArray()
			for s: Variant in now[key]:
				if not s in was:
					bits.append("+" + str(db.spell(str(s)).get("name", s)))
			for s: Variant in was:
				if not s in now[key]:
					bits.append("−" + str(db.spell(str(s)).get("name", s)))
			if not bits.is_empty():
				parts.append("%s %s %s" % [CharacterRecord.class_label(str(sec), db), str(TITLES.get(key, key)).to_lower(),
					" ".join(bits)])
	return "; ".join(parts)


static func _part(key: String, count: int, min_level: int, max_level: int, lists: PackedStringArray) -> Dictionary:
	return {"key": key, "title": TITLES[key], "count": count, "at_least": false, "min_level": min_level,
		"max_level": max_level, "exact": [], "lists": lists, "from": "lists"}


static func _level_ok(part: Dictionary, level: int) -> bool:
	if not (part["exact"] as Array).is_empty():
		return level in part["exact"]
	return level >= int(part["min_level"]) and level <= int(part["max_level"])


static func _dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}
