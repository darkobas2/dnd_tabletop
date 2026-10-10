extends SceneTree

## Screenshots of the phones' spells and level-ups at the DM's tables: a phone's aimed Fireball as a dashed ghost on the
## 2D table with the corner panel (Accept / Adjust / Reject, a level-up's Review…), the area being placed anew, the
## level-up wizard opened on a phone's request, and the ghost on the 3D table; on user://spell_phone_fixture with the
## phones simulated over raw sockets. Needs a display (Xvfb on a headless machine):
##   godot --path . -s res://tools/capture/spell_phone_shots.gd -- [--out=<dir>]
## spell_phone_shots_suite.gd does the work (an -s script must not reference classes that use `Session`).


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	load("res://tests/media/gemini_mock.gd").call("offline") # a capture never reaches Google
	var out_dir := "user://captures"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
	var suite: Object = load("res://tools/capture/spell_phone_shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, out_dir)
	quit(0 if ok else 1)
