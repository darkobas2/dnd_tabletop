class_name Walls3D
extends Node3D

## Wall cells as one stone-block mesh (map-textured caps, stone sides tinted with the map's own wall colour), the
## stroke being painted and the suggestion.

const WALL_HEIGHT := 0.85
const PAINT_COLOR := Color(0.2, 0.9, 0.4, 0.55)
const ERASE_COLOR := Color(1.0, 0.25, 0.2, 0.6)
const SUGGEST_COLOR := Color(0.3, 0.75, 1.0, 0.5)
const DEFAULT_TINT := Color("#5d606b")
const STONE_SIZE := 256
const _SIDES: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

static var _stone: Array[Texture2D] = [] # [albedo, normal]

var cell_count := 0
var suggestion_count := 0
## Off: the blocks are hidden while playing (the walls tool shows them).
var blocks_visible := true
## The kit's panels stand on the wall sides (KitDressing3D): only the caps, at the kit's height.
var kit_mode := false
## A cave (kit on): whole blocks of rough rock, no panels.
var rock_mode := false
var outdoor := false
var _editing := false

var _blocks: MeshInstance3D
var _side_material: StandardMaterial3D
var _cap_material: StandardMaterial3D
## Cells raised as plain rock (the painting's empty flat fill): rock tops and sides; other walls keep the painting.
var rock_cells: Dictionary = {}
var _rock_material: StandardMaterial3D = null
var _stroke: MultiMeshInstance3D
var _stroke_material: StandardMaterial3D
var _suggest: MultiMeshInstance3D
## Small copy of the map for the wall colour (null: no map, or one that cannot be read back).
var _map_small: Image = null
var _cells: Array[Vector2i] = []
var _geo: GridGeometry = null


func _init() -> void:
	name = "Walls"
	_side_material = StandardMaterial3D.new()
	if _stone.is_empty():
		_stone = _stone_textures()
	_side_material.albedo_texture = _stone[0]
	_side_material.albedo_color = DEFAULT_TINT
	_side_material.normal_enabled = true
	_side_material.normal_texture = _stone[1]
	_side_material.normal_scale = 1.4
	_side_material.roughness = 0.9
	_side_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_cap_material = StandardMaterial3D.new()
	_cap_material.albedo_color = Color("#2a2f3a")
	_cap_material.roughness = 0.75
	_cap_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_blocks = MeshInstance3D.new()
	_blocks.name = "Blocks"
	add_child(_blocks)
	_stroke = MultiMeshInstance3D.new()
	_stroke.name = "Stroke"
	var smm := MultiMesh.new()
	smm.transform_format = MultiMesh.TRANSFORM_3D
	var quad := PlaneMesh.new()
	quad.size = Vector2(0.92, 0.92)
	smm.mesh = quad
	_stroke.multimesh = smm
	_stroke_material = StandardMaterial3D.new()
	_stroke_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_stroke_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_stroke_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_stroke_material.render_priority = 6
	_stroke.material_override = _stroke_material
	_stroke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_stroke)
	_suggest = MultiMeshInstance3D.new()
	_suggest.name = "Suggestion"
	var smm2 := MultiMesh.new()
	smm2.transform_format = MultiMesh.TRANSFORM_3D
	var box := BoxMesh.new()
	box.size = Vector3(0.9, WALL_HEIGHT * 0.9, 0.9)
	smm2.mesh = box
	_suggest.multimesh = smm2
	var smat := StandardMaterial3D.new()
	smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smat.albedo_color = SUGGEST_COLOR
	smat.render_priority = 5
	_suggest.material_override = smat
	_suggest.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_suggest)


## [param walls]: EncounterState.walls (Vector2i -> true); the caps show the map pixels under each cell of
## [param geo]'s grid.
func rebuild(walls: Dictionary, geo: GridGeometry) -> void:
	var cells: Array[Vector2i] = []
	for k: Variant in walls:
		if typeof(k) == TYPE_VECTOR2I:
			cells.append(k)
	cell_count = cells.size()
	_cells = cells
	_geo = geo
	_update_tint()
	if cells.is_empty():
		_blocks.mesh = null
		return
	var sides := SurfaceTool.new()
	sides.begin(Mesh.PRIMITIVE_TRIANGLES)
	var caps := SurfaceTool.new()
	caps.begin(Mesh.PRIMITIVE_TRIANGLES)
	sides.set_material(_rock_cap() if rock_mode else _side_material)
	caps.set_material(_cap_material)
	var rock_caps := SurfaceTool.new()
	rock_caps.begin(Mesh.PRIMITIVE_TRIANGLES)
	rock_caps.set_material(_rock_cap())
	var rock_sides := SurfaceTool.new()
	rock_sides.begin(Mesh.PRIMITIVE_TRIANGLES)
	rock_sides.set_material(_rock_cap())
	var n_rock := 0
	var n_sides := PackedInt32Array([0, 0])
	var h := height()
	for c in cells:
		var rock := rock_cells.has(c)
		n_rock += 1 if rock else 0
		var x0 := float(c.x)
		var z0 := float(c.y)
		var uv := geo.cell_rect(c)
		uv.position /= geo.map_px
		uv.size /= geo.map_px
		_quad(rock_caps if rock else caps, Vector3(x0, h, z0), Vector3(x0 + 1, h, z0), Vector3(x0 + 1, h, z0 + 1), Vector3(x0, h, z0 + 1),
			Vector3.UP, [uv.position, Vector2(uv.end.x, uv.position.y), uv.end, Vector2(uv.position.x, uv.end.y)])
		for d in _SIDES:
			if walls.has(c + d) or (kit_mode and not rock):
				continue # shared face with another wall cell, or a kit panel
			var a: Vector3
			var b: Vector3
			match d:
				Vector2i(1, 0):
					a = Vector3(x0 + 1, 0, z0)
					b = Vector3(x0 + 1, 0, z0 + 1)
				Vector2i(-1, 0):
					a = Vector3(x0, 0, z0 + 1)
					b = Vector3(x0, 0, z0)
				Vector2i(0, 1):
					a = Vector3(x0 + 1, 0, z0 + 1)
					b = Vector3(x0, 0, z0 + 1)
				_:
					a = Vector3(x0, 0, z0)
					b = Vector3(x0 + 1, 0, z0)
			var n := Vector3(d.x, 0, d.y)
			var u0 := a.x + a.z
			var u1 := u0 + 1.0 if (b.x + b.z) > u0 else u0 - 1.0
			n_sides[1 if rock else 0] += 1
			_quad(rock_sides if rock else sides, a, b, b + Vector3(0, h, 0), a + Vector3(0, h, 0), n,
				[Vector2(u0, h), Vector2(u1, h), Vector2(u1, 0), Vector2(u0, 0)])
	var mesh := ArrayMesh.new()
	if n_rock < cells.size():
		caps.commit(mesh)
	if n_sides[0] > 0:
		sides.commit(mesh)
	if n_rock > 0:
		rock_caps.commit(mesh)
	if n_sides[1] > 0:
		rock_sides.commit(mesh)
	_blocks.mesh = mesh


func _rock_cap() -> StandardMaterial3D:
	if _rock_material == null:
		_rock_material = TableLook3D.rock_material()
	return _rock_material


func set_kit_mode(on: bool, rock: bool = false) -> void:
	kit_mode = on and not rock
	rock_mode = on and rock


func height() -> float:
	return KitLayout.WALL_HEIGHT if kit_mode or rock_mode else WALL_HEIGHT


func set_blocks_visible(on: bool) -> void:
	blocks_visible = on
	_blocks.visible = (on and not outdoor) or _editing


## Outdoors the wall cells are cliffs, thickets and the map's edge: they block movement but stand up only while
## the walls are edited, never as masonry across the painting.
func set_outdoor(on: bool) -> void:
	outdoor = on
	set_blocks_visible(blocks_visible)


## The walls tool is active: the blocks show even when hidden.
func set_editing(on: bool) -> void:
	_editing = on
	_blocks.visible = (blocks_visible and not outdoor) or on


func set_map_texture(tex: Texture2D) -> void:
	_cap_material.albedo_texture = tex
	_cap_material.albedo_color = Color.WHITE if tex != null else Color("#2a2f3a")
	if tex is ViewportTexture:
		return # the living map's frames: keep the colour read from the still map
	_map_small = null
	var img := tex.get_image() if tex != null else null
	if img != null and not img.is_empty():
		img = img.duplicate()
		if img.is_compressed():
			img.decompress()
		var w := mini(img.get_width(), 256)
		img.resize(w, maxi(1, roundi(img.get_height() * float(w) / img.get_width())), Image.INTERPOLATE_BILINEAR)
		_map_small = img
	_update_tint()


## The colour of the stone sides: the map pixels under the wall cells (what the map drew as wall), a little darker.
func wall_tint() -> Color:
	return _side_material.albedo_color


func _update_tint() -> void:
	var tint := DEFAULT_TINT
	if _map_small != null and _geo != null and not _cells.is_empty():
		var sum := Vector3.ZERO
		var n := 0
		var step := maxi(1, floori(_cells.size() / 400.0))
		var sx := _map_small.get_width() / _geo.map_px.x
		var sy := _map_small.get_height() / _geo.map_px.y
		for i in range(0, _cells.size(), step):
			var p := _geo.cell_rect(_cells[i]).get_center()
			var px := clampi(int(p.x * sx), 0, _map_small.get_width() - 1)
			var py := clampi(int(p.y * sy), 0, _map_small.get_height() - 1)
			var c := _map_small.get_pixel(px, py)
			sum += Vector3(c.r, c.g, c.b)
			n += 1
		var avg := sum / n
		tint = Color(avg.x, avg.y, avg.z)
		# keep the hue, but bright enough to read as stone and never glaring
		var lum := tint.get_luminance()
		if lum < 0.04:
			tint = DEFAULT_TINT
		elif lum < 0.34 or lum > 0.6:
			var k := clampf(lum, 0.34, 0.6) / lum
			tint = Color(minf(tint.r * k, 1.0), minf(tint.g * k, 1.0), minf(tint.b * k, 1.0))
			tint = tint.lerp(DEFAULT_TINT.lightened(0.2), 0.25)
	_side_material.albedo_color = tint


## Highlights the cells of a paint/erase stroke in progress (erased cells are marked on top of
## their block).
func show_stroke(cells: Array, erasing: bool, walls: Dictionary) -> void:
	_stroke_material.albedo_color = ERASE_COLOR if erasing else PAINT_COLOR
	var mm := _stroke.multimesh
	mm.instance_count = cells.size()
	for i in cells.size():
		var c: Vector2i = cells[i]
		var y := height() + 0.03 if walls.has(c) else 0.03
		mm.set_instance_transform(i, Transform3D(Basis(), Vector3(c.x + 0.5, y, c.y + 0.5)))


func clear_stroke() -> void:
	_stroke.multimesh.instance_count = 0


## Translucent blocks on the proposed cells ([param cells]: Array of Vector2i; empty clears them).
func show_suggestion(cells: Array) -> void:
	var mm := _suggest.multimesh
	var valid: Array[Vector2i] = []
	for c: Variant in cells:
		if typeof(c) == TYPE_VECTOR2I:
			valid.append(c)
	mm.instance_count = valid.size()
	suggestion_count = valid.size()
	for i in valid.size():
		var c := valid[i]
		mm.set_instance_transform(i, Transform3D(Basis(), Vector3(c.x + 0.5, WALL_HEIGHT * 0.45, c.y + 0.5)))


func clear_suggestion() -> void:
	show_suggestion([])


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, uv: Array) -> void:
	var pts := [a, b, c, a, c, d]
	var uvs := [uv[0], uv[1], uv[2], uv[0], uv[2], uv[3]]
	for i in 6:
		st.set_normal(n)
		st.set_uv(uvs[i])
		st.add_vertex(pts[i])


## Rough-cut stones in staggered courses: a light albedo (tinted by the material) and a normal map that sinks the
## mortar and bevels each stone.
static func _stone_textures() -> Array[Texture2D]:
	var n := STONE_SIZE
	var noise := FastNoiseLite.new()
	noise.seed = 404
	noise.frequency = 0.05
	noise.fractal_octaves = 3
	var course := floori(n / 4.0)
	var height := PackedFloat32Array()
	height.resize(n * n)
	var albedo := Image.create(n, n, false, Image.FORMAT_RGB8)
	for y in n:
		var row := floori(float(y) / course)
		var in_row := y % course
		var offset := (row % 2) * floori(n / 4.0) + (row * 37) % 19
		for x in n:
			var xx := (x + offset) % n
			var stone_w := floori(n / 2.0) if row % 2 == 0 else floori(n / 3.0)
			var in_stone := xx % stone_w
			var block := floori(float(x + offset) / stone_w) + row * 5
			var edge := mini(mini(in_row, course - 1 - in_row), mini(in_stone, stone_w - 1 - in_stone))
			var grain := noise.get_noise_2d(x, y)
			var h := clampf(edge / 5.0, 0.0, 1.0) + grain * 0.15
			if edge < 2:
				h = 0.0
			height[y * n + x] = h
			var tone := 0.0
			if edge < 2:
				tone = 0.32
			else:
				tone = 0.8 + ((block * 7919) % 11) * 0.02 + grain * 0.12
			albedo.set_pixel(x, y, Color(tone, tone * 0.98, tone * 0.96))
	var normal := Image.create(n, n, false, Image.FORMAT_RGB8)
	for y in n:
		for x in n:
			var dx := height[y * n + (x + 1) % n] - height[y * n + (x - 1 + n) % n]
			var dy := height[((y + 1) % n) * n + x] - height[((y - 1 + n) % n) * n + x]
			var v := Vector3(-dx * 2.0, -dy * 2.0, 1.0).normalized()
			normal.set_pixel(x, y, Color(v.x * 0.5 + 0.5, v.y * 0.5 + 0.5, v.z * 0.5 + 0.5))
	albedo.generate_mipmaps()
	normal.generate_mipmaps()
	return [ImageTexture.create_from_image(albedo), ImageTexture.create_from_image(normal)]
