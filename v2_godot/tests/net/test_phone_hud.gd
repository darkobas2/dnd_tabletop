extends "res://tests/lib/assertions.gd"

## The phones at the DM's table: the HUD's corner panel (one tap approves or declines, a change is undone, a phone
## asking for a character is allowed, the panel gets out of the way), the token menu's "Ask for a roll…", a ping toasted
## and drawn on the 2D table. The checks live in tests/net/phone_hud_suite.gd (the HUD uses autoloads).
## Run: godot --headless --path . -s res://tests/net/test_phone_hud.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/net/phone_hud_suite.gd")
	reset_sandbox()
	finish()
