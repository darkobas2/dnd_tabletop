extends "res://tests/lib/assertions.gd"

## The DM's attack dialog at the table; the checks live in tests/ui/attack_dialog_suite.gd.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/ui/attack_dialog_suite.gd")
	reset_sandbox()
	finish()
