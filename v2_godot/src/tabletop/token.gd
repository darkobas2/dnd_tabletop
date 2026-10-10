class_name TokenItem
extends Node2D

## Creature token (render only): footprint-sized base disc, art sized by size class (TokenDisplay), HP bar and
## name / condition overlay as child nodes, vision light attached by the fog manager. Pointer input
## is handled by the controller; model changes arrive through refresh(what). Redraws only on change;
## the active-turn aura is the only per-frame animation, and only on that one token.

const HIDDEN_ALPHA := 0.45
const PC_COLOR := Color("#3b82f6")
const NPC_COLOR := Color("#dc2626")
const DEAD_COLOR := Color("#6b7280")
const SELECT_COLOR := Color("#f59e0b")
const ACTIVE_COLOR := Color("#4ade80")

var creature: CreatureState
var geometry: GridGeometry = GridGeometry.new()
var sprite: Sprite2D
var hp_bar: TokenHpBar
var overlay: TokenOverlay
var light: PointLight2D = null
var base_size_px: float = 64.0
## 1 / camera zoom: keeps text, badges and ring widths at a constant screen size.
var view_scale: float = 1.0
var is_dragging: bool = false
var is_selected: bool = false
var is_active_turn: bool = false
var prev_hp: int = 10

var _art_scale: Vector2 = Vector2.ONE
var _art: TokenArt.Art = null
var _art_path: String = ""
var _art_mode: StringName = &""
## The token image could not be read: the base shows the creature's initials instead.
var _art_missing: bool = false
var _aura_phase: float = 0.0
var _hop: Tween = null
var _squash: Tween = null


func _init(c: CreatureState = null) -> void:
	creature = c if c != null else CreatureState.new()
	prev_hp = creature.hp
	sprite = Sprite2D.new()
	sprite.name = "Art"
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	add_child(sprite)
	hp_bar = TokenHpBar.new(self)
	add_child(hp_bar)
	overlay = TokenOverlay.new(self)
	add_child(overlay)


func _ready() -> void:
	set_process(is_active_turn) # the engine enables _process at READY; only the active token needs it


func _enter_tree() -> void:
	if not TokenDisplay.events.changed.is_connected(_on_art_setting):
		TokenDisplay.events.changed.connect(_on_art_setting)


func _exit_tree() -> void:
	if TokenDisplay.events.changed.is_connected(_on_art_setting):
		TokenDisplay.events.changed.disconnect(_on_art_setting)


func setup(c: CreatureState, geo: GridGeometry) -> void:
	creature = c
	prev_hp = c.hp
	set_geometry(geo)
	_load_art()
	_apply_state()


## Re-lays out the token for a new grid (map size known, grid changed).
func set_geometry(geo: GridGeometry) -> void:
	geometry = geo
	base_size_px = geo.cell_px * creature.get_footprint()
	if not is_dragging:
		position = cell_position()
	_rescale_art()
	_redraw_all()


## World position of the footprint center for the creature's current cell.
func cell_position() -> Vector2:
	return geometry.footprint_center(creature.position, creature.get_footprint())


## Model changed (EncounterState.creature_changed): &"hp", &"conditions", &"position",
## &"visibility", &"initiative", &"stats".
func refresh(what: StringName) -> void:
	match what:
		&"hp":
			var diff := creature.hp - prev_hp
			if diff < 0:
				show_floating_text("%d" % diff, Color("#ef4444"))
				play_hit_shake()
				play_hit_flash()
			elif diff > 0:
				show_floating_text("+%d" % diff, Color("#10b981"))
			prev_hp = creature.hp
		&"position":
			if not is_dragging:
				hop_to(cell_position())
		&"stats":
			base_size_px = geometry.cell_px * creature.get_footprint()
			_load_art()
			_rescale_art()
			if not is_dragging:
				position = cell_position()
	_apply_state()


func set_view_scale(s: float) -> void:
	if is_equal_approx(s, view_scale):
		return
	view_scale = s
	_redraw_all()


func set_name_visible(on: bool) -> void:
	overlay.name_visible = on
	overlay.queue_redraw()


func set_selected(on: bool) -> void:
	if on != is_selected:
		is_selected = on
		queue_redraw()


func set_active_turn(on: bool) -> void:
	if on == is_active_turn:
		return
	is_active_turn = on
	set_process(on) # the aura pulse is the only per-frame work, on one token
	queue_redraw()
	overlay.queue_redraw()


func begin_drag() -> void:
	if _hop != null and _hop.is_valid():
		_hop.kill() # grabbed mid-hop: start from the model's cell
		position = cell_position()
	if _squash != null and _squash.is_valid():
		_squash.kill()
	is_dragging = true
	z_index = 20
	_squash = create_tween()
	_squash.tween_property(sprite, "scale", _art_scale * 1.14, 0.1).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	queue_redraw()


func end_drag() -> void:
	is_dragging = false
	z_index = 0
	queue_redraw()


## Animated move of the token to [param target] (world), with a small squash.
func hop_to(target: Vector2) -> void:
	if _hop != null and _hop.is_valid():
		_hop.kill()
	if _squash != null and _squash.is_valid():
		_squash.kill()
	_hop = create_tween()
	_hop.tween_property(self, "position", target, 0.18).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_squash = create_tween()
	_squash.tween_property(sprite, "scale", _art_scale * Vector2(1.18, 0.82), 0.08)
	_squash.tween_property(sprite, "scale", _art_scale, 0.14).set_trans(Tween.TRANS_BOUNCE)


## True when world point [param world_pos] is on the token's base.
func hit_test(world_pos: Vector2) -> bool:
	return is_visible_in_tree() and to_local(world_pos).length() <= base_size_px * 0.52


## PC blue, NPC red, summon = its summon_color, Dead grey.
func base_color() -> Color:
	if creature.is_dead():
		return DEAD_COLOR
	if creature.is_summon() and creature.summon_color != "":
		return Color.from_string(creature.summon_color, NPC_COLOR)
	return PC_COLOR if creature.is_player else NPC_COLOR


func _draw() -> void:
	var r := base_size_px * 0.5 * 0.96
	var alpha := 1.0 if creature.is_visible else HIDDEN_ALPHA
	var col := base_color()
	if is_dragging:
		draw_circle(Vector2(r * 0.08, r * 0.14), r * 1.02, Color(0, 0, 0, 0.35 * alpha))
	draw_circle(Vector2.ZERO, r, Color(col, (0.75 if _art_missing else 0.38) * alpha))
	draw_arc(Vector2.ZERO, r, 0.0, TAU, 48, Color(col.lightened(0.25), 0.9 * alpha), 2.0 * view_scale)
	if _art_missing:
		var font := ThemeDB.fallback_font
		var size := maxi(8, int(base_size_px * 0.42))
		var text := initials()
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, -1, size).x
		draw_string(font, Vector2(-w * 0.5, size * 0.36), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(1, 1, 1, alpha))
	if is_selected:
		draw_arc(Vector2.ZERO, r + 3.0 * view_scale, 0.0, TAU, 48, SELECT_COLOR, 3.0 * view_scale)
	if is_active_turn:
		# Outside the selection ring, so a selected active creature shows both.
		var pulse := 0.5 + 0.5 * sin(_aura_phase * 4.0)
		var gap := 8.0 if is_selected else 3.0
		draw_arc(Vector2.ZERO, r + (gap + 2.0 * pulse) * view_scale, 0.0, TAU, 48,
			Color(ACTIVE_COLOR, 0.55 + 0.45 * pulse), 3.0 * view_scale)
		draw_arc(Vector2.ZERO, r + (gap + 5.0 + 2.0 * pulse) * view_scale, 0.0, TAU, 48,
			Color(ACTIVE_COLOR, 0.18 + 0.12 * pulse), 4.0 * view_scale)


## Up to two letters from the creature's name ("Giant Rat" -> "GR"), for tokens without art.
func initials() -> String:
	var out := ""
	for word in creature.name.split(" ", false):
		if word[0].to_upper() == word[0].to_lower():
			continue # skip numbers and symbols ("Goblin 2" -> "G")
		out += word[0].to_upper()
		if out.length() == 2:
			break
	return out if out != "" else "?"


func _process(delta: float) -> void:
	_aura_phase += delta
	queue_redraw()


func show_floating_text(text_val: String, color: Color) -> void:
	var lbl := Label.new()
	lbl.text = text_val
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	lbl.add_theme_constant_override("outline_size", 6)
	lbl.add_theme_font_size_override("font_size", 24)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.size = Vector2(120, 32)
	lbl.scale = Vector2(view_scale, view_scale)
	# Starts beside the name pill and rises; the number stays readable across the table.
	lbl.position = Vector2(-60.0 * view_scale, -base_size_px * 0.5 - 54.0 * view_scale)
	lbl.z_index = 30
	add_child(lbl)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(lbl, "position:y", lbl.position.y - 40.0 * view_scale, 1.1).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(lbl, "modulate:a", 0.0, 1.1).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.chain().tween_callback(lbl.queue_free)


func play_hit_shake() -> void:
	var tw := create_tween()
	for x: float in [6.0, -6.0, 3.0, 0.0]:
		tw.tween_property(sprite, "position:x", x * view_scale, 0.04)


func play_hit_flash() -> void:
	var tw := create_tween()
	tw.tween_property(sprite, "modulate", Color(2.5, 0.35, 0.35), 0.08)
	tw.tween_property(sprite, "modulate", Color.WHITE, 0.14)


func _apply_state() -> void:
	var alpha := 1.0 if creature.is_visible else HIDDEN_ALPHA
	sprite.self_modulate = Color(0.55, 0.55, 0.55, alpha) if creature.is_dead() else Color(1, 1, 1, alpha)
	_redraw_all()


func _redraw_all() -> void:
	queue_redraw()
	hp_bar.queue_redraw()
	overlay.queue_redraw()


func _load_art() -> void:
	var mode := TokenDisplay.outline_mode()
	if creature.token_path == _art_path and mode == _art_mode and (sprite.texture != null or _art_missing):
		return
	if creature.token_path != _art_path:
		sprite.texture = null # another picture: the old one must not show meanwhile
		_art = null
	_art_path = creature.token_path
	_art_mode = mode
	_art_missing = false
	TokenArt.request(_art_path, _on_art.bind(_art_path, mode), mode)


func _on_art(art: TokenArt.Art, path: String, mode: StringName) -> void:
	if path != _art_path or mode != _art_mode:
		return
	_art = art
	_art_missing = art == null
	sprite.texture = art.texture if art != null else null
	_rescale_art()
	queue_redraw()


func _on_art_setting(what: StringName) -> void:
	if what == &"outline":
		_load_art()


## The drawn part of the art spans TokenDisplay.content_cells_2d cells, centered on the token.
func _rescale_art() -> void:
	if _art == null or sprite.texture == null:
		return
	var longest := float(maxi(1, maxi(_art.content.size.x, _art.content.size.y)))
	var f := TokenDisplay.content_cells_2d(creature) * geometry.cell_px / longest
	_art_scale = Vector2(f, f)
	sprite.scale = _art_scale
	sprite.offset = Vector2(_art.image.get_size()) * 0.5 - Rect2(_art.content).get_center()
