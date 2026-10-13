class_name TokenOverlay
extends Node2D

## Name pill, a dying PC's death saves (✓n ✗n), condition badges (ConditionCatalog glyphs on colored circles, up to
## 6 + "+N"), the ✕ of a dead creature and the eye-slash of one hidden from players. Text and badges keep a constant
## screen size (view_scale = 1 / zoom). Unshaded, so the DM reads it through fog darkness.

const MAX_BADGES := 6
const BADGE_PX := 18.0
const NAME_FONT_PX := 12
const NAME_MAX_PX := 150.0
const ACTIVE_COLOR := Color("#4ade80")

static var _pill_style: StyleBoxFlat = null

var token: TokenItem
var name_visible: bool = true
var _fit_name: String = ""   # last name trimmed to NAME_MAX_PX
var _fit_source: String = ""


func _init(p_token: TokenItem) -> void:
	token = p_token
	name = "Overlay"
	var mat := CanvasItemMaterial.new()
	mat.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	material = mat


## Badges shown for [param conditions]: names drawn, then the overflow count.
static func badge_layout(conditions: Array) -> Dictionary:
	var shown := conditions.slice(0, MAX_BADGES)
	return {"shown": shown, "overflow": maxi(0, conditions.size() - shown.size())}


func _draw() -> void:
	var c := token.creature
	var s := token.view_scale
	var r := token.base_size_px * 0.5
	var screen_r := r / s
	var font := ThemeDB.fallback_font
	# Screen-pixel space around the token center.
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(s, s))
	if name_visible:
		_draw_name(font, screen_r)
	_draw_badges(font, screen_r)
	if not c.is_visible:
		_draw_hidden_badge(font, screen_r)
	draw_set_transform(Vector2.ZERO)
	if c.is_dead():
		var k := r * 0.5
		var red := Color(0.95, 0.15, 0.15, 0.92)
		draw_line(Vector2(-k, -k), Vector2(k, k), red, 4.0 * s)
		draw_line(Vector2(-k, k), Vector2(k, -k), red, 4.0 * s)


## The name trimmed with an ellipsis to NAME_MAX_PX, so long names cannot cover the neighbours.
func fitted_name(font: Font) -> String:
	var full := token.creature.name
	if full == _fit_source:
		return _fit_name
	var text := full
	if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, NAME_FONT_PX).x > NAME_MAX_PX:
		while text.length() > 1 and font.get_string_size(text + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, NAME_FONT_PX).x > NAME_MAX_PX:
			text = text.left(text.length() - 1)
		text = text.strip_edges() + "…"
	_fit_source = full
	_fit_name = text
	return text


func _draw_name(font: Font, screen_r: float) -> void:
	var text := fitted_name(font)
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, -1, NAME_FONT_PX)
	var pill := Rect2(Vector2(-sz.x * 0.5 - 6.0, -screen_r - sz.y - 12.0), Vector2(sz.x + 12.0, sz.y + 6.0))
	var style := _style()
	style.border_color = ACTIVE_COLOR if token.is_active_turn else Color(0.35, 0.42, 0.55, 0.85)
	style.draw(get_canvas_item(), pill)
	var col := ACTIVE_COLOR if token.is_active_turn else Color(0.96, 0.97, 1.0)
	if not token.creature.is_visible:
		col.a = 0.8
	draw_string(font, pill.position + Vector2(6.0, 3.0 + sz.y * 0.78), text, HORIZONTAL_ALIGNMENT_LEFT, -1, NAME_FONT_PX, col)


func _draw_badges(font: Font, screen_r: float) -> void:
	var saves := ConditionCatalog.death_save_badges(token.creature)
	var layout := badge_layout(token.creature.conditions)
	var shown: Array = layout["shown"]
	var overflow: int = layout["overflow"]
	if shown.is_empty() and saves.is_empty():
		return
	var step := BADGE_PX + 2.0
	var save_w := BADGE_PX + 8.0
	var extra_w := 0.0 if overflow == 0 else BADGE_PX + 8.0
	var total := saves.size() * (save_w + 2.0) + shown.size() * step - 2.0 + (2.0 + extra_w if overflow > 0 else 0.0)
	var x := -total * 0.5
	var y := screen_r + 3.0 + TokenHpBar.BAR_H_PX + 5.0 + BADGE_PX * 0.5
	for mark: Array in saves:
		var pill := Rect2(Vector2(x, y - BADGE_PX * 0.5), Vector2(save_w, BADGE_PX))
		draw_rect(pill, mark[1])
		draw_rect(pill, Color(0.05, 0.05, 0.08, 0.9), false, 1.0)
		draw_string(font, pill.position + Vector2(0.0, 13.0), mark[0], HORIZONTAL_ALIGNMENT_CENTER, save_w, 12, Color.WHITE)
		x += save_w + 2.0
	x += BADGE_PX * 0.5
	for cond: String in shown:
		var col := ConditionCatalog.color_of(cond)
		draw_circle(Vector2(x, y), BADGE_PX * 0.5, col)
		draw_arc(Vector2(x, y), BADGE_PX * 0.5, 0.0, TAU, 24, Color(0.05, 0.05, 0.08, 0.9), 1.0)
		draw_string(font, Vector2(x - BADGE_PX * 0.5, y + 4.5), ConditionCatalog.glyph_of(cond),
			HORIZONTAL_ALIGNMENT_CENTER, BADGE_PX, 12, Color.WHITE)
		x += step
	if overflow > 0:
		var pill := Rect2(Vector2(x - BADGE_PX * 0.5, y - BADGE_PX * 0.5), Vector2(extra_w, BADGE_PX))
		var style := _style()
		style.border_color = Color(0.35, 0.42, 0.55, 0.85)
		style.draw(get_canvas_item(), pill)
		draw_string(font, pill.position + Vector2(0.0, 12.0), "+%d" % overflow, HORIZONTAL_ALIGNMENT_CENTER, extra_w, 11, Color.WHITE)


func _draw_hidden_badge(font: Font, screen_r: float) -> void:
	var c := Vector2(screen_r * 0.72, -screen_r * 0.72)
	draw_circle(c, 10.0, Color(0.12, 0.14, 0.2, 0.95))
	draw_arc(c, 10.0, 0.0, TAU, 24, Color(0.8, 0.85, 0.95, 0.9), 1.0)
	draw_string(font, c + Vector2(-10.0, 4.5), String.chr(0x1F441), HORIZONTAL_ALIGNMENT_CENTER, 20.0, 11, Color.WHITE)
	draw_line(c + Vector2(-7.0, 7.0), c + Vector2(7.0, -7.0), Color(0.95, 0.25, 0.25, 0.95), 2.0)


static func _style() -> StyleBoxFlat:
	if _pill_style == null:
		_pill_style = StyleBoxFlat.new()
		_pill_style.bg_color = Color(0.06, 0.08, 0.12, 0.9)
		_pill_style.set_border_width_all(1)
		_pill_style.set_corner_radius_all(5)
	return _pill_style
