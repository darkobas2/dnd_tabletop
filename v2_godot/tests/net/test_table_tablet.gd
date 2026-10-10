extends "res://tests/lib/assertions.gd"

## One tablet for the whole table (/play#t=…): it joins with the table link, lists the player characters on the map,
## switches when tapped, follows the turn in a fight, acts as the character it shows, and a new link closes it.
## The checks live in tests/net/table_tablet_suite.gd (the server uses autoloads).


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	await run_suite("res://tests/net/table_tablet_suite.gd")
	reset_sandbox()
	finish()
