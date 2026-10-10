extends SceneTree

## Screenshots of the grid calibration and wall suggestion UI on a fixture copy (user://feature_fixture):
##   godot --path . -s res://tools/capture/feature_shots.gd -- [--out=<dir>]
## Launcher calibration panel (Underground Outpost, Witchs Herbgarden), the 2D calibrate tool mid-drag,
## wall suggestions on Underground Outpost and Buried Temple, 3D with the accepted walls, a busy 3D
## board, toasts. Needs a display (Xvfb on headless machines). feature_shots_suite.gd does the work.


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	load("res://tests/media/gemini_mock.gd").call("offline") # a capture never reaches Google
	var out_dir := "user://feature_shots"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
	var suite: Object = load("res://tools/capture/feature_shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, out_dir)
	quit(0 if ok else 1)
