extends "res://tests/lib/assertions.gd"

## The launcher scene on a sandbox asset tree: map library and selection, grid calibration
## persisted to maps[file], roster rows autosaved in V1 format, launch semantics (rows only add
## or reuse, Start fresh with backup, restore), Animate wiring, async thumbnails only.
## The checks live in tests/launcher/launcher_suite.gd (see run_suite()).
## Run: godot --headless --path . -s res://tests/launcher/test_launcher_ui.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/launcher/launcher_suite.gd")
	reset_sandbox()
	finish()
