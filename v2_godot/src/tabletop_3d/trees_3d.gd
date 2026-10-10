class_name Trees3D
extends Node3D
## Low-poly trees on the map's tree canopies (CanopyFinder): a MultiMesh per species coloured from the map, wind
## sway in the vertex shader, and crowns that turn translucent while they hide a miniature.

## A plant() finished: the trees for the grid are on the board ([param count] 0 = no canopies found).
signal planted(count: int)

## Per map, inside the adventure entry's scan_data (V1's launcher keeps scan_data verbatim): {"trees": bool}.
const SCAN_KEY := "v2_3d"
const FADE_ALPHA := 0.22
const FADE_PER_SECOND := 5.0
## Crowns reaching this close (cells) to a standee's base count as over it.
const OVER_MARGIN := 0.15
## Living map off: a light breeze (LivingMapSettings units: wind 0..3, direction in degrees, 0 = right, 90 = down).
const CALM_WIND := 0.45
const CALM_WIND_DIR := 20.0
const BLOB_ALPHA := 0.4
const BLOB_Y := 0.006
const HASH_CELLS := 4.0
const SHADER := """
shader_type spatial;
render_mode cull_back, specular_disabled{MODE};

uniform vec2 wind_dir = vec2(0.94, 0.34);
uniform float wind = 0.45;
uniform vec3 trunk_color : source_color = vec3(0.3, 0.21, 0.14);
// lit 3D faces read darker than the same paint on the flat map
uniform float leaf_gain = 1.2;

varying vec3 leaf;
varying float fade_alpha;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	mat3 m = mat3(MODEL_MATRIX);
	float phase = dot(origin.xz, vec2(1.7, 2.3));
	float gust = smoothstep(0.35, 1.0, 0.5 + 0.5 * sin(dot(origin.xz, wind_dir) * 0.45 - TIME * (0.7 + 0.6 * wind)));
	float sway = (0.35 * sin(TIME * 1.6 + phase) + gust) * wind;
	float flutter = 0.25 * sin(TIME * 2.7 + phase * 1.3) * wind;
	float k = clamp(VERTEX.y / 2.5, 0.0, 1.0);
	vec2 off = (wind_dir * sway + vec2(-wind_dir.y, wind_dir.x) * flutter) * 0.05 * length(m[1]) * k * k * COLOR.a;
	// world offset into the yawed, scaled instance's space
	VERTEX += transpose(m) * vec3(off.x, 0.0, off.y) / vec3(dot(m[0], m[0]), dot(m[1], m[1]), dot(m[2], m[2]));
	vec3 c = INSTANCE_CUSTOM.rgb;
	leaf = mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)) * leaf_gain;
	fade_alpha = INSTANCE_CUSTOM.a;
}

void fragment() {
	ALBEDO = mix(trunk_color, leaf, COLOR.a) * COLOR.rgb;
	ROUGHNESS = 0.95;{ALPHA}
}

// soft wrap-around light, closer to the painted map than plain Lambert
void light() {
	float k = clamp(dot(NORMAL, LIGHT) * 0.6 + 0.4, 0.0, 1.0) * ATTENUATION;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// LIGHT_COLOR is not premultiplied by PI in this renderer
	DIFFUSE_LIGHT += k * LIGHT_COLOR;
#else
	DIFFUSE_LIGHT += k * LIGHT_COLOR / PI;
#endif
}
"""

var enabled := true
## The DM's on / off for this map in this session (-1: not chosen, the saved choice or the default applies).
var choice := -1
## CanopyFinder.place() entries.
var trees: Array[Dictionary] = []
## Per tree: 0 solid … 1 faded.
var fade := PackedFloat32Array()
var wind := CALM_WIND
var wind_dir_deg := CALM_WIND_DIR

var _solid: Array[MultiMeshInstance3D] = []
var _ghost: Array[MultiMeshInstance3D] = []
var _blobs: MultiMeshInstance3D
var _materials: Array[ShaderMaterial] = []
var _rig: CameraRig3D = null
var _standees: Dictionary = {}
var _want := PackedByteArray()
var _xf: Array[Transform3D] = []
var _centres := PackedVector3Array()
## Per crown: x = radius, y = half height.
var _sizes := PackedVector2Array()
var _hash := {}
var _top := 0.0
var _max_r := 0.0
var _snap := PackedFloat32Array()
var _job := 0
var _planting := false
var _analysis := {}
var _grid := {}
var _walls := {}
var _seed := 0


func _init() -> void:
	name = "Trees"
	for mode: String in ["", ", blend_mix, depth_draw_never"]:
		var sh := Shader.new()
		sh.code = SHADER.replace("{MODE}", mode).replace("{ALPHA}", "\n\tALPHA = fade_alpha;" if mode != "" else "")
		var mat := ShaderMaterial.new()
		mat.shader = sh
		_materials.append(mat)
	for s in 3:
		_solid.append(_multimesh("Solid%d" % s, TreeMeshes.mesh(s), _materials[0], true))
		_ghost.append(_multimesh("Faded%d" % s, TreeMeshes.shell(s), _materials[1], false))
	var quad := PlaneMesh.new()
	quad.size = Vector2(2.0, 2.0)
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 1))
	grad.set_color(1, Color(1, 1, 1, 0))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	var blob_mat := StandardMaterial3D.new()
	blob_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	blob_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	blob_mat.albedo_color = Color.BLACK
	blob_mat.albedo_texture = tex
	blob_mat.vertex_color_use_as_albedo = true
	_blobs = _multimesh("Shadows", quad, blob_mat, false)
	_blobs.multimesh.use_custom_data = false
	set_wind(CALM_WIND, CALM_WIND_DIR)
	set_process(false)


func _multimesh(node_name: String, mesh: Mesh, mat: Material, shadows: bool) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	# without instance colours the Compatibility renderer zeroes the vertex COLOR
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)
	return mmi


## The camera and the standees (id -> StandeeMiniature) whose view the crowns must not block.
func track(rig: CameraRig3D, standees: Dictionary) -> void:
	_rig = rig
	_standees = standees


## Plants trees for [param geo]'s grid from [param image_path] (the map or an animated map's poster), analysed on a
## worker; trunks keep off [param walls]. Where creatures stand does not matter (crowns over them fade), so the
## forest looks the same every time the table opens. planted follows.
func plant(image_path: String, geo: GridGeometry, walls: Dictionary, tree_seed: int) -> void:
	_job += 1
	_analysis = {}
	_apply([])
	_walls = walls.duplicate()
	_grid = {"cell_px": geo.cell_px, "origin": geo.origin, "cols": geo.cols, "rows": geo.rows}
	_seed = tree_seed
	if image_path == "" or geo.map_px.x <= 0.0 or geo.cell_px <= 0.0:
		planted.emit.call_deferred(0)
		return
	_planting = true
	var work := CanopyFinder.analyze_file.bind(image_path, geo.map_px, geo.cell_px)
	var media := MediaService.get_instance()
	if media == null:
		_on_analysed(work.call(), _job)
	else:
		media.run_async(work, _on_analysed.bind(_job))


func is_planting() -> bool:
	return _planting


func tree_count() -> int:
	return trees.size()


## Walls painted or erased: no trunk stands on a wall.
func set_walls(walls: Dictionary) -> void:
	if walls == _walls:
		return
	_walls = walls.duplicate()
	if not _analysis.is_empty():
		_place(false)


func set_enabled(on: bool) -> void:
	enabled = on
	visible = on
	set_process(on and not trees.is_empty())


## [param strength] in LivingMapSettings wind units (0..3), [param dir_deg] 0 = right, 90 = down.
func set_wind(strength: float, dir_deg: float) -> void:
	wind = clampf(strength, 0.0, 3.0)
	wind_dir_deg = dir_deg
	var d := Vector2.RIGHT.rotated(deg_to_rad(dir_deg))
	for m in _materials:
		m.set_shader_parameter("wind", wind)
		m.set_shader_parameter("wind_dir", d)


func faded_count() -> int:
	var n := 0
	for f in fade:
		if f > 0.0:
			n += 1
	return n


## Recomputes which crowns hide a miniature and jumps to the result (tests, screenshots).
func update_fade_now() -> void:
	_snap = PackedFloat32Array()
	_refresh_want()
	for i in fade.size():
		fade[i] = float(_want[i])
		_blobs.multimesh.set_instance_color(i, _blob_color(fade[i]))
	_fill_all()


func _on_analysed(res: Variant, job: int) -> void:
	if job != _job:
		return
	_planting = false
	var r: Dictionary = res if res is Dictionary else {}
	if not r.get("ok", false):
		push_warning("3D trees: %s" % r.get("error", "no analysis"))
	_analysis = r if r.get("ok", false) else {}
	_place(true)


func _place(announce: bool) -> void:
	var placed: Array[Dictionary] = []
	if not _analysis.is_empty():
		var k: float = _analysis.get("k", 1.0)
		placed = CanopyFinder.place(_analysis, float(_grid["cell_px"]) * k, (_grid["origin"] as Vector2) * k,
			int(_grid["cols"]), int(_grid["rows"]), _walls, _seed)
	_apply(placed)
	if announce:
		planted.emit(trees.size())


func _apply(placed: Array[Dictionary]) -> void:
	trees = placed
	var n := trees.size()
	fade = PackedFloat32Array()
	fade.resize(n)
	_want = PackedByteArray()
	_want.resize(n)
	_xf.clear()
	_centres = PackedVector3Array()
	_sizes = PackedVector2Array()
	_hash = {}
	_top = 0.0
	_max_r = 0.0
	_snap = PackedFloat32Array()
	for i in n:
		var t := trees[i]
		var s: int = t["species"]
		var r: float = t["radius"]
		var p: Vector2 = t["pos"]
		var hs := pow(r, 0.8) * float(t["tall"])
		_xf.append(Transform3D(Basis(Vector3.UP, float(t["yaw"])).scaled(Vector3(r, hs, r)), Vector3(p.x, 0.0, p.y)))
		var crown := TreeMeshes.CROWNS[s]
		_centres.append(Vector3(p.x, crown.x * hs, p.y))
		_sizes.append(Vector2(crown.z * r, crown.y * hs))
		_top = maxf(_top, (crown.x + crown.y) * hs)
		_max_r = maxf(_max_r, crown.z * r)
		var key := Vector2i(floori(p.x / HASH_CELLS), floori(p.y / HASH_CELLS))
		var ids: PackedInt32Array = _hash.get(key, PackedInt32Array())
		ids.append(i)
		_hash[key] = ids
	var blobs := _blobs.multimesh
	blobs.instance_count = n
	for i in n:
		var r: float = trees[i]["radius"]
		var p: Vector2 = trees[i]["pos"]
		blobs.set_instance_transform(i, Transform3D(Basis().scaled(Vector3(r * 1.1, 1.0, r * 1.1)), Vector3(p.x, BLOB_Y, p.y)))
		blobs.set_instance_color(i, _blob_color(0.0))
	_fill_all()
	set_process(enabled and n > 0)


func _process(delta: float) -> void:
	_refresh_want()
	var step := FADE_PER_SECOND * delta
	var dirty := PackedByteArray([0, 0, 0])
	for i in fade.size():
		var target := float(_want[i])
		if fade[i] == target:
			continue
		fade[i] = move_toward(fade[i], target, step)
		dirty[int(trees[i]["species"])] = 1
		_blobs.multimesh.set_instance_color(i, _blob_color(fade[i]))
	for s in 3:
		if dirty[s] == 1:
			_fill(s)


func _blob_color(f: float) -> Color:
	return Color(1, 1, 1, BLOB_ALPHA * (1.0 - 0.7 * f))


## Recomputes the wanted fades when the camera or a standee moved (or one was selected, picked up, activated).
func _refresh_want() -> void:
	if _rig == null or trees.is_empty():
		return
	var cam := _rig.camera.global_transform
	var snap := PackedFloat32Array([cam.origin.x, cam.origin.y, cam.origin.z, cam.basis.z.x, cam.basis.z.y, cam.basis.z.z])
	var minis := []
	for st: StandeeMiniature in _standees.values():
		if not is_instance_valid(st) or not st.is_inside_tree():
			continue
		var p := st.global_position
		var focus := st.is_selected or st.is_dragging or st.is_active_turn
		var rad := maxf(st.base_radius, st.art_w * 0.5)
		snap.append_array(PackedFloat32Array([p.x, p.y, p.z, 1.0 if focus else 0.0, st.art_h, rad]))
		minis.append([p, rad, StandeeMiniature.BASE_HEIGHT + st.art_h, focus])
	if snap == _snap:
		return
	_snap = snap
	_want = hiding(_centres, _sizes, cam.origin, minis, self)


## 1 for each crown that hides a miniature: a crown over (or right next to) a standee, or on the line from the
## camera to its head or middle; for a focus standee (selected, dragged, on its turn) also to its feet.
## [param minis]: [ground position (Vector3), radius, height, focus] each; crowns: centres and (radius,
## half height). [param index]: a Trees3D whose spatial hash limits the search (null = test every crown).
static func hiding(centres: PackedVector3Array, sizes: PackedVector2Array, camera: Vector3, minis: Array,
		index: Trees3D = null) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(centres.size())
	for m: Array in minis:
		var base: Vector3 = m[0]
		var rad: float = m[1]
		var height: float = m[2]
		var ground := Vector2(base.x, base.z)
		for i in _near(index, centres.size(), ground - Vector2.ONE * rad, ground + Vector2.ONE * rad):
			var reach := sizes[i].x + rad + OVER_MARGIN
			if Vector2(centres[i].x, centres[i].z).distance_squared_to(ground) < reach * reach:
				out[i] = 1
		var heights := [0.15, height * 0.5, height] if m[3] else [height * 0.5, height]
		for hy: float in heights:
			var a := base + Vector3(0.0, hy, 0.0)
			var b := camera
			var top := index._top if index != null else INF
			if b.y > top and b.y > a.y:
				b = a.lerp(b, clampf((top - a.y) / (b.y - a.y), 0.0, 1.0))
			for i in _near(index, centres.size(), Vector2(minf(a.x, b.x), minf(a.z, b.z)), Vector2(maxf(a.x, b.x), maxf(a.z, b.z))):
				if out[i] == 0 and _segment_hits(a, b, centres[i], sizes[i]):
					out[i] = 1
	return out


## Crowns that may reach the box (lo..hi on the ground), from the spatial hash.
static func _near(index: Trees3D, count: int, lo: Vector2, hi: Vector2) -> PackedInt32Array:
	if index == null:
		var all := PackedInt32Array()
		all.resize(count)
		for i in count:
			all[i] = i
		return all
	var out := PackedInt32Array()
	var pad := index._max_r + OVER_MARGIN
	for y in range(floori((lo.y - pad) / HASH_CELLS), floori((hi.y + pad) / HASH_CELLS) + 1):
		for x in range(floori((lo.x - pad) / HASH_CELLS), floori((hi.x + pad) / HASH_CELLS) + 1):
			var ids: Variant = index._hash.get(Vector2i(x, y))
			if ids != null:
				out.append_array(ids)
	return out


## Segment a-b against the crown ellipsoid (centre, radius / half height).
static func _segment_hits(a: Vector3, b: Vector3, centre: Vector3, size: Vector2) -> bool:
	var inv := Vector3(1.0 / size.x, 1.0 / size.y, 1.0 / size.x)
	var p := (a - centre) * inv
	var d := (b - a) * inv
	var len2 := d.length_squared()
	var t := 0.0 if len2 <= 0.0 else clampf(-p.dot(d) / len2, 0.0, 1.0)
	return (p + d * t).length_squared() <= 1.0


func _fill_all() -> void:
	for s in 3:
		_fill(s)


## Rebuilds one species' solid and translucent instances.
func _fill(species: int) -> void:
	var solid: Array[int] = []
	var ghost: Array[int] = []
	for i in trees.size():
		if int(trees[i]["species"]) == species:
			if fade[i] > 0.0:
				ghost.append(i)
			else:
				solid.append(i)
	var sm := _solid[species].multimesh
	sm.instance_count = solid.size()
	for k in solid.size():
		sm.set_instance_transform(k, _xf[solid[k]])
		sm.set_instance_color(k, Color.WHITE)
		sm.set_instance_custom_data(k, trees[solid[k]]["color"])
	var gm := _ghost[species].multimesh
	gm.instance_count = ghost.size()
	for k in ghost.size():
		var i := ghost[k]
		var c: Color = trees[i]["color"]
		gm.set_instance_transform(k, _xf[i])
		gm.set_instance_color(k, Color.WHITE)
		gm.set_instance_custom_data(k, Color(c, lerpf(1.0, FADE_ALPHA, fade[i])))


## The DM's choice for a map (its adventure maps[file] entry): 1 on, 0 off, -1 not chosen.
static func saved_choice(entry: Dictionary) -> int:
	var scan: Variant = entry.get("scan_data")
	if typeof(scan) != TYPE_DICTIONARY:
		return -1
	var v3: Variant = (scan as Dictionary).get(SCAN_KEY)
	if typeof(v3) != TYPE_DICTIONARY or not (v3 as Dictionary).has("trees"):
		return -1
	var on: Variant = (v3 as Dictionary)["trees"]
	if typeof(on) == TYPE_BOOL:
		return 1 if on else 0
	if typeof(on) == TYPE_INT or typeof(on) == TYPE_FLOAT:
		return 1 if float(on) != 0.0 else 0
	return -1


## The entry's scan_data with the choice stored; every other key is kept.
static func scan_with_choice(entry: Dictionary, on: bool) -> Dictionary:
	var scan: Dictionary = (entry["scan_data"] as Dictionary).duplicate(true) \
		if typeof(entry.get("scan_data")) == TYPE_DICTIONARY else {}
	var v3: Dictionary = (scan[SCAN_KEY] as Dictionary).duplicate(true) \
		if typeof(scan.get(SCAN_KEY)) == TYPE_DICTIONARY else {}
	v3["trees"] = on
	scan[SCAN_KEY] = v3
	return scan
