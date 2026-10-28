extends RefCounted

## TokenFigures and StandeeMiniature with a figure (a generated 0.5 x 2 x 0.4 box saved as .glb in the sandbox).

var t # the test script (assertions.gd)
var base: String


func run(p_t) -> void:
	t = p_t
	base = t.sandbox_abs("figures")
	ConfigManager.base_dir_override = base
	_write_token(base.path_join("monster_tokens/Ogre.png"))
	_write_token(base.path_join("monster_tokens/Goblin.png"))
	_write_token(base.path_join("Cave/Bat.png"))
	_test_paths()
	await _test_load()
	await _test_standee()
	_test_facing_state()
	await _test_facing_standee()
	TokenFigures.clear()


func _test_paths() -> void:
	t.section("figure files")
	var ogre := base.path_join("monster_tokens/Ogre.png")
	t.check(TokenFigures.figure_path(ogre) == "" and not TokenFigures.has_figure(ogre), "no figure: none")
	_write_box(base.path_join("_figures/monster_tokens/Ogre.glb"), Vector3(0.5, 2.0, 0.4), Vector3(3.0, 5.0, -1.0))
	t.check_eq(TokenFigures.figure_path(ogre), base.path_join("_figures/monster_tokens/Ogre.glb"),
		"BASE/_figures/<token folder>/<stem>.glb")
	var bat := base.path_join("Cave/Bat.png")
	_write_box(base.path_join("Cave/Bat.glb"), Vector3(0.6, 0.3, 0.6), Vector3.ZERO)
	_write_box(base.path_join("_figures/Cave/Bat.glb"), Vector3(1.0, 1.0, 1.0), Vector3.ZERO)
	t.check_eq(TokenFigures.figure_path(bat), base.path_join("Cave/Bat.glb"), "a .glb beside the token wins")
	var troll := base.path_join("monster_tokens/Troll.png")
	_write_box(base.path_join("_figures/monster_tokens/Troll.glb"), Vector3(1, 2, 1), Vector3.ZERO)
	_write_box(base.path_join("_figures_rigged/monster_tokens/Troll.glb"), Vector3(1, 2, 1), Vector3.ZERO)
	t.check_eq(TokenFigures.figure_path(troll), base.path_join("_figures_rigged/monster_tokens/Troll.glb"),
		"a rigged copy in BASE/_figures_rigged wins over the still figure")
	t.check(TokenFigures.figure_path(base.path_join("monster_tokens/Goblin.png")) == "", "other tokens keep their art")
	t.check(TokenFigures.figure_path("") == "", "no token: none")


func _test_load() -> void:
	t.section("loading")
	var got: Array = []
	TokenFigures.request(base.path_join("monster_tokens/Ogre.png"), func(f: TokenFigures.Figure) -> void: got.append(f))
	await _until(func() -> bool: return not got.is_empty())
	var fig: TokenFigures.Figure = got[0] if not got.is_empty() else null
	if not t.check(fig != null and fig.scene != null, "the figure loads"):
		return
	t.check(fig.size.is_equal_approx(Vector3(0.5, 2.0, 0.4)), "its size (%s)" % str(fig.size))
	t.check(is_equal_approx(fig.aspect(), 0.25), "aspect = widest side / height")
	var inst := fig.instance()
	var box := TokenFigures._bounds(inst, Transform3D.IDENTITY)
	t.check(is_zero_approx(box.position.y) and box.get_center().x == 0.0 and is_zero_approx(box.get_center().z),
		"normalized: feet on y = 0, centered (%s)" % str(box))
	var shiny := 0
	for mi in TokenFigures.meshes_of(inst):
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i) as BaseMaterial3D
			if m != null and (m.metallic > 0.0 or m.roughness < 0.8):
				shiny += 1
	t.check(shiny == 0, "matte like a painted mini (no metal: black in the dark, a shiny spot under a light)")
	var metal := MeshInstance3D.new()
	metal.mesh = BoxMesh.new()
	var mat := StandardMaterial3D.new()
	mat.metallic = 1.0
	mat.roughness = 0.3
	metal.mesh.surface_set_material(0, mat)
	TokenFigures._matte(metal)
	t.check(mat.metallic == 0.0 and mat.roughness >= 0.8, "a fully metallic generated figure is made matte")
	metal.free()
	inst.free()
	var again: Array = []
	TokenFigures.request(base.path_join("monster_tokens/Ogre.png"), func(f: TokenFigures.Figure) -> void: again.append(f))
	t.check(again.size() == 1 and again[0] == fig, "kept in memory")
	var bad := base.path_join("_figures/monster_tokens/Goblin.glb")
	t.write_text(bad, "not a glb")
	var none: Array = []
	TokenFigures.request(base.path_join("monster_tokens/Goblin.png"), func(f: TokenFigures.Figure) -> void: none.append(f))
	await _until(func() -> bool: return not none.is_empty())
	t.check(none.size() == 1 and none[0] == null, "an unreadable file: null (the art stays)")
	DirAccess.remove_absolute(bad)


func _test_standee() -> void:
	t.section("standee with a figure")
	var holder := Node3D.new()
	t.root.add_child(holder)
	var c := CreatureState.new()
	c.name = "Ogre"
	c.token_path = base.path_join("monster_tokens/Ogre.png")
	c.hp = 30
	c.hp_max = 30
	var st := StandeeMiniature.new()
	holder.add_child(st)
	st.setup(c)
	st.place_on(Vector2i(2, 2))
	await _until(func() -> bool: return st._figure != null)
	if not t.check(st._figure != null, "the figure stands on the base"):
		holder.queue_free()
		return
	await _until(func() -> bool: return st._art != null)
	t.check(not st._sprite.visible, "the flat art is hidden")
	t.check(is_equal_approx(st._fig.height() * st._fig_scale, st.art_h), "scaled to the mini height (%.2f)" % st.art_h)
	st.face_camera(40.0, -50.0)
	t.check(st._fig_pivot.rotation_degrees.is_zero_approx(), "it does not turn or lean with the camera")
	t.check(is_equal_approx(st._ui_pivot.position.y, StandeeMiniature.BASE_HEIGHT + st.art_h + 0.16),
		"the HP bar and name sit above its head")
	var top := st.global_position + Vector3(0.0, StandeeMiniature.BASE_HEIGHT + st.art_h * 0.6, 0.0)
	t.check(st.intersect_ray(top + Vector3(0.0, 0.0, 10.0), Vector3.FORWARD) > 0.0, "picked where the figure is")
	t.check(st.intersect_ray(top + Vector3(3.0, 0.0, 10.0), Vector3.FORWARD) < 0.0, "missed beside it")
	c.conditions.append("Prone")
	st.refresh(&"conditions")
	t.check(is_equal_approx(st._fig_pivot.rotation_degrees.x, -90.0), "prone: lying on its back")
	c.conditions.clear()
	c.hp = 0
	c.conditions.append("Dead")
	st.refresh(&"all")
	await t.process_frame
	var mi: MeshInstance3D = TokenFigures.meshes_of(st._figure)[0] if st._figure != null else null
	t.check(mi != null and mi.material_overlay != null, "dead: tinted grey")
	c.hp = 30
	c.conditions.clear()
	c.is_visible = false
	st.refresh(&"all")
	await t.process_frame
	mi = TokenFigures.meshes_of(st._figure)[0] if st._figure != null else null
	t.check(mi != null and mi.material_overlay == null and mi.transparency > 0.4, "hidden from players: faded")
	TokenDisplay.set_figures_enabled(false)
	await t.process_frame
	t.check(st._figure == null and st._sprite.visible, "⋯ 3D figures off: the flat art again")
	TokenDisplay.set_figures_enabled(true)
	await _until(func() -> bool: return st._figure != null)
	t.check(st._figure != null, "...and the figure when on")
	holder.queue_free()
	await t.process_frame


func _test_facing_state() -> void:
	t.section("facing")
	var c := CreatureState.new()
	t.check(c.facing() == 0.0 and not c.to_dict().has(CreatureState.FACING_KEY), "faces south; nothing saved")
	var seen: Array = []
	c.changed.connect(func(w: StringName) -> void: seen.append(w))
	t.check(c.set_facing(-45.0) and is_equal_approx(c.facing(), 315.0), "wrapped into 0..360")
	t.check_eq(seen, [&"facing"], "changed(&\"facing\")")
	t.check(not c.set_facing(675.0), "the same facing is no change")
	var back := CreatureState.from_dict(JSON.parse_string(JSON.stringify(c.to_dict())))
	t.check(is_equal_approx(back.facing(), 315.0), "kept through config.json (extra key %s)" % CreatureState.FACING_KEY)
	t.check(c.set_facing(360.0) and not c.to_dict().has(CreatureState.FACING_KEY), "south again: the key goes")
	t.check(is_equal_approx(CreatureState.facing_toward(Vector2(1, 0)), 90.0)
		and is_equal_approx(CreatureState.facing_toward(Vector2(0, -1)), 180.0)
		and is_zero_approx(CreatureState.facing_toward(Vector2(0, 3))), "toward east 90, north 180, south 0")
	var enc := EncounterState.new()
	var o := CreatureState.new()
	o.name = "Orc"
	enc.add_creature(o)
	t.check(enc.turn_creature(o.id, 45.0) and enc.turn_creature(o.id, 45.0) and is_equal_approx(o.facing(), 90.0),
		"EncounterState.turn_creature adds up")
	t.check(enc.set_facing(o.id, 0.0) and o.facing() == 0.0 and not enc.set_facing("nobody", 10.0), "set_facing")


func _test_facing_standee() -> void:
	t.section("figure turned")
	var holder := Node3D.new()
	t.root.add_child(holder)
	var c := CreatureState.new()
	c.token_path = base.path_join("monster_tokens/Ogre.png")
	var st := StandeeMiniature.new()
	holder.add_child(st)
	st.setup(c)
	await _until(func() -> bool: return st._figure != null)
	c.set_facing(90.0)
	st.refresh(&"facing")
	t.check(is_equal_approx(st._fig_pivot.rotation_degrees.y, 90.0), "the figure turns with the facing")
	var fwd := st._fig_pivot.global_transform.basis.z
	t.check(fwd.is_equal_approx(Vector3.RIGHT), "90° faces east (+X) (%s)" % str(fwd))
	st.face_camera(-70.0, -40.0)
	t.check(is_equal_approx(st._fig_pivot.rotation_degrees.y, 90.0), "...not the camera")
	c.conditions.append("Prone")
	st.refresh(&"conditions")
	var feet := st._fig_pivot.position
	t.check(is_equal_approx(st._fig_pivot.rotation_degrees.y, 90.0) and feet.x > 0.1 and absf(feet.z) < 0.01,
		"lying, it keeps the facing and stays centered on its base (%s)" % str(feet))
	holder.queue_free()
	await t.process_frame


func _until(cond: Callable, ms: int = 3000) -> void:
	var t0 := Time.get_ticks_msec()
	while not cond.call() and Time.get_ticks_msec() - t0 < ms:
		await t.process_frame


func _write_token(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	img.fill_rect(Rect2i(16, 8, 32, 48), Color(0.6, 0.3, 0.2))
	img.save_png(path)


## A box of [param size] whose center is at [param offset] (the loader recenters it).
func _write_box(path: String, size: Vector3, offset: Vector3) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var root := Node3D.new()
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.position = offset
	root.add_child(mi)
	mi.owner = root
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_scene(root, state)
	doc.write_to_filesystem(state, path)
	root.free()
