extends RefCounted

## TabletopHUD / CombatDock: the DESIGN §3.4 contract (every signal and method with its
## documented signature) and the behavior behind it, on a sandbox copy of the Forest encounter:
## theme, top bar (overflow, view mode, player view, living popover), context menus, dock tabs,
## dialogs opened from the HUD, toasts. Run by tests/test_hud.gd through run_suite().

const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"

## name -> [[arg name, Variant.Type], ...]
const SIGNALS := {
	"tool_requested": [["tool", TYPE_STRING_NAME]],
	"place_effect_requested": [["effect_name", TYPE_STRING], ["cell", TYPE_VECTOR2I]],
	"fit_requested": [],
	"zoom_requested": [["factor", TYPE_FLOAT]],
	"toggle_requested": [["what", TYPE_STRING_NAME]],
	"center_on_creature_requested": [["id", TYPE_STRING]],
	"select_creature_requested": [["id", TYPE_STRING]],
	"exit_requested": [],
	"switch_view_requested": [["view", TYPE_STRING_NAME]],
	"living_settings_changed": [["settings", TYPE_DICTIONARY]],
	"living_overrides_saved": [["overrides", TYPE_DICTIONARY]],
}
## name -> [arg names...]
const METHODS := {
	"set_active_tool": ["tool"],
	"set_toggle_state": ["what", "on"],
	"set_view_mode": ["mode"],
	"set_living_settings": ["settings"],
	"open_token_menu": ["creature_id", "screen_pos"],
	"open_effect_menu": ["effect_id", "screen_pos"],
	"open_map_menu": ["cell", "screen_pos"],
	"open_hp_dialog": ["creature_ids", "mode"],
	"open_creature_editor": ["creature_id"],
	"open_add_creature": ["cell"],
	"open_enter_initiative": ["creature_ids"],
	"open_player_view_popup": [],
	"show_toast": ["text", "kind"],
	"get_blocking_rects": [],
	"is_text_input_focused": [],
	"has_open_dialog": [],
	"accept_dialog": [],
	"set_selected_creature": ["id"],
	"confirm_remove_creature": ["creature_id"],
	"confirm_remove_effect": ["effect_id"],
	"confirm_clear_walls": [],
	"confirm_clear_effects": [],
}

var t # the test script (assertions.gd)
var S: Node
var hud: TabletopHUD
var enc: EncounterState
var _emitted: Array = []


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	_setup_fixture()
	_test_contract()
	hud = TabletopHUD.new()
	t.root.add_child(hud)
	await _frames(3)
	_test_theme()
	_test_layout_and_focus()
	_test_top_bar_overflow()
	await _test_undo()
	_test_signals()
	_test_controller_methods()
	_test_view_mode()
	_test_living_popover()
	await _test_player_view()
	await _test_token_menu()
	await _test_effect_menu()
	await _test_map_menu()
	await _test_dock_initiative()
	await _test_dock_dice()
	await _test_dock_log()
	await _test_toasts()
	hud.queue_free()
	await _frames(2)
	S.end_encounter()


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _setup_fixture() -> void:
	var lib := t.sandbox_abs("hud/map_library") as String
	var map := lib.path_join("Forest/" + MAP_FILE)
	t.copy_file(t.fixture_file("map_library/Forest/" + MAP_FILE), map)
	t.copy_file(t.fixture_file("map_library/Forest/config.json"), lib.path_join("Forest/config.json"))
	t.copy_file(t.fixture_file("map_library/config.json"), lib.path_join("config.json"))
	S.load_settings(t.sandbox_abs("hud/settings.cfg"))
	S.set_setting("grid_autodetect", false) # the title checks V1's grid; calibration has its own tests
	S.start_encounter(map, Vector2i.ZERO)
	enc = S.encounter
	t.check(enc != null and enc.creatures.size() == 9, "fixture: sandbox Forest encounter with 9 creatures")


func _by_name(name: String) -> CreatureState:
	for c in enc.creatures:
		if c.name == name:
			return c
	return null


static func _item_index(m: PopupMenu, text: String) -> int:
	for i in m.item_count:
		if m.get_item_text(i).contains(text):
			return i
	return -1


func _open_menu() -> PopupMenu:
	return hud._menu if hud._menu != null and is_instance_valid(hud._menu) else null


func _dialog() -> Window:
	return hud._dialog if hud.has_open_dialog() else null


func _last_log() -> String:
	var entries := enc.log.get_entries()
	return str(entries[-1]["text"]) if not entries.is_empty() else ""


func _test_contract() -> void:
	t.section("TabletopHUD contract (DESIGN §3.4)")
	var hud_script: Script = load("res://src/ui/hud/tabletop_hud.gd")
	t.check(hud_script.get_instance_base_type() == &"CanvasLayer", "TabletopHUD extends CanvasLayer")
	t.check(hud_script.get_global_name() == &"TabletopHUD", "class_name TabletopHUD")
	var sigs := {}
	for s: Dictionary in hud_script.get_script_signal_list():
		sigs[s["name"]] = s
	for name: String in SIGNALS:
		var want: Array = SIGNALS[name]
		if not t.check(sigs.has(name), "signal %s exists" % name):
			continue
		var args: Array = sigs[name]["args"]
		var ok: bool = args.size() == want.size()
		for i in mini(args.size(), want.size()):
			ok = ok and args[i]["name"] == want[i][0] and int(args[i]["type"]) == int(want[i][1])
		t.check(ok, "signal %s(%s)" % [name, ", ".join(PackedStringArray(want.map(func(a: Array) -> String: return a[0])))])
	var methods := {}
	for m: Dictionary in hud_script.get_script_method_list():
		methods[m["name"]] = m
	for name: String in METHODS:
		var want: Array = METHODS[name]
		if not t.check(methods.has(name), "method %s exists" % name):
			continue
		var got: Array = (methods[name]["args"] as Array).map(func(a: Dictionary) -> String: return a["name"])
		t.check_eq(got, want, "method %s(%s)" % [name, ", ".join(PackedStringArray(want))])
	t.check_eq((methods["get_blocking_rects"]["return"]["hint_string"] as String), "Rect2", "get_blocking_rects() -> Array[Rect2]")
	t.check(int(methods["is_text_input_focused"]["return"]["type"]) == TYPE_BOOL, "is_text_input_focused() -> bool")
	var dock_script: Script = load("res://src/ui/hud/combat_dock.gd")
	t.check(dock_script.get_instance_base_type() == &"PanelContainer" and dock_script.get_global_name() == &"CombatDock",
		"class_name CombatDock extends PanelContainer")
	for pair: Array in [["res://src/ui/dialogs/hp_dialog.gd", &"HpDialog"], ["res://src/ui/dialogs/creature_editor_dialog.gd", &"CreatureEditorDialog"],
			["res://src/ui/dialogs/enter_initiative_dialog.gd", &"EnterInitiativeDialog"], ["res://src/ui/dialogs/confirm_dialog.gd", &"ConfirmDialog"],
			["res://src/ui/dialogs/save_failure_dialog.gd", &"SaveFailureDialog"]]:
		var sc: Script = load(pair[0])
		t.check(sc != null and sc.get_global_name() == pair[1] and sc.get_instance_base_type() in [&"ConfirmationDialog", &"AcceptDialog"],
			"%s is a dialog class" % pair[1])


func _test_theme() -> void:
	t.section("dark-fantasy theme covers every control type")
	var th := ThemeBuilder.create_theme()
	t.check(th == ThemeBuilder.create_theme(), "one shared Theme instance")
	t.check(hud.root.theme == th and t.root.theme == th, "the HUD root and the window use it (popups and tooltips too)")
	var missing := PackedStringArray()
	for pair: Array in [["panel", "PopupMenu"], ["hover", "PopupMenu"], ["separator", "PopupMenu"], ["normal", "Button"], ["hover", "Button"],
			["pressed", "Button"], ["hover_pressed", "Button"], ["disabled", "Button"], ["focus", "Button"], ["normal", "OptionButton"],
			["normal", "MenuButton"], ["normal", "CheckBox"], ["focus", "CheckBox"], ["normal", "LineEdit"], ["focus", "LineEdit"],
			["read_only", "LineEdit"], ["normal", "TextEdit"], ["focus", "TextEdit"], ["up_background", "SpinBox"], ["down_background", "SpinBox"],
			["scroll", "VScrollBar"], ["grabber", "VScrollBar"], ["grabber_highlight", "VScrollBar"], ["grabber_pressed", "VScrollBar"],
			["grabber", "HScrollBar"], ["panel", "TabContainer"], ["tab_selected", "TabContainer"], ["tab_unselected", "TabContainer"],
			["tab_hovered", "TabContainer"], ["tabbar_background", "TabContainer"], ["tab_hovered", "TabBar"], ["panel", "TooltipPanel"],
			["panel", "AcceptDialog"], ["embedded_border", "Window"], ["embedded_unfocused_border", "Window"], ["panel", "ItemList"],
			["selected", "ItemList"], ["hovered", "ItemList"], ["panel", "Tree"], ["selected", "Tree"], ["background", "ProgressBar"],
			["fill", "ProgressBar"], ["slider", "HSlider"], ["grabber_area", "HSlider"], ["panel", "PanelContainer"], ["panel", "PopupPanel"],
			["separator", "HSeparator"], ["normal", "RichTextLabel"]]:
		if not th.has_stylebox(pair[0], pair[1]):
			missing.append("%s/%s" % [pair[1], pair[0]])
	for pair: Array in [["font_color", "Label"], ["font_color", "Button"], ["font_disabled_color", "Button"], ["font_color", "PopupMenu"],
			["font_hover_color", "PopupMenu"], ["title_color", "Window"], ["font_color", "TooltipLabel"], ["checkbox_checked_color", "CheckBox"],
			["font_placeholder_color", "LineEdit"], ["caret_color", "LineEdit"], ["font_selected_color", "TabContainer"], ["font_color", "ItemList"],
			["font_color", "ProgressBar"], ["default_color", "RichTextLabel"]]:
		if not th.has_color(pair[0], pair[1]):
			missing.append("%s/%s (color)" % [pair[1], pair[0]])
	for pair: Array in [["checked", "CheckBox"], ["unchecked", "CheckBox"], ["radio_checked", "CheckBox"], ["checked", "CheckButton"],
			["checked", "PopupMenu"], ["unchecked", "PopupMenu"], ["submenu", "PopupMenu"], ["arrow", "OptionButton"], ["up", "SpinBox"],
			["down", "SpinBox"], ["close", "Window"], ["grabber", "HSlider"], ["arrow", "Tree"]]:
		if not th.has_icon(pair[0], pair[1]):
			missing.append("%s/%s (icon)" % [pair[1], pair[0]])
	t.check(missing.is_empty(), "theme items present: %s" % ("all" if missing.is_empty() else ", ".join(missing)))
	var variations := PackedStringArray()
	for v: StringName in [&"AccentButton", &"PrimaryButton", &"DangerButton", &"ToolbarButton", &"FlatButton", &"LiveButton"]:
		if th.get_type_variation_base(v) != &"Button":
			variations.append(v)
	for v: StringName in [&"HeaderLabel", &"DimLabel", &"FaintLabel", &"TitleLabel"]:
		if th.get_type_variation_base(v) != &"Label":
			variations.append(v)
	t.check(variations.is_empty() and th.get_type_variation_base(&"InsetPanel") == &"PanelContainer" and th.get_type_variation_base(&"LogText") == &"RichTextLabel",
		"type variations (buttons, labels, panels, log text)%s" % ("" if variations.is_empty() else ": missing " + ", ".join(variations)))
	t.check(ThemeBuilder.hp_color(10, 10) == ThemeBuilder.OK and ThemeBuilder.hp_color(4, 10) == ThemeBuilder.WARN
		and ThemeBuilder.hp_color(2, 10) == ThemeBuilder.DANGER and ThemeBuilder.hp_color(0, 10) == ThemeBuilder.DANGER, "hp_color: V1 thresholds")


func _all_nodes(n: Node, out: Array[Node]) -> void:
	out.append(n)
	for c in n.get_children(true):
		_all_nodes(c, out)


func _test_layout_and_focus() -> void:
	t.section("HUD layout and focus")
	var nodes: Array[Node] = []
	_all_nodes(hud, nodes)
	var buttons := 0
	var focusable := PackedStringArray()
	for n in nodes:
		if n is BaseButton:
			buttons += 1
			if (n as Control).focus_mode != Control.FOCUS_NONE:
				focusable.append("%s '%s'" % [n.get_class(), (n as BaseButton).get("text")])
	t.check(buttons >= 30, "HUD, dock and popover have buttons (%d)" % buttons)
	t.check(focusable.is_empty(), "no HUD/dock/popover button takes keyboard focus (Space never re-presses one): %s" % ", ".join(focusable))
	t.check(hud.dock.tabs.tab_focus_mode == Control.FOCUS_NONE, "dock tabs take no focus")
	var vp: Vector2 = hud.root.get_viewport_rect().size
	var rects := hud.get_blocking_rects()
	t.check(rects.size() == 2, "blocking rects: top bar + dock (%d)" % rects.size())
	if rects.size() == 2:
		t.check(rects[0].position.y == 0 and is_equal_approx(rects[0].size.x, vp.x) and rects[0].size.y >= TabletopHUD.TOP_BAR_HEIGHT - 1,
			"top bar spans the width at the top: %s" % rects[0])
		var d := rects[1]
		t.check(d.position.y >= rects[0].end.y and d.end.y <= vp.y and d.end.x <= vp.x and d.position.x > vp.x * 0.5,
			"dock sits right, below the bar, inside the window: %s (viewport %s)" % [d, vp])
	hud.set_toggle_state(&"dock", false)
	t.check(not hud.dock.visible and hud.get_blocking_rects().size() == 1 and not hud.dock_button.button_pressed,
		"collapsing the dock removes its blocking rect")
	hud.set_toggle_state(&"dock", true)
	t.check(hud.dock.visible and hud.dock_button.button_pressed, "the dock comes back")
	hud.dock.collapse_button.pressed.emit()
	t.check(not hud.dock.visible and not hud.dock_button.button_pressed, "the dock's » button collapses it and releases the ⚔ Combat toggle")
	hud.dock_button.button_pressed = true # a click: the state flips, then pressed fires
	hud.dock_button.pressed.emit()
	t.check(hud.dock.visible, "⚔ Combat shows it again")
	t.check(not hud.is_text_input_focused(), "no text focus initially")
	hud.dock.dice_panel.expr_edit.grab_focus()
	t.check(hud.is_text_input_focused(), "is_text_input_focused() while typing a dice expression")
	hud.root.get_viewport().gui_release_focus()
	t.check(not hud.is_text_input_focused(), "focus released")
	t.check(hud.title_label.text.contains(MAP_FILE) and hud.title_label.text.contains("20×20"), "title: map + placeholder grid: " + hud.title_label.text)
	S.set_map_pixel_size(Vector2(795, 555)) # what the 2D view does once the image is loaded
	t.check(hud.title_label.text.contains("20×14"), "title follows geometry_changed (V1 square cells): " + hud.title_label.text)
	var tips := PackedStringArray()
	for id: StringName in [&"walls", &"ruler", &"grid", &"fog", &"names", &"living", &"fit", &"exit"]:
		var b: Control = hud.top_bar.buttons[id]
		if not b.tooltip_text.contains("("):
			tips.append(str(id))
	t.check(tips.is_empty(), "top-bar tooltips name their hotkeys%s" % ("" if tips.is_empty() else ": missing " + ", ".join(tips)))


func _test_top_bar_overflow() -> void:
	t.section("top bar fits the window (overflow menu)")
	var bar := hud.top_bar
	bar.fit_to_width(1920.0)
	t.check(bar.overflowed_ids().is_empty(), "at 1920 px every button is visible")
	var full := bar.min_content_width()
	bar.fit_to_width(1280.0)
	t.check(bar.min_content_width() <= 1280.0, "at 1280 px the bar fits (%d px needed, %d overflowed)" % [int(full), bar.overflowed_ids().size()])
	bar.fit_to_width(760.0)
	var over := bar.overflowed_ids()
	t.check(not over.is_empty() and bar.min_content_width() <= 760.0, "at 760 px low-priority buttons move to the ⋯ menu (%s)" % ", ".join(PackedStringArray(over)))
	t.check(over.has(&"zoom_in") and over.has(&"names") and not over.has(&"exit") and not over.has(&"players") and not over.has(&"dock") and not over.has(&"more"),
		"zoom/names overflow first; Exit, Players, Combat and ⋯ never do")
	bar._fill_more_menu()
	var m := bar.more_button.get_popup()
	var names_idx := -1
	for i in m.item_count:
		if m.get_item_metadata(i) == &"names":
			names_idx = i
	t.check(names_idx >= 0 and m.is_item_checkable(names_idx), "the ⋯ menu lists the overflowed Names toggle as a check item")
	hud.set_toggle_state(&"names", true)
	bar._fill_more_menu()
	t.check(m.is_item_checked(names_idx), "…reflecting its state")
	_expect(hud.toggle_requested, func() -> void: m.id_pressed.emit(m.get_item_id(names_idx)), [&"names"], "pressing it in the ⋯ menu")
	var fs_idx := _item_index(m, "Fullscreen")
	_expect(hud.toggle_requested, func() -> void: m.id_pressed.emit(m.get_item_id(fs_idx)), [&"fullscreen"], "⋯ ▸ Fullscreen")
	bar._fit()
	t.check(bar.overflowed_ids().is_empty(), "back at the real width everything is visible again")


func _test_undo() -> void:
	t.section("undo and redo")
	var bar := hud.top_bar
	var c: CreatureState = enc.creatures[0]
	S.history.rebase()
	S.history.clear()
	t.check((bar.buttons[&"undo"] as Button).disabled and (bar.buttons[&"redo"] as Button).disabled, "nothing to undo or redo")
	var hp := c.hp
	enc.set_hp(c.id, hp - 1)
	await _frames(2)
	var undo: Button = bar.buttons[&"undo"]
	t.check(not undo.disabled and undo.tooltip_text.contains(c.name + " HP set to"), "↶ names the step: %s" % undo.tooltip_text)
	undo.pressed.emit()
	t.check(c.hp == hp and undo.disabled and not (bar.buttons[&"redo"] as Button).disabled, "↶ takes it back, ↷ is offered")
	for keys: Array in [[true, hp - 1, "Ctrl+Shift+Z does it again"], [false, hp, "Ctrl+Z takes it back"]]:
		var k := InputEventKey.new()
		k.keycode = KEY_Z
		k.pressed = true
		k.ctrl_pressed = true
		k.shift_pressed = keys[0]
		t.root.push_input(k)
		await _frames(1)
		t.check_eq(c.hp, keys[1], keys[2])
	enc.set_hp(c.id, hp - 1)
	S.history.settle()
	enc.set_hp(c.id, hp - 2)
	S.history.settle()
	var rows: Array = hud._undo_steps()
	t.check(rows.size() == 2 and str(rows[0][0]).contains(str(hp - 2)), "⋯ lists the last steps, newest first")
	(rows[1][2] as Callable).call()
	t.check_eq(c.hp, hp, "picking one goes back to before it")


func _record(a0: Variant = null, a1: Variant = null) -> void:
	_emitted.append([a0, a1])


func _find_button(prefix: String) -> BaseButton:
	var nodes: Array[Node] = []
	_all_nodes(hud.top_bar, nodes)
	for n in nodes:
		if n is BaseButton and str((n as BaseButton).get("text")).begins_with(prefix):
			return n
	return null


func _expect(sig: Signal, action: Callable, expected: Array, what: String) -> void:
	_emitted.clear()
	sig.connect(_record)
	action.call()
	sig.disconnect(_record)
	var got: Array = _emitted[0].slice(0, expected.size()) if _emitted.size() == 1 else []
	t.check(_emitted.size() == 1 and got == expected, "%s -> %s%s" % [what, sig.get_name(), expected])


func _test_signals() -> void:
	t.section("HUD -> controller signals")
	_expect(hud.exit_requested, func() -> void: _find_button("⬅").pressed.emit(), [], "Exit button")
	_expect(hud.fit_requested, func() -> void: _find_button("⛶").pressed.emit(), [], "Fit button")
	_expect(hud.zoom_requested, func() -> void: _find_button("+").pressed.emit(), [TabletopHUD.ZOOM_STEP], "Zoom-in button")
	_expect(hud.zoom_requested, func() -> void: _find_button("−").pressed.emit(), [1.0 / TabletopHUD.ZOOM_STEP], "Zoom-out button")
	_expect(hud.switch_view_requested, func() -> void: _find_button("🎲").pressed.emit(), [&"3d"], "3D button")
	_expect(hud.tool_requested, func() -> void: hud.tool_buttons[&"walls"].pressed.emit(), [&"walls"], "Walls button")
	_expect(hud.tool_requested, func() -> void: hud.tool_buttons[&"ruler"].pressed.emit(), [&"ruler"], "Ruler button")
	for what: StringName in [&"grid", &"fog", &"names", &"living"]:
		_expect(hud.toggle_requested, func() -> void: hud.toggle_buttons[what].pressed.emit(), [what], "%s toggle" % what)
	var popup := hud.effects_button.get_popup()
	var fire_menu: PopupMenu = null
	for c in popup.get_children():
		if c is PopupMenu and (c as PopupMenu).item_count > 0:
			for i in (c as PopupMenu).item_count:
				if (c as PopupMenu).get_item_text(i) == "Fireball":
					fire_menu = c
	t.check(fire_menu != null, "Effects menu lists Fireball")
	if fire_menu != null:
		var fire_id := fire_menu.get_item_id(_item_index(fire_menu, "Fireball"))
		_expect(hud.place_effect_requested, func() -> void: fire_menu.id_pressed.emit(fire_id),
			["Fireball", TabletopHUD.NO_CELL], "Effects ▸ Fireball")
	var c0 := enc.creatures[0]
	_emitted.clear()
	hud.select_creature_requested.connect(_record)
	hud.center_on_creature_requested.connect(_record)
	hud.dock.initiative_panel.creature_activated.emit(c0.id)
	hud.select_creature_requested.disconnect(_record)
	hud.center_on_creature_requested.disconnect(_record)
	t.check(_emitted.size() == 2 and _emitted[0][0] == c0.id and _emitted[1][0] == c0.id,
		"initiative row click -> select_creature_requested + center_on_creature_requested")


func _test_controller_methods() -> void:
	t.section("controller -> HUD methods")
	hud.set_active_tool(&"walls")
	t.check(hud.tool_buttons[&"walls"].button_pressed and not hud.tool_buttons[&"ruler"].button_pressed, "set_active_tool(&\"walls\")")
	hud.set_active_tool(&"select")
	t.check(not hud.tool_buttons[&"walls"].button_pressed, "set_active_tool(&\"select\") clears the tool buttons")
	hud.set_toggle_state(&"grid", true)
	hud.set_toggle_state(&"fog", false)
	t.check(hud.toggle_buttons[&"grid"].button_pressed and not hud.toggle_buttons[&"fog"].button_pressed, "set_toggle_state")
	hud.set_toggle_state(&"living", true)
	t.check(hud.toggle_buttons[&"living"].button_pressed and hud.living_popover.enabled_switch.button_pressed, "set_toggle_state(&\"living\") reaches the button and the popover switch")
	hud.set_toggle_state(&"living", false)
	hud.set_toggle_state(&"fullscreen", true)
	t.check(hud.fullscreen, "set_toggle_state(&\"fullscreen\") is remembered for the ⋯ menu")
	hud.set_toggle_state(&"fullscreen", false)
	var c1 := enc.creatures[1]
	hud.set_selected_creature(c1.id)
	t.check(hud.selected_creature_id == c1.id and hud.dock.initiative_panel.selected_id == c1.id, "set_selected_creature reaches the dock")


func _test_view_mode() -> void:
	t.section("set_view_mode: the same HUD serves 2D and 3D")
	hud.set_view_mode(&"3d")
	t.check(hud.view_mode == &"3d" and _find_button("🗺") != null and _find_button("🎲") == null, "in 3D the view button offers 2D")
	_expect(hud.switch_view_requested, func() -> void: _find_button("🗺").pressed.emit(), [&"2d"], "the 2D button")
	t.check(hud.toggle_buttons[&"fog"].disabled and hud.toggle_buttons[&"fog"].tooltip_text.contains("2D"), "fog of war is disabled in 3D with an explaining tooltip")
	t.check(not hud.tool_buttons[&"walls"].disabled and not hud.toggle_buttons[&"living"].disabled, "walls and living map stay available in 3D")
	hud.set_view_mode(&"2d")
	t.check(hud.view_mode == &"2d" and _find_button("🎲") != null and not hud.toggle_buttons[&"fog"].disabled, "back in 2D: 3D button, fog enabled")


func _test_living_popover() -> void:
	t.section("living-map popover")
	var pop := hud.living_popover
	hud.set_living_settings({"enabled": true, "water": 1.5, "weather": "snow", "embers": false, "max_lights": 4})
	t.check(pop.enabled_switch.button_pressed and hud.toggle_buttons[&"living"].button_pressed, "set_living_settings: enabled reaches the switch and the ✨ Living toggle")
	t.check(is_equal_approx(pop.sliders["water"].value, 1.5) and pop.weather_option.get_item_text(pop.weather_option.selected) == "Snow"
		and not pop.checks["embers"].button_pressed and int(pop.max_lights_spin.value) == 4, "…and fills sliders, weather, checks and the light cap")
	var s := pop.get_settings()
	t.check(is_equal_approx(float(s["intensity"]), 1.0) and is_equal_approx(float(s["water"]), 1.5) and s["weather"] == "snow" and s["max_lights"] == 4,
		"get_settings() returns the effective values (schema defaults for the rest)")
	_expect(hud.toggle_requested, func() -> void: pop.enabled_switch.button_pressed = false, [&"living"], "the popover switch")
	_expect(hud.living_settings_changed, func() -> void: pop.checks["fireflies"].button_pressed = true, [{"fireflies": true}], "a check box")
	_expect(hud.living_settings_changed, func() -> void:
		pop.weather_option.select(1)
		pop.weather_option.item_selected.emit(1), [{"weather": "rain"}], "the weather dropdown")
	pop.sliders["fog"].value = 0.4
	pop.sliders["wind"].value = 2.0
	t.check(pop._pending.has("fog") and pop._pending.has("wind"), "slider changes are coalesced while dragging")
	_expect(hud.living_settings_changed, pop._flush, [{"fog": 0.4, "wind": 2.0}], "…and emitted together as one patch")
	_expect(hud.living_settings_changed, func() -> void: pop.settings_changed.emit({"enabled": false}), [{"enabled": false}], "an enabled patch")
	t.check(not hud.toggle_buttons[&"living"].button_pressed, "…also updates the ✨ Living toggle")
	var saved := {"enabled": true, "weather": "rain", "fog": 0.2}
	_expect(hud.living_overrides_saved, func() -> void: hud._on_living_saved(MediaFiles.normalize_path(S.map_path), saved), [saved],
		"the Animate dialog's saved overrides for this map")
	t.check(hud.toggle_buttons[&"living"].button_pressed and pop.weather_option.get_item_text(pop.weather_option.selected) == "Rain",
		"…fill the toggle and the popover")
	_emitted.clear()
	hud.living_overrides_saved.connect(_record)
	hud._on_living_saved("/elsewhere/other map.jpg", {"enabled": false})
	hud.living_overrides_saved.disconnect(_record)
	t.check(_emitted.is_empty() and hud.toggle_buttons[&"living"].button_pressed, "a save for another map is ignored")
	pop.open_below(hud.toggle_buttons[&"living"])
	t.check(pop.visible and hud.is_text_input_focused(), "open_below shows the popover; hotkeys are held back while it is open")
	pop.hide()


func _test_player_view() -> void:
	t.section("📡 Player View button follows the PlayerView autoload")
	var pv: Node = t.root.get_node_or_null("PlayerView")
	if not t.check(pv != null, "PlayerView autoload present"):
		return
	t.check(hud.player_view_button.text == "📡 Players" and not hud.player_view_button.disabled, "stopped: plain label")
	pv.status_changed.emit(true, PackedStringArray(["http://10.0.0.5:8080"]), "")
	t.check(hud.player_view_button.text.begins_with("📡 Players") and hud.player_view_button.theme_type_variation == &"LiveButton"
		and hud.player_view_button.tooltip_text.contains("http://10.0.0.5:8080"), "running: live style, URL in the tooltip")
	pv.clients_changed.emit(3)
	t.check(hud.player_view_button.text == "📡 Players · 3", "client count in the label: " + hud.player_view_button.text)
	pv.status_changed.emit(false, PackedStringArray(), "")
	t.check(hud.player_view_button.text == "📡 Players" and hud.player_view_button.theme_type_variation == &"ToolbarButton", "stopped again")
	var toasts_before := hud._toast_box.get_child_count()
	pv.status_changed.emit(false, PackedStringArray(), "port 8080 is in use")
	t.check(hud._toast_box.get_child_count() == mini(TabletopHUD.MAX_TOASTS, toasts_before + 1), "a server error is toasted")
	pv.status_changed.emit(false, PackedStringArray(), "port 8080 is in use")
	t.check(hud._toast_box.get_child_count() == mini(TabletopHUD.MAX_TOASTS, toasts_before + 1), "…but the same error is not repeated at once")
	hud.player_view_button.pressed.emit()
	await _frames(1)
	t.check(hud._pv_popup != null and is_instance_valid(hud._pv_popup) and hud._pv_popup is PlayerViewPopup and hud._pv_popup.visible,
		"the button opens the PlayerViewPopup")
	t.check(hud.is_text_input_focused(), "hotkeys are held back while the popup is open")
	hud._pv_popup.hide()
	await _frames(2)
	t.check(not hud.is_text_input_focused(), "…and free again once it is closed")


func _test_token_menu() -> void:
	t.section("token menu acts through Session.encounter")
	var c := _by_name("Cultist")
	var log_before := enc.log.size()
	hud.open_token_menu(c.id, Vector2(400, 300))
	await _frames(1)
	var m := _open_menu()
	t.check(m != null and m.visible, "open_token_menu shows a popup")
	var wanted := PackedStringArray()
	for text in ["Damage…", "Heal…", "Set HP…", "Temp HP…", "Conditions", "Hide from players", "Initiative", "Edit creature…", "Duplicate", "Remove from map…"]:
		if _item_index(m, text) < 0:
			wanted.append(text)
	t.check(wanted.is_empty(), "menu items%s" % ("" if wanted.is_empty() else ": missing " + ", ".join(wanted)))
	t.check(m.get_node_or_null("DeathSaves") == null, "no death-save entries for an NPC at full HP")
	var conds: PopupMenu = m.get_node("Conditions")
	var names := ConditionCatalog.sorted_names()
	var icons := 0
	for i in conds.item_count:
		if conds.get_item_icon(i) != null and conds.is_item_checkable(i):
			icons += 1
	t.check(conds.item_count == 18 and icons == 18 and conds.get_item_text(0).contains("Blinded") and conds.get_item_text(0).contains(ConditionCatalog.glyph_of("Blinded")),
		"Conditions ▸ 18 checkable items with color icons and glyphs, alphabetical")
	var prone := names.find("Prone")
	conds.id_pressed.emit(prone)
	t.check(c.has_condition("Prone") and conds.is_item_checked(prone) and _last_log() == "Cultist gained Prone", "Conditions ▸ Prone toggles through the encounter (logged)")
	conds.id_pressed.emit(prone)
	t.check(not c.has_condition("Prone") and not conds.is_item_checked(prone), "and back off")
	m.id_pressed.emit(TabletopHUD.TM_VISIBILITY)
	t.check(not c.is_visible and _last_log() == "Cultist hidden from players", "Hide from players")
	enc.set_visible(c.id, true)
	var init: PopupMenu = m.get_node("Initiative")
	t.check(init.item_count == 4, "Initiative ▸ add/remove, roll, set…, clear")
	init.id_pressed.emit(TabletopHUD.TM_INITIATIVE)
	t.check(not enc.is_in_initiative(c.id), "Remove from initiative")
	init.id_pressed.emit(TabletopHUD.TM_INITIATIVE)
	t.check(enc.is_in_initiative(c.id), "Add to initiative")
	init.id_pressed.emit(TabletopHUD.TM_INIT_ROLL)
	t.check(c.initiative_rolled and _last_log().contains("rolled") and _last_log().contains("initiative"), "Roll initiative (logged): " + _last_log())
	init.id_pressed.emit(TabletopHUD.TM_INIT_CLEAR)
	t.check(not c.initiative_rolled, "Clear initiative")
	init.id_pressed.emit(TabletopHUD.TM_INIT_SET)
	t.check(_dialog() is EnterInitiativeDialog and (_dialog() as EnterInitiativeDialog).creature_ids == [c.id], "Set initiative… opens the initiative dialog for that creature")
	_dialog().hide()
	m.id_pressed.emit(TabletopHUD.TM_DAMAGE_DLG)
	t.check(_dialog() is HpDialog and (_dialog() as HpDialog).hp_mode == &"damage" and (_dialog() as HpDialog).creature_ids == [c.id], "Damage… opens the HP dialog in damage mode")
	t.check(hud.is_text_input_focused(), "hotkeys are held back while a dialog is open")
	_dialog().hide()
	m.id_pressed.emit(TabletopHUD.TM_TEMP_HP_DLG)
	t.check(_dialog() is HpDialog and (_dialog() as HpDialog).hp_mode == &"temp", "Temp HP… opens it in temp mode")
	_dialog().hide()
	m.id_pressed.emit(TabletopHUD.TM_EDIT)
	t.check(_dialog() is CreatureEditorDialog and (_dialog() as CreatureEditorDialog).creature_id == c.id, "Edit creature… opens the editor")
	_dialog().hide()
	var count := enc.creatures.size()
	_emitted.clear()
	hud.select_creature_requested.connect(_record)
	m.id_pressed.emit(TabletopHUD.TM_DUPLICATE)
	hud.select_creature_requested.disconnect(_record)
	var copy := _by_name("Cultist 2")
	t.check(enc.creatures.size() == count + 1 and copy != null and copy.token_path == c.token_path and copy.position != c.position
		and _emitted.size() == 1 and _emitted[0][0] == copy.id, "Duplicate adds \"Cultist 2\" beside the original and selects it")
	t.check(hud.numbered_name("Cultist") == "Cultist 3", "the next copy would be \"Cultist 3\"")
	for n in ["Goblin 1", "Goblin 2"]:
		enc.add_creature(CreatureState.create(n, 7), false)
	t.check(hud.numbered_name("Goblin") == "Goblin 3", "launcher-style numbering: \"Goblin 1\" + \"Goblin 2\" -> \"Goblin 3\", never a bare \"Goblin\"")
	enc.remove_creature(_by_name("Goblin 1").id)
	t.check(hud.numbered_name("Goblin") == "Goblin 1", "…the first free number is reused")
	enc.remove_creature(_by_name("Goblin 2").id)
	t.check(hud.numbered_name("Goblin") == "Goblin", "…and with no Goblin left the bare name is free again")
	m.id_pressed.emit(TabletopHUD.TM_REMOVE)
	t.check(enc.get_creature(c.id) != null and _dialog() is ConfirmDialog, "Remove from map asks first")
	t.check(hud.accept_dialog(), "accept_dialog() presses OK")
	t.check(enc.get_creature(c.id) == null and _last_log() == "Cultist removed", "…and the creature is removed (logged)")
	t.check(enc.log.size() > log_before and S.is_dirty(), "the changes are logged and scheduled for autosave")
	m.hide()
	await _frames(2)
	t.check(not is_instance_valid(m), "closed menus are freed")
	hud.open_token_menu("no-such-id", Vector2(10, 10))
	t.check(_open_menu() == null or not _open_menu().visible, "unknown creature id: no menu")
	# a dying PC gets the death-save submenu
	var pc := _by_name("Aasimar Cleric")
	enc.damage(pc.id, pc.hp + pc.hp_temp)
	hud.open_token_menu(pc.id, Vector2(400, 300))
	await _frames(1)
	m = _open_menu()
	var ds: PopupMenu = m.get_node_or_null("DeathSaves")
	t.check(ds != null and ds.item_count == 4, "a PC at 0 HP gets Death saves ▸ success / failure / roll / stabilize")
	ds.id_pressed.emit(TabletopHUD.TM_DEATH_SUCCESS)
	t.check(int(pc.death_saves["successes"]) == 1 and _last_log().contains("succeeds on a death save"), "Death save ✓ (logged)")
	ds.id_pressed.emit(TabletopHUD.TM_DEATH_FAILURE)
	t.check(int(pc.death_saves["failures"]) == 1, "Death save ✗")
	ds.id_pressed.emit(TabletopHUD.TM_STABILIZE)
	t.check(pc.has_condition("Stable"), "Stabilize")
	m.hide()
	await _frames(1)
	enc.heal(pc.id, pc.hp_max)


func _test_effect_menu() -> void:
	t.section("effect menu")
	var e := enc.effects[0]
	var r := e.radius
	hud.open_effect_menu(e.id, Vector2(500, 300))
	await _frames(1)
	var m := _open_menu()
	t.check(m != null and m.visible, "open_effect_menu shows a popup")
	var resize: PopupMenu = m.get_node("Resize")
	resize.id_pressed.emit(TabletopHUD.EM_GROW)
	t.check(e.radius == r + 1, "Resize ▸ Grow -> update_effect radius %d" % e.radius)
	resize.id_pressed.emit(TabletopHUD.EM_SIZE_BASE + 3)
	t.check(e.radius == 3 and _last_log().contains("resized to 3"), "Resize ▸ 3 sq (logged)")
	t.check(m.is_item_disabled(_item_index(m, "Rotate")), "Rotate is disabled for a circle")
	var inside := enc.creatures_in_effect(e.id)
	if t.check(not inside.is_empty(), "the fixture's Fireball covers creatures (%d)" % inside.size()):
		m.id_pressed.emit(TabletopHUD.EM_DAMAGE_AREA)
		var d := _dialog() as HpDialog
		t.check(d != null and d.hp_mode == &"damage" and d.creature_ids.size() == inside.size() and d.creature_ids.has(inside[0].id),
			"Damage creatures in area… opens the HP dialog for everyone inside")
		d.hide()
	m.id_pressed.emit(TabletopHUD.EM_VISIBILITY)
	t.check(not e.visible, "Hide from players -> update_effect visible false")
	m.id_pressed.emit(TabletopHUD.EM_REMOVE)
	t.check(enc.get_effect(e.id) == null, "Remove effect")
	m.hide()
	await _frames(1)
	var cone := MapEffect.create("Burning Hands", "cone", Vector2(5, 5), 3, "#ff6600")
	enc.add_effect(cone)
	hud.open_effect_menu(cone.id, Vector2(500, 300))
	await _frames(1)
	m = _open_menu()
	t.check(not m.is_item_disabled(_item_index(m, "Rotate")), "Rotate is enabled for a cone")
	(m.get_node("Rotate") as PopupMenu).id_pressed.emit(TabletopHUD.EM_ROT_CW_45)
	t.check(is_equal_approx(cone.rotation, 45.0), "Rotate ▸ +45°")
	(m.get_node("Rotate") as PopupMenu).id_pressed.emit(TabletopHUD.EM_ROT_CCW_15)
	t.check(is_equal_approx(cone.rotation, 30.0), "Rotate ▸ −15°")
	m.hide()
	await _frames(1)
	hud.confirm_remove_effect(cone.id)
	t.check(hud.has_open_dialog() and (_dialog() as AcceptDialog).dialog_text.contains("Burning Hands") and enc.get_effect(cone.id) != null,
		"confirm_remove_effect asks first (Delete key)")
	(_dialog() as AcceptDialog).get_cancel_button().pressed.emit()
	await _frames(2)
	t.check(enc.get_effect(cone.id) != null and not hud.has_open_dialog(), "Cancel keeps the effect")
	hud.confirm_remove_effect(cone.id)
	t.check(hud.accept_dialog(), "…OK removes it")
	await _frames(2)
	t.check(enc.get_effect(cone.id) == null, "the effect is gone")


func _test_map_menu() -> void:
	t.section("map menu")
	hud.open_map_menu(Vector2i(3, 4), Vector2(600, 400))
	await _frames(1)
	var m := _open_menu()
	t.check(m != null and m.visible, "open_map_menu shows a popup")
	_expect(hud.tool_requested, func() -> void: m.id_pressed.emit(TabletopHUD.MM_WALLS), [&"walls"], "Map ▸ Paint walls")
	_expect(hud.tool_requested, func() -> void: m.id_pressed.emit(TabletopHUD.MM_MEASURE), [&"ruler"], "Map ▸ Measure")
	_expect(hud.fit_requested, func() -> void: m.id_pressed.emit(TabletopHUD.MM_FIT), [], "Map ▸ Fit map")
	_expect(hud.tool_requested, func() -> void: m.id_pressed.emit(TabletopHUD.MM_CALIBRATE), [&"calibrate"], "Map ▸ Calibrate grid…")
	t.check(m.get_item_index(TabletopHUD.MM_SUGGEST_WALLS) >= 0 and m.get_item_text(m.get_item_index(TabletopHUD.MM_SUGGEST_WALLS)).contains("Suggest walls"),
		"Map ▸ Suggest walls… is listed")
	t.check(hud.calibration_panel != null and not hud.calibration_panel.is_open() and hud.wall_suggest_panel != null and not hud.wall_suggest_panel.is_open(),
		"the calibration and wall-suggestion panels exist, closed")
	hud.open_calibration()
	var vp_h: float = hud.root.get_viewport_rect().size.y
	t.check(hud.calibration_panel.is_open() and hud.calibration_panel.position.x == TabletopHUD.MARGIN * 2.0
		and is_equal_approx(hud.calibration_panel.get_rect().end.y, vp_h - TabletopHUD.MARGIN * 2.0) and hud.calibration_panel.size.x >= GridCalibrationPanel.WIDTH and hud.calibration_panel.size.x < GridCalibrationPanel.WIDTH + 60.0
		and hud.calibration_panel.size.y < vp_h * 0.5, "open_calibration shows the panel in the bottom-left corner at its fixed width (%s)" % hud.calibration_panel.get_rect())
	hud.close_calibration()
	t.check(not hud.calibration_panel.is_open(), "close_calibration hides it")
	var cats: PopupMenu = m.get_node("PlaceEffect")
	var damage: PopupMenu = cats.get_node("Damage")
	var fb := _item_index(damage, "Fireball")
	_expect(hud.place_effect_requested, func() -> void: damage.id_pressed.emit(damage.get_item_id(fb)),
		["Fireball", Vector2i(3, 4)], "Map ▸ Place effect here ▸ Damage ▸ Fireball")
	t.check(m.is_item_disabled(_item_index(m, "Clear walls…")), "Clear walls… disabled without walls")
	m.id_pressed.emit(TabletopHUD.MM_ADD_CREATURE)
	var d := _dialog() as CreatureEditorDialog
	t.check(d != null and d.creature_id == "" and d.add_cell == Vector2i(3, 4) and d.title.contains("(3, 4)"), "Add creature here… opens the editor in add mode at the cell")
	d.name_edit.text = "Test Orc"
	d.hp_spin.value = 15
	d.hp_max_spin.value = 15
	var n := enc.creatures.size()
	t.check(hud.accept_dialog(), "Add")
	var orc := _by_name("Test Orc")
	t.check(enc.creatures.size() == n + 1 and orc != null and orc.position == Vector2i(3, 4) and orc.hp == 15 and _last_log() == "Test Orc added",
		"the creature is added at the cell (logged)")
	m.hide()
	await _frames(1)
	enc.paint_walls([Vector2i(1, 1), Vector2i(2, 1)], true)
	hud.open_map_menu(Vector2i(1, 1), Vector2(600, 400))
	await _frames(1)
	m = _open_menu()
	t.check(not m.is_item_disabled(_item_index(m, "Clear walls…")), "Clear walls… enabled with walls")
	m.id_pressed.emit(TabletopHUD.MM_CLEAR_WALLS)
	t.check(enc.walls.size() == 2 and _dialog() is ConfirmDialog, "Clear walls… asks first")
	hud.accept_dialog()
	t.check(enc.walls.is_empty() and _last_log().contains("Cleared 2 wall"), "…then clears them (logged)")
	var effects := enc.effects.size()
	m.id_pressed.emit(TabletopHUD.MM_CLEAR_EFFECTS)
	t.check(effects > 0 and _dialog() is ConfirmDialog, "Clear all effects… asks first")
	hud.accept_dialog()
	t.check(enc.effects.is_empty(), "…then removes them")
	m.hide()
	await _frames(1)


func _test_dock_initiative() -> void:
	t.section("CombatDock: initiative tab")
	var dock := hud.dock
	t.check(dock.encounter == enc, "the dock binds to Session.encounter")
	var panel := dock.initiative_panel
	await _frames(1)
	t.check(panel._rows.size() == enc.initiative.combatants.size(), "one initiative row per combatant (%d)" % panel._rows.size())
	if enc.initiative.in_combat: # the fixture may have been saved mid-fight
		panel._combat_btn.pressed.emit()
		t.check(not enc.initiative.in_combat, "End (fixture was in combat) -> encounter.end_combat")
	var pc := _by_name("Artificer")
	enc.set_initiative(pc.id, null)
	await _frames(1)
	t.check((panel._rows[pc.id]["name"] as Label).text.contains("roll?") and panel._players_btn.text.contains("(1)"),
		"a PC without initiative is marked pending; the Players button counts it")
	panel._combat_btn.pressed.emit()
	await _frames(1)
	t.check(enc.initiative.in_combat and enc.initiative.round_number == 1, "Start -> encounter.start_combat")
	var d := _dialog() as EnterInitiativeDialog
	t.check(d != null and d.creature_ids.has(pc.id) and (d.rows[pc.id]["name"] as Label).text.contains("needs a roll"),
		"…and opens the player-roll dialog with the pending PC highlighted")
	(d.rows[pc.id]["edit"] as LineEdit).text = "19"
	t.check(hud.accept_dialog() and pc.initiative_rolled and is_equal_approx(pc.initiative, 19.0), "typing 19 + Apply sets the initiative")
	t.check(dock.round_label.text.begins_with("Round 1"), "the dock header shows the round: " + dock.round_label.text)
	var first := enc.initiative.active_id
	panel._next_btn.pressed.emit()
	t.check(enc.initiative.active_id != first, "Next -> encounter.next_turn")
	panel._prev_btn.pressed.emit()
	t.check(enc.initiative.active_id == first, "Prev -> encounter.prev_turn")
	var last := enc.initiative.combatants[enc.initiative.combatants.size() - 1]
	var edit: LineEdit = panel._rows[last.id]["init"]
	edit.text = "23"
	edit.text_submitted.emit("23")
	await _frames(1)
	t.check(last.initiative_rolled and is_equal_approx(last.initiative, 23.0) and enc.initiative.combatants[0] == last,
		"typing 23 in a row sets that creature's initiative and re-sorts")
	t.check(enc.initiative.active_id == first, "entering a value never moves the turn")
	var rows_before := panel._list.get_child_count()
	await _frames(1)
	t.check(panel._list.get_child_count() == rows_before, "refreshes reuse rows")
	var rat := _by_name("Giant Rat")
	enc.set_condition(rat.id, "Poisoned", true)
	enc.set_condition(rat.id, "Prone", true)
	await _frames(1)
	t.check((panel._rows[rat.id]["badges"] as HBoxContainer).get_child_count() == 2, "condition badges per row")
	for cond in ["Blinded", "Charmed", "Deafened", "Frightened", "Grappled"]:
		enc.set_condition(rat.id, cond, true)
	await _frames(1)
	var badge_box: HBoxContainer = panel._rows[rat.id]["badges"]
	t.check(badge_box.get_child_count() == InitiativePanel.MAX_BADGES + 1 and (badge_box.get_child(InitiativePanel.MAX_BADGES) as Label).text == "+%d" % (rat.conditions.size() - InitiativePanel.MAX_BADGES)
		and (panel._rows[rat.id]["name"] as Label).custom_minimum_size.x >= InitiativePanel.NAME_MIN_PX,
		"seven conditions: %d badges + \"+N\", the name keeps its minimum width" % InitiativePanel.MAX_BADGES)
	for cond in ["Blinded", "Charmed", "Deafened", "Frightened", "Grappled"]:
		enc.set_condition(rat.id, cond, false)
	await _frames(1)
	enc.damage(rat.id, 100)
	await _frames(1)
	t.check((panel._rows[rat.id]["name"] as Label).text.contains("skipped"), "a Dead creature's row says it is skipped")
	panel.open_row_menu(rat.id, Vector2(300, 300))
	t.check(panel._menu != null and panel._menu.visible, "right-click opens the row menu")
	panel._menu.id_pressed.emit(InitiativePanel.RM_HEAL)
	t.check(_dialog() is HpDialog and (_dialog() as HpDialog).hp_mode == &"heal", "row menu ▸ Heal… opens the HP dialog")
	_dialog().hide()
	panel._menu.id_pressed.emit(InitiativePanel.RM_EDIT)
	t.check(_dialog() is CreatureEditorDialog, "row menu ▸ Edit creature… opens the editor")
	_dialog().hide()
	panel._menu.id_pressed.emit(InitiativePanel.RM_LEAVE)
	t.check(not enc.is_in_initiative(rat.id), "row menu ▸ Remove from combat")
	panel._menu.hide()
	enc.set_in_initiative(rat.id, true)
	var dbl := InputEventMouseButton.new()
	dbl.button_index = MOUSE_BUTTON_LEFT
	dbl.pressed = true
	dbl.double_click = true
	panel._on_row_input(dbl, pc.id)
	t.check(_dialog() is CreatureEditorDialog and (_dialog() as CreatureEditorDialog).creature_id == pc.id, "double-click on a row edits the creature")
	_dialog().hide()
	panel._players_btn.pressed.emit()
	t.check(_dialog() is EnterInitiativeDialog and (_dialog() as EnterInitiativeDialog).creature_ids.size() >= 5, "Players… lists every PC")
	_dialog().hide()
	panel._roll_btn.pressed.emit()
	t.check(_last_log().contains("initiative"), "Roll NPCs logs the rolls: " + _last_log())
	panel._combat_btn.pressed.emit()
	t.check(not enc.initiative.in_combat and dock.round_label.text == "", "End -> encounter.end_combat; the header clears")
	enc.heal(rat.id, 5)
	enc.set_condition(rat.id, "Dead", false)


func _test_dock_dice() -> void:
	t.section("CombatDock: dice tab")
	var dice := hud.dock.dice_panel
	var n := enc.log.size()
	var res := dice.roll("2d6+3")
	t.check(res.ok() and res.total >= 5 and res.total <= 15 and enc.log.size() == n + 1 and
		enc.log.get_entries()[-1]["type"] == "dice", "dice roll 2d6+3 = %d is logged as dice" % res.total)
	t.check(dice.result_label.text == str(res.total) and not dice.error_label.visible, "big result shown")
	var bad := dice.roll("2d6+banana")
	t.check(not bad.ok() and dice.error_label.visible and dice.error_label.text.begins_with("Error:") and enc.log.size() == n + 1,
		"invalid expression: error shown, nothing rolled or logged")
	dice.expr_edit.text = "2d"
	dice.expr_edit.grab_focus()
	dice.expr_edit.text_submitted.emit("2d")
	t.check(dice.expr_edit.has_focus() and dice.expr_edit.get_selected_text() == "2d", "Enter on an invalid expression keeps the field focused with the text selected (the next key replaces it)")
	var mod_edit := dice.modifier_spin.get_line_edit()
	mod_edit.grab_focus()
	mod_edit.text = "2"
	mod_edit.text_submitted.emit("2")
	var released := not mod_edit.has_focus()
	await _frames(1) # the SpinBox applies the typed value on the next frame
	t.check(released and int(dice.modifier_spin.value) == 2, "Enter in the Mod box releases the focus (hotkeys work again) and applies the value")
	dice.modifier_spin.value = 0
	dice.expr_edit.text = "1d20adv"
	dice.expr_edit.text_submitted.emit("1d20adv")
	t.check(enc.log.size() == n + 2 and not dice.error_label.visible, "Enter in the expression box rolls")
	dice.set_adv_mode("adv")
	t.check(dice.adv_button.button_pressed and not dice.dis_button.button_pressed, "Adv toggle")
	t.check(dice.quick_expression("1d20") == "2d20kh1", "advantage rewrites the quick d20: " + dice.quick_expression("1d20"))
	dice.modifier_spin.value = 3
	t.check(dice.quick_expression("1d20") == "2d20kh1+3" and dice.quick_expression("2d6") == "2d6+3",
		"the modifier is added to quick dice; advantage leaves damage dice alone")
	var q := dice.quick_roll("1d20")
	t.check(q.ok() and q.canonical == "2d20kh1+3" and _last_log() == "DM: 2d20kh1+3 = %d" % q.total, "quick d20 rolls 2d20kh1+3 (logged)")
	var dmg := dice.roll("8d6")
	t.check(dmg.ok() and dmg.canonical == "8d6", "typed 8d6 with Adv on still rolls 8d6")
	dice.set_adv_mode("dis")
	t.check(dice.quick_expression("1d20") == "2d20kl1+3", "disadvantage keeps the lowest")
	dice.set_adv_mode("")
	dice.modifier_spin.value = 0
	t.check(dice.history.size() >= 4 and dice.history[0]["expr"] == "8d6", "history is newest first (%d)" % dice.history.size())
	dice.clear_history()
	t.check(dice.history.is_empty() and dice.history_view.get_parsed_text().strip_edges() == "", "Clear history")


func _test_dock_log() -> void:
	t.section("CombatDock: log tab")
	var log_panel := hud.dock.log_panel
	t.check(log_panel.type_filter.item_count == CombatLog.TYPES.size() + 1 and log_panel.type_filter.get_item_text(CombatLog.TYPES.find("temp_hp") + 1) == "Temp HP",
		"the filter lists every log type (%d)" % (log_panel.type_filter.item_count - 1))
	var text := log_panel.text_view.get_parsed_text()
	t.check(text.contains("[DICE]") and text.contains("DM: 2d6+3"), "log tab shows dice entries with a type badge")
	var dice_idx := CombatLog.TYPES.find("dice") + 1
	log_panel.type_filter.select(dice_idx)
	log_panel.rebuild()
	t.check(not log_panel.text_view.get_parsed_text().contains("takes") and log_panel.text_view.get_parsed_text().contains("2d6+3"),
		"log type filter")
	log_panel.type_filter.select(0)
	log_panel.search_edit.text = "Cultist"
	log_panel.rebuild()
	t.check(log_panel.text_view.get_parsed_text().contains("Cultist") and not log_panel.text_view.get_parsed_text().contains("2d6+3"),
		"log search")
	log_panel.search_edit.text = ""
	log_panel.rebuild()
	t.check(log_panel.count_label.text.contains("entries"), "entry count: " + log_panel.count_label.text)
	log_panel.follow_button.button_pressed = false
	t.check(not log_panel.text_view.scroll_following, "autoscroll can be paused")
	log_panel.follow_button.button_pressed = true
	t.check(log_panel.text_view.scroll_following, "…and resumed")
	log_panel.clear_button.pressed.emit()
	var confirm: ConfirmDialog = null
	for child in log_panel.get_children():
		if child is ConfirmDialog:
			confirm = child
	t.check(confirm != null and enc.log.size() > 0, "Clear asks first")
	confirm.get_ok_button().pressed.emit()
	await _frames(1)
	t.check(enc.log.size() == 0 and log_panel.text_view.get_parsed_text().strip_edges() == "", "…then clears the log")


func _test_toasts() -> void:
	t.section("toasts and guards")
	var box: VBoxContainer = hud._toast_box
	var before := box.get_child_count()
	hud.show_toast("Hello", &"success")
	t.check(box.get_child_count() == mini(before + 1, TabletopHUD.MAX_TOASTS), "show_toast adds a toast")
	hud.show_toast("Hello", &"success")
	var merged: Label = box.get_child(box.get_child_count() - 1).get_child(0)
	t.check(box.get_child_count() == mini(before + 1, TabletopHUD.MAX_TOASTS) and merged.text == "Hello  ×2", "the same text again merges into a ×2 counter")
	var toast_lbl: Label = box.get_child(box.get_child_count() - 1).get_child(0)
	t.check(toast_lbl.custom_minimum_size.x >= 240.0 and toast_lbl.custom_minimum_size.x <= 560.0, "toasts wrap at a sane width (%d px)" % toast_lbl.custom_minimum_size.x)
	for i in 6:
		hud.show_toast("spam %d" % i)
	t.check(box.get_child_count() <= TabletopHUD.MAX_TOASTS, "at most %d toasts at once" % TabletopHUD.MAX_TOASTS)
	t.check(box.anchor_left == 0.0 and box.anchor_right == 0.0 and box.anchor_bottom == 1.0, "toasts sit in the bottom-left corner, off the map center")
	hud.open_hp_dialog([], &"damage")
	hud.open_creature_editor("no-such-id")
	hud.open_hp_dialog(["no-such-id"], &"heal")
	t.check(not hud.has_open_dialog(), "dialogs are not opened for unknown or empty targets")
	S.save_failed.emit("disk full")
	var last: Label = box.get_child(box.get_child_count() - 1).get_child(0)
	t.check(last.text.contains("disk full"), "Session.save_failed shows an error toast")
	S.save_failed.emit("disk full")
	t.check(box.get_child(box.get_child_count() - 1).get_child(0) == last, "the same save error is not repeated at once")
	await _frames(1)
