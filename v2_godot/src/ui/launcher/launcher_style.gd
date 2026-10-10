class_name LauncherStyle
extends RefCounted

## Launcher additions to the app theme (ThemeBuilder): card, row, badge and button variations.

const BG := Color("#0e1015")
const BG_TOP := Color("#171a24")
const SURFACE := Color("#1a1d26")
const SURFACE_LIGHT := Color("#242836")
const SURFACE_HOVER := Color("#2d3345")
const FIELD := Color("#14161f")
const BORDER := Color("#32384a")
const GOLD := Color("#f59e0b")
const GOLD_HOVER := Color("#fbbf24")
const TEXT := Color("#f1f5f9")
const TEXT_DIM := Color("#94a3b8")
const TEXT_FAINT := Color("#64748b")
const SUCCESS := Color("#4ade80")
const WARN := Color("#fbbf24")
const DANGER := Color("#f87171")
const INFO := Color("#7dd3fc")
const PC_BLUE := Color("#60a5fa")
const NPC_RED := Color("#f87171")
## Allies of the party (a campaign encounter's "ally" creatures).
const ALLY_GREEN := Color("#4ade80")


static var _icons: Dictionary = {}


## The launcher's own copy of the app theme (a larger base font; the shared theme the tables use
## stays as ThemeBuilder made it).
static func build() -> Theme:
	var th: Theme = ThemeBuilder.create_theme().duplicate()
	th.default_font_size = maxi(th.default_font_size, 14)
	_cards(th)
	_buttons(th)
	_panels(th)
	_labels(th)
	_fields(th)
	return th


## Small white icons drawn in code ("cross", "check"): no glyph lookup, tinted by the control.
static func icon(kind: StringName, px: int = 14) -> Texture2D:
	var key := "%s|%d" % [kind, px]
	if _icons.has(key):
		return _icons[key]
	var segments: Array = []
	match kind:
		&"cross":
			segments = [[Vector2(0.22, 0.22), Vector2(0.78, 0.78)], [Vector2(0.78, 0.22), Vector2(0.22, 0.78)]]
		&"check":
			segments = [[Vector2(0.16, 0.54), Vector2(0.42, 0.8)], [Vector2(0.42, 0.8), Vector2(0.86, 0.24)]]
	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	var half_w := 0.09
	for y in px:
		for x in px:
			var p := Vector2(x + 0.5, y + 0.5) / px
			var d := INF
			for seg: Array in segments:
				d = minf(d, _segment_distance(p, seg[0], seg[1]))
			img.set_pixel(x, y, Color(1, 1, 1, clampf((half_w - d) * px + 0.5, 0.0, 1.0)))
	var tex := ImageTexture.create_from_image(img)
	_icons[key] = tex
	return tex


static func _segment_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
	return p.distance_to(a + ab * t)


## Check box icon: a soft-cornered outline, filled gold with a check mark when on.
static func check_icon(on: bool, px: int = 18) -> Texture2D:
	var key := "check_box|%s|%d" % [on, px]
	if _icons.has(key):
		return _icons[key]
	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	var mark := icon(&"check", px).get_image() if on else null
	var radius := px * 0.2
	for y in px:
		for x in px:
			var p := Vector2(x + 0.5, y + 0.5)
			var q := (p - Vector2(px, px) * 0.5).abs() - Vector2(px, px) * 0.5 + Vector2(radius + 1.0, radius + 1.0)
			var d := Vector2(maxf(q.x, 0.0), maxf(q.y, 0.0)).length() + minf(maxf(q.x, q.y), 0.0) - radius
			var box_a := clampf(0.5 - d, 0.0, 1.0)
			var color: Color
			if on:
				color = Color(GOLD, box_a)
				if mark != null:
					color = color.blend(Color(0.06, 0.07, 0.09, mark.get_pixel(x, y).a))
			else:
				var edge := clampf(0.5 - d, 0.0, 1.0) - clampf(0.5 - (d + 1.5), 0.0, 1.0)
				color = Color(TEXT_DIM, edge * box_a)
			img.set_pixel(x, y, color)
	var tex := ImageTexture.create_from_image(img)
	_icons[key] = tex
	return tex


static func box(bg: Color, border: Color, radius: int, margin: int, border_w: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	return sb


static func _cards(th: Theme) -> void:
	th.set_type_variation(&"LauncherCard", &"Button")
	th.set_stylebox("normal", &"LauncherCard", box(SURFACE_LIGHT, BORDER, 8, 6))
	th.set_stylebox("hover", &"LauncherCard", box(SURFACE_HOVER, GOLD_HOVER, 8, 6))
	th.set_stylebox("pressed", &"LauncherCard", box(Color("#2a2410"), GOLD, 8, 6, 2))
	th.set_stylebox("hover_pressed", &"LauncherCard", box(Color("#33290f"), GOLD_HOVER, 8, 6, 2))
	th.set_stylebox("focus", &"LauncherCard", StyleBoxEmpty.new())
	th.set_stylebox("disabled", &"LauncherCard", box(Color("#1c1f29"), Color("#262b38"), 8, 6))


static func _buttons(th: Theme) -> void:
	th.set_type_variation(&"LauncherAccent", &"Button")
	th.set_stylebox("normal", &"LauncherAccent", box(Color("#8a5a07"), GOLD, 6, 10))
	th.set_stylebox("hover", &"LauncherAccent", box(Color("#a86d09"), GOLD_HOVER, 6, 10))
	th.set_stylebox("pressed", &"LauncherAccent", box(Color("#6e4806"), GOLD_HOVER, 6, 10))
	th.set_stylebox("disabled", &"LauncherAccent", box(Color("#2a2418"), Color("#3a3222"), 6, 10))
	th.set_color("font_color", &"LauncherAccent", Color.WHITE)
	th.set_color("font_hover_color", &"LauncherAccent", Color.WHITE)
	th.set_color("font_pressed_color", &"LauncherAccent", Color.WHITE)
	th.set_color("font_disabled_color", &"LauncherAccent", Color("#7c6f58"))
	th.set_type_variation(&"LauncherDanger", &"Button")
	th.set_stylebox("normal", &"LauncherDanger", box(Color("#3b1d1d"), Color("#7f1d1d"), 6, 8))
	th.set_stylebox("hover", &"LauncherDanger", box(Color("#4c2222"), DANGER, 6, 8))
	th.set_stylebox("pressed", &"LauncherDanger", box(Color("#2c1515"), DANGER, 6, 8))
	th.set_stylebox("disabled", &"LauncherDanger", box(Color("#1c1f29"), Color("#262b38"), 6, 8))
	th.set_color("font_color", &"LauncherDanger", Color("#fca5a5"))
	th.set_color("font_hover_color", &"LauncherDanger", Color.WHITE)
	th.set_color("font_disabled_color", &"LauncherDanger", TEXT_FAINT)
	th.set_type_variation(&"LauncherGhost", &"Button")
	th.set_stylebox("normal", &"LauncherGhost", box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 6, 6))
	th.set_stylebox("hover", &"LauncherGhost", box(Color(1, 1, 1, 0.06), Color(0, 0, 0, 0), 6, 6))
	th.set_stylebox("pressed", &"LauncherGhost", box(Color(1, 1, 1, 0.1), Color(0, 0, 0, 0), 6, 6))
	th.set_stylebox("focus", &"LauncherGhost", StyleBoxEmpty.new())
	th.set_color("font_color", &"LauncherGhost", TEXT_DIM)
	th.set_color("font_hover_color", &"LauncherGhost", DANGER)
	th.set_color("icon_normal_color", &"LauncherGhost", TEXT_DIM)
	th.set_color("icon_hover_color", &"LauncherGhost", DANGER)
	th.set_color("icon_pressed_color", &"LauncherGhost", DANGER)


static func _panels(th: Theme) -> void:
	th.set_type_variation(&"LauncherRow", &"PanelContainer")
	th.set_stylebox("panel", &"LauncherRow", box(SURFACE_LIGHT, BORDER, 6, 6))
	th.set_type_variation(&"LauncherInset", &"PanelContainer")
	th.set_stylebox("panel", &"LauncherInset", box(Color("#121419"), BORDER, 6, 10))
	th.set_type_variation(&"LauncherBar", &"PanelContainer")
	th.set_stylebox("panel", &"LauncherBar", box(SURFACE, BORDER, 8, 10))
	th.set_type_variation(&"LauncherPreview", &"PanelContainer")
	th.set_stylebox("panel", &"LauncherPreview", box(Color("#0a0b10"), BORDER, 6, 4))
	th.set_type_variation(&"LauncherMark", &"PanelContainer")
	th.set_stylebox("panel", &"LauncherMark", box(GOLD, GOLD, 9, 3, 0))


static func _labels(th: Theme) -> void:
	th.set_type_variation(&"LauncherTitle", &"Label")
	th.set_font_size("font_size", &"LauncherTitle", 24)
	th.set_color("font_color", &"LauncherTitle", GOLD_HOVER)
	th.set_type_variation(&"LauncherHeading", &"Label")
	th.set_font_size("font_size", &"LauncherHeading", 16)
	th.set_color("font_color", &"LauncherHeading", TEXT)
	th.set_type_variation(&"LauncherDim", &"Label")
	th.set_color("font_color", &"LauncherDim", TEXT_DIM)
	th.set_type_variation(&"LauncherFaint", &"Label")
	th.set_color("font_color", &"LauncherFaint", TEXT_FAINT)
	th.set_font_size("font_size", &"LauncherFaint", 12)
	th.set_type_variation(&"LauncherCaption", &"Label")
	th.set_font_size("font_size", &"LauncherCaption", 12)
	th.set_color("font_color", &"LauncherCaption", TEXT)
	th.set_type_variation(&"LauncherBadge", &"Label")
	th.set_font_size("font_size", &"LauncherBadge", 11)
	th.set_color("font_color", &"LauncherBadge", Color("#0f1117"))
	th.set_stylebox("normal", &"LauncherBadge", box(GOLD, GOLD, 8, 3, 0))


static func _fields(th: Theme) -> void:
	# Spin boxes and option buttons fall back to the default theme when ThemeBuilder has none.
	if not th.has_stylebox("normal", "OptionButton"):
		th.set_stylebox("normal", "OptionButton", box(SURFACE_LIGHT, BORDER, 6, 6))
		th.set_stylebox("hover", "OptionButton", box(SURFACE_HOVER, GOLD_HOVER, 6, 6))
		th.set_stylebox("pressed", "OptionButton", box(Color("#181b24"), GOLD, 6, 6))
		th.set_stylebox("disabled", "OptionButton", box(Color("#1c1f29"), Color("#262b38"), 6, 6))
	if not th.has_stylebox("focus", "LineEdit"):
		th.set_stylebox("focus", "LineEdit", box(FIELD, GOLD, 4, 6))
	if not th.has_color("font_placeholder_color", "LineEdit"):
		th.set_color("font_placeholder_color", "LineEdit", TEXT_FAINT)
	if not th.has_stylebox("panel", "PopupMenu"):
		th.set_stylebox("panel", "PopupMenu", box(Color("#1d2029"), BORDER, 6, 6))
		th.set_stylebox("hover", "PopupMenu", box(SURFACE_HOVER, SURFACE_HOVER, 4, 4))
		th.set_color("font_hover_color", "PopupMenu", GOLD_HOVER)
	if not th.has_stylebox("panel", "TooltipPanel"):
		th.set_stylebox("panel", "TooltipPanel", box(Color("#0f1117"), GOLD.darkened(0.4), 4, 8))
		th.set_color("font_color", "TooltipLabel", TEXT)
	if not th.has_stylebox("panel", "AcceptDialog"):
		th.set_stylebox("panel", "AcceptDialog", box(SURFACE, SURFACE, 0, 12))
	for t in ["VScrollBar", "HScrollBar"]:
		if not th.has_stylebox("grabber", t):
			th.set_stylebox("scroll", t, box(Color(0, 0, 0, 0.25), Color(0, 0, 0, 0), 4, 2))
			th.set_stylebox("grabber", t, box(BORDER, BORDER, 4, 4))
			th.set_stylebox("grabber_highlight", t, box(TEXT_FAINT, TEXT_FAINT, 4, 4))
			th.set_stylebox("grabber_pressed", t, box(GOLD, GOLD, 4, 4))
	if not th.has_stylebox("tab_hovered", "TabContainer"):
		var hover := box(SURFACE_LIGHT, SURFACE_LIGHT, 0, 8)
		th.set_stylebox("tab_hovered", "TabContainer", hover)
	if not th.has_color("font_selected_color", "TabContainer"):
		th.set_color("font_selected_color", "TabContainer", GOLD_HOVER)
		th.set_color("font_unselected_color", "TabContainer", TEXT_DIM)
		th.set_color("font_hovered_color", "TabContainer", TEXT)
	if not th.has_stylebox("tabbar_background", "TabContainer"):
		th.set_stylebox("tabbar_background", "TabContainer", StyleBoxEmpty.new())
	th.set_font_size("font_size", "TabContainer", 15)
	if not th.has_icon("checked", "CheckBox"):
		th.set_icon("checked", "CheckBox", check_icon(true))
		th.set_icon("unchecked", "CheckBox", check_icon(false))
		th.set_icon("checked_disabled", "CheckBox", check_icon(true))
		th.set_icon("unchecked_disabled", "CheckBox", check_icon(false))
