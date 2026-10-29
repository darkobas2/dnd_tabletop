extends "res://tests/lib/assertions.gd"

## Hidden areas: the DM's cover over the map (EncounterState.hidden), saved in the map's entry (HiddenAreas), revealed
## around the party as it moves (walls stop the view), sent to the phones as black cells with what stands under it left
## out, moves into it refused; the 2D layer's row runs.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_cells()
	_test_areas()
	_test_phones()
	_test_runs()
	finish()


func _encounter() -> EncounterState:
	var enc := EncounterState.new()
	var pc := CreatureState.create("Ana", 20, 15)
	pc.id = "ana"
	pc.is_player = true
	pc.position = Vector2i(2, 2)
	var orc := CreatureState.create("Orc", 15, 13)
	orc.id = "orc"
	orc.position = Vector2i(15, 2)
	enc.load_from_config({"creatures": [pc.to_dict(), orc.to_dict()]})
	enc.dims = Vector2i(20, 10)
	enc.geometry = GridGeometry.new(20, Vector2(1000, 500))
	return enc


func _test_cells() -> void:
	section("covering and revealing cells")
	var enc := _encounter()
	var signals := [0]
	enc.hidden_changed.connect(func() -> void: signals[0] += 1)
	check_eq(enc.paint_hidden([Vector2i(1, 1), Vector2i(2, 1), Vector2i(99, 1)], true), 2, "a stroke covers the cells on the grid")
	check(signals[0] == 1 and enc.is_hidden(Vector2i(1, 1)), "one hidden_changed per stroke")
	check_eq(enc.paint_hidden([Vector2i(1, 1)], true), 0, "covering a covered cell changes nothing")
	check(signals[0] == 1, "and says nothing")
	var ref := enc.hidden
	enc.set_hidden(enc.all_cells())
	check(enc.hidden.size() == 200 and is_same(ref, enc.hidden), "cover all: every cell of the 20×10 grid (the same dictionary)")
	var orc := enc.get_creature("orc")
	check(enc.is_covered(orc), "the orc stands under the cover")
	enc.paint_hidden([Vector2i(15, 2)], false)
	check(not enc.is_covered(orc), "uncovered again")
	section("revealing around a character")
	enc.set_hidden(enc.all_cells())
	for y in range(0, 10):
		enc.walls[Vector2i(6, y)] = true # a wall from top to bottom at x = 6
	var n := enc.reveal_around(Vector2i(4, 4), 3.0)
	check(n > 0 and not enc.is_hidden(Vector2i(4, 4)) and not enc.is_hidden(Vector2i(4, 1)) and not enc.is_hidden(Vector2i(7 - 1, 4)),
		"what is within 15 ft is uncovered, the wall itself too (%d cells)" % n)
	check(enc.is_hidden(Vector2i(7, 4)), "but not what lies behind the wall")
	check(enc.is_hidden(Vector2i(4, 8)), "nor what is farther than 15 ft")


func _test_areas() -> void:
	section("HiddenAreas: saved in the map's entry, auto-reveal")
	var enc := _encounter()
	var written := {}
	var areas := HiddenAreas.new()
	areas.store = func(key: String, value: Variant) -> Error:
		written[key] = value
		return OK
	areas.attach(enc, {HiddenAreas.MAP_KEY: [[0, 0], [1, 0], ["x", 2], [3]]})
	check(enc.hidden.size() == 2 and enc.is_hidden(Vector2i(1, 0)) and not areas.dirty, "loaded from the entry (bad items skipped), nothing to write")
	areas.auto_reveal = false
	areas.cover_all()
	check(enc.hidden.size() == 200 and areas.dirty, "cover all, waiting to be written")
	check(areas.flush() == OK and (written[HiddenAreas.MAP_KEY] as Array).size() == 200 and not areas.dirty, "flush writes [[x, y], ...]")
	var pc := enc.get_creature("ana")
	enc.move_creature("ana", Vector2i(3, 3))
	check(enc.is_hidden(pc.position), "auto-reveal off: moving uncovers nothing")
	areas.auto_reveal = true
	enc.move_creature("ana", Vector2i(4, 3))
	check(not enc.is_hidden(Vector2i(4, 3)) and not enc.is_hidden(Vector2i(6, 3)), "auto-reveal on: the party member uncovers what is around it")
	var before := enc.hidden.size()
	enc.move_creature("orc", Vector2i(10, 8))
	check(enc.hidden.size() == before, "a monster's move uncovers nothing")
	areas.cover_all()
	check(not enc.is_hidden(Vector2i(4, 3)) and enc.is_hidden(Vector2i(19, 9)), "cover all with auto-reveal: the party's surroundings stay uncovered")
	areas.reveal_all()
	areas.flush()
	check(enc.hidden.is_empty() and written[HiddenAreas.MAP_KEY] == null, "reveal all: the key is removed")
	areas.detach()
	enc.paint_hidden([Vector2i(5, 5)], true)
	check(not areas.dirty, "detached: no longer listening")


func _test_phones() -> void:
	section("phones: black cells, nothing shown under them, no moves into them")
	var enc := _encounter()
	enc.paint_hidden([Vector2i(15, 2), Vector2i(5, 5), Vector2i(6, 5)], true)
	var st := PlayerViewState.snapshot(enc, {}, false)
	check(st["hidden_cells"] == [[15, 2], [5, 5], [6, 5]], "hidden_cells: [x, y] row by row")
	var ids := (st["creatures"] as Array).map(func(c: Dictionary) -> String: return str(c["id"]))
	check("ana" in ids and not "orc" in ids, "the orc under the cover is left out")
	check(PlayerViewState.empty(false)["hidden_cells"] == [], "no encounter: none")
	var mv := PlayerViewState.validate_move(enc, {"type": "token_move", "id": "ana", "gx": 5, "gy": 5})
	check(not mv["ok"] and mv["error"] == "not revealed yet", "a move into a covered cell is refused")
	var act := PlayerActions.move(enc, "ana", {"id": "ana", "cell": [5, 5]}, false, false)
	check(not act["ok"] and act["code"] == "covered" and str(act["msg"]).contains("not revealed"), "the phone is told why")
	check(PlayerViewState.validate_move(enc, {"type": "token_move", "id": "ana", "gx": 4, "gy": 5})["ok"], "next to it is fine")


func _test_runs() -> void:
	section("2D layer: row runs")
	var cells := {Vector2i(1, 0): true, Vector2i(2, 0): true, Vector2i(4, 0): true, Vector2i(0, 3): true}
	var runs := HiddenLayer.runs(cells)
	runs.sort_custom(func(a: Array, b: Array) -> bool: return a[0].y < b[0].y or (a[0].y == b[0].y and a[0].x < b[0].x))
	check(runs == [[Vector2i(1, 0), Vector2i(2, 0)], [Vector2i(4, 0), Vector2i(4, 0)], [Vector2i(0, 3), Vector2i(0, 3)]],
		"neighbours in a row are one run (%s)" % str(runs))
