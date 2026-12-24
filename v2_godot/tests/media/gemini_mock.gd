extends RefCounted
## The local Gemini mock (tests/media/mock_veo_server.py) for the portrait suites and tools: a free port, it ends with this
## process; a random dummy GEMINI_API_KEY, GEMINI_BASE_URL and VEO_BASE_URL point the app at it. Nothing reaches the
## network.

## Nothing listens there: a call made without the mock fails at once, on this machine.
const DEAD_URL := "http://127.0.0.1:9/v1beta"

var pid := -1
## http://127.0.0.1:<port>/v1beta
var base := ""
var log_path := ""
var key := ""
var tree: SceneTree


## [param dir]: an absolute sandbox folder for the port file and the request log.
func start(p_tree: SceneTree, dir: String) -> bool:
	tree = p_tree
	DirAccess.make_dir_recursive_absolute(dir)
	var port_file := dir.path_join("mock.port")
	if FileAccess.file_exists(port_file):
		DirAccess.remove_absolute(port_file)
	log_path = dir.path_join("mock.log")
	var dummy := dir.path_join("dummy.mp4")
	var f := FileAccess.open(dummy, FileAccess.WRITE)
	f.store_string("x")
	f.close()
	pid = OS.create_process("python3", PackedStringArray([ProjectSettings.globalize_path("res://tests/media/mock_veo_server.py"),
		"--port", "0", "--port-file", port_file, "--video", dummy, "--models",
		ProjectSettings.globalize_path("res://tests/media/fixtures/veo_models.json"), "--log", log_path,
		"--parent-pid", str(OS.get_process_id())]))
	var until := Time.get_ticks_msec() + 10000
	while not FileAccess.file_exists(port_file) and Time.get_ticks_msec() < until:
		await tree.process_frame
	if pid <= 0 or not FileAccess.file_exists(port_file):
		return false
	base = "http://127.0.0.1:%s/v1beta" % FileAccess.get_file_as_string(port_file).strip_edges()
	key = "TEST-KEY-%s" % ("%d|%d" % [Time.get_ticks_usec(), randi()]).sha256_text().left(24)
	OS.set_environment(GeminiHttp.ENV_KEY, key)
	OS.set_environment(GeminiImageClient.ENV_BASE_URL, base)
	OS.set_environment(VeoClient.ENV_BASE_URL, base)
	return true


func stop() -> void:
	if pid > 0:
		OS.kill(pid)
		pid = -1
	OS.set_environment(GeminiImageClient.ENV_BASE_URL, DEAD_URL)
	OS.set_environment(VeoClient.ENV_BASE_URL, DEAD_URL)


## No API key, and the Gemini and Veo APIs on DEAD_URL: whatever runs next in this process cannot reach Google.
static func offline() -> void:
	OS.unset_environment(GeminiHttp.ENV_KEY)
	OS.unset_environment(SiteAccount.ENV_TOKEN)
	OS.set_environment(SiteAccount.ENV_URL, DEAD_URL.trim_suffix("/v1beta"))
	OS.set_environment(GeminiImageClient.ENV_BASE_URL, DEAD_URL)
	OS.set_environment(VeoClient.ENV_BASE_URL, DEAD_URL)


## The answer to image requests made from now on (modes: see mock_veo_server.py).
func scenario(mode: String, image: String = "", delay: float = 0.0) -> void:
	await _call(HTTPClient.METHOD_POST, "/__mock/image_scenario", JSON.stringify({"mode": mode, "image": image, "delay": delay}))


## Speech from now on: "stream", "unsupported" (404 for the stream), "error" (an error event after one piece),
## "error_first" (an error event before any audio, like 2.5 models), "slow";
## [param delay] between streamed writes. Clears tts_requests().
func tts_scenario(mode: String, delay: float = 0.05) -> void:
	await _call(HTTPClient.METHOD_POST, "/__mock/tts_scenario", JSON.stringify({"mode": mode, "delay": delay}))


## Every speech request since the last tts_scenario(): {kind: stream|unary|hung_up, model, text, voice}.
func tts_requests() -> Array:
	return (await _call(HTTPClient.METHOD_GET, "/__mock/tts_requests")).get("requests", [])


## Summaries of every image request so far.
func requests() -> Array:
	return (await _call(HTTPClient.METHOD_GET, "/__mock/image_requests")).get("requests", [])


func _call(method: int, path: String, body: String = "") -> Dictionary:
	var h := HTTPRequest.new()
	h.timeout = 10.0
	tree.root.add_child(h)
	h.request(base.trim_suffix("/v1beta") + path, PackedStringArray(["Content-Type: application/json"]), method, body)
	var res: Array = await h.request_completed
	h.queue_free()
	var parsed: Variant = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8())
	return parsed if parsed is Dictionary else {}
