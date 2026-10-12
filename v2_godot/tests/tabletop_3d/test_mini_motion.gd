extends "res://tests/lib/assertions.gd"

## Animated 3D minis: a move hops along the way and lands on the cell, an attack lunges toward the target and comes
## back, a creature going down falls with a bounce, idle minis breathe, and the ⋯ setting turns it all off.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await _test_motion()
	await _test_rigged()
	reset_sandbox()
	finish()


func _wait(sec: float) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < sec * 1000.0:
		await process_frame


func _test_motion() -> void:
	section("hop, lunge, topple")
	var holder := Node3D.new()
	root.add_child(holder)
	var c := CreatureState.new()
	c.name = "Scout"
	c.hp_max = 10
	c.hp = 10
	c.position = Vector2i(2, 2)
	var st := StandeeMiniature.new()
	holder.add_child(st)
	st.setup(c)
	st.place_on(c.position)
	var motion := st.get_node_or_null(^"Motion") as Node3D
	check(motion != null and motion.get_node_or_null(^"Base") != null and motion.get_node_or_null(^"Art") != null
		and motion.get_node_or_null(^"FigurePivot") != null, "base, art and figure ride on the motion node")
	check(st.get_node_or_null(^"Plate") != null and st.get_node(^"Plate").get_parent() == st, "the name plate stays put")
	check(st.is_processing(), "an idle mini breathes")
	c.position = Vector2i(6, 2)
	st.place_on(c.position, true)
	var peak := 0.0
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 1500:
		peak = maxf(peak, motion.position.y)
		await process_frame
	check(peak > 0.05, "walking four cells hops (%.2f)" % peak)
	check(st.position.is_equal_approx(st.cell_center()) and motion.transform.is_equal_approx(Transform3D.IDENTITY),
		"lands on the cell, upright")
	var reach := 0.0
	st.play_attack(st.cell_center() + Vector3(3, 0, 0))
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 800:
		reach = maxf(reach, motion.position.x)
		await process_frame
	check(reach > 0.15 and motion.transform.is_equal_approx(Transform3D.IDENTITY), "an attack lunges toward the target and back (%.2f)" % reach)
	c.conditions.append("Prone")
	st.refresh(&"conditions")
	var high := 0.0
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 800:
		high = maxf(high, motion.position.y)
		await process_frame
	check(high > 0.2 and motion.position.y == 0.0, "falling prone drops onto the table (%.2f)" % high)
	TokenDisplay.set_animated(false)
	c.conditions.clear()
	st.refresh(&"conditions")
	c.position = Vector2i(2, 2)
	st.place_on(c.position, true)
	await _wait(0.4)
	check(motion.position.y == 0.0 and st.position.is_equal_approx(st.cell_center()) and not st.is_processing(),
		"off: no hops, no breathing")
	TokenDisplay.set_animated(true)
	holder.queue_free()
	await process_frame


## A figure whose glb carries idle / walk / attack / hit / death (empty tracks of the right lengths).
func _rigged_figure() -> TokenFigures.Figure:
	var holder := Node3D.new()
	var body := Node3D.new()
	body.name = "Body"
	holder.add_child(body)
	var player := AnimationPlayer.new()
	body.add_child(player)
	var lib := AnimationLibrary.new()
	for n: String in ["idle", "walk", "attack", "hit", "death"]:
		var a := Animation.new()
		a.length = {"idle": 2.0, "walk": 1.0, "attack": 0.75, "hit": 0.5, "death": 0.6}[n]
		lib.add_animation(n, a)
	player.add_animation_library("", lib)
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	body.add_child(mesh)
	var fig := TokenFigures.Figure.new()
	fig.scene = holder
	fig.size = Vector3(1, 1, 1)
	return fig


func _test_rigged() -> void:
	section("rigged figures")
	var holder := Node3D.new()
	root.add_child(holder)
	var c := CreatureState.new()
	c.name = "Bandit"
	c.hp_max = 10
	c.hp = 10
	c.position = Vector2i(1, 1)
	var st := StandeeMiniature.new()
	holder.add_child(st)
	st.setup(c)
	st.place_on(c.position)
	st._set_figure(_rigged_figure())
	var p: AnimationPlayer = st._anim
	check(p != null and p.current_animation == "idle" and p.get_animation("idle").loop_mode == Animation.LOOP_LINEAR,
		"a rigged figure idles in a loop")
	c.position = Vector2i(5, 1)
	st.place_on(c.position, true)
	await process_frame
	check(p.current_animation == "walk", "it walks while moving")
	var motion := st.get_node(^"Motion") as Node3D
	var peak := 0.0
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < (StandeeMiniature.MAX_ROUTE_TIME + 0.5) * 1000.0 and st._walking:
		peak = maxf(peak, motion.position.y)
		await process_frame
	await process_frame
	check(peak < 0.01 and p.current_animation == "idle", "...without hopping, and idles again on arrival")
	st.play_attack(st.cell_center() + Vector3(2, 0, 0))
	check(p.current_animation == "attack", "an attack plays its swing")
	await _wait(0.9)
	check(p.current_animation == "idle", "then idles")
	c.conditions.append("Dead")
	st.refresh(&"conditions")
	check(p.current_animation == "death", "dying plays its fall")
	check(is_equal_approx((st.get_node(^"Motion/FigurePivot") as Node3D).rotation_degrees.x, 0.0),
		"the figure is not also laid down")
	await _wait(0.9)
	check(p.current_animation == "death" or p.assigned_animation == "death", "and stays down")
	holder.queue_free()
	await process_frame
