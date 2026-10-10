class_name CombatDock
extends PanelContainer

## Initiative | Dice | Log tabs bound to Session.encounter; shared by the 2D and 3D tables.

## An initiative row was clicked: the view should select and center that creature.
signal creature_activated(id: String)
## A short notice for the host HUD (toast).
signal message(text: String, kind: StringName)
signal collapsed_changed(collapsed: bool)
signal hp_dialog_requested(creature_ids: Array, mode: StringName)
signal edit_requested(creature_id: String)
## Empty ids = every player character in the initiative.
signal initiative_dialog_requested(creature_ids: Array)
signal remove_requested(creature_id: String)
signal sheet_requested(creature_id: String)
## The DM ended the combat; [param creature_ids]: the player characters who were in it.
signal combat_ended(creature_ids: Array)

const DEFAULT_WIDTH := 340.0

var encounter: EncounterState = null
var tabs: TabContainer
var initiative_panel: InitiativePanel
var dice_panel: DicePanel
var log_panel: CombatLogPanel
var round_label: Label
var collapse_button: Button
var _auto_bind: bool = true


func _init() -> void:
	name = "CombatDock"
	mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := ThemeBuilder.box(Color(ThemeBuilder.SURFACE, 0.96), ThemeBuilder.BORDER, 8, 8)
	sb.shadow_color = Color(0, 0, 0, 0.35)
	sb.shadow_size = 8
	add_theme_stylebox_override("panel", sb)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	add_child(box)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	box.add_child(head)
	var title := Label.new()
	title.text = "⚔ Combat"
	title.theme_type_variation = &"HeaderLabel"
	head.add_child(title)
	round_label = Label.new()
	round_label.theme_type_variation = &"DimLabel"
	round_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	round_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	round_label.clip_text = true
	round_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(round_label)
	collapse_button = Button.new()
	collapse_button.text = "»"
	collapse_button.tooltip_text = "Hide the combat dock (⚔ Combat in the top bar shows it again)"
	collapse_button.theme_type_variation = &"FlatButton"
	collapse_button.focus_mode = Control.FOCUS_NONE
	collapse_button.pressed.connect(func() -> void: set_collapsed(true))
	head.add_child(collapse_button)
	tabs = TabContainer.new()
	tabs.tab_focus_mode = Control.FOCUS_NONE
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(tabs)
	initiative_panel = InitiativePanel.new()
	initiative_panel.name = "Initiative"
	tabs.add_child(initiative_panel)
	dice_panel = DicePanel.new()
	dice_panel.name = "Dice"
	tabs.add_child(dice_panel)
	log_panel = CombatLogPanel.new()
	log_panel.name = "Log"
	tabs.add_child(log_panel)
	tabs.set_tab_tooltip(0, "Turn order, rounds and initiative")
	tabs.set_tab_tooltip(1, "Dice roller (every roll is logged)")
	tabs.set_tab_tooltip(2, "Combat log: damage, healing, conditions, turns, dice…")
	initiative_panel.creature_activated.connect(func(id: String) -> void: creature_activated.emit(id))
	initiative_panel.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	initiative_panel.hp_dialog_requested.connect(func(ids: Array, mode: StringName) -> void: hp_dialog_requested.emit(ids, mode))
	initiative_panel.edit_requested.connect(func(id: String) -> void: edit_requested.emit(id))
	initiative_panel.initiative_dialog_requested.connect(func(ids: Array) -> void: initiative_dialog_requested.emit(ids))
	initiative_panel.remove_requested.connect(func(id: String) -> void: remove_requested.emit(id))
	initiative_panel.sheet_requested.connect(func(id: String) -> void: sheet_requested.emit(id))
	initiative_panel.combat_ended.connect(func(ids: Array) -> void: combat_ended.emit(ids))


func _enter_tree() -> void:
	if _auto_bind:
		if not Session.encounter_started.is_connected(_on_encounter_started):
			Session.encounter_started.connect(_on_encounter_started)
		if not Session.encounter_ended.is_connected(_on_encounter_ended):
			Session.encounter_ended.connect(_on_encounter_ended)
		_bind_tabs(Session.encounter)
	else:
		_bind_tabs(encounter) # the tabs unbind themselves when they leave the tree


func _exit_tree() -> void:
	if Session.encounter_started.is_connected(_on_encounter_started):
		Session.encounter_started.disconnect(_on_encounter_started)
	if Session.encounter_ended.is_connected(_on_encounter_ended):
		Session.encounter_ended.disconnect(_on_encounter_ended)
	if encounter != null and encounter.combat_changed.is_connected(_update_round):
		encounter.combat_changed.disconnect(_update_round)


## Binds every tab to [param enc] (null = unbound). Calling this before the dock enters the tree
## turns off the automatic Session binding (e.g. to show another encounter).
func bind_encounter(enc: EncounterState) -> void:
	if not is_inside_tree():
		_auto_bind = false
	_bind_tabs(enc)


func _bind_tabs(enc: EncounterState) -> void:
	if encounter != null and encounter.combat_changed.is_connected(_update_round):
		encounter.combat_changed.disconnect(_update_round)
	encounter = enc
	if encounter != null:
		encounter.combat_changed.connect(_update_round)
	initiative_panel.bind_encounter(enc)
	dice_panel.bind_encounter(enc)
	log_panel.bind_encounter(enc)
	_update_round()


func _update_round() -> void:
	if encounter == null or not encounter.initiative.in_combat:
		round_label.text = ""
		return
	var active := encounter.initiative.get_active()
	round_label.text = "Round %d · %s" % [encounter.initiative.round_number, active.name if active != null else "—"]


func set_selected_creature(id: String) -> void:
	initiative_panel.set_selected_creature(id)


## Anchors the dock to the right edge of its parent, [param top] px from the top, [param margin]
## px from the other edges, [param width] px wide.
func place_right_of_window(top: float, margin: float = 8.0, width: float = DEFAULT_WIDTH) -> void:
	set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	offset_left = -(width + margin)
	offset_right = -margin
	offset_top = top
	offset_bottom = -margin


func set_collapsed(on: bool) -> void:
	if visible == (not on):
		return
	visible = not on
	collapsed_changed.emit(on)


func is_collapsed() -> bool:
	return not visible


func _on_encounter_started(enc: EncounterState) -> void:
	_bind_tabs(enc)


func _on_encounter_ended() -> void:
	_bind_tabs(null)
