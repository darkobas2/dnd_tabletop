extends SceneTree

## Generates a random dungeon level (DungeonGen + LevelMap) in a fixture, puts a party and monsters in it and saves
## 3D table screenshots (needs a display; the work is in level_shots_suite.gd):
##   godot --path . -s res://tools/capture/level_shots.gd -- [--seed=<n>] [--size=<cols>x<rows>] [--mood] [--cave] [--walk] (moves a hero and reports its walk)
##   [--monsters=Wolf,Brown_Bear,...] (monster_tokens stems) [--target] (a hero aims an attack) [--out=<dir>]


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	load("res://tests/media/gemini_mock.gd").call("offline") # a capture never reaches Google
	var opts := {"seed": 7, "size": Vector2i(30, 22), "mood": false, "cave": false, "walk": false, "out": "user://captures"}
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			opts["seed"] = int(arg.trim_prefix("--seed="))
		elif arg.begins_with("--size="):
			var p := arg.trim_prefix("--size=").split("x")
			opts["size"] = Vector2i(int(p[0]), int(p[1]))
		elif arg == "--mood":
			opts["mood"] = true
		elif arg == "--cave":
			opts["cave"] = true
		elif arg == "--walk":
			opts["walk"] = true
		elif arg.begins_with("--monsters="):
			opts["monsters"] = arg.trim_prefix("--monsters=").split(",")
		elif arg == "--target":
			opts["target"] = true
		elif arg.begins_with("--out="):
			opts["out"] = arg.trim_prefix("--out=")
	var suite: Object = load("res://tools/capture/level_shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, opts)
	quit(0 if ok else 1)
