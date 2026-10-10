extends "res://tests/lib/assertions.gd"

## The phones' spells and level-ups at the DM's tables: a phone's aimed area drawn as a dashed ghost on the 2D and 3D
## tables, the corner panel's ✓ Accept, ✎ Adjust (the placement tool casts it where the DM clicks; a cone only turns),
## ⚡ Resolve for an accepted cast, and Review… opening the level-up wizard on its review. The checks live in
## tests/net/phone_spells_hud_suite.gd (the tables use autoloads).
## Run: godot --headless --path . -s res://tests/net/test_phone_spells_hud.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/net/phone_spells_hud_suite.gd")
	reset_sandbox()
	finish()
