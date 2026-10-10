extends "res://tests/lib/assertions.gd"

## The character sheet, the party's rest dialogs, the XP award and the new-character picker, driven through the HUD and
## the launcher on a sandbox asset tree. The checks live in tests/ui/sheet_suite.gd (see run_suite()).


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/ui/sheet_suite.gd")
	reset_sandbox()
	finish()
