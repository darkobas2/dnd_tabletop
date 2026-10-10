class_name CharacterStore
extends RefCounted

## BASE/_characters/<id>/character.json (git-ignored): atomic read-modify-writes through ConfigManager that keep unknown
## keys and number literals, never overwrite an unreadable or newer-format file, and count writes in "rev".

const FOLDER := "_characters"
const FILE := "character.json"

static var last_error: String = ""
## The record as written by the last successful create() / modify().
static var last_record: Dictionary = {}
## Files list() skipped (unreadable, not a character).
static var last_errors: PackedStringArray = PackedStringArray()


static func root_dir() -> String:
	return ConfigManager.get_base_dir().path_join(FOLDER)


## Off while a test run protects the real asset tree (DND_ASSETS_READONLY, no redirected base).
static func is_enabled() -> bool:
	return ConfigManager.base_dir_override != "" or not OS.has_environment(ConfigManager.ASSETS_READONLY_ENV)


static func path_for(id: String) -> String:
	return root_dir().path_join(id).path_join(FILE)


## Every readable character, by name, then sprite (natural order), then id.
static func list() -> Array[Dictionary]:
	last_errors = PackedStringArray()
	var out: Array[Dictionary] = []
	var root := root_dir()
	if not is_enabled() or not DirAccess.dir_exists_absolute(root):
		return out
	for d in DirAccess.get_directories_at(root):
		if not CharacterRecord.is_valid_id(d) or not FileAccess.file_exists(path_for(d)):
			continue
		var r := load_record(d)
		if r["ok"]:
			out.append(r["data"])
		else:
			last_errors.append(str(r["error"]))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var c := str(a.get("name", "")).naturalnocasecmp_to(str(b.get("name", "")))
		if c == 0:
			c = str(a.get("sprite", "")).get_basename().naturalnocasecmp_to(str(b.get("sprite", "")).get_basename())
		return c < 0 if c != 0 else str(a["id"]) < str(b["id"]))
	return out


## {ok, exists, data, error, read_only (a newer format), transient (mid-write), foreign}; the folder name is the id.
static func load_record(id: String) -> Dictionary:
	var out := {"ok": false, "exists": false, "data": {}, "error": "", "read_only": false, "transient": false, "foreign": false}
	if not is_enabled():
		out["error"] = "The character store is off during test runs"
		return out
	if not CharacterRecord.is_valid_id(id):
		out["error"] = "Invalid character id %s" % id
		return out
	var r := ConfigManager.read_json(path_for(id))
	if not r["ok"]:
		out["error"] = str(r["error"])
		out["exists"] = true
		out["transient"] = r["transient"]
		return out
	if not r["exists"]:
		out["error"] = "No character %s" % id
		return out
	out["exists"] = true
	var data: Dictionary = r["data"]
	var v := CharacterRecord.version_of(data)
	if v < 0:
		out["error"] = "%s is not a character file (format %s)" % [path_for(id), str(data.get("format"))]
		out["foreign"] = true
		return out
	data["id"] = id
	out["ok"] = true
	out["data"] = data
	out["read_only"] = v > CharacterRecord.VERSION
	return out


## The character using [param file] as its sprite, else one that used it before (sprite_aliases); {} when none.
static func find_by_sprite(file: String, records: Array[Dictionary]) -> Dictionary:
	if file == "":
		return {}
	for r in records:
		if Coerce.to_str(r.get("sprite"), "") == file:
			return r
	for r in records:
		if file in CharacterRecord.sprite_files(r):
			return r
	return {}


## "c_" + 8 random hex digits, never derived from the name.
static func new_id() -> String:
	var crypto := Crypto.new()
	for i in 20:
		var id := CharacterRecord.ID_PREFIX + crypto.generate_random_bytes(4).hex_encode()
		if not DirAccess.dir_exists_absolute(root_dir().path_join(id)):
			return id
	return CharacterRecord.ID_PREFIX + crypto.generate_random_bytes(8).hex_encode()


## A new record (CharacterRecord.create; a new id unless fields.id) as written; {} on failure (last_error).
static func create(fields: Dictionary = {}) -> Dictionary:
	last_record = {}
	if not _writable():
		return {}
	var id := Coerce.to_str(fields.get("id"), "")
	if id == "":
		id = new_id()
	if not CharacterRecord.is_valid_id(id):
		last_error = "Invalid character id %s" % id
		return {}
	var path := path_for(id)
	if FileAccess.file_exists(path):
		last_error = "Character %s already exists" % id
		return {}
	var rec := CharacterRecord.create(id, fields)
	rec["rev"] = 1
	var err := ConfigManager.write_json_atomic(path, rec)
	if err != OK:
		last_error = ConfigManager.last_error
		return {}
	last_record = rec
	return rec


## [param change] gets a copy of the record and returns the new one (unchanged: no write; else rev + 1).
## ERR_FILE_NOT_FOUND, ERR_BUSY (mid-write), ERR_FILE_CORRUPT, ERR_FILE_UNRECOGNIZED, ERR_UNAVAILABLE (newer format or
## store off), ERR_UNAUTHORIZED (not git-ignored).
static func modify(id: String, change: Callable) -> Error:
	last_record = {}
	if not _writable():
		return ERR_UNAUTHORIZED if is_enabled() else ERR_UNAVAILABLE
	var r := load_record(id)
	if not r["ok"]:
		last_error = str(r["error"])
		if not r["exists"]:
			return ERR_FILE_NOT_FOUND
		if r["transient"]:
			return ERR_BUSY
		return ERR_FILE_UNRECOGNIZED if r["foreign"] else ERR_FILE_CORRUPT
	if r["read_only"]:
		last_error = "%s was written by a newer version of the app; it is only read" % path_for(id)
		return ERR_UNAVAILABLE
	var before: Dictionary = r["data"]
	var result: Variant = change.call(before.duplicate(true))
	if typeof(result) != TYPE_DICTIONARY:
		last_error = "modify(%s): the change returned no record" % id
		return ERR_INVALID_PARAMETER
	var after: Dictionary = result
	if JSON.stringify(after) == JSON.stringify(before):
		last_record = before
		return OK
	if not after.has("format"):
		after["format"] = CharacterRecord.FORMAT
	after["id"] = id
	after["rev"] = Coerce.to_int(before.get("rev"), 0) + 1
	var err := ConfigManager.write_json_atomic(path_for(id), after)
	if err != OK:
		last_error = ConfigManager.last_error
		return err
	last_record = after
	return OK


## Top-level keys replaced (null removes).
static func update(id: String, patch: Dictionary) -> Error:
	return modify(id, func(rec: Dictionary) -> Dictionary:
		for k: Variant in patch:
			if patch[k] == null:
				rec.erase(str(k))
			else:
				rec[str(k)] = Coerce.deep_copy(patch[k])
		return rec)


## Merged into "state" with state.updated (UTC) and state.from (the table it came from).
static func update_state(id: String, patch: Dictionary, from: String = "") -> Error:
	return modify(id, func(rec: Dictionary) -> Dictionary:
		var st: Dictionary = rec["state"] if typeof(rec.get("state")) == TYPE_DICTIONARY else {}
		for k: Variant in patch:
			st[str(k)] = Coerce.deep_copy(patch[k])
		st["updated"] = now_iso()
		if from != "":
			st["from"] = from
		rec["state"] = st
		return rec)


## Rolling character.json.bak-<unix> before an edit of the basics.
static func backup(id: String) -> Error:
	if not _writable():
		return ERR_UNAVAILABLE
	var err := ConfigManager.write_backup(path_for(id))
	if err != OK:
		last_error = ConfigManager.last_error
	return err


## Enabled V1 party rows (player_sprites) whose sprite no character uses: [{file, entry}] in file order.
static func adoptable_rows(adventure_dir: String, records: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var sprites: Variant = ConfigManager.load_adventure(adventure_dir).get("player_sprites")
	if typeof(sprites) != TYPE_DICTIONARY:
		return out
	for key: Variant in sprites:
		var entry: Variant = sprites[key]
		if typeof(entry) != TYPE_DICTIONARY or not Coerce.to_bool((entry as Dictionary).get("enabled"), true):
			continue
		if find_by_sprite(str(key), records).is_empty():
			out.append({"file": str(key), "entry": entry})
	return out


## One character per adoptable row (CharacterRecord.from_party_row), completed from a V1 sheet the DM filled in for its
## sprite on one of the adventure's maps (v1_sheets); no config is written. {created, error}.
static func adopt_party(adventure_dir: String, ruleset: String = RulesDB.DEFAULT_RULESET) -> Dictionary:
	var out := {"created": [] as Array[Dictionary], "error": ""}
	var db := RulesDB.load_ruleset(ruleset)
	var sheets := v1_sheets(adventure_dir)
	for row in adoptable_rows(adventure_dir, list()):
		var rec := CharacterRecord.from_party_row(new_id(), row["file"], row["entry"], db)
		if sheets.has(row["file"]):
			rec = CharacterLink.with_v1_sheet(rec, sheets[row["file"]], db)
		var written := create(rec)
		if written.is_empty():
			out["error"] = last_error
			break
		(out["created"] as Array).append(written)
	return out


## sprite file -> the V1 character sheet of a player creature showing it in the adventure's config.json or one of its
## map folders' (the most recently written file wins). Sheets naming a character are this app's own and skipped.
static func v1_sheets(adventure_dir: String) -> Dictionary:
	var files := PackedStringArray([adventure_dir.path_join(ConfigManager.CONFIG_FILE)])
	for d in DirAccess.get_directories_at(adventure_dir):
		if not d.begins_with("_") and not d.begins_with("."):
			files.append(adventure_dir.path_join(d).path_join(ConfigManager.CONFIG_FILE))
	var found := {} # sprite -> [mtime, sheet]
	for f in files:
		if not FileAccess.file_exists(f):
			continue
		var parsed := JsonCodec.parse(FileAccess.get_file_as_string(f))
		if not parsed["ok"] or typeof(parsed["data"]) != TYPE_DICTIONARY:
			continue
		var mtime := FileAccess.get_modified_time(f)
		var creatures: Variant = (parsed["data"] as Dictionary).get("creatures")
		for c: Variant in (creatures if typeof(creatures) == TYPE_ARRAY else []):
			if typeof(c) != TYPE_DICTIONARY or not Coerce.to_bool((c as Dictionary).get("is_player"), false):
				continue
			var sheet: Variant = (c as Dictionary).get("character_sheet")
			if typeof(sheet) != TYPE_DICTIONARY or Coerce.to_str((sheet as Dictionary).get(CharacterLink.ID_KEY), "") != "" \
					or not Array(CharacterLink.V1_SHEET_KEYS).any(func(k: String) -> bool: return (sheet as Dictionary).has(k)):
				continue
			var sprite := Coerce.to_str((c as Dictionary).get("token_path"), "").get_file()
			if sprite != "" and (not found.has(sprite) or mtime > int(found[sprite][0])):
				found[sprite] = [mtime, sheet]
	var out := {}
	for sprite: String in found:
		out[sprite] = found[sprite][1]
	return out


## Non-empty when BASE is a git checkout whose .gitignore does not ignore _characters/ (the repository is public).
static func privacy_error() -> String:
	var base := ConfigManager.get_base_dir()
	var git := base.path_join(".git")
	if not DirAccess.dir_exists_absolute(git) and not FileAccess.file_exists(git):
		return ""
	var text := FileAccess.get_file_as_string(base.path_join(".gitignore"))
	for line in text.split("\n"):
		var l := line.strip_edges()
		if l.begins_with("#") or l.begins_with("!"):
			continue
		for suffix in ["/**", "/*", "/"]:
			l = l.trim_suffix(suffix)
		if l.trim_prefix("**/").trim_prefix("/") == FOLDER:
			return ""
	return "%s/ is not in %s: player characters are not written to a public repository" % [FOLDER, base.path_join(".gitignore")]


static func now_iso() -> String:
	return Time.get_datetime_string_from_system(true) + "Z"


static func _writable() -> bool:
	if not is_enabled():
		last_error = "The character store is off during test runs"
		return false
	var p := privacy_error()
	if p != "":
		last_error = p
		push_warning("CharacterStore: " + p)
		return false
	return true
