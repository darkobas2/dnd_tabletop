extends "res://tests/lib/assertions.gd"

## The new-character wizard and the AI token from a photo, driven through the dialogs and the launcher on a sandbox asset
## tree against the local Gemini mock. The checks live in tests/ui/wizard_suite.gd (see run_suite()).


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/ui/wizard_suite.gd")
	reset_sandbox()
	finish()
