extends SceneTree

## Developer screenshots of the launcher and the 2D/3D tabletops on a fixture copy in user://capture_fixture (the
## real map_library and settings are never written). Needs a display (Xvfb on a headless machine):
##   godot --path . -s res://tools/capture/capture.gd -- [launcher|monsters|party|characters|character_edit|
##     character_question|preview|tabletop|tabletop_3d|tabletop_dark|tabletop_3d_dark ...] [--out=<dir>]
## capture_suite.gd does the work: an -s script is compiled before the autoloads exist and must not reference
## classes that use `Session`.

const ALL_SHOTS: PackedStringArray = ["launcher", "monsters", "party", "characters", "character_edit", "character_question",
	"preview", "tabletop", "tabletop_3d", "tabletop_dark", "tabletop_3d_dark"]


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	load("res://tests/media/gemini_mock.gd").call("offline") # a capture never reaches Google
	var shots := PackedStringArray()
	var out_dir := "user://captures"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
		elif arg in ALL_SHOTS:
			shots.append(arg)
		else:
			push_error("capture: unknown shot '%s' (known: %s)" % [arg, ", ".join(ALL_SHOTS)])
			quit(2)
			return
	if shots.is_empty():
		shots = ALL_SHOTS
	var suite: Object = load("res://tools/capture/capture_suite.gd").new()
	var ok: bool = await suite.call("run", self, shots, out_dir)
	quit(0 if ok else 1)
