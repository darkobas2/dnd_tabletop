extends "res://tests/lib/assertions.gd"

## The 3D kit: KitLayout's wall panels, inner-corner posts, torches, doorways and feature props; the pieces' fit;
## KitDressing3D drawing a plan with the real kit files; a campaign encounter's own map finding its template's features.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_walls()
	_test_features()
	_test_fit()
	await _test_dressing()
	_test_map_features()
	reset_sandbox()
	finish()


func _cells(list: Array) -> Dictionary:
	var d := {}
	for c: Array in list:
		d[Vector2i(c[0], c[1])] = true
	return d


func _pieces(plan: Array, stem: String) -> Array:
	return plan.filter(func(p: Dictionary) -> bool: return str(p.get("piece", "")) == stem)


func _test_walls() -> void:
	section("wall panels")
	var plan := KitLayout.plan(_cells([[2, 2]]), [], Vector2i(5, 5))
	var walls := _pieces(plan, "wall")
	check(walls.size() == 4, "a lone wall cell gets a panel on each side (%d)" % walls.size())
	var south: Array = walls.filter(func(p: Dictionary) -> bool: return (p["pos"] as Vector3).z > 2.8)
	check(south.size() == 1 and is_equal_approx((south[0]["pos"] as Vector3).z, 3.0 - KitLayout.WALL_THICK * 0.5)
		and is_equal_approx(float(south[0]["yaw"]), 0.0), "the south panel sits inside the cell, flush on its edge, facing south")
	var east: Array = walls.filter(func(p: Dictionary) -> bool: return (p["pos"] as Vector3).x > 2.8)
	check(east.size() == 1 and is_equal_approx(float(east[0]["yaw"]), 90.0), "the east panel is turned to face east")
	check(_pieces(KitLayout.plan(_cells([[0, 0]]), [], Vector2i(3, 3)), "wall").size() == 2,
		"no panels on the map's outer edge")
	var row := KitLayout.plan(_cells([[1, 1], [2, 1], [3, 1]]), [], Vector2i(5, 3))
	check(_pieces(row, "wall").size() == 8, "a wall run: panels only where it meets open floor (%d)" % _pieces(row, "wall").size())
	# an L: (1,1) (2,1) (1,2) -> the open cell (2,2) has walls north and west, the diagonal (1,1) gets a post
	var l_plan := KitLayout.plan(_cells([[1, 1], [2, 1], [1, 2]]), [], Vector2i(4, 4))
	var posts: Array = _pieces(l_plan, "wall").filter(func(p: Dictionary) -> bool: return (p["fit"] as Vector3).x < 0.5)
	check(posts.size() == 1 and (posts[0]["pos"] as Vector3).is_equal_approx(Vector3(1.875, 0.0, 1.875)),
		"an inner corner gets a post that closes the gap between the two panels")
	var big := {}
	for x in 40:
		big[Vector2i(x, 5)] = true
	var lit := KitLayout.plan(big, [], Vector2i(40, 12))
	var lights: int = lit.filter(func(p: Dictionary) -> bool: return p.has("light")).size()
	check(lights > 0 and lights <= KitLayout.MAX_LIGHTS and _pieces(lit, "torch_mounted").size() == lights,
		"a long wall carries a few torches, each with its light (%d)" % lights)
	check_eq(KitLayout.plan(big, [], Vector2i(40, 12)), lit, "the same walls always get the same pieces")


func _test_features() -> void:
	section("feature props")
	var walls := _cells([[2, 1], [4, 1]])
	var feats := [
		{"kind": "door", "cells": [Vector2i(3, 1)], "note": ""},
		{"kind": "pillar", "cells": [Vector2i(1, 4)], "note": ""},
		{"kind": "furniture", "cells": [Vector2i(5, 5)], "note": "an old sea chest"},
		{"kind": "furniture", "cells": [Vector2i(2, 1)], "note": "on a wall cell"},
		{"kind": "fire", "cells": [Vector2i(6, 6)], "note": ""},
		{"kind": "water", "cells": [Vector2i(0, 6), Vector2i(1, 6)], "note": ""},
		{"kind": "tree", "cells": [Vector2i(7, 7)], "note": ""},
	]
	var plan := KitLayout.plan(walls, feats, Vector2i(8, 8))
	var door := _pieces(plan, "wall_doorway")
	check(door.size() == 1 and is_equal_approx(float(door[0]["yaw"]), 0.0), "a door between walls east and west runs along x")
	check(_pieces(plan, "pillar").size() == 1, "a pillar")
	check(_pieces(plan, "chest").size() == 1, "the note picks the furniture (a chest)")
	check(plan.filter(func(p: Dictionary) -> bool: return p.has("light")).size() >= 1 and _pieces(plan, "torch_lit").size() == 1,
		"a fire: a standing torch and its light")
	check(plan.filter(func(p: Dictionary) -> bool: return str(p.get("tint", "")) == "water").size() == 2, "water cells are tinted")
	var on_wall := false
	var on_tree := false
	for p: Dictionary in plan:
		var pos: Vector3 = p.get("pos", Vector3(-9, 0, -9))
		on_wall = on_wall or (pos.is_equal_approx(Vector3(2.5, 0, 1.5)) and str(p.get("piece")) != "wall")
		on_tree = on_tree or pos.is_equal_approx(Vector3(7.5, 0, 7.5))
	check(not on_wall, "nothing stands on a wall cell")
	check(not on_tree, "trees are left to the 3D trees")
	check(KitLayout.furniture_piece("a rotting coffin", 0) == "trunk_large_A" and KitLayout.furniture_piece("", 0) == KitLayout.FURNITURE_MIX[0],
		"furniture words, else the mix")


func _test_fit() -> void:
	section("fitting a piece")
	var xf := KitDressing3D.placement_transform({"pos": Vector3(1, 0, 2), "yaw": 0.0, "fit": Vector3(1, 1, 0.25), "stretch": true},
		Vector3(4, 4, 1))
	check(xf.basis.get_scale().is_equal_approx(Vector3(0.25, 0.25, 0.25)) and xf.origin == Vector3(1, 0, 2),
		"a 4 x 4 x 1 kit wall stretched into a 1 x 1 x 0.25 panel")
	var keep := KitDressing3D.placement_transform({"pos": Vector3.ZERO, "fit": Vector3(0.9, 0.4, 0.9)}, Vector3(8, 3.5, 3))
	check(keep.basis.get_scale().is_equal_approx(Vector3.ONE * (0.9 / 8.0)), "a prop keeps its proportions inside its box")
	var turned := KitDressing3D.placement_transform({"pos": Vector3.ZERO, "yaw": 90.0, "fit": Vector3.ONE, "stretch": true}, Vector3.ONE)
	check((turned.basis * Vector3(0, 0, 1)).is_equal_approx(Vector3(1, 0, 0)), "yaw 90 turns the piece's front east")


func _test_dressing() -> void:
	section("drawing with the kit")
	var wall := KitDressing3D.load_piece(KitDressing3D.KIT_DIR.path_join("wall.glb"))
	check(not wall.is_empty() and (wall["size"] as Vector3).is_equal_approx(Vector3(4, 4, 1)), "the kit's wall loads (%s)" % str(wall.get("size")))
	check(KitDressing3D.load_piece(KitDressing3D.KIT_DIR.path_join("nope.glb")).is_empty(), "a missing piece loads as nothing")
	var holder := Node3D.new()
	root.add_child(holder)
	var dress := KitDressing3D.new()
	holder.add_child(dress)
	var plan := KitLayout.plan(_cells([[2, 2], [3, 2]]), [{"kind": "fire", "cells": [Vector2i(5, 5)], "note": ""},
		{"kind": "furniture", "cells": [Vector2i(0, 0)], "note": "barrel"}], Vector2i(8, 8))
	dress.build(plan)
	var t0 := Time.get_ticks_msec()
	while dress.piece_count == 0 and Time.get_ticks_msec() - t0 < 10000:
		await process_frame
	var expected: int = plan.filter(func(p: Dictionary) -> bool: return p.has("piece")).size()
	check(dress.piece_count == expected, "every planned piece drawn (%d of %d)" % [dress.piece_count, expected])
	check(dress.light_count() == plan.filter(func(p: Dictionary) -> bool: return p.has("light")).size() and dress.is_processing(),
		"the fire's light flickers")
	dress.clear()
	await process_frame
	check(dress.piece_count == 0 and dress.light_count() == 0 and not dress.is_processing(), "cleared")
	holder.queue_free()
	await process_frame


func _test_map_features() -> void:
	section("the template's features for an installed map")
	var dir := "user://test_kit_enc"
	DirAccess.make_dir_recursive_absolute(dir)
	var t := CampaignTemplate.load_template("bones-of-xibalba")
	check(t["ok"], "the shipped template loads")
	var first: Dictionary = CampaignTemplate.encounters(t["data"])[0]["data"]
	var own := CampaignTemplate.own_map(t["data"], first)
	var enc := {"format": "v2-encounter/1", "title": str(first.get("title")), "map": "BOX map - 22x17.jpg",
		"map_source": {"kind": "ai", "template": "bones-of-xibalba", "file": own["file"]}, "template": {"id": "bones-of-xibalba"}}
	var f := FileAccess.open(dir.path_join("encounter.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(enc))
	f.close()
	var feats := CampaignTemplate.map_features(dir.path_join("BOX map - 22x17.jpg"))
	check(feats.size() == CampaignTemplate.features(first).size() and not feats.is_empty(), "the encounter's features (%d)" % feats.size())
	check(CampaignTemplate.map_features(dir.path_join("BOX other.jpg")).is_empty(), "none for the library variant")
	check(CampaignTemplate.map_features("user://nowhere/map.jpg").is_empty(), "none outside a campaign encounter")
