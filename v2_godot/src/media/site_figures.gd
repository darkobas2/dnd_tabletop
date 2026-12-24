class_name SiteFigures
extends Node

## 3D figures from the download site: a new AI token goes to 5e.illegal.audio (signed in, SiteAccount), the DM's GPU
## server makes and rigs the figure, and it lands in BASE/_figures_rigged/player_sprites/<stem>.glb, where the 3D
## table finds it (TokenFigures). One node under the tree root (instance()); open jobs are kept in
## user://site_figures.json so they are picked up again after a restart. FigureProgressPanel shows them.

signal changed

## For views that are not around when the node is made (the launcher's sprite library): jobs_changed after every change.
class Events extends RefCounted:
	signal jobs_changed

## A job ended: [param job] with "status" done or failed.
signal finished(job: Dictionary)

const FILE := "user://site_figures.json"
const POLL_MS := 5000
const TIMEOUT_S := 60.0
## How long a finished job stays in the list.
const DONE_SHOW_MS := 12000
const OPEN := ["uploading", "queued", "working", "downloading"]

static var _instance: SiteFigures
static var events := Events.new()
## Where the jobs are kept (tests point it into their sandbox).
static var save_file := FILE

## {key, token, name, id, status (uploading, queued, working, downloading, done, failed), stage, progress 0..1,
## position (in the queue), message, ended_ms}
var jobs: Array[Dictionary] = []
var poll_ms := POLL_MS
var done_show_ms := DONE_SHOW_MS
var _busy := false
var _next_poll_ms := 0
var _next_key := 1


## The one instance, added to the tree root on first use (null without a SceneTree).
static func instance() -> SiteFigures:
	if is_instance_valid(_instance):
		return _instance
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	_instance = SiteFigures.new()
	_instance.name = "SiteFigures"
	tree.root.add_child.call_deferred(_instance)
	return _instance


## The instance when there is one (null: nothing ordered or resumed in this run).
static func existing() -> SiteFigures:
	return _instance if is_instance_valid(_instance) else null


## The job of [param token_path] in [param s] ({} = none or no instance).
static func job_of(token_path: String, s: SiteFigures = existing()) -> Dictionary:
	if s != null:
		for j in s.jobs:
			if str(j["token"]) == token_path:
				return j
	return {}


## Orders a figure for the AI token at [param token_path] (shown as [param display_name]).
static func order(token_path: String, display_name: String = "") -> void:
	var s := instance()
	if s != null:
		s.add(token_path, display_name)


## Starts the instance at launch when figures from an earlier run are still on their way or failed.
static func resume() -> void:
	if not _load().is_empty():
		instance()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	changed.connect(events.jobs_changed.emit)
	for j in _load():
		if job_of(str(j["token"]), self).is_empty():
			_add_job(j)
	var panel := FigureProgressPanel.new()
	panel.figures = self
	add_child(panel)


## One job per token: one on its way stays, a failed one is ordered again (retry), a finished one makes way.
func add(token_path: String, display_name: String = "") -> void:
	var old := job_of(token_path, self)
	if not old.is_empty():
		if str(old["status"]) in OPEN:
			return
		if str(old["status"]) == "failed":
			retry(int(old["key"]))
			return
		jobs.erase(old)
	if display_name == "":
		display_name = _pretty(token_path)
	_add_job({"token": token_path, "name": display_name, "id": "", "status": "uploading", "stage": "", "progress": 0.0,
		"position": 0, "message": ""})
	_next_poll_ms = 0
	_save()


## Forgets a finished job, or stops an open one (the site gives the day's count back while it still waits).
func dismiss(key: int) -> void:
	for j in jobs:
		if int(j["key"]) == key:
			if str(j["status"]) in OPEN and str(j["id"]) != "":
				_http(HTTPClient.METHOD_DELETE, "/api/figures/" + str(j["id"]))
			jobs.erase(j)
			_save()
			changed.emit()
			return


## Orders a failed job again from its token (the site gave the day's count back when the runner failed).
func retry(key: int) -> void:
	for j in jobs:
		if int(j["key"]) == key and str(j["status"]) == "failed":
			j.merge({"id": "", "status": "uploading", "stage": "", "progress": 0.0, "position": 0, "message": "",
				"ended_ms": 0}, true)
			_next_poll_ms = 0
			_save()
			changed.emit()
			return


func open_count() -> int:
	return jobs.filter(func(j: Dictionary) -> bool: return str(j["status"]) in OPEN).size()


func _add_job(j: Dictionary) -> void:
	j["key"] = _next_key
	_next_key += 1
	j["ended_ms"] = 0
	jobs.append(j)
	changed.emit()


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	for j in jobs.duplicate():
		if str(j["status"]) == "done" and now - int(j["ended_ms"]) > done_show_ms:
			jobs.erase(j)
			changed.emit()
	if _busy or now < _next_poll_ms or open_count() == 0:
		return
	_busy = true
	await _step()
	_busy = false
	_next_poll_ms = Time.get_ticks_msec() + poll_ms


## One round: uploads first, then a look at every open job.
func _step() -> void:
	for j in jobs.duplicate():
		if not jobs.has(j):
			continue
		match str(j["status"]):
			"uploading":
				await _upload(j)
			"queued", "working":
				await _poll(j)
			"downloading":
				await _download(j)


func _upload(j: Dictionary) -> void:
	var png := FileAccess.get_file_as_bytes(str(j["token"]))
	if png.is_empty():
		_fail(j, "The token file is gone.")
		return
	var r := await _http(HTTPClient.METHOD_POST, "/api/figures?name=" + str(j["name"]).uri_encode(), png, "image/png")
	if r["code"] == 200:
		_update(j, r["data"])
	elif r["code"] == 0:
		pass   # offline: tried again next round
	else:
		_fail(j, r["message"])


func _poll(j: Dictionary) -> void:
	var r := await _http(HTTPClient.METHOD_GET, "/api/figures/" + str(j["id"]))
	if r["code"] == 200:
		_update(j, r["data"])
		if str(j["status"]) == "done":
			j["status"] = "downloading"
			changed.emit()
			await _download(j)
	elif r["code"] == 404:
		_fail(j, r["message"])


func _download(j: Dictionary) -> void:
	var r := await _http(HTTPClient.METHOD_GET, "/api/figures/%s/glb" % j["id"], PackedByteArray(), "", true)
	if r["code"] != 200:
		if r["code"] == 404:
			_fail(j, r["message"])
		return
	var dst := figure_path(str(j["token"]))
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	var f := FileAccess.open(dst + ".part", FileAccess.WRITE)
	if f == null:
		_fail(j, "Could not write %s (%s)." % [dst, error_string(FileAccess.get_open_error())])
		return
	f.store_buffer(r["bytes"])
	f.close()
	DirAccess.remove_absolute(dst)
	if DirAccess.rename_absolute(dst + ".part", dst) != OK:
		_fail(j, "Could not write %s." % dst)
		return
	_http(HTTPClient.METHOD_DELETE, "/api/figures/" + str(j["id"]))
	j["status"] = "done"
	j["progress"] = 1.0
	j["ended_ms"] = Time.get_ticks_msec()
	_save()
	TokenDisplay.events.changed.emit(&"figures")
	DisplayServer.window_request_attention()
	changed.emit()
	finished.emit(j)


## Where the figure for [param token_path] goes: BASE/_figures_rigged/<token folder>/<stem>.glb.
static func figure_path(token_path: String) -> String:
	return ConfigManager.get_base_dir().path_join(TokenFigures.RIGGED_DIR).path_join(token_path.get_base_dir().get_file()) \
		.path_join(token_path.get_file().get_basename() + "." + TokenFigures.EXT)


func _update(j: Dictionary, d: Dictionary) -> void:
	for k in ["id", "status", "stage", "message"]:
		if d.has(k):
			j[k] = str(d[k])
	j["progress"] = clampf(float(d.get("progress", j["progress"])), 0.0, 1.0)
	j["position"] = int(d.get("position", 0))
	if str(j["status"]) == "failed":
		_fail(j, str(j["message"]) if str(j["message"]) != "" else "The figure could not be made.")
		return
	_save()
	changed.emit()


func _fail(j: Dictionary, why: String) -> void:
	j["status"] = "failed"
	j["message"] = why
	j["ended_ms"] = Time.get_ticks_msec()
	_save()
	changed.emit()
	finished.emit(j)


## {code (0 = no answer), data (JSON), message, bytes (with raw)}
func _http(method: int, path: String, body: PackedByteArray = PackedByteArray(), ctype: String = "",
		raw: bool = false) -> Dictionary:
	var url := SiteAccount.url() + path
	var out := {"code": 0, "data": {}, "message": "Could not reach %s." % SiteAccount.url(), "bytes": PackedByteArray()}
	var refused := GeminiHttp.refusal(url)
	if refused != "" or SiteAccount.token() == "":
		out["message"] = refused if refused != "" else "Sign in to 5e.illegal.audio (🔑 API key in the launcher)."
		return out
	var h := HTTPRequest.new()
	h.timeout = TIMEOUT_S
	h.max_redirects = 0
	add_child(h)
	var headers := PackedStringArray(["Authorization: Bearer " + SiteAccount.token()])
	if ctype != "":
		headers.append("Content-Type: " + ctype)
	if h.request_raw(url, headers, method, body) != OK:
		h.queue_free()
		return out
	var res: Array = await h.request_completed
	h.queue_free()
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS:
		return out
	out["code"] = int(res[1])
	var bytes: PackedByteArray = res[3]
	if raw and out["code"] == 200:
		out["bytes"] = bytes
		return out
	var parsed: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	out["data"] = parsed if parsed is Dictionary else {}
	out["message"] = str(out["data"].get("message", "")) if str(out["data"].get("message", "")) != "" \
		else "5e.illegal.audio answered HTTP %d." % out["code"]
	return out


static func _pretty(token_path: String) -> String:
	var stem := token_path.get_file().get_basename().trim_prefix(PortraitFiles.PREFIX)
	var parts := stem.split("_")
	if parts.size() > 1 and parts[-1].length() == 4 and parts[-1].is_valid_hex_number():
		parts.remove_at(parts.size() - 1)
	return " ".join(parts).capitalize()


func _save() -> void:
	if _readonly():
		return
	var keep := jobs.filter(func(j: Dictionary) -> bool: return str(j["status"]) in OPEN or str(j["status"]) == "failed") \
		.map(func(j: Dictionary) -> Dictionary: return {"token": j["token"], "name": j["name"], "id": j["id"],
			"status": j["status"], "stage": j["stage"], "progress": j["progress"], "position": j["position"], "message": j["message"]})
	var f := FileAccess.open(save_file, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(keep, " "))


static func _load() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _readonly() or not FileAccess.file_exists(save_file):
		return out
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(save_file))
	if parsed is Array:
		for j: Variant in parsed:
			if j is Dictionary and str(j.get("token", "")) != "":
				out.append(j)
	return out


static func _readonly() -> bool:
	return save_file == FILE and OS.has_environment(ConfigManager.ASSETS_READONLY_ENV)
