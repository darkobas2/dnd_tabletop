extends "res://tests/lib/assertions.gd"

## What the table's story shows on the phones and the TV, checked frame by frame: read-aloud texts end with their
## encounter, "📨 Showing now" takes anything off, "Previously…" carries neither NPC attitudes nor story flags and reads the
## recap the DM edited in the session file, a handout corrected while it shows reaches everyone who sees it, and showings
## within one second keep their order. The checks live in tests/net/story_showings_suite.gd (see run_suite()).
## Run: godot --headless --path . -s res://tests/net/test_story_showings.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/net/story_showings_suite.gd")
	reset_sandbox()
	finish()
