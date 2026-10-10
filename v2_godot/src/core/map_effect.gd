class_name MapEffect
extends RefCounted

## An area effect / spell template (lossless port of V1's MapEffect); change live ones through EncounterState.update_effect().
## V2 adds a line width, the emanation shape (an area around a creature that moves with it; written as a circle with an
## "emanation" key, so V1 draws a circle and drops the rest on its next save) and spell details ("spell").

const V1_KEYS: PackedStringArray = ["id", "name", "shape", "position", "radius", "color",
	"opacity", "animation", "rotation", "visible"]
const SHAPES: PackedStringArray = ["circle", "cone", "line", "cube"]
const EMANATION := "emanation"
## V2 keys read into members (every other unknown key stays in extra).
const WIDTH_KEY := "width"
const EMANATION_KEY := "emanation"
const SPELL_KEY := "spell"
const ANIMATIONS: PackedStringArray = ["pulse", "flicker", "swirl"]
## tan(half-angle) of a 5e cone: its width equals its distance from the origin.
const CONE_HALF_WIDTH_RATIO := 0.5
const _EPS := 1e-4

var id: String = ""
var name: String = "Effect"
var shape: String = "circle"
## [gx, gy] in cells (floats allowed); the center is position + (0.5, 0.5) like V1, so x.5 puts it on an intersection.
var position: Vector2 = Vector2.ZERO
## Squares: circle radius, cube side, cone/line length (V1).
var radius: int = 4
var color: String = "#ff4500"
var opacity: float = 0.35
## "" = none (JSON null like V1); "pulse", "flicker", "swirl".
var animation: String = ""
## Degrees, 0 = east, clockwise on screen; cones and lines only.
var rotation: float = 0.0
var visible: bool = true
## Lines: squares across (V1 lines are 1).
var width: int = 1
## Emanations: the creature the area surrounds and its footprint (squares per side).
var anchor_id: String = ""
var anchor_size: int = 1
## Unknown keys from the file, re-emitted on save.
var extra: Dictionary = {}


func _init() -> void:
	id = CreatureState.generate_uuid()


## [param center] in continuous cell coordinates (see snapped_center()).
static func create(p_name: String, p_shape: String, center: Vector2, p_radius: int,
		p_color: String = "#ff4500", p_opacity: float = 0.35, p_animation: String = "",
		p_rotation: float = 0.0) -> MapEffect:
	var e := MapEffect.new()
	e.name = p_name
	e.shape = p_shape.to_lower()
	e.radius = maxi(1, p_radius)
	e.color = p_color
	e.opacity = p_opacity
	e.animation = _anim(p_animation)
	e.rotation = p_rotation
	e.set_center(center)
	return e


## Null-safe: bad values fall back to V1 defaults, "none"/null animation -> "", float noise from early
## V2 saves (e.g. 2.99999976) is snapped to the nearest half cell.
static func from_dict(d: Dictionary) -> MapEffect:
	var e := MapEffect.new()
	var raw_id: Variant = d.get("id")
	if raw_id != null and str(raw_id) != "":
		e.id = Coerce.to_str(raw_id, e.id)
	e._read_fields(d)
	e._read_v2(d)
	for k: Variant in d:
		if not V1_KEYS.has(str(k)) and not str(k) in [WIDTH_KEY, EMANATION_KEY]:
			e.extra[str(k)] = Coerce.deep_copy(d[k])
	return e


## V1 key order; integral positions as ints, animation null when none. An emanation is written as V1's circle.
func to_dict() -> Dictionary:
	var d := {}
	d["id"] = id
	d["name"] = name
	d["shape"] = "circle" if shape == EMANATION else shape
	d["position"] = [_num_out(position.x), _num_out(position.y)]
	d["radius"] = radius
	d["color"] = color
	d["opacity"] = opacity
	if animation == "":
		d["animation"] = null
	else:
		d["animation"] = animation
	d["rotation"] = rotation
	d["visible"] = visible
	if width != 1:
		d[WIDTH_KEY] = width
	if shape == EMANATION:
		d[EMANATION_KEY] = {"creature": anchor_id, "footprint": anchor_size}
	for k: String in extra:
		if not d.has(k):
			d[k] = Coerce.deep_copy(extra[k])
	return d


func duplicate_effect() -> MapEffect:
	return MapEffect.from_dict(to_dict())


## "id" is ignored, unknown keys go to [member extra] (null removes). Returns the keys whose value changed.
func apply_fields(fields: Dictionary) -> PackedStringArray:
	var before := to_dict()
	var known := {}
	for k: Variant in fields:
		var key := str(k)
		if key == "id":
			continue
		if V1_KEYS.has(key) or key in [WIDTH_KEY, EMANATION_KEY]:
			known[key] = fields[k]
		elif fields[k] == null:
			extra.erase(key)
		else:
			extra[key] = Coerce.deep_copy(fields[k])
	_read_fields(known, true)
	_read_v2(known, true)
	var after := to_dict()
	var out := PackedStringArray()
	for k: String in after:
		if not before.has(k) or str(before[k]) != str(after[k]):
			out.append(k)
	for k: String in before:
		if not after.has(k):
			out.append(k)
	return out


func get_center() -> Vector2:
	return position + Vector2(0.5, 0.5)


func set_center(center: Vector2) -> void:
	position = center - Vector2(0.5, 0.5)


## Screen space, y down.
func direction() -> Vector2:
	return Vector2.from_angle(deg_to_rad(rotation))


## The spell details of a cast or placed spell ({} for other effects).
func spell() -> Dictionary:
	var s: Variant = extra.get(SPELL_KEY)
	return s if typeof(s) == TYPE_DICTIONARY else {}


func is_directional() -> bool:
	return shape in ["cone", "line"]


## An emanation around [param creature] (its footprint center, moving with it).
func anchor_to(creature: CreatureState) -> void:
	shape = EMANATION
	anchor_id = creature.id
	anchor_size = creature.get_footprint()
	set_center(Vector2(creature.position) + Vector2.ONE * (anchor_size * 0.5))


## 5e template rule: a square is affected when its center is inside the area.
func contains_cell(cell: Vector2i) -> bool:
	return contains_point(Vector2(cell) + Vector2(0.5, 0.5))


## [param p] in continuous cell coordinates.
func contains_point(p: Vector2) -> bool:
	var d := p - get_center()
	match shape:
		"cube":
			# Half-open per axis, so a cube of side N covers N x N cells whatever its center parity.
			var half := radius * 0.5
			return d.x >= -half - _EPS and d.x < half - _EPS and d.y >= -half - _EPS and d.y < half - _EPS
		"cone":
			# 5e cone: 53.13 degrees wide (width = distance), origin excluded.
			var a := direction()
			var along := d.dot(a)
			if along <= _EPS or along > radius + _EPS:
				return false
			return absf(a.cross(d)) <= along * CONE_HALF_WIDTH_RATIO + _EPS
		"line":
			var a := direction()
			var along := d.dot(a)
			if along <= _EPS or along > radius + _EPS:
				return false
			# Half-open width (-w/2, w/2] so a line along a grid line covers exactly w rows.
			var across := a.cross(d)
			var half_w := maxi(1, width) * 0.5
			return across > -half_w + _EPS and across <= half_w + _EPS
		EMANATION:
			# 5e emanation: within the distance of any point of the creature's space.
			var half_s := maxi(1, anchor_size) * 0.5
			var q := Vector2(maxf(absf(d.x) - half_s, 0.0), maxf(absf(d.y) - half_s, 0.0))
			return q.length() <= radius + _EPS
	return d.length() <= radius + _EPS


## Row-major.
func affected_cells(cols: int, rows: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var c := get_center()
	# A cone's far corners lie at radius * sqrt(1.25) from the origin; the other shapes stay within r (plus their
	# own half width or the creature's half footprint).
	var reach := float(radius) * (1.12 if shape == "cone" else 1.0) + 1.0
	if shape == "line":
		reach = maxf(reach, maxi(1, width) * 0.5 + 1.0)
	elif shape == EMANATION:
		reach += maxi(1, anchor_size) * 0.5
	var x0 := maxi(0, floori(c.x - reach))
	var x1 := mini(cols - 1, ceili(c.x + reach))
	var y0 := maxi(0, floori(c.y - reach))
	var y1 := mini(rows - 1, ceili(c.y + reach))
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var cell := Vector2i(x, y)
			if contains_cell(cell):
				out.append(cell)
	return out


## Placement snap: odd-sided cubes to cell centers; circles, even cubes, cones and lines to grid
## intersections (DMG: spheres and cones originate on intersections).
static func snapped_center(p_shape: String, p_radius: int, center: Vector2) -> Vector2:
	if p_shape == "cube" and posmod(p_radius, 2) == 1:
		return (center - Vector2(0.5, 0.5)).round() + Vector2(0.5, 0.5)
	if p_shape == EMANATION:
		return center
	return center.round()


func _read_fields(d: Dictionary, only_present: bool = false) -> void:
	if not only_present or d.has("name"):
		name = Coerce.to_str(d.get("name"), "Effect")
	if not only_present or d.has("shape"):
		shape = Coerce.to_str(d.get("shape"), "circle").strip_edges().to_lower()
		if shape == "":
			shape = "circle"
	if not only_present or d.has("position"):
		position = _read_position(d.get("position"))
	if not only_present or d.has("radius"):
		radius = maxi(1, Coerce.to_int(d.get("radius"), 4))
	if not only_present or d.has("color"):
		color = Coerce.to_str(d.get("color"), "#ff4500")
	if not only_present or d.has("opacity"):
		opacity = Coerce.to_float(d.get("opacity"), 0.35)
	if not only_present or d.has("animation"):
		animation = _anim(d.get("animation"))
	if not only_present or d.has("rotation"):
		rotation = Coerce.to_float(d.get("rotation"), 0.0)
	if not only_present or d.has("visible"):
		visible = Coerce.to_bool(d.get("visible"), true)


## The V2 keys: "width" (lines) and "emanation" ({creature, footprint}; null makes it a circle again).
func _read_v2(d: Dictionary, only_present: bool = false) -> void:
	if not only_present or d.has(WIDTH_KEY):
		width = clampi(Coerce.to_int(d.get(WIDTH_KEY), 1), 1, 40)
	if not only_present or d.has(EMANATION_KEY):
		var em: Variant = d.get(EMANATION_KEY)
		if typeof(em) == TYPE_DICTIONARY:
			shape = EMANATION
			anchor_id = Coerce.to_str((em as Dictionary).get("creature"), "")
			anchor_size = clampi(Coerce.to_int((em as Dictionary).get("footprint"), 1), 1, 4)
		elif shape == EMANATION:
			shape = "circle"
			anchor_id = ""
			anchor_size = 1


static func _read_position(v: Variant) -> Vector2:
	if typeof(v) == TYPE_VECTOR2:
		return v
	if typeof(v) == TYPE_VECTOR2I:
		return Vector2(v as Vector2i)
	if typeof(v) in [TYPE_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY,
			TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY] and v.size() >= 2:
		var x: Variant = Coerce.to_num(v[0])
		var y: Variant = Coerce.to_num(v[1])
		if typeof(x) == TYPE_FLOAT and typeof(y) == TYPE_FLOAT:
			return Vector2(_snap_noise(x), _snap_noise(y))
	return Vector2.ZERO


## Float32 noise from early V2 saves.
static func _snap_noise(f: float) -> float:
	var half := roundf(f * 2.0) / 2.0
	return half if absf(f - half) < 0.001 else f


static func _num_out(f: float) -> Variant:
	if f == floorf(f) and absf(f) < 1e9:
		return int(f)
	return f


static func _anim(v: Variant) -> String:
	if typeof(v) != TYPE_STRING and typeof(v) != TYPE_STRING_NAME:
		return ""
	var s := str(v).strip_edges()
	if s == "" or s.to_lower() == "none":
		return ""
	return s
