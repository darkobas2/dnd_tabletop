extends SceneTree

## Drives the app through a whole session on a fixture copy and screenshots every step:
## launcher -> 2D table (HUD, dock, menus, dialogs, tools, living map, player view) -> 3D -> 2D ->
## exit -> relaunch (state kept) -> the Swamp video map in 2D and 3D. Needs a display.
## Run: godot --path . -s res://tools/walkthrough/walkthrough.gd -- [--out=<dir>] [--browser] [--skip-video]
## --browser also connects a real headless Chromium to the player view (python3 + websockets).
## The work is done by walkthrough_suite.gd (loaded at runtime, after the autoloads exist).


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	load("res://tests/media/gemini_mock.gd").call("offline") # a capture never reaches Google
	var out := "user://walkthrough"
	var browser := false
	var video := true
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a == "--browser":
			browser = true
		elif a == "--skip-video":
			video = false
	var suite: RefCounted = load("res://tools/walkthrough/walkthrough_suite.gd").new()
	var ok: bool = await suite.call("run", self, out, browser, video)
	quit(0 if ok else 1)
