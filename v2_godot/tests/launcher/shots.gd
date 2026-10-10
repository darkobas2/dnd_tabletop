extends SceneTree

## Launcher screenshots on a private fixture (never the real library):
##   shot tests/launcher/shots.gd 1280x720 -- --out=<dir> [--tag=720p]
## The work is in shots_suite.gd, loaded at runtime (an -s script cannot reference LauncherUI).


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	var out_dir := "user://launcher_shots"
	var tag := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
		elif arg.begins_with("--tag="):
			tag = arg.trim_prefix("--tag=")
	var suite: Object = load("res://tests/launcher/shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, out_dir, tag)
	quit(0 if ok else 1)
