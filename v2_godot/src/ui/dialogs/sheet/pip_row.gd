class_name PipRow
extends Control

## A row of clickable pips, [member filled] of [member total] filled from the left: a filled pip clicked empties it and
## those after it, an empty one fills it and those before it (spell slots show what is left, death saves what counts).

signal value_changed(filled: int)

const PIP := 15.0
const GAP := 5.0

var total: int = 0
var filled: int = 0
var editable: bool = true
var fill_color: Color = ThemeBuilder.GOLD
var ring_color: Color = ThemeBuilder.TEXT_FAINT

var _hover := -1


func _init(p_total: int = 0, p_filled: int = 0, color: Color = ThemeBuilder.GOLD) -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	fill_color = color
	set_counts(p_total, p_filled)


func set_counts(p_total: int, p_filled: int) -> void:
	var t := maxi(0, p_total)
	var f := clampi(p_filled, 0, t)
	if t == total and f == filled:
		return
	total = t
	filled = f
	update_minimum_size()
	queue_redraw()


## The new filled count after a click on pip [param index] (out of the row: unchanged).
static func clicked(filled_now: int, count: int, index: int) -> int:
	return count - CharacterEdits.pip_click(count - filled_now, count, index)


func _get_minimum_size() -> Vector2:
	return Vector2(maxf(0.0, total * (PIP + GAP) - GAP), PIP + 6.0)


func _draw() -> void:
	var y := size.y / 2.0
	var r := PIP / 2.0
	for i in total:
		var c := Vector2(i * (PIP + GAP) + r, y)
		if i < filled:
			draw_circle(c, r - 1.0, fill_color)
			draw_arc(c, r - 1.0, 0.0, TAU, 24, fill_color.lightened(0.35), 1.2, true)
		else:
			draw_circle(c, r - 1.5, Color(0, 0, 0, 0.35))
			draw_arc(c, r - 1.5, 0.0, TAU, 24, ring_color, 1.5, true)
		if i == _hover and editable:
			draw_arc(c, r + 1.5, 0.0, TAU, 24, ThemeBuilder.GOLD_HOVER, 1.5, true)


func _gui_input(event: InputEvent) -> void:
	var mm := event as InputEventMouseMotion
	if mm != null:
		var h := _index_at(mm.position.x)
		if h != _hover:
			_hover = h
			queue_redraw()
		return
	var mb := event as InputEventMouseButton
	if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT or not editable:
		return
	var i := _index_at(mb.position.x)
	if i < 0:
		return
	accept_event()
	press(i)


## A click on pip [param index].
func press(index: int) -> void:
	var now := clicked(filled, total, index)
	if now == filled:
		return
	filled = now
	queue_redraw()
	value_changed.emit(filled)


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT and _hover >= 0:
		_hover = -1
		queue_redraw()


func _index_at(x: float) -> int:
	var i := floori(x / (PIP + GAP))
	return i if i >= 0 and i < total and x - i * (PIP + GAP) <= PIP else -1
