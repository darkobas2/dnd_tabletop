class_name InitiativePanel
extends VBoxContainer

## Initiative tab: combat controls and one row per combatant (rows are updated in place, never
## rebuilt while typing). Click = select + center, double-click = edit, right-click = menu.

signal creature_activated(id: String)
signal message(text: String, kind: StringName)
signal hp_dialog_requested(creature_ids: Array, mode: StringName)
signal edit_requested(creature_id: String)
signal initiative_dialog_requested(creature_ids: Array)
signal remove_requested(creature_id: String)
signal sheet_requested(creature_id: String)
## End combat was pressed; [param creature_ids]: the player characters who were in it.
signal combat_ended(creature_ids: Array)

const DEAD_COLOR := Color("#6b7280")
const HIDDEN_COLOR := Color("#64748b")
const ACTIVE_BG := Color(0.13, 0.55, 0.30, 0.35)
const ROW_BG := Color(0.10, 0.11, 0.15, 0.85)
const MAX_BADGES := 3
## The name never shrinks below this; condition badges collapse into "+N" first.
const NAME_MIN_PX := 96.0
enum { RM_CENTER = 1, RM_EDIT, RM_DAMAGE, RM_HEAL, RM_ROLL, RM_SET, RM_CLEAR, RM_LEAVE, RM_REMOVE, RM_SHEET, RM_REACTION }

var encounter: EncounterState = null
## What each creature spent of its turn (the Session's); its pips show under the active row.
var turns: TurnEconomy = null
var selected_id: String = ""
## creature -> its player's real name ("" = none known); the HUD reads it from the character.
var player_of: Callable = func(_c: CreatureState) -> String: return ""

var _combat_btn: Button
var _roll_btn: Button
var _players_btn: Button
var _reset_btn: Button
var _prev_btn: Button
var _next_btn: Button
var _round_label: Label
var _list: VBoxContainer
var _empty_label: Label
## id -> {panel, marker, name, badges, badges_key, hp, init}
var _rows: Dictionary = {}
var _refresh_queued: bool = false
var _menu: PopupMenu = null


func _init() -> void:
	add_theme_constant_override("separation", 6)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 4)
	add_child(bar)
	_combat_btn = _button(bar, "⚔ Start", "Start combat: NPCs without initiative are rolled, players are asked for theirs")
	_combat_btn.pressed.connect(_on_combat_pressed)
	_roll_btn = _button(bar, "🎲 NPCs", "Roll initiative for every NPC (1d20 + modifier)")
	_roll_btn.pressed.connect(_on_roll_pressed)
	_players_btn = _button(bar, "✍ Players…", "Enter the players' own initiative rolls (or roll for them)")
	_players_btn.pressed.connect(func() -> void: initiative_dialog_requested.emit([]))
	_reset_btn = _button(bar, "↺ Reset", "Reset combat: everyone back where they stood at ⚔ Start, initiative rolls cleared")
	_reset_btn.pressed.connect(_on_reset_pressed)
	var bar2 := HBoxContainer.new()
	bar2.add_theme_constant_override("separation", 4)
	add_child(bar2)
	_prev_btn = _button(bar2, "◀ Prev", "Previous turn (Shift+Space)")
	_prev_btn.pressed.connect(_on_prev_pressed)
	_prev_btn.size_flags_stretch_ratio = 0.8
	_next_btn = _button(bar2, "Next turn ▶", "Next turn (Space) — Dead creatures are skipped")
	_next_btn.theme_type_variation = &"PrimaryButton"
	_next_btn.pressed.connect(_on_next_pressed)
	_next_btn.size_flags_stretch_ratio = 1.4
	_round_label = Label.new()
	_round_label.theme_type_variation = &"DimLabel"
	add_child(_round_label)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 3)
	scroll.add_child(_list)
	_empty_label = Label.new()
	_empty_label.text = "No creatures in the initiative."
	_empty_label.theme_type_variation = &"DimLabel"
	_list.add_child(_empty_label)


func _exit_tree() -> void:
	bind_encounter(null)


func bind_encounter(enc: EncounterState) -> void:
	if encounter != null:
		for pair: Array in _links():
			var sig: Signal = pair[0]
			if sig.is_connected(pair[1]):
				sig.disconnect(pair[1])
	if turns != null and turns.changed.is_connected(_on_turns_changed):
		turns.changed.disconnect(_on_turns_changed)
	turns = TurnEconomy.for_encounter(enc)
	if turns != null:
		turns.changed.connect(_on_turns_changed)
	encounter = enc
	if encounter != null:
		for pair: Array in _links():
			var sig: Signal = pair[0]
			sig.connect(pair[1])
	_queue_refresh()


func set_selected_creature(id: String) -> void:
	selected_id = id
	_queue_refresh()


func _links() -> Array:
	return [
		[encounter.combat_changed, _queue_refresh],
		[encounter.creature_changed, _on_creature_changed],
		[encounter.creature_added, _on_creature_list_changed],
		[encounter.creature_removed, _on_creature_list_changed],
	]


func _on_creature_changed(_c: CreatureState, _what: StringName) -> void:
	_queue_refresh()


func _on_turns_changed(_id: String) -> void:
	_queue_refresh()


func _on_creature_list_changed(_c: CreatureState) -> void:
	_queue_refresh()


func _queue_refresh() -> void:
	if _refresh_queued:
		return
	_refresh_queued = true
	_refresh.call_deferred()


func _refresh() -> void:
	_refresh_queued = false
	var tracker: InitiativeTracker = null
	var order: Array[CreatureState] = []
	if encounter != null:
		tracker = encounter.initiative
		order = tracker.combatants
	var in_combat := tracker != null and tracker.in_combat
	var pending := tracker.get_pending_players().size() if tracker != null else 0
	_combat_btn.text = "⏹ End" if in_combat else "⚔ Start"
	_combat_btn.theme_type_variation = &"" if in_combat else &"AccentButton"
	_combat_btn.tooltip_text = "End combat (initiative values are kept)" if in_combat else \
		"Start combat: NPCs without initiative are rolled, players are asked for theirs"
	_combat_btn.disabled = encounter == null or order.is_empty()
	_roll_btn.disabled = encounter == null or order.is_empty()
	_players_btn.disabled = encounter == null or order.is_empty()
	_reset_btn.disabled = encounter == null or (not in_combat and encounter.combat_start_positions.is_empty()
		and order.all(func(c: CreatureState) -> bool: return not c.initiative_rolled))
	_players_btn.theme_type_variation = &"AccentButton" if pending > 0 else &""
	_players_btn.text = "✍ Players (%d)" % pending if pending > 0 else "✍ Players…"
	_prev_btn.disabled = not in_combat
	_next_btn.disabled = not in_combat
	var active := tracker.get_active() if tracker != null else null
	if in_combat:
		_round_label.text = "Round %d — %s" % [tracker.round_number, active.name if active != null else "nobody can act"]
		_round_label.theme_type_variation = &"HeaderLabel"
	elif encounter == null:
		_round_label.text = "No encounter"
		_round_label.theme_type_variation = &"DimLabel"
	else:
		_round_label.text = "Not in combat" + (" — %d PC%s still need a roll" % [pending, "" if pending == 1 else "s"] if pending > 0 else "")
		_round_label.theme_type_variation = &"DimLabel"
	var keep := {}
	for c in order:
		keep[c.id] = true
	for id: String in _rows.keys():
		if not keep.has(id):
			var gone: Control = _rows[id]["panel"]
			_rows.erase(id)
			_list.remove_child(gone)
			gone.queue_free()
	_empty_label.visible = order.is_empty()
	for i in order.size():
		var c := order[i]
		if not _rows.has(c.id):
			_rows[c.id] = _make_row(c.id)
		var row: Dictionary = _rows[c.id]
		_list.move_child(row["panel"], i + 1) # index 0 = the empty label
		_update_row(row, c, active != null and c.id == active.id)


func _make_row(id: String) -> Dictionary:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.gui_input.connect(_on_row_input.bind(id))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(v)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 5)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(h)
	var marker := Label.new()
	marker.custom_minimum_size = Vector2(12, 0)
	marker.add_theme_color_override("font_color", ThemeBuilder.OK)
	h.add_child(marker)
	var name_lbl := Label.new()
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.custom_minimum_size = Vector2(NAME_MIN_PX, 0)
	name_lbl.clip_text = true
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	h.add_child(name_lbl)
	var badges := HBoxContainer.new()
	badges.add_theme_constant_override("separation", 2)
	h.add_child(badges)
	var hp := Label.new()
	hp.custom_minimum_size = Vector2(50, 0)
	hp.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	h.add_child(hp)
	var init := LineEdit.new()
	init.custom_minimum_size = Vector2(44, 0)
	init.alignment = HORIZONTAL_ALIGNMENT_CENTER
	init.placeholder_text = "—"
	init.select_all_on_focus = true
	init.tooltip_text = "Initiative: type a value and press Enter (empty = clear)"
	init.text_submitted.connect(_on_init_submitted.bind(id))
	init.focus_exited.connect(_commit_initiative.bind(id))
	h.add_child(init)
	for ctl: Control in [marker, name_lbl, badges, hp]:
		ctl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pips := HFlowContainer.new() # wraps in a narrow dock
	pips.add_theme_constant_override("h_separation", 3)
	pips.add_theme_constant_override("v_separation", 2)
	pips.visible = false
	v.add_child(pips)
	var pip_btns := {}
	for what: String in [TurnEconomy.ACTION, TurnEconomy.BONUS, TurnEconomy.REACTION]:
		var b := Button.new()
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", 11)
		b.toggled.connect(func(on: bool) -> void:
			if turns != null:
				turns.set_spent(id, what, not on))
		pips.add_child(b)
		pip_btns[what] = b
	var move_lbl := Label.new()
	move_lbl.add_theme_font_size_override("font_size", 11)
	move_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pips.add_child(move_lbl)
	var dash := Button.new()
	dash.text = "Dash"
	dash.focus_mode = Control.FOCUS_NONE
	dash.add_theme_font_size_override("font_size", 11)
	dash.tooltip_text = "Dash: spends the action for another speed's worth of movement"
	dash.pressed.connect(func() -> void:
		if turns != null:
			turns.dash(id))
	pips.add_child(dash)
	_list.add_child(panel)
	return {"panel": panel, "marker": marker, "name": name_lbl, "badges": badges, "badges_key": "", "hp": hp, "init": init,
		"pips": pips, "pip_btns": pip_btns, "move": move_lbl, "dash": dash}


func _update_row(row: Dictionary, c: CreatureState, is_active: bool) -> void:
	var pending := c.is_player and not c.initiative_rolled
	var sb := ThemeBuilder.box(ACTIVE_BG if is_active else ROW_BG, Color(0, 0, 0, 0), 4, 5, 3)
	if c.id == selected_id:
		sb.border_color = ThemeBuilder.GOLD
		sb.set_border_width_all(1)
	elif pending:
		sb.border_color = Color(ThemeBuilder.WARN, 0.7)
		sb.set_border_width_all(1)
	if is_active:
		sb.border_width_left = 3
		sb.border_color = ThemeBuilder.OK if c.id != selected_id else ThemeBuilder.GOLD
	(row["panel"] as PanelContainer).add_theme_stylebox_override("panel", sb)
	var st := turns.state_of(c.id) if turns != null and turns.encounter == encounter and turns.in_combat() else {}
	(row["marker"] as Label).text = "▶" if is_active else ("↺" if bool(st.get("reaction", false)) else "")
	(row["marker"] as Label).tooltip_text = "" if is_active or st.is_empty() else "Reaction used this round"
	_update_pips(row, c, st if is_active else {})
	var name_lbl: Label = row["name"]
	var player := str(player_of.call(c)) if c.is_player else ""
	name_lbl.text = c.name + (" ✨" if not Buffs.list(c).is_empty() else "") + ("  (%s)" % player if player != "" else "") + ("  (roll?)" if pending else "") + ("  (hidden)" if not c.is_visible else "")
	var col := ThemeBuilder.PC_COLOR if c.is_player else ThemeBuilder.NPC_COLOR
	if c.is_summon():
		col = Color.html(c.summon_color) if Color.html_is_valid(c.summon_color) else Color(CreatureState.FAMILIAR_COLOR)
	if c.is_dead():
		col = DEAD_COLOR
	elif not c.is_visible:
		col = HIDDEN_COLOR
	elif pending:
		col = ThemeBuilder.WARN
	name_lbl.add_theme_color_override("font_color", col)
	var kind := "PC" if c.is_player else ("summon" if c.is_summon() else "NPC")
	(row["panel"] as Control).tooltip_text = ("Player: %s\n" % player if player != "" else "") + "%s (%s) — HP %d/%d%s · AC %d · speed %d ft · init %s (%+d)%s\nClick: select + center · double-click: edit · right-click: menu" % [
		c.name, kind, c.hp, c.hp_max, " +%d temp" % c.hp_temp if c.hp_temp > 0 else "", c.ac, c.speed,
		_format_init(c) if c.initiative_rolled else "—", c.initiative_modifier,
		"\nConditions: " + ", ".join(c.conditions) if not c.conditions.is_empty() else ""] \
		+ ("\nBuffs: " + Buffs.text(c) if Buffs.text(c) != "" else "")
	var key := ",".join(c.conditions)
	if key != str(row["badges_key"]):
		row["badges_key"] = key
		_rebuild_badges(row["badges"], c.conditions)
	var hp_lbl: Label = row["hp"]
	hp_lbl.text = "%d/%d" % [c.hp, c.hp_max] + ("+%d" % c.hp_temp if c.hp_temp > 0 else "")
	hp_lbl.add_theme_color_override("font_color", DEAD_COLOR if c.is_dead() else ThemeBuilder.hp_color(c.hp, c.hp_max))
	var init: LineEdit = row["init"]
	if not init.has_focus():
		init.text = _format_init(c)
	if c.is_dead():
		name_lbl.text += "  (skipped)"


## The active creature's action, bonus action and reaction (pressed = still there; click to mark it used or back),
## its movement left and Dash.
func _update_pips(row: Dictionary, c: CreatureState, st: Dictionary) -> void:
	var pips: HFlowContainer = row["pips"]
	pips.visible = not st.is_empty()
	if st.is_empty():
		return
	var per := int(st["per_action"])
	var atk := int(st["attacks"])
	var action_left := not bool(st["action"]) or (atk > 0 and atk < per)
	var labels := {TurnEconomy.ACTION: "⚔ Action" + (" %d/%d" % [atk, per] if per > 1 and atk > 0 else ""),
		TurnEconomy.BONUS: "◆ Bonus", TurnEconomy.REACTION: "↺ Reaction"}
	var left := {TurnEconomy.ACTION: action_left, TurnEconomy.BONUS: not bool(st["bonus"]),
		TurnEconomy.REACTION: not bool(st["reaction"])}
	for what: String in labels:
		var b: Button = (row["pip_btns"] as Dictionary)[what]
		b.text = labels[what]
		b.set_pressed_no_signal(left[what])
		b.modulate = Color.WHITE if left[what] else Color(1, 1, 1, 0.45)
		b.tooltip_text = "%s: %s (click to mark it %s)" % [labels[what], "available" if left[what] else "used",
			"used" if left[what] else "available again"]
	var dash: Button = row["dash"]
	dash.disabled = bool(st["action"])
	dash.tooltip_text = "Dash: spends the action for another speed's worth of movement" if not dash.disabled \
		else "Dash needs the action, which is used this turn (click ⚔ Action to give it back)"
	var move: Label = row["move"]
	move.text = "👣 %d/%d ft" % [int(st["left"]), int(st["speed"]) * (1 + int(st["dash"]))]
	move.add_theme_color_override("font_color", ThemeBuilder.WARN if int(st["left"]) <= 0 else ThemeBuilder.OK)
	move.tooltip_text = "Movement left this turn (%s's speed %d ft%s)" % [c.name, int(st["speed"]),
		", dashed" if int(st["dash"]) > 0 else ""]


func _rebuild_badges(box: HBoxContainer, conditions: Array[String]) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()
	for i in conditions.size():
		if i >= MAX_BADGES:
			var more := Label.new()
			more.text = "+%d" % (conditions.size() - MAX_BADGES)
			more.theme_type_variation = &"DimLabel"
			more.mouse_filter = Control.MOUSE_FILTER_IGNORE
			box.add_child(more)
			break
		box.add_child(make_badge(conditions[i]))


## A 18 px colored disc with the condition's glyph (shared with other panels).
static func make_badge(cond: String, px: float = 18.0) -> Control:
	var badge := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ConditionCatalog.color_of(cond)
	sb.border_color = Color(1, 1, 1, 0.25)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(int(px / 2.0))
	sb.set_content_margin_all(0)
	badge.add_theme_stylebox_override("panel", sb)
	badge.custom_minimum_size = Vector2(px, px)
	badge.mouse_filter = Control.MOUSE_FILTER_PASS
	badge.tooltip_text = "%s — %s" % [cond, ConditionCatalog.description_of(cond)]
	var g := Label.new()
	g.text = ConditionCatalog.glyph_of(cond)
	g.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	g.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	g.add_theme_font_size_override("font_size", int(px * 0.6))
	g.add_theme_color_override("font_color", Color.WHITE)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_child(g)
	return badge


static func _format_init(c: CreatureState) -> String:
	if not c.initiative_rolled:
		return ""
	if is_equal_approx(c.initiative, roundf(c.initiative)):
		return str(int(roundf(c.initiative)))
	return str(snappedf(c.initiative, 0.01))


func _commit_initiative(id: String) -> void:
	if encounter == null or not _rows.has(id):
		return
	var c := encounter.get_creature(id)
	if c == null:
		return
	var text := (_rows[id]["init"] as LineEdit).text.strip_edges()
	if text == _format_init(c):
		return
	if text == "":
		encounter.set_initiative(id, null)
	elif text.is_valid_float():
		encounter.set_initiative(id, text.to_float())
	else:
		(_rows[id]["init"] as LineEdit).text = _format_init(c)
		message.emit("Initiative must be a number", &"warning")
		return
	_queue_refresh()


func _on_init_submitted(_text: String, id: String) -> void:
	_commit_initiative(id)
	if _rows.has(id):
		(_rows[id]["init"] as LineEdit).release_focus() # Space = next turn again


func _on_row_input(event: InputEvent, id: String) -> void:
	var mb := event as InputEventMouseButton
	if mb == null or not mb.pressed:
		return
	if mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.double_click:
			edit_requested.emit(id)
		else:
			creature_activated.emit(id)
	elif mb.button_index == MOUSE_BUTTON_RIGHT:
		open_row_menu(id, mb.global_position)


func open_row_menu(id: String, screen_pos: Vector2) -> void:
	var c := encounter.get_creature(id) if encounter != null else null
	if c == null:
		return
	if _menu != null and is_instance_valid(_menu):
		_menu.queue_free()
	var m := PopupMenu.new()
	m.theme = ThemeBuilder.create_theme()
	m.add_item("Center on map", RM_CENTER)
	m.add_item("✏ Edit creature…", RM_EDIT)
	m.add_item("📜 Character sheet…" if c.is_player else "📜 Stat block…", RM_SHEET)
	m.add_item("🗡 Damage…", RM_DAMAGE)
	m.add_item("💚 Heal…", RM_HEAL)
	m.add_separator()
	m.add_item("🎲 Roll initiative (1d20 %+d)" % c.initiative_modifier, RM_ROLL)
	m.add_item("Set initiative…", RM_SET)
	m.add_item("Clear initiative", RM_CLEAR)
	m.set_item_disabled(m.get_item_index(RM_CLEAR), not c.initiative_rolled)
	if turns != null and turns.encounter == encounter and turns.in_combat():
		m.add_separator()
		m.add_check_item("↺ Reaction used", RM_REACTION)
		m.set_item_checked(m.get_item_index(RM_REACTION), bool(turns.state_of(id)["reaction"]))
	m.add_separator()
	m.add_item("Remove from combat", RM_LEAVE)
	m.add_item("🗑 Remove from map…", RM_REMOVE)
	m.id_pressed.connect(_on_row_menu.bind(id))
	m.popup_hide.connect(m.queue_free)
	add_child(m)
	_menu = m
	m.reset_size()
	var vp := Vector2i(get_viewport_rect().size)
	m.position = Vector2i(clampi(int(screen_pos.x), 0, maxi(0, vp.x - m.size.x)), clampi(int(screen_pos.y), 0, maxi(0, vp.y - m.size.y)))
	m.popup()


func _on_row_menu(id: int, creature_id: String) -> void:
	if encounter == null or encounter.get_creature(creature_id) == null:
		return
	match id:
		RM_CENTER: creature_activated.emit(creature_id)
		RM_EDIT: edit_requested.emit(creature_id)
		RM_DAMAGE: hp_dialog_requested.emit([creature_id], &"damage")
		RM_HEAL: hp_dialog_requested.emit([creature_id], &"heal")
		RM_ROLL: encounter.roll_initiative(creature_id)
		RM_SET: initiative_dialog_requested.emit([creature_id])
		RM_CLEAR: encounter.set_initiative(creature_id, null)
		RM_LEAVE: encounter.set_in_initiative(creature_id, false)
		RM_REMOVE: remove_requested.emit(creature_id)
		RM_SHEET: sheet_requested.emit(creature_id)
		RM_REACTION:
			if turns != null:
				turns.set_spent(creature_id, TurnEconomy.REACTION, not bool(turns.state_of(creature_id)["reaction"]))


func _on_combat_pressed() -> void:
	if encounter == null:
		return
	if encounter.initiative.in_combat:
		var fought: Array = []
		for c in encounter.initiative.combatants:
			if c.is_player:
				fought.append(c.id)
		encounter.end_combat()
		combat_ended.emit(fought)
		return
	var pending := encounter.start_combat()
	if not pending.is_empty():
		initiative_dialog_requested.emit([]) # every PC, the pending ones highlighted


func _on_reset_pressed() -> void:
	if encounter == null:
		return
	var d := ConfirmationDialog.new()
	d.title = "Reset combat"
	d.dialog_text = "End the fight, move everyone back to where they stood when it started\nand clear all initiative rolls?\n(HP and conditions stay as they are.)"
	d.ok_button_text = "Reset"
	d.confirmed.connect(func() -> void: encounter.reset_combat())
	d.visibility_changed.connect(func() -> void:
		if not d.visible:
			d.queue_free())
	add_child(d)
	d.popup_centered()


func _on_prev_pressed() -> void:
	if encounter != null:
		encounter.prev_turn()


func _on_next_pressed() -> void:
	if encounter != null:
		encounter.next_turn()


func _on_roll_pressed() -> void:
	if encounter != null:
		encounter.roll_npc_initiative(false)


static func _button(parent: Control, text: String, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.clip_text = true
	parent.add_child(b)
	return b
