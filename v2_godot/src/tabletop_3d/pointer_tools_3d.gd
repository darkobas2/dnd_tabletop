class_name PointerTools3D
extends RefCounted

## Pointer state machine of the 3D table: what a press, drag, release, hover and wheel do in
## each tool (select / walls / ruler / place_effect / target). Fed by the controller, drives its view
## nodes and the encounter.

const DRAG_THRESHOLD_PX := 6.0
const WHEEL_ZOOM := 1.12

var press_button: MouseButton = MOUSE_BUTTON_NONE
var press_pos := Vector2.ZERO
var press_kind: StringName = &""
var drag_active := false
var dragged_standee: StandeeMiniature = null
var dragged_effect: AreaEffect3D = null
var stroke_cells: Array[Vector2i] = []
var stroke_erase := false
## "Measure from here": the ruler's end follows the pointer until a click.
var ruler_follow := false

var _c: Tabletop3DController
var _grab_offset := Vector3.ZERO
var _pan_anchor := Vector3.ZERO


func _init(controller: Tabletop3DController) -> void:
	_c = controller


## True while a button is held (motion and release belong to this interaction).
func is_active() -> bool:
	return press_button != MOUSE_BUTTON_NONE


func wheel(step: int) -> void:
	if _c.tool == &"place_effect" and _c.placer.active:
		_c.placer.wheel(step)
	else:
		_c.rig.zoom_by(WHEEL_ZOOM if step > 0 else 1.0 / WHEEL_ZOOM)


func hover(screen: Vector2, shift: bool) -> void:
	var g: Variant = _c.rig.ground_at(screen)
	match _c.tool:
		&"place_effect":
			if g != null:
				_c.placer.update_pointer(_cells_of(g), shift)
		&"walls", &"cover", &"ruler":
			var cell := Board3D.cell_of(g) if g != null else Tabletop3DController.NO_CELL
			_c.hover_cell.visible = g != null and _c.cell_in_bounds(cell)
			if _c.hover_cell.visible:
				_c.hover_cell.position = Vector3(cell.x + 0.5, _c.hover_cell.position.y, cell.y + 0.5)
			if ruler_follow and g != null and _c.overlay.ruler_active:
				_c.overlay.update_ruler(cell)
		&"target":
			var st := _c.pick_standee(screen)
			_c.set_hovered_standee(st)
			_c.hud.targeting.hover(screen, st.creature if st != null else null)
		_:
			_c.set_hovered_standee(_c.pick_standee(screen))


## Starts a measurement at [param cell] whose end follows the pointer (map menu "Measure from here").
func start_ruler_at(cell: Vector2i) -> void:
	_c.overlay.show_ruler(cell)
	ruler_follow = true


func pressed(button: MouseButton, screen: Vector2, shift: bool) -> void:
	press_button = button
	press_pos = screen
	press_kind = &""
	drag_active = false
	var g: Variant = _c.rig.ground_at(screen)
	if button == MOUSE_BUTTON_MIDDLE:
		press_kind = &"orbit"
		return
	match _c.tool:
		&"place_effect":
			if g != null:
				_c.placer.update_pointer(_cells_of(g), shift)
			if button == MOUSE_BUTTON_LEFT:
				_c.placer.click()
				if not _c.placer.active:
					_c.set_tool(&"select")
			else:
				_c.set_tool(&"select")
		&"walls", &"cover":
			if g != null:
				press_kind = &"stroke"
				_begin_stroke(Board3D.cell_of(g), button == MOUSE_BUTTON_RIGHT)
		&"ruler":
			if button == MOUSE_BUTTON_LEFT and g != null:
				if ruler_follow:
					ruler_follow = false # the click fixes the followed measurement
				else:
					press_kind = &"ruler"
					_c.overlay.show_ruler(Board3D.cell_of(g))
			elif button == MOUSE_BUTTON_RIGHT:
				press_kind = &"rmb"
		&"target":
			if button == MOUSE_BUTTON_RIGHT:
				_c.set_tool(&"select")
				return
			var st := _c.pick_standee(screen)
			if (st == null or not _c.hud.targeting.pick(st.creature)) and g != null:
				press_kind = &"pan" # the map still pans while aiming
				_pan_anchor = g
		_:
			_press_select(button, screen, g)


func _press_select(button: MouseButton, screen: Vector2, g: Variant) -> void:
	if button == MOUSE_BUTTON_RIGHT:
		press_kind = &"rmb"
		return
	_c.get_viewport().gui_release_focus() # hotkeys work again after typing in the dock
	var st := _c.pick_standee(screen)
	if st != null:
		_c.select_creature(st.creature.id)
		press_kind = &"standee"
		dragged_standee = st
		_grab_offset = st.position - (g as Vector3) if g != null else Vector3.ZERO
		_grab_offset.y = 0.0
		return
	var item := _c.pick_effect(g)
	if item != null:
		_c.select_effect(item.effect.id)
		_c.select_creature("")
		press_kind = &"effect"
		dragged_effect = item
		_grab_offset = item.position - (g as Vector3)
		_grab_offset.y = 0.0
		return
	_c.select_creature("")
	_c.select_effect("")
	if g != null:
		press_kind = &"pan"
		_pan_anchor = g


func moved(screen: Vector2, relative: Vector2, shift: bool) -> void:
	if not drag_active:
		if screen.distance_to(press_pos) < DRAG_THRESHOLD_PX:
			return
		drag_active = true
		_start_drag()
	var g: Variant = _c.rig.ground_at(screen)
	if _c.tool == &"place_effect" and g != null:
		_c.placer.update_pointer(_cells_of(g), shift) # aiming continues while the button is held
	match press_kind:
		&"standee":
			if g != null:
				_drag_standee(g, shift)
		&"effect":
			if g != null:
				var p: Vector3 = (g as Vector3) + _grab_offset
				dragged_effect.position = Vector3(p.x, 0.0, p.z)
		&"pan":
			if g != null:
				_c.rig.pan_to(_pan_anchor, g)
		&"orbit", &"rmb":
			_c.rig.orbit(relative.x, relative.y)
		&"stroke":
			if g != null:
				_extend_stroke(Board3D.cell_of(g))
		&"ruler":
			if g != null:
				_c.overlay.update_ruler(Board3D.cell_of(g))


func _start_drag() -> void:
	match press_kind:
		&"standee":
			var st := dragged_standee
			st.play_pickup()
			var pf := Session.make_pathfinder(st.creature.id)
			if pf != null:
				_c.overlay.show_range(st.creature, pf, _c.encounter)
			var ind := _c.drop_indicator
			(ind.mesh as PlaneMesh).size = Vector2.ONE * (st.footprint - 0.04)
			ind.position = st.cell_center() + Vector3(0.0, ind.position.y, 0.0)
			ind.visible = true
		&"effect":
			dragged_effect.set_selected(true)


## The dragged standee follows the ground point (kept on the board); the range overlay and the
## drop indicator show where it would land.
func _drag_standee(g: Vector3, shift: bool) -> void:
	var st := dragged_standee
	var p := g + _grab_offset
	var half := st.footprint * 0.5
	var size := _c.board.board_size
	var center := Vector2(clampf(p.x, half, maxf(half, size.x - half)), clampf(p.z, half, maxf(half, size.y - half)))
	st.set_drag_position(center)
	_c.overlay.update_target(center, shift)
	var anchor := _c.overlay.target_cell
	var ind := _c.drop_indicator
	ind.position = Vector3(anchor.x + half, ind.position.y, anchor.y + half)
	var ok := _c.overlay.can_end_at(anchor, shift)
	(ind.material_override as StandardMaterial3D).albedo_color = Color(0.3, 0.9, 0.4, 0.45) if ok else Color(1.0, 0.3, 0.25, 0.45)


func released(screen: Vector2, shift: bool) -> void:
	if drag_active and press_kind in [&"standee", &"effect"] and _c.rig.ground_at(screen) == null:
		cancel() # released off the board (above the horizon): the move is off
		return
	var kind := press_kind
	var active := drag_active
	var st := dragged_standee
	var item := dragged_effect
	_end()
	match kind:
		&"standee":
			if active:
				_drop_standee(st, shift)
		&"effect":
			if active:
				_c.move_effect_to(item, Vector2(item.position.x, item.position.z))
		&"rmb":
			if not active:
				_c.open_context_menu(screen)
		&"stroke":
			_end_stroke()


## Drop: inside the movement range (or anywhere on the grid with Shift = DM free move); a drop
## out of range lands on the nearest reachable cell. The standee always lands on the model cell.
func _drop_standee(st: StandeeMiniature, shift: bool) -> void:
	var c := st.creature
	var half := st.footprint * 0.5
	var anchor := Vector2i((Vector2(st.position.x, st.position.z) - Vector2(half, half)).round())
	var cell := _c.overlay.get_drop_cell(anchor, shift)
	_c.overlay.hide_range()
	_c.drop_indicator.visible = false
	st.is_dragging = false
	var from := c.position
	if cell != from and TokenDisplay.animated():
		# it walks there from where it stood, rather than appearing under the cursor
		var start := Vector2(from) + Vector2(half, half)
		st.position = Vector3(start.x, StandeeMiniature.ground_y(start.x, start.y), start.y)
	if _c.encounter.move_creature(c.id, cell, &"free" if shift else &"dm") and cell != from:
		_c.encounter.set_facing(c.id, CreatureState.facing_toward(Vector2(cell - from)))
	st.place_on(c.position, true)


## Ends the interaction without applying it (Esc, right-click while dragging, tool change).
func cancel() -> void:
	var kind := press_kind
	var st := dragged_standee
	var item := dragged_effect
	ruler_follow = false
	_end()
	match kind:
		&"standee":
			_c.overlay.hide_range()
			_c.drop_indicator.visible = false
			if st != null and is_instance_valid(st):
				st.place_on(st.creature.position, true)
		&"effect":
			if item != null and is_instance_valid(item):
				item.refresh()
		&"stroke":
			stroke_cells = []
			_c.walls.clear_stroke()
			_c.cover.clear_stroke()


func _end() -> void:
	press_button = MOUSE_BUTTON_NONE
	press_kind = &""
	drag_active = false
	dragged_standee = null
	dragged_effect = null


func _begin_stroke(cell: Vector2i, erase_button: bool) -> void:
	var has := _c.encounter.is_hidden(cell) if _c.tool == &"cover" else _c.encounter.has_wall(cell)
	stroke_erase = erase_button or has
	stroke_cells = []
	if _c.cell_in_bounds(cell):
		stroke_cells.append(cell)
	_show_stroke()


func _extend_stroke(cell: Vector2i) -> void:
	var last: Vector2i = stroke_cells[stroke_cells.size() - 1] if not stroke_cells.is_empty() else cell
	if not stroke_cells.is_empty() and cell == last:
		return
	for c in _line_cells(last, cell):
		if _c.cell_in_bounds(c) and not stroke_cells.has(c):
			stroke_cells.append(c)
	_show_stroke()


func _show_stroke() -> void:
	if _c.tool == &"cover":
		_c.cover.show_stroke(stroke_cells, stroke_erase)
	else:
		_c.walls.show_stroke(stroke_cells, stroke_erase, _c.encounter.walls)


## One paint_walls (or paint_hidden) call per stroke: one walls_changed (hidden_changed).
func _end_stroke() -> void:
	if not stroke_cells.is_empty():
		if _c.tool == &"cover":
			_c.encounter.paint_hidden(stroke_cells, not stroke_erase)
		else:
			_c.encounter.paint_walls(stroke_cells, not stroke_erase)
	stroke_cells = []
	_c.walls.clear_stroke()
	_c.cover.clear_stroke()


## Cells on the straight line from [param a] to [param b] (fast strokes leave no gaps).
static func _line_cells(a: Vector2i, b: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var n := maxi(absi(b.x - a.x), absi(b.y - a.y))
	for i in range(0, n + 1):
		var t := float(i) / maxf(1.0, n)
		out.append(Vector2i(roundi(lerpf(a.x, b.x, t)), roundi(lerpf(a.y, b.y, t))))
	return out


static func _cells_of(ground: Variant) -> Vector2:
	return Vector2((ground as Vector3).x, (ground as Vector3).z)
