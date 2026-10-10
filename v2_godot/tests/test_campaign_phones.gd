extends "res://tests/lib/assertions.gd"

## The phones in a campaign night: an AI stand-in map from the local Gemini mock run with the party's phones, the
## session's attendance from the connected seats, handouts reaching the right phones, a spell aimed on a phone and a
## milestone's level-up. The checks live in tests/suites/campaign_phones_suite.gd (see run_suite()).
## Run: godot --headless --path . -s res://tests/test_campaign_phones.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/suites/campaign_phones_suite.gd")
	reset_sandbox()
	finish()
