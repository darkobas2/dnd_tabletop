class_name CharacterRecord
extends RefCounted

## character.json records (ROADMAP §5.2) as data: defaults, versions, the launcher's basics, adoption of a party row.

const FORMAT_PREFIX := "v2-character/"
const VERSION := 1
const FORMAT := "v2-character/1"
const ID_PREFIX := "c_"
const ABILITIES: PackedStringArray = ["STR", "DEX", "CON", "INT", "WIS", "CHA"]
## Placeholder class of an adopted sprite whose file name names none.
const UNKNOWN_CLASS := "custom"

static var _id_rx: RegEx = null


## Every §5.2 key with empty values; [param fields] replace top-level keys.
static func create(id: String, fields: Dictionary = {}) -> Dictionary:
	var scores := {}
	for ab in ABILITIES:
		scores[ab] = 10
	var rec := {
		"format": FORMAT, "rev": 0, "id": id, "ruleset": RulesDB.DEFAULT_RULESET,
		"name": "", "player": "", "sprite": "", "sprite_aliases": [],
		"species": {"id": "", "lineage": ""},
		"background": {"id": "", "increases": {}},
		"abilities": {"base": scores, "increases": []},
		"advancement": {"mode": "milestone", "xp": 0},
		"classes": [],
		"level_log": [],
		# No "saves": the first class's saving throws apply until the DM sets them.
		"proficiencies": {"skills": [], "expertise": [], "armor": [], "weapons": [], "tools": [], "languages": []},
		"feats": [],
		"spells": {},
		"overrides": {"ac": null, "speed": null, "hp_max": null, "hp_bonus_per_level": 0},
		# backstory is shared with V1's sheet (config.json); notes and player_notes stay in the character file.
		"equipment": "", "features_text": "", "backstory": "", "notes": "", "player_notes": "",
		"state": empty_state(),
	}
	for k: Variant in fields:
		rec[str(k)] = Coerce.deep_copy(fields[k])
	rec["id"] = id
	return rec


## state.updated stays "" until the first table sync: that table's creature then seeds the state.
static func empty_state(hp: int = 0) -> Dictionary:
	return {"hp": hp, "hp_temp": 0, "hit_dice_used": {}, "slots_used": [0, 0, 0, 0, 0, 0, 0, 0, 0], "pact_used": 0,
		"arcanum_used": [], "resources_used": {}, "exhaustion": 0, "concentration": null,
		"death_saves": {"successes": 0, "failures": 0}, "conditions": [], "updated": "", "from": ""}


## 1 for this format (also when "format" is missing), N for "v2-character/N", -1 for anything else.
static func version_of(rec: Dictionary) -> int:
	if not rec.has("format"):
		return VERSION
	var f := Coerce.to_str(rec.get("format"), "")
	if not f.begins_with(FORMAT_PREFIX):
		return -1
	var n := f.substr(FORMAT_PREFIX.length())
	return n.to_int() if n.is_valid_int() and n.to_int() > 0 else -1


## Folder-safe ids only ("c_7f3a1c9e"; letters, digits, _ and -).
static func is_valid_id(id: String) -> bool:
	if _id_rx == null:
		_id_rx = RegEx.create_from_string("^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$")
	return _id_rx.search(id) != null


## "Half-Elf" -> "half-elf", "Elf (Wood)" -> "elf-wood".
static func slug(text: String) -> String:
	var out := ""
	var dash := false
	for ch in text.strip_edges().to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			if dash and out != "":
				out += "-"
			out += ch
			dash = false
		else:
			dash = true
	return out


## "half-elf" -> "Half-Elf".
static func display_name(id: String) -> String:
	var parts := PackedStringArray()
	for p in id.split("-", false):
		parts.append(p.capitalize())
	return "-".join(parts)


## The current sprite first, then the earlier ones.
static func sprite_files(rec: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var s := Coerce.to_str(rec.get("sprite"), "")
	if s != "":
		out.append(s)
	var aliases: Variant = rec.get("sprite_aliases")
	for a: Variant in (aliases if typeof(aliases) == TYPE_ARRAY else []):
		if str(a) != "" and not str(a) in out:
			out.append(str(a))
	return out


## A class's name (a casting feat's too: "Magic Initiate").
static func class_label(class_id: String, db: RulesDB) -> String:
	var rec := db.class_record(class_id) if db != null else {}
	if rec.is_empty() and db != null:
		rec = db.feat(class_id)
	return str(rec.get("name", display_name(class_id)))


static func species_label(rec: Dictionary, db: RulesDB) -> String:
	var sp: Dictionary = _dict(rec.get("species"))
	var sid := Coerce.to_str(sp.get("id"), "")
	if sid == "":
		return ""
	var name := str(db.species_record(sid).get("name", display_name(sid))) if db != null else display_name(sid)
	var lin := db.lineage(sid, Coerce.to_str(sp.get("lineage"), "")) if db != null else {}
	return "%s (%s)" % [name, lin["name"]] if lin.has("name") else name


## "Cleric 3" or "Fighter 3 / Wizard 2".
static func classes_label(model: CharacterModel) -> String:
	var parts := PackedStringArray()
	var levels := model.class_levels()
	for cid in model.class_ids():
		if int(levels.get(cid, 0)) > 0:
			parts.append("%s %d" % [class_label(cid, model.db), int(levels[cid])])
	return " / ".join(parts)


## {name, player, ruleset, species, lineage, class, level, level_locked (a level log or multiclass), hp_max / ac (entered
## values, -1 = from the rules), sprite}.
static func basics(rec: Dictionary, model: CharacterModel) -> Dictionary:
	var sp: Dictionary = _dict(rec.get("species"))
	var over: Dictionary = _dict(rec.get("overrides"))
	var levels := model.class_levels()
	var log_v: Variant = rec.get("level_log")
	var has_log := typeof(log_v) == TYPE_ARRAY and not (log_v as Array).is_empty()
	return {
		"name": Coerce.to_str(rec.get("name"), ""), "player": Coerce.to_str(rec.get("player"), ""),
		"ruleset": model.ruleset_id(), "species": Coerce.to_str(sp.get("id"), ""),
		"lineage": Coerce.to_str(sp.get("lineage"), ""), "class": model.primary_class(),
		"level": maxi(1, model.total_level()), "level_locked": has_log or levels.size() > 1,
		"hp_max": Coerce.to_int(over.get("hp_max"), -1) if Coerce.to_num(over.get("hp_max")) != null else -1,
		"ac": Coerce.to_int(over.get("ac"), -1) if Coerce.to_num(over.get("ac")) != null else -1,
		"sprite": Coerce.to_str(rec.get("sprite"), ""),
	}


## A copy with the basics in [param b] applied; the old sprite goes to sprite_aliases (maps showing it still find the
## character); class and level only while no level log decides them.
static func with_basics(rec: Dictionary, b: Dictionary) -> Dictionary:
	var out := rec.duplicate(true)
	for k in ["name", "player", "ruleset"]:
		if b.has(k):
			out[k] = Coerce.to_str(b[k], "").strip_edges()
	if b.has("species"):
		var sp: Dictionary = _dict(out.get("species")).duplicate()
		var sid := Coerce.to_str(b["species"], "")
		if sid != Coerce.to_str(sp.get("id"), ""):
			sp.erase("ability_choices")
			sp["lineage"] = ""
		sp["id"] = sid
		if b.has("lineage"):
			sp["lineage"] = Coerce.to_str(b["lineage"], "")
		out["species"] = sp
	var log_v: Variant = out.get("level_log")
	var has_log := typeof(log_v) == TYPE_ARRAY and not (log_v as Array).is_empty()
	if (b.has("class") or b.has("level")) and not has_log:
		var classes: Array = out["classes"] if typeof(out.get("classes")) == TYPE_ARRAY else []
		if classes.size() <= 1:
			var entry := {}
			if classes.size() == 1 and typeof(classes[0]) == TYPE_DICTIONARY:
				entry = (classes[0] as Dictionary).duplicate()
			var cid := Coerce.to_str(b.get("class", entry.get("id", "")), "")
			if cid != Coerce.to_str(entry.get("id"), ""):
				entry["subclass"] = ""
			entry["id"] = cid
			entry["level"] = clampi(Coerce.to_int(b.get("level", entry.get("level", 1)), 1), 1, 20)
			out["classes"] = [entry] if cid != "" else []
	var over: Dictionary = _dict(out.get("overrides")).duplicate()
	for k in ["hp_max", "ac"]:
		if b.has(k):
			var v := Coerce.to_int(b[k], -1)
			if v < 0 or (k == "hp_max" and v < 1):
				over[k] = null # from the rules
			else:
				over[k] = v
	out["overrides"] = over
	if b.has("sprite"):
		var new_sprite := Coerce.to_str(b["sprite"], "")
		var old := Coerce.to_str(out.get("sprite"), "")
		var aliases: Array = []
		if typeof(out.get("sprite_aliases")) == TYPE_ARRAY:
			aliases = (out["sprite_aliases"] as Array).duplicate()
		if old != "" and old != new_sprite and not old in aliases:
			aliases.append(old)
		aliases.erase(new_sprite)
		out["sprite"] = new_sprite
		out["sprite_aliases"] = aliases
	return out


## A character for a V1 party row: name, level, HP and AC copied, class and species read from the file name
## ("Elf_Cleric2.png"); links["*"] remembers what the row gave every map.
static func from_party_row(id: String, file: String, entry: Dictionary, db: RulesDB) -> Dictionary:
	var name := Coerce.to_str(entry.get("name"), "").strip_edges()
	if name == "":
		name = NameUtils.extract_creature_name(file)
	var level := clampi(Coerce.to_int(entry.get("level"), 1), 1, 20)
	var hp := maxi(1, Coerce.to_int(entry.get("hp"), 20))
	var guess := PartyCatalog.parse(file)
	var cid := class_id_for(str(guess["class"]), db)
	var rec := create(id, {
		"ruleset": db.id if db != null and db.id != "" else RulesDB.DEFAULT_RULESET,
		"name": name, "sprite": file,
		"species": {"id": species_id_for(str(guess["race"]), db), "lineage": ""},
		"classes": [{"id": cid if cid != "" else UNKNOWN_CLASS, "subclass": "", "level": level}],
	})
	rec["overrides"]["hp_max"] = hp
	rec["overrides"]["ac"] = clampi(Coerce.to_int(entry.get("ac"), 10), 0, 30)
	rec["state"]["hp"] = hp
	var model := CharacterModel.new(rec, db)
	rec["links"] = {CharacterLink.ANY_TABLE: {"fields": {"name": name, "hp_max": model.hp_max(), "ac": model.armor_class(),
		"speed": maxi(0, model.speed()), "initiative_modifier": model.initiative_bonus()}}}
	return rec


## A class id for a class name: the ruleset's own id, else the name's slug ("Artificer" -> "artificer", custom).
static func class_id_for(name: String, db: RulesDB) -> String:
	if name == "":
		return ""
	if db != null:
		for cid in db.class_ids():
			if str(db.class_record(cid).get("name", "")).to_lower() == name.to_lower():
				return cid
	return slug(name)


static func species_id_for(name: String, db: RulesDB) -> String:
	if name == "":
		return ""
	if db != null:
		for sid in db.species_ids():
			if str(db.species_record(sid).get("name", "")).to_lower() == name.to_lower() or sid == slug(name):
				return sid
	return slug(name)


static func _dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}
