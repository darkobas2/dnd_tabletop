extends SceneTree

## Screenshots of the level-up wizard (class, hit points, choices, spells, review), the cast dialog, a Fireball being
## placed, its Resolve dialog and the Concentration check, on user://spell_fixture (copies of the adventure config and
## Forest, the token folders linked read-only, four characters). Needs a display (Xvfb on a headless machine):
##   godot --path . -s res://tools/capture/spell_shots.gd -- [shot ...] [--out=<dir>] [--tag=<file suffix>]
## spell_shots_suite.gd does the work (an -s script must not reference classes that use `Session`).

const ALL_SHOTS: PackedStringArray = ["levelup_class", "levelup_hp", "levelup_choices", "levelup_spells", "levelup_review",
	"cast_spell", "fireball_place", "resolve", "concentration"]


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
			push_error("spell_shots: unknown shot '%s' (known: %s)" % [arg, ", ".join(ALL_SHOTS)])
			quit(2)
			return
	if shots.is_empty():
		shots = ALL_SHOTS
	var suite: Object = load("res://tools/capture/spell_shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, shots, out_dir, tag)
	quit(0 if ok else 1)
