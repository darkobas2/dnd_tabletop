extends "res://tests/lib/assertions.gd"

## HUD dialogs (HpDialog, CreatureEditorDialog, TokenPicker, EnterInitiativeDialog,
## ConfirmDialog, SaveFailureDialog) driven programmatically on a sandbox copy of the Forest
## encounter. The checks live in tests/ui/dialogs_suite.gd (see run_suite()).
## Run: godot --headless --path . -s res://tests/ui/test_dialogs.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/ui/dialogs_suite.gd")
	reset_sandbox()
	finish()
