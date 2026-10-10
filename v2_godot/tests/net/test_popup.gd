extends "res://tests/lib/assertions.gd"

## PlayerViewPopup on the PlayerView autoload: the frozen usage contract (new -> add_child ->
## popup_centered, frees itself when closed), the layout fits the window, Start/Stop through
## the button, URL rows + QR, the auto-start and port settings, other names for this computer
## and the refused-address notice. Checks live in
## tests/net/popup_suite.gd (the popup uses autoloads, so it is loaded at runtime).
## Run: godot --headless --path . -s res://tests/net/test_popup.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/net/popup_suite.gd")
	reset_sandbox()
	finish()
