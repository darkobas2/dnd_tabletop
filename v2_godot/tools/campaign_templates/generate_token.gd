extends SceneTree

## A ready-made campaign creature's round token (paid: a 1K picture, about $0.03-0.07), transparent outside its circle,
## into the template's tokens/ with a sidecar of its prompt, model and cost. <creature> is the group's name or its number
## in the encounter's monster list. Every call is reserved in the spend ledger first; --dry-run sends nothing.
##   godot --headless --path . -s res://tools/campaign_templates/generate_token.gd -- <template id> <chapter.encounter>
##     <creature> --ledger=<ledger program> [--again] [--model=gemini-3.1-flash-image] [--size=1K] [--dry-run] [--out=<dir>]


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
	args["creature"] = " ".join(plain.slice(2))
	var runner: Object = load("res://tools/campaign_templates/template_art_run.gd").new()
	var code: int = await runner.call("run_token", self, args)
	quit(code)
