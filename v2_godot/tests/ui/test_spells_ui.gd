extends "res://tests/lib/assertions.gd"

## Casting, resolving and Concentration at the table, and the level-up wizard, driven through the HUD, the character
## sheet and the launcher on a sandbox asset tree. The checks live in tests/ui/spells_suite.gd (see run_suite()).


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/ui/spells_suite.gd")
	reset_sandbox()
	finish()
