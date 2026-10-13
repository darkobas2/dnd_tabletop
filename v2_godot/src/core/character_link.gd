class_name CharacterLink
extends RefCounted

## Creature <-> character (ROADMAP §5.3): matching, the V1 sheet mirror, the fields and state the character gives,
## and what V1 changed on a map.

const ID_KEY := "character_id"
## links key of what every map showed before the character existed (its party row): the base for a map without its own.
const ANY_TABLE := "*"
## V1's new_character_sheet() keys in order; V1's sheet dialog rebuilds the sheet with only these (character_id is lost).
const V1_SHEET_KEYS: PackedStringArray = ["race", "character_class", "level", "ability_scores", "skill_proficiencies",
	"save_proficiencies", "spell_slots_used", "hit_dice_used", "features", "equipment", "backstory"]
## V1's core/character.py RACES and CLASSES: its sheet dialog offers only these.
const V1_RACES: PackedStringArray = ["Human", "Elf (High)", "Elf (Wood)", "Elf (Dark/Drow)", "Dwarf (Hill)",
	"Dwarf (Mountain)", "Halfling (Lightfoot)", "Halfling (Stout)", "Half-Elf", "Half-Orc", "Gnome (Forest)",
	"Gnome (Rock)", "Tiefling", "Dragonborn", "Goliath", "Aasimar", "Tabaxi", "Kenku", "Firbolg", "Tortle", "Custom"]
const V1_CLASSES: PackedStringArray = ["Barbarian", "Bard", "Cleric", "Druid", "Fighter", "Monk", "Paladin", "Ranger",
	"Rogue", "Sorcerer", "Warlock", "Wizard"]
## V1's new_character_sheet() race and class: what its dialog saves when nobody picked one.
const V1_NEW_SHEET := {"race": "Human", "character_class": "Fighter"}
const ABILITIES: PackedStringArray = ["STR", "DEX", "CON", "INT", "WIS", "CHA"]
## Creature fields the character decides (besides token_path, is_player and the sheet).
const CREATURE_KEYS: PackedStringArray = ["name", "hp_max", "ac", "speed", "initiative_modifier"]
## V1 sheet edits taken over without asking once V2 knows what it wrote there; the others are asked.
const LIVE_KEYS: PackedStringArray = ["spell_slots_used", "hit_dice_used", "features", "equipment", "backstory"]
## Conditions that travel between maps (decision D4: the others stay on their map); Unconscious and Stable only at
## 0 HP. Exhaustion travels as state.exhaustion.
const PERSISTENT: PackedStringArray = ["Dead", "Unconscious", "Stable"]
## The state that travels between maps as a table shows it (table_state); links[table].state remembers it.
const STATE_KEYS: PackedStringArray = ["hp", "hp_temp", "conditions", "death_saves"]
const LABELS := {"name": "Name", "hp_max": "Max HP", "ac": "AC", "speed": "Speed", "initiative_modifier": "Initiative",
	"race": "Race", "character_class": "Class", "level": "Level", "ability_scores": "Ability scores",
	"skill_proficiencies": "Skills", "save_proficiencies": "Saving throws", "spell_slots_used": "Spell slots used",
	"hit_dice_used": "Hit dice used", "features": "Features", "equipment": "Equipment", "backstory": "Backstory",
	"hp": "HP", "hp_temp": "Temp HP", "conditions": "Conditions", "death_saves": "Death saves"}


static func sheet_id(c: CreatureState) -> String:
	if typeof(c.character_sheet) != TYPE_DICTIONARY:
		return ""
	return Coerce.to_str((c.character_sheet as Dictionary).get(ID_KEY), "")


## creature id -> character id: by the sheet's character_id, else a player creature showing the sprite, then an earlier
## sprite. A creature naming a known character is never taken by sprite; one creature per character (file order).
static func match(creatures: Array[CreatureState], records: Array[Dictionary]) -> Dictionary:
	var known := {}
	for r in records:
		known[str(r.get("id", ""))] = r
	var out := {}
	var taken := {}
	for c in creatures:
		var cid := sheet_id(c)
		if cid != "" and known.has(cid) and not taken.has(cid):
			out[c.id] = cid
			taken[cid] = true
	for aliases: bool in [false, true]:
		for c in creatures:
			var file := c.token_path.get_file()
			if out.has(c.id) or not c.is_player or known.has(sheet_id(c)) or file == "":
				continue
			for r in records:
				var rid := str(r.get("id", ""))
				if taken.has(rid):
					continue
				var hit := file in CharacterRecord.sprite_files(r) if aliases else Coerce.to_str(r.get("sprite"), "") == file
				if hit:
					out[c.id] = rid
					taken[rid] = true
					break
	return out


## The table folder as the record names it: relative to BASE when inside it ("map_library/Forest").
static func folder_key(folder: String) -> String:
	var base := ConfigManager.get_base_dir()
	var f := ConfigManager.absolute_path(folder).rstrip("/")
	if f == base:
		return "."
	return f.substr(base.length() + 1) if f.begins_with(base + "/") else f


## The creature's own path while it shows the sprite (configs keep their paths), else player_sprites/<sprite> if present.
static func token_path_for(rec: Dictionary, current: String) -> String:
	var sprite := Coerce.to_str(rec.get("sprite"), "")
	if sprite == "" or current.get_file() == sprite:
		return current
	var p := ConfigManager.get_base_dir().path_join("player_sprites").path_join(sprite)
	return p if FileAccess.file_exists(p) else current


## name, token_path, hp_max, ac, speed, initiative_modifier and is_player as the character gives them (with Exhaustion:
## the token moves and rolls initiative as the sheet says).
static func fields_for(rec: Dictionary, model: CharacterModel, c: CreatureState) -> Dictionary:
	var name := Coerce.to_str(rec.get("name"), "").strip_edges()
	return {"name": name if name != "" else c.name, "token_path": token_path_for(rec, c.token_path),
		"hp_max": model.effective_hp_max(), "ac": model.effective_ac(), "speed": model.effective_speed(),
		"initiative_modifier": model.effective_initiative(), "is_player": true}


## V1's 11 keys as V1 spells them (race name or "Custom", skill names, highest-level class, total level), then
## character_id; other keys of [param previous] stay. The DM's notes never go into config.json.
static func mirror(rec: Dictionary, model: CharacterModel, previous: Variant = null) -> Dictionary:
	var db := model.db
	var st := _dict(rec.get("state"))
	var prof := _str_list(_dict(rec.get("proficiencies")).get("skills"))
	var skills := []
	for sid in db.skill_ids():
		if sid in prof:
			skills.append(db.skill_name(sid))
	skills.sort() # V1's dialog writes them in alphabetical order
	var saves := []
	var save_profs := model.save_proficiencies()
	for ab in ABILITIES:
		if ab in save_profs:
			saves.append(ab)
	var out := {
		"race": v1_race(rec, db), "character_class": v1_class(model), "level": maxi(1, model.total_level()),
		"ability_scores": model.ability_scores(), "skill_proficiencies": skills, "save_proficiencies": saves,
		"spell_slots_used": v1_slots_used(st, model), "hit_dice_used": hit_dice_total(st),
		"features": features_text(rec, model), "equipment": Coerce.to_str(rec.get("equipment"), ""),
		"backstory": Coerce.to_str(rec.get("backstory"), ""), ID_KEY: str(rec.get("id", "")),
	}
	if typeof(previous) == TYPE_DICTIONARY:
		for k: Variant in previous:
			if not out.has(str(k)):
				out[str(k)] = Coerce.deep_copy(previous[k])
	return out


static func v1_race(rec: Dictionary, db: RulesDB) -> String:
	var sp := _dict(rec.get("species"))
	var sid := Coerce.to_str(sp.get("id"), "")
	if sid == "":
		return "Custom"
	var lin := db.lineage(sid, Coerce.to_str(sp.get("lineage"), ""))
	for v: Variant in [lin.get("v1_race"), db.species_record(sid).get("v1_race")]:
		if typeof(v) == TYPE_STRING and str(v) in V1_RACES:
			return v
	for r in V1_RACES:
		if CharacterRecord.slug(r) == sid:
			return r
	return "Custom"


static func v1_class(model: CharacterModel) -> String:
	var cid := model.primary_class()
	for v in V1_CLASSES:
		if v.to_lower() == cid:
			return v
	return CharacterRecord.class_label(cid, model.db) if cid != "" else ""


## Spell slots used per level; pact slots count at their slot level (V1 shows a Warlock's slots there).
static func v1_slots_used(st: Dictionary, model: CharacterModel) -> Array:
	var raw: Variant = st.get("slots_used")
	var list: Array = raw if typeof(raw) == TYPE_ARRAY else []
	var used := []
	for i in 9:
		used.append(maxi(0, Coerce.to_int(list[i], 0)) if i < list.size() else 0)
	var pact := model.pact_slots()
	var lvl := int(pact.get("level", 0))
	if int(pact.get("count", 0)) > 0 and lvl >= 1 and lvl <= 9:
		used[lvl - 1] += maxi(0, Coerce.to_int(st.get("pact_used"), 0))
	return used


static func hit_dice_total(st: Dictionary) -> int:
	var n := 0
	var used := _dict(st.get("hit_dice_used"))
	for k: Variant in used:
		n += maxi(0, Coerce.to_int(used[k], 0))
	return n


## The DM's own features text, else the names of the class and subclass features up to the current levels.
static func features_text(rec: Dictionary, model: CharacterModel) -> String:
	var own := Coerce.to_str(rec.get("features_text"), "").strip_edges()
	if own != "":
		return own
	var db := model.db
	var names := PackedStringArray()
	for cid in model.class_ids():
		var lv := model.class_level(cid)
		var ids := []
		for i in range(1, lv + 1):
			ids.append_array(db.level_row(cid, i).get("features", []))
		for row: Dictionary in db.subclass_record(model.subclass_of(cid)).get("levels", []):
			if int(row.get("level", 99)) <= lv:
				ids.append_array(row.get("features", []))
		for fid: Variant in ids:
			var n := str(db.feature(str(fid)).get("name", ""))
			if n != "" and not n in names:
				names.append(n)
	return "\n".join(names)


## What travels into the creature at launch: HP, temp HP, death saves and the lasting conditions (Dead; Unconscious /
## Stable at 0 HP; Exhaustion). Its other conditions stay on its map.
static func carry(rec: Dictionary, model: CharacterModel, c: CreatureState) -> Dictionary:
	var st := _dict(rec.get("state"))
	var hp_max := model.effective_hp_max()
	var hp := clampi(Coerce.to_int(st.get("hp"), hp_max), 0, hp_max)
	var kept := _str_list(st.get("conditions"))
	var dead := "Dead" in kept
	var exhausted := Coerce.to_int(st.get("exhaustion"), 0) > 0
	var conds := []
	for cond in c.conditions:
		if cond == "Dead" and not dead:
			continue
		if (cond == "Unconscious" or cond == "Stable") and hp > 0 and c.hp <= 0:
			continue # healed at another table
		if cond == "Exhaustion" and not exhausted:
			continue
		conds.append(cond)
	if dead and not "Dead" in conds:
		conds.append("Dead")
	if not dead and hp == 0:
		for cond in ["Unconscious", "Stable"]:
			if (cond == "Unconscious" or cond in kept) and not cond in conds:
				conds.append(cond)
	if exhausted and not "Exhaustion" in conds:
		conds.append("Exhaustion")
	var ds := _dict(st.get("death_saves"))
	return {"hp": hp, "hp_temp": maxi(0, Coerce.to_int(st.get("hp_temp"), 0)), "conditions": conds,
		"death_saves": {"successes": clampi(Coerce.to_int(ds.get("successes"), 0), 0, 3),
			"failures": clampi(Coerce.to_int(ds.get("failures"), 0), 0, 3)}}


## The live state a creature writes back; the Exhaustion condition keeps the level (1 when newly set, 0 when removed).
static func state_of(c: CreatureState, rec: Dictionary) -> Dictionary:
	var conds := []
	for cond in c.conditions:
		if (cond == "Dead" or (cond in PERSISTENT and c.hp <= 0)) and not cond in conds:
			conds.append(cond)
	var ex := Coerce.to_int(_dict(rec.get("state")).get("exhaustion"), 0)
	return {"hp": clampi(c.hp, 0, c.hp_max), "hp_temp": maxi(0, c.hp_temp), "conditions": conds,
		"death_saves": {"successes": Coerce.to_int(c.death_saves.get("successes"), 0),
			"failures": Coerce.to_int(c.death_saves.get("failures"), 0)},
		"exhaustion": maxi(1, ex) if c.has_condition("Exhaustion") else 0}


## The state that travels as the table shows it: HP, temp HP, the lasting conditions (Dead; Unconscious / Stable at
## 0 HP; Exhaustion) and death saves.
static func table_state(c: CreatureState) -> Dictionary:
	var conds := []
	for cond in ["Dead", "Unconscious", "Stable", "Exhaustion"]:
		if c.has_condition(cond) and (c.hp <= 0 or cond == "Dead" or cond == "Exhaustion"):
			conds.append(cond)
	return {"hp": c.hp, "hp_temp": maxi(0, c.hp_temp), "conditions": conds,
		"death_saves": {"successes": Coerce.to_int(c.death_saves.get("successes"), 0),
			"failures": Coerce.to_int(c.death_saves.get("failures"), 0)}}


## A creature nobody played: full HP, nothing lasting.
static func untouched_state(c: CreatureState) -> Dictionary:
	return {"hp": c.hp_max, "hp_temp": 0, "conditions": [], "death_saves": {"successes": 0, "failures": 0}}


## The travelling state the table changed since V2 last wrote or read it there ([param base]: links[table].state; {} =
## a table never linked, its creature counts as untouched) and that [param push] would replace:
## [{key, group: "state", kind, table, character}]. [param take]: "auto" (the character's state last came from this
## table, so the table is newer) instead of "ask".
static func state_changes(c: CreatureState, push: Dictionary, base: Dictionary, take: bool) -> Array[Dictionary]:
	var now := table_state(c)
	var was := base if not base.is_empty() else untouched_state(c)
	var probe := c.duplicate_state()
	probe.apply_fields(push)
	var theirs := table_state(probe)
	# V1's sheet dialog cannot save 0 HP (its spin box starts at 1): such a change is asked, never taken over unseen.
	var spin_min := int(now["hp"]) == 1 and Coerce.to_int(was.get("hp"), -1) == 0 and _v1_rebuilt(c)
	var out: Array[Dictionary] = []
	for k in STATE_KEYS:
		if _same(k, now[k], was.get(k)) or _same(k, now[k], theirs[k]):
			continue
		out.append({"key": k, "group": "state", "kind": "auto" if take and not spin_min else "ask",
			"table": Coerce.deep_copy(now[k]), "character": theirs[k]})
	return out


## The sheet is V1's own (no character_id): its sheet dialog rebuilt it.
static func _v1_rebuilt(c: CreatureState) -> bool:
	return typeof(c.character_sheet) == TYPE_DICTIONARY and sheet_id(c) == ""


## V1's sheet dialog lists races and classes in a sorted QComboBox: a value missing from the list (an Artificer)
## comes back as the first item.
static func v1_combo_fallback(key: String) -> String:
	var list := Array(V1_RACES if key == "race" else V1_CLASSES)
	list.sort()
	return str(list[0])


## The table's race / class is that fallback while the sheet V1 showed held a value V1 cannot show.
static func is_v1_fallback(key: String, table: Variant, shown: Variant) -> bool:
	if not key in ["race", "character_class"] or shown == null:
		return false
	var list := V1_RACES if key == "race" else V1_CLASSES
	return Coerce.to_str(table, "") == v1_combo_fallback(key) and not Coerce.to_str(shown, "") in list


## Creature fields the DM changed at the table (they differ from the character's), minus [param skip].
static func creature_edits(c: CreatureState, fields: Dictionary, skip: Array = []) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for k in CREATURE_KEYS:
		if not k in skip and not _same(k, c.get(k), fields[k]):
			out.append({"key": k, "group": "creature", "kind": "ask", "table": c.get(k), "character": fields[k]})
	return out


## What V1 changed on the map since V2 wrote it: [{key, group: "creature"|"sheet", kind: "auto"|"ask", table,
## character}]. A value equal to [param base] (links[map], else links["*"]) was not changed on the map. A sheet that still
## has character_id is V2's own; live sheet keys are "auto" once this map's own base sheet exists. A race or class V1's
## dialog could not show (its combo fallback) is no change.
static func changes(c: CreatureState, fields: Dictionary, sheet: Dictionary, base: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var base_fields := _dict(base.get("fields"))
	for k in CREATURE_KEYS:
		var cur: Variant = c.get(k)
		if _same(k, cur, fields[k]) or (base_fields.has(k) and _same(k, cur, base_fields[k])):
			continue
		out.append({"key": k, "group": "creature", "kind": "ask", "table": cur, "character": fields[k]})
	if not _v1_rebuilt(c):
		return out
	var cs: Dictionary = c.character_sheet
	var base_sheet := _dict(base.get("sheet"))
	for k in V1_SHEET_KEYS:
		if cs.get(k) == null:
			continue
		var cur: Variant = cs[k]
		if _same(k, cur, sheet[k]) or (base_sheet.has(k) and _same(k, cur, base_sheet[k])):
			continue
		if is_v1_fallback(k, cur, base_sheet.get(k, sheet[k])):
			continue
		var kind := "auto" if k in LIVE_KEYS and not base_sheet.is_empty() else "ask"
		out.append({"key": k, "group": "sheet", "kind": kind, "table": Coerce.deep_copy(cur), "character": sheet[k]})
	return out


## A copy of [param rec] taking over a V1 sheet the DM filled in before the character existed (adoption): race, class,
## level, scores, skills, saves, slots and hit dice used, features, equipment and backstory. V1's combo fallbacks are
## ignored, and so are its new sheet's Human / Fighter while the record already has a species / class (the sprite's name).
static func with_v1_sheet(rec: Dictionary, sheet: Dictionary, db: RulesDB) -> Dictionary:
	var model := CharacterModel.new(rec, db)
	var shown := mirror(rec, model)
	var known := {"race": Coerce.to_str(_dict(rec.get("species")).get("id"), ""), "character_class": model.primary_class()}
	var list: Array[Dictionary] = []
	for k in V1_SHEET_KEYS:
		if sheet.get(k) == null or is_v1_fallback(k, sheet[k], shown[k]):
			continue
		if known.has(k) and Coerce.to_str(sheet[k], "") == V1_NEW_SHEET[k] and not str(known[k]) in ["", CharacterRecord.UNKNOWN_CLASS] \
				and CharacterRecord.slug(V1_NEW_SHEET[k]) != str(known[k]):
			continue
		list.append({"key": k, "group": "sheet", "kind": "auto", "table": Coerce.deep_copy(sheet[k]), "character": shown[k]})
	return apply_changes(rec, list, db)


## A copy of [param rec] taking over the table's values of [param list] (changes() / creature_edits() entries).
static func apply_changes(rec: Dictionary, list: Array, db: RulesDB) -> Dictionary:
	var out := rec.duplicate(true)
	var v := {}
	for ch: Dictionary in list:
		v[str(ch["key"])] = ch["table"]
	if v.has("name") and Coerce.to_str(v["name"], "").strip_edges() != "":
		out["name"] = Coerce.to_str(v["name"], "").strip_edges()
	if v.has("race"):
		_apply_race(out, Coerce.to_str(v["race"], ""), db)
	if v.has("character_class"):
		_apply_class(out, Coerce.to_str(v["character_class"], ""), db)
	if v.has("level"):
		_apply_level(out, clampi(Coerce.to_int(v["level"], 1), 1, 20), db)
	if v.has("ability_scores"):
		_apply_scores(out, _dict(v["ability_scores"]), db)
	var prof := _dict(out.get("proficiencies")).duplicate()
	if v.has("skill_proficiencies"):
		var ids := []
		for name in _str_list(v["skill_proficiencies"]):
			for sid in db.skill_ids():
				if db.skill_name(sid).to_lower() == name.to_lower() and not sid in ids:
					ids.append(sid)
		prof["skills"] = ids
		# V1 keeps no tools: a tool's Expertise (thieves' tools) stays.
		prof["expertise"] = Array(_str_list(prof.get("expertise"))).filter(func(s: String) -> bool:
			return s in ids or LevelUp.TOOLS.has(s))
	if v.has("save_proficiencies"):
		prof["saves"] = Array(_str_list(v["save_proficiencies"])).filter(func(s: String) -> bool: return s in ABILITIES)
	out["proficiencies"] = prof
	var st := _dict(out.get("state")).duplicate(true)
	var model := CharacterModel.new(out, db)
	if v.has("spell_slots_used"):
		_apply_slots(st, v["spell_slots_used"], model)
	if v.has("hit_dice_used"):
		st["hit_dice_used"] = hit_dice_for_total(model, _dict(st.get("hit_dice_used")), Coerce.to_int(v["hit_dice_used"], 0))
	for k in ["features", "equipment", "backstory"]:
		if v.has(k):
			out["features_text" if k == "features" else k] = Coerce.to_str(v[k], "")
	var over := _dict(out.get("overrides")).duplicate()
	# The table shows the numbers with Exhaustion; the character keeps them without.
	for k in ["hp_max", "ac", "speed"]:
		if v.has(k):
			over[k] = maxi(1 if k == "hp_max" else 0, model.without_exhaustion(k, Coerce.to_int(v[k], 0)))
	if v.has("initiative_modifier"):
		over["initiative_bonus"] = Coerce.to_int(over.get("initiative_bonus"), 0) \
			+ Coerce.to_int(v["initiative_modifier"], 0) - model.effective_initiative()
	out["overrides"] = over
	_apply_state(st, v, CharacterModel.new(out, db).effective_hp_max())
	out["state"] = st
	return out


## The table's travelling state (table_state keys) into the record's state.
static func _apply_state(st: Dictionary, v: Dictionary, hp_max: int) -> void:
	if v.has("hp"):
		st["hp"] = clampi(Coerce.to_int(v["hp"], 0), 0, hp_max)
	if v.has("hp_temp"):
		st["hp_temp"] = maxi(0, Coerce.to_int(v["hp_temp"], 0))
	if v.has("death_saves"):
		var ds := _dict(v["death_saves"])
		st["death_saves"] = {"successes": clampi(Coerce.to_int(ds.get("successes"), 0), 0, 3),
			"failures": clampi(Coerce.to_int(ds.get("failures"), 0), 0, 3)}
	if v.has("conditions"):
		var list := _str_list(v["conditions"])
		st["conditions"] = Array(list).filter(func(x: String) -> bool: return x in PERSISTENT)
		st["exhaustion"] = maxi(1, Coerce.to_int(st.get("exhaustion"), 0)) if "Exhaustion" in list else 0


## Hit Point Dice used for a V1 total: more are spent largest first, fewer are recovered largest first.
static func hit_dice_for_total(model: CharacterModel, used: Dictionary, total: int) -> Dictionary:
	var pool := model.hit_dice()
	var out := {}
	var cur := 0
	for die: String in pool:
		var u := clampi(Coerce.to_int(used.get(die), 0), 0, int(pool[die]))
		out[die] = u
		cur += u
	var dice: Array = pool.keys()
	dice.sort_custom(func(a: String, b: String) -> bool: return a.trim_prefix("d").to_int() > b.trim_prefix("d").to_int())
	var delta := clampi(total, 0, 99) - cur
	for die: String in dice:
		if delta > 0:
			var take := mini(delta, int(pool[die]) - int(out[die]))
			out[die] = int(out[die]) + take
			delta -= take
		elif delta < 0:
			var back := mini(-delta, int(out[die]))
			out[die] = int(out[die]) - back
			delta += back
	for die: String in out.keys():
		if int(out[die]) <= 0:
			out.erase(die)
	return out


## "Level: 1 → 2": the character's value, then the table's (ability scores: only those that differ).
static func describe(ch: Dictionary) -> String:
	var k := str(ch["key"])
	if k == "ability_scores":
		var a := _dict(ch["character"])
		var b := _dict(ch["table"])
		var parts := PackedStringArray()
		for ab in ABILITIES:
			if Coerce.to_int(a.get(ab), 10) != Coerce.to_int(b.get(ab), 10):
				parts.append("%s %d → %d" % [ab, Coerce.to_int(a.get(ab), 10), Coerce.to_int(b.get(ab), 10)])
		return "%s: %s" % [LABELS[k], ", ".join(parts)]
	return "%s: %s → %s" % [LABELS.get(k, k), value_text(k, ch["character"]), value_text(k, ch["table"])]


static func value_text(key: String, v: Variant) -> String:
	if key == "death_saves":
		var ds := _dict(v)
		return "%d successes, %d failures" % [Coerce.to_int(ds.get("successes"), 0), Coerce.to_int(ds.get("failures"), 0)]
	match typeof(v):
		TYPE_DICTIONARY:
			var parts := PackedStringArray()
			for ab: Variant in v:
				parts.append("%s %s" % [str(ab), Coerce.to_str(v[ab], "")])
			return " ".join(parts)
		TYPE_ARRAY:
			var items := PackedStringArray()
			for x: Variant in v:
				items.append(Coerce.to_str(x, ""))
			return ("/" if key == "spell_slots_used" else ", ").join(items) if not items.is_empty() else "none"
		TYPE_STRING:
			var s: String = v
			s = s.replace("\n", " · ")
			return "\"%s\"" % (s.left(40) + "…" if s.length() > 41 else s)
	return Coerce.to_str(v, "")


static func _apply_race(rec: Dictionary, race: String, db: RulesDB) -> void:
	if race == "" or race == "Custom":
		return
	for sid in db.species_ids():
		var srec := db.species_record(sid)
		for lin: Dictionary in srec.get("lineages", []):
			if str(lin.get("v1_race", "")) == race:
				rec["species"] = {"id": sid, "lineage": str(lin.get("id", ""))}
				return
		if str(srec.get("v1_race", "")) == race or str(srec.get("name", "")) == race:
			rec["species"] = {"id": sid, "lineage": ""}
			return
	rec["species"] = {"id": CharacterRecord.slug(race), "lineage": ""}


## The highest-level class becomes [param name]'s class (its subclass is dropped).
static func _apply_class(rec: Dictionary, name: String, db: RulesDB) -> void:
	if name == "":
		return
	var new_id := CharacterRecord.class_id_for(name, db)
	var old := CharacterModel.new(rec, db).primary_class()
	if new_id == old:
		return
	var classes: Array = rec["classes"] if typeof(rec.get("classes")) == TYPE_ARRAY else []
	var replaced := false
	for i in classes.size():
		if typeof(classes[i]) == TYPE_DICTIONARY and str((classes[i] as Dictionary).get("id", "")) == old:
			var e: Dictionary = (classes[i] as Dictionary).duplicate()
			e["id"] = new_id
			e["subclass"] = ""
			classes[i] = e
			replaced = true
	if not replaced:
		classes.append({"id": new_id, "subclass": "", "level": 1})
	rec["classes"] = classes
	var log_v: Variant = rec.get("level_log")
	if typeof(log_v) == TYPE_ARRAY:
		for e: Variant in log_v:
			if typeof(e) == TYPE_DICTIONARY and str((e as Dictionary).get("class", "")) == old:
				(e as Dictionary)["class"] = new_id


## Levels of the highest-level class are added (fixed HP) or the latest removed until the total is [param level].
static func _apply_level(rec: Dictionary, level: int, db: RulesDB) -> void:
	var model := CharacterModel.new(rec, db)
	var total := model.total_level()
	var cid := model.primary_class()
	if cid == "" or total == level:
		return
	var log_v: Variant = rec.get("level_log")
	if typeof(log_v) == TYPE_ARRAY and not (log_v as Array).is_empty():
		var entries: Array = log_v
		while total < level:
			total += 1
			entries.append({"n": total, "class": cid, "hp": {"method": "fixed"}, "choices": {}, "at": CharacterStore.now_iso()})
		entries.sort_custom(func(a: Variant, b: Variant) -> bool:
			return Coerce.to_int(_dict(a).get("n"), 0) < Coerce.to_int(_dict(b).get("n"), 0))
		while total > level and not entries.is_empty():
			entries.pop_back()
			total -= 1
		return
	var delta := level - total
	for e: Variant in rec.get("classes", []):
		if typeof(e) == TYPE_DICTIONARY and str((e as Dictionary).get("id", "")) == cid:
			(e as Dictionary)["level"] = maxi(1, Coerce.to_int((e as Dictionary).get("level"), 1) + delta)
			return


## Base scores move so the derived scores become V1's; what a cap keeps out goes in as an increase.
static func _apply_scores(rec: Dictionary, scores: Dictionary, db: RulesDB) -> void:
	var abilities := _dict(rec.get("abilities")).duplicate(true)
	var base := _dict(abilities.get("base")).duplicate()
	var now := CharacterModel.new(rec, db).ability_scores()
	for ab in ABILITIES:
		if scores.has(ab):
			base[ab] = clampi(Coerce.to_int(base.get(ab), 10) + Coerce.to_int(scores[ab], 10) - int(now[ab]), 1, 30)
	abilities["base"] = base
	rec["abilities"] = abilities
	var after := CharacterModel.new(rec, db)
	var rest := {}
	for ab in ABILITIES:
		if scores.has(ab) and after.ability_score(ab) != Coerce.to_int(scores[ab], 10):
			rest[ab] = Coerce.to_int(scores[ab], 10) - after.ability_score(ab)
	if not rest.is_empty():
		var inc := {"level": maxi(1, after.total_level()), "source": "v1", "max": 30}
		inc.merge(rest)
		var list: Array = abilities["increases"] if typeof(abilities.get("increases")) == TYPE_ARRAY else []
		list.append(inc)
		abilities["increases"] = list
		rec["abilities"] = abilities


## V1's used slots per level: pact slots first at their level, the rest as spell slots (each within its maximum; as V1
## has them when a class has no rules data, e.g. a custom Artificer without a table).
static func _apply_slots(st: Dictionary, v1: Variant, model: CharacterModel) -> void:
	var list: Array = v1 if typeof(v1) == TYPE_ARRAY else []
	var slots := model.spell_slots()
	var pact := model.pact_slots()
	var unknown := Array(model.class_ids()).any(func(cid: String) -> bool: return model.db.class_record(cid).is_empty())
	var used := []
	var pact_used := 0
	for i in 9:
		var n := clampi(Coerce.to_int(list[i], 0), 0, 99) if i < list.size() else 0
		if int(pact.get("count", 0)) > 0 and i == int(pact.get("level", 0)) - 1:
			pact_used = mini(n, int(pact["count"]))
			n -= pact_used
		used.append(n if unknown else mini(n, slots[i] if i < slots.size() else 0))
	st["slots_used"] = used
	st["pact_used"] = pact_used


## Equal for the DM: numbers by value, skill, save and condition lists in any order, ability scores per ability.
static func _same(key: String, a: Variant, b: Variant) -> bool:
	if key == "death_saves":
		var x := _dict(a)
		var y := _dict(b)
		return Coerce.to_int(x.get("successes"), 0) == Coerce.to_int(y.get("successes"), 0) \
			and Coerce.to_int(x.get("failures"), 0) == Coerce.to_int(y.get("failures"), 0)
	if key in ["skill_proficiencies", "save_proficiencies", "conditions"]:
		var x := Array(_str_list(a))
		var y := Array(_str_list(b))
		x.sort()
		y.sort()
		return x == y
	if key == "ability_scores":
		var da := _dict(a)
		var db_ := _dict(b)
		for ab in ABILITIES:
			if Coerce.to_int(da.get(ab), 10) != Coerce.to_int(db_.get(ab), 10):
				return false
		return true
	if key == "spell_slots_used":
		var la: Array = a if typeof(a) == TYPE_ARRAY else []
		var lb: Array = b if typeof(b) == TYPE_ARRAY else []
		for i in 9:
			if Coerce.to_int(la[i] if i < la.size() else 0, 0) != Coerce.to_int(lb[i] if i < lb.size() else 0, 0):
				return false
		return true
	if Coerce.to_num(a) != null and Coerce.to_num(b) != null and typeof(a) != TYPE_STRING:
		return is_equal_approx(float(Coerce.to_num(a)), float(Coerce.to_num(b)))
	return Coerce.to_str(a, "") == Coerce.to_str(b, "")


static func _dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}


static func _str_list(v: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	if typeof(v) == TYPE_ARRAY or typeof(v) == TYPE_PACKED_STRING_ARRAY:
		for x: Variant in v:
			out.append(str(x))
	return out
