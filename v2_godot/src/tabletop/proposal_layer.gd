class_name ProposalLayer
extends Node2D

## The phones' aimed areas waiting for the DM as dashed, labelled templates (decision D28: never on other screens); a
## label stays on the screen, clear of the HUD's side panels.

const FONT_SIZE := 13

## [{pid, label, effect: MapEffect, caster, adjusting}]
var ghosts: Array[Dictionary] = []

var _pv: Node = null
var _view := Transform2D()


func _ready() -> void:
	set_process(false)
	_pv = get_node_or_null(^"/root/PlayerView")
	if _pv != null:
		_pv.connect("requests_changed", refresh)
	refresh()


func _exit_tree() -> void:
	if _pv != null and _pv.is_connected("requests_changed", refresh):
		_pv.disconnect("requests_changed", refresh)


func refresh() -> void:
	ghosts.clear()
	var reqs: Object = _pv.get("requests") if _pv != null else null
	if reqs != null:
		ghosts.assign(reqs.call("ghosts"))
	set_process(not ghosts.is_empty())
	queue_redraw()


# Lines and labels keep their size and place on screen: redrawn when the camera moves.
func _process(_delta: float) -> void:
	var view := get_global_transform_with_canvas()
	if not view.is_equal_approx(_view):
		_view = view
		queue_redraw()


func _draw() -> void:
	var s := get_node_or_null(^"/root/Session")
	var enc: EncounterState = s.get("encounter") if s != null else null
	if enc == null or enc.geometry == null or ghosts.is_empty():
		return
	var geo := enc.geometry
	var view := get_global_transform_with_canvas()
	var inv := 1.0 / maxf(0.01, view.get_scale().x)
	var font := ThemeDB.fallback_font
	var clear := _clear_span()
	for g in ghosts:
		var e: MapEffect = g["effect"]
		var col := Color.from_string(e.color, Color("#ff4500"))
		var at := geo.cells_to_world(e.get_center())
		var pts := EffectShapes.outline_of(e, geo.cell_px)
		for i in pts.size():
			pts[i] += at
		draw_colored_polygon(pts, Color(col, 0.12))
		for i in pts.size():
			draw_dashed_line(pts[i], pts[(i + 1) % pts.size()], Color(col.lightened(0.2), 0.95), 2.0 * inv, 8.0 * inv)
		var top := EffectShapes.bounds(pts)
		var text := "📱 " + str(g["label"])
		var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE)
		draw_set_transform(Vector2(top.get_center().x, top.position.y), 0.0, Vector2(inv, inv))
		var pill := Rect2(Vector2(-sz.x * 0.5 - 6.0, -sz.y - 12.0), Vector2(sz.x + 12.0, sz.y + 6.0))
		var left := (view * Vector2(top.get_center().x, top.position.y)).x + pill.position.x
		pill.position.x += clampf(left, clear.x, maxf(clear.x, clear.y - pill.size.x)) - left
		draw_rect(pill, Color(0.06, 0.08, 0.12, 0.9), true)
		draw_rect(pill, Color(col, 0.9), false, 1.0)
		draw_string(font, pill.position + Vector2(6.0, 3.0 + sz.y * 0.78), text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, Color(1, 1, 1))
		draw_set_transform(Vector2.ZERO)


## The screen's x span a label may use: the viewport less the HUD's panels along the left and right edges.
func _clear_span() -> Vector2:
	var vp := get_viewport_rect()
	var span := Vector2(vp.position.x + 4.0, vp.end.x - 4.0)
	var scene := get_tree().current_scene if is_inside_tree() else null
	var hud: Object = scene.get("hud") if scene != null else null
	if hud == null or not hud.has_method("get_blocking_rects"):
		return span
	for r: Rect2 in hud.call("get_blocking_rects"):
		if r.size.y < vp.size.y * 0.5:
			continue # the top bar
		if r.get_center().x < vp.get_center().x:
			span.x = maxf(span.x, r.end.x + 4.0)
		else:
			span.y = minf(span.y, r.position.x - 4.0)
	return span
