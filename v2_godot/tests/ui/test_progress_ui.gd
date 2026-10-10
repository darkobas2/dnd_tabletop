extends "res://tests/lib/assertions.gd"

## Progress and sessions in the UI: the Campaign tab's session bar, the progress window (loot, quests, NPCs, calendar and
## flags, handouts, sessions), the read-aloud editor, a player version from the encounter's ＋ Map menu, and the table's
## 📖 Story panel. The checks live in tests/ui/progress_suite.gd (see run_suite()).


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/ui/progress_suite.gd")
	reset_sandbox()
	finish()
