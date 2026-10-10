extends "res://tests/lib/assertions.gd"

## Resolve at the table with monsters made from SRD stat blocks; the checks live in tests/ui/monster_resolve_suite.gd.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/ui/monster_resolve_suite.gd")
	reset_sandbox()
	finish()
