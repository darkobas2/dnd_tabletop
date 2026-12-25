class_name PlayerProjection
extends RefCounted

## What a socket may see (ROADMAP §6.5): the public snapshot, or a seat's private "me", always built from allowlists.

## What the phone shows of a long text; one longer than PlayerEdits.MAX_TEXT is shown, never edited there.
const TEXT_LIMIT := 20000


## The first 16 hex digits of the map key's SHA-256 ("" without a map): the key itself holds a file path.
static func map_id(map_key: String) -> String:
	return map_key.sha256_text().left(16) if map_key != "" else ""


## {"t": "state", "rev", "map_id", "snap"}: the same bytes for every v2 socket.
static func state_message(snap: Dictionary, rev: int, map_key: String) -> String:
	return JSON.stringify({"t": "state", "rev": rev, "map_id": map_id(map_key), "snap": snap})


## The seat's "me" (without "t" and "rev"). [param c] is its creature on the open map (null when it is not there),
## [param rec] the character record and [param sheet] its sheet(); [param summons] the ids of creatures it owns.
static func me(enc: EncounterState, c: CreatureState, rec: Dictionary, sheet_data: Dictionary, summons: PackedStringArray) -> Dictionary:
	var cid: Variant = null
	if c != null:
		cid = c.id
	var out := {"creature_id": cid, "on_map": c != null, "hidden": c != null and not c.is_visible,
		"my_turn": false, "next_up": false, "summons": Array(summons), "position": null, "footprint": 1,
		"character": {}, "pending": [], "requests": []}
	var ch := {}
	if c != null:
		out["position"] = [c.position.x, c.position.y]
		out["footprint"] = c.get_footprint()
		var flags := turn_flags(enc, c.id)
		out["my_turn"] = flags["my_turn"]
		out["next_up"] = flags["next_up"]
		var in_order := enc != null and enc.initiative.in_combat and enc.initiative.has_combatant(c)
		ch = {"name": c.name, "hp": c.hp, "hp_max": c.hp_max, "hp_temp": c.hp_temp, "ac": c.ac, "speed": c.speed,
			"conditions": Array(c.conditions.duplicate()),
			"death_saves": {"successes": Coerce.to_int(c.death_saves.get("successes"), 0), "failures": Coerce.to_int(c.death_saves.get("failures"), 0)},
			"initiative": {"value": c.get_initiative(), "mod": c.initiative_modifier, "pending": in_order and not c.initiative_rolled},
			"buffs": Buffs.phone_entries(c, enc), "ac_buffed": Buffs.ac(c, Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET))}
	else:
		var st := _dict(rec.get("state"))
		var ds := _dict(st.get("death_saves"))
		var conds: Array = []
		for x: Variant in (st.get("conditions") if typeof(st.get("conditions")) == TYPE_ARRAY else []):
			conds.append(str(x))
		ch = {"name": Coerce.to_str(rec.get("name"), ""), "hp": Coerce.to_int(st.get("hp"), int(sheet_data.get("hp_max", 0))),
			"hp_max": int(sheet_data.get("hp_max", 0)), "hp_temp": Coerce.to_int(st.get("hp_temp"), 0),
			"ac": int(sheet_data.get("ac", 10)), "speed": int(sheet_data.get("speed", 30)), "conditions": conds,
			"death_saves": {"successes": Coerce.to_int(ds.get("successes"), 0), "failures": Coerce.to_int(ds.get("failures"), 0)},
			"initiative": {"value": null, "mod": int(sheet_data.get("initiative", 0)), "pending": false}}
	ch["sheet"] = sheet_data
	out["character"] = ch
	return out


## my_turn: the creature acts now; next_up: it acts after the active one (the dead and hidden others skipped).
static func turn_flags(enc: EncounterState, creature_id: String) -> Dictionary:
	var out := {"my_turn": false, "next_up": false}
	if enc == null or not enc.initiative.in_combat or creature_id == "":
		return out
	var active := enc.initiative.get_active()
	if active == null:
		return out
	if active.id == creature_id:
		out["my_turn"] = true
		return out
	var list := enc.initiative.combatants
	var i := list.find(active)
	for k in range(1, list.size()):
		var other := list[(i + k) % list.size()]
		if other.is_dead() or (not other.is_visible and other.id != creature_id):
			continue
		out["next_up"] = other.id == creature_id
		break
	return out


## The character's sheet as its owner sees it: derived numbers, spell ids and names, features by name, and the
## equipment and player notes (with their text_rev, and too_long naming a text the phone may not edit); the Spells tab's
## part (PlayerSpells.sheet_part) and what a level-up needs (levelup_rev, levels_available, at_max). Never the DM's
## notes, file names, links or the table it was last played on.
static func sheet(rec: Dictionary) -> Dictionary:
	var db := RulesDB.load_ruleset(Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET))
	var m := CharacterModel.new(rec, db)
	var st := _dict(rec.get("state"))
	var scores := m.ability_scores()
	var save_profs := m.save_proficiencies()
	var abilities: Array = []
	for ab: String in CharacterModel.ABILITIES:
		abilities.append({"id": ab, "score": int(scores[ab]), "mod": CharacterModel.modifier(int(scores[ab])),
			"save": m.save_bonus(ab), "save_prof": ab in save_profs})
	var skills: Array = []
	for sid in db.skill_ids():
		skills.append({"id": sid, "name": db.skill_name(sid), "ability": db.skill_ability(sid), "bonus": m.skill_bonus(sid),
			"rank": m.skill_rank(sid)})
	var casting: Array = []
	for sc in m.spellcasting():
		casting.append({"class": str(sc["class"]), "name": CharacterRecord.class_label(str(sc["class"]), db),
			"ability": str(sc["ability"]), "dc": int(sc["save_dc"]), "attack": int(sc["attack"])})
	var slots: Array = []
	var used: Array = st.get("slots_used") if typeof(st.get("slots_used")) == TYPE_ARRAY else []
	var table := m.spell_slots()
	for i in table.size():
		if table[i] > 0:
			slots.append({"level": i + 1, "max": table[i], "used": clampi(Coerce.to_int(used[i] if i < used.size() else 0, 0), 0, table[i])})
	var pact := m.pact_slots()
	var pact_count := Coerce.to_int(pact.get("count"), 0)
	var hd_used := _dict(st.get("hit_dice_used"))
	var hit_dice: Array = []
	var pool := m.hit_dice()
	for die: String in pool:
		hit_dice.append({"die": die, "max": int(pool[die]), "used": clampi(Coerce.to_int(hd_used.get(die), 0), 0, int(pool[die]))})
	var resources: Array = []
	for r in m.resources():
		resources.append({"id": str(r["id"]), "name": str(r["name"]), "max": int(r["max"]), "used": int(r["used"]),
			"recharge": str(r["recharge"])})
	var spells: Array = []
	for s in SpellMath.ready_spells(m):
		var sp := db.spell(str(s["id"]))
		var entry := {"id": str(s["id"]), "name": str(sp.get("name", CharacterRecord.display_name(str(s["id"])))),
			"level": Coerce.to_int(sp.get("level"), 0), "kind": str(s["kind"]), "class": str(s["class"])}
		var aim := PlayerSpells.target_part(sp)
		if not aim.is_empty():
			entry["target"] = aim
		spells.append(entry)
	var conc := _dict(st.get("concentration"))
	var bg := _dict(rec.get("background"))
	var revs := {}
	var too_long: Array = []
	for k in PlayerEdits.NOTE_KEYS:
		var full := Coerce.to_str(rec.get(k), "")
		revs[k] = PlayerEdits.text_rev(full)
		if full.length() > PlayerEdits.MAX_TEXT:
			too_long.append(k)
	var out := {
		"name": Coerce.to_str(rec.get("name"), ""), "player": Coerce.to_str(rec.get("player"), ""),
		"species": CharacterRecord.species_label(rec, db),
		"background": str(db.background(Coerce.to_str(bg.get("id"), "")).get("name", "")),
		"classes": CharacterRecord.classes_label(m), "level": maxi(1, m.total_level()), "edition": db.edition,
		"proficiency": m.proficiency_bonus(), "ac": m.armor_class(), "speed": m.effective_speed(),
		"initiative": m.effective_initiative(), "hp_max": m.effective_hp_max(), "passive_perception": m.passive_perception(),
		"abilities": abilities, "skills": skills, "casting": casting, "slots": slots,
		"pact": {"count": pact_count, "level": Coerce.to_int(pact.get("level"), 0),
			"used": clampi(Coerce.to_int(st.get("pact_used"), 0), 0, pact_count)},
		"hit_dice": hit_dice, "resources": resources, "spells": spells, "features": feature_names(rec, m),
		"features_text": _text(rec.get("features_text")), "equipment": _text(rec.get("equipment")),
		"player_notes": _text(rec.get("player_notes")), "text_rev": revs, "too_long": too_long, "exhaustion": m.exhaustion(),
		"concentration": Coerce.to_str(conc.get("name"), "") if not conc.is_empty() else "",
		"level_up": Advancement.available_text(rec, m), "portrait": portrait_url(rec),
		"levelup_rev": PlayerLevelUp.rev(rec), "levels_available": Advancement.levels_available(rec, m), "at_max": LevelUp.at_max_level(m),
	}
	out.merge(PlayerSpells.sheet_part(rec, m))
	out["attacks"] = PlayerAttacks.sheet_part(m)
	out["hands"] = PlayerAttacks.hands_part(m)
	return out


## "/portrait/<id>?v=<mtime>" of the character's accepted portrait, "" when it has none.
static func portrait_url(rec: Dictionary) -> String:
	var p := portrait_file(rec)
	return "/portrait/%s?v=%d" % [rec["id"], FileAccess.get_modified_time(p)] if p != "" else ""


## The accepted portrait's file ("" = none to show): the record's "portrait" entry names it, and its player has not
## withdrawn the consent.
static func portrait_file(rec: Dictionary) -> String:
	var id := Coerce.to_str(rec.get("id"), "")
	var entry: Variant = rec.get("portrait")
	if not CharacterRecord.is_valid_id(id) or not entry is Dictionary:
		return ""
	var consent: Variant = (entry as Dictionary).get("consent")
	if consent is Dictionary and Coerce.to_str((consent as Dictionary).get("withdrawn_at"), "") != "":
		return ""
	var path := PortraitFiles.portrait_path(id)
	return path if FileAccess.file_exists(path) else ""


## [{name, source}] for the class and subclass features up to the class levels, the species traits and the feats.
static func feature_names(rec: Dictionary, m: CharacterModel) -> Array:
	var out: Array = []
	var seen := {}
	for cid in m.class_ids():
		var sub := m.subclass_of(cid)
		var label := CharacterRecord.class_label(cid, m.db)
		for i in range(1, m.class_level(cid) + 1):
			var ids: Array = (m.db.level_row(cid, i).get("features", []) as Array).duplicate()
			ids.append_array(m.db.subclass_level_row(sub, i).get("features", []))
			for fid: Variant in ids:
				if seen.has(fid):
					continue
				seen[fid] = true
				var f := m.db.feature(str(fid))
				out.append({"name": str(f.get("name", CharacterRecord.display_name(str(fid)))), "source": "%s %d" % [label, i]})
	var sp := _dict(rec.get("species"))
	var sid := Coerce.to_str(sp.get("id"), "")
	var traits: Array = (m.db.species_record(sid).get("traits", []) as Array).duplicate()
	traits.append_array(m.db.lineage(sid, Coerce.to_str(sp.get("lineage"), "")).get("traits", []))
	var species := CharacterRecord.species_label(rec, m.db)
	for t: Variant in traits:
		if typeof(t) == TYPE_DICTIONARY and str((t as Dictionary).get("name", "")) != "":
			out.append({"name": str(t["name"]), "source": species})
	for fid in m.feat_ids():
		out.append({"name": str(m.db.feat(fid).get("name", CharacterRecord.display_name(fid))), "source": "Feat"})
	return out


static func _text(v: Variant) -> String:
	return Coerce.to_str(v, "").left(TEXT_LIMIT)


static func _dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}
