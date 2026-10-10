class_name MediaUiTheme
extends RefCounted
## Dark-fantasy theme for the media dialogs (the V2 palette); a dialog applies it only when no theme was set on it.

const BG := Color("#12141a")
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
const OK := Color("#4ade80")
const WARN := Color("#fbbf24")
const DANGER := Color("#f87171")
const INFO := Color("#7dd3fc")
const FONT_SIZE := 14


static func build() -> Theme:
	var th := Theme.new()
	th.default_font_size = FONT_SIZE
	# windows and panels
	th.set_stylebox("panel", "AcceptDialog", box(SURFACE, SURFACE, 0, 12))
	th.set_stylebox("embedded_border", "Window", _window_border(GOLD.darkened(0.35)))
	th.set_stylebox("embedded_unfocused_border", "Window", _window_border(BORDER))
	th.set_color("title_color", "Window", TEXT)
	th.set_constant("title_height", "Window", 32)
	th.set_font_size("title_font_size", "Window", 15)
	th.set_constant("buttons_separation", "AcceptDialog", 12)
	th.set_stylebox("panel", "PanelContainer", box(SURFACE, BORDER, 6, 10))
	th.set_stylebox("panel", "Panel", box(SURFACE, BORDER, 6, 0))
	# tabs
	th.set_stylebox("panel", "TabContainer", box(SURFACE, BORDER, 6, 12))
	var tab_sel := box(SURFACE, GOLD, 0, 10)
	tab_sel.border_width_left = 0
	tab_sel.border_width_right = 0
	tab_sel.border_width_top = 0
	tab_sel.border_width_bottom = 2
	tab_sel.corner_radius_top_left = 6
	tab_sel.corner_radius_top_right = 6
	var tab_un := box(BG, BG, 0, 10)
	tab_un.corner_radius_top_left = 6
	tab_un.corner_radius_top_right = 6
	var tab_hover := box(SURFACE_LIGHT, SURFACE_LIGHT, 0, 10)
	tab_hover.corner_radius_top_left = 6
	tab_hover.corner_radius_top_right = 6
	for t in ["TabContainer", "TabBar"]:
		th.set_stylebox("tab_selected", t, tab_sel)
		th.set_stylebox("tab_unselected", t, tab_un)
		th.set_stylebox("tab_hovered", t, tab_hover)
		th.set_stylebox("tab_disabled", t, tab_un)
		th.set_stylebox("tab_focus", t, StyleBoxEmpty.new())
		th.set_color("font_selected_color", t, GOLD_HOVER)
		th.set_color("font_unselected_color", t, TEXT_DIM)
		th.set_color("font_hovered_color", t, TEXT)
		th.set_color("font_disabled_color", t, TEXT_FAINT)
	th.set_stylebox("tabbar_background", "TabContainer", StyleBoxEmpty.new())
	# buttons
	for t in ["Button", "OptionButton", "MenuButton"]:
		th.set_stylebox("normal", t, box(SURFACE_LIGHT, BORDER, 6, 8))
		th.set_stylebox("hover", t, box(SURFACE_HOVER, GOLD_HOVER, 6, 8))
		th.set_stylebox("pressed", t, box(Color("#181b24"), GOLD, 6, 8))
		th.set_stylebox("hover_pressed", t, box(Color("#181b24"), GOLD_HOVER, 6, 8))
		th.set_stylebox("disabled", t, box(Color("#1c1f29"), Color("#262b38"), 6, 8))
		th.set_stylebox("focus", t, _focus())
		th.set_color("font_color", t, TEXT)
		th.set_color("font_hover_color", t, TEXT)
		th.set_color("font_pressed_color", t, GOLD_HOVER)
		th.set_color("font_hover_pressed_color", t, GOLD_HOVER)
		th.set_color("font_focus_color", t, TEXT)
		th.set_color("font_disabled_color", t, TEXT_FAINT)
	th.set_type_variation("AccentButton", "Button")
	th.set_stylebox("normal", "AccentButton", box(Color("#8a5a07"), GOLD, 6, 10))
	th.set_stylebox("hover", "AccentButton", box(Color("#a86d09"), GOLD_HOVER, 6, 10))
	th.set_stylebox("pressed", "AccentButton", box(Color("#6e4806"), GOLD_HOVER, 6, 10))
	th.set_stylebox("disabled", "AccentButton", box(Color("#2a2418"), Color("#3a3222"), 6, 10))
	th.set_color("font_color", "AccentButton", Color.WHITE)
	th.set_color("font_hover_color", "AccentButton", Color.WHITE)
	th.set_color("font_disabled_color", "AccentButton", Color("#7c6f58"))
	# check boxes
	for t in ["CheckBox", "CheckButton"]:
		th.set_stylebox("normal", t, StyleBoxEmpty.new())
		th.set_stylebox("hover", t, box(Color(1, 1, 1, 0.04), Color(0, 0, 0, 0), 4, 2))
		th.set_stylebox("pressed", t, StyleBoxEmpty.new())
		th.set_stylebox("hover_pressed", t, box(Color(1, 1, 1, 0.04), Color(0, 0, 0, 0), 4, 2))
		th.set_stylebox("disabled", t, StyleBoxEmpty.new())
		th.set_stylebox("focus", t, _focus())
		th.set_color("font_color", t, TEXT)
		th.set_color("font_hover_color", t, TEXT)
		th.set_color("font_pressed_color", t, TEXT)
		th.set_color("font_hover_pressed_color", t, GOLD_HOVER)
		th.set_color("font_focus_color", t, TEXT)
		th.set_color("font_disabled_color", t, TEXT_FAINT)
	th.set_icon("unchecked", "CheckBox", _check_icon(18, false, true))
	th.set_icon("checked", "CheckBox", _check_icon(18, true, true))
	th.set_icon("unchecked_disabled", "CheckBox", _check_icon(18, false, false))
	th.set_icon("checked_disabled", "CheckBox", _check_icon(18, true, false))
	th.set_constant("h_separation", "CheckBox", 8)
	# text fields
	for t in ["LineEdit", "TextEdit"]:
		th.set_stylebox("normal", t, box(FIELD, BORDER, 4, 6))
		th.set_stylebox("focus", t, box(FIELD, GOLD, 4, 6))
		th.set_stylebox("read_only", t, box(Color("#16181f"), Color("#262b38"), 4, 6))
		th.set_color("font_color", t, TEXT)
		th.set_color("font_placeholder_color", t, TEXT_FAINT)
		th.set_color("font_selected_color", t, TEXT)
		th.set_color("selection_color", t, Color(GOLD, 0.35))
		th.set_color("caret_color", t, GOLD_HOVER)
	th.set_color("font_uneditable_color", "LineEdit", TEXT_DIM)
	th.set_color("font_readonly_color", "TextEdit", TEXT_DIM)
	th.set_color("background_color", "TextEdit", Color(0, 0, 0, 0))
	th.set_color("current_line_color", "TextEdit", Color(1, 1, 1, 0.03))
	# popups and tooltips
	th.set_stylebox("panel", "PopupMenu", box(Color("#1d2029"), BORDER, 6, 6))
	th.set_stylebox("hover", "PopupMenu", box(SURFACE_HOVER, SURFACE_HOVER, 4, 4))
	th.set_stylebox("separator", "PopupMenu", _line())
	th.set_color("font_color", "PopupMenu", TEXT)
	th.set_color("font_hover_color", "PopupMenu", GOLD_HOVER)
	th.set_color("font_disabled_color", "PopupMenu", TEXT_FAINT)
	th.set_color("font_separator_color", "PopupMenu", TEXT_DIM)
	th.set_constant("v_separation", "PopupMenu", 8)
	th.set_stylebox("panel", "TooltipPanel", box(Color("#0f1117"), GOLD.darkened(0.4), 4, 8))
	th.set_color("font_color", "TooltipLabel", TEXT)
	# sliders, bars, scrolling
	th.set_stylebox("slider", "HSlider", box(Color("#0f1117"), BORDER, 3, 2))
	th.set_stylebox("grabber_area", "HSlider", box(GOLD.darkened(0.25), GOLD.darkened(0.25), 3, 2))
	th.set_stylebox("grabber_area_highlight", "HSlider", box(GOLD, GOLD, 3, 2))
	th.set_icon("grabber", "HSlider", _dot(14, GOLD_HOVER))
	th.set_icon("grabber_highlight", "HSlider", _dot(14, Color.WHITE))
	th.set_icon("grabber_disabled", "HSlider", _dot(14, TEXT_FAINT))
	th.set_stylebox("background", "ProgressBar", box(Color("#0f1117"), BORDER, 4, 0))
	th.set_stylebox("fill", "ProgressBar", box(GOLD.darkened(0.15), GOLD, 4, 0))
	th.set_color("font_color", "ProgressBar", TEXT)
	for t in ["VScrollBar", "HScrollBar"]:
		th.set_stylebox("scroll", t, box(Color(0, 0, 0, 0.25), Color(0, 0, 0, 0), 4, 2))
		th.set_stylebox("grabber", t, box(BORDER, BORDER, 4, 4))
		th.set_stylebox("grabber_highlight", t, box(TEXT_FAINT, TEXT_FAINT, 4, 4))
		th.set_stylebox("grabber_pressed", t, box(GOLD, GOLD, 4, 4))
	th.set_stylebox("separator", "HSeparator", _line())
	th.set_constant("separation", "HSeparator", 12)
	# labels
	th.set_color("font_color", "Label", TEXT)
	th.set_type_variation("DimLabel", "Label")
	th.set_color("font_color", "DimLabel", TEXT_DIM)
	th.set_type_variation("HeaderLabel", "Label")
	th.set_color("font_color", "HeaderLabel", GOLD_HOVER)
	th.set_font_size("font_size", "HeaderLabel", 15)
	th.set_color("default_color", "RichTextLabel", TEXT)
	th.set_stylebox("normal", "RichTextLabel", StyleBoxEmpty.new())
	th.set_stylebox("focus", "RichTextLabel", StyleBoxEmpty.new())
	th.set_type_variation("CalloutPanel", "PanelContainer")
	th.set_stylebox("panel", "CalloutPanel", box(Color("#211c10"), GOLD.darkened(0.45), 6, 10))
	th.set_type_variation("InsetPanel", "PanelContainer")
	th.set_stylebox("panel", "InsetPanel", box(Color("#15171f"), BORDER, 6, 8))
	return th


static func box(bg: Color, border: Color, radius: int, margin: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1 if border.a > 0.0 else 0)
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	sb.anti_aliasing = radius > 0
	return sb


static func _window_border(edge: Color) -> StyleBoxFlat:
	var sb := box(BG, edge, 8, 0)
	sb.set_border_width_all(1)
	sb.expand_margin_left = 6
	sb.expand_margin_right = 6
	sb.expand_margin_bottom = 6
	sb.expand_margin_top = 34
	sb.shadow_color = Color(0, 0, 0, 0.55)
	sb.shadow_size = 18
	return sb


static func _focus() -> StyleBoxFlat:
	var sb := box(Color(0, 0, 0, 0), GOLD_HOVER, 6, 0)
	sb.draw_center = false
	return sb


static func _line() -> StyleBoxLine:
	var sb := StyleBoxLine.new()
	sb.color = BORDER
	sb.thickness = 1
	return sb


## Rounded box: a visible outline when off, gold with a dark tick when on.
static func _check_icon(size: int, checked: bool, enabled: bool) -> ImageTexture:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var edge := (GOLD if checked else TEXT_DIM) if enabled else (Color("#6b5a33") if checked else Color("#3a4152"))
	var fill := (GOLD if checked else Color("#0f1117")) if enabled else (Color("#6b5a33") if checked else Color("#1c1f29"))
	var mark := Color("#1a1206") if enabled else Color("#2a2418")
	var half := size / 2.0
	var radius := 3.5
	var tick: Array[Vector2] = [Vector2(0.27, 0.52) * size, Vector2(0.43, 0.68) * size, Vector2(0.75, 0.33) * size]
	for y in size:
		for x in size:
			var p := Vector2(x + 0.5, y + 0.5)
			var q := (p - Vector2(half, half)).abs() - Vector2(half - 1.0 - radius, half - 1.0 - radius)
			var d := Vector2(maxf(q.x, 0.0), maxf(q.y, 0.0)).length() + minf(maxf(q.x, q.y), 0.0) - radius
			var outer := clampf(0.5 - d, 0.0, 1.0)
			var inner := clampf(0.5 - (d + 2.0), 0.0, 1.0)   # 2 px outline
			var c := edge.lerp(fill, inner)
			if checked:
				var dist := minf(_seg_dist(p, tick[0], tick[1]), _seg_dist(p, tick[1], tick[2]))
				c = c.lerp(mark, clampf(1.7 - dist, 0.0, 1.0))
			img.set_pixel(x, y, Color(c, outer))
	return ImageTexture.create_from_image(img)


static func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
	return p.distance_to(a + ab * t)


static func _dot(size: int, c: Color) -> ImageTexture:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var r := size / 2.0
	for y in size:
		for x in size:
			var d := Vector2(x + 0.5 - r, y + 0.5 - r).length()
			img.set_pixel(x, y, Color(c, clampf(r - d, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)
