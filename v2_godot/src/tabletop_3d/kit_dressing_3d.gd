class_name KitDressing3D
extends Node3D

## A KitLayout plan drawn with the KayKit dungeon pieces (data/kits/kaykit_dungeon, CC0) and Kenney nature pieces
## (data/kits/kenney_nature, CC0): one MultiMesh per piece mesh, warm flickering lights at the torches and fires, tinted
## water and pit cells. The pieces load on a worker the first time a plan needs them and stay cached.

const KIT_DIR := "res://data/kits/kaykit_dungeon"
const NATURE_DIR := "res://data/kits/kenney_nature"
const LIGHT_COLOR := Color(1.0, 0.62, 0.32)
const WATER_COLOR := Color(0.12, 0.32, 0.45, 0.55)
const PIT_COLOR := Color(0.02, 0.02, 0.03, 0.7)

## Loaded once: piece stem -> {parts: [[Mesh, Transform3D]], size: Vector3} (empty parts = unreadable).
static var _pieces: Dictionary = {}

var piece_count := 0
## Torchlit look: brighter torches that cast shadows and light the fog, walls of real stone (tinted like the map's).
var mood := false
var wall_tint := Color("#5d606b")
## A generated level's floors (Vector2i -> "stone" / "wood" / "dirt"): real stone, planks and earth over the board.
var floors: Dictionary = {}
var _plan: Array[Dictionary] = []
var _job := 0
var _lights: Array[OmniLight3D] = []
var _base: PackedFloat32Array = []
var _t := 0.0


func _init() -> void:
	name = "KitDressing"
	set_process(false)


## Shows [param plan] (KitLayout.plan); an empty plan clears the table.
func build(plan: Array[Dictionary]) -> void:
	_plan = plan
	_job += 1
	var missing := PackedStringArray()
	for p in plan:
		var stem := str(p.get("piece", ""))
		if stem != "" and not _pieces.has(stem) and not missing.has(stem):
			missing.append(stem)
	if missing.is_empty():
		_draw()
		return
	var job := _job
	var media := MediaService.get_instance()
	if media == null:
		_on_loaded(_load_all(missing), job)
	else:
		media.run_async(_load_all.bind(missing), _on_loaded.bind(job))


func set_mood(on: bool, tint: Color) -> void:
	if on == mood and tint == wall_tint:
		return
	mood = on
	wall_tint = tint
	if not _plan.is_empty():
		_draw()


## Torch shadows on or off without rebuilding the kit (the rich look toggled).
func set_torch_shadows(on: bool) -> void:
	for l: OmniLight3D in _lights:
		l.shadow_enabled = on


func set_floors(cells: Dictionary) -> void:
	floors = cells


func clear() -> void:
	build([] as Array[Dictionary])


func light_count() -> int:
	return _lights.size()


func _on_loaded(loaded: Dictionary, job: int) -> void:
	_pieces.merge(loaded)
	if job == _job:
		_draw()


func _draw() -> void:
	for child in get_children():
		child.queue_free()
	_lights.clear()
	_base.clear()
	piece_count = 0
	var by_part := {} # "stem#i" -> [mesh, [Transform3D]]
	var tints := {"water": [], "pit": []}
	for p in _plan:
		if p.has("light"):
			_add_light(p["light"])
			continue
		if p.has("tint"):
			(tints[str(p["tint"])] as Array).append(p["cell"])
			continue
		var piece: Dictionary = _pieces.get(str(p.get("piece", "")), {})
		var parts: Array = piece.get("parts", [])
		if parts.is_empty():
			continue
		var xf := placement_transform(p, piece["size"])
		piece_count += 1
		for i in parts.size():
			var key := "%s#%d" % [p["piece"], i]
			if not by_part.has(key):
				by_part[key] = [parts[i][0], []]
			(by_part[key][1] as Array).append(xf * (parts[i][1] as Transform3D))
	for key: String in by_part:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = by_part[key][0]
		var xfs: Array = by_part[key][1]
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = key.replace("#", "_")
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if mood and (key.begins_with("wall#") or key.begins_with("wall_doorway#")):
			mmi.material_override = TableLook3D.stone_wall_material(wall_tint)
		add_child(mmi)
	_add_floors()
	_add_tint(tints["water"], WATER_COLOR, 0.025)
	_add_tint(tints["pit"], PIT_COLOR, 0.02)
	set_process(not _lights.is_empty())


## The piece's transform: scaled into the plan's box (exactly when it stretches, else keeping its proportions),
## turned by yaw about its centre, standing on pos.
static func placement_transform(p: Dictionary, size: Vector3) -> Transform3D:
	var fit: Vector3 = p.get("fit", Vector3.ONE)
	var s := Vector3(fit.x / maxf(size.x, 0.001), fit.y / maxf(size.y, 0.001), fit.z / maxf(size.z, 0.001))
	if not bool(p.get("stretch", false)):
		var k := minf(s.x, minf(s.y, s.z))
		s = Vector3(k, k, k)
	var basis := Basis(Vector3.UP, deg_to_rad(float(p.get("yaw", 0.0)))) * Basis.from_scale(s)
	return Transform3D(basis, p["pos"])


func _add_light(at: Vector3) -> void:
	var l := OmniLight3D.new()
	l.position = at
	l.light_color = LIGHT_COLOR
	l.omni_range = 5.5 if mood else 3.2
	l.omni_attenuation = 1.6 if mood else 1.4
	l.light_energy = 2.6 if mood else 1.3
	l.shadow_enabled = mood and TableLook3D.rich_enabled()
	l.shadow_blur = 1.5
	l.light_volumetric_fog_energy = 2.5
	add_child(l)
	_lights.append(l)
	_base.append(l.light_energy)


func _add_floors() -> void:
	var by_kind := {}
	for c: Vector2i in floors:
		var kind := str(floors[c])
		if not by_kind.has(kind):
			by_kind[kind] = []
		(by_kind[kind] as Array).append(c)
	for kind: String in by_kind:
		var cells: Array = by_kind[kind]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		var quad := PlaneMesh.new()
		quad.size = Vector2.ONE
		mm.mesh = quad
		mm.instance_count = cells.size()
		for i in cells.size():
			var c: Vector2i = cells[i]
			mm.set_instance_transform(i, Transform3D(Basis(), Vector3(c.x + 0.5, 0.006, c.y + 0.5)))
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Floor_" + kind
		mmi.multimesh = mm
		mmi.material_override = TableLook3D.floor_material(kind)
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)


func _add_tint(cells: Array, color: Color, y: float) -> void:
	if cells.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var quad := PlaneMesh.new()
	quad.size = Vector2.ONE
	mm.mesh = quad
	mm.instance_count = cells.size()
	for i in cells.size():
		var c: Vector2i = cells[i]
		mm.set_instance_transform(i, Transform3D(Basis(), Vector3(c.x + 0.5, y, c.y + 0.5)))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.15 if color == WATER_COLOR else 1.0
	mat.metallic_specular = 0.8
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)


func _process(delta: float) -> void:
	_t += delta
	for i in _lights.size():
		_lights[i].light_energy = _base[i] * (0.85 + 0.1 * sin(_t * 9.0 + i * 2.3) + 0.05 * sin(_t * 23.0 + i * 5.1))


## Worker: stem -> {parts, size}, each piece normalized to stand on y = 0 centred on x / z.
static func _load_all(stems: PackedStringArray) -> Dictionary:
	var out := {}
	for stem in stems:
		out[stem] = load_piece(piece_path(stem))
		if stem.begins_with(KitLayout.NATURE):
			_mute(out[stem])
	return out


## Kenney's bright flat colours toned down toward a painted map's: darker, less saturated.
static func _mute(piece: Dictionary) -> void:
	for part: Array in piece.get("parts", []):
		var mesh := (part[0] as Mesh).duplicate() as Mesh
		for i in mesh.get_surface_count():
			var mat := mesh.surface_get_material(i) as StandardMaterial3D
			if mat == null:
				continue
			mat = mat.duplicate() as StandardMaterial3D
			var c := mat.albedo_color
			mat.albedo_color = Color.from_hsv(c.h, c.s * 0.7, c.v * 0.6, c.a)
			mat.roughness = 0.95
			mesh.surface_set_material(i, mat)
		part[0] = mesh


## "nature/<stem>" is a Kenney Nature Kit piece, any other stem a KayKit dungeon piece.
static func piece_path(stem: String) -> String:
	if stem.begins_with(KitLayout.NATURE):
		return NATURE_DIR.path_join(stem.trim_prefix(KitLayout.NATURE) + ".glb")
	return KIT_DIR.path_join(stem + ".glb")


## {parts: [[Mesh, Transform3D]], size: Vector3}; {} when the file cannot be read.
static func load_piece(path: String) -> Dictionary:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(ConfigManager.raw_path(path), state) != OK:
		return {}
	var root := doc.generate_scene(state) as Node3D
	if root == null:
		return {}
	var parts := []
	_collect(root, Transform3D.IDENTITY, parts)
	root.free()
	if parts.is_empty():
		return {}
	var box := AABB()
	for i in parts.size():
		var b: AABB = (parts[i][1] as Transform3D) * (parts[i][0] as Mesh).get_aabb()
		box = b if i == 0 else box.merge(b)
	var shift := Transform3D(Basis(), -Vector3(box.get_center().x, box.position.y, box.get_center().z))
	for part: Array in parts:
		part[1] = shift * (part[1] as Transform3D)
	return {"parts": parts, "size": box.size}


static func _collect(node: Node, xf: Transform3D, parts: Array) -> void:
	var here := xf
	if node is Node3D:
		here = xf * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		parts.append([(node as MeshInstance3D).mesh, here])
	for child in node.get_children():
		_collect(child, here, parts)
