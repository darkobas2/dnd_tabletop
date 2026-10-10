class_name RecoveryStore
extends RefCounted

## Emergency copies of encounters whose config.json could not be saved: `<base_dir>/<md5(folder)>-<unix>.json`,
## the full config plus a `_v2_recovery` block {folder, map_path, time, time_ms, error} that is stripped on restore.

static var base_dir: String = "user://recovery"
const KEEP := 10
const META_KEY := "_v2_recovery"

## folder key -> unix ms of the last successful config.json save this process made (note_saved).
static var _saved_ms: Dictionary = {}


static func dir_abs() -> String:
	return ConfigManager.absolute_path(base_dir)


static func key_for(folder: String) -> String:
	return ConfigManager.absolute_path(folder).md5_text()


static func now_ms() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)


## Returns the file path, or "" on failure (ConfigManager.last_error says why).
static func write(folder: String, cfg: Dictionary, meta: Dictionary = {}) -> String:
	var dir := dir_abs()
	var derr := DirAccess.make_dir_recursive_absolute(dir)
	if derr != OK:
		ConfigManager.last_error = "Cannot create %s: %s" % [dir, error_string(derr)]
		return ""
	var key := key_for(folder)
	var stamp := ConfigManager.next_stamp(dir, key + "-", ".json")
	var path := dir.path_join("%s-%d.json" % [key, stamp])
	var data := cfg.duplicate()
	var block := {"folder": ConfigManager.absolute_path(folder), "time": stamp, "time_ms": now_ms()}
	block.merge(meta, true)
	data[META_KEY] = block
	if ConfigManager.write_json_atomic(path, data) != OK:
		return ""
	prune(folder, KEEP)
	return path


## A successful save of [param folder]/config.json happened now: copies written before it are superseded.
static func note_saved(folder: String) -> void:
	_saved_ms[key_for(folder)] = now_ms()


## Newest first: {path, time, time_ms, creatures, map_path, error, ok}.
static func list_for(folder: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var dir := dir_abs()
	if not DirAccess.dir_exists_absolute(dir):
		return out
	var prefix := key_for(folder) + "-"
	var names := PackedStringArray()
	for f in DirAccess.get_files_at(dir):
		if f.begins_with(prefix) and f.ends_with(".json"):
			names.append(f)
	names.sort()
	names.reverse()
	for f in names:
		var path := dir.path_join(f)
		var r := read(path)
		var meta: Dictionary = r["meta"]
		var creatures: Variant = (r["data"] as Dictionary).get("creatures", [])
		var time := int(meta.get("time", 0))
		out.append({
			"path": path,
			"time": time,
			"time_ms": int(meta.get("time_ms", time * 1000)),
			"creatures": (creatures as Array).size() if typeof(creatures) == TYPE_ARRAY else 0,
			"map_path": str(meta.get("map_path", "")),
			"error": str(meta.get("error", "")),
			"ok": r["ok"],
		})
	return out


## list_for() without the copies a later save superseded (restoring one would roll the file back). A save this
## process made is known to the millisecond; a write by another program only through the file's mtime in whole
## seconds, so a copy from that same second is still offered.
static func list_unsaved(folder: String) -> Array[Dictionary]:
	var cfg := ConfigManager.absolute_path(folder).path_join(ConfigManager.CONFIG_FILE)
	var mtime := int(FileAccess.get_modified_time(cfg)) if FileAccess.file_exists(cfg) else 0
	var saved_ms := int(_saved_ms.get(key_for(folder), 0))
	var external := mtime * 1000 >= saved_ms + 1000 # written after our last save (or never saved by us)
	var out: Array[Dictionary] = []
	for e in list_for(folder):
		var t_ms := int(e["time_ms"])
		var superseded := (t_ms <= saved_ms) if saved_ms > 0 else false
		if external and t_ms < mtime * 1000:
			superseded = true
		if not superseded:
			out.append(e)
	return out


## {ok, data (without the metadata block), meta, error}.
static func read(path: String) -> Dictionary:
	var out := {"ok": false, "data": {}, "meta": {}, "error": ""}
	var text := FileAccess.get_file_as_string(path)
	if text == "":
		out["error"] = "empty or unreadable"
		return out
	var parsed := JsonCodec.parse(text)
	if not parsed["ok"] or typeof(parsed["data"]) != TYPE_DICTIONARY:
		out["error"] = str(parsed["error"]) if not parsed["ok"] else "not a JSON object"
		return out
	var data: Dictionary = parsed["data"]
	var meta: Variant = data.get(META_KEY, {})
	data.erase(META_KEY)
	out["ok"] = true
	out["data"] = data
	out["meta"] = meta if typeof(meta) == TYPE_DICTIONARY else {}
	return out


static func remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


static func prune(folder: String, keep: int = KEEP) -> void:
	var dir := dir_abs()
	if not DirAccess.dir_exists_absolute(dir):
		return
	var prefix := key_for(folder) + "-"
	var names := PackedStringArray()
	for f in DirAccess.get_files_at(dir):
		if f.begins_with(prefix) and f.ends_with(".json"):
			names.append(f)
	names.sort()
	while names.size() > keep:
		DirAccess.remove_absolute(dir.path_join(names[0]))
		names.remove_at(0)
