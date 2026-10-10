extends SceneTree

## Developer screenshots of a campaign's progress on user://progress_fixture (a homebrew campaign on library map copies,
## four characters, a past session and a running one, loot, quests, NPCs, the calendar, flags, handouts, read-aloud
## texts and a player version). Needs a display (Xvfb on a headless machine):
##   godot --path . -s res://tools/capture/progress_shots.gd -- [shot ...] [--out=<dir>] [--tag=<file suffix>]
## progress_shots_suite.gd does the work (an -s script must not reference classes that use `Session`).

const ALL_SHOTS: PackedStringArray = ["start", "campaign", "sessions", "loot", "quests", "npcs", "calendar", "handouts", "read_aloud",
	"end", "table", "table_handouts", "table_3d"]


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
			push_error("progress_shots: unknown shot '%s' (known: %s)" % [arg, ", ".join(ALL_SHOTS)])
			quit(2)
			return
	if shots.is_empty():
		shots = ALL_SHOTS
	var suite: Object = load("res://tools/capture/progress_shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, shots, out_dir, tag)
	quit(0 if ok else 1)
