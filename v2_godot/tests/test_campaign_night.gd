extends "res://tests/lib/assertions.gd"

## A campaign night across the launcher, the table and the phones, against the local Gemini mock. The checks live in
## tests/suites/campaign_night_suite.gd (see run_suite()).
## Run: godot --headless --path . -s res://tests/test_campaign_night.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/suites/campaign_night_suite.gd")
	reset_sandbox()
	finish()
