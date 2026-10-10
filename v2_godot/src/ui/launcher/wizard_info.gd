class_name WizardInfo
extends RefCounted

## The new-character wizard's reference texts from the rules data: a species with its lineage and traits, a class at its
## first level, a background, and the review of the finished character.

const TEXT_MAX := 520


static func species(rt: RichTextLabel, db: RulesDB, sid: String, lid: String) -> void:
	rt.clear()
	var sp := db.species_record(sid)
	if sp.is_empty():
		_dim(rt, "Choose a species (2014: race). \"Custom…\" options come from your own rules files in _rules_custom.")
		return
	var lin := db.lineage(sid, lid)
	_title(rt, str(sp.get("name", sid)) + (" — %s" % lin["name"] if lin.has("name") else ""))
	var facts := PackedStringArray()
	facts.append("Speed %d ft" % int(lin.get("speed", sp.get("speed", 30))))
	if int(lin.get("darkvision", sp.get("darkvision", 0))) > 0:
		facts.append("darkvision %d ft" % int(lin.get("darkvision", sp.get("darkvision", 0))))
	var size: Variant = sp.get("size", [])
	if size is Array and not (size as Array).is_empty():
		facts.append(" or ".join(PackedStringArray(size)))
	var bonuses := _dict(sp.get("ability_bonuses"))
	bonuses.merge(_dict(lin.get("ability_bonuses")), true)
	if not bonuses.is_empty():
		var parts := PackedStringArray()
		for ab: Variant in bonuses:
			parts.append("%s %+d" % [ab, int(bonuses[ab])])
		facts.append("ability scores " + ", ".join(parts))
	_line(rt, " · ".join(facts))
	var traits: Array = (sp.get("traits", []) as Array).duplicate()
	traits.append_array(lin.get("traits", []))
	for t: Variant in traits:
		if t is Dictionary:
			_entry(rt, str(t.get("name", "")), str(t.get("text", "")))
		elif t is String:
			_entry(rt, str(t), "")


static func klass(rt: RichTextLabel, db: RulesDB, cid: String) -> void:
	rt.clear()
	var c := db.class_record(cid)
	if c.is_empty():
		_dim(rt, "Choose a class.")
		return
	_title(rt, str(c.get("name", cid)))
	var prof := _dict(c.get("proficiencies_text"))
	var sk := _dict(c.get("skills"))
	var skills := PackedStringArray()
	for s: Variant in sk.get("from", []):
		skills.append(db.skill_name(str(s)))
	_line(rt, "Hit die d%d · saving throws %s · primary %s" % [int(c.get("hit_die", 8)), ", ".join(PackedStringArray(c.get("saves", []))),
		", ".join(PackedStringArray(c.get("primary_abilities", [])))])
	if not skills.is_empty():
		_line(rt, "Skills: choose %d of %s" % [int(sk.get("choose", 2)), ", ".join(skills)])
	if not prof.is_empty():
		_line(rt, "Armor: %s · weapons: %s" % [prof.get("armor", "none"), prof.get("weapons", "")])
	var casting := Spellcasting.casting(db, cid)
	if not casting.is_empty():
		_line(rt, "Spellcasting with %s (%s caster)" % [casting.get("ability", ""), casting.get("progression", "")])
	for fid: Variant in db.level_row(cid, 1).get("features", []):
		var f := db.feature(str(fid))
		_entry(rt, str(f.get("name", LevelUp.pretty(str(fid)))), str(f.get("text", "")))


static func background(rt: RichTextLabel, db: RulesDB, bid: String) -> void:
	rt.clear()
	var b := db.background(bid)
	if b.is_empty():
		_dim(rt, "Choose a background: its skills (and in 2024 its ability increases and origin feat) join the character.")
		return
	_title(rt, str(b.get("name", bid)))
	var skills := PackedStringArray()
	for s: Variant in b.get("skills", []):
		skills.append(db.skill_name(str(s)))
	_line(rt, "Skills: %s" % ", ".join(skills))
	var feat := _dict(b.get("feat"))
	if not feat.is_empty():
		var f := db.feat(str(feat.get("id", "")))
		_line(rt, "Origin feat: %s%s" % [f.get("name", feat.get("id", "")), (" (%s spells)" % CharacterRecord.class_label(str(feat["list"]), db))
			if feat.has("list") else ""])
	if b.has("abilities"):
		_line(rt, "Ability increases: +2 and +1, or +1 to each of %s" % ", ".join(PackedStringArray(b.get("abilities", []))))
	if b.get("tools") is String and str(b["tools"]) != "":
		_line(rt, "Tools: %s" % b["tools"])
	if b.has("languages"):
		_line(rt, "Languages: %s of your choice" % str(b["languages"]))
	if str(b.get("equipment", "")) != "":
		_line(rt, "Equipment: %s" % b["equipment"])
	var feature := _dict(b.get("feature"))
	if not feature.is_empty():
		_entry(rt, str(feature.get("name", "")), str(feature.get("text", "")))


## The finished character: numbers, proficiencies, choices, spells and the token.
static func review(rt: RichTextLabel, rec: Dictionary, db: RulesDB, token_line: String) -> void:
	rt.clear()
	var m := CharacterModel.new(rec, db)
	var title := Coerce.to_str(rec.get("name"), "")
	_title(rt, (title if title != "" else "(no name)") + ("  —  played by %s" % rec["player"] if Coerce.to_str(rec.get("player"), "") != "" else ""))
	var sub := m.subclass_of(m.primary_class())
	_line(rt, "%s%s · %s · %s · %s" % [CharacterRecord.classes_label(m), " (%s)" % db.subclass_record(sub).get("name", sub) if sub != "" else "",
		CharacterRecord.species_label(rec, db), str(db.background(Coerce.to_str(_dict(rec.get("background")).get("id"), "")).get("name", "no background")),
		CharactersTab.ruleset_label(m.ruleset_id())])
	var scores := PackedStringArray()
	for ab: String in CharacterModel.ABILITIES:
		scores.append("%s %d (%s)" % [ab, m.ability_score(ab), SheetUI.signed(CharacterModel.modifier(m.ability_score(ab)))])
	_line(rt, "   ".join(scores))
	var dc := m.spell_save_dc()
	_line(rt, "HP %d · AC %d · speed %d ft · initiative %s · proficiency %s · passive Perception %d%s" % [m.hp_max(), m.armor_class(),
		m.speed(), SheetUI.signed(m.initiative_bonus()), SheetUI.signed(m.proficiency_bonus()), m.passive_perception(),
		" · spell save DC %d" % dc if dc > 0 else ""])
	var saves := PackedStringArray()
	for ab in m.save_proficiencies():
		saves.append(str(ab))
	var skills := PackedStringArray()
	for sid in db.skill_ids():
		var rank := m.skill_rank(sid)
		if rank > 0:
			skills.append(db.skill_name(sid) + (" (expertise)" if rank > 1 else ""))
	_line(rt, "Saves: %s · Skills: %s" % [", ".join(saves), ", ".join(skills) if not skills.is_empty() else "none yet"])
	var feats := PackedStringArray()
	for f: Variant in rec.get("feats", []):
		feats.append(str(db.feat(str(f)).get("name", LevelUp.pretty(str(f)))))
	if not feats.is_empty():
		_line(rt, "Feats: %s" % ", ".join(feats))
	var spells := _dict(rec.get("spells"))
	for sid: String in spells:
		var mine := _dict(spells[sid])
		var parts := PackedStringArray()
		for key: String in ["cantrips", "known", "spellbook", "prepared"]:
			if mine.get(key) is Array and not (mine[key] as Array).is_empty():
				parts.append("%s: %s" % [key, ", ".join(SheetUI.spell_names(db, mine[key]))])
		if not parts.is_empty():
			_line(rt, "%s spells — %s" % [CharacterRecord.class_label(sid, db), "; ".join(parts)])
	_line(rt, "Token: %s" % token_line)


static func _title(rt: RichTextLabel, text: String) -> void:
	rt.push_font_size(18)
	rt.push_color(ThemeBuilder.GOLD_HOVER)
	rt.add_text(text)
	rt.pop()
	rt.pop()
	rt.newline()


static func _line(rt: RichTextLabel, text: String) -> void:
	rt.push_color(ThemeBuilder.TEXT)
	rt.add_text(text)
	rt.pop()
	rt.newline()


static func _dim(rt: RichTextLabel, text: String) -> void:
	rt.push_color(ThemeBuilder.TEXT_DIM)
	rt.add_text(text)
	rt.pop()


static func _entry(rt: RichTextLabel, entry_name: String, text: String) -> void:
	rt.newline()
	rt.push_bold()
	rt.push_color(ThemeBuilder.GOLD_HOVER)
	rt.add_text(entry_name)
	rt.pop()
	rt.pop()
	var t := text.replace("**", "").strip_edges()
	if t != "":
		rt.push_color(ThemeBuilder.TEXT_DIM)
		rt.add_text("  " + (t if t.length() <= TEXT_MAX else t.left(TEXT_MAX) + "…"))
		rt.pop()
	rt.newline()


static func _dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}
