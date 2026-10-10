class_name TabletopCamera
extends Camera2D

## Tabletop camera driven by the controller's tools: hand-drag panning, cursor-anchored animated
## zoom, arrow-key panning and fit-to-rect into the area the HUD leaves free. It processes only
## while animating or a pan key is held.

signal zoom_changed(zoom_level: float)

@export var min_zoom: float = 0.05
@export var max_zoom: float = 6.0
@export var pan_speed: float = 850.0

var _target_zoom: Vector2 = Vector2.ONE
var _target_pos: Vector2 = Vector2.ZERO
var _pan_keys: Dictionary = {} # held arrow directions
var _panning: bool = false


func _ready() -> void:
	make_current()
	_target_zoom = zoom
	_target_pos = position
	set_process(false)


func begin_pan() -> void:
	_panning = true
	_target_pos = position


func end_pan() -> void:
	_panning = false
	_target_pos = position


## Hand drag by [param screen_delta] pixels.
func pan_by(screen_delta: Vector2) -> void:
	position -= screen_delta / zoom.x
	_target_pos = position


## Zooms by [param factor] around the viewport center (keyboard +/-, HUD buttons).
func zoom_by(factor: float) -> void:
	zoom_at(factor, get_viewport_rect().size * 0.5)


## Zooms by [param factor] keeping the world point under [param screen_pos] in place.
func zoom_at(factor: float, screen_pos: Vector2) -> void:
	var old := _target_zoom.x
	var new_zoom := clampf(old * factor, min_zoom, max_zoom)
	if is_equal_approx(new_zoom, old):
		return
	var cursor_off := screen_pos - get_viewport_rect().size * 0.5
	_target_pos += cursor_off * (1.0 / old - 1.0 / new_zoom)
	_target_zoom = Vector2(new_zoom, new_zoom)
	set_process(true)


## Arrow keys: [param dir] is a unit axis, held while [param pressed].
func set_pan_key(dir: Vector2, pressed: bool) -> void:
	if pressed:
		_pan_keys[dir] = true
		set_process(true)
	else:
		_pan_keys.erase(dir)


## Forgets every held pan key (the window lost focus: their releases never arrive).
func release_pan_keys() -> void:
	_pan_keys.clear()


func _pan_dir() -> Vector2:
	var d := Vector2.ZERO
	for k: Vector2 in _pan_keys:
		d += k
	return d


## Keeps the same map area in view when the free viewport area moves (dock shown / hidden):
## the world point at the old free center lands on the new free center.
func follow_free_rect(old_free: Rect2, new_free: Rect2) -> void:
	var delta := (old_free.get_center() - new_free.get_center()) / _target_zoom.x
	if delta.is_zero_approx():
		return
	_target_pos += delta
	position += delta


## Where world rect [param r] lands on the screen once the view settles (the target position and zoom).
func to_screen_rect(r: Rect2) -> Rect2:
	var vp := get_viewport_rect().size
	return Rect2((r.position - _target_pos) * _target_zoom.x + vp * 0.5, r.size * _target_zoom.x)


## Moves the map by [param screen_delta] pixels at once.
func pan_screen(screen_delta: Vector2) -> void:
	if screen_delta.is_zero_approx():
		return
	_target_pos -= screen_delta / _target_zoom.x
	position = _target_pos


## True when world point [param world_pos] is inside [param free_rect] (viewport coordinates).
func is_in_view(world_pos: Vector2, free_rect: Rect2) -> bool:
	return free_rect.has_point(get_canvas_transform() * world_pos)


## Fits world rect [param content] into [param free_rect] (viewport coordinates; empty = whole
## viewport) at once, no animation.
func fit_to_rect(content: Rect2, free_rect: Rect2 = Rect2()) -> void:
	if content.size.x <= 0.0 or content.size.y <= 0.0:
		return
	var vp := get_viewport_rect().size
	var area := free_rect if free_rect.has_area() else Rect2(Vector2.ZERO, vp)
	var z := clampf(minf(area.size.x * 0.94 / content.size.x, area.size.y * 0.94 / content.size.y), min_zoom, max_zoom)
	_target_zoom = Vector2(z, z)
	zoom = _target_zoom
	# The content's center lands on the free area's center.
	_target_pos = content.get_center() - (area.get_center() - vp * 0.5) / z
	position = _target_pos
	zoom_changed.emit(z)


func center_on(world_pos: Vector2, custom_zoom: float = -1.0) -> void:
	_target_pos = world_pos
	if custom_zoom > 0.0:
		_target_zoom = Vector2(custom_zoom, custom_zoom)
	set_process(true)


## Ends the animations immediately (tests, screenshots).
func snap() -> void:
	position = _target_pos
	if zoom != _target_zoom:
		zoom = _target_zoom
		zoom_changed.emit(zoom.x)
	set_process(not _pan_keys.is_empty())


func _process(delta: float) -> void:
	var busy := false
	var pan := _pan_dir()
	if pan != Vector2.ZERO:
		position += pan.normalized() * (pan_speed / zoom.x) * delta
		_target_pos = position
		busy = true
	if not _panning and position != _target_pos:
		position = position.lerp(_target_pos, minf(delta * 20.0, 1.0))
		if position.distance_to(_target_pos) < 0.5:
			position = _target_pos
		busy = busy or position != _target_pos
	if zoom != _target_zoom:
		zoom = zoom.lerp(_target_zoom, minf(delta * 20.0, 1.0))
		if absf(zoom.x - _target_zoom.x) < 0.0005:
			zoom = _target_zoom
		zoom_changed.emit(zoom.x)
		busy = busy or zoom != _target_zoom
	if not busy:
		set_process(false)
