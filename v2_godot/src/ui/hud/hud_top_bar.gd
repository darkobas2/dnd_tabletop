class_name HudTopBar
extends PanelContainer

## Top bar: compact focus-free buttons, a title taking the free width, and a ⋯ menu that also
## holds the lowest-priority buttons when the window is too narrow.

const HEIGHT := 46.0
const TITLE_MIN_WIDTH := 110.0

var box: HBoxContainer
var title_label: Label
var more_button: MenuButton
## id -> Button
var buttons: Dictionary = {}
## id -> Callable run when the button (or its overflow item) is pressed
var actions: Dictionary = {}
## id -> int; 0 = always visible, higher ranks move to the ⋯ menu first
var overflow_rank: Dictionary = {}
## id -> bool (a button disabled by the view mode stays hidden from the overflow menu too)
var _hidden_by_mode: Dictionary = {}
## id -> text used in the ⋯ menu when it differs from the button text (e.g. "−" -> "− Zoom out")
var menu_labels: Dictionary = {}
## [text, callable, checkable, checked(, options)] rows shown at the top of the ⋯ menu
var _more_items: Array = []
var _more_subs: Array[PopupMenu] = []
var _fit_queued: bool = false


func _init() -> void:
	name = "TopBar"
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_preset(Control.PRESET_TOP_WIDE)
	offset_bottom = HEIGHT
	var sb := ThemeBuilder.box(Color("#12141a"), Color(0, 0, 0, 0), 0, 6, 5)
	sb.border_color = ThemeBuilder.BORDER
	sb.border_width_bottom = 1
	add_theme_stylebox_override("panel", sb)
	box = HBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	add_child(box)
	resized.connect(_queue_fit)


func add_button(id: StringName, text: String, tip: String, action: Callable, toggle: bool = false,
		rank: int = 0, variation: StringName = &"ToolbarButton", menu_text: String = "") -> Button:
	if menu_text != "":
		menu_labels[id] = menu_text
	var b := Button.new()
	b.name = str(id)
	b.text = text
	b.tooltip_text = tip
	b.toggle_mode = toggle
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = variation
	b.pressed.connect(func() -> void: action.call())
	box.add_child(b)
	buttons[id] = b
	actions[id] = action
	overflow_rank[id] = rank
	_queue_fit()
	return b


func add_menu_button(id: StringName, text: String, tip: String, rank: int = 0) -> MenuButton:
	var mb := MenuButton.new()
	mb.name = str(id)
	mb.text = text
	mb.tooltip_text = tip
	mb.flat = false
	mb.focus_mode = Control.FOCUS_NONE
	mb.theme_type_variation = &"ToolbarMenuButton"
	mb.get_popup().theme = ThemeBuilder.create_theme()
	box.add_child(mb)
	buttons[id] = mb
	actions[id] = mb.show_popup
	overflow_rank[id] = rank
	_queue_fit()
	return mb


func add_title() -> Label:
	title_label = Label.new()
	title_label.name = "Title"
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.custom_minimum_size = Vector2(TITLE_MIN_WIDTH, 0)
	title_label.clip_text = true
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_label.theme_type_variation = &"DimLabel"
	box.add_child(title_label)
	return title_label


func add_spacer(width: float = 6.0) -> void:
	var s := Control.new()
	s.custom_minimum_size = Vector2(width, 0)
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(s)


## The ⋯ menu; [param items] rows are [text, Callable, checkable].
func add_more_button() -> MenuButton:
	more_button = add_menu_button(&"more", "⋯", "More: fullscreen, map tools and the buttons that do not fit the window")
	more_button.about_to_popup.connect(_fill_more_menu)
	more_button.get_popup().id_pressed.connect(_on_more_id)
	return more_button


func add_more_item(text: String, action: Callable, checkable: bool = false, checked: Callable = Callable()) -> void:
	_more_items.append([text, action, checkable, checked])


## A ⋯ submenu of radio items; [param options] returns [[text, checked, action: Callable], ...] each time it opens.
func add_more_submenu(text: String, options: Callable) -> void:
	_more_items.append([text, Callable(), false, Callable(), options])


func set_pressed(id: StringName, on: bool) -> void:
	var b: BaseButton = buttons.get(id)
	if b != null:
		b.set_pressed_no_signal(on)


func is_pressed(id: StringName) -> bool:
	var b: BaseButton = buttons.get(id)
	return b != null and b.button_pressed


func set_text(id: StringName, text: String) -> void:
	var b: Button = buttons.get(id)
	if b != null and b.text != text:
		b.text = text
		_queue_fit()


func set_tooltip(id: StringName, tip: String) -> void:
	var b: Control = buttons.get(id)
	if b != null:
		b.tooltip_text = tip


## Disables a button for the current view ([param reason] becomes its tooltip) or re-enables it.
func set_available(id: StringName, on: bool, reason: String = "") -> void:
	var b: BaseButton = buttons.get(id)
	if b == null:
		return
	b.disabled = not on
	if not on and reason != "":
		b.tooltip_text = reason
	_hidden_by_mode[id] = not on


func _queue_fit() -> void:
	if _fit_queued:
		return
	_fit_queued = true
	_fit.call_deferred()


## Content width if every button were visible (buttons and separations only).
func min_content_width(visible_only: bool = true) -> float:
	var w := 0.0
	var n := 0
	for child in box.get_children():
		var c := child as Control
		if c == null or (visible_only and not c.visible):
			continue
		w += c.get_combined_minimum_size().x
		n += 1
	return w + maxf(0, n - 1) * box.get_theme_constant("separation")


func _available_width() -> float:
	var sb := get_theme_stylebox("panel")
	return size.x - sb.get_margin(SIDE_LEFT) - sb.get_margin(SIDE_RIGHT)


## Shows every button, then moves the lowest-priority ones into the ⋯ menu until the bar fits.
func _fit() -> void:
	_fit_queued = false
	fit_to_width(_available_width())


func fit_to_width(width: float) -> void:
	for id: StringName in buttons:
		(buttons[id] as Control).visible = true
	var order: Array = []
	for id: StringName in buttons:
		if int(overflow_rank[id]) > 0:
			order.append(id)
	order.sort_custom(func(a: StringName, b: StringName) -> bool: return int(overflow_rank[a]) > int(overflow_rank[b]))
	for id: StringName in order:
		if min_content_width() <= width:
			break
		(buttons[id] as Control).visible = false


func overflowed_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for id: StringName in buttons:
		if not (buttons[id] as Control).visible:
			out.append(id)
	return out


func _fill_more_menu() -> void:
	var m := more_button.get_popup()
	m.clear()
	for sub in _more_subs:
		m.remove_child(sub)
		sub.queue_free()
	_more_subs.clear()
	for i in _more_items.size():
		var row: Array = _more_items[i]
		if row.size() > 4:
			m.add_submenu_node_item(str(row[0]), _more_submenu((row[4] as Callable).call()), i)
		elif bool(row[2]):
			m.add_check_item(str(row[0]), i)
			var checked: Callable = row[3]
			m.set_item_checked(i, checked.is_valid() and bool(checked.call()))
		else:
			m.add_item(str(row[0]), i)
	var overflowed := overflowed_ids()
	if not overflowed.is_empty():
		m.add_separator("", 1000)
	var base := 100
	for id in overflowed:
		if bool(_hidden_by_mode.get(id, false)):
			continue
		var b: Control = buttons[id]
		var text: String = menu_labels.get(id, b.get("text"))
		var tip: String = b.tooltip_text
		if b is Button and (b as Button).toggle_mode:
			m.add_check_item(text, base)
			m.set_item_checked(m.item_count - 1, (b as Button).button_pressed)
		else:
			m.add_item(text, base)
		m.set_item_tooltip(m.item_count - 1, tip)
		m.set_item_metadata(m.item_count - 1, id)
		base += 1


func _more_submenu(options: Array) -> PopupMenu:
	var sub := PopupMenu.new()
	for j in options.size():
		sub.add_radio_check_item(str(options[j][0]), j)
		sub.set_item_checked(j, bool(options[j][1]))
	sub.id_pressed.connect(func(j: int) -> void: (options[j][2] as Callable).call())
	more_button.get_popup().add_child(sub)
	_more_subs.append(sub)
	return sub


func _on_more_id(id: int) -> void:
	var m := more_button.get_popup()
	if id < 100:
		var action: Callable = _more_items[id][1]
		if action.is_valid():
			action.call()
		return
	var idx := m.get_item_index(id)
	var button_id: Variant = m.get_item_metadata(idx) if idx >= 0 else null
	if button_id != null and actions.has(button_id):
		(actions[button_id] as Callable).call()
