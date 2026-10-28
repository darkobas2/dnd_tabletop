class_name StandeeMiniature
extends Node3D

## A creature on the 3D board (base, art, HP bar, badges, name plate, rings); renders its
## CreatureState and never mutates it. 1 world unit = 1 cell; it stands on its footprint center.

const PC_COLOR := Color("#3b82f6")
const NPC_COLOR := Color("#dc2626")
const SELECT_COLOR := Color("#f59e0b")
const TURN_COLOR := Color("#22c55e")
const HIGHLIGHT_COLOR := Color("#fb923c")
const HIDDEN_ALPHA := 0.45
const INVISIBLE_ALPHA := 0.35
const BASE_HEIGHT := 0.08
## Width / height of the figure assumed until the art is loaded.
const DEFAULT_ASPECT := 0.75
const LIFT_Y := 0.35
const MAX_BADGES := 6
const BADGE_RADIUS := 0.13
const BADGE_STEP := 0.3
const NAME_PIXEL_SIZE := 0.00045
const NAME_TIER_STEP := 0.42
## How far the standee leans back with the camera pitch (0 = always upright, 1 = flat when
## looking straight down).
const TILT_FACTOR := 0.6
## Conditions drawn lying flat on the base.
const LYING_CONDITIONS: PackedStringArray = ["Dead", "Unconscious", "Prone"]
## Animated minis: seconds per cell walked (capped), hop height, lunge reach.
const STEP_TIME := 0.13
const MAX_WALK_TIME := 1.4
## A rigged figure walks its route square by square at this pace (seconds per square), up to MAX_ROUTE_TIME.
const ROUTE_STEP_TIME := 0.34
const MAX_ROUTE_TIME := 4.0
## A dying PC's rigged figure holds its death animation here (knees buckled), falling the rest of the way on death.
const DOWNED_TIME := 0.3
const HOP_HEIGHT := 0.14
const LUNGE := 0.32

static var _disc_mesh: ArrayMesh = null
static var _badge_materials: Dictionary = {}
static var _ring_materials: Dictionary = {}

var creature: CreatureState
var footprint := 1
var base_radius := 0.4
var name_tier: int = 0
## Size of the figure in cells (the drawn part of the token art; TokenDisplay.mini_box).
var art_w := 1.0
var art_h := 1.3
var is_selected := false
var is_active_turn := false
var is_dragging := false
var is_highlighted := false
var names_visible := true
## With smart_names a crowded standee (a neighbour close by) shows its name only when selected,
## hovered, dragged or on its turn.
var smart_names := true
var crowded := false
var hovered := false

var _base: MeshInstance3D
var _base_mat: StandardMaterial3D
var _rim: MeshInstance3D
var _select_ring: MeshInstance3D
var _turn_ring: MeshInstance3D
var _art_pivot: Node3D
var _sprite: Sprite3D
var _dead_mark: Label3D
var _ui_pivot: Node3D
var _hp_bar: MeshInstance3D
var _badges: Node3D
var _name_label: Label3D
var _art: TokenArt.Art = null
var _art_key := ""
var _image: Image = null
var _art_rect := Rect2i()
## The TokenFigures figure standing on the base instead of the art (it does not turn to the camera).
var _fig_pivot: Node3D
var _figure: Node3D = null
var _fig: TokenFigures.Figure = null
var _fig_scale := 1.0
var _fig_overlay: StandardMaterial3D
var _prev_hp := 0
var _cam_yaw := 0.0
var _cam_pitch := -50.0
var _anim_t := 0.0
var _move_tween: Tween = null
var _hit_tween: Tween = null
## Everything that hops, leans and falls (base, art, figure); the rings and the plate stay on the ground.
var _motion: Node3D
var _motion_tween: Tween = null
var _phase := 0.0
var _was_lying := false
var _was_downed := false
## A rigged figure's player (its glb carries idle / walk / attack / hit / death); null for still figures.
var _anim: AnimationPlayer = null


func setup(c: CreatureState) -> void:
	creature = c
	name = "Standee_" + c.id.left(8)
	_phase = float(hash(c.id) % 1000) / 1000.0 * TAU
	_prev_hp = c.hp
	_rebuild()


func _enter_tree() -> void:
	if not TokenDisplay.events.changed.is_connected(_on_art_setting):
		TokenDisplay.events.changed.connect(_on_art_setting)


func _exit_tree() -> void:
	if TokenDisplay.events.changed.is_connected(_on_art_setting):
		TokenDisplay.events.changed.disconnect(_on_art_setting)


## Model changed (EncounterState.creature_changed): &"hp", &"conditions", &"position",
## &"visibility", &"initiative", &"facing", &"stats" (or &"all").
func refresh(what: StringName) -> void:
	match what:
		&"hp":
			var diff := creature.hp - _prev_hp
			if diff < 0:
				show_floating_text("%d" % diff, Color("#ef4444"))
				_play_hit()
			elif diff > 0:
				show_floating_text("+%d" % diff, Color("#22c55e"))
			_prev_hp = creature.hp
			_update_hp_bar()
			_update_state()
		&"position":
			if not is_dragging:
				place_on(creature.position, true)
		&"facing":
			_orient()
		&"stats":
			_rebuild()
			if not is_dragging:
				place_on(creature.position)
		&"all":
			_rebuild()
		_:
			_update_state()


## The squares a creature walks between two cells: (creature id, from, to) -> Array[Vector2i] (the table's
## pathfinder); unset = a straight line.
static var route := Callable()

## Walking a route: the figure faces its steps, not the creature's facing.
var _walking := false


## The ground's height under (x, z) while the map has relief (Board3D.height_at); unset = a flat board.
static var ground := Callable()


static func ground_y(x: float, z: float) -> float:
	return float(ground.call(x, z)) if ground.is_valid() else 0.0


## Lands the standee on the footprint whose top-left cell is [param anchor] (visual only).
func place_on(anchor: Vector2i, animate: bool = false) -> void:
	is_dragging = false
	_update_rings()
	var target := Vector3(anchor.x + footprint * 0.5, 0.0, anchor.y + footprint * 0.5)
	target.y = ground_y(target.x, target.z)
	_stop_move()
	var flat := Vector2(target.x - position.x, target.z - position.z)
	if animate and is_inside_tree() and TokenDisplay.animated() and flat.length() > 0.5:
		var dur := clampf(flat.length() * STEP_TIME, 0.22, MAX_WALK_TIME)
		if _anim != null and _anim.has_animation("walk"):
			_walk_route(anchor, target)
		else:
			_move_tween = create_tween()
			_move_tween.tween_property(self, "position", target, dur)
			_play_motion(_hop.bind(maxi(1, roundi(flat.length())), Vector3(flat.x, 0.0, flat.y).normalized()), dur)
	elif animate and is_inside_tree():
		_move_tween = create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_move_tween.tween_property(self, "position", target, 0.2)
	else:
		position = target


## A rigged figure walks there along the table's route, turning to each step, legs going; then faces its facing.
func _walk_route(anchor: Vector2i, target: Vector3) -> void:
	var half := footprint * 0.5
	var from := Vector2i((Vector2(position.x, position.z) - Vector2(half, half)).round())
	var pts: Array[Vector3] = []
	if route.is_valid():
		var path: Array = route.call(creature.id, from, anchor)
		for i in range(1, path.size()):
			var c: Vector2i = path[i]
			pts.append(Vector3(c.x + half, ground_y(c.x + half, c.y + half), c.y + half))
	if pts.is_empty() or pts[-1].distance_to(target) > 0.01:
		pts.append(target)
	var length := 0.0
	var prev := position
	for p in pts:
		length += Vector2(p.x - prev.x, p.z - prev.z).length()
		prev = p
	var per := minf(ROUTE_STEP_TIME, MAX_ROUTE_TIME / maxf(length, 0.01))
	_move_tween = create_tween()
	prev = position
	for p in pts:
		var d := Vector2(p.x - prev.x, p.z - prev.z)
		if d.length() > 0.01:
			_move_tween.tween_callback(_face_step.bind(CreatureState.facing_toward(d)))
			_move_tween.tween_property(self, "position", p, d.length() * per)
		prev = p
	_move_tween.tween_callback(func() -> void:
		_walking = false
		_orient()
		_settle_animation())
	_walking = true
	_anim.play("walk", 0.12)
	_anim.speed_scale = clampf(ROUTE_STEP_TIME / per, 1.0, 2.5)
	_move_tween.tween_callback(func() -> void: _anim.speed_scale = 1.0)


## Turns the figure toward its next step (smoothly, the short way round).
func _face_step(yaw: float) -> void:
	if _fig_pivot == null:
		return
	var from := _fig_pivot.rotation_degrees.y
	var to := from + wrapf(yaw - from, -180.0, 180.0)
	create_tween().tween_property(_fig_pivot, "rotation_degrees:y", to, 0.12)


## World position of the footprint center for the creature's saved cell.
func cell_center() -> Vector3:
	var x := creature.position.x + footprint * 0.5
	var z := creature.position.y + footprint * 0.5
	return Vector3(x, ground_y(x, z), z)


func play_pickup() -> void:
	is_dragging = true
	_update_rings()
	_stop_move()
	_move_tween = create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_move_tween.tween_property(self, "position:y", LIFT_Y + ground_y(position.x, position.z), 0.12)


## Follows the cursor while dragging: [param center] is the footprint center on the ground.
func set_drag_position(center: Vector2) -> void:
	position.x = center.x
	position.z = center.y
	if ground.is_valid() and (_move_tween == null or not _move_tween.is_running()):
		position.y = LIFT_Y + ground_y(center.x, center.y)


func set_selected(on: bool) -> void:
	is_selected = on
	_update_rings()
	_update_name_visibility()


func set_active_turn(on: bool) -> void:
	if is_active_turn == on:
		return
	is_active_turn = on
	_update_rings()
	_update_name_visibility()
	_turn_ring.scale = Vector3.ONE
	_update_processing()
	if on and is_inside_tree() and TokenDisplay.animated() and not _is_lying():
		_play_motion(_hop.bind(2, Vector3.ZERO), 0.45) # "my turn"


## Marks the creature as inside an effect being placed.
func set_highlight(on: bool) -> void:
	is_highlighted = on
	_base_mat.emission_enabled = on
	_base_mat.emission = HIGHLIGHT_COLOR
	_base_mat.emission_energy_multiplier = 1.4


## 0 or 1: neighbours on one row alternate so their plates do not overlap.
func set_name_tier(tier: int) -> void:
	if tier != name_tier:
		name_tier = tier
		_orient()


func set_name_visible(on: bool) -> void:
	names_visible = on
	_update_name_visibility()


func set_smart_names(on: bool) -> void:
	smart_names = on
	_update_name_visibility()


func set_crowded(on: bool) -> void:
	if crowded != on:
		crowded = on
		_update_name_visibility()


func set_hovered(on: bool) -> void:
	if hovered != on:
		hovered = on
		_update_name_visibility()


func _update_name_visibility() -> void:
	if _name_label == null:
		return
	var focus := is_selected or is_active_turn or hovered or is_dragging
	_name_label.visible = names_visible and (focus or not (smart_names and crowded))


func hp_ratio() -> float:
	return clampf(float(creature.hp) / maxf(float(creature.hp_max), 1.0), 0.0, 1.0)


## How tall the figure stands (to its name plate).
func top_height() -> float:
	return maxf(0.3, _ui_pivot.position.y - 0.16) if _ui_pivot != null else 0.8


func badge_count() -> int:
	return _badges.get_child_count()


## Orients the standee toward the camera: it turns with the yaw and leans back with the pitch.
func face_camera(yaw_deg: float, pitch_deg: float) -> void:
	_cam_yaw = yaw_deg
	_cam_pitch = pitch_deg
	_orient()


## Distance along the ray to the art (opaque texels only) or the base, or -1 when it misses.
func intersect_ray(from: Vector3, dir: Vector3) -> float:
	if not is_visible_in_tree():
		return -1.0
	var best := -1.0
	if _figure != null:
		var box := _figure_box()
		var p_hit: Variant = box.intersects_ray(from, dir)
		if p_hit != null:
			best = (p_hit as Vector3).distance_to(from)
	elif _sprite.visible and _image != null:
		var xf := _sprite.global_transform
		var n := xf.basis.z.normalized()
		var denom := n.dot(dir)
		if absf(denom) > 1e-5:
			var t := (xf.origin - from).dot(n) / denom
			if t > 0.0:
				var local := xf.affine_inverse() * (from + dir * t)
				if absf(local.x) <= art_w * 0.5 and absf(local.y) <= art_h * 0.5:
					var r := _art_rect
					var px := clampi(r.position.x + int((local.x + art_w * 0.5) / art_w * r.size.x), 0, _image.get_width() - 1)
					var py := clampi(r.position.y + int((art_h * 0.5 - local.y) / art_h * r.size.y), 0, _image.get_height() - 1)
					if _image.get_pixel(px, py).a >= 0.5:
						best = t
	var top := Plane(Vector3.UP, BASE_HEIGHT)
	var hit: Variant = top.intersects_ray(from, dir)
	if hit != null:
		var p: Vector3 = hit
		if Vector2(p.x - global_position.x, p.z - global_position.z).length() <= base_radius + 0.06:
			var t2 := p.distance_to(from)
			if best < 0.0 or t2 < best:
				best = t2
	return best


func show_floating_text(text: String, color: Color) -> void:
	var lbl := Label3D.new()
	lbl.text = text
	lbl.fixed_size = true
	lbl.pixel_size = 0.0006
	lbl.font_size = 34
	lbl.outline_size = 10
	lbl.outline_modulate = Color(0.04, 0.04, 0.08, 0.95)
	lbl.modulate = color
	lbl.no_depth_test = true
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.render_priority = 40
	lbl.position = Vector3(0.0, BASE_HEIGHT + art_h + 0.7, 0.0)
	add_child(lbl)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(lbl, "position:y", lbl.position.y + 0.8, 0.9).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(lbl, "modulate:a", 0.0, 0.9).set_delay(0.3)
	tw.chain().tween_callback(lbl.queue_free)


func _process(delta: float) -> void:
	_anim_t += delta
	if is_active_turn:
		_turn_ring.scale = Vector3.ONE * (1.0 + 0.05 * sin(_anim_t * 4.0))
	if _motion == null or not TokenDisplay.animated():
		return
	var t := _anim_t + _phase
	var breathe := 1.0 if _is_lying() or creature.is_dead() or _anim != null else 1.0 + 0.018 * sin(t * 2.1)
	_art_pivot.scale = Vector3(1.0, breathe, 1.0)
	_fig_pivot.scale = Vector3(1.0, breathe, 1.0)
	if is_dragging:
		_motion.rotation = Vector3(deg_to_rad(5.0) * sin(t * 7.0), 0.0, deg_to_rad(6.0) * sin(t * 5.3))
	elif _motion_tween == null or not _motion_tween.is_valid():
		_motion.rotation = Vector3.ZERO


## A rigged figure: idle and walk loop; it starts idling (or lying dead) at its own phase.
func _bind_animations() -> void:
	var found := _figure.find_children("*", "AnimationPlayer", true, false)
	if found.is_empty():
		return
	var p := found[0] as AnimationPlayer
	if not p.has_animation("idle"):
		return
	_anim = p
	for loop_name in ["idle", "walk"]:
		if p.has_animation(loop_name):
			p.get_animation(loop_name).loop_mode = Animation.LOOP_LINEAR
	p.animation_finished.connect(func(_n: StringName) -> void: _settle_animation())
	_settle_animation()
	if p.current_animation == "idle":
		p.seek(fmod(_phase, p.current_animation_length), true)


## Plays [param anim_name] when the figure has it (then back to idle / lying); false otherwise.
func _play_anim(anim_name: String) -> bool:
	if _anim == null or not _anim.has_animation(anim_name) or not TokenDisplay.animated():
		return false
	_anim.play(anim_name, 0.12)
	return true


## Idle, or the death pose held while the creature is down (the slump while a PC is dying); [param fall] plays the
## way there from the pose it has instead of jumping.
func _settle_animation(fall := false) -> void:
	if _anim == null:
		return
	if _is_lying() and _anim.has_animation("death"):
		var at := DOWNED_TIME if _is_downed() else _anim.get_animation("death").length
		if _anim.assigned_animation == "death" and absf(_anim.current_animation_position - at) < 0.02:
			return
		if fall and TokenDisplay.animated() and _anim.assigned_animation == "death" and at > _anim.current_animation_position + 0.02:
			_anim.play_section("death", _anim.current_animation_position, at)
			return
		_anim.play("death", 0.1)
		_anim.seek(at, true)
		_anim.pause()
		return
	if not TokenDisplay.animated():
		_anim.play("idle")
		_anim.pause()
		return
	if _anim.current_animation not in ["idle", "attack", "hit"]:
		_anim.play("idle", 0.2)


## Rigged figures fall with their own death animation instead of being laid down.
func _animated_death() -> bool:
	return _anim != null and _anim.has_animation("death")


## Hop, lunge and topple run on the motion node; idle breathing and the drag wobble in _process.
func _update_processing() -> void:
	set_process(is_active_turn or TokenDisplay.animated())


## Runs [param pose] (progress 0..1 -> pose of the motion node) over [param dur] seconds, then rests.
func _play_motion(pose: Callable, dur: float) -> void:
	if _motion == null:
		return
	if _motion_tween != null and _motion_tween.is_valid():
		_motion_tween.kill()
	_motion_tween = create_tween()
	_motion_tween.tween_method(pose, 0.0, 1.0, dur)
	_motion_tween.tween_callback(_rest)


func _rest() -> void:
	if _motion != null:
		_motion.transform = Transform3D.IDENTITY


## [param hops] bounces, leaning toward [param dir] (zero: straight up).
func _hop(p: float, hops: int, dir: Vector3) -> void:
	var y := absf(sin(PI * hops * p)) * HOP_HEIGHT
	var lean := Basis()
	if dir != Vector3.ZERO:
		lean = Basis(Vector3.UP.cross(dir).normalized(), deg_to_rad(7.0) * sin(PI * p))
	_motion.transform = Transform3D(lean, Vector3(0.0, y, 0.0))


## A quick lunge toward [param dir] and back.
func _lunge(p: float, dir: Vector3) -> void:
	var k := sin(PI * minf(p * 1.6, 1.0)) if p < 0.625 else 0.0
	var axis := Vector3.UP.cross(dir).normalized()
	_motion.transform = Transform3D(Basis(axis, deg_to_rad(16.0) * k), dir * LUNGE * k + Vector3(0.0, 0.06 * k, 0.0))


## Knocked back from [param dir], wobbling to a stop.
func _knock(p: float, dir: Vector3) -> void:
	var k := sin(PI * p) * (1.0 - p)
	var axis := Vector3.UP.cross(dir).normalized()
	_motion.transform = Transform3D(Basis(axis, deg_to_rad(-14.0) * k), -dir * 0.12 * k)


## Falls from a little height and bounces on the table.
func _thud(p: float) -> void:
	var y := 0.35 * (1.0 - p) * absf(cos(PI * 2.5 * p))
	_motion.transform = Transform3D(Basis(), Vector3(0.0, y, 0.0))


## Swings at the creature at [param target] (world position).
func play_attack(target: Vector3) -> void:
	if not is_inside_tree() or not TokenDisplay.animated() or _is_lying():
		return
	var d := Vector3(target.x - position.x, 0.0, target.z - position.z)
	_play_anim("attack")
	_play_motion(_lunge.bind(d.normalized() if d.length() > 0.01 else Vector3(0, 0, 1)), 0.5)


## Rocked by a blow from [param from] (world position; the centre itself: straight back).
func play_struck(from: Vector3) -> void:
	if not is_inside_tree() or not TokenDisplay.animated() or _is_lying():
		return
	var d := Vector3(from.x - position.x, 0.0, from.z - position.z)
	_play_anim("hit")
	_play_motion(_knock.bind(d.normalized() if d.length() > 0.01 else Vector3(0, 0, -1)), 0.55)


func _rebuild() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	footprint = creature.get_footprint()
	base_radius = TokenDisplay.base_radius(creature)
	_motion = Node3D.new()
	_motion.name = "Motion"
	add_child(_motion)
	_motion_tween = null
	_base = MeshInstance3D.new()
	_base.name = "Base"
	var cyl := CylinderMesh.new()
	cyl.top_radius = base_radius * 0.94
	cyl.bottom_radius = base_radius
	cyl.height = BASE_HEIGHT
	cyl.radial_segments = 48
	_base.mesh = cyl
	_base.position.y = BASE_HEIGHT * 0.5
	_base_mat = StandardMaterial3D.new()
	_base_mat.roughness = 0.4
	_base_mat.metallic = 0.2
	_base.material_override = _base_mat
	_motion.add_child(_base)
	_rim = _ring(Color.WHITE, base_radius * 0.86, base_radius * 0.95, BASE_HEIGHT)
	_rim.reparent(_motion, false)
	_rim.material_override = (_rim.material_override as StandardMaterial3D).duplicate() # coloured per side
	_rim.visible = true
	_select_ring = _ring(SELECT_COLOR, base_radius + 0.03, base_radius + 0.1, 0.03)
	_turn_ring = _ring(TURN_COLOR, base_radius + 0.13, base_radius + 0.2, 0.025)
	_art_pivot = Node3D.new()
	_art_pivot.name = "Art"
	_art_pivot.position.y = BASE_HEIGHT
	_motion.add_child(_art_pivot)
	_sprite = Sprite3D.new()
	_sprite.name = "Sprite"
	_sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	_sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_sprite.region_enabled = true
	_sprite.layers = Vision3D.MINI_LAYER
	_sprite.visible = false
	_art_pivot.add_child(_sprite)
	_fig_pivot = Node3D.new()
	_fig_pivot.name = "FigurePivot"
	_fig_pivot.position.y = BASE_HEIGHT
	_motion.add_child(_fig_pivot)
	_figure = null
	_fig = null
	_dead_mark = Label3D.new()
	_dead_mark.name = "DeadMark"
	_dead_mark.text = "✕"
	_dead_mark.font_size = 96
	_dead_mark.modulate = Color(0.92, 0.12, 0.12, 0.95)
	_dead_mark.outline_size = 12
	_dead_mark.outline_modulate = Color(0.1, 0.0, 0.0, 0.9)
	_dead_mark.no_depth_test = true
	_dead_mark.render_priority = 12
	_dead_mark.visible = false
	_art_pivot.add_child(_dead_mark)
	_ui_pivot = Node3D.new()
	_ui_pivot.name = "Plate"
	add_child(_ui_pivot)
	_hp_bar = MeshInstance3D.new()
	_hp_bar.name = "HpBar"
	var bar_mat := StandardMaterial3D.new()
	bar_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bar_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bar_mat.vertex_color_use_as_albedo = true
	bar_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	bar_mat.no_depth_test = true
	bar_mat.render_priority = 10
	_hp_bar.material_override = bar_mat
	_hp_bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ui_pivot.add_child(_hp_bar)
	_badges = Node3D.new()
	_badges.name = "Badges"
	_badges.position.y = 0.16 + BADGE_RADIUS
	_ui_pivot.add_child(_badges)
	_name_label = Label3D.new()
	_name_label.name = "Name"
	_name_label.fixed_size = true
	_name_label.pixel_size = NAME_PIXEL_SIZE
	_name_label.font_size = 27
	_name_label.outline_size = 8
	_name_label.outline_modulate = Color(0.04, 0.04, 0.08, 0.95)
	_name_label.no_depth_test = true
	_name_label.render_priority = 15
	_ui_pivot.add_child(_name_label)
	_art = null
	_layout_art()
	_load_art()
	_load_figure()
	_update_name_visibility()
	_update_hp_bar()
	_update_state()
	_update_rings()
	_was_lying = _is_lying()
	_orient()
	_update_processing()


func _ring(color: Color, inner: float, outer: float, y: float) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = inner
	torus.outer_radius = outer
	torus.rings = 6
	torus.ring_segments = 48
	m.mesh = torus
	m.position.y = y
	m.scale.y = 0.35
	m.material_override = _ring_material(color)
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.visible = false
	add_child(m)
	return m


func _update_rings() -> void:
	_select_ring.visible = is_selected or is_dragging
	_turn_ring.visible = is_active_turn
	_update_name_visibility()


## Bar: dark background, fill coloured by HP, a blue temp-HP sliver above.
func _update_hp_bar() -> void:
	var w := maxf(0.8, base_radius * 2.0)
	var h := 0.1
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_bar_rect(st, -w * 0.5 - 0.015, -0.015, w + 0.03, h + 0.03, Color(0.0, 0.0, 0.0, 0.9), 0.0)
	_bar_rect(st, -w * 0.5, 0.0, w, h, Color(0.1, 0.12, 0.16, 0.98), 0.002)
	var ratio := hp_ratio()
	var col := Color("#22c55e")
	if ratio <= 0.25:
		col = Color("#ef4444")
	elif ratio <= 0.5:
		col = Color("#f59e0b")
	if ratio > 0.0:
		_bar_rect(st, -w * 0.5, 0.0, w * ratio, h, col, 0.004)
	if creature.hp_temp > 0:
		var tw := w * clampf(float(creature.hp_temp) / maxf(float(creature.hp_max), 1.0), 0.0, 1.0)
		_bar_rect(st, -w * 0.5, h + 0.012, tw, 0.03, Color("#5dade2"), 0.004)
	_hp_bar.mesh = st.commit()
	_hp_bar.visible = not creature.is_dead()


static func _bar_rect(st: SurfaceTool, x: float, y: float, w: float, h: float, color: Color, z: float) -> void:
	var pts := [Vector2(x, y), Vector2(x + w, y), Vector2(x + w, y + h), Vector2(x, y), Vector2(x + w, y + h), Vector2(x, y + h)]
	for p: Vector2 in pts:
		st.set_color(color)
		st.set_normal(Vector3.BACK)
		st.add_vertex(Vector3(p.x, p.y, z))


## Side colour (first condition tints it), lying / dead / hidden / invisible looks, badges.
func _update_state() -> void:
	var c := creature
	var side := PC_COLOR if c.is_player else NPC_COLOR
	if c.is_summon() and c.summon_color != "":
		side = Color.from_string(c.summon_color, side)
	if not c.conditions.is_empty():
		side = side.lerp(ConditionCatalog.color_of(c.conditions[0]), 0.45)
	_base_mat.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED if c.is_visible else BaseMaterial3D.TRANSPARENCY_ALPHA
	_base_mat.albedo_color = Color(side, 1.0 if c.is_visible else HIDDEN_ALPHA)
	var rim_mat := _rim.material_override as StandardMaterial3D
	rim_mat.transparency = _base_mat.transparency
	rim_mat.albedo_color = Color(side.lightened(0.45), _base_mat.albedo_color.a)
	_apply_art_look()
	_dead_mark.visible = c.is_dead()
	_name_label.text = c.name
	_name_label.modulate = Color(0.75, 0.75, 0.8) if c.is_dead() else Color.WHITE
	_rebuild_badges()
	_orient()
	var lying := _is_lying()
	var downed := _is_downed()
	if _animated_death() and lying and _was_lying and downed != _was_downed:
		_settle_animation(true)  # dying -> dead falls the rest of the way; dead -> dying (revived) sinks back
	if lying != _was_lying and is_inside_tree() and TokenDisplay.animated():
		if _animated_death():
			if lying:
				_play_fall(downed)
			else:
				_anim.play("idle", 0.25)
		elif lying:
			_play_motion(_thud, 0.6)
		else:
			_play_motion(_hop.bind(1, Vector3.ZERO), 0.35)
	elif lying != _was_lying:
		_settle_animation()
	_was_lying = lying
	_was_downed = downed


## Tint and transparency of the art: grey when dead, stone when petrified, translucent when
## Invisible or hidden from players (blended, since the alpha cut would discard it entirely).
func _apply_art_look() -> void:
	var c := creature
	var alpha := 1.0
	if c.has_condition("Invisible"):
		alpha = INVISIBLE_ALPHA
	if not c.is_visible:
		alpha *= HIDDEN_ALPHA
	var tint := Color.WHITE
	if c.is_dead():
		tint = Color(0.45, 0.45, 0.45)
	elif c.has_condition("Petrified"):
		tint = Color(0.6, 0.6, 0.65)
	_sprite.modulate = Color(tint, alpha)
	_sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD if alpha >= 0.99 else SpriteBase3D.ALPHA_CUT_DISABLED
	_apply_figure_look(tint, alpha)


## The figure's tint (a multiply overlay) and fade.
func _apply_figure_look(tint: Color, alpha: float) -> void:
	if _figure == null:
		return
	if tint == Color.WHITE:
		_fig_overlay = null
	else:
		_fig_overlay = _figure_overlay(tint, BaseMaterial3D.BLEND_MODE_MUL)
	for mi in TokenFigures.meshes_of(_figure):
		mi.material_overlay = _fig_overlay
		mi.transparency = 1.0 - alpha


## A PC at 0 HP, dying or stable: a rigged figure slumps instead of lying dead.
func _is_downed() -> bool:
	return creature.is_player and creature.hp <= 0 and not creature.is_dead()


## The death animation, stopping at the slump for a downed PC.
func _play_fall(downed: bool) -> void:
	if downed:
		_anim.play_section("death", 0.0, DOWNED_TIME, 0.1)
	else:
		_anim.play("death", 0.1)


func _is_lying() -> bool:
	for cond in LYING_CONDITIONS:
		if creature.has_condition(cond):
			return true
	return false


func _rebuild_badges() -> void:
	for child in _badges.get_children():
		_badges.remove_child(child)
		child.queue_free()
	var items: Array = ConditionCatalog.death_save_badges(creature) # [glyph, color]
	if not creature.is_visible:
		items.append(["👁", Color("#7f1d1d")])
	for cond in creature.conditions:
		items.append([ConditionCatalog.glyph_of(cond), ConditionCatalog.color_of(cond)])
	var extra := maxi(0, items.size() - MAX_BADGES)
	var shown: Array = items.slice(0, MAX_BADGES)
	if extra > 0:
		shown.append(["+%d" % extra, Color("#334155")])
	var n := shown.size()
	for i in n:
		var x := (i - (n - 1) * 0.5) * BADGE_STEP
		var disc := MeshInstance3D.new()
		disc.mesh = _badge_disc()
		disc.material_override = _badge_material(shown[i][1])
		disc.position = Vector3(x, 0.0, 0.0)
		disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_badges.add_child(disc)
		var glyph := Label3D.new()
		glyph.text = shown[i][0]
		glyph.font_size = 48
		glyph.pixel_size = BADGE_RADIUS * (1.55 if shown[i][0].length() < 2 else 1.1) / 48.0
		glyph.outline_size = 0
		glyph.no_depth_test = true
		glyph.render_priority = 12
		glyph.position = Vector3(x, 0.0, 0.006)
		_badges.add_child(glyph)


func _orient() -> void:
	if _art_pivot == null:
		return
	var lying := _is_lying()
	var tilt := clampf(-_cam_pitch, 0.0, 90.0) * TILT_FACTOR
	if lying:
		_art_pivot.rotation_degrees = Vector3(-90.0, _cam_yaw, 0.0)
		_sprite.position = Vector3(0.0, 0.015, 0.0)
		_dead_mark.position = Vector3(0.0, 0.0, 0.03)
		_ui_pivot.position.y = BASE_HEIGHT + 0.25
	else:
		_art_pivot.rotation_degrees = Vector3(-tilt, _cam_yaw, 0.0)
		_sprite.position = Vector3(0.0, art_h * 0.5, 0.0)
		_dead_mark.position = Vector3(0.0, art_h * 0.5, 0.02)
		# the plate sits above the leaning art's top edge
		_ui_pivot.position.y = BASE_HEIGHT + art_h * cos(deg_to_rad(tilt)) + 0.16
	if _figure != null:
		_orient_figure(lying)
	_ui_pivot.rotation_degrees = Vector3(-tilt, _cam_yaw, 0.0)
	_name_label.position = Vector3(0.0, 0.16 + (BADGE_RADIUS * 2.0 + 0.12 if _badges.get_child_count() > 0 else 0.0) + 0.06
		+ name_tier * NAME_TIER_STEP, 0.0)


## A figure faces the creature's facing (not the camera); lying, it rests on its back, feet toward its facing.
func _orient_figure(lying: bool) -> void:
	var h := _fig.height() * _fig_scale
	var yaw := creature.facing()
	if lying and _animated_death():
		lying = false
	if lying:
		var depth := _fig.size.z * _fig_scale
		_fig_pivot.rotation_degrees = Vector3(-90.0, yaw, 0.0)
		_fig_pivot.position = Vector3(0.0, BASE_HEIGHT + depth * 0.5, 0.0) \
			+ Vector3(0.0, 0.0, h * 0.5).rotated(Vector3.UP, deg_to_rad(yaw))
		_ui_pivot.position.y = BASE_HEIGHT + depth + 0.2
	else:
		_fig_pivot.rotation_degrees = Vector3(0.0, _fig_pivot.rotation_degrees.y if _walking else yaw, 0.0)
		_fig_pivot.position = Vector3(0.0, BASE_HEIGHT, 0.0)
		_ui_pivot.position.y = BASE_HEIGHT + h + 0.16


## World-space box around the figure (picking).
func _figure_box() -> AABB:
	var half := Vector3(_fig.size.x, 0.0, _fig.size.z) * 0.5 * _fig_scale
	var local := AABB(Vector3(-half.x, 0.0, -half.z), Vector3(half.x * 2.0, _fig.height() * _fig_scale, half.z * 2.0))
	return _fig_pivot.global_transform * local


## Red flash + shake; ends on the look the model has by then (it may have died meanwhile).
func _play_hit() -> void:
	if _sprite == null:
		return
	if _figure != null:
		_play_figure_hit()
		return
	if _hit_tween != null and _hit_tween.is_valid():
		_hit_tween.kill()
	_hit_tween = create_tween()
	_hit_tween.tween_property(_sprite, "modulate", Color(2.2, 0.4, 0.4, _sprite.modulate.a), 0.06)
	_hit_tween.tween_interval(0.18)
	_hit_tween.tween_callback(_apply_art_look)
	var shake := create_tween()
	shake.tween_property(_art_pivot, "position:x", 0.07, 0.04)
	shake.tween_property(_art_pivot, "position:x", -0.07, 0.04)
	shake.tween_property(_art_pivot, "position:x", 0.0, 0.04)


func _stop_move() -> void:
	if _move_tween != null and _move_tween.is_valid():
		_move_tween.kill()
	_move_tween = null
	if _walking:
		_walking = false
		if _anim != null:
			_anim.speed_scale = 1.0


func _load_art() -> void:
	var mode := TokenDisplay.outline_mode()
	_art_key = creature.token_path + "|" + mode
	TokenArt.request(creature.token_path, _on_art.bind(_art_key), mode)


func _on_art(art: TokenArt.Art, key: String) -> void:
	if key == _art_key and _sprite != null:
		_art = art
		_layout_art()


func _play_figure_hit() -> void:
	var flash := _figure_overlay(Color(0.7, 0.05, 0.05), BaseMaterial3D.BLEND_MODE_ADD)
	for mi in TokenFigures.meshes_of(_figure):
		mi.material_overlay = flash
	if _hit_tween != null and _hit_tween.is_valid():
		_hit_tween.kill()
	_hit_tween = create_tween()
	_hit_tween.tween_interval(0.24)
	_hit_tween.tween_callback(_apply_art_look)
	var shake := create_tween()
	shake.tween_property(_fig_pivot, "position:x", 0.07, 0.04)
	shake.tween_property(_fig_pivot, "position:x", -0.07, 0.04)
	shake.tween_property(_fig_pivot, "position:x", 0.0, 0.04)


func _load_figure() -> void:
	var path := creature.token_path
	if not TokenDisplay.figures_enabled() or not TokenFigures.has_figure(path):
		_set_figure(null)
		return
	TokenFigures.request(path, func(fig: TokenFigures.Figure) -> void:
		if _sprite != null and creature != null and creature.token_path == path:
			_set_figure(fig))


func _set_figure(fig: TokenFigures.Figure) -> void:
	if _figure != null:
		_figure.queue_free()
		_figure = null
	_fig = fig
	_anim = null
	if fig != null:
		_figure = fig.instance()
		_fig_pivot.add_child(_figure)
		for mi in TokenFigures.meshes_of(_figure):
			mi.layers = Vision3D.MINI_LAYER
		_bind_animations()
	_layout_art()
	_apply_art_look()


func _on_art_setting(what: StringName) -> void:
	if _sprite == null:
		return
	if what == &"figures":
		_load_figure()
	elif what == &"outline":
		_load_art() # the current art stays until the new one is ready
	elif what == &"mini_size":
		_layout_art()
	elif what == &"animated":
		_rest()
		_settle_animation()
		_art_pivot.scale = Vector3.ONE
		_fig_pivot.scale = Vector3.ONE
		_update_processing()


## Sizes the figure (TokenDisplay.mini_box: size class, token_scale, "Mini size") from the drawn part of its art.
func _layout_art() -> void:
	var has_art := _art != null
	_image = _art.image if has_art else null
	_art_rect = _art.content if has_art else Rect2i()
	var aspect := _fig.aspect() if _fig != null else (_art.aspect() if has_art else DEFAULT_ASPECT)
	var box := TokenDisplay.mini_box(creature, aspect)
	art_w = box.x
	art_h = box.y
	if _fig != null:
		_fig_scale = art_h / _fig.height()
		_figure.scale = Vector3.ONE * _fig_scale
	_sprite.visible = has_art and _fig == null
	if has_art:
		_sprite.texture = _art.texture
		_sprite.region_rect = Rect2(_art_rect)
		_sprite.pixel_size = art_w / maxf(1.0, float(_art_rect.size.x))
	_dead_mark.pixel_size = minf(art_w, art_h) * 0.8 / 96.0
	_orient()


static func _figure_overlay(tint: Color, blend: BaseMaterial3D.BlendMode) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.blend_mode = blend
	m.albedo_color = tint
	return m


static func _ring_material(color: Color) -> StandardMaterial3D:
	var key := color.to_html()
	if _ring_materials.has(key):
		return _ring_materials[key]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color
	_ring_materials[key] = m
	return m


static func _badge_disc() -> ArrayMesh:
	if _disc_mesh != null:
		return _disc_mesh
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 24:
		var a := TAU * i / 24.0
		var b := TAU * (i + 1) / 24.0
		for p: Vector2 in [Vector2.ZERO, Vector2(cos(a), sin(a)) * BADGE_RADIUS, Vector2(cos(b), sin(b)) * BADGE_RADIUS]:
			st.set_normal(Vector3.BACK)
			st.add_vertex(Vector3(p.x, p.y, 0.0))
	_disc_mesh = st.commit()
	return _disc_mesh


static func _badge_material(color: Color) -> StandardMaterial3D:
	var key := color.to_html()
	if _badge_materials.has(key):
		return _badge_materials[key]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(color, 0.95)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = true
	m.render_priority = 11
	_badge_materials[key] = m
	return m
