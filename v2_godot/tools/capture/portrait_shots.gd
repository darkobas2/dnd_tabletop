extends SceneTree

## Screenshots of the new-character wizard's steps, the consent screen, the webcam dialog (a synthetic camera), the AI
## token's request card and review (the local mock, no paid call) and the Characters tab, on user://portrait_fixture.
## Needs a display (Xvfb on a headless machine):
##   godot --path . -s res://tools/capture/portrait_shots.gd -- [--out=<dir>] [--tag=<file suffix>]
## portrait_shots_suite.gd does the work (an -s script must not reference classes that use `Session`).


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	load("res://tests/media/gemini_mock.gd").call("offline") # a capture never reaches Google
	var out_dir := "user://captures"
	var tag := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
		elif arg.begins_with("--tag="):
			tag = arg.trim_prefix("--tag=")
	OS.set_environment("DND_NO_CAMERA", "1") # the real webcams stay closed
	var suite: Object = load("res://tools/capture/portrait_shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, out_dir, tag)
	quit(0 if ok else 1)
