class_name CameraRig3D
extends Node3D

## Orbit camera: the rig stands on the ground target, yaw/pitch rotate it, the camera sits
## [member dist] along its local +Z.

signal view_changed()

const PITCH_MIN := -85.0
const PITCH_MAX := -18.0
const DIST_MIN := 2.5
const DIST_MAX := 220.0
const DEFAULT_PITCH := -52.0
const GLIDE_SECONDS := 0.35
## The close camera (Baldur's Gate style): low and near, on whoever acts.
const CLOSE_PITCH := -34.0
const CLOSE_DIST := 9.0
const CLOSE_SECONDS := 0.7
## Ground hits farther than this from the camera count as misses (rays grazing the horizon).
const MAX_GROUND_HIT := 400.0

var camera: Camera3D
var yaw := 0.0
var pitch := DEFAULT_PITCH
var dist := 24.0
var target := Vector3.ZERO

var _glide: Tween = null
var _ground := Plane(Vector3.UP, 0.0)


func _init() -> void:
	name = "CameraRig"
	camera = Camera3D.new()
	camera.name = "Camera3D"
	camera.fov = 45.0
	camera.near = 0.1
	camera.far = 600.0
	add_child(camera)


func _ready() -> void:
	camera.make_current()
	apply()


func apply() -> void:
	position = target
	rotation_degrees = Vector3(pitch, yaw, 0.0)
	camera.position = Vector3(0.0, 0.0, dist)
	view_changed.emit()


func orbit(dx_px: float, dy_px: float) -> void:
	_stop_glide()
	yaw = fmod(yaw - dx_px * 0.35, 360.0)
	pitch = clampf(pitch - dy_px * 0.25, PITCH_MIN, PITCH_MAX)
	apply()


## [param factor] > 1 zooms in.
func zoom_by(factor: float) -> void:
	_stop_glide()
	dist = clampf(dist / maxf(factor, 0.01), DIST_MIN, DIST_MAX)
	apply()


## Keeps the ground point grabbed at [param anchor] under a cursor that is now over [param now].
func pan_to(anchor: Vector3, now: Vector3) -> void:
	_stop_glide()
	target -= now - anchor
	target.y = 0.0
	apply()


## Pans in screen directions: [param dir].x = right, [param dir].y = up the screen.
func pan_screen(dir: Vector2, delta: float) -> void:
	if dir == Vector2.ZERO:
		return
	_stop_glide()
	var yaw_rad := deg_to_rad(yaw)
	var forward := Vector3(-sin(yaw_rad), 0.0, -cos(yaw_rad))
	var right := Vector3(cos(yaw_rad), 0.0, -sin(yaw_rad))
	target += (right * dir.x + forward * dir.y).normalized() * dist * 0.6 * delta
	apply()


## Glides the view to [param p] (its ground projection).
func glide_to(p: Vector3) -> void:
	_stop_glide()
	_glide = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_glide.tween_method(_set_target, target, Vector3(p.x, 0.0, p.z), GLIDE_SECONDS)


## Glides target, distance, pitch and yaw together ([param y] = NAN keeps the yaw; it turns the short way round).
func glide_view(p: Vector3, d: float, pi: float, y: float = NAN, seconds: float = CLOSE_SECONDS) -> void:
	_stop_glide()
	var to_yaw := yaw if is_nan(y) else yaw + wrapf(y - yaw, -180.0, 180.0)
	var from := [target, dist, pitch, yaw]
	var to := [Vector3(p.x, 0.0, p.z), clampf(d, DIST_MIN, DIST_MAX), clampf(pi, PITCH_MIN, PITCH_MAX), to_yaw]
	_glide = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_glide.tween_method(func(t: float) -> void:
		target = (from[0] as Vector3).lerp(to[0], t)
		dist = lerpf(from[1], to[1], t)
		pitch = lerpf(from[2], to[2], t)
		yaw = fmod(lerpf(from[3], to[3], t), 360.0)
		apply(), 0.0, 1.0, seconds)


## Turns the view about its target by [param degrees], smoothly.
func turn_by(degrees: float) -> void:
	glide_view(target, dist, pitch, yaw + degrees, GLIDE_SECONDS)


## Frames the whole board (cells) inside [param free], the viewport area the HUD leaves free.
func frame_board(board_size: Vector2, free: Rect2, viewport_size: Vector2) -> void:
	_stop_glide()
	yaw = 0.0
	pitch = DEFAULT_PITCH
	target = Vector3(board_size.x * 0.5, 0.0, board_size.y * 0.5)
	var vfov := deg_to_rad(camera.fov) * 0.5
	var aspect := maxf(viewport_size.x, 1.0) / maxf(viewport_size.y, 1.0)
	var hfov := atan(tan(vfov) * aspect)
	var fx := clampf(free.size.x / maxf(viewport_size.x, 1.0), 0.2, 1.0)
	var fy := clampf(free.size.y / maxf(viewport_size.y, 1.0), 0.2, 1.0)
	# fit the board's bounding circle into the free share of the field of view
	var half := minf(atan(tan(hfov) * fx), atan(tan(vfov) * fy))
	dist = clampf(board_size.length() * 0.5 / sin(half) * 0.82, DIST_MIN, DIST_MAX)
	apply()
	var g: Variant = ground_at(free.get_center())
	if g != null:
		target += target - (g as Vector3)
		target.y = 0.0
		apply()


## Ground-plane point under [param screen], or null when the ray misses the ground.
func ground_at(screen: Vector2) -> Variant:
	var from := camera.project_ray_origin(screen)
	var dir := camera.project_ray_normal(screen)
	var hit: Variant = _ground.intersects_ray(from, dir)
	if hit == null or (hit as Vector3).distance_to(from) > MAX_GROUND_HIT:
		return null
	return hit


func unproject(world: Vector3) -> Vector2:
	return camera.unproject_position(world)


func _set_target(p: Vector3) -> void:
	target = p
	apply()


func _stop_glide() -> void:
	if _glide != null and _glide.is_valid():
		_glide.kill()
	_glide = null
