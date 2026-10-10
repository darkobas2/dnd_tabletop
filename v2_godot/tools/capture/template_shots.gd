extends SceneTree

## Screenshots of installed ready-made campaigns (needs a display; the work is in template_shots_suite.gd):
##   godot --path . -s res://tools/capture/template_shots.gd -- [shot ...] [--out=<dir>] [--ruleset=srd-5.1] [--party=3]

const ALL_SHOTS: PackedStringArray = ["picker", "campaign", "table_lodge", "table_bone_pit", "table_tide_gate",
	"table_prison", "table_brood"]


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	load("res://tests/media/gemini_mock.gd").call("offline") # a capture never reaches Google
	var shots := PackedStringArray()
	var out_dir := "user://captures"
	var install := {}
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
		elif arg.begins_with("--ruleset="):
			install["ruleset"] = arg.trim_prefix("--ruleset=")
		elif arg.begins_with("--party="):
			install["party_size"] = arg.trim_prefix("--party=").to_int()
		elif arg in ALL_SHOTS:
			shots.append(arg)
		else:
			push_error("template_shots: unknown shot '%s' (known: %s)" % [arg, ", ".join(ALL_SHOTS)])
			quit(2)
			return
	if shots.is_empty():
		shots = ALL_SHOTS
	var suite: Object = load("res://tools/capture/template_shots_suite.gd").new()
	var ok: bool = await suite.call("run", self, shots, out_dir, install)
	quit(0 if ok else 1)
