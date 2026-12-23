class_name ConfigManager
extends RefCounted

## config.json I/O shared with V1 (both apps may run at once): Python-compatible JSON, atomic writes,
## merge-on-save. V1 layout: the map-directory config (dirname(map)/config.json: creatures, effects, walls,
## combat, combat_log) and the adventure config (maps/tokens/player_sprites: map_library/config.json, or the
## encounter folder's own file).

const CONFIG_FILE := "config.json"
## Re-reads of a file that looks mid-write: 10 x 50 ms (V1's whole write takes 3-20 ms).
const TRANSIENT_RETRIES := 10
const TRANSIENT_RETRY_MS := 50
## Rolling backups kept per file.
const BACKUP_KEEP := 5
## Owner-write bit of FileAccess.UnixPermissionFlags.
const _WRITE_OWNER := 0x80
## The campaigns folder of BASE (CampaignStore.FOLDER): every file there is the campaign's own, never a link's target.
const CAMPAIGNS := "campaigns"

## The folder holding map_library, monster_tokens, ...; "" = res://.. (the executable's folder in an exported build;
## tests redirect it).
static var base_dir_override: String = ""
## While this environment variable is set (tests/run_tests.sh), writes into the real asset tree next to
## the project are refused: test runs must only ever touch their sandbox.
const ASSETS_READONLY_ENV := "DND_ASSETS_READONLY"
static var last_error: String = ""
## Backup made by the last write_backup() ("" when nothing was copied).
static var last_backup: String = ""
## External changes pulled by the last save_encounter()/check_external() ({} = none).
static var last_merge: Dictionary = {}
## abs path -> {error, backup, md5, mtime}
static var _bad_paths: Dictionary = {}
## abs path -> {size, mtime, md5, literals} of the last successful read or write this session.
static var _known: Dictionary = {}


## {ok, exists, data, error, backup, transient, state}; a missing file is ok with {}. A file that read fine
## before and is now empty/unparseable is mid-write by another program (transient, retried, ERR_BUSY for
## writers); one that never read fine is corrupt: copied to <file>.corrupt-<unix> and protected from writes.
static func read_json(path: String, retries: int = TRANSIENT_RETRIES) -> Dictionary:
	var abs_path := absolute_path(path)
	var out := {"ok": true, "exists": false, "data": {}, "error": "", "backup": "", "transient": false, "state": {}}
	var attempt := 0
	var a := {}
	var had_content: bool = int((_known.get(abs_path, {}) as Dictionary).get("size", 0)) > 0
	while true:
		a = _read_once(abs_path)
		match str(a["kind"]):
			"missing":
				_bad_paths.erase(abs_path)
				return out
			"ok":
				out["exists"] = true
				out["data"] = a["data"]
				out["state"] = a["state"]
				_bad_paths.erase(abs_path)
				_known[abs_path] = {"size": a["state"]["size"], "mtime": a["state"]["mtime"],
					"md5": a["state"]["md5"], "literals": a["literals"]}
				return out
			"empty":
				out["exists"] = true
				out["state"] = a["state"]
				if not had_content:
					_bad_paths.erase(abs_path)
					return out
			"bad":
				out["exists"] = true
		attempt += 1
		if attempt > retries:
			break
		OS.delay_msec(TRANSIENT_RETRY_MS)
	# Still empty/unreadable after the retries.
	out["ok"] = false
	if had_content:
		out["transient"] = true
		out["error"] = "%s looks like it is being written by another program (%s after %d re-reads)" % [
			abs_path, "empty" if str(a["kind"]) == "empty" else str(a["why"]), retries]
		last_error = out["error"]
		return out
	out["error"] = "%s is not valid JSON: %s" % [abs_path, a["why"]]
	out["backup"] = _mark_bad(abs_path, out["error"], true)
	if out["backup"] != "":
		out["error"] += " (backup: %s)" % out["backup"]
	last_error = out["error"]
	push_warning("ConfigManager: " + out["error"])
	return out


## Python-format JSON through a unique temp file renamed over the target (symlinks followed — except under campaigns/,
## where a linked file is replaced by the encounter's own —, permission bits kept). ERR_FILE_CORRUPT for a protected path, ERR_FILE_CANT_WRITE for a read-only file (never replaced).
## [param literals] default to the ones remembered by the last read of this path (JsonCodec).
static func write_json_atomic(path: String, data: Variant, literals: Dictionary = {}) -> Error:
	var abs_path := absolute_path(path)
	if _bad_paths.has(abs_path):
		last_error = "Refusing to overwrite %s: %s" % [abs_path, _bad_paths[abs_path]["error"]]
		push_warning("ConfigManager: " + last_error)
		return ERR_FILE_CORRUPT
	if typeof(data) != TYPE_DICTIONARY and typeof(data) != TYPE_ARRAY:
		last_error = "write_json_atomic: data must be a Dictionary or an Array"
		return ERR_INVALID_PARAMETER
	var target := abs_path if abs_path.begins_with(get_base_dir().path_join(CAMPAIGNS) + "/") else resolve_link(abs_path)
	if _is_protected_asset_path(target):
		last_error = "%s lies in the asset tree, which is read-only while %s is set" % [target, ASSETS_READONLY_ENV]
		push_warning("ConfigManager: " + last_error)
		return ERR_FILE_CANT_WRITE
	var dir := target.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		var derr := DirAccess.make_dir_recursive_absolute(dir)
		if derr != OK:
			last_error = "Cannot create %s: %s" % [dir, error_string(derr)]
			return derr
	var perms := 0
	if FileAccess.file_exists(target):
		perms = FileAccess.get_unix_permissions(target)
		if perms != 0 and (perms & _WRITE_OWNER) == 0:
			last_error = "%s is read-only (mode %o): make it writable to save" % [target, perms]
			return ERR_FILE_CANT_WRITE
	var lits := literals
	if lits.is_empty() and _known.has(abs_path):
		lits = _known[abs_path].get("literals", {})
	var text := JsonCodec.stringify(data, JsonCodec.INDENT, lits)
	var tmp := "%s.%d.%08x.tmp" % [target, OS.get_process_id(), randi() & 0xffffffff]
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		var oerr := FileAccess.get_open_error()
		last_error = "Cannot write %s: %s" % [tmp, error_string(oerr)]
		return oerr if oerr != OK else ERR_FILE_CANT_WRITE
	var bytes := text.to_utf8_buffer()
	var stored := f.store_buffer(bytes)
	f.flush()
	var ferr := f.get_error()
	var length := f.get_length()
	f.close()
	if not stored or (ferr != OK and ferr != ERR_FILE_EOF) or length != bytes.size():
		DirAccess.remove_absolute(tmp)
		last_error = "Writing %s failed (%s)" % [tmp, error_string(ferr)]
		return ERR_FILE_CANT_WRITE
	if perms != 0:
		FileAccess.set_unix_permissions(tmp, perms)
	var rerr := DirAccess.rename_absolute(tmp, target)
	if rerr != OK:
		DirAccess.remove_absolute(tmp)
		last_error = "Cannot replace %s: %s" % [target, error_string(rerr)]
		return rerr
	_remove_stale_tmp(target)
	var state := {"size": bytes.size(), "mtime": FileAccess.get_modified_time(target), "md5": _md5_of(bytes), "literals": lits}
	_known[abs_path] = state
	if target != abs_path:
		_known[target] = state
	return OK


## Follows up to 8 symlink hops.
static func resolve_link(abs_path: String) -> String:
	var p := abs_path
	for i in 8:
		var da := DirAccess.open(p.get_base_dir())
		if da == null or not da.is_link(p):
			return p
		var target := da.read_link(p)
		if target == "":
			return p
		if target.is_relative_path():
			target = p.get_base_dir().path_join(target)
		p = target.simplify_path()
	return p


## Rolling "<path>.bak-<unix>" copy before a destructive action; a missing file gives OK with last_backup == "".
static func write_backup(path: String, keep: int = BACKUP_KEEP) -> Error:
	var abs_path := absolute_path(path)
	last_backup = ""
	if not FileAccess.file_exists(abs_path):
		return OK
	var stamp := next_stamp(abs_path.get_base_dir(), abs_path.get_file() + ".bak-", "")
	var backup := "%s.bak-%d" % [abs_path, stamp]
	var err := DirAccess.copy_absolute(abs_path, backup)
	if err != OK:
		last_error = "Cannot back up %s to %s: %s" % [abs_path, backup, error_string(err)]
		return err
	last_backup = backup
	_prune_suffixed(abs_path, ".bak-", keep)
	return OK


## A unix stamp for a new "<prefix><stamp><suffix>" file that stays unique and monotonic within a second.
static func next_stamp(dir: String, prefix: String, suffix: String) -> int:
	var stamp := int(Time.get_unix_time_from_system())
	if not DirAccess.dir_exists_absolute(dir):
		return stamp
	for f in DirAccess.get_files_at(dir):
		if not f.begins_with(prefix) or not f.ends_with(suffix):
			continue
		var mid := f.substr(prefix.length(), f.length() - prefix.length() - suffix.length())
		if mid.is_valid_int() and mid.to_int() >= stamp:
			stamp = mid.to_int() + 1
	return stamp


## Newest first.
static func list_backups(path: String) -> PackedStringArray:
	var abs_path := absolute_path(path)
	var out := PackedStringArray()
	var dir := abs_path.get_base_dir()
	var prefix := abs_path.get_file() + ".bak-"
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for f in DirAccess.get_files_at(dir):
		if f.begins_with(prefix):
			out.append(dir.path_join(f))
	out.sort()
	out.reverse()
	return out


static func is_corrupt(path: String) -> bool:
	return _bad_paths.has(absolute_path(path))


## {error, backup, md5, mtime}; {} when not protected.
static func corrupt_info(path: String) -> Dictionary:
	return (_bad_paths.get(absolute_path(path), {}) as Dictionary).duplicate()


## An explicit user decision (a backup exists).
static func clear_corrupt(path: String) -> void:
	_bad_paths.erase(absolute_path(path))


## {size, mtime, md5} of the last successful read/write this session; {} if none.
static func known_state(path: String) -> Dictionary:
	var k: Dictionary = _known.get(absolute_path(path), {})
	if k.is_empty():
		return {}
	return {"size": k["size"], "mtime": k["mtime"], "md5": k["md5"]}


## Tests.
static func forget(path: String) -> void:
	var abs_path := absolute_path(path)
	_known.erase(abs_path)
	_bad_paths.erase(abs_path)


## Never null, never dirty; an unreadable file gives an empty encounter with load_error set. [param map_file] picks the
## walls (EncounterState.WALLS_BY_MAP); "" = the folder-wide list.
static func load_encounter(folder: String, map_file: String = "") -> EncounterState:
	var enc := EncounterState.new()
	enc.folder = absolute_path(folder)
	enc.map_file = map_file
	enc.mirror_walls = map_file != "" and launcher_rewrites(enc.folder)
	var r := read_json(enc.folder.path_join(CONFIG_FILE))
	if r["ok"]:
		enc.load_from_config(r["data"])
		enc.file_state = r["state"]
	else:
		enc.load_error = r["error"]
		enc.load_from_config({})
	return enc


## Merge-on-save: the file is re-read and only the encounter's journaled changes are applied to it, so entities
## another program added or edited meanwhile survive (they are also pulled into the live encounter first, see
## [member last_merge]). ERR_BUSY = mid-write (retry later), ERR_FILE_CORRUPT = read-only or protected,
## ERR_INVALID_DATA = a wrong-shaped V1 key (never normalized).
static func save_encounter(enc: EncounterState) -> Error:
	last_merge = {}
	if enc == null or enc.folder == "":
		last_error = "save_encounter: no encounter folder"
		return ERR_INVALID_PARAMETER
	if not enc.can_save():
		last_error = "Not saving %s: it could not be read when the encounter was opened (%s)" % [
			enc.folder.path_join(CONFIG_FILE), enc.load_error]
		return ERR_FILE_CORRUPT
	var path := enc.folder.path_join(CONFIG_FILE)
	var r := read_json(path)
	if not r["ok"]:
		return ERR_BUSY if r["transient"] else ERR_FILE_CORRUPT
	var base: Dictionary = r["data"]
	var shape := EncounterState.shape_error(base, enc.map_file)
	if shape != "":
		last_error = "Not saving %s: %s (fix the file or restore a backup)" % [path, shape]
		return ERR_INVALID_DATA
	var pulled := {}
	if r["exists"] and _changed_since(enc, r["state"]):
		pulled = enc.apply_external(base)
		enc.raw_config = base
		if _merged_anything(pulled):
			enc.note_external_merge(pulled)
	var merged := enc.merge_into_config(base)
	var err := write_json_atomic(path, merged)
	if err == OK:
		enc.raw_config = merged
		enc.file_state = known_state(path)
		enc.clear_journal()
		last_merge = pulled
		RecoveryStore.note_saved(enc.folder)
	return err


## The Session's poll: when the file's MD5 differs from the last load/save, another program's changes are
## pulled into the live encounter. Returns the counts ({} when unchanged or mid-write); cheap when unchanged.
static func check_external(enc: EncounterState, retries: int = 3) -> Dictionary:
	last_merge = {}
	if enc == null or enc.folder == "" or not enc.can_save():
		return {}
	var path := enc.folder.path_join(CONFIG_FILE)
	if not FileAccess.file_exists(path):
		return {}
	var md5 := FileAccess.get_md5(path)
	if md5 == "" or md5 == str(enc.file_state.get("md5", "")):
		return {}
	var r := read_json(path, retries)
	if not r["ok"] or not r["exists"]:
		return {}
	var base: Dictionary = r["data"]
	if EncounterState.shape_error(base, enc.map_file) != "":
		return {}
	var pulled := enc.apply_external(base)
	enc.raw_config = base
	enc.file_state = r["state"]
	if _merged_anything(pulled):
		enc.note_external_merge(pulled)
	last_merge = pulled
	return pulled


static func _is_protected_asset_path(abs_target: String) -> bool:
	if base_dir_override != "" or not OS.has_environment(ASSETS_READONLY_ENV):
		return false
	var user_dir := absolute_path(OS.get_user_data_dir()).rstrip("/") + "/"
	if abs_target.begins_with(user_dir):
		return false # user:// may live under the base directory in some setups
	return abs_target.begins_with(get_base_dir() + "/")


## Absolute, no trailing slash.
static func get_base_dir() -> String:
	if base_dir_override != "":
		return absolute_path(base_dir_override).rstrip("/")
	if OS.has_feature("template"):   # exported build: the data folders sit next to the executable
		return OS.get_executable_path().get_base_dir()
	return ProjectSettings.globalize_path("res://").rstrip("/").get_base_dir()


## A file Godot does not import (.gdignore folders such as data/kits) on disk: beside the executable in an exported
## build, else in the project.
static func raw_path(res_path: String) -> String:
	if OS.has_feature("template"):
		return OS.get_executable_path().get_base_dir().path_join(res_path.trim_prefix("res://"))
	return ProjectSettings.globalize_path(res_path)


## The nearest "map_library" ancestor; else BASE/<first folder> for maps inside the base directory (classic
## encounter folders, which V1 scans recursively); else the map's own folder.
static func adventure_dir_for(map_path: String) -> String:
	var p := absolute_path(map_path)
	var parts := p.split("/")
	for i in range(parts.size() - 2, 0, -1):
		if parts[i] == "map_library":
			return "/".join(parts.slice(0, i + 1))
	var base := get_base_dir()
	if base != "" and p.begins_with(base + "/"):
		var rel := p.substr(base.length() + 1)
		if rel.contains("/"):
			return base.path_join(rel.get_slice("/", 0))
	return p.get_base_dir()


## V1 lists [param folder] (a direct subfolder of the base: map_library itself, a classic encounter folder), so its
## launcher rewrites folder/config.json on every launch from it, keeping only maps, tokens, player_sprites, creatures.
static func launcher_rewrites(folder: String) -> bool:
	return absolute_path(folder).rstrip("/").get_base_dir() == get_base_dir()


## {} when missing or unreadable (see last_error).
static func load_adventure(dir: String) -> Dictionary:
	var r := read_json(absolute_path(dir).path_join(CONFIG_FILE))
	return r["data"] if r["ok"] else {}


## Replaces top-level keys (null removes), keeps the rest; no write when unchanged; ERR_BUSY when mid-write.
static func update_adventure(dir: String, patch: Dictionary) -> Error:
	var path := absolute_path(dir).path_join(CONFIG_FILE)
	var r := read_json(path)
	if not r["ok"]:
		return ERR_BUSY if r["transient"] else ERR_FILE_CORRUPT
	var data: Dictionary = r["data"]
	var changed := false
	for k: Variant in patch:
		var key := str(k)
		if patch[k] == null:
			if data.has(key):
				data.erase(key)
				changed = true
		elif not data.has(key) or data[key] != patch[k]:
			data[key] = Coerce.deep_copy(patch[k])
			changed = true
	if not changed and r["exists"]:
		return OK
	return write_json_atomic(path, data)


## A copy; {} when absent.
static func get_map_entry(dir: String, file: String) -> Dictionary:
	var maps: Variant = load_adventure(dir).get("maps")
	if typeof(maps) != TYPE_DICTIONARY:
		return {}
	var entry: Variant = (maps as Dictionary).get(file)
	return (entry as Dictionary).duplicate(true) if typeof(entry) == TYPE_DICTIONARY else {}


## Merges into maps[file] (null removes a sub-key), keeping scan_data etc.; [param defaults] fill missing keys.
## New entries use V1 key order; an entry without w/h is refused (V1 reads them as 1); ERR_BUSY when mid-write.
static func set_map_entry(dir: String, file: String, fields: Dictionary, defaults: Dictionary = {}) -> Error:
	var path := absolute_path(dir).path_join(CONFIG_FILE)
	var r := read_json(path)
	if not r["ok"]:
		return ERR_BUSY if r["transient"] else ERR_FILE_CORRUPT
	var data: Dictionary = r["data"]
	var maps: Dictionary = data["maps"] if typeof(data.get("maps")) == TYPE_DICTIONARY else {}
	var old: Variant = maps.get(file)
	var entry: Dictionary = {}
	if typeof(old) == TYPE_DICTIONARY:
		entry = (old as Dictionary).duplicate(true)
	else:
		for k in ["w", "h", "scale", "scan_data"]:
			if fields.has(k) and fields[k] != null:
				entry[k] = Coerce.deep_copy(fields[k])
			elif defaults.has(k):
				entry[k] = Coerce.deep_copy(defaults[k])
	for k: Variant in fields:
		if fields[k] == null:
			entry.erase(str(k))
		else:
			entry[str(k)] = Coerce.deep_copy(fields[k])
	for k: Variant in defaults:
		if not entry.has(str(k)):
			entry[str(k)] = Coerce.deep_copy(defaults[k])
	if not entry.has("w") or not entry.has("h"):
		last_error = "maps[%s] needs \"w\" and \"h\" (V1 reads missing values as 1)" % file
		return ERR_INVALID_DATA
	if typeof(old) == TYPE_DICTIONARY and old == entry:
		return OK
	maps[file] = entry
	data["maps"] = maps
	return write_json_atomic(path, data)


## Absolute, simplified (res:// and user:// globalized).
## A token saved on another computer (an absolute path that is not here): the file of that name in BASE/player_sprites,
## monster_tokens or summon_tokens when there is one, else [param path] unchanged.
static func local_token_path(path: String) -> String:
	if path == "" or not path.is_absolute_path() or FileAccess.file_exists(path):
		return path
	for d in ["player_sprites", "monster_tokens", "summon_tokens"]:
		var p := get_base_dir().path_join(d).path_join(path.get_file())
		if FileAccess.file_exists(p):
			return p
	return path


static func absolute_path(path: String) -> String:
	var p := path
	if p.begins_with("res://") or p.begins_with("user://"):
		p = ProjectSettings.globalize_path(p)
	return p.simplify_path()


## {kind: "missing"|"empty"|"bad"|"ok", data, why, state, literals}.
static func _read_once(abs_path: String) -> Dictionary:
	var a := {"kind": "bad", "data": {}, "why": "", "state": {}, "literals": {}}
	if not FileAccess.file_exists(abs_path):
		a["kind"] = "missing"
		return a
	var f := FileAccess.open(abs_path, FileAccess.READ)
	if f == null:
		a["why"] = "Cannot read %s: %s" % [abs_path, error_string(FileAccess.get_open_error())]
		return a
	var bytes := f.get_buffer(f.get_length())
	f.close()
	a["state"] = {"size": bytes.size(), "mtime": FileAccess.get_modified_time(abs_path), "md5": _md5_of(bytes)}
	var text := bytes.get_string_from_utf8()
	if text.to_utf8_buffer() != bytes:
		# Lossy decode (not UTF-8, BOM, NUL bytes): saving would silently alter the file.
		a["why"] = "the file is not plain UTF-8 text"
		return a
	if text.strip_edges() == "":
		a["kind"] = "empty"
		return a
	var parsed := JsonCodec.parse(text)
	if parsed["ok"] and typeof(parsed["data"]) == TYPE_DICTIONARY:
		a["kind"] = "ok"
		a["data"] = parsed["data"]
		a["literals"] = parsed["literals"]
		return a
	a["why"] = parsed["error"] if not parsed["ok"] else "the top-level value is not a JSON object"
	return a


## A "<file>.<pid>.<rand>.tmp" of another process older than this is an orphan; a live write never takes that long.
const STALE_TMP_SECONDS := 600

## Only orphans of other processes; our own, recent and differently named files are never touched.
static func _remove_stale_tmp(target: String) -> void:
	var dir := target.get_base_dir()
	var prefix := target.get_file() + "."
	var own := str(OS.get_process_id())
	var now := int(Time.get_unix_time_from_system())
	for f in DirAccess.get_files_at(dir):
		if not f.begins_with(prefix) or not f.ends_with(".tmp"):
			continue
		var parts := f.substr(prefix.length()).split(".")
		if parts.size() != 3 or not parts[0].is_valid_int() or parts[0] == own:
			continue
		var path := dir.path_join(f)
		if now - int(FileAccess.get_modified_time(path)) > STALE_TMP_SECONDS:
			DirAccess.remove_absolute(path)


static func _md5_of(bytes: PackedByteArray) -> String:
	if bytes.is_empty():
		return "d41d8cd98f00b204e9800998ecf8427e" # md5 of nothing (HashingContext rejects empty updates)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(bytes)
	return ctx.finish().hex_encode()


static func _changed_since(enc: EncounterState, state: Dictionary) -> bool:
	if enc.file_state.is_empty():
		return true
	return str(state.get("md5", "")) != str(enc.file_state.get("md5", ""))


static func _merged_anything(pulled: Dictionary) -> bool:
	for k: Variant in pulled:
		if int(pulled[k]) > 0:
			return true
	return false


## Keeps the newest [param keep] "<file><infix>*" files.
static func _prune_suffixed(abs_path: String, infix: String, keep: int) -> void:
	var dir := abs_path.get_base_dir()
	var prefix := abs_path.get_file() + infix
	var names := PackedStringArray()
	for f in DirAccess.get_files_at(dir):
		if f.begins_with(prefix):
			names.append(f)
	names.sort()
	while names.size() > keep:
		DirAccess.remove_absolute(dir.path_join(names[0]))
		names.remove_at(0)


## Protects the path; with [param backup] copies it to "<path>.corrupt-<unix>" once per distinct content (MD5).
static func _mark_bad(abs_path: String, error: String, backup: bool) -> String:
	var md5 := FileAccess.get_md5(abs_path)
	var prev: Dictionary = _bad_paths.get(abs_path, {})
	var backup_path := ""
	if not prev.is_empty() and str(prev.get("md5", "")) == md5 and md5 != "":
		backup_path = prev.get("backup", "")
	elif backup:
		var stamp := int(Time.get_unix_time_from_system())
		backup_path = "%s.corrupt-%d" % [abs_path, stamp]
		var n := 1
		while FileAccess.file_exists(backup_path):
			backup_path = "%s.corrupt-%d-%d" % [abs_path, stamp, n]
			n += 1
		if DirAccess.copy_absolute(abs_path, backup_path) != OK:
			backup_path = ""
	_bad_paths[abs_path] = {"error": error, "backup": backup_path, "md5": md5,
		"mtime": FileAccess.get_modified_time(abs_path)}
	return backup_path
