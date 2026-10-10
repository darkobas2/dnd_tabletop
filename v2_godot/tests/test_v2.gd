extends "res://tests/lib/assertions.gd"

## Smoke/integration test of the V2 building blocks against the real asset tree (read-only).
## Run: godot --headless --path . -s res://tests/test_v2.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	section("dice")
	var d20 := DiceRoller.roll("1d20+5")
	check(d20.ok() and d20.total >= 6 and d20.total <= 25, "1d20+5 in bounds (%d: %s)" % [d20.total, d20.details])
	var adv := DiceRoller.roll("1d20adv")
	check(adv.ok() and adv.total >= 1 and adv.total <= 20 and adv.canonical == "2d20kh1", "1d20adv = 2d20kh1 (%d)" % adv.total)
	var kh := DiceRoller.roll("4d6kh3")
	check(kh.ok() and kh.total >= 3 and kh.total <= 18, "4d6kh3 in bounds (%d)" % kh.total)
	check(not DiceRoller.roll("2d6+banana").ok(), "invalid expressions are errors, not d20s")

	section("asset scanner")
	var scanner := AssetScanner.new()
	scanner.scan_all()
	print("  -> %d map categories, %d maps, %d tokens" % [scanner.categories.size(), scanner.maps.size(), scanner.tokens.size()])
	check(scanner.maps.size() > 0, "maps found")
	check(scanner.tokens.size() > 0, "tokens found")

	section("creature + initiative")
	var c1 := CreatureState.create("Fighter", 25, 25)
	c1.is_player = true
	c1.apply_damage(10)
	check(c1.hp == 15, "damage")
	c1.apply_healing(5)
	check(c1.hp == 20, "healing")
	var tracker := InitiativeTracker.new()
	tracker.add_combatant(c1)
	tracker.set_initiative(c1, 14)
	tracker.start_combat()
	check(tracker.get_active() == c1 and tracker.round_number == 1, "combat starts with the only combatant")

	section("config (read-only load of the Forest encounter next to the project)")
	var forest_dir := asset_file("map_library/Forest")
	if FileAccess.file_exists(forest_dir.path_join("config.json")):
		var enc := ConfigManager.load_encounter(forest_dir)
		print("  -> %d creatures in Forest/config.json" % enc.creatures.size())
		check(enc.load_error == "" and enc.creatures.size() > 0, "Forest encounter loads")
	else:
		check(true, "no Forest config in this checkout (skipped)")
	finish()
