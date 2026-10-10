extends SceneTree

## Screenshots of a ready-made campaign at the table with a phone: the DM's views at the window's size (the Campaign tab
## with 📚 Ready-made open, the Campaign tab on The Fallen Oak and its End encounter dialog, the first encounter at the 2D
## table with the Story and Phones panels) and a phone at 390 × 844
## in headless Chromium (the Handouts tab with a template handout, Burning Hands aimed at the template's wolves). Needs a
## display (Xvfb on a headless machine); the phone shots need chromium and python3 websockets:
##   godot --path . -s res://tools/capture/template_night_shots.gd -- [shot ...] [--out=<dir>]
## template_night_shots_suite.gd does the work (an -s script must not reference classes that use `Session`).

const ALL_SHOTS: PackedStringArray = ["picker", "campaign", "end", "table", "phone_handout", "phone_aim"]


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
			push_error("template_night_shots: unknown shot '%s' (known: %s)" % [arg, ", ".join(ALL_SHOTS)])
			quit(2)
			return
	if shots.is_empty():
		shots = ALL_SHOTS
	var suite: Object = load("res://tools/capture/template_night_shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, shots, out_dir)
	quit(0 if ok else 1)
