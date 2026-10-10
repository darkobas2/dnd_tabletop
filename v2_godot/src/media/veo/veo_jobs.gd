class_name VeoJobs
extends RefCounted
## Veo job records under user://veo_jobs/<id>/ (job.json, never the API key; the frame; the paid raw clip), written
## before and after every billed or slow step so an interrupted generation can be resumed.
## States: new -> prepared -> submitting -> submitted -> downloaded -> (rejected) -> imported -> done, or failed / cancelled.

const VERSION := 1
const DEFAULT_DIR := "user://veo_jobs"
const RECORD := "job.json"
const RESULT_TTL_S := 2 * 24 * 3600      ## Google keeps generated videos for 2 days
const KEEP_S := 30 * 24 * 3600           ## job folders are pruned after this (the result is in the library by then)


static func new_id(map_path: String) -> String:
	var now := int(Time.get_unix_time_from_system())
	return "%d_%s" % [now, ("%s|%d" % [map_path, Time.get_ticks_usec()]).md5_text().left(6)]


static func dir_of(jobs_dir: String, id: String) -> String:
	return MediaFiles.normalize_path(jobs_dir).path_join(id)


static func save(jobs_dir: String, rec: Dictionary) -> Error:
	rec["updated_unix"] = Time.get_unix_time_from_system()
	return AdventureConfigPatch.write_atomic(dir_of(jobs_dir, String(rec.get("id", "_"))).path_join(RECORD), rec)


static func load_job(jobs_dir: String, id: String) -> Dictionary:
	if id.is_empty() or id.contains("/") or id.contains("\\") or id.contains(".."):
		return {}
	var r := AdventureConfigPatch.read(dir_of(jobs_dir, id).path_join(RECORD))
	return r.data if r.ok and r.data is Dictionary and int(r.data.get("version", 0)) == VERSION else {}


## Newest first, optionally only those of [param map_path].
static func list(jobs_dir: String = DEFAULT_DIR, map_path: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var d := DirAccess.open(MediaFiles.normalize_path(jobs_dir))
	if d == null:
		return out
	var want := MediaFiles.normalize_path(map_path) if map_path != "" else ""
	for sub in SafeFiles.subfolders(MediaFiles.normalize_path(jobs_dir)):
		var rec := load_job(jobs_dir, sub)
		if rec.is_empty() or (want != "" and String(rec.get("map_path", "")) != want):
			continue
		out.append(rec)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.get("created_unix", 0)) > float(b.get("created_unix", 0)))
	return out


## An operation Google still keeps (2 days), or a downloaded clip on disk.
static func is_resumable(rec: Dictionary) -> bool:
	var state := String(rec.get("state", ""))
	if state == "imported":
		return true
	if state in ["downloaded", "rejected"]:
		return FileAccess.file_exists(String(rec.get("raw", "")))
	if state == "submitted" and String(rec.get("operation", "")) != "":
		return Time.get_unix_time_from_system() - float(rec.get("submitted_unix", 0.0)) < RESULT_TTL_S
	return false


static func prune(jobs_dir: String) -> void:
	var now := Time.get_unix_time_from_system()
	for rec in list(jobs_dir):
		if now - float(rec.get("created_unix", now)) < KEEP_S:
			continue
		var dir := dir_of(jobs_dir, String(rec.id))
		if DirAccess.dir_exists_absolute(dir):
			SafeFiles.remove_tree(dir)
