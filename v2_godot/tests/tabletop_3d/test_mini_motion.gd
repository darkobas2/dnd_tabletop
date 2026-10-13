extends "res://tests/lib/assertions.gd"

## Animated 3D minis: a move hops along the way and lands on the cell, an attack lunges toward the target and comes
## back, a creature going down falls with a bounce, idle minis breathe, and the ⋯ setting turns it all off. A dying PC's
## rigged figure slumps and shows its death saves until it dies.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await _test_motion()
	await _test_rigged()
	await _test_downed()
	await _test_missile()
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


func _test_downed() -> void:
	section("downed, not dead")
	var holder := Node3D.new()
	root.add_child(holder)
	var c := CreatureState.new()
	c.name = "Aria"
	c.is_player = true
	c.hp_max = 10
	c.hp = 10
	c.position = Vector2i(1, 1)
	var st := StandeeMiniature.new()
	holder.add_child(st)
	st.setup(c)
	st.place_on(c.position)
	st._set_figure(_rigged_figure())
	var p: AnimationPlayer = st._anim
	var before := st.badge_count()
	c.hp = 0
	c.conditions.append("Unconscious")
	st.refresh(&"hp")
	check(p.assigned_animation == "death", "a PC at 0 HP starts to fall")
	await _wait(0.6)
	check(absf(p.current_animation_position - StandeeMiniature.DOWNED_TIME) < 0.03,
		"...and holds the slump instead of lying dead (at %.2f)" % p.current_animation_position)
	check(st.badge_count() > before + 2, "its death saves show over it")
	c.death_saves = {"successes": 1, "failures": 3}
	c.conditions.append("Dead")
	st.refresh(&"conditions")
	await _wait(0.6)
	check(p.assigned_animation == "death" and p.current_animation_position > 0.55, "dying falls the rest of the way")
	check(ConditionCatalog.death_save_badges(c).is_empty(), "no death saves on the dead")
	holder.queue_free()
	await process_frame


func _test_missile() -> void:
	section("arrows and spell bolts")
	var holder := Node3D.new()
	root.add_child(holder)
	var t := Missile3D.launch(holder, "arrow", Vector3(0, 0.5, 0), Vector3(4, 0.5, 0))
	var m := holder.get_node_or_null(^"Missile") as Node3D
	check(m != null and t > 0.1 and t <= Missile3D.MAX_TIME, "an arrow flies (%.2f s)" % t)
	var high := 0.0
	var t0 := Time.get_ticks_msec()
	while is_instance_valid(m) and Time.get_ticks_msec() - t0 < 1000:
		high = maxf(high, m.position.y)
		await process_frame
	check(high > 0.55, "on an arc (%.2f)" % high)
	check(not is_instance_valid(m), "and is gone when it lands")
	Missile3D.launch(holder, "bolt", Vector3.ZERO, Vector3(2, 0, 0))
	check(holder.get_node(^"Missile").find_children("*", "OmniLight3D", true, false).size() == 1, "a spell bolt glows")
	check_eq([AttackMath.missile({"kind": "ranged", "source": "weapon"}), AttackMath.missile({"kind": "ranged", "source": "cantrip"}),
		AttackMath.missile({"kind": "melee"}), AttackMath.missile({"kind": "ranged", "source": "monster", "text": "Ranged Spell Attack: +5"})],
		["arrow", "bolt", "", "bolt"], "what flies for which attack")
	await _wait(0.7)
	holder.queue_free()
	await process_frame
