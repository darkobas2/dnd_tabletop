class_name TreeMeshes
extends RefCounted
## Low-poly tree meshes for Trees3D (crown radius 1, standing on y = 0): flat-shaded faces whose vertex colour
## holds the shade (rgb) and the foliage mask (a: 1 leaves, 0 trunk). The shell variant drops the faces hidden
## inside other parts, so a translucent tree shows one layer.

## Crown ellipsoid per species at scale 1: [centre y, half height, radius].
const CROWNS: Array[Vector3] = [Vector3(1.42, 1.08, 0.82), Vector3(1.42, 0.76, 1.0), Vector3(0.44, 0.46, 1.0)]

static var _meshes: Array[ArrayMesh] = []
static var _shells: Array[ArrayMesh] = []


## CanopyFinder.CONIFER, DECIDUOUS or SHRUB.
static func mesh(species: int) -> ArrayMesh:
	_build_all()
	return _meshes[clampi(species, 0, _meshes.size() - 1)]


static func shell(species: int) -> ArrayMesh:
	_build_all()
	return _shells[clampi(species, 0, _shells.size() - 1)]


static func _build_all() -> void:
	if not _meshes.is_empty():
		return
	for parts: Array[Dictionary] in [_conifer(), _deciduous(), _shrub()]:
		_meshes.append(_emit(parts, false))
		_shells.append(_emit(parts, true))


## Parts are {tris: [a, b, c, inner, colour, ...], inside: Callable(point) -> bool}.
static func _emit(parts: Array[Dictionary], outer_only: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in parts.size():
		var tris: Array = parts[i]["tris"]
		for k in range(0, tris.size(), 5):
			var a: Vector3 = tris[k]
			var b: Vector3 = tris[k + 1]
			var c: Vector3 = tris[k + 2]
			if outer_only and _covered(parts, i, (a + b + c) / 3.0):
				continue
			_tri(st, a, b, c, tris[k + 3], tris[k + 4])
	return st.commit()


static func _covered(parts: Array[Dictionary], own: int, p: Vector3) -> bool:
	for j in parts.size():
		if j != own and (parts[j]["inside"] as Callable).call(p):
			return true
	return false


static func _conifer() -> Array[Dictionary]:
	var rng := _rng(11)
	var parts: Array[Dictionary] = [_trunk(0.14, 0.08, 0.75, rng)]
	var tiers: Array[Vector3] = [Vector3(0.3, 1.3, 1.0), Vector3(0.85, 1.85, 0.8), Vector3(1.38, 2.5, 0.55)]
	for i in tiers.size():
		parts.append(_cone(tiers[i], 8, rng, 0.8 + 0.13 * i))
	return parts


static func _deciduous() -> Array[Dictionary]:
	var rng := _rng(23)
	var parts: Array[Dictionary] = [_trunk(0.16, 0.1, 1.15, rng)]
	parts.append(_lump(Vector3(0.0, 1.42, 0.0), Vector3(0.72, 0.62, 0.72), 1, rng))
	for i in 4:
		var a := TAU * i / 4.0 + rng.randf_range(-0.35, 0.35)
		var r := rng.randf_range(0.44, 0.52)
		parts.append(_lump(Vector3(cos(a) * (1.0 - r), rng.randf_range(1.12, 1.3), sin(a) * (1.0 - r)), Vector3(r, r * 0.85, r), 0, rng))
	parts.append(_lump(Vector3(0.08, 1.78, -0.05), Vector3(0.42, 0.36, 0.42), 0, rng))
	return parts


static func _shrub() -> Array[Dictionary]:
	var rng := _rng(37)
	var parts: Array[Dictionary] = [_lump(Vector3(0.0, 0.42, 0.0), Vector3(0.56, 0.48, 0.56), 1, rng)]
	for i in 5:
		var a := TAU * i / 5.0 + rng.randf_range(-0.3, 0.3)
		var r := rng.randf_range(0.38, 0.48)
		parts.append(_lump(Vector3(cos(a) * (1.0 - r), r * 0.72, sin(a) * (1.0 - r)), Vector3(r, r * 0.8, r), 0, rng))
	return parts


static func _rng(value: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = value
	return rng


static func _trunk(r0: float, r1: float, h: float, rng: RandomNumberGenerator) -> Dictionary:
	const SIDES := 6
	var mid := Vector3(0.0, h * 0.5, 0.0)
	var tris := []
	for i in SIDES:
		var a0 := TAU * i / SIDES
		var a1 := TAU * (i + 1) / SIDES
		var p0 := Vector3(cos(a0) * r0, 0.0, sin(a0) * r0)
		var p1 := Vector3(cos(a1) * r0, 0.0, sin(a1) * r0)
		var q0 := Vector3(cos(a0) * r1, h, sin(a0) * r1)
		var q1 := Vector3(cos(a1) * r1, h, sin(a1) * r1)
		var c := Color.from_hsv(0.0, 0.0, rng.randf_range(0.8, 1.05), 0.0)
		tris.append_array([p0, p1, q1, mid, c, p0, q1, q0, mid, c])
	var inside := func(p: Vector3) -> bool:
		return p.y > 0.0 and p.y < h and Vector2(p.x, p.z).length() < lerpf(r0, r1, p.y / h) * 0.95
	return {"tris": tris, "inside": inside}


## A cone tier: [param tier] = (base y, apex y, radius); the skirt droops a little and its underside is shaded.
static func _cone(tier: Vector3, seg: int, rng: RandomNumberGenerator, shade: float) -> Dictionary:
	var ring: Array[Vector3] = []
	var rot := rng.randf() * TAU
	for i in seg:
		var a := rot + TAU * i / seg
		var r := tier.z * rng.randf_range(0.9, 1.06)
		ring.append(Vector3(cos(a) * r, tier.x + rng.randf_range(-0.07, 0.02), sin(a) * r))
	var apex := Vector3(rng.randf_range(-0.03, 0.03), tier.y, rng.randf_range(-0.03, 0.03))
	var axis := Vector3(0.0, (tier.x + tier.y) * 0.5, 0.0)
	var under := Vector3(0.0, tier.x + 0.1, 0.0)
	var tris := []
	for i in seg:
		var p := ring[i]
		var q := ring[(i + 1) % seg]
		var v := shade * rng.randf_range(0.92, 1.06)
		tris.append_array([p, q, apex, axis, Color(v, v, v, 1.0), p, q, under, under + Vector3.UP, Color(0.62, 0.62, 0.62, 1.0)])
	var inside := func(p: Vector3) -> bool:
		if p.y <= tier.x + 0.1 or p.y >= tier.y:
			return false
		return Vector2(p.x, p.z).length() < tier.z * 0.88 * (tier.y - p.y) / (tier.y - tier.x)
	return {"tris": tris, "inside": inside}


## A faceted blob (icosahedron, [param subdiv] 0 or 1) with a little jitter, darker underneath.
static func _lump(centre: Vector3, radii: Vector3, subdiv: int, rng: RandomNumberGenerator) -> Dictionary:
	var t := (1.0 + sqrt(5.0)) * 0.5
	var verts: Array[Vector3] = []
	for p: Vector3 in [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
			Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
			Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]:
		verts.append(p.normalized())
	var faces: Array[Vector3i] = [Vector3i(0, 11, 5), Vector3i(0, 5, 1), Vector3i(0, 1, 7), Vector3i(0, 7, 10),
		Vector3i(0, 10, 11), Vector3i(1, 5, 9), Vector3i(5, 11, 4), Vector3i(11, 10, 2), Vector3i(10, 7, 6),
		Vector3i(7, 1, 8), Vector3i(3, 9, 4), Vector3i(3, 4, 2), Vector3i(3, 2, 6), Vector3i(3, 6, 8),
		Vector3i(3, 8, 9), Vector3i(4, 9, 5), Vector3i(2, 4, 11), Vector3i(6, 2, 10), Vector3i(8, 6, 7),
		Vector3i(9, 8, 1)]
	for _i in subdiv:
		var mids := {}
		var next: Array[Vector3i] = []
		for f in faces:
			var ab := _mid(verts, mids, f.x, f.y)
			var bc := _mid(verts, mids, f.y, f.z)
			var ca := _mid(verts, mids, f.z, f.x)
			next.append_array([Vector3i(f.x, ab, ca), Vector3i(f.y, bc, ab), Vector3i(f.z, ca, bc), Vector3i(ab, bc, ca)])
		faces = next
	var pts: Array[Vector3] = []
	for v in verts:
		pts.append(centre + v * radii * rng.randf_range(0.9, 1.08))
	var tris := []
	for f in faces:
		var a := pts[f.x]
		var b := pts[f.y]
		var c := pts[f.z]
		var up := clampf(((a.y + b.y + c.y) / 3.0 - centre.y) / radii.y * 0.5 + 0.5, 0.0, 1.0)
		var v := lerpf(0.72, 1.08, up) * rng.randf_range(0.94, 1.05)
		tris.append_array([a, b, c, centre, Color(v, v, v, 1.0)])
	var inside := func(p: Vector3) -> bool: return ((p - centre) / radii).length_squared() < 0.85 * 0.85
	return {"tris": tris, "inside": inside}


static func _mid(verts: Array[Vector3], mids: Dictionary, a: int, b: int) -> int:
	var key := Vector2i(mini(a, b), maxi(a, b))
	if not mids.has(key):
		mids[key] = verts.size()
		verts.append((verts[a] + verts[b]).normalized())
	return mids[key]


## One flat-shaded triangle facing away from [param inner].
static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, inner: Vector3, col: Color) -> void:
	var n := (b - a).cross(c - a)
	if n.dot((a + b + c) / 3.0 - inner) < 0.0:
		var tmp := b
		b = c
		c = tmp
		n = -n
	st.set_normal(n.normalized())
	st.set_color(col)
	# front faces wind clockwise in Godot
	st.add_vertex(a)
	st.add_vertex(c)
	st.add_vertex(b)
