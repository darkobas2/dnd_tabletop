extends SceneTree
## Shared setup of the Veo suites: a sandbox copy of the library, sample clips made with ffmpeg, the local mock
## server (python3, free port, exits with this process) and a random dummy GEMINI_API_KEY that every written file
## is scanned for afterwards. Nothing here talks to the network.

const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"
const COLS := 32
const ROWS := 22

var sandbox_res := ""    ## user:// sandbox of the running suite (suite_sandbox())
var failures := 0
var passes := 0
var lib := ""            # frozen copy of the library (the live configs change between sessions)
var sandbox := ""
var slib := ""           # sandbox copy: <sandbox>/map_library
var key := ""
var media: MediaService
var mock_pid := -1
var mock_base := ""
var mock_log := ""
var sample_ok := ""
var sample_pan := ""
var first_jpg := ""


func _init() -> void:
	await process_frame
	sandbox_res = suite_sandbox()
	key = "TEST-KEY-%s" % ("%d|%d" % [Time.get_ticks_usec(), randi()]).sha256_text().left(24)
	OS.set_environment("GEMINI_API_KEY", key)   # never the real key
	OS.set_environment("VEO_BASE_URL", "http://127.0.0.1:9/v1beta") # a client without the mock's address fails here
	lib = ProjectSettings.globalize_path("res://tests/data/fixtures/map_library").simplify_path()
	sandbox = ProjectSettings.globalize_path(sandbox_res)
	_rm_tree(sandbox)
	DirAccess.make_dir_recursive_absolute(sandbox)
	media = root.get_node_or_null(^"Media") as MediaService
	check(media != null, "Media autoload is registered")
	if media == null:
		quit(1)
		return
	media.video_cache_dir = sandbox_res + "/video_cache"
	media.poster_cache_dir = sandbox_res + "/poster_cache"
	var t0 := Time.get_ticks_msec()
	_setup_library()
	if await _setup_samples_and_mock():
		await run_tests()
	test_key_never_written()
	_stop_mock()
	print("\n%d passed, %d failed (%.1f s)" % [passes, failures, (Time.get_ticks_msec() - t0) / 1000.0])
	quit(1 if failures > 0 else 0)


## Overridden by each suite.
func run_tests() -> void:
	await process_frame


## Overridden by each suite, so suites never share state.
func suite_sandbox() -> String:
	return "user://test_veo"


func check(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		passes += 1
		print("PASS  ", name)
	else:
		failures += 1
		print("FAIL  ", name, ("  -- " + detail) if detail != "" else "")


func wait_until(cond: Callable, timeout_s: float) -> bool:
	var until := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while not cond.call():
		if Time.get_ticks_msec() > until:
			return false
		await process_frame
	return true


func frames(n: int) -> void:
	for i in n:
		await process_frame


func ffmpeg(args: PackedStringArray) -> int:
	return OS.execute("ffmpeg", PackedStringArray(["-hide_banner", "-nostdin", "-loglevel", "error", "-y"]) + args, [], true)


func ffprobe(path: String, entries: String) -> String:
	var out := []
	OS.execute("ffprobe", PackedStringArray(["-v", "error", "-show_entries", entries, "-of", "compact=p=0:nk=1",
		"file:" + path]), out, true)
	return str(out[0]).strip_edges() if out.size() > 0 else ""


func copy_file(from: String, to: String) -> void:
	SafeFiles.copy_file(from, to)


func _rm_tree(path: String) -> void:
	SafeFiles.remove_tree(path)


func files_in(dir: String) -> PackedStringArray:
	var d := DirAccess.open(dir)
	return d.get_files() if d else PackedStringArray()


## Collects a pipeline's stages, progress values and its finished result.
func watch(p: VeoPipeline) -> Dictionary:
	var box := {"stages": [], "progress": [], "result": null}
	p.stage_changed.connect(func(st: StringName, _m: String) -> void:
		if box.stages.is_empty() or box.stages[-1] != st:
			box.stages.append(st))
	p.progress_changed.connect(func(f: float, _m: String) -> void: box.progress.append(f))
	p.finished.connect(func(r: Dictionary) -> void: box.result = r)
	return box


func make_client() -> VeoClient:
	var c := VeoClient.new()
	c.base_url = mock_base
	c.poll_interval_s = 0.2
	c.max_backoff_s = 0.3
	return c


func make_pipeline() -> VeoPipeline:
	var p := VeoPipeline.new()
	p.jobs_dir = sandbox_res + "/jobs"
	p.living_cache_dir = sandbox_res + "/living_maps"
	p.project_root = sandbox
	p.media = media
	p.client = make_client()
	root.add_child(p)
	return p


func map_path() -> String:
	return slib.path_join("Forest").path_join(MAP_FILE)


func request_for(req: Dictionary) -> Dictionary:
	var base := {"map_path": map_path(), "cols": COLS, "rows": ROWS, "category_dir": slib.path_join("Forest"),
		"model": VeoCatalog.DEFAULT_MODEL, "resolution": "720p", "duration_s": 8,
		"prompt": VeoPrompts.build_auto_prompt({"foliage": 0.3, "water": 0.02}), "hybrid": true, "loop": true,
		"confirmed_cost_usd": 0.40}
	for k in req:
		base[k] = req[k]
	return base


func mock_request(method: int, path: String, body: String = "") -> Dictionary:
	var h := HTTPRequest.new()
	h.timeout = 10.0
	root.add_child(h)
	if h.request(mock_base.trim_suffix("/v1beta") + path, PackedStringArray(["Content-Type: application/json"]), method, body) != OK:
		h.queue_free()
		return {}
	var res: Array = await h.request_completed
	h.queue_free()
	var parsed: Variant = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8())
	return parsed if parsed is Dictionary else {}


func scenario(mode: String, video: String = "", polls: int = 2, apply_to_existing: bool = false) -> void:
	await mock_request(HTTPClient.METHOD_POST, "/__mock/scenario", JSON.stringify({"mode": mode, "video": video,
		"polls": polls, "apply_to_existing": apply_to_existing}))


func mock_requests() -> Array:
	var r := await mock_request(HTTPClient.METHOD_GET, "/__mock/requests")
	return r.get("requests", [])


func _setup_library() -> void:
	slib = sandbox.path_join("map_library")
	copy_file(lib.path_join("config.json"), slib.path_join("config.json"))
	copy_file(lib.path_join("Forest").path_join(MAP_FILE), map_path())
	copy_file(lib.path_join("Forest/config.json"), slib.path_join("Forest/config.json"))
	check(FileAccess.file_exists(map_path()), "sandbox library copied")


func _setup_samples_and_mock() -> bool:
	print("\n== mock server")
	var prep := VeoFrame.prepare(map_path(), "720p", sandbox.path_join("samples"))
	first_jpg = prep.get("jpg", "")
	# a static "Veo output" (the prepared frame with film grain) and one that pans (fails the drift gate)
	sample_ok = sandbox.path_join("samples/veo_ok.mp4")
	sample_pan = sandbox.path_join("samples/veo_pan.mp4")
	var e1 := ffmpeg(["-loop", "1", "-i", "file:" + first_jpg, "-vf", "noise=alls=8:allf=t,format=yuv420p", "-t", "3",
		"-r", "24", "-c:v", "libx264", "-crf", "23", "file:" + sample_ok])
	var e2 := ffmpeg(["-loop", "1", "-i", "file:" + first_jpg, "-vf", "scale=1344:756,crop=1280:720:x='t*15':y=0,format=yuv420p",
		"-t", "3", "-r", "24", "-c:v", "libx264", "-crf", "23", "file:" + sample_pan])
	check(e1 == 0 and e2 == 0 and FileAccess.file_exists(sample_ok) and FileAccess.file_exists(sample_pan),
		"sample clips made with ffmpeg")
	var port_file := sandbox.path_join("mock.port")
	mock_log = sandbox.path_join("mock_requests.log")
	mock_pid = OS.create_process("python3", PackedStringArray([ProjectSettings.globalize_path("res://tests/media/mock_veo_server.py"),
		"--port", "0", "--port-file", port_file, "--video", sample_ok, "--models",
		ProjectSettings.globalize_path("res://tests/media/fixtures/veo_models.json"), "--log", mock_log,
		"--max-page-size", "20", "--parent-pid", str(OS.get_process_id())]))
	var up := await wait_until(func() -> bool: return FileAccess.file_exists(port_file), 10.0)
	check(mock_pid > 0 and up, "mock server started (python3)", "pid %d" % mock_pid)
	if not up:
		return false
	mock_base = "http://127.0.0.1:%s/v1beta" % FileAccess.get_file_as_string(port_file).strip_edges()
	print("      mock at ", mock_base)
	return true


func _stop_mock() -> void:
	if mock_pid > 0:
		OS.kill(mock_pid)
		mock_pid = -1


func test_key_never_written() -> void:
	print("\n== the API key never reaches the disk")
	var roots := [sandbox, ProjectSettings.globalize_path("user://logs")]
	var scanned := [0]
	var hits := PackedStringArray()
	var needle := key.to_utf8_buffer()
	for r in roots:
		_scan_for(String(r), needle, hits, scanned)
	check(scanned[0] > 10 and hits.is_empty(), "no file contains the key (%d files scanned, incl. Godot's log and the mock's log)" % scanned[0],
		", ".join(hits))
	var log_text := FileAccess.get_file_as_string(mock_log)
	check(log_text.contains("key_sha=" + key.sha256_text().left(12)) and not log_text.contains(key),
		"the mock received the key (seen by its hash only)")


func _scan_for(dir: String, needle: PackedByteArray, hits: PackedStringArray, scanned: Array) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f in d.get_files():
		var p := dir.path_join(f)
		if FileAccess.get_size(p) > 64 * 1024 * 1024:
			continue
		scanned[0] += 1
		if find_bytes(FileAccess.get_file_as_bytes(p), needle) >= 0:
			hits.append(p)
	for sub in SafeFiles.subfolders(dir):
		_scan_for(dir.path_join(sub), needle, hits, scanned)


func find_bytes(hay: PackedByteArray, needle: PackedByteArray) -> int:
	if needle.is_empty():
		return -1
	var first := needle[0]
	var i := hay.find(first)
	while i >= 0 and i + needle.size() <= hay.size():
		if hay.slice(i, i + needle.size()) == needle:
			return i
		i = hay.find(first, i + 1)
	return -1
