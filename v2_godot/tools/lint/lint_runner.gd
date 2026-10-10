extends SceneTree

## Loads every script given after "--" once the autoloads exist (so `Session` resolves), printing LINT-BEGIN/END
## around each; tools/lint/lint.sh promotes every warning to an error first.


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	var own: String = (get_script() as Script).resource_path
	for path in OS.get_cmdline_user_args():
		print("LINT-BEGIN ", path)
		# Recompiling this running script would replace its code mid-loop; it was compiled at startup.
		var mode := ResourceLoader.CACHE_MODE_REUSE if path == own else ResourceLoader.CACHE_MODE_IGNORE
		if ResourceLoader.load(path, "", mode) == null:
			print("LINT-FAIL ", path)
		print("LINT-END ", path)
	quit(0)
