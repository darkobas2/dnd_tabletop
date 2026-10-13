class_name Missile3D
extends Node3D

## An arrow or a spell bolt flying from attacker to target on a shallow arc, then gone.

const SPEED := 9.0
const MIN_TIME := 0.18
const MAX_TIME := 0.6

var _from := Vector3.ZERO
var _to := Vector3.ZERO
var _arc := 0.0


## Adds a [param kind] ("arrow" / "bolt") missile under [param parent]; returns its flight time.
static func launch(parent: Node, kind: String, from: Vector3, to: Vector3) -> float:
	var m := Missile3D.new()
	m.name = "Missile"
	m._from = from
	m._to = to
	m._arc = 0.0 if kind == "bolt" else clampf(from.distance_to(to) * 0.08, 0.05, 0.8)
	m._build(kind)
	parent.add_child(m)
	var t := clampf(from.distance_to(to) / SPEED, MIN_TIME, MAX_TIME)
	m._fly(0.0)
	var tw := m.create_tween()
	tw.tween_method(m._fly, 0.0, 1.0, t)
	tw.tween_callback(m.queue_free)
	return t


func _build(kind: String) -> void:
	var mi := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	if kind == "bolt":
		var sphere := SphereMesh.new()
		sphere.radius = 0.09
		sphere.height = 0.18
		mi.mesh = sphere
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(1.0, 0.7, 0.3)
		mat.emission_enabled = true
		mat.emission = Color(1.0, 0.55, 0.15)
		mat.emission_energy_multiplier = 3.0
		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.6, 0.25)
		light.light_energy = 1.5
		light.omni_range = 1.5
		add_child(light)
	else:
		var shaft := CylinderMesh.new()
		shaft.top_radius = 0.012
		shaft.bottom_radius = 0.012
		shaft.height = 0.5
		mi.mesh = shaft
		mi.rotation_degrees.x = 90.0 # along -Z, the way look_at points
		mat.albedo_color = Color(0.45, 0.3, 0.15)
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _point(t: float) -> Vector3:
	return _from.lerp(_to, t) + Vector3(0, _arc * 4.0 * t * (1.0 - t), 0)


func _fly(t: float) -> void:
	var p := _point(t)
	var ahead := _point(minf(1.0, t + 0.02))
	global_position = p
	if ahead.distance_to(p) > 0.001:
		look_at(ahead, Vector3.UP if absf((ahead - p).normalized().y) < 0.99 else Vector3.RIGHT)
