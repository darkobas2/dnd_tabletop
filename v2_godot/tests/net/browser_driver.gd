extends RefCounted

## Drives tests/net/browser_probe.py (headless Chromium over the DevTools protocol) from a test script: one command
## at a time, awaited frame by frame so the Godot server keeps being polled meanwhile.

var _tree: SceneTree
var _pipe: FileAccess
var _pid := -1
var _buf := ""
var _next_id := 0
var _pending: Dictionary = {}


func _init(tree: SceneTree) -> void:
	_tree = tree


static func available() -> bool:
	var out := []
	if OS.execute("bash", ["-c", "command -v chromium || command -v chromium-browser || command -v google-chrome || command -v google-chrome-stable"], out) != 0:
		return false
	return OS.execute("python3", ["-c", "import websockets"], out) == 0


func start() -> bool:
	var script := ProjectSettings.globalize_path("res://tests/net/browser_probe.py")
	var h: Dictionary = OS.execute_with_pipe("python3", ["-u", script], false)
	if h.is_empty() or int(h.get("pid", -1)) <= 0:
		return false
	_pid = int(h["pid"])
	_pipe = h["stdio"]
	return true


## Closes Chromium and waits for it: a browser left behind would keep reconnecting to the server.
func stop() -> void:
	if _pid > 0 and OS.is_process_running(_pid):
		await command("quit", {}, 15000)
		var t0 := Time.get_ticks_msec()
		while OS.is_process_running(_pid) and Time.get_ticks_msec() - t0 < 10000:
			await _tree.process_frame
		if OS.is_process_running(_pid):
			OS.kill(_pid)
	_pid = -1
	_pipe = null


## One command; its JSON result ({} on timeout).
func command(cmd: String, args: Dictionary = {}, timeout_ms: int = 20000) -> Dictionary:
	if _pipe == null:
		return {}
	_next_id += 1
	var id := _next_id
	var msg := args.duplicate()
	msg["cmd"] = cmd
	msg["id"] = id
	_pipe.store_line(JSON.stringify(msg))
	_pipe.flush()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		_drain()
		if _pending.has(id):
			var r: Dictionary = _pending[id]
			_pending.erase(id)
			return r
		if not OS.is_process_running(_pid):
			return {}
		await _tree.process_frame
	return {}


func eval(expr: String) -> Variant:
	var r := await command("eval", {"expr": expr})
	if not r.get("ok", false):
		print("  eval failed: ", expr.left(90), " -> ", str(r.get("value", r.get("error", ""))))
	return r.get("value")


func wait(expr: String, timeout_s: float = 10.0) -> bool:
	var r := await command("wait", {"expr": expr, "timeout": timeout_s}, int(timeout_s * 1000.0) + 5000)
	if not r.get("ok", false):
		print("  wait failed: ", expr.left(100), " -> last value ", str(r.get("value")))
	return r.get("ok", false)


func logs() -> Array:
	return (await command("logs")).get("logs", [])


func _drain() -> void:
	if _pipe == null:
		return
	var txt := _pipe.get_as_text()
	if txt == "":
		return
	_buf += txt
	while true:
		var nl := _buf.find("\n")
		if nl < 0:
			break
		var line := _buf.substr(0, nl).strip_edges()
		_buf = _buf.substr(nl + 1)
		if line == "":
			continue
		var v: Variant = JSON.parse_string(line)
		if typeof(v) == TYPE_DICTIONARY and v.has("id") and v["id"] != null:
			_pending[int(v["id"])] = v
