extends SceneTree

## 3D table screenshots of installed campaign encounters with the kit's walls and props (needs a display; the work is
## in kit_shots_suite.gd). Each encounter folder (relative to BASE/campaigns) is copied into a fixture first:
##   godot --path . -s res://tools/capture/kit_shots.gd -- "<campaign>/<chapter>/<encounter>" ... [--out=<dir>]
##   [--map=<file>] (another map of the folder) [--yaw=<deg>] [--kit] (kit on) [--mood] (the torchlit look) [--hero=<x>,<z>] (adds a low close shot looking at that cell)


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	load("res://tests/media/gemini_mock.gd").call("offline") # a capture never reaches Google
	var encounters := PackedStringArray()
	var out_dir := "user://captures"
	var opts := {}
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
		elif arg.begins_with("--map="):
			opts["map"] = arg.trim_prefix("--map=")
		elif arg.begins_with("--yaw="):
			opts["yaw"] = float(arg.trim_prefix("--yaw="))
		elif arg == "--kit":
			opts["kit"] = true
		elif arg == "--mood":
			opts["mood"] = true
		elif arg.begins_with("--hero="):
			var xz := arg.trim_prefix("--hero=").split(",")
			opts["hero"] = Vector2(float(xz[0]), float(xz[1]))
		else:
			encounters.append(arg)
	if encounters.is_empty():
		push_error("kit_shots: name at least one encounter folder")
		quit(2)
		return
	var suite: Object = load("res://tools/capture/kit_shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, encounters, out_dir, opts)
	quit(0 if ok else 1)
