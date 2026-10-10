class_name RulesDB
extends RefCounted

## One ruleset's SRD data (res://data/rules/<id>/) with the DM's custom content (BASE/_rules_custom/*.json) merged in.

const DATA_DIR := "res://data/rules"
const DEFAULT_RULESET := "srd-5.2.1"
const CUSTOM_FOLDER := "_rules_custom"
## Custom files may use "races" for species.
const KINDS := ["classes", "subclasses", "features", "spells", "species", "backgrounds", "feats", "weapons"]
const ABILITIES := ["STR", "DEX", "CON", "INT", "WIS", "CHA"]

var id := ""
var edition := ""
## ruleset.json: tables (xp, proficiency_bonus, multiclass) and the edition switches under "rules".
var info: Dictionary = {}
var classes: Dictionary = {}
var subclasses: Dictionary = {}
var features: Dictionary = {}
var spells: Dictionary = {}
var species: Dictionary = {}
var backgrounds: Dictionary = {}
var feats: Dictionary = {}
var weapons: Dictionary = {}
var custom_files := PackedStringArray()
## Load problems (missing files, bad JSON, bad custom records); never fatal.
var errors := PackedStringArray()

var _order: Dictionary = {}
var _monsters: MonsterIndex = null
## The custom files' "monsters" lists: [{file, list}].
var _custom_monsters: Array = []

static var _cache: Dictionary = {}


## Ruleset ids shipped in res://data/rules.
static func available() -> PackedStringArray:
	var out := PackedStringArray()
	var dir := DirAccess.open(DATA_DIR)
	if dir == null:
		return out
	for d in dir.get_directories():
		if FileAccess.file_exists(DATA_DIR.path_join(d).path_join("ruleset.json")):
			out.append(d)
	out.sort()
	return out


## Cached per ruleset and custom folder; reloads when a custom file changes. custom_dir "" = BASE/_rules_custom,
## "-" = no custom content.
static func load_ruleset(ruleset_id: String = DEFAULT_RULESET, custom_dir: String = "") -> RulesDB:
	var dir := default_custom_dir() if custom_dir == "" else ("" if custom_dir == "-" else custom_dir)
	var files := _custom_list(dir)
	var key := "%s|%s" % [ruleset_id, dir]
	var sig := _signature(files)
	var hit: RulesDB = _cache.get(key)
	if hit != null and hit.get_meta("signature", "") == sig:
		return hit
	var db := RulesDB.new()
	db._load(ruleset_id, files)
	db.set_meta("signature", sig)
	_cache[key] = db
	return db


static func default_custom_dir() -> String:
	return ConfigManager.get_base_dir().path_join(CUSTOM_FOLDER)


static func clear_cache() -> void:
	_cache.clear()


func is_loaded() -> bool:
	return not info.is_empty()


func class_record(class_id: String) -> Dictionary:
	return classes.get(class_id, {})


func class_ids() -> PackedStringArray:
	return PackedStringArray(_order.get("classes", []))


func subclass_record(subclass_id: String) -> Dictionary:
	return subclasses.get(subclass_id, {})


func subclass_ids_for(class_id: String) -> PackedStringArray:
	var out := PackedStringArray()
	for sid: String in _order.get("subclasses", []):
		if str(subclasses[sid].get("class", "")) == class_id:
			out.append(sid)
	return out


func feature(feature_id: String) -> Dictionary:
	return features.get(feature_id, {})


func spell(spell_id: String) -> Dictionary:
	return spells.get(spell_id, {})


func weapon(weapon_id: String) -> Dictionary:
	return weapons.get(weapon_id, {})


func weapon_ids() -> PackedStringArray:
	return PackedStringArray(_order.get("weapons", []))


func spell_ids() -> PackedStringArray:
	return PackedStringArray(_order.get("spells", []))


## Spells on a class list up to spell level [param up_to] (cantrips are level 0), in level order.
func spells_for_class(class_id: String, up_to: int = 9) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for sid: String in _order.get("spells", []):
		var s: Dictionary = spells[sid]
		if int(s.get("level", 0)) <= up_to and class_id in s.get("classes", []):
			out.append(s)
	return out


func species_record(species_id: String) -> Dictionary:
	return species.get(species_id, {})


func species_ids() -> PackedStringArray:
	return PackedStringArray(_order.get("species", []))


## A lineage, ancestry or subrace of a species; {} when unknown.
func lineage(species_id: String, lineage_id: String) -> Dictionary:
	for l: Dictionary in species_record(species_id).get("lineages", []):
		if str(l.get("id", "")) == lineage_id:
			return l
	return {}


func background(background_id: String) -> Dictionary:
	return backgrounds.get(background_id, {})


func feat(feat_id: String) -> Dictionary:
	return feats.get(feat_id, {})


func ids_of(kind: String) -> PackedStringArray:
	return PackedStringArray(_order.get(kind, []))


## The class table row for a class level (1..20); {} when out of range.
func level_row(class_id: String, level: int) -> Dictionary:
	var levels: Array = class_record(class_id).get("levels", [])
	if level < 1 or level > levels.size():
		return {}
	return levels[level - 1]


## The subclass row at exactly that class level; {} when it has none.
func subclass_level_row(subclass_id: String, level: int) -> Dictionary:
	for row: Dictionary in subclass_record(subclass_id).get("levels", []):
		if int(row.get("level", 0)) == level:
			return row
	return {}


## An edition switch from ruleset.json "rules".
func rule(key: String, def: Variant = null) -> Variant:
	var rules: Dictionary = info.get("rules", {})
	return rules.get(key, def)


func max_level() -> int:
	return int(info.get("max_level", 20))


func proficiency_bonus(total_level: int) -> int:
	var table: Array = info.get("proficiency_bonus", [])
	if table.is_empty():
		return 2 + floori((maxi(total_level, 1) - 1) / 4.0)
	return int(table[clampi(total_level, 1, table.size()) - 1])


## XP a character needs to reach [param level].
func xp_for_level(level: int) -> int:
	var table: Array = info.get("xp", [])
	if table.is_empty():
		return 0
	return int(table[clampi(level, 1, table.size()) - 1])


func level_for_xp(xp: int) -> int:
	var table: Array = info.get("xp", [])
	var lvl := 1
	for i in table.size():
		if xp >= int(table[i]):
			lvl = i + 1
	return lvl


func skill_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for s: Dictionary in info.get("skills", []):
		out.append(str(s.get("id", "")))
	return out


func skill_ability(skill_id: String) -> String:
	for s: Dictionary in info.get("skills", []):
		if str(s.get("id", "")) == skill_id:
			return str(s.get("ability", ""))
	return ""


func skill_name(skill_id: String) -> String:
	for s: Dictionary in info.get("skills", []):
		if str(s.get("id", "")) == skill_id:
			return str(s.get("name", skill_id))
	return skill_id


## Fixed hit points per level after the first (d6 = 4, d8 = 5, d10 = 6, d12 = 7).
func hit_die_fixed(die: int) -> int:
	var table: Dictionary = info.get("hit_die_fixed", {})
	return int(table.get(str(die), floori(die / 2.0) + 1))


## The Multiclass Spellcaster row for a combined caster level (zeros below 1).
func multiclass_slots(caster_level: int) -> PackedInt32Array:
	var table: Array = (info.get("multiclass", {}) as Dictionary).get("slots", [])
	if caster_level < 1 or table.is_empty():
		return PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0])
	return PackedInt32Array(table[mini(caster_level, table.size()) - 1])


func attribution() -> String:
	return str(info.get("attribution", ""))


## Monster stat blocks (monsters.json, then the custom files' "monsters"), read on first use.
func monster_index() -> MonsterIndex:
	if _monsters == null:
		_monsters = MonsterIndex.load_from(DATA_DIR.path_join(id).path_join("monsters.json"), _custom_monsters)
		errors.append_array(_monsters.errors)
	return _monsters


## A monster by id or name; {} when unknown.
func monster(id_or_name: String) -> Dictionary:
	return monster_index().find(id_or_name)


func monster_ids() -> PackedStringArray:
	return monster_index().ids()


## Monsters of challenge rating [param min_cr] up to [param max_cr] (< 0: exactly min_cr), by CR then name.
func monsters_by_cr(min_cr: float, max_cr: float = -1.0) -> Array[Dictionary]:
	return monster_index().by_cr(min_cr, max_cr)


## Best name matches first (MonsterIndex.search); filters: cr_min, cr_max, type, size, limit.
func search_monsters(query: String, filters: Dictionary = {}) -> Array[Dictionary]:
	return monster_index().search(query, filters)


func _load(ruleset_id: String, custom: PackedStringArray) -> void:
	id = ruleset_id
	var folder := DATA_DIR.path_join(ruleset_id)
	var ruleset: Variant = _read(folder.path_join("ruleset.json"))
	if typeof(ruleset) != TYPE_DICTIONARY:
		errors.append("unknown ruleset %s" % ruleset_id)
		return
	info = ruleset
	edition = str(info.get("edition", ""))
	for kind: String in KINDS:
		var file := folder.path_join(kind + ".json")
		if kind == "species" and not FileAccess.file_exists(file):
			file = folder.path_join("races.json")
		var records: Variant = _read(file)
		if typeof(records) != TYPE_ARRAY:
			errors.append("%s: missing or not a list" % file)
			continue
		for rec: Variant in records:
			_put(kind, rec)
	for path in custom:
		_merge_custom(path)


func _put(kind: String, rec: Variant) -> bool:
	if typeof(rec) != TYPE_DICTIONARY or typeof((rec as Dictionary).get("id")) != TYPE_STRING:
		return false
	var table: Dictionary = get(kind)
	var rid: String = rec["id"]
	if not table.has(rid):
		if not _order.has(kind):
			_order[kind] = []
		(_order[kind] as Array).append(rid)
	table[rid] = rec
	return true


func _merge_custom(path: String) -> void:
	var data: Variant = _read(path)
	var fname := path.get_file()
	if typeof(data) != TYPE_DICTIONARY:
		errors.append("%s: not a JSON object" % fname)
		return
	var d: Dictionary = data
	var targets: Variant = d.get("rulesets", d.get("ruleset", null))
	if targets != null:
		var list: Array = targets if typeof(targets) == TYPE_ARRAY else [targets]
		if not (id in list or edition in list):
			return
	custom_files.append(fname)
	for key: String in d:
		if key == "monsters":
			if typeof(d[key]) == TYPE_ARRAY:
				_custom_monsters.append({"file": fname, "list": d[key]})
			else:
				errors.append("%s: monsters is not a list" % fname)
			continue
		var kind := "species" if key == "races" else key
		if not kind in KINDS:
			continue
		if typeof(d[key]) != TYPE_ARRAY:
			errors.append("%s: %s is not a list" % [fname, key])
			continue
		for rec: Variant in d[key]:
			if typeof(rec) != TYPE_DICTIONARY or typeof((rec as Dictionary).get("id")) != TYPE_STRING \
					or str(rec["id"]).strip_edges() == "":
				errors.append("%s: %s entry without an id" % [fname, key])
				continue
			var r: Dictionary = (rec as Dictionary).duplicate(true)
			r["custom"] = true
			r["source"] = fname
			if not r.has("name"):
				r["name"] = r["id"]
			_normalize_custom(kind, r)
			_put(kind, r)
			if kind == "subclasses":
				var parent: Dictionary = class_record(str(r.get("class", "")))
				if not parent.is_empty():
					if not parent.has("subclasses"):
						parent["subclasses"] = []
					if not r["id"] in parent["subclasses"]:
						(parent["subclasses"] as Array).append(r["id"])


func _normalize_custom(kind: String, r: Dictionary) -> void:
	match kind:
		"classes":
			r["hit_die"] = Coerce.to_int(r.get("hit_die"), 8)
			var levels: Array = r.get("levels", []) if typeof(r.get("levels")) == TYPE_ARRAY else []
			for i in range(levels.size(), max_level()):
				levels.append({"level": i + 1, "features": []})
			for i in levels.size():
				if typeof(levels[i]) != TYPE_DICTIONARY:
					levels[i] = {"level": i + 1, "features": []}
			r["levels"] = levels
			if not r.has("subclass_level"):
				r["subclass_level"] = Coerce.to_int(rule("subclass_level"), 3)
			if typeof(r.get("saves")) != TYPE_ARRAY:
				r["saves"] = []
		"spells":
			r["level"] = clampi(Coerce.to_int(r.get("level"), 0), 0, 9)
			if typeof(r.get("classes")) != TYPE_ARRAY:
				r["classes"] = []
		"subclasses":
			if typeof(r.get("levels")) != TYPE_ARRAY:
				r["levels"] = []


static func _read(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		return null
	# Rules data holds integers only; Godot parses every JSON number as float.
	return JsonCodec.integral_floats_to_ints(json.data)


static func _custom_list(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	if dir == "" or not DirAccess.dir_exists_absolute(dir):
		return out
	for f in DirAccess.get_files_at(dir):
		if f.get_extension().to_lower() == "json":
			out.append(dir.path_join(f))
	out.sort()
	return out


static func _signature(files: PackedStringArray) -> String:
	var parts := PackedStringArray()
	for f in files:
		parts.append("%s:%d:%d" % [f, FileAccess.get_modified_time(f), FileAccess.get_size(f)])
	return ";".join(parts)
