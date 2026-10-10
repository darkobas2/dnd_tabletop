class_name AreaEffect3D
extends Node3D

## One MapEffect as a flat translucent 5e shape on the board (outline, animated accent, name
## plate; hidden ones faded and dashed for the DM). Renders the model only; sits on its center.

const FILL_Y := 0.014
const EDGE_Y := 0.02
const ACCENT_Y := 0.026
const HIDDEN_ALPHA := 0.35
const SELECT_COLOR := Color("#f59e0b")
const SEGMENTS := 64

var effect: MapEffect
var is_selected := false
var is_preview := false
## A phone's area waiting for the DM: a bright dashed edge over a faint fill.
var is_ghost := false

var _fill: MeshInstance3D
var _edge: MeshInstance3D
var _accent: MeshInstance3D
var _select: MeshInstance3D
var _label: Label3D
var _fill_mat: StandardMaterial3D
var _edge_mat: StandardMaterial3D
var _accent_mat: StandardMaterial3D
var _built_key := ""
var _anim_t := 0.0
var _color := Color("#ff4500")
var _opacity := 0.35


func setup(e: MapEffect) -> void:
	effect = e
	name = "Effect_" + e.id.left(8)
	_fill_mat = _flat_material(2)
	_edge_mat = _flat_material(3)
	_accent_mat = _flat_material(4)
	_fill = _mesh_node("Fill", _fill_mat)
	_edge = _mesh_node("Edge", _edge_mat)
	_accent = _mesh_node("Accent", _accent_mat)
	_select = _mesh_node("Selection", _flat_material(5))
	(_select.material_override as StandardMaterial3D).albedo_color = SELECT_COLOR
	_select.visible = false
	_label = Label3D.new()
	_label.name = "Label"
	_label.fixed_size = true
	_label.pixel_size = 0.0004
	_label.font_size = 28
	_label.outline_size = 8
	_label.outline_modulate = Color(0.04, 0.04, 0.08, 0.95)
	_label.no_depth_test = true
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.render_priority = 20
	_label.position = Vector3(0.0, 0.3, 0.0)
	add_child(_label)
	refresh()


## Re-reads the model: meshes are rebuilt only when shape or size changed.
func refresh() -> void:
	var e := effect
	_color = Color.from_string(e.color, Color("#ff4500"))
	_opacity = clampf(e.opacity, 0.05, 1.0)
	var c := e.get_center()
	position = Vector3(c.x, 0.0, c.y)
	rotation.y = -deg_to_rad(e.rotation) if e.shape in ["cone", "line"] else 0.0
	var key := "%s|%d|%d|%d|%s|%s" % [e.shape, e.radius, e.width, e.anchor_size, str(e.visible), str(is_ghost)]
	if key != _built_key:
		_built_key = key
		_build()
	_label.text = e.name if is_ghost else "%s (%d sq)" % [e.name, e.radius]
	_label.modulate = Color.WHITE if e.visible else Color(0.85, 0.85, 0.9, 0.8)
	_label.position = _label_offset(e)
	_apply_colors(1.0)
	set_process(e.animation != "" and is_inside_tree())


func _ready() -> void:
	set_process(effect != null and effect.animation != "")


## Just past the template's south edge (nearest the default camera), so it never sits on the creatures
## inside. The node is rotated for cones and lines, so the world offset is brought back into local space.
static func _label_offset(e: MapEffect) -> Vector3:
	var b := EffectShapes.bounds(EffectShapes.outline_of(e, 1.0))
	var world := Vector2(b.get_center().x, b.end.y + 0.35)
	var local := world.rotated(-deg_to_rad(e.rotation)) if e.shape in ["cone", "line"] else world
	return Vector3(local.x, 0.3, local.y)


func set_selected(on: bool) -> void:
	is_selected = on
	_select.visible = on


func set_ghost(on: bool) -> void:
	is_ghost = on
	refresh()


## Placement preview: brighter outline, no label.
func set_preview(on: bool) -> void:
	is_preview = on
	_label.visible = not on
	_apply_colors(1.0)


## True when [param cells] (continuous cell coordinates) lies inside the template.
func contains_point(cells: Vector2) -> bool:
	return effect.contains_point(cells)


## Distance from the center to the farthest point of the shape (cells).
func bounding_radius() -> float:
	var r := float(effect.radius)
	match effect.shape:
		"cube": return r * 0.5 * sqrt(2.0)
		"cone": return r * sqrt(1.25)
		"line": return Vector2(r, maxi(1, effect.width) * 0.5).length()
		MapEffect.EMANATION: return r + maxi(1, effect.anchor_size) * 0.5 * sqrt(2.0)
	return r


func _process(delta: float) -> void:
	_anim_t += delta
	var k := 1.0
	match effect.animation:
		"pulse": k = 0.78 + 0.22 * sin(_anim_t * 2.8)
		"flicker": k = 0.82 + 0.18 * sin(_anim_t * 12.0) * cos(_anim_t * 7.1)
		"swirl":
			k = 0.88 + 0.12 * sin(_anim_t * 1.5)
			_accent.rotation.y = _anim_t * 0.8
	_apply_colors(k)


func _apply_colors(k: float) -> void:
	if is_ghost:
		_fill_mat.albedo_color = Color(_color, 0.18)
		_edge_mat.albedo_color = Color(_color.lightened(0.55), 1.0)
		_accent_mat.albedo_color = Color(_color, 0.0)
		return
	var vis := 1.0 if effect.visible else HIDDEN_ALPHA
	_fill_mat.albedo_color = Color(_color, _opacity * k * vis)
	var edge_a := minf(1.0, _opacity + 0.45) * vis
	_edge_mat.albedo_color = Color(_color.lightened(0.35 if is_preview else 0.15), edge_a)
	_accent_mat.albedo_color = Color(_color.lightened(0.5), _opacity * 0.6 * (2.0 - k) * vis)


func _build() -> void:
	var e := effect
	var r := float(e.radius)
	# The node is rotated for cones and lines: their outline is built facing east.
	var outline := EffectShapes.outline_of(e, 1.0) if not e.is_directional() \
		else EffectShapes.outline(e.shape, e.radius, 0.0, 1.0, e.width)
	if e.shape == "circle" or e.shape not in MapEffect.SHAPES and e.shape != MapEffect.EMANATION:
		outline = PackedVector2Array()
		for i in SEGMENTS:
			var a := TAU * i / SEGMENTS
			outline.append(Vector2(cos(a), sin(a)) * r)
	_fill.mesh = _polygon_mesh(outline, FILL_Y)
	_edge.mesh = _outline_mesh(outline, EDGE_Y, 0.14 if is_ghost else 0.08, not e.visible or is_ghost)
	_accent.mesh = _accent_mesh(e.shape, r, e.width) if e.animation != "" else null
	var ring := PackedVector2Array()
	var br := bounding_radius() + 0.25
	for i in SEGMENTS:
		var a := TAU * i / SEGMENTS
		ring.append(Vector2(cos(a), sin(a)) * br)
	_select.mesh = _outline_mesh(ring, ACCENT_Y + 0.004, 0.07, false)


static func _polygon_mesh(pts: PackedVector2Array, y: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c := Vector2.ZERO
	for p in pts:
		c += p
	c /= maxf(1.0, pts.size())
	for i in pts.size():
		var a := pts[i]
		var b := pts[(i + 1) % pts.size()]
		st.set_normal(Vector3.UP)
		st.add_vertex(Vector3(c.x, y, c.y))
		st.set_normal(Vector3.UP)
		st.add_vertex(Vector3(a.x, y, a.y))
		st.set_normal(Vector3.UP)
		st.add_vertex(Vector3(b.x, y, b.y))
	return st.commit()


## A strip of width [param w] along the closed outline; dashed leaves every other piece out.
static func _outline_mesh(pts: PackedVector2Array, y: float, w: float, dashed: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var piece := 0
	for i in pts.size():
		var a := pts[i]
		var b := pts[(i + 1) % pts.size()]
		var seg := b - a
		var n_dash := maxi(1, ceili(seg.length() / 0.35)) if dashed else 1
		for d in n_dash:
			piece += 1
			if dashed and piece % 2 == 0:
				continue
			var p0 := a + seg * (float(d) / n_dash)
			var p1 := a + seg * (float(d + 1) / n_dash)
			var side := Vector2(-seg.y, seg.x).normalized() * (w * 0.5)
			_quad(st, p0 - side, p1 - side, p1 + side, p0 + side, y)
	return st.commit()


static func _quad(st: SurfaceTool, a: Vector2, b: Vector2, c: Vector2, d: Vector2, y: float) -> void:
	for p: Vector2 in [a, b, c, a, c, d]:
		st.set_normal(Vector3.UP)
		st.add_vertex(Vector3(p.x, y, p.y))


## Animated accent: three orbiting arcs for circles and emanations, an inner band for the other shapes.
static func _accent_mesh(shape: String, r: float, line_width: int = 1) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if shape == "circle" or shape not in MapEffect.SHAPES:
		var ar := r * 0.72
		for k in 3:
			var a0 := TAU * k / 3.0
			for i in 12:
				var a := a0 + i * (TAU / 3.0) * 0.55 / 12.0
				var b := a0 + (i + 1) * (TAU / 3.0) * 0.55 / 12.0
				var w := 0.09
				_quad(st, Vector2(cos(a), sin(a)) * (ar - w), Vector2(cos(b), sin(b)) * (ar - w),
					Vector2(cos(b), sin(b)) * (ar + w), Vector2(cos(a), sin(a)) * (ar + w), ACCENT_Y)
	else:
		var inner := PackedVector2Array()
		match shape:
			"cube":
				var h := r * 0.3
				inner = PackedVector2Array([Vector2(-h, -h), Vector2(h, -h), Vector2(h, h), Vector2(-h, h)])
			"cone":
				inner = PackedVector2Array([Vector2(r * 0.25, 0), Vector2(r * 0.85, -r * 0.3), Vector2(r * 0.85, r * 0.3)])
			"line":
				var w := 0.18 * maxi(1, line_width)
				inner = PackedVector2Array([Vector2(0.15, -w), Vector2(r - 0.15, -w), Vector2(r - 0.15, w), Vector2(0.15, w)])
		for i in inner.size():
			var a := inner[i]
			var b := inner[(i + 1) % inner.size()]
			var side := Vector2(-(b - a).y, (b - a).x).normalized() * 0.04
			_quad(st, a - side, b - side, b + side, a + side, ACCENT_Y)
	return st.commit()


static func _flat_material(priority: int) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.render_priority = priority
	return m


func _mesh_node(node_name: String, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.name = node_name
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(m)
	return m
