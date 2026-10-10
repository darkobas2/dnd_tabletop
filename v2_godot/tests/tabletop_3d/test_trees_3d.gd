extends "res://tests/lib/assertions.gd"

## 3D trees: which crowns fade (over a standee, between the camera and a standee's head or middle, a focus
## standee's feet), the fade animation on the MultiMeshes, the per-map choice in scan_data; trees_3d_suite.gd checks
## them on the 3D table.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_hiding()
	_test_shader()
	await _test_node()
	_test_choice()
	reset_sandbox()
	await run_suite("res://tests/tabletop_3d/trees_3d_suite.gd")
	reset_sandbox()
	finish()


func _test_hiding() -> void:
	section("which crowns hide a miniature")
	# crowns: one over the standee, one south of it (towards the camera), one far away
	var centres := PackedVector3Array([Vector3(10.0, 1.4, 10.0), Vector3(10.0, 1.4, 13.0), Vector3(30.0, 1.4, 30.0)])
	var sizes := PackedVector2Array([Vector2(1.2, 0.8), Vector2(1.2, 0.8), Vector2(1.2, 0.8)])
	var camera := Vector3(10.0, 8.0, 22.0)
	var under := [Vector3(10.4, 0.0, 10.2), 0.5, 1.5, false]
	check_eq(Array(Trees3D.hiding(centres, sizes, camera, [under])), [1, 0, 0], "a crown over a standee fades")
	var free := [Vector3(10.0, 0.0, 16.0), 0.5, 1.5, false]
	check_eq(Array(Trees3D.hiding(centres, sizes, camera, [free])), [0, 0, 0], "nothing hides a standee in the open")
	var behind := [Vector3(10.0, 0.0, 10.6), 0.5, 1.2, false]
	check(Trees3D.hiding(centres, sizes, Vector3(10.0, 2.0, 22.0), [behind])[1] == 1,
		"a crown between a low camera and a standee's head fades")
	check(Trees3D.hiding(centres, sizes, camera, [behind])[1] == 1, "...and one that hides its body while the head shows")
	check(Trees3D.hiding(centres, sizes, Vector3(10.0, 20.0, 22.0), [behind])[1] == 0, "...not when the camera looks over it")
	var shrub_c := PackedVector3Array([Vector3(10.0, 0.6, 13.0)])
	var shrub_s := PackedVector2Array([Vector2(1.2, 0.4)])
	var tall := [Vector3(10.0, 0.0, 10.4), 0.4, 1.5, false]
	var cam_low := Vector3(10.0, 2.32, 22.0)
	check(Trees3D.hiding(shrub_c, shrub_s, cam_low, [tall])[0] == 0
		and Trees3D.hiding(shrub_c, shrub_s, cam_low, [[tall[0], 0.4, 1.5, true]])[0] == 1,
		"a shrub hiding only the feet fades for the selected / dragged / active standee")
	check(Trees3D.hiding(centres, sizes, Vector3(30.0, 1.4, 30.5), [free])[2] == 1, "a crown around the camera fades")


func _test_shader() -> void:
	section("tree shading")
	var trees := Trees3D.new()
	var ok := trees._materials.size() == 2
	for m in trees._materials:
		var code := (m.shader as Shader).code
		ok = ok and code.contains("#if CURRENT_RENDERER == RENDERER_COMPATIBILITY") and not code.contains("{MODE}") \
			and not code.contains("{ALPHA}")
	check(ok, "solid and faded crowns light alike in Forward+ and Compatibility (whose light colour lacks the PI factor)")
	trees.free()


func _test_node() -> void:
	section("fade on the board")
	var holder := Node3D.new()
	root.add_child(holder)
	var rig := CameraRig3D.new()
	holder.add_child(rig)
	var trees := Trees3D.new()
	holder.add_child(trees)
	var standees := {}
	trees.track(rig, standees)
	var placed: Array[Dictionary] = []
	for i in 6:
		placed.append({"pos": Vector2(4.0 + i * 4.0, 6.0), "radius": 1.3, "species": i % 3,
			"color": Color(0.2, 0.45, 0.25), "yaw": 0.5 * i, "tall": 1.0})
	trees._apply(placed)
	trees.set_enabled(true)
	rig.frame_board(Vector2(28, 12), Rect2(0, 0, 1600, 900), Vector2(1600, 900))
	var solid_before := _instances(trees, false)
	check(solid_before == 6 and _instances(trees, true) == 0, "every tree drawn solid (%d)" % solid_before)
	var c := CreatureState.new()
	c.name = "Scout"
	c.position = Vector2i(7, 5) # footprint 7..8 x 5..6: under the second crown (8, 6)
	var st := StandeeMiniature.new()
	holder.add_child(st)
	st.setup(c)
	st.place_on(c.position)
	standees[c.id] = st
	await _settle(trees)
	check(trees.fade[1] == 1.0 and trees.faded_count() >= 1, "the crown over the standee faded (%s)" % str(trees.fade))
	check(_instances(trees, true) == trees.faded_count() and _instances(trees, false) == 6 - trees.faded_count(),
		"faded trees moved to the translucent MultiMesh")
	if DisplayServer.get_name() == "headless":
		skip("instance data cannot be read back without a renderer")
	else:
		var alpha := (trees._ghost[1].multimesh.get_instance_custom_data(0) as Color).a
		check(is_equal_approx(alpha, Trees3D.FADE_ALPHA), "drawn at %.2f alpha (%.2f)" % [Trees3D.FADE_ALPHA, alpha])
	st.place_on(Vector2i(14, 10))
	await _settle(trees)
	check(trees.faded_count() == 0 and _instances(trees, false) == 6, "solid again once the standee left")
	st.play_pickup()
	st.set_drag_position(Vector2(20.0, 6.0))
	await _settle(trees)
	check(trees.fade[4] == 1.0, "the crown over a standee being dragged fades")
	trees.set_enabled(false)
	check(not trees.visible and not trees.is_processing(), "off: hidden and idle")
	holder.queue_free()
	await process_frame


## Waits until no crown is mid-fade (at most 2 s).
func _settle(trees: Trees3D) -> void:
	var t0 := Time.get_ticks_msec()
	await process_frame
	while Time.get_ticks_msec() - t0 < 2000:
		await process_frame
		var moving := false
		for f in trees.fade:
			if f > 0.0 and f < 1.0:
				moving = true
		if not moving and Time.get_ticks_msec() - t0 > 50:
			return


func _instances(trees: Trees3D, ghost: bool) -> int:
	var n := 0
	for mmi: MultiMeshInstance3D in (trees._ghost if ghost else trees._solid):
		n += mmi.multimesh.instance_count
	return n


func _test_choice() -> void:
	section("per-map choice")
	check(Trees3D.saved_choice({}) == -1 and Trees3D.saved_choice({"w": 20, "scan_data": {}}) == -1, "none saved")
	var entry := {"w": 32, "h": 22, "scale": 1.0, "scan_data": {"v2_grid": {"cols": 32}, "v2_3d": {"other": 1}}}
	var scan := Trees3D.scan_with_choice(entry, false)
	check_eq(scan, {"v2_grid": {"cols": 32}, "v2_3d": {"other": 1, "trees": false}}, "stored in scan_data.v2_3d, the rest kept")
	check(Trees3D.saved_choice({"scan_data": scan}) == 0, "read back: off")
	check(Trees3D.saved_choice({"scan_data": Trees3D.scan_with_choice({}, true)}) == 1, "a new entry: on")
	check(Trees3D.saved_choice({"scan_data": {"v2_3d": {"trees": 1.0}}}) == 1, "a JSON number counts")
	check(Trees3D.saved_choice({"scan_data": {"v2_3d": "x"}}) == -1 and Trees3D.saved_choice({"scan_data": []}) == -1,
		"wrong shapes are ignored")
	check_eq(entry["scan_data"], {"v2_grid": {"cols": 32}, "v2_3d": {"other": 1}}, "the entry itself is not modified")
