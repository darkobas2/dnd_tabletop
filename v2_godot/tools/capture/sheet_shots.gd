extends SceneTree

## Screenshots of the character sheet (a caster and a martial of each edition, a Features tab), the Spells editor, the
## party's Short and Long Rest, the XP award and the new-character picker, on user://sheet_fixture (copies of the adventure config and
## Forest, the token folders linked read-only, four characters). Needs a display (Xvfb on a headless machine):
##   godot --path . -s res://tools/capture/sheet_shots.gd -- [shot ...] [--out=<dir>] [--tag=<file suffix>]
## sheet_shots_suite.gd does the work (an -s script must not reference classes that use `Session`).

const ALL_SHOTS: PackedStringArray = ["sheet_caster_2024", "sheet_martial_2024", "sheet_caster_2014", "sheet_martial_2014",
	"sheet_features", "spells_editor", "spells_editor_feat", "short_rest", "long_rest", "xp_award", "new_character"]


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
			push_error("sheet_shots: unknown shot '%s' (known: %s)" % [arg, ", ".join(ALL_SHOTS)])
			quit(2)
			return
	if shots.is_empty():
		shots = ALL_SHOTS
	var suite: Object = load("res://tools/capture/sheet_shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, shots, out_dir, tag)
	quit(0 if ok else 1)
