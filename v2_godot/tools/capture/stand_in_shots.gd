extends SceneTree

## Developer screenshots of the AI map dialog on user://stand_in_fixture (a homebrew campaign whose encounters have no
## map yet), answered by the local Gemini mock with a library map (no paid call). Needs a display (Xvfb):
##   godot --path . -s res://tools/capture/stand_in_shots.gd -- [shot ...] [--out=<dir>] [--tag=<file suffix>]
## stand_in_shots_suite.gd does the work (an -s script must not reference classes that use `Session`).

const ALL_SHOTS: PackedStringArray = ["menu", "start", "sketch", "review", "lines", "saved", "campaign"]


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	load("res://tests/media/gemini_mock.gd").call("offline") # a capture never reaches Google
	var shots := PackedStringArray()
	var out_dir := "user://captures"
	var tag := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
		elif arg.begins_with("--tag="):
			tag = arg.trim_prefix("--tag=")
		elif arg in ALL_SHOTS:
			shots.append(arg)
		else:
			push_error("stand_in_shots: unknown shot '%s' (known: %s)" % [arg, ", ".join(ALL_SHOTS)])
			quit(2)
			return
	if shots.is_empty():
		shots = ALL_SHOTS
	var suite: Object = load("res://tools/capture/stand_in_shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, shots, out_dir, tag)
	quit(0 if ok else 1)
