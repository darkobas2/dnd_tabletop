extends "res://tests/lib/assertions.gd"

## Vision: darkvision from species and lineages in both editions, carried lights, the map's lighting (bright, dim,
## dark; random levels dark by default) and the fog's lights for each.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_rules()
	_test_fog()
	await _test_3d()
	finish()


func _test_rules() -> void:
	section("darkvision, lights and lighting")
	var db24 := RulesDB.load_ruleset("srd-5.2.1", "-")
	var db14 := RulesDB.load_ruleset("srd-5.1", "-")
	check_eq(Vision.record_darkvision({"species": {"id": "elf", "lineage": ""}}, db24), 60, "an elf sees 60 ft in the dark")
	check_eq(Vision.record_darkvision({"species": {"id": "elf", "lineage": "drow"}}, db24), 120, "a drow 120 ft")
	check_eq(Vision.record_darkvision({"species": {"id": "dwarf"}}, db14), 60, "a 2014 dwarf 60 ft")
	check_eq(Vision.record_darkvision({"species": {"id": "human"}}, db24), 0, "a human none")
	var c := CreatureState.create("Ana", 10)
	check(Vision.light_of(c).is_empty(), "no light carried by default")
	c.extra[Vision.LIGHT_KEY] = "torch"
	check_eq(Vision.light_of(c)["bright"], 20, "a torch: 20 ft bright")
	check_eq(Vision.lighting_of({}, "/x/map_library/Generated/Cave 1 - 30x22.png"), "dark", "random levels start dark")
	check_eq(Vision.lighting_of({}, "/x/map_library/Forest/a.png"), "bright", "other maps start bright")
	check_eq(Vision.lighting_of({"lighting": "dim"}, "/x/map_library/Generated/a.png"), "dim", "the DM's choice wins")
	check_eq(Vision.next_lighting("dark"), "bright", "the button cycles")
	var dark := Vision.sight(c, "dark", 60, 60)
	check_eq([dark["sight_ft"], dark["bright_ft"], dark["darkvision_ft"]], [40, 20, 60], "dark: the torch's 40 ft and 60 ft darkvision")
	c.extra.erase(Vision.LIGHT_KEY)
	check_eq(Vision.sight(c, "dark", 0, 60)["sight_ft"], 10, "dark without light or darkvision: only around themselves")
	check_eq(Vision.sight(c, "bright", 60, 60)["darkvision_ft"], 0, "bright: no darkvision light needed")


func _test_fog() -> void:
	section("the fog's lights")
	var geo := GridGeometry.new()
	var pc := CreatureState.create("Elf", 10)
	pc.is_player = true
	pc.extra[Vision.DARKVISION_KEY] = 60
	var t := TokenItem.new(pc)
	t.setup(pc, geo)
	var fog := FogOfWarManager.new()
	root.add_child(fog)
	fog.add_child(t)
	fog.set_enabled(true)
	fog.attach_light(t)
	var dv: PointLight2D = t.get_node_or_null(^"DarkvisionLight")
	check(t.light.enabled and dv != null and not dv.enabled, "bright: one vision light, darkvision off")
	fog.set_lighting("dark")
	fog.update_light(t)
	check(dv.enabled and is_equal_approx(dv.texture_scale, fog._scale_for(60)) and t.light.energy < 1.0,
		"dark: the grey darkvision light at 60 ft, no light carried")
	pc.extra[Vision.LIGHT_KEY] = "lantern"
	fog.update_light(t)
	check(is_equal_approx(t.light.texture_scale, fog._scale_for(60)) and t.light.texture != fog._light_texture,
		"a lantern: 60 ft with a bright core")
	fog.queue_free()


func _test_3d() -> void:
	section("the 3D table's lights")
	var pc := CreatureState.create("Human", 10)
	pc.is_player = true
	var st := StandeeMiniature.new()
	st.creature = pc
	root.add_child(st)
	var v := Vision3D.new()
	v.darkvision_of = func(_c: CreatureState) -> int: return 0
	v.update(st)
	check(st.get_node_or_null(^"SightLight") == null, "bright: no extra light on the mini")
	v.lighting = "dim"
	v.update(st)
	var seen := st.get_node_or_null(^"SightLight") as OmniLight3D
	check(seen != null and is_equal_approx(seen.omni_range, 12.0), "dim, no light, no darkvision: the PC still sees 60 ft")
	pc.extra[Vision.LIGHT_KEY] = "torch"
	v.lighting = "dark"
	v.update(st)
	await process_frame
	var torch := st.get_node_or_null(^"CarriedLight") as OmniLight3D
	check(st.get_node_or_null(^"SightLight") == null and torch != null and is_equal_approx(torch.omni_range, 8.0),
		"dark with a torch: the torch's 40 ft instead")
	var table := Node3D.new()
	root.add_child(table)
	v.apply_minis(table)
	var fill := table.get_node_or_null(NodePath(Vision3D.MINI_FILL_NAME)) as DirectionalLight3D
	check(fill != null and fill.visible and fill.light_cull_mask == Vision3D.MINI_LAYER and fill.light_energy > 1.0,
		"dark: a fill light that reaches only the minis keeps them readable")
	v.lighting = "bright"
	v.apply_minis(table)
	check(not fill.visible, "bright: no mini fill light")
	var sprite := st.get_node(^"Motion/Art/Sprite") as Sprite3D if st.has_node(^"Motion/Art/Sprite") else null
	check(sprite == null or sprite.layers == Vision3D.MINI_LAYER, "the standee's art is on the minis' layer only")
	check(torch.light_cull_mask & Vision3D.MINI_LAYER == 0, "a mini's own light skips the minis (no bright spot on the head)")
	table.queue_free()
	st.queue_free()
