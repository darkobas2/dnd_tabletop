extends SceneTree

## The paid A/B test to run once before AI tokens are used at the table (ROADMAP A2): your own photo through each priced
## image model at 1K, keyed and drawn as the table draws it, with the real cost and the time per model, and a contact
## sheet to judge likeness, background flatness and the rim. Nothing is sent without --adult (the photo shows an adult who
## agreed) and --confirm-usd of at least the total it prints first.
##   godot --headless --path . -s res://tools/portrait_ab/portrait_ab.gd -- --photo=<file> --adult --confirm-usd=0.25
##     [--species=human] [--class=fighter] [--style=sticker] [--models=id,id] [--out=<dir>]


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "true"
	var runner: Object = load("res://tools/portrait_ab/portrait_ab_run.gd").new()
	var code: int = await runner.call("run", self, args)
	quit(code)
