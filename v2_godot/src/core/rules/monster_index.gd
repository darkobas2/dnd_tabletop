class_name MonsterIndex
extends RefCounted

## A ruleset's monster stat blocks (the SRD's, then the DM's custom ones) by id, name, challenge rating or search.

const SIZES: PackedStringArray = ["Tiny", "Small", "Medium", "Large", "Huge", "Gargantuan"]
const ABILITIES: PackedStringArray = ["STR", "DEX", "CON", "INT", "WIS", "CHA"]

## id -> record
var records: Dictionary = {}
var errors := PackedStringArray()

var _order := PackedStringArray()
var _by_name: Dictionary = {}

static var _word_re: RegEx = null
static var _non_word_re: RegEx = null


## [param custom]: [{file, list}] — the "monsters" lists of the custom content files, merged by id after the SRD's.
static func load_from(file: String, custom: Array = []) -> MonsterIndex:
	var index := MonsterIndex.new()
	var data: Variant = _read_json(file)
	if typeof(data) == TYPE_ARRAY:
		for rec: Variant in data:
			index._put(rec)
	elif FileAccess.file_exists(file):
		index.errors.append("%s: not a list" % file)
	for part: Dictionary in custom:
		var fname := str(part.get("file", ""))
		for rec: Variant in part.get("list", []):
			if typeof(rec) != TYPE_DICTIONARY or Coerce.to_str((rec as Dictionary).get("id"), "").strip_edges() == "":
				index.errors.append("%s: monsters entry without an id" % fname)
				continue
			var r: Dictionary = (rec as Dictionary).duplicate(true)
			r["custom"] = true
			r["source"] = fname
			index._put(normalized(r))
	return index


## A custom record filled up to the shape of the SRD's (numbers as integers, abilities and saves complete).
static func normalized(r: Dictionary) -> Dictionary:
	if not r.has("name"):
		r["name"] = r["id"]
	for k in ["ac", "hp"]:
		r[k] = maxi(Coerce.to_int(r.get(k), 10), 1 if k == "hp" else 0)
	if typeof(r.get("abilities")) != TYPE_DICTIONARY:
		r["abilities"] = {}
	var abilities: Dictionary = r["abilities"]
	for ab in ABILITIES:
		abilities[ab] = Coerce.to_int(abilities.get(ab), 10)
	var saves: Dictionary = r["saves"] if typeof(r.get("saves")) == TYPE_DICTIONARY else {}
	for ab in ABILITIES:
		saves[ab] = Coerce.to_int(saves.get(ab), modifier(abilities[ab]))
	r["saves"] = saves
	if typeof(r.get("speed")) != TYPE_DICTIONARY:
		r["speed"] = {"walk": Coerce.to_int(r.get("speed"), 30)}
	var size_name := Coerce.to_str(r.get("size"), "Medium").capitalize()
	r["size"] = size_name if size_name in SIZES else "Medium"
	r["cr"] = Coerce.to_str(r.get("cr"), "0")
	r["type"] = Coerce.to_str(r.get("type"), "").to_lower()
	return r


static func modifier(score: int) -> int:
	return floori((score - 10) / 2.0)


## "1/4" -> 0.25; -1.0 when it is no challenge rating.
static func cr_value(cr: Variant) -> float:
	var s := Coerce.to_str(cr, "").strip_edges()
	if s.contains("/"):
		var parts := s.split("/")
		var den := Coerce.to_float(parts[1], 0.0)
		return Coerce.to_float(parts[0], 0.0) / den if den > 0.0 else -1.0
	return Coerce.to_float(s, -1.0) if s.is_valid_float() else -1.0


## The id a monster name has: "Will-o'-Wisp" -> "will-o-wisp".
static func id_for(text: String) -> String:
	if _non_word_re == null:
		_non_word_re = RegEx.create_from_string("[^a-z0-9]+")
	var t := text.to_lower().replace("'", "").replace("\u2019", "")
	return _non_word_re.sub(t, "-", true).trim_prefix("-").trim_suffix("-")


func ids() -> PackedStringArray:
	return _order.duplicate()


func count() -> int:
	return _order.size()


## By id, else by name (any case, "Goblin Warrior" or "goblin warrior"); {} when unknown.
func find(id_or_name: String) -> Dictionary:
	if records.has(id_or_name):
		return records[id_or_name]
	var key := id_for(id_or_name)
	if records.has(key):
		return records[key]
	return records.get(_by_name.get(id_or_name.strip_edges().to_lower(), ""), {})


## Monsters of challenge rating [param min_cr] up to [param max_cr] (< 0: only min_cr), by CR then name.
func by_cr(min_cr: float, max_cr: float = -1.0) -> Array[Dictionary]:
	var hi := min_cr if max_cr < 0.0 else max_cr
	var out: Array[Dictionary] = []
	for id in _order:
		var v := cr_value(records[id].get("cr"))
		if v >= min_cr - 0.001 and v <= hi + 0.001:
			out.append(records[id])
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _cr_then_name(a, b))
	return out


## Every word of [param query] starts a word of the name, type or tags (the whole query may also sit inside the name);
## best first: the exact name, a name starting with the query, a word match, a match inside the name, a type or tag
## match. Filters: cr_min, cr_max, type, size, limit.
func search(query: String, filters: Dictionary = {}) -> Array[Dictionary]:
	var q := query.strip_edges().to_lower()
	var words := _words(q)
	var cr_min := Coerce.to_float(filters.get("cr_min"), -1.0)
	var cr_max := Coerce.to_float(filters.get("cr_max"), 1000.0)
	var type := Coerce.to_str(filters.get("type"), "").to_lower()
	var size_f := Coerce.to_str(filters.get("size"), "").to_lower()
	var ranked: Array = []
	for id in _order:
		var r: Dictionary = records[id]
		var v := cr_value(r.get("cr"))
		if (cr_min >= 0.0 and v < cr_min - 0.001) or v > cr_max + 0.001:
			continue
		if type != "" and str(r.get("type", "")) != type:
			continue
		if size_f != "" and str(r.get("size", "")).to_lower() != size_f:
			continue
		var rank := 0 if q == "" else _rank(r, q, words)
		if rank >= 0:
			ranked.append([rank, v, str(r.get("name", "")), r])
	ranked.sort_custom(func(a: Array, b: Array) -> bool: return a.slice(0, 3) < b.slice(0, 3))
	var limit := Coerce.to_int(filters.get("limit"), 0)
	var out: Array[Dictionary] = []
	for row: Array in ranked:
		out.append(row[3])
		if limit > 0 and out.size() >= limit:
			break
	return out


func _rank(r: Dictionary, q: String, words: PackedStringArray) -> int:
	var name := str(r.get("name", "")).to_lower()
	if name == q or str(r.get("id", "")) == q:
		return 0
	if name.begins_with(q):
		return 1
	var name_words := _words(name)
	var other := _words("%s %s %s" % [r.get("type", ""), r.get("tags", ""), r.get("swarm", "")])
	var in_name := true
	var anywhere := true
	for w in words:
		var hit_name := _starts_any(name_words, w)
		in_name = in_name and hit_name
		anywhere = anywhere and (hit_name or _starts_any(other, w))
	if in_name:
		return 2
	if name.contains(q):
		return 3
	return 4 if anywhere else -1


static func _starts_any(words: PackedStringArray, prefix: String) -> bool:
	for w in words:
		if w.begins_with(prefix):
			return true
	return false


static func _words(text: String) -> PackedStringArray:
	if _word_re == null:
		_word_re = RegEx.create_from_string("[a-z0-9]+")
	var out := PackedStringArray()
	for m in _word_re.search_all(text.to_lower().replace("'", "")):
		out.append(m.get_string())
	return out


static func _cr_then_name(a: Dictionary, b: Dictionary) -> bool:
	var ca := cr_value(a.get("cr"))
	var cb := cr_value(b.get("cr"))
	if not is_equal_approx(ca, cb):
		return ca < cb
	return str(a.get("name", "")).naturalnocasecmp_to(str(b.get("name", ""))) < 0


static func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		return null
	# Godot parses every JSON number as float; the data holds integers only.
	return JsonCodec.integral_floats_to_ints(json.data)


func _put(rec: Variant) -> void:
	if typeof(rec) != TYPE_DICTIONARY or typeof((rec as Dictionary).get("id")) != TYPE_STRING:
		return
	var r: Dictionary = rec
	var rid: String = r["id"]
	if not records.has(rid):
		_order.append(rid)
	records[rid] = r
	_by_name[str(r.get("name", rid)).to_lower()] = rid
