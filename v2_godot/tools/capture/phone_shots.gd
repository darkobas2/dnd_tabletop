extends SceneTree

## Screenshots of the DM's side of the phones: the requests panel on the 2D table (with a ping; folded), the Players window's
## Requests and Seats tabs, the roll-request dialog and a phone photo's request card (the local mock, no paid call), on
## user://phone_fixture with phones simulated over raw sockets. Needs a display (Xvfb on a headless machine):
##   godot --path . -s res://tools/capture/phone_shots.gd -- [--out=<dir>]
## phone_shots_suite.gd does the work (an -s script must not reference classes that use `Session`).


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	load("res://tests/media/gemini_mock.gd").call("offline") # a capture never reaches Google
	var out_dir := "user://captures"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
	var suite: Object = load("res://tools/capture/phone_shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, out_dir)
	quit(0 if ok else 1)
