class_name TabletopTools
extends RefCounted

## Pointer tool state machine of the 2D tabletop (select / walls / ruler / place_effect / calibrate / target):
## handle() takes the presses the HUD left over, handle_gesture() the motion and release of a running gesture.

const NO_CELL := Vector2i(-1, -1)
const AIM_SNAP_DEG := 15.0
const ZOOM_STEP := 1.15

var ctl: TabletopController
var tool: StringName = &"select"
## &"" (idle), &"token", &"effect", &"pan", &"wall" (a stroke of the walls or the cover tool), &"ruler", &"measure" (the
## calibrate tool's rectangle).
var gesture: StringName = &""
var drag_token: TokenItem = null
var drag_effect: AreaEffectItem = null
var placing: bool = false
var place_effect: MapEffect = null
var place_aiming: bool = false
## "Measure from here": the ruler's end follows the mouse until a click fixes it.
var ruler_follow: bool = false

var _drag_offset: Vector2 = Vector2.ZERO
var _drag_moved: bool = false
var _pan_button: MouseButton = MOUSE_BUTTON_LEFT
var _stroke: Dictionary = {}
var _stroke_on: bool = true
var _stroke_button: MouseButton = MOUSE_BUTTON_LEFT
var _stroke_last: Vector2i = NO_CELL
## The cover tool with Shift: the stroke is the rectangle from its first cell.
var _stroke_rect: bool = false
var _stroke_first: Vector2i = NO_CELL
var _measure_start: Vector2 = Vector2.ZERO


func _init(controller: TabletopController) -> void:
	ctl = controller


## Switches to &"select", &"walls", &"cover", &"ruler" or &"calibrate" (placement starts through begin_place()).
func set_tool(t: StringName) -> void:
	if t == &"place_effect":
		return
	if gesture != &"":
		cancel_gesture()
	if placing:
		_end_place(false)
	if tool == &"calibrate" and t != &"calibrate":
		ctl.calibration_overlay.clear()
		ctl.hud.close_calibration()
	if tool == &"target" and t != &"target":
		ctl.hud.targeting.end()
	tool = t
	ctl.wall_layer.set_painting(t == &"walls")
	ctl.hidden_layer.set_painting(t == &"cover")
	if t != &"ruler":
		_clear_ruler()
	if t == &"calibrate":
		ctl.calibration_overlay.clear()
		ctl.calibration_overlay.is_active = true
		ctl.calibration_overlay.set_counts(ctl.hud.calibration_panel.counts())
		ctl.hud.open_calibration()
	ctl.hud.set_active_tool(t)


## Esc: cancels the running gesture, then the placement, then a shown measurement, then leaves
## the tool. False when there was nothing to cancel.
func cancel() -> bool:
	if gesture != &"":
		cancel_gesture()
		return true
	if placing:
		_end_place()
		return true
	if ctl.ruler_overlay.is_active:
		_clear_ruler()
		return true
	if tool == &"calibrate" and ctl.calibration_overlay.rect.has_area():
		_clear_measure()
		return true
	if tool != &"select":
		set_tool(&"select")
		return true
	return false


func is_gesture_active() -> bool:
	return gesture != &""


## Called by the controller's _unhandled_input. True when the event was used.
func handle(event: InputEvent) -> bool:
	var mb := event as InputEventMouseButton
	if mb != null:
		return _button(mb)
	var mm := event as InputEventMouseMotion
	if mm != null:
		return _motion(mm)
	return false


## Motion / releases of the running gesture, from the controller's _input (before the GUI).
func handle_gesture(event: InputEvent) -> bool:
	if gesture == &"":
		return false
	var mm := event as InputEventMouseMotion
	if mm != null:
		return _motion(mm)
	var mb := event as InputEventMouseButton
	if mb != null and not mb.pressed:
		return _button(mb)
	return false


func _button(mb: InputEventMouseButton) -> bool:
	var world := ctl.screen_to_world(mb.position)
	if mb.pressed:
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				return _wheel(1, mb.position)
			MOUSE_BUTTON_WHEEL_DOWN:
				return _wheel(-1, mb.position)
			MOUSE_BUTTON_MIDDLE:
				if gesture == &"":
					_begin_pan(MOUSE_BUTTON_MIDDLE)
				return true
			MOUSE_BUTTON_LEFT:
				return _left_press(world, mb)
			MOUSE_BUTTON_RIGHT:
				return _right_press(world, mb)
		return false
	match gesture:
		&"pan":
			if mb.button_index == _pan_button:
				_end_pan()
				return true
		&"token":
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_drop_token(mb.shift_pressed)
				return true
		&"effect":
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_drop_effect()
				return true
		&"wall":
			if mb.button_index == _stroke_button:
				_end_stroke()
				return true
		&"ruler":
			if mb.button_index == MOUSE_BUTTON_LEFT:
				gesture = &"" # the measurement stays until the next press, Esc or right-click
				return true
		&"measure":
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_end_measure()
				return true
	return false


func _left_press(world: Vector2, mb: InputEventMouseButton) -> bool:
	if gesture != &"":
		return true
	ctl.release_gui_focus()
	if placing:
		_place_click(world, mb.shift_pressed)
		return true
	match tool:
		&"walls", &"cover":
			_begin_stroke(world, MOUSE_BUTTON_LEFT, mb.shift_pressed)
			return true
		&"ruler":
			if ruler_follow:
				ruler_follow = false # the click fixes the followed measurement
			else:
				_begin_ruler(world)
			return true
		&"calibrate":
			_begin_measure(world)
			return true
		&"target":
			var t := ctl.token_at(world)
			if t == null or not ctl.hud.targeting.pick(t.creature):
				_begin_pan(MOUSE_BUTTON_LEFT) # the map still pans while aiming
			return true
	var tok := ctl.token_at(world)
	if tok != null:
		begin_token_drag(tok, world)
		return true
	var item := ctl.effect_at(world)
	if item != null:
		_begin_effect_drag(item, world)
		return true
	ctl.select_creature("")
	ctl.select_effect("")
	_begin_pan(MOUSE_BUTTON_LEFT)
	return true


func _right_press(world: Vector2, mb: InputEventMouseButton) -> bool:
	if gesture != &"":
		cancel_gesture() # right-click while dragging = cancel, no menu
		return true
	if placing:
		_end_place()
		return true
	match tool:
		&"walls", &"cover":
			_begin_stroke(world, MOUSE_BUTTON_RIGHT, mb.shift_pressed)
			return true
		&"ruler":
			_clear_ruler()
			return true
		&"target":
			set_tool(&"select")
			return true
		&"calibrate":
			if ctl.calibration_overlay.rect.has_area():
				_clear_measure() # right-click drops the rectangle, a second one leaves the tool
			else:
				set_tool(&"select")
			return true
	var tok := ctl.token_at(world)
	if tok != null:
		ctl.select_creature(tok.creature.id)
		ctl.hud.open_token_menu(tok.creature.id, mb.position)
		return true
	var item := ctl.effect_at(world)
	if item != null:
		ctl.select_effect(item.effect.id)
		ctl.hud.open_effect_menu(item.effect.id, mb.position)
		return true
	var geo := ctl.geometry()
	ctl.open_map_menu(geo.clamp_cell(geo.world_to_cell(world)), mb.position) # a sliver outside the lattice counts as its edge cell
	return true


func _wheel(dir: int, screen_pos: Vector2) -> bool:
	if placing:
		var r := maxi(1, place_effect.radius + dir)
		if r != place_effect.radius:
			place_effect.radius = r
			if not place_aiming: # an aimed origin (a caster) stays where it is
				place_effect.set_center(MapEffect.snapped_center(place_effect.shape, r, place_effect.get_center()))
			_place_refresh()
		return true
	ctl.camera.zoom_at(ZOOM_STEP if dir > 0 else 1.0 / ZOOM_STEP, screen_pos)
	return true


func _motion(mm: InputEventMouseMotion) -> bool:
	var world := ctl.screen_to_world(mm.position)
	match gesture:
		&"pan":
			ctl.camera.pan_by(mm.relative)
			return true
		&"token":
			drag_token_to(world, mm.shift_pressed)
			return true
		&"effect":
			drag_effect.position = world + _drag_offset
			_drag_moved = true
			return true
		&"wall":
			_stroke_to(world)
			return true
		&"ruler":
			ctl.ruler_overlay.update_end(ctl.geometry().world_to_cell(world))
			return true
		&"measure":
			_measure_to(world)
			return true
	if placing:
		_place_hover(world, mm.shift_pressed)
		return true
	if tool == &"walls":
		ctl.wall_layer.set_hover(ctl.geometry().world_to_cell(world))
		return true
	if tool == &"cover":
		ctl.hidden_layer.set_hover(ctl.geometry().world_to_cell(world))
		return true
	if tool == &"target":
		var tok := ctl.token_at(world)
		ctl.hud.targeting.hover(mm.position, tok.creature if tok != null else null)
		return true
	if ruler_follow and ctl.ruler_overlay.is_active:
		ctl.ruler_overlay.update_end(ctl.geometry().world_to_cell(world))
		return true
	return false


## Ends the running gesture without applying it (Esc, right-click, the window losing focus).
func cancel_gesture() -> void:
	match gesture:
		&"token":
			ctl.range_overlay.hide_range()
			drag_token.end_drag()
			drag_token.hop_to(drag_token.cell_position())
			drag_token = null
		&"effect":
			drag_effect.end_drag()
			drag_effect.refresh()
			drag_effect = null
		&"pan":
			ctl.camera.end_pan()
		&"wall":
			_stroke.clear()
			ctl.wall_layer.clear_stroke()
			ctl.hidden_layer.clear_stroke()
		&"ruler":
			ctl.ruler_overlay.clear()
		&"measure":
			_clear_measure()
	gesture = &""


## Picks [param tok] up (also used by tests and screenshots): shows its movement range.
func begin_token_drag(tok: TokenItem, grab_world: Vector2 = Vector2.INF) -> void:
	if gesture != &"":
		cancel_gesture()
	gesture = &"token"
	drag_token = tok
	_drag_moved = false
	_drag_offset = Vector2.ZERO if grab_world == Vector2.INF else tok.position - grab_world
	ctl.select_creature(tok.creature.id)
	tok.begin_drag()
	ctl.range_overlay.show_range(tok.creature, ctl.make_pathfinder(tok.creature.id), ctl.geometry(), ctl.encounter)


## The cursor is at [param world]; the token center follows it (minus the grab offset).
func drag_token_to(world: Vector2, free_move: bool = false) -> void:
	if drag_token == null:
		return
	drag_token.position = world + _drag_offset
	_drag_moved = true
	ctl.range_overlay.update_drag_pos(drag_token.position, free_move)


## Drops the dragged token on the cell under its center.
func _drop_token(free_move: bool) -> void:
	var n := drag_token.creature.get_footprint()
	drop_token_at(ctl.geometry().world_to_anchor(drag_token.position, n), free_move, _drag_moved)


## Drops the dragged token on footprint anchor [param anchor]: inside its movement range (a drop
## out of range lands on the nearest reachable cell), or anywhere on the grid with [param free_move].
func drop_token_at(anchor: Vector2i, free_move: bool = false, moved: bool = true) -> void:
	var tok := drag_token
	if tok == null:
		return
	gesture = &""
	drag_token = null
	var cell := ctl.range_overlay.get_drop_cell(anchor, free_move)
	ctl.range_overlay.hide_range()
	tok.end_drag()
	if not moved or cell == tok.creature.position or not ctl.encounter.move_creature(tok.creature.id, cell, &"free" if free_move else &"dm"):
		tok.hop_to(tok.cell_position()) # unchanged or refused: back to its square


func _begin_effect_drag(item: AreaEffectItem, world: Vector2) -> void:
	gesture = &"effect"
	drag_effect = item
	_drag_moved = false
	_drag_offset = item.position - world
	ctl.select_creature("")
	ctl.select_effect(item.effect.id)
	item.begin_drag()


func _drop_effect() -> void:
	var item := drag_effect
	gesture = &""
	drag_effect = null
	item.end_drag()
	if _drag_moved:
		ctl.drop_effect(item, ctl.geometry().world_to_cells(item.position))
	else:
		item.refresh()


func _begin_pan(button: MouseButton) -> void:
	gesture = &"pan"
	_pan_button = button
	ctl.camera.begin_pan()


func _end_pan() -> void:
	gesture = &""
	ctl.camera.end_pan()


## A stroke of the walls or the cover tool: left paints, or erases when the first cell already has it; right erases.
func _begin_stroke(world: Vector2, button: MouseButton, shift: bool = false) -> void:
	var geo := ctl.geometry()
	var cell := geo.world_to_cell(world)
	if not geo.in_bounds(cell):
		return
	gesture = &"wall"
	_stroke_button = button
	var has := ctl.encounter.is_hidden(cell) if tool == &"cover" else ctl.encounter.has_wall(cell)
	_stroke_on = not has if button == MOUSE_BUTTON_LEFT else false
	_stroke = {cell: true}
	_stroke_last = cell
	_stroke_first = cell
	_stroke_rect = shift and tool == &"cover"
	_show_stroke(cell)


func _stroke_to(world: Vector2) -> void:
	var geo := ctl.geometry()
	var cell := geo.world_to_cell(world)
	if cell == _stroke_last:
		return
	if _stroke_rect:
		_stroke = {}
		var a := Vector2i(mini(_stroke_first.x, cell.x), mini(_stroke_first.y, cell.y))
		var b := Vector2i(maxi(_stroke_first.x, cell.x), maxi(_stroke_first.y, cell.y))
		for y in range(a.y, b.y + 1):
			for x in range(a.x, b.x + 1):
				if geo.in_bounds(Vector2i(x, y)):
					_stroke[Vector2i(x, y)] = true
	else:
		for c in line_cells(_stroke_last, cell): # no gaps on fast moves
			if geo.in_bounds(c):
				_stroke[c] = true
	_stroke_last = cell
	_show_stroke(cell)


func _show_stroke(cell: Vector2i) -> void:
	if tool == &"cover":
		ctl.hidden_layer.set_hover(cell)
		ctl.hidden_layer.set_stroke(_stroke, _stroke_on)
	else:
		ctl.wall_layer.set_hover(cell)
		ctl.wall_layer.set_stroke(_stroke, _stroke_on)


func _end_stroke() -> void:
	gesture = &""
	var cells := _stroke.keys()
	_stroke = {}
	if tool == &"cover":
		ctl.hidden_layer.clear_stroke()
		ctl.encounter.paint_hidden(cells, _stroke_on) # one hidden_changed per stroke
	else:
		ctl.wall_layer.clear_stroke()
		ctl.encounter.paint_walls(cells, _stroke_on) # one walls_changed + one log line per stroke


## Cells after [param a] on the straight line to [param b] (both axes stepped, inclusive of b).
static func line_cells(a: Vector2i, b: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var d := b - a
	var n := maxi(absi(d.x), absi(d.y))
	for i in range(1, n + 1):
		var f := float(i) / float(n)
		out.append(Vector2i(roundi(a.x + d.x * f), roundi(a.y + d.y * f)))
	return out


func _begin_ruler(world: Vector2) -> void:
	gesture = &"ruler"
	ctl.ruler_overlay.begin(ctl.geometry().world_to_cell(world), ctl.geometry(), ctl.diagonal_rule())


## Map menu "Measure from here": the ruler tool measuring from [param cell], its end following the
## mouse until a click fixes it.
func start_ruler_at(cell: Vector2i) -> void:
	set_tool(&"ruler")
	ctl.ruler_overlay.begin(cell, ctl.geometry(), ctl.diagonal_rule())
	ruler_follow = true


func _clear_ruler() -> void:
	ruler_follow = false
	ctl.ruler_overlay.clear()


## The calibrate tool: a rectangle from the press to the pointer, reported live to the HUD panel (which
## turns it and its cell counts into the previewed lattice).
func _begin_measure(world: Vector2) -> void:
	gesture = &"measure"
	_measure_start = world
	_measure_to(world)


func _measure_to(world: Vector2) -> void:
	var r := Rect2(_measure_start, world - _measure_start).abs()
	ctl.calibration_overlay.set_rect(r)
	ctl.hud.calibration_panel.set_rect(r)


func _end_measure() -> void:
	gesture = &""
	var r := ctl.calibration_overlay.rect
	if r.size.x < 4.0 or r.size.y < 4.0:
		_clear_measure() # a click, not a drag


func _clear_measure() -> void:
	ctl.calibration_overlay.set_rect(Rect2())
	ctl.hud.calibration_panel.set_rect(Rect2())


## From the HUD: a catalog effect at [param cell] ("Place effect here": circles and cubes are
## placed at once like V1, cones and lines aim from that cell) or, with NO_CELL, a preview that
## follows the mouse until a click. Returns the effect (placed or being placed), null if unknown.
func begin_place(effect_name: String, cell: Vector2i = NO_CELL) -> MapEffect:
	var geo := ctl.geometry()
	var center := Vector2(cell) + Vector2(0.5, 0.5)
	if cell == NO_CELL:
		center = geo.world_to_cells(ctl.screen_to_world(ctl.get_viewport().get_mouse_position()))
	var e := AreaEffectsCatalog.make(effect_name, center)
	if e == null:
		return null
	e.set_center(MapEffect.snapped_center(e.shape, e.radius, e.get_center()))
	if cell != NO_CELL and e.shape in ["circle", "cube"]:
		ctl.encounter.add_effect(e)
		return e
	return begin_place_effect(e, cell != NO_CELL)


## Places a built effect (a cast spell's area): it follows the mouse until a click, or with [param aim_only] its center
## stays (a cone or line from its caster) and the mouse aims it.
func begin_place_effect(e: MapEffect, aim_only: bool = false) -> MapEffect:
	if not aim_only:
		var geo := ctl.geometry()
		var p := geo.world_to_cells(ctl.screen_to_world(ctl.get_viewport().get_mouse_position()))
		e.set_center(MapEffect.snapped_center(e.shape, e.radius, p))
	if gesture != &"":
		cancel_gesture()
	if placing:
		_end_place(false)
	tool = &"place_effect"
	ctl.wall_layer.set_painting(false)
	ctl.hidden_layer.set_painting(false)
	_clear_ruler()
	placing = true
	place_effect = e
	place_aiming = aim_only
	ctl.placement_overlay.begin(e, ctl.geometry())
	ctl.placement_overlay.set_aiming(place_aiming)
	_place_refresh()
	ctl.hud.set_active_tool(&"place_effect")
	return e


func _place_hover(world: Vector2, free_aim: bool) -> void:
	var p := ctl.geometry().world_to_cells(world)
	if place_aiming:
		var d := p - place_effect.get_center()
		if d.length() > 0.05:
			var deg := rad_to_deg(d.angle())
			if not free_aim:
				deg = roundf(deg / AIM_SNAP_DEG) * AIM_SNAP_DEG
			place_effect.rotation = fposmod(deg, 360.0)
	else:
		place_effect.set_center(MapEffect.snapped_center(place_effect.shape, place_effect.radius, p))
	_place_refresh()


func _place_click(world: Vector2, free_aim: bool) -> void:
	if place_effect.shape in ["cone", "line"] and not place_aiming:
		_place_hover(world, free_aim)
		place_aiming = true # origin set: now aim
		ctl.placement_overlay.set_aiming(true)
		_place_refresh()
		return
	var e := place_effect
	_end_place()
	ctl.encounter.add_effect(e)


func _place_refresh() -> void:
	ctl.placement_overlay.update(ctl.encounter.creatures)


func _end_place(back_to_select: bool = true) -> void:
	placing = false
	place_effect = null
	place_aiming = false
	ctl.placement_overlay.clear()
	if back_to_select:
		tool = &"select"
		ctl.hud.set_active_tool(tool)
