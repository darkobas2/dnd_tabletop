class_name EffectShapes
extends RefCounted

## Pixel outlines of MapEffect templates, shared by the effect items and the placement preview.
## Points are relative to the effect's center (circle/cube) or point of origin (cone/line).

const CIRCLE_SEGMENTS := 48
const CORNER_SEGMENTS := 12


## The outline of [param e] (line width and emanations included), in pixels at [param cell_px] per square.
static func outline_of(e: MapEffect, cell_px: float) -> PackedVector2Array:
	if e.shape == MapEffect.EMANATION:
		return emanation(e.radius, e.anchor_size, cell_px)
	return outline(e.shape, e.radius, e.rotation, cell_px, e.width)


## The creature's square grown by [param radius] squares on every side, with round corners.
static func emanation(radius: int, footprint: int, cell_px: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var h := maxi(1, footprint) * 0.5 * cell_px
	var r := float(radius) * cell_px
	for corner in 4:
		var c := Vector2(h if corner in [0, 3] else -h, h if corner in [0, 1] else -h)
		var a0 := corner * PI * 0.5
		for i in CORNER_SEGMENTS + 1:
			var a := a0 + PI * 0.5 * float(i) / CORNER_SEGMENTS
			pts.append(c + Vector2(cos(a), sin(a)) * r)
	return pts


static func outline(shape: String, radius: int, rotation_deg: float, cell_px: float, line_width: int = 1) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var r := float(radius) * cell_px
	match shape:
		"cube":
			var h := r * 0.5
			pts.append_array(PackedVector2Array([Vector2(-h, -h), Vector2(h, -h), Vector2(h, h), Vector2(-h, h)]))
		"cone":
			# 5e cone: its width at distance d equals d, with a flat far end.
			var dir := Vector2.from_angle(deg_to_rad(rotation_deg))
			var across := Vector2(-dir.y, dir.x) * (r * MapEffect.CONE_HALF_WIDTH_RATIO)
			pts.append_array(PackedVector2Array([Vector2.ZERO, dir * r + across, dir * r - across]))
		"line":
			var dir := Vector2.from_angle(deg_to_rad(rotation_deg))
			var across := Vector2(-dir.y, dir.x) * (cell_px * 0.5 * maxi(1, line_width))
			pts.append_array(PackedVector2Array([across, dir * r + across, dir * r - across, -across]))
		_:
			for i in CIRCLE_SEGMENTS:
				var a := TAU * float(i) / CIRCLE_SEGMENTS
				pts.append(Vector2(cos(a), sin(a)) * r)
	return pts


static func bounds(pts: PackedVector2Array) -> Rect2:
	if pts.is_empty():
		return Rect2()
	var rect := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		rect = rect.expand(p)
	return rect


static func centroid(pts: PackedVector2Array) -> Vector2:
	if pts.is_empty():
		return Vector2.ZERO
	var sum := Vector2.ZERO
	for p in pts:
		sum += p
	return sum / pts.size()


## Cells touched by [param e] on a cols x rows grid (5e: a square counts when its center is inside).
static func cells_of(e: MapEffect, geo: GridGeometry) -> Array[Vector2i]:
	return e.affected_cells(geo.cols, geo.rows)


## Creatures whose footprint has a cell inside [param e] (an emanation leaves out its own creature).
static func creatures_in(e: MapEffect, creatures: Array) -> Array[CreatureState]:
	var out: Array[CreatureState] = []
	for c: CreatureState in creatures:
		if e.shape == MapEffect.EMANATION and c.id == e.anchor_id:
			continue
		for cell in c.footprint_cells():
			if e.contains_cell(cell):
				out.append(c)
				break
	return out
