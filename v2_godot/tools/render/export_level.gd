extends SceneTree

## A generated level (DungeonGen) as JSON for tools/render/render_level.py, which renders it in Blender:
##   godot --headless --path . -s res://tools/render/export_level.gd -- --seed=7 --size=30x22 [--cave] --out=<file.json>
##   [--install --px=100] (also saves the level into map_library/Generated as an ordinary map, walls and 3D layout
##   included, its picture [px] per cell for the render to replace; "png" in the JSON names it)
## {cols, rows, setting, seed, walls: [[x, y]], floors: {kind: [[x, y]]}, water: [[x, y]], pits: [[x, y]],
## pieces: [{glb (absolute path), xf: 12 floats (Godot basis columns, then origin)}], lights: [[x, y, z]],
## textures: {floor kind / "wall": absolute path prefix}} in Godot space (x right, y up, z down the map).


func _initialize() -> void:
	var seed_value := 1
	var size := Vector2i(30, 22)
	var cave := false
	var out := "user://level.json"
	var install := false
	var px := 100
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			seed_value = arg.trim_prefix("--seed=").to_int()
		elif arg.begins_with("--size="):
			var p := arg.trim_prefix("--size=").split("x")
			size = Vector2i(p[0].to_int(), p[1].to_int())
		elif arg == "--cave":
			cave = true
		elif arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		elif arg == "--install":
			install = true
		elif arg.begins_with("--px="):
			px = arg.trim_prefix("--px=").to_int()
	var level := DungeonGen.generate_cave(size.x, size.y, seed_value) if cave else DungeonGen.generate(size.x, size.y, seed_value)
	var walls := {}
	for c: Vector2i in level["walls"]:
		walls[c] = true
	var plan := KitLayout.plan(walls, level["features"], size, str(level["setting"]))
	var data := {"cols": size.x, "rows": size.y, "setting": level["setting"], "seed": seed_value,
		"walls": _cells(walls.keys()), "floors": {}, "water": [], "pits": [], "pieces": [], "lights": [], "doors": [], "textures": {}}
	for c: Vector2i in level["floors"]:
		var kind := str(level["floors"][c])
		if not (data["floors"] as Dictionary).has(kind):
			data["floors"][kind] = []
		(data["floors"][kind] as Array).append([c.x, c.y])
	var loaded := {}
	for p in plan:
		if p.has("light"):
			var l: Vector3 = p["light"]
			(data["lights"] as Array).append([l.x, l.y, l.z])
		elif p.has("tint"):
			var c: Vector2i = p["cell"]
			(data["water" if p["tint"] == "water" else "pits"] as Array).append([c.x, c.y])
		elif str(p.get("piece", "")) == "wall_doorway":
			var at: Vector3 = p["pos"]
			(data["doors"] as Array).append([at.x, at.z, float(p["yaw"])])
		elif str(p.get("piece", "")) != "wall": # wall cells render as solid blocks
			var stem := str(p["piece"])
			if not loaded.has(stem):
				loaded[stem] = KitDressing3D.load_piece(KitDressing3D.piece_path(stem))
			var piece: Dictionary = loaded[stem]
			if piece.is_empty():
				continue
			# load_piece moved the parts to stand centred on the origin: the same shift for Blender's import
			var shift := (piece["parts"][0][1] as Transform3D) * _node_xf(KitDressing3D.piece_path(stem)).affine_inverse()
			var xf := KitDressing3D.placement_transform(p, piece["size"]) * shift
			var at: Vector3 = p["pos"]
			var fit: Vector3 = p.get("fit", Vector3.ONE)
			(data["pieces"] as Array).append({"glb": ProjectSettings.globalize_path(KitDressing3D.piece_path(stem)),
				"xf": _xf(xf), "nature": stem.begins_with(KitLayout.NATURE), "stem": stem, "at": [at.x, at.y, at.z],
				"yaw": float(p.get("yaw", 0.0)), "fit": [fit.x, fit.y, fit.z]})
	# small stones the renderer scatters over the floors (each stands on y = 0 at about 1 unit across)
	data["debris"] = ["stone_smallA", "stone_smallC", "stone_smallE"].map(func(st: String) -> String:
		return ProjectSettings.globalize_path(KitDressing3D.piece_path(KitLayout.NATURE + st)))
	for kind: String in LevelMap.FLOOR_TEXTURES:
		data["textures"][kind] = ProjectSettings.globalize_path("res://data/kits/polyhaven/" + LevelMap.FLOOR_TEXTURES[kind])
	data["textures"]["wall"] = ProjectSettings.globalize_path("res://data/kits/polyhaven/" + LevelMap.WALL_TEXTURE)
	data["rooms"] = (level.get("rooms", []) as Array).map(func(r: Dictionary) -> Array:
		var rect: Rect2i = r["rect"]
		return [rect.position.x, rect.position.y, rect.size.x, rect.size.y, str(r["role"])])
	var kit_dir := ProjectSettings.globalize_path(KitDressing3D.KIT_DIR)
	data["kit_dir"] = kit_dir
	data["nature_dir"] = ProjectSettings.globalize_path(KitDressing3D.NATURE_DIR)
	var taken := []
	for f2: Dictionary in level["features"]:
		for c: Vector2i in f2["cells"]:
			taken.append([c.x, c.y])
	data["taken"] = taken
	if install:
		var dir := ConfigManager.get_base_dir().path_join("map_library").path_join("Generated")
		level["rendered"] = true
		var made := LevelMap.create(dir, ("Cave %d" if cave else "Dungeon %d") % seed_value, level, px)
		if not made["ok"]:
			printerr("export_level: " + str(made["error"]))
			quit(1)
			return
		data["png"] = made["path"]
	var f := FileAccess.open(out, FileAccess.WRITE)
	f.store_string(JSON.stringify(data))
	f.close()
	print("export_level: %s, %d pieces, %d lights -> %s" % [level["setting"], (data["pieces"] as Array).size(),
		(data["lights"] as Array).size(), out])
	quit()


## The first mesh part's own node transform in the glb (what load_piece's shift was applied to).
func _node_xf(path: String) -> Transform3D:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_file(ProjectSettings.globalize_path(path), state)
	var root := doc.generate_scene(state) as Node3D
	var parts := []
	KitDressing3D._collect(root, Transform3D.IDENTITY, parts)
	root.free()
	return parts[0][1]


func _cells(list: Array) -> Array:
	return list.map(func(c: Vector2i) -> Array: return [c.x, c.y])


func _xf(t: Transform3D) -> Array:
	return [t.basis.x.x, t.basis.x.y, t.basis.x.z, t.basis.y.x, t.basis.y.y, t.basis.y.z,
		t.basis.z.x, t.basis.z.y, t.basis.z.z, t.origin.x, t.origin.y, t.origin.z]
