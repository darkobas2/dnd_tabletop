class_name FireLights3D
extends Node3D

## Warm flickering lights over the map's fires on the 3D table (the living-map analysis' hotspots, as the 2D living
## map lights them): the figures and walls next to a torch or a hearth pick up its glow.

const MAX_LIGHTS := 10
## Hotspots weaker than this (or than 10% of the strongest) are small orange details, not fires.
const MIN_WEIGHT := 4.0
const HEIGHT := 0.7
const COLOR := Color(1.0, 0.62, 0.32)

var _lights: Array[OmniLight3D] = []
var _base: PackedFloat32Array = []
var _t := 0.0


## [param hotspots] in map pixels; [param geo] turns them into cells.
func build(hotspots: Array, geo: GridGeometry) -> void:
	for l in _lights:
		l.queue_free()
	_lights.clear()
	_base.clear()
	if geo == null or hotspots.is_empty() or geo.cell_px <= 0.0:
		set_process(false)
		return
	var min_w := maxf(MIN_WEIGHT, float(hotspots[0].get("weight", 0.0)) * 0.1)
	for h: Dictionary in hotspots.slice(0, MAX_LIGHTS):
		var w := float(h.get("weight", 0.0))
		if w < min_w:
			break
		var cell := ((h["pos"] as Vector2) - geo.origin) / geo.cell_px
		var l := OmniLight3D.new()
		l.position = Vector3(cell.x, HEIGHT, cell.y)
		l.light_color = COLOR
		l.omni_range = 2.5 + float(h.get("radius", 0.0)) / geo.cell_px * 1.5
		l.omni_attenuation = 1.6
		l.shadow_enabled = false
		var e := clampf(0.6 + w * 0.03, 0.6, 2.2)
		l.light_energy = e
		add_child(l)
		_lights.append(l)
		_base.append(e)
	set_process(not _lights.is_empty())


func count() -> int:
	return _lights.size()


func _process(delta: float) -> void:
	_t += delta
	for i in _lights.size():
		var f := 0.85 + 0.1 * sin(_t * 9.0 + i * 2.3) + 0.05 * sin(_t * 23.0 + i * 5.1)
		_lights[i].light_energy = _base[i] * f
