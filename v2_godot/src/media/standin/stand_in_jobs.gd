class_name StandInJobs
extends RefCounted
## AI stand-in map jobs under user://stand_in_jobs/<id>/: job.json (the encounter, the inputs, every paid call and what
## it cost; never the API key), layout.jpg (the layout picture sent along, re-encoded without EXIF) and result_<n>.png|jpg
## (the model's pictures). One job per encounter, so paid drafts survive closing the dialog; a job goes 7 days after its
## last change.

const VERSION := 1
const DEFAULT_DIR := "user://stand_in_jobs"
const RECORD := "job.json"
const LAYOUT := "layout.jpg"
const KEEP_S := 7 * 24 * 3600
## rw------- (0600)
const OWNER_ONLY := 384

static var last_error := ""
## Tests point the jobs into their sandbox.
static var dir_override := ""


static func current_dir() -> String:
	return dir_override if dir_override != "" else DEFAULT_DIR


static func now_iso() -> String:
	return Time.get_datetime_string_from_system(true) + "Z"


static func new_id() -> String:
	return "m_%d_%s" % [int(Time.get_unix_time_from_system()), Crypto.new().generate_random_bytes(4).hex_encode()]


static func is_valid_id(id: String) -> bool:
	return id.begins_with("m_") and not id.contains("/") and not id.contains("\\") and not id.contains("..") and id.length() < 64


static func dir_of(jobs_dir: String, id: String) -> String:
	return ProjectSettings.globalize_path(jobs_dir).path_join(id)


## A new job for the encounter folder [param encounter_path]; {} when it cannot be written (last_error).
static func create(jobs_dir: String, encounter_path: String, title: String) -> Dictionary:
	var rec := {"version": VERSION, "id": new_id(), "created_unix": Time.get_unix_time_from_system(),
		"encounter": encounter_path, "title": title, "inputs": {}, "layout": {}, "results": [], "failed_calls": [],
		"spent_usd": 0.0}
	return rec if save(jobs_dir, rec) == OK else {}


static func save(jobs_dir: String, rec: Dictionary) -> Error:
	var id := String(rec.get("id", ""))
	if not is_valid_id(id):
		last_error = "Invalid job id %s" % id
		return ERR_INVALID_PARAMETER
	rec["updated_unix"] = Time.get_unix_time_from_system()
	var dir := dir_of(jobs_dir, id)
	DirAccess.make_dir_recursive_absolute(dir)
	return _write(dir.path_join(RECORD), JSON.stringify(rec, "\t").to_utf8_buffer())


static func load_job(jobs_dir: String, id: String) -> Dictionary:
	if not is_valid_id(id):
		return {}
	var text := FileAccess.get_file_as_string(dir_of(jobs_dir, id).path_join(RECORD))
	var parsed: Variant = JSON.parse_string(text) if text != "" else null
	return parsed if parsed is Dictionary and int(parsed.get("version", 0)) == VERSION else {}


## Newest first.
static func list(jobs_dir: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var root := ProjectSettings.globalize_path(jobs_dir)
	if not DirAccess.dir_exists_absolute(root):
		return out
	for sub in SafeFiles.subfolders(root):
		var rec := load_job(jobs_dir, sub)
		if not rec.is_empty():
			out.append(rec)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.get("created_unix", 0)) > float(b.get("created_unix", 0)))
	return out


## The newest job of the encounter folder; {} when there is none.
static func for_encounter(jobs_dir: String, encounter_path: String) -> Dictionary:
	for rec in list(jobs_dir):
		if String(rec.get("encounter", "")) == encounter_path:
			return rec
	return {}


static func layout_path(jobs_dir: String, rec: Dictionary) -> String:
	return dir_of(jobs_dir, String(rec.get("id", ""))).path_join(LAYOUT)


## Stores the layout picture (already re-encoded) with what it is: {kind: "sketch" | "draft", own, result?, from?}.
static func store_layout(jobs_dir: String, rec: Dictionary, jpeg: PackedByteArray, info: Dictionary) -> Error:
	if jpeg.is_empty():
		last_error = "No layout picture to store"
		return ERR_INVALID_DATA
	var err := _write(layout_path(jobs_dir, rec), jpeg)
	if err != OK:
		return err
	rec["layout"] = info.duplicate(true)
	return save(jobs_dir, rec)


static func load_layout(jobs_dir: String, rec: Dictionary) -> PackedByteArray:
	var p := layout_path(jobs_dir, rec)
	return FileAccess.get_file_as_bytes(p) if FileAccess.file_exists(p) and not (rec.get("layout", {}) as Dictionary).is_empty() \
		else PackedByteArray()


static func remove_layout(jobs_dir: String, rec: Dictionary) -> void:
	var p := layout_path(jobs_dir, rec)
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(p)
	rec["layout"] = {}
	save(jobs_dir, rec)


## Saves the model's picture as result_<n> with [param info]; its path ("" on failure).
static func add_result(jobs_dir: String, rec: Dictionary, bytes: PackedByteArray, mime: String, info: Dictionary) -> String:
	var results: Array = rec.get("results", []) if rec.get("results") is Array else []
	var n := results.size() + 1
	while FileAccess.file_exists(dir_of(jobs_dir, String(rec.get("id", ""))).path_join("result_%d.png" % n)) \
			or FileAccess.file_exists(dir_of(jobs_dir, String(rec.get("id", ""))).path_join("result_%d.jpg" % n)):
		n += 1
	var file := "result_%d.%s" % [n, "png" if mime == "image/png" else "jpg"]
	var path := dir_of(jobs_dir, String(rec.get("id", ""))).path_join(file)
	if _write(path, bytes) != OK:
		return ""
	var entry := info.duplicate(true)
	entry["file"] = file
	entry["at"] = now_iso()
	results.append(entry)
	rec["results"] = results
	save(jobs_dir, rec)
	return path


static func result_path(jobs_dir: String, rec: Dictionary, index: int) -> String:
	var results: Array = rec.get("results", []) if rec.get("results") is Array else []
	if index < 0 or index >= results.size():
		return ""
	return dir_of(jobs_dir, String(rec.get("id", ""))).path_join(String((results[index] as Dictionary).get("file", "")))


## Removes one result picture and its entry.
static func remove_result(jobs_dir: String, rec: Dictionary, index: int) -> void:
	var p := result_path(jobs_dir, rec, index)
	if p == "":
		return
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(p)
	(rec["results"] as Array).remove_at(index)
	save(jobs_dir, rec)


## Removes the whole job folder.
static func discard(jobs_dir: String, rec: Dictionary) -> void:
	var id := String(rec.get("id", ""))
	if not is_valid_id(id):
		return
	SafeFiles.remove_tree(dir_of(jobs_dir, id))


## Deletes jobs unchanged for 7 days ([param folder] "" = current_dir()); how many went.
static func prune(folder: String = "", now_unix: float = -1.0) -> int:
	var jobs_dir := folder if folder != "" else current_dir()
	var now := now_unix if now_unix >= 0.0 else Time.get_unix_time_from_system()
	var root := ProjectSettings.globalize_path(jobs_dir)
	var gone := 0
	if not DirAccess.dir_exists_absolute(root):
		return gone
	if SafeFiles.is_link(root):
		return gone
	for sub in SafeFiles.subfolders(root):
		var dir := root.path_join(sub)
		var rec := load_job(jobs_dir, sub)
		var changed := float(rec.get("updated_unix", rec.get("created_unix", FileAccess.get_modified_time(dir.path_join(RECORD)))))
		if now - changed < KEEP_S or not sub.begins_with("m_"):
			continue
		SafeFiles.remove_tree(dir)
		gone += 1
	return gone


## Written through a temporary file, owner-only.
static func _write(path: String, bytes: PackedByteArray) -> Error:
	var tmp := "%s.%08x.tmp" % [path, randi() & 0xffffffff]
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		last_error = "Cannot write %s: %s" % [tmp, error_string(FileAccess.get_open_error())]
		return ERR_FILE_CANT_WRITE
	FileAccess.set_unix_permissions(tmp, OWNER_ONLY)
	f.store_buffer(bytes)
	f.close()
	var err := DirAccess.rename_absolute(tmp, path)
	if err != OK:
		DirAccess.remove_absolute(tmp)
		last_error = "Cannot write %s: %s" % [path, error_string(err)]
	return err
