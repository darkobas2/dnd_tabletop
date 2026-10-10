extends "res://tests/lib/assertions.gd"

## The launcher's Campaign tab on a sandbox asset tree: a new campaign, chapters and encounters, the import review with
## its grid detection, the readiness checklist, the party (and its rules), Prepare / Keep setup / Reset, the grid dialog,
## notes, Run 2D with the party carried over, End encounter with its summary and the XP / milestone award.
## The checks live in tests/launcher/campaign_suite.gd (see run_suite()).


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/launcher/campaign_suite.gd")
	reset_sandbox()
	finish()
