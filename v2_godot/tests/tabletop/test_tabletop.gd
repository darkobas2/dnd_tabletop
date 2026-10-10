extends "res://tests/lib/assertions.gd"

## 2D tabletop tests on a sandbox copy of the Forest encounter: tools with simulated input, hotkeys,
## view reactions to encounter signals, token visuals, fog, living map, idle frame cost.
## The checks live in tests/tabletop/tabletop_suite.gd (see run_suite()).
## Run: godot --headless --path . -s res://tests/tabletop/test_tabletop.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/tabletop/tabletop_suite.gd")
	reset_sandbox()
	finish()
