extends "res://tests/lib/assertions.gd"

## 3D figures for token art (TokenFigures): where the file is looked up, the loaded figure standing on y = 0, and the
## standee showing it instead of the art; token_figures_suite.gd has the checks.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/tabletop_3d/token_figures_suite.gd")
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()
