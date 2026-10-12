class_name Grass3D
extends Node3D
## Grass blades where the painting is grass-green: tufts in one MultiMesh, each coloured from the map pixel it
## stands on, swaying in the same wind as the trees. Walls, water and the like (skip cells) stay bare.

## A plant() finished: [param count] tufts (0 = no grass on this map).
signal planted(count: int)

## Per map (maps[file]): the DM's on / off.
const SETTING := "grass_3d"
## Map samples per cell side; a tuft may stand on each grassy one.
const SAMPLES := 6
const KEEP := 0.85
const HEIGHT := Vector2(0.14, 0.3)
const SHADER := """
shader_type spatial;
render_mode cull_disabled, specular_disabled;

uniform vec2 wind_dir = vec2(0.94, 0.34);
uniform float wind = 0.45;

varying vec3 tint;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float k = clamp(VERTEX.y, 0.0, 1.0);
	float phase = dot(origin.xz, vec2(1.7, 2.3));
	float gust = smoothstep(0.3, 1.0, 0.5 + 0.5 * sin(dot(origin.xz, wind_dir) * 0.6 - TIME * (0.8 + 0.6 * wind)));
	float sway = (0.3 * sin(TIME * 2.1 + phase) + gust) * (0.2 + wind) * 0.18 * k * k;
	mat3 m = mat3(MODEL_MATRIX);
	VERTEX += transpose(m) * vec3(wind_dir.x * sway, 0.0, wind_dir.y * sway) / vec3(dot(m[0], m[0]), dot(m[1], m[1]), dot(m[2], m[2]));
	vec3 c = COLOR.rgb;
	tint = mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)) * mix(0.8, 1.3, k);
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	ALBEDO = tint;
	ROUGHNESS = 0.9;
}

void light() {
	float k = clamp(dot(NORMAL, LIGHT) * 0.5 + 0.5, 0.0, 1.0) * ATTENUATION;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	DIFFUSE_LIGHT += k * LIGHT_COLOR;
#else
	DIFFUSE_LIGHT += k * LIGHT_COLOR / PI;
#endif
}
"""

var enabled := false
var count := 0
var _mmi: MultiMeshInstance3D
var _material: ShaderMaterial
var _job := 0
var _planting := false


func _init() -> void:
	name = "Grass"
	_material = ShaderMaterial.new()
	_material.shader = Shader.new()
	_material.shader.code = SHADER
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = tuft_mesh()
	_mmi = MultiMeshInstance3D.new()
	_mmi.name = "Blades"
	_mmi.multimesh = mm
	_mmi.material_override = _material
	_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mmi)
	visible = false


## Grows grass for [param geo]'s grid from [param image_path] on a worker, off [param skip] cells. planted follows.
func plant(image_path: String, geo: GridGeometry, skip: Dictionary, grass_seed: int) -> void:
	_job += 1
	_apply({})
	if image_path == "" or geo.map_px.x <= 0.0:
		planted.emit.call_deferred(0)
		return
	_planting = true
	var dims := Vector2i(geo.cols, geo.rows)
	var work := func() -> Dictionary:
		return find(Image.load_from_file(image_path), geo.map_px, dims, geo.cell_rect, skip, grass_seed)
	var media := MediaService.get_instance()
	if media == null:
		_on_found(work.call(), _job)
	else:
		media.run_async(work, _on_found.bind(_job))


func is_planting() -> bool:
	return _planting


func set_enabled(on: bool) -> void:
	enabled = on
	visible = on


## [param strength] in LivingMapSettings wind units (0..3), [param dir_deg] 0 = right, 90 = down.
func set_wind(strength: float, dir_deg: float) -> void:
	_material.set_shader_parameter("wind", clampf(strength, 0.0, 3.0))
	_material.set_shader_parameter("wind_dir", Vector2.RIGHT.rotated(deg_to_rad(dir_deg)))


## A grass-green map colour (dry yellow-green too).
static func is_grass(c: Color) -> bool:
	return c.h > 0.14 and c.h < 0.45 and c.s > 0.22 and c.v > 0.12 and c.v < 0.92


## Tufts (worker-safe): {pos: PackedVector3Array (x, height, z), color: PackedColorArray, yaw: PackedFloat32Array}.
static func find(img: Image, map_px: Vector2, dims: Vector2i, cell_rect: Callable, skip: Dictionary, grass_seed: int) -> Dictionary:
	var pos := PackedVector3Array()
	var col := PackedColorArray()
	var yaw := PackedFloat32Array()
	if img == null or img.is_empty() or map_px.x <= 0.0:
		return {"pos": pos, "color": col, "yaw": yaw}
	var small := img.duplicate() as Image
	if small.is_compressed():
		small.decompress()
	small.convert(Image.FORMAT_RGB8)
	var k := float(dims.x * SAMPLES) / map_px.x
	small.resize(maxi(int(map_px.x * k), 1), maxi(int(map_px.y * k), 1), Image.INTERPOLATE_BILINEAR)
	k = float(small.get_width()) / map_px.x
	var rng := RandomNumberGenerator.new()
	rng.seed = grass_seed
	for y in dims.y:
		for x in dims.x:
			var cell := Vector2i(x, y)
			if skip.has(cell):
				continue
			var r: Rect2 = cell_rect.call(cell)
			for sy in SAMPLES:
				for sx in SAMPLES:
					var u := (Vector2(sx, sy) + Vector2(rng.randf(), rng.randf())) / SAMPLES
					var px := Vector2i(((r.position + r.size * u) * k).floor())
					if px.x < 0 or px.y < 0 or px.x >= small.get_width() or px.y >= small.get_height():
						continue
					var c := small.get_pixelv(px)
					if not is_grass(c) or rng.randf() > KEEP:
						continue
					pos.append(Vector3(x + u.x, lerpf(HEIGHT.x, HEIGHT.y, rng.randf()) * (0.7 + 0.6 * c.s), y + u.y))
					col.append(c)
					yaw.append(rng.randf() * TAU)
	return {"pos": pos, "color": col, "yaw": yaw}


## Four tapering blades, 1 unit tall, leaning out from the centre.
static func tuft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(Color.WHITE)
	for i in 4:
		var a := TAU * (i / 4.0 + 0.1 * i)
		var side := Vector3(cos(a), 0.0, sin(a)) * 0.16
		var out := Vector3(-sin(a), 0.0, cos(a)) * (0.18 + 0.08 * i)
		var base := out * 0.15
		var tip := base + out + Vector3(0.0, 0.9 + 0.1 * (i % 2), 0.0)
		var mid := base + out * 0.35 + Vector3(0.0, 0.5, 0.0)
		for v in [base - side, base + side, mid + side * 0.6, base - side, mid + side * 0.6, mid - side * 0.6,
				mid - side * 0.6, mid + side * 0.6, tip]:
			st.add_vertex(v)
	st.generate_normals()
	return st.commit()


func _on_found(res: Dictionary, job: int) -> void:
	if job != _job:
		return
	_planting = false
	_apply(res)
	planted.emit(count)


func _apply(res: Dictionary) -> void:
	var pos: PackedVector3Array = res.get("pos", PackedVector3Array())
	var col: PackedColorArray = res.get("color", PackedColorArray())
	var yaw: PackedFloat32Array = res.get("yaw", PackedFloat32Array())
	var mm := _mmi.multimesh
	mm.instance_count = pos.size()
	for i in pos.size():
		var p := pos[i]
		var s := p.y
		mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, yaw[i]).scaled(Vector3(s * 0.9, s, s * 0.9)), Vector3(p.x, 0.0, p.z)))
		mm.set_instance_color(i, col[i])
	count = pos.size()
