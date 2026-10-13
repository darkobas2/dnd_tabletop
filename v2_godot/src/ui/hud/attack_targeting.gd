class_name AttackTargeting
extends Control

## "⚔ Attack…" on the map: a line from the attacker to the creature under the pointer and a tag with what the attack
## window would say (distance, range, ▲ / ▼, cover), a ring on every creature (green in reach, red not). The view
## feeds hover() and asks pick(); a click opens the attack window on that target.

## A target was clicked (the HUD opens the attack window).
signal picked(attacker_id: String, target_id: String)

const OK_COLOR := Color(0.35, 0.9, 0.45)
const WARN_COLOR := Color(1.0, 0.75, 0.25)
const BAD_COLOR := Color(1.0, 0.35, 0.3)

var active := false
var attacker: CreatureState = null
var hovered: CreatureState = null
## func(id: String) -> Variant: the creature's screen point (null when off screen).
var screen_of := Callable()
var options: Array[Dictionary] = []

var _enc: EncounterState
var _exh: Dictionary = {}
var _cursor := Vector2.ZERO
var _read: Dictionary = {}
var _tag: PanelContainer
var _tag_label: Label


func _init() -> void:
	name = "AttackTargeting"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_tag = PanelContainer.new()
	_tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tag.z_index = 100 # above the dock and panels
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.07, 0.1, 0.88)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(8)
	sb.border_width_left = 3
	_tag.add_theme_stylebox_override("panel", sb)
	_tag_label = Label.new()
	_tag.add_child(_tag_label)
	add_child(_tag)


## Starts targeting for [param who] with its attacks [param opts] ([param exh]: its exhaustion effects).
func begin(enc: EncounterState, who: CreatureState, opts: Array[Dictionary], exh: Dictionary = {}) -> void:
	_enc = enc
	attacker = who
	options = opts
	_exh = exh
	hovered = null
	_read = {}
	active = true
	visible = true
	_tag.visible = false
	Input.set_default_cursor_shape(Input.CURSOR_CROSS)
	queue_redraw()


func end() -> void:
	if not active:
		return
	active = false
	visible = false
	attacker = null
	hovered = null
	_enc = null
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)


## The pointer is at [param cursor] over [param c] (null: no creature).
func hover(cursor: Vector2, c: CreatureState) -> void:
	if not active:
		return
	_cursor = cursor
	if c == attacker or (c != null and c.is_dead()):
		c = null
	if c != hovered:
		hovered = c
		_read = describe(c) if c != null else {}
		_tag_label.text = str(_read.get("text", ""))
		_tag.visible = c != null
		(_tag.get_theme_stylebox("panel") as StyleBoxFlat).border_color = _read.get("color", OK_COLOR)
	queue_redraw()


## A click on [param c]: true when it was a target (picked follows).
func pick(c: CreatureState) -> bool:
	if not active or c == null or c == attacker or c.is_dead():
		return false
	var who := attacker.id
	end()
	picked.emit(who, c.id)
	return true


## {text, color, attack (index)} for attacking [param t]: the first attack that reaches it.
func describe(t: CreatureState) -> Dictionary:
	var i := AttackDialog.first_reaching(options, attacker, t)
	var o: Dictionary = options[i] if i < options.size() else {}
	var r := AttackDialog.read_target(_enc, attacker, t, o, _exh)
	var d := AttackMath.distance_ft(attacker, t)
	var lines := PackedStringArray(["%s · %d ft · AC %d" % [t.name, d, t.ac]])
	if not o.is_empty():
		lines.append("%s  (%s)" % [o["name"], AttackMath.summary(o)])
	for n: String in r["notes"]:
		lines.append(n)
	if AttackMath.same_side(attacker, t):
		lines.append("⚠ on %s's side" % attacker.name)
	var sit: Dictionary = r["situation"]
	var rr: Dictionary = r["in_range"]
	var color := OK_COLOR
	if not rr["ok"] or r["cover"] == "total" or str(sit.get("blocked", "")) != "":
		color = BAD_COLOR
	elif rr["long"] or str(sit.get("mode", "")) == "dis" or r["cover"] != "":
		color = WARN_COLOR
	return {"text": "\n".join(lines), "color": color, "attack": i}


## Whether any of the attacks reaches [param t] (the ring colour).
func reaches(t: CreatureState) -> bool:
	return ring_color(t) != BAD_COLOR


## Green: an attack reaches [param t] at normal range; amber: only at long range; red: none.
func ring_color(t: CreatureState) -> Color:
	if options.is_empty():
		return OK_COLOR
	var d := AttackMath.distance_ft(attacker, t)
	var color := BAD_COLOR
	for o in options:
		if str(o.get("kind")) == "save":
			continue
		var r: Dictionary = AttackMath.in_range(o, d)
		if r["ok"] and not r["long"]:
			return OK_COLOR
		if r["ok"]:
			color = WARN_COLOR
	return color


func _process(_delta: float) -> void:
	if active:
		queue_redraw() # the camera may move while aiming


func _draw() -> void:
	if not active or attacker == null or not screen_of.is_valid() or _enc == null:
		return
	var from: Variant = screen_of.call(attacker.id)
	for c in _enc.creatures:
		if c == attacker or c.is_dead() or not c.is_visible and c != hovered:
			continue
		var p: Variant = screen_of.call(c.id)
		if p != null:
			draw_arc(p, 14.0, 0.0, TAU, 28, ring_color(c) * Color(1, 1, 1, 0.7), 2.0, true)
	if from != null:
		draw_arc(from, 18.0, 0.0, TAU, 32, Color(1, 1, 1, 0.85), 2.5, true)
	var to: Variant = screen_of.call(hovered.id) if hovered != null else _cursor
	if from != null and to != null:
		var col: Color = _read.get("color", Color(1, 1, 1, 0.6)) if hovered != null else Color(1, 1, 1, 0.5)
		draw_dashed_line(from, to, col, 3.0, 10.0, true, true)
		if hovered != null:
			draw_arc(to, 20.0, 0.0, TAU, 32, col, 3.0, true)
	if _tag.visible:
		var size := _tag.get_combined_minimum_size()
		var pos := _cursor + Vector2(22, 18)
		var view := get_viewport_rect().size
		pos.x = minf(pos.x, view.x - size.x - 8)
		pos.y = minf(pos.y, view.y - size.y - 8)
		_tag.position = pos
		_tag.size = size
