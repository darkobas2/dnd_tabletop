extends SceneTree

## A ready-made campaign encounter's own battle map (paid: Nano Banana 2 at 2K, about $0.10), into the template's maps/
## with a sidecar of its prompt, model, cost and grid. The brief comes from the encounter's texts, the style line from
## the campaign, the grid from StandInGrid's plan of the encounter's squares; --sketch sends a black-on-white layout of
## its walls and feature cells. Every call is reserved in the spend ledger first; --dry-run sends nothing.
##   godot --headless --path . -s res://tools/campaign_templates/generate_map.gd -- <template id> <chapter.encounter>
##     --ledger=<ledger program> [--sketch] [--again] [--model=gemini-3.1-flash-image] [--size=2K] [--dry-run] [--out=<dir>]


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	var args := {}
	var plain := PackedStringArray()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.trim_prefix("--").split("=", true, 1)
			args[kv[0]] = kv[1] if kv.size() > 1 else "true"
		else:
			plain.append(a)
	args["template"] = plain[0] if plain.size() > 0 else ""
	args["encounter"] = plain[1] if plain.size() > 1 else ""
	var runner: Object = load("res://tools/campaign_templates/template_art_run.gd").new()
	var code: int = await runner.call("run_map", self, args)
	quit(code)
