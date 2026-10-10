class_name PortraitJobs
extends RefCounted
## AI token jobs under user://portrait_jobs/<id>/: job.json (never the API key), photo.jpg (the player's photo, owner-only)
## and result_<n>.png|jpg (the model's images). The photo is deleted on accept, discard or withdrawal and after 24 h at the
## latest (decision D14); whole jobs are pruned after 7 days. Photos are never served and never leave user://.

const VERSION := 1
const DEFAULT_DIR := "user://portrait_jobs"
const RECORD := "job.json"
const PHOTO := "photo.jpg"
const PHOTO_TTL_S := 24 * 3600
const KEEP_S := 7 * 24 * 3600
## rw------- (0600)
const OWNER_ONLY := 384

static var last_error := ""
## Tests point the jobs into their sandbox.
static var dir_override := ""


static func now_iso() -> String:
	return Time.get_datetime_string_from_system(true) + "Z"


## Where jobs live: user://portrait_jobs unless redirected.
static func current_dir() -> String:
	return dir_override if dir_override != "" else DEFAULT_DIR


static func new_id() -> String:
	return "j_%d_%s" % [int(Time.get_unix_time_from_system()), Crypto.new().generate_random_bytes(4).hex_encode()]


static func dir_of(jobs_dir: String, id: String) -> String:
	return ProjectSettings.globalize_path(jobs_dir).path_join(id)


static func is_valid_id(id: String) -> bool:
	return id.begins_with("j_") and not id.contains("/") and not id.contains("\\") and not id.contains("..") and id.length() < 64


## A new job for [param consent] (PortraitConsent.record) and [param choices]; {} when it cannot be written (last_error).
static func create(jobs_dir: String, consent: Dictionary, choices: Dictionary = {}) -> Dictionary:
	var rec := {"version": VERSION, "id": new_id(), "created_unix": Time.get_unix_time_from_system(), "state": "new",
		"consent": consent.duplicate(true), "choices": choices.duplicate(true), "photo": false, "results": [], "spent_usd": 0.0}
	return rec if save(jobs_dir, rec) == OK else {}


static func save(jobs_dir: String, rec: Dictionary) -> Error:
	var id := String(rec.get("id", ""))
	if not is_valid_id(id):
		last_error = "Invalid job id %s" % id
		return ERR_INVALID_PARAMETER
	rec["updated_unix"] = Time.get_unix_time_from_system()
	var dir := dir_of(jobs_dir, id)
	DirAccess.make_dir_recursive_absolute(dir)
	return _write_private(dir.path_join(RECORD), JSON.stringify(rec, "\t").to_utf8_buffer())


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


static func photo_path(jobs_dir: String, rec: Dictionary) -> String:
	return dir_of(jobs_dir, String(rec.get("id", ""))).path_join(PHOTO)


## Stores the (already downscaled, EXIF-free) JPEG as the job's photo, readable by this user only.
static func store_photo(jobs_dir: String, rec: Dictionary, jpeg: PackedByteArray) -> Error:
	if jpeg.is_empty():
		last_error = "No photo to store"
		return ERR_INVALID_DATA
	var err := _write_private(photo_path(jobs_dir, rec), jpeg)
	if err != OK:
		return err
	rec["photo"] = true
	rec["photo_unix"] = Time.get_unix_time_from_system()
	rec.erase("photo_deleted")
	return save(jobs_dir, rec)


static func load_photo(jobs_dir: String, rec: Dictionary) -> PackedByteArray:
	var p := photo_path(jobs_dir, rec)
	return FileAccess.get_file_as_bytes(p) if FileAccess.file_exists(p) else PackedByteArray()


## Removes the photo ([param why]: "accepted", "discarded", "withdrawn", "expired", "replaced").
static func delete_photo(jobs_dir: String, rec: Dictionary, why: String) -> void:
	var p := photo_path(jobs_dir, rec)
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(p)
	if bool(rec.get("photo", false)) or not rec.has("photo_deleted"):
		rec["photo"] = false
		rec["photo_deleted"] = {"at": now_iso(), "why": why}
		save(jobs_dir, rec)


## Saves the model's image as result_<n>; returns its path ("" on failure).
static func add_result(jobs_dir: String, rec: Dictionary, bytes: PackedByteArray, mime: String, info: Dictionary) -> String:
	var results: Array = rec.get("results", []) if rec.get("results") is Array else []
	var n := results.size() + 1
	var file := "result_%d.%s" % [n, "png" if mime == "image/png" else "jpg"]
	var path := dir_of(jobs_dir, String(rec.get("id", ""))).path_join(file)
	if _write_private(path, bytes) != OK:
		return ""
	var entry := info.duplicate(true)
	entry["file"] = file
	entry["at"] = now_iso()
	results.append(entry)
	rec["results"] = results
	save(jobs_dir, rec)
	return path


## Deletes every result image (they are unaccepted, or copied into the character's files by now).
static func delete_results(jobs_dir: String, rec: Dictionary) -> void:
	var dir := dir_of(jobs_dir, String(rec.get("id", "")))
	for f in DirAccess.get_files_at(dir):
		if f.begins_with("result_"):
			DirAccess.remove_absolute(dir.path_join(f))
	rec["results_deleted"] = now_iso()
	save(jobs_dir, rec)


## Removes the whole job folder.
static func discard(jobs_dir: String, rec: Dictionary) -> void:
	var id := String(rec.get("id", ""))
	if not is_valid_id(id):
		return
	SafeFiles.remove_tree(dir_of(jobs_dir, id))


## Deletes photos older than 24 h and jobs older than 7 days ([param folder] "" = current_dir()): {photos, jobs}.
static func prune(folder: String = "", now_unix: float = -1.0) -> Dictionary:
	var jobs_dir := folder if folder != "" else current_dir()
	var now := now_unix if now_unix >= 0.0 else Time.get_unix_time_from_system()
	var out := {"photos": 0, "jobs": 0}
	var root := ProjectSettings.globalize_path(jobs_dir)
	if not DirAccess.dir_exists_absolute(root):
		return out
	if SafeFiles.is_link(root):
		return out
	for sub in SafeFiles.subfolders(root):
		var dir := root.path_join(sub)
		var rec := load_job(jobs_dir, sub)
		var created := float(rec.get("created_unix", FileAccess.get_modified_time(dir.path_join(RECORD))))
		if rec.is_empty() and not FileAccess.file_exists(dir.path_join(RECORD)):
			created = float(FileAccess.get_modified_time(dir.path_join(PHOTO))) if FileAccess.file_exists(dir.path_join(PHOTO)) else 0.0
		if now - created >= KEEP_S:
			SafeFiles.remove_tree(dir)
			out["jobs"] += 1
			continue
		var photo := dir.path_join(PHOTO)
		if FileAccess.file_exists(photo):
			var taken := float(rec.get("photo_unix", FileAccess.get_modified_time(photo)))
			if now - taken >= PHOTO_TTL_S:
				if rec.is_empty():
					DirAccess.remove_absolute(photo)
				else:
					delete_photo(jobs_dir, rec, "expired")
				out["photos"] += 1
	return out


## Written through a temporary file, owner-only.
static func _write_private(path: String, bytes: PackedByteArray) -> Error:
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
