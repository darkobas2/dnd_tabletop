class_name MovementOverlay3D
extends Node3D

## Movement range while a standee is dragged (reachable cells, real path, distance badge; Shift =
## free move; before combat every move is free) and the ruler (distance between two cells with the table's diagonal rule).

const TILE_Y := 0.03
const PATH_Y := 0.04
const TILE_COLOR := Color(0.35, 0.95, 0.55, 0.38)
const START_COLOR := Color(0.25, 0.6, 1.0, 0.5)
const OK_COLOR := Color("#22c55e")
const BAD_COLOR := Color("#ef4444")
const RULER_COLOR := Color("#f5d34f")

var pathfinder: TabletopPathfinder = null
var footprint := 1
var start_cell := Vector2i.ZERO
var target_cell := Vector2i.ZERO
var speed_ft := 30
var free_move := false
## No fight yet: creatures go anywhere on the grid.
var setup := false
var is_active := false
var ruler_active := false
var diagonal_rule := TabletopPathfinder.DiagonalRule.FIVE_TEN_FIVE

var _tiles: MultiMeshInstance3D
var _start: MeshInstance3D
var _target: MeshInstance3D
var _target_mat: StandardMaterial3D
var _path: MeshInstance3D
var _path_mat: StandardMaterial3D
var _badge: Label3D
var _pointer := Vector2.ZERO # continuous cells under the dragged center


func _init() -> void:
	name = "MovementOverlay"
	_tiles = MultiMeshInstance3D.new()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var quad := PlaneMesh.new()
	quad.size = Vector2(0.94, 0.94)
	mm.mesh = quad
	_tiles.multimesh = mm
	_tiles.material_override = _flat(TILE_COLOR, 5)
	_tiles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_tiles)
	_start = MeshInstance3D.new()
	_start.mesh = PlaneMesh.new()
	_start.material_override = _flat(START_COLOR, 6)
	add_child(_start)
	_target_mat = _flat(Color(OK_COLOR, 0.3), 7)
	_target = MeshInstance3D.new()
	_target.mesh = PlaneMesh.new()
	_target.material_override = _target_mat
	add_child(_target)
	_path_mat = _flat(OK_COLOR, 8)
	_path = MeshInstance3D.new()
	_path.material_override = _path_mat
	add_child(_path)
	_badge = Label3D.new()
	_badge.fixed_size = true
	_badge.pixel_size = 0.0005
	_badge.font_size = 30
	_badge.outline_size = 9
	_badge.outline_modulate = Color(0.04, 0.05, 0.08, 0.95)
	_badge.no_depth_test = true
	_badge.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_badge.render_priority = 30
	add_child(_badge)
	_set_visible(false)


## Computes and shows the range of [param c] with [param pf] (from Session.make_pathfinder).
func show_range(c: CreatureState, pf: TabletopPathfinder, enc: EncounterState = null) -> void:
	hide_ruler()
	pathfinder = pf
	footprint = c.get_footprint()
	start_cell = c.position
	target_cell = c.position
	speed_ft = TurnEconomy.budget_for(enc, c) # what is left of its turn in a fight
	setup = enc != null and not enc.initiative.in_combat
	free_move = setup
	pf.compute(start_cell, speed_ft)
	var cover := {}
	for anchor: Vector2i in pf.get_reachable():
		for dy in footprint:
			for dx in footprint:
				cover[anchor + Vector2i(dx, dy)] = true
	var mm := _tiles.multimesh
	mm.instance_count = cover.size()
	var i := 0
	for cell: Vector2i in cover:
		mm.set_instance_transform(i, Transform3D(Basis(), Vector3(cell.x + 0.5, TILE_Y, cell.y + 0.5)))
		i += 1
	(_start.mesh as PlaneMesh).size = Vector2.ONE * (footprint - 0.06)
	_start.position = _footprint_center(start_cell, TILE_Y + 0.004)
	(_target.mesh as PlaneMesh).size = Vector2.ONE * (footprint - 0.06)
	is_active = true
	_pointer = Vector2(start_cell) + Vector2.ONE * footprint * 0.5
	_set_visible(true)
	_tiles.visible = not setup
	_refresh()


## The dragged footprint's center moved to [param center_cells]; [param p_free] = Shift held.
func update_target(center_cells: Vector2, p_free: bool) -> void:
	if not is_active:
		return
	_pointer = center_cells
	free_move = p_free or setup
	_tiles.visible = not free_move
	target_cell = Vector2i((center_cells - Vector2.ONE * footprint * 0.5).round())
	_refresh()


## Where a drop on [param target] lands: the target when the move may end there, else the
## nearest reachable anchor; free move only clamps the footprint onto the grid.
func get_drop_cell(target: Vector2i, p_free: bool) -> Vector2i:
	if pathfinder == null:
		return start_cell
	if p_free or setup:
		return Vector2i(clampi(target.x, 0, maxi(0, pathfinder.cols - footprint)),
			clampi(target.y, 0, maxi(0, pathfinder.rows - footprint)))
	return pathfinder.nearest_reachable(target)


func can_end_at(cell: Vector2i, p_free: bool) -> bool:
	if pathfinder == null:
		return false
	return p_free or setup or pathfinder.can_end_at(cell)


func hide_range() -> void:
	is_active = false
	pathfinder = null
	_tiles.multimesh.instance_count = 0
	_set_visible(false)


func show_ruler(start: Vector2i) -> void:
	hide_range()
	ruler_active = true
	start_cell = start
	target_cell = start
	(_start.mesh as PlaneMesh).size = Vector2.ONE * 0.94
	_start.position = _footprint_center(start, TILE_Y + 0.004)
	(_target.mesh as PlaneMesh).size = Vector2.ONE * 0.94
	_path_mat.albedo_color = RULER_COLOR
	_target_mat.albedo_color = Color(RULER_COLOR, 0.35)
	_set_visible(true)
	update_ruler(start)


func update_ruler(cell: Vector2i) -> void:
	if not ruler_active:
		return
	target_cell = cell
	_target.position = _footprint_center(cell, TILE_Y + 0.006)
	var a := _footprint_center(start_cell, PATH_Y)
	var b := _footprint_center(cell, PATH_Y)
	_path.mesh = _ribbon(PackedVector3Array([a, b]), 0.1, false)
	var ft := TabletopPathfinder.distance_ft(start_cell, cell, diagonal_rule)
	_badge.text = "%d ft" % ft
	_badge.position = b + Vector3(0.0, 0.55, 0.0)


func hide_ruler() -> void:
	ruler_active = false
	_set_visible(false)


func _refresh() -> void:
	var pf := pathfinder
	if pf == null:
		return
	var cost := pf.cost_to(target_cell)
	var can_end := pf.can_end_at(target_cell)
	var ok := free_move or can_end
	var col := OK_COLOR if ok else BAD_COLOR
	_path_mat.albedo_color = col
	_target_mat.albedo_color = Color(col, 0.3)
	_target.position = _footprint_center(target_cell, TILE_Y + 0.006)
	var pts := PackedVector3Array()
	var drag := Vector3(_pointer.x, PATH_Y, _pointer.y)
	if free_move or cost < 0:
		pts = PackedVector3Array([_footprint_center(start_cell, PATH_Y), drag])
		_path.mesh = _ribbon(pts, 0.08, true)
	else:
		for cell in pf.path_to(target_cell):
			pts.append(_footprint_center(cell, PATH_Y))
		var mesh := _ribbon(pts, 0.12, false)
		var tail := PackedVector3Array([pts[pts.size() - 1] if not pts.is_empty() else drag, drag])
		_path.mesh = _ribbon(tail, 0.06, true, mesh)
	var text := ""
	if free_move:
		text = "%s (%d ft)" % ["Before combat: anywhere" if setup else "Free move",
			TabletopPathfinder.distance_ft(start_cell, target_cell, diagonal_rule)]
	elif cost >= 0 and can_end:
		text = "%d ft / %d ft" % [cost, speed_ft]
	elif cost >= 0:
		text = "Occupied (%d ft)" % cost
	else:
		text = "Out of range (%d ft)" % TabletopPathfinder.distance_ft(start_cell, target_cell, diagonal_rule)
	_badge.text = text
	_badge.position = drag + Vector3(footprint * 0.5 + 0.35, 0.6, 0.0)


func _footprint_center(cell: Vector2i, y: float) -> Vector3:
	return Vector3(cell.x + footprint * 0.5, y, cell.y + footprint * 0.5)


func _set_visible(on: bool) -> void:
	_tiles.visible = on
	_start.visible = on
	_target.visible = on
	_path.visible = on
	_badge.visible = on
	if not on:
		_path.mesh = null


## Flat ribbon along [param pts] (appended to [param into] when given); dashed for guesses.
static func _ribbon(pts: PackedVector3Array, width: float, dashed: bool, into: ArrayMesh = null) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var added := 0
	for i in range(1, pts.size()):
		var a := pts[i - 1]
		var b := pts[i]
		var seg := b - a
		if seg.length() < 0.001:
			continue
		var n := maxi(1, ceili(seg.length() / 0.3)) if dashed else 1
		for d in n:
			if dashed and d % 2 == 1:
				continue
			var p0 := a + seg * (float(d) / n)
			var p1 := a + seg * (float(d + 1) / n)
			var side := Vector3(-seg.z, 0.0, seg.x).normalized() * (width * 0.5)
			for p: Vector3 in [p0 - side, p1 - side, p1 + side, p0 - side, p1 + side, p0 + side]:
				st.set_normal(Vector3.UP)
				st.add_vertex(p)
			added += 1
	if added == 0:
		return into
	return st.commit(into)


static func _flat(color: Color, priority: int) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_color = color
	m.render_priority = priority
	return m
