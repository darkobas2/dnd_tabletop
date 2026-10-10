class_name ThemeBuilder
extends RefCounted

## The dark-fantasy theme: one shared Theme covering every control type, plus type variations.

const BG := Color("#12141a")
const SURFACE := Color("#1a1d26")
const SURFACE_LIGHT := Color("#242836")
const SURFACE_HOVER := Color("#2d3345")
const FIELD := Color("#14161f")
const BORDER := Color("#32384a")
const BORDER_SOFT := Color("#262b38")
const GOLD := Color("#f59e0b")
const GOLD_HOVER := Color("#fbbf24")
## V1's accent: primary actions (Next turn, Roll) and destructive buttons.
const ACCENT := Color("#e94560")
const ACCENT_HOVER := Color("#ff6b81")
const TEXT := Color("#f1f5f9")
const TEXT_DIM := Color("#94a3b8")
const TEXT_FAINT := Color("#64748b")
const OK := Color("#4ade80")
const WARN := Color("#fbbf24")
const DANGER := Color("#f87171")
const INFO := Color("#7dd3fc")
const PC_COLOR := Color("#7dd3fc")
const NPC_COLOR := Color("#fca5a5")
const FONT_SIZE := 13

static var _theme: Theme = null
static var _font: FontVariation = null


## The app theme (built once, shared by every caller).
static func create_theme() -> Theme:
	if _theme == null:
		_theme = _build()
	return _theme


## The default font with explicit symbol/emoji fallbacks. Without them every control whose text
## holds a glyph outside the base font makes the text server search the system fonts (~13 ms per
## control); with them it is ~1 ms. Loaded once per process.
static func app_font() -> Font:
	if _font == null:
		_font = FontVariation.new()
		_font.base_font = ThemeDB.fallback_font
		var fallbacks: Array[Font] = []
		for family in ["DejaVu Sans", "Noto Sans Symbols2", "Noto Color Emoji"]:
			var path := OS.get_system_font_path(family)
			if path == "":
				continue
			var f := FontFile.new()
			if f.load_dynamic_font(path) == Error.OK: # OK alone is the palette color above
				fallbacks.append(f)
		_font.fallbacks = fallbacks
	return _font


## HP text color like V1: green above half, yellow above a quarter, red below.
static func hp_color(hp: int, hp_max: int) -> Color:
	if hp_max <= 0 or hp <= 0:
		return DANGER
	var ratio := float(hp) / float(hp_max)
	return OK if ratio > 0.5 else (WARN if ratio > 0.25 else DANGER)


static func _build() -> Theme:
	var th := Theme.new()
	th.default_font = app_font()
	th.default_font_size = FONT_SIZE
	_windows(th)
	_panels(th)
	_buttons(th)
	_checks(th)
	_fields(th)
	_menus(th)
	_lists(th)
	_tabs(th)
	_bars(th)
	_labels(th)
	return th


static func _windows(th: Theme) -> void:
	th.set_stylebox("embedded_border", "Window", _window_border(GOLD.darkened(0.35)))
	th.set_stylebox("embedded_unfocused_border", "Window", _window_border(BORDER))
	th.set_color("title_color", "Window", TEXT)
	th.set_constant("title_height", "Window", 32)
	th.set_constant("close_h_offset", "Window", 24)
	th.set_constant("close_v_offset", "Window", 24)
	th.set_constant("resize_margin", "Window", 6)
	th.set_font_size("title_font_size", "Window", 14)
	th.set_icon("close", "Window", cross_icon(14, TEXT_DIM))
	th.set_icon("close_pressed", "Window", cross_icon(14, GOLD_HOVER))
	th.set_stylebox("panel", "AcceptDialog", box(SURFACE, SURFACE, 0, 14))
	th.set_constant("buttons_separation", "AcceptDialog", 10)
	th.set_constant("buttons_min_width", "AcceptDialog", 88)
	th.set_constant("buttons_min_height", "AcceptDialog", 30)
	th.set_stylebox("panel", "PopupPanel", box(Color("#1d2029"), BORDER, 8, 12))
	th.set_stylebox("panel", "TooltipPanel", box(Color("#0f1117"), GOLD.darkened(0.4), 4, 8))
	th.set_color("font_color", "TooltipLabel", TEXT)
	th.set_font_size("font_size", "TooltipLabel", 12)


static func _panels(th: Theme) -> void:
	th.set_stylebox("panel", "PanelContainer", box(SURFACE, BORDER, 6, 10))
	th.set_stylebox("panel", "Panel", box(SURFACE, BORDER, 6, 0))
	th.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	th.set_stylebox("focus", "ScrollContainer", StyleBoxEmpty.new())
	th.set_type_variation("CardPanel", "PanelContainer")
	th.set_stylebox("panel", "CardPanel", box(SURFACE, BORDER, 8, 12))
	th.set_type_variation("InsetPanel", "PanelContainer")
	th.set_stylebox("panel", "InsetPanel", box(Color("#15171f"), BORDER_SOFT, 6, 8))
	th.set_type_variation("CalloutPanel", "PanelContainer")
	th.set_stylebox("panel", "CalloutPanel", box(Color("#211c10"), GOLD.darkened(0.45), 6, 10))
	th.set_type_variation("RowPanel", "PanelContainer")
	th.set_stylebox("panel", "RowPanel", box(Color(0.10, 0.11, 0.15, 0.85), Color(0, 0, 0, 0), 4, 4))
	th.set_stylebox("separator", "HSeparator", line())
	th.set_constant("separation", "HSeparator", 10)
	th.set_stylebox("separator", "VSeparator", line(true))
	th.set_constant("separation", "VSeparator", 8)


static func _buttons(th: Theme) -> void:
	for t in ["Button", "OptionButton", "MenuButton"]:
		th.set_stylebox("normal", t, box(SURFACE_LIGHT, BORDER, 6, 8, 5))
		th.set_stylebox("hover", t, box(SURFACE_HOVER, GOLD_HOVER, 6, 8, 5))
		th.set_stylebox("pressed", t, box(Color("#181b24"), GOLD, 6, 8, 5))
		th.set_stylebox("hover_pressed", t, box(Color("#1c1f2a"), GOLD_HOVER, 6, 8, 5))
		th.set_stylebox("disabled", t, box(Color("#1c1f29"), BORDER_SOFT, 6, 8, 5))
		th.set_stylebox("focus", t, focus_ring())
		th.set_color("font_color", t, TEXT)
		th.set_color("font_hover_color", t, TEXT)
		th.set_color("font_pressed_color", t, GOLD_HOVER)
		th.set_color("font_hover_pressed_color", t, GOLD_HOVER)
		th.set_color("font_focus_color", t, TEXT)
		th.set_color("font_disabled_color", t, TEXT_FAINT)
		th.set_color("icon_normal_color", t, TEXT)
		th.set_color("icon_hover_color", t, TEXT)
		th.set_color("icon_pressed_color", t, GOLD_HOVER)
		th.set_color("icon_disabled_color", t, TEXT_FAINT)
		th.set_constant("h_separation", t, 5)
	th.set_icon("arrow", "OptionButton", triangle_icon(12, Vector2.DOWN, TEXT_DIM))
	th.set_constant("arrow_margin", "OptionButton", 6)
	th.set_constant("modulate_arrow", "OptionButton", 0)
	# compact top-bar buttons
	th.set_type_variation("ToolbarButton", "Button")
	th.set_stylebox("normal", "ToolbarButton", box(SURFACE_LIGHT, BORDER, 5, 7, 4))
	th.set_stylebox("hover", "ToolbarButton", box(SURFACE_HOVER, GOLD_HOVER, 5, 7, 4))
	th.set_stylebox("pressed", "ToolbarButton", box(Color("#3a2f10"), GOLD, 5, 7, 4))
	th.set_stylebox("hover_pressed", "ToolbarButton", box(Color("#453815"), GOLD_HOVER, 5, 7, 4))
	th.set_stylebox("disabled", "ToolbarButton", box(Color("#1c1f29"), BORDER_SOFT, 5, 7, 4))
	th.set_type_variation("ToolbarMenuButton", "MenuButton")
	th.set_stylebox("normal", "ToolbarMenuButton", box(SURFACE_LIGHT, BORDER, 5, 7, 4))
	th.set_stylebox("hover", "ToolbarMenuButton", box(SURFACE_HOVER, GOLD_HOVER, 5, 7, 4))
	th.set_stylebox("pressed", "ToolbarMenuButton", box(Color("#181b24"), GOLD, 5, 7, 4))
	th.set_stylebox("disabled", "ToolbarMenuButton", box(Color("#1c1f29"), BORDER_SOFT, 5, 7, 4))
	th.set_type_variation("AccentButton", "Button")
	th.set_stylebox("normal", "AccentButton", box(Color("#8a5a07"), GOLD, 6, 10, 5))
	th.set_stylebox("hover", "AccentButton", box(Color("#a86d09"), GOLD_HOVER, 6, 10, 5))
	th.set_stylebox("pressed", "AccentButton", box(Color("#6e4806"), GOLD_HOVER, 6, 10, 5))
	th.set_stylebox("hover_pressed", "AccentButton", box(Color("#6e4806"), GOLD_HOVER, 6, 10, 5))
	th.set_stylebox("disabled", "AccentButton", box(Color("#2a2418"), Color("#3a3222"), 6, 10, 5))
	th.set_color("font_color", "AccentButton", Color.WHITE)
	th.set_color("font_hover_color", "AccentButton", Color.WHITE)
	th.set_color("font_pressed_color", "AccentButton", Color.WHITE)
	th.set_color("font_disabled_color", "AccentButton", Color("#7c6f58"))
	th.set_type_variation("PrimaryButton", "Button")
	th.set_stylebox("normal", "PrimaryButton", box(Color("#a8324a"), ACCENT, 6, 10, 5))
	th.set_stylebox("hover", "PrimaryButton", box(Color("#c43a55"), ACCENT_HOVER, 6, 10, 5))
	th.set_stylebox("pressed", "PrimaryButton", box(Color("#7f2538"), ACCENT_HOVER, 6, 10, 5))
	th.set_stylebox("hover_pressed", "PrimaryButton", box(Color("#7f2538"), ACCENT_HOVER, 6, 10, 5))
	th.set_stylebox("disabled", "PrimaryButton", box(Color("#2a1a1f"), Color("#3d2229"), 6, 10, 5))
	th.set_color("font_color", "PrimaryButton", Color.WHITE)
	th.set_color("font_hover_color", "PrimaryButton", Color.WHITE)
	th.set_color("font_pressed_color", "PrimaryButton", Color.WHITE)
	th.set_color("font_disabled_color", "PrimaryButton", Color("#7c5860"))
	th.set_type_variation("DangerButton", "Button")
	th.set_stylebox("normal", "DangerButton", box(Color("#2a1a1f"), Color("#7f1d1d"), 6, 8, 5))
	th.set_stylebox("hover", "DangerButton", box(Color("#4c1d1d"), DANGER, 6, 8, 5))
	th.set_stylebox("pressed", "DangerButton", box(Color("#7f1d1d"), DANGER, 6, 8, 5))
	th.set_stylebox("hover_pressed", "DangerButton", box(Color("#7f1d1d"), DANGER, 6, 8, 5))
	th.set_color("font_color", "DangerButton", DANGER)
	th.set_color("font_hover_color", "DangerButton", Color.WHITE)
	th.set_color("font_pressed_color", "DangerButton", Color.WHITE)
	th.set_type_variation("LiveButton", "Button")
	th.set_stylebox("normal", "LiveButton", box(Color("#12301e"), OK.darkened(0.3), 5, 7, 4))
	th.set_stylebox("hover", "LiveButton", box(Color("#164028"), OK, 5, 7, 4))
	th.set_stylebox("pressed", "LiveButton", box(Color("#0e2417"), OK, 5, 7, 4))
	th.set_stylebox("hover_pressed", "LiveButton", box(Color("#0e2417"), OK, 5, 7, 4))
	th.set_color("font_color", "LiveButton", OK)
	th.set_color("font_hover_color", "LiveButton", Color.WHITE)
	th.set_type_variation("FlatButton", "Button")
	th.set_stylebox("normal", "FlatButton", box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 4, 4))
	th.set_stylebox("hover", "FlatButton", box(Color(1, 1, 1, 0.06), Color(0, 0, 0, 0), 4, 4))
	th.set_stylebox("pressed", "FlatButton", box(Color(1, 1, 1, 0.10), Color(0, 0, 0, 0), 4, 4))
	th.set_stylebox("hover_pressed", "FlatButton", box(Color(1, 1, 1, 0.10), Color(0, 0, 0, 0), 4, 4))
	th.set_stylebox("disabled", "FlatButton", box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 4, 4))
	th.set_color("font_color", "FlatButton", TEXT_DIM)
	th.set_color("font_hover_color", "FlatButton", TEXT)


static func _checks(th: Theme) -> void:
	for t in ["CheckBox", "CheckButton"]:
		th.set_stylebox("normal", t, box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 4, 3))
		th.set_stylebox("hover", t, box(Color(1, 1, 1, 0.04), Color(0, 0, 0, 0), 4, 3))
		th.set_stylebox("pressed", t, box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 4, 3))
		th.set_stylebox("hover_pressed", t, box(Color(1, 1, 1, 0.04), Color(0, 0, 0, 0), 4, 3))
		th.set_stylebox("disabled", t, box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 4, 3))
		th.set_stylebox("focus", t, focus_ring())
		th.set_color("font_color", t, TEXT)
		th.set_color("font_hover_color", t, TEXT)
		th.set_color("font_pressed_color", t, TEXT)
		th.set_color("font_hover_pressed_color", t, GOLD_HOVER)
		th.set_color("font_focus_color", t, TEXT)
		th.set_color("font_disabled_color", t, TEXT_FAINT)
		th.set_constant("h_separation", t, 7)
	# white masks tinted by the theme colors
	th.set_icon("unchecked", "CheckBox", check_icon(18, false))
	th.set_icon("checked", "CheckBox", check_icon(18, true))
	th.set_icon("unchecked_disabled", "CheckBox", check_icon(18, false))
	th.set_icon("checked_disabled", "CheckBox", check_icon(18, true))
	th.set_icon("radio_unchecked", "CheckBox", radio_icon(18, false))
	th.set_icon("radio_checked", "CheckBox", radio_icon(18, true))
	th.set_icon("radio_unchecked_disabled", "CheckBox", radio_icon(18, false))
	th.set_icon("radio_checked_disabled", "CheckBox", radio_icon(18, true))
	th.set_color("checkbox_checked_color", "CheckBox", GOLD)
	th.set_color("checkbox_unchecked_color", "CheckBox", TEXT_DIM)
	th.set_icon("unchecked", "CheckButton", switch_icon(false))
	th.set_icon("checked", "CheckButton", switch_icon(true))
	th.set_icon("unchecked_mirrored", "CheckButton", switch_icon(false))
	th.set_icon("checked_mirrored", "CheckButton", switch_icon(true))
	th.set_icon("unchecked_disabled", "CheckButton", switch_icon(false, false))
	th.set_icon("checked_disabled", "CheckButton", switch_icon(true, false))
	th.set_icon("unchecked_disabled_mirrored", "CheckButton", switch_icon(false, false))
	th.set_icon("checked_disabled_mirrored", "CheckButton", switch_icon(true, false))
	th.set_color("button_checked_color", "CheckButton", Color.WHITE)
	th.set_color("button_unchecked_color", "CheckButton", Color.WHITE)


static func _fields(th: Theme) -> void:
	for t in ["LineEdit", "TextEdit"]:
		th.set_stylebox("normal", t, box(FIELD, BORDER, 4, 6, 5))
		th.set_stylebox("focus", t, box(FIELD, GOLD, 4, 6, 5))
		th.set_stylebox("read_only", t, box(Color("#16181f"), BORDER_SOFT, 4, 6, 5))
		th.set_color("font_color", t, TEXT)
		th.set_color("font_placeholder_color", t, TEXT_FAINT)
		th.set_color("font_selected_color", t, TEXT)
		th.set_color("selection_color", t, Color(GOLD, 0.35))
		th.set_color("caret_color", t, GOLD_HOVER)
	th.set_color("font_uneditable_color", "LineEdit", TEXT_DIM)
	th.set_color("clear_button_color", "LineEdit", TEXT_DIM)
	th.set_color("clear_button_color_pressed", "LineEdit", GOLD_HOVER)
	th.set_icon("clear", "LineEdit", cross_icon(12, TEXT_DIM))
	th.set_color("font_readonly_color", "TextEdit", TEXT_DIM)
	th.set_color("background_color", "TextEdit", Color(0, 0, 0, 0))
	th.set_color("current_line_color", "TextEdit", Color(1, 1, 1, 0.03))
	# spin box arrows
	th.set_icon("up", "SpinBox", triangle_icon(10, Vector2.UP, TEXT_DIM))
	th.set_icon("up_hover", "SpinBox", triangle_icon(10, Vector2.UP, GOLD_HOVER))
	th.set_icon("up_pressed", "SpinBox", triangle_icon(10, Vector2.UP, GOLD))
	th.set_icon("up_disabled", "SpinBox", triangle_icon(10, Vector2.UP, TEXT_FAINT))
	th.set_icon("down", "SpinBox", triangle_icon(10, Vector2.DOWN, TEXT_DIM))
	th.set_icon("down_hover", "SpinBox", triangle_icon(10, Vector2.DOWN, GOLD_HOVER))
	th.set_icon("down_pressed", "SpinBox", triangle_icon(10, Vector2.DOWN, GOLD))
	th.set_icon("down_disabled", "SpinBox", triangle_icon(10, Vector2.DOWN, TEXT_FAINT))
	for side in ["up", "down"]:
		th.set_stylebox(side + "_background", "SpinBox", box(SURFACE_LIGHT, Color(0, 0, 0, 0), 0, 0))
		th.set_stylebox(side + "_background_hovered", "SpinBox", box(SURFACE_HOVER, Color(0, 0, 0, 0), 0, 0))
		th.set_stylebox(side + "_background_pressed", "SpinBox", box(Color("#181b24"), Color(0, 0, 0, 0), 0, 0))
		th.set_stylebox(side + "_background_disabled", "SpinBox", box(Color("#1c1f29"), Color(0, 0, 0, 0), 0, 0))
	th.set_stylebox("field_and_buttons_separator", "SpinBox", line(true))
	th.set_stylebox("up_down_buttons_separator", "SpinBox", line())
	th.set_constant("buttons_width", "SpinBox", 18)
	th.set_constant("field_and_buttons_separation", "SpinBox", 0)
	th.set_constant("buttons_vertical_separation", "SpinBox", 0)
	# sliders
	th.set_stylebox("slider", "HSlider", box(Color("#0f1117"), BORDER, 3, 2))
	th.set_stylebox("grabber_area", "HSlider", box(GOLD.darkened(0.25), GOLD.darkened(0.25), 3, 2))
	th.set_stylebox("grabber_area_highlight", "HSlider", box(GOLD, GOLD, 3, 2))
	th.set_icon("grabber", "HSlider", dot_icon(14, GOLD_HOVER))
	th.set_icon("grabber_highlight", "HSlider", dot_icon(14, Color.WHITE))
	th.set_icon("grabber_disabled", "HSlider", dot_icon(14, TEXT_FAINT))
	th.set_constant("center_grabber", "HSlider", 0)


static func _menus(th: Theme) -> void:
	th.set_stylebox("panel", "PopupMenu", box(Color("#1d2029"), BORDER, 6, 6))
	th.set_stylebox("hover", "PopupMenu", box(SURFACE_HOVER, SURFACE_HOVER, 4, 4))
	th.set_stylebox("separator", "PopupMenu", line())
	th.set_stylebox("labeled_separator_left", "PopupMenu", line())
	th.set_stylebox("labeled_separator_right", "PopupMenu", line())
	th.set_color("font_color", "PopupMenu", TEXT)
	th.set_color("font_hover_color", "PopupMenu", GOLD_HOVER)
	th.set_color("font_disabled_color", "PopupMenu", TEXT_FAINT)
	th.set_color("font_accelerator_color", "PopupMenu", TEXT_FAINT)
	th.set_color("font_separator_color", "PopupMenu", TEXT_DIM)
	th.set_constant("v_separation", "PopupMenu", 7)
	th.set_constant("h_separation", "PopupMenu", 8)
	th.set_constant("item_start_padding", "PopupMenu", 6)
	th.set_constant("item_end_padding", "PopupMenu", 10)
	th.set_constant("icon_max_width", "PopupMenu", 18)
	th.set_icon("checked", "PopupMenu", check_icon(16, true, GOLD, Color("#1a1206")))
	th.set_icon("unchecked", "PopupMenu", check_icon(16, false, TEXT_DIM))
	th.set_icon("checked_disabled", "PopupMenu", check_icon(16, true, Color("#6b5a33"), Color("#2a2418")))
	th.set_icon("unchecked_disabled", "PopupMenu", check_icon(16, false, Color("#3a4152")))
	th.set_icon("radio_checked", "PopupMenu", radio_icon(16, true, GOLD))
	th.set_icon("radio_unchecked", "PopupMenu", radio_icon(16, false, TEXT_DIM))
	th.set_icon("radio_checked_disabled", "PopupMenu", radio_icon(16, true, Color("#6b5a33")))
	th.set_icon("radio_unchecked_disabled", "PopupMenu", radio_icon(16, false, Color("#3a4152")))
	th.set_icon("submenu", "PopupMenu", triangle_icon(12, Vector2.RIGHT, TEXT_DIM))
	th.set_icon("submenu_mirrored", "PopupMenu", triangle_icon(12, Vector2.LEFT, TEXT_DIM))


static func _lists(th: Theme) -> void:
	th.set_stylebox("panel", "ItemList", box(FIELD, BORDER, 6, 4))
	th.set_stylebox("focus", "ItemList", focus_ring())
	th.set_stylebox("hovered", "ItemList", box(Color(1, 1, 1, 0.05), Color(0, 0, 0, 0), 4, 2))
	th.set_stylebox("selected", "ItemList", box(Color(GOLD, 0.22), GOLD.darkened(0.2), 4, 2))
	th.set_stylebox("selected_focus", "ItemList", box(Color(GOLD, 0.28), GOLD, 4, 2))
	th.set_stylebox("hovered_selected", "ItemList", box(Color(GOLD, 0.30), GOLD, 4, 2))
	th.set_stylebox("hovered_selected_focus", "ItemList", box(Color(GOLD, 0.30), GOLD, 4, 2))
	th.set_stylebox("cursor", "ItemList", StyleBoxEmpty.new())
	th.set_stylebox("cursor_unfocused", "ItemList", StyleBoxEmpty.new())
	th.set_color("font_color", "ItemList", TEXT)
	th.set_color("font_hovered_color", "ItemList", TEXT)
	th.set_color("font_selected_color", "ItemList", Color.WHITE)
	th.set_color("font_hovered_selected_color", "ItemList", Color.WHITE)
	th.set_color("guide_color", "ItemList", Color(1, 1, 1, 0.04))
	th.set_constant("v_separation", "ItemList", 4)
	th.set_constant("h_separation", "ItemList", 6)
	th.set_constant("icon_margin", "ItemList", 4)
	th.set_stylebox("panel", "Tree", box(FIELD, BORDER, 6, 4))
	th.set_stylebox("focus", "Tree", focus_ring())
	th.set_stylebox("selected", "Tree", box(Color(GOLD, 0.22), Color(0, 0, 0, 0), 4, 2))
	th.set_stylebox("selected_focus", "Tree", box(Color(GOLD, 0.28), GOLD, 4, 2))
	th.set_stylebox("hovered", "Tree", box(Color(1, 1, 1, 0.05), Color(0, 0, 0, 0), 4, 2))
	th.set_stylebox("cursor", "Tree", StyleBoxEmpty.new())
	th.set_stylebox("cursor_unfocused", "Tree", StyleBoxEmpty.new())
	th.set_color("font_color", "Tree", TEXT)
	th.set_color("font_selected_color", "Tree", Color.WHITE)
	th.set_color("guide_color", "Tree", Color(1, 1, 1, 0.06))
	th.set_color("relationship_line_color", "Tree", TEXT_FAINT)
	th.set_icon("arrow", "Tree", triangle_icon(12, Vector2.DOWN, TEXT_DIM))
	th.set_icon("arrow_collapsed", "Tree", triangle_icon(12, Vector2.RIGHT, TEXT_DIM))
	th.set_icon("arrow_collapsed_mirrored", "Tree", triangle_icon(12, Vector2.LEFT, TEXT_DIM))
	th.set_icon("checked", "Tree", check_icon(16, true, GOLD, Color("#1a1206")))
	th.set_icon("unchecked", "Tree", check_icon(16, false, TEXT_DIM))


static func _tabs(th: Theme) -> void:
	th.set_stylebox("panel", "TabContainer", box(SURFACE, BORDER, 6, 10))
	var tab_sel := box(SURFACE, GOLD, 0, 9, 6)
	tab_sel.border_width_left = 0
	tab_sel.border_width_right = 0
	tab_sel.border_width_top = 0
	tab_sel.border_width_bottom = 2
	tab_sel.corner_radius_top_left = 6
	tab_sel.corner_radius_top_right = 6
	var tab_un := box(BG, BG, 0, 9, 6)
	tab_un.corner_radius_top_left = 6
	tab_un.corner_radius_top_right = 6
	var tab_hover := box(SURFACE_LIGHT, SURFACE_LIGHT, 0, 9, 6)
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
		th.set_constant("tab_separation", t, 2)
	th.set_stylebox("tabbar_background", "TabContainer", StyleBoxEmpty.new())
	th.set_constant("side_margin", "TabContainer", 4)


static func _bars(th: Theme) -> void:
	th.set_stylebox("background", "ProgressBar", box(Color("#0f1117"), BORDER, 4, 0))
	th.set_stylebox("fill", "ProgressBar", box(GOLD.darkened(0.15), GOLD, 4, 0))
	th.set_color("font_color", "ProgressBar", TEXT)
	var none := ImageTexture.create_from_image(Image.create_empty(1, 1, false, Image.FORMAT_RGBA8))
	for t in ["VScrollBar", "HScrollBar"]:
		th.set_stylebox("scroll", t, box(Color(0, 0, 0, 0.25), Color(0, 0, 0, 0), 4, 2))
		th.set_stylebox("scroll_focus", t, box(Color(0, 0, 0, 0.25), Color(0, 0, 0, 0), 4, 2))
		th.set_stylebox("grabber", t, box(BORDER, BORDER, 4, 4))
		th.set_stylebox("grabber_highlight", t, box(TEXT_FAINT, TEXT_FAINT, 4, 4))
		th.set_stylebox("grabber_pressed", t, box(GOLD, GOLD, 4, 4))
		for icon in ["increment", "increment_highlight", "increment_pressed", "decrement", "decrement_highlight", "decrement_pressed"]:
			th.set_icon(icon, t, none) # no arrow buttons, like V1


static func _labels(th: Theme) -> void:
	th.set_color("font_color", "Label", TEXT)
	th.set_type_variation("DimLabel", "Label")
	th.set_color("font_color", "DimLabel", TEXT_DIM)
	th.set_type_variation("FaintLabel", "Label")
	th.set_color("font_color", "FaintLabel", TEXT_FAINT)
	th.set_font_size("font_size", "FaintLabel", 12)
	th.set_type_variation("HeaderLabel", "Label")
	th.set_color("font_color", "HeaderLabel", GOLD_HOVER)
	th.set_font_size("font_size", "HeaderLabel", 15)
	th.set_type_variation("TitleLabel", "Label")
	th.set_color("font_color", "TitleLabel", TEXT)
	th.set_font_size("font_size", "TitleLabel", 17)
	th.set_color("default_color", "RichTextLabel", TEXT)
	th.set_color("selection_color", "RichTextLabel", Color(GOLD, 0.35))
	th.set_stylebox("normal", "RichTextLabel", StyleBoxEmpty.new())
	th.set_stylebox("focus", "RichTextLabel", StyleBoxEmpty.new())
	th.set_type_variation("LogText", "RichTextLabel")
	th.set_stylebox("normal", "LogText", box(Color("#0d0f16"), BORDER_SOFT, 6, 8))


static func box(bg: Color, border: Color, radius: int, margin: int, margin_v: int = -1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1 if border.a > 0.0 else 0)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = margin
	sb.content_margin_right = margin
	sb.content_margin_top = margin if margin_v < 0 else margin_v
	sb.content_margin_bottom = margin if margin_v < 0 else margin_v
	sb.anti_aliasing = radius > 0
	return sb


static func focus_ring() -> StyleBoxFlat:
	var sb := box(Color(0, 0, 0, 0), GOLD_HOVER, 6, 0)
	sb.draw_center = false
	return sb


static func line(vertical: bool = false) -> StyleBoxLine:
	var sb := StyleBoxLine.new()
	sb.color = BORDER
	sb.thickness = 1
	sb.vertical = vertical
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


## Rounded check box; with [param edge] unset the icon is a white mask for the theme's tint colors.
static func check_icon(size: int, checked: bool, edge: Color = Color.WHITE, mark: Color = Color(0, 0, 0, 0)) -> ImageTexture:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var half := size / 2.0
	var radius := 3.0
	var tick: Array[Vector2] = [Vector2(0.25, 0.52) * size, Vector2(0.43, 0.70) * size, Vector2(0.77, 0.32) * size]
	var filled := checked and mark.a > 0.0
	for y in size:
		for x in size:
			var p := Vector2(x + 0.5, y + 0.5)
			var d := _rounded_rect_sdf(p, Vector2(half, half), Vector2(half - 1.0, half - 1.0), radius)
			var outer := clampf(0.5 - d, 0.0, 1.0)
			var inner := clampf(0.5 - (d + 1.8), 0.0, 1.0)
			var c := edge if filled else edge.lerp(Color(edge, 0.0), inner)
			var a := outer
			if checked:
				var dist := minf(_seg_dist(p, tick[0], tick[1]), _seg_dist(p, tick[1], tick[2]))
				var on_tick := clampf(1.6 - dist, 0.0, 1.0)
				if filled:
					c = c.lerp(mark, on_tick)
				else:
					c = edge
					a = maxf(outer * (1.0 - inner), on_tick * outer)
			img.set_pixel(x, y, Color(c.r, c.g, c.b, c.a * a))
	return ImageTexture.create_from_image(img)


static func radio_icon(size: int, checked: bool, edge: Color = Color.WHITE) -> ImageTexture:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var r := size / 2.0 - 1.0
	for y in size:
		for x in size:
			var d := Vector2(x + 0.5 - size / 2.0, y + 0.5 - size / 2.0).length()
			var ring := clampf(r - d + 0.5, 0.0, 1.0) * (1.0 - clampf(r - 1.8 - d + 0.5, 0.0, 1.0))
			var a := ring
			if checked:
				a = maxf(a, clampf(r - 4.5 - d + 0.5, 0.0, 1.0))
			img.set_pixel(x, y, Color(edge, a))
	return ImageTexture.create_from_image(img)


## Toggle switch (track + knob) drawn in final colors.
static func switch_icon(on: bool, enabled: bool = true) -> ImageTexture:
	var w := 40
	var h := 20
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var track := (GOLD.darkened(0.15) if on else Color("#2a2f3d")) if enabled else Color("#1c1f29")
	var edge := (GOLD if on else BORDER) if enabled else BORDER_SOFT
	var knob := (Color("#1a1206") if on else TEXT_DIM) if enabled else TEXT_FAINT
	var kc := Vector2(w - h / 2.0, h / 2.0) if on else Vector2(h / 2.0, h / 2.0)
	for y in h:
		for x in w:
			var p := Vector2(x + 0.5, y + 0.5)
			var d := _rounded_rect_sdf(p, Vector2(w / 2.0, h / 2.0), Vector2(w / 2.0 - 1.0, h / 2.0 - 1.0), h / 2.0 - 1.0)
			var outer := clampf(0.5 - d, 0.0, 1.0)
			var inner := clampf(0.5 - (d + 1.5), 0.0, 1.0)
			var c := edge.lerp(track, inner)
			var kd := p.distance_to(kc)
			c = c.lerp(knob, clampf(h / 2.0 - 4.0 - kd + 0.5, 0.0, 1.0))
			img.set_pixel(x, y, Color(c, outer))
	return ImageTexture.create_from_image(img)


static func triangle_icon(size: int, dir: Vector2, color: Color) -> ImageTexture:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var c := Vector2(size, size) * 0.5
	var r := size * 0.34
	var tip := c + dir * r
	var side := Vector2(-dir.y, dir.x) * r * 0.95
	var base := c - dir * r * 0.6
	var a := base + side
	var b := base - side
	for y in size:
		for x in size:
			var p := Vector2(x + 0.5, y + 0.5)
			var d := _tri_sdf(p, tip, a, b)
			img.set_pixel(x, y, Color(color, clampf(0.5 - d, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)


static func dot_icon(size: int, c: Color) -> ImageTexture:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var r := size / 2.0
	for y in size:
		for x in size:
			var d := Vector2(x + 0.5 - r, y + 0.5 - r).length()
			img.set_pixel(x, y, Color(c, clampf(r - d, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)


static func cross_icon(size: int, c: Color) -> ImageTexture:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var m := size * 0.22
	var a := Vector2(m, m)
	var b := Vector2(size - m, size - m)
	var a2 := Vector2(size - m, m)
	var b2 := Vector2(m, size - m)
	for y in size:
		for x in size:
			var p := Vector2(x + 0.5, y + 0.5)
			var d := minf(_seg_dist(p, a, b), _seg_dist(p, a2, b2))
			img.set_pixel(x, y, Color(c, clampf(1.4 - d, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)


static func _rounded_rect_sdf(p: Vector2, center: Vector2, half: Vector2, radius: float) -> float:
	var q := (p - center).abs() - (half - Vector2(radius, radius))
	return Vector2(maxf(q.x, 0.0), maxf(q.y, 0.0)).length() + minf(maxf(q.x, q.y), 0.0) - radius


static func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
	return p.distance_to(a + ab * t)


static func _tri_sdf(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> float:
	var d := minf(minf(_seg_dist(p, a, b), _seg_dist(p, b, c)), _seg_dist(p, c, a))
	var s1 := (b - a).cross(p - a)
	var s2 := (c - b).cross(p - b)
	var s3 := (a - c).cross(p - c)
	var inside := (s1 >= 0 and s2 >= 0 and s3 >= 0) or (s1 <= 0 and s2 <= 0 and s3 <= 0)
	return -d if inside else d
