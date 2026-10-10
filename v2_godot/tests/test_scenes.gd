extends "res://tests/lib/assertions.gd"

## Scene integration tests: 2D / 3D tabletops and the launcher on the Session (shared encounter,
## view switches, autosave, video maps, roster merge), on sandbox copies only.
## The checks live in tests/suites/scene_suite.gd (see run_suite()).
## Run: godot --headless --path . -s res://tests/test_scenes.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/suites/scene_suite.gd")
	reset_sandbox()
	finish()
