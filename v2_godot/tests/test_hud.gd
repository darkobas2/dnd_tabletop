extends "res://tests/lib/assertions.gd"

## TabletopHUD / CombatDock tests (DESIGN §3.4 contract + behavior) on a sandbox copy of the
## Forest encounter. The checks live in tests/suites/hud_suite.gd (see run_suite()).
## Run: godot --headless --path . -s res://tests/test_hud.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/suites/hud_suite.gd")
	reset_sandbox()
	finish()
