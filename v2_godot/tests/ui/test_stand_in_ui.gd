extends "res://tests/lib/assertions.gd"

## The AI map dialog from the Campaign tab against the local Gemini mock: the description from the encounter, the plan,
## the price and the approval of each call, the review with its grid, "Use this map" into the encounter (the review locked
## while it saves), Animate, the sketch's confirmation, a picture with its own grid lines, and the guards while a call runs
## (Run, another encounter's dialog, leaving the launcher). The checks live in tests/ui/stand_in_suite.gd (see run_suite()).


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/ui/stand_in_suite.gd")
	reset_sandbox()
	finish()
