extends "res://tests/lib/assertions.gd"

## 3D tabletop tests (picking, drag rules, wall painting, effect placement, HUD wiring,
## encounter signals, video maps) on sandbox copies only.
## The checks live in tests/tabletop_3d/tabletop_3d_suite.gd (see run_suite()).
## Run: godot --headless --path . -s res://tests/tabletop_3d/test_tabletop_3d.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/tabletop_3d/tabletop_3d_suite.gd")
	reset_sandbox()
	finish()
