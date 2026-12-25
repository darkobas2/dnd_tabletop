class_name TabletopHUD
extends CanvasLayer

## HUD shared by the 2D and 3D tables (DESIGN §3.4): top bar, CombatDock, menus, dialogs, toasts.
## Data changes go through Session.encounter; map/view requests are signals to the controller.

# ---- HUD -> controller
signal tool_requested(tool: StringName)
## [param cell] == NO_CELL: place at the view center.
signal place_effect_requested(effect_name: String, cell: Vector2i)
## A built effect (a cast spell's area) to place: it follows the mouse, or with [param aim_only] its center stays and only
## its direction follows (a cone or line from its caster).
signal place_map_effect_requested(effect: MapEffect, aim_only: bool)
signal fit_requested()
signal zoom_requested(factor: float)
## [param what]: &"grid", &"fog", &"names", &"living", &"fullscreen", &"walls" (show / hide), &"trees" (3D).
signal toggle_requested(what: StringName)
signal center_on_creature_requested(id: String)
signal select_creature_requested(id: String)
signal exit_requested()
## [param view]: &"3d" or &"2d".
signal switch_view_requested(view: StringName)
## A merge patch of docs/MEDIA.md LivingMapSettings keys (may include "enabled").
signal living_settings_changed(settings: Dictionary)
## The Animate dialog saved this map's living overrides: they REPLACE the earlier ones (already
## written to the adventure config).
signal living_overrides_saved(overrides: Dictionary)
## The wall suggestion's preview: cells to draw as proposed walls (empty = cleared).
signal wall_suggestion_changed(cells: Array)
## The grid-calibration panel's live candidate ({} = none) for the table's preview lattice.
signal calibration_preview_changed(cal: Dictionary)
## "⚔ Attack…": the table switches to its target tool (AttackTargeting) for [param attacker_id].
signal targeting_started(attacker_id: String)

const COVER_TIP := "Cover tool (H): drag to cover what the players have not discovered (black on their phones and the TV), drag over covered squares or right-drag to reveal, Shift+drag for a rectangle"
const LIGHTING_TIP := "The map's lighting for the fog of war (Shift+V): bright, dim or dark. In the dark a character sees by the light it carries (🔦 in its menu) and its darkvision"
const TOP_BAR_HEIGHT := HudTopBar.HEIGHT
const MARGIN := 8.0
const NO_CELL := Vector2i(-1, -1)
const TOAST_SECONDS := 4.0
const MAX_TOASTS := 3
const TOAST_COLORS := {
	&"info": Color("#1e293b"), &"success": Color("#14532d"),
	&"warning": Color("#713f12"), &"error": Color("#7f1d1d"),
}
const ZOOM_STEP := 1.25
## Attacks from the phones open their review by themselves.
const SETTING_REVIEW := "review_phone_attacks"

# token menu ids
enum {
	TM_DAMAGE_DLG = 1, TM_HEAL_DLG, TM_SET_HP_DLG, TM_TEMP_HP_DLG,
	TM_DEATH_SUCCESS, TM_DEATH_FAILURE, TM_STABILIZE, TM_DEATH_ROLL,
	TM_VISIBILITY, TM_INITIATIVE, TM_INIT_ROLL, TM_INIT_SET, TM_INIT_CLEAR,
	TM_EDIT, TM_DUPLICATE, TM_REMOVE, TM_SHEET, TM_CAST, TM_END_CONCENTRATION, TM_LEVEL_UP,
}
## Token menu: "🎨 AI token…" (a character's token from a photo).
const TM_PORTRAIT := 40
## Token menu: "🎲 Ask for a roll…" (a check or save on the player's phone).
const TM_ASK_ROLL := 41
const TM_TURN_LEFT := 42
const TM_TURN_RIGHT := 43
const TM_FACE_SOUTH := 44
## TM_LIGHT_NONE, then one id per Vision.LIGHT_ORDER entry.
const TM_LIGHT_NONE := 60
## Token menu: "⚔ Attack…" (this creature attacks) and "⚔ <acting> attacks this…".
const TM_ATTACK := 46
const TM_ATTACKED := 47
## 3D: Q / E and the token menu turn a figure (Shift: the fine step), degrees.
const TURN_STEP := 45.0
const TURN_FINE := 15.0
# effect menu ids (EM_SIZE_BASE + n = "n squares")
enum {
	EM_GROW = 1, EM_SHRINK, EM_ROT_CW_15, EM_ROT_CCW_15, EM_ROT_CW_45, EM_ROT_CCW_45,
	EM_VISIBILITY, EM_REMOVE, EM_DAMAGE_AREA, EM_HEAL_AREA, EM_RESOLVE, EM_SIZE_BASE = 50,
}
# map menu ids
enum { MM_ADD_CREATURE = 1, MM_MEASURE, MM_WALLS, MM_CLEAR_WALLS, MM_CLEAR_EFFECTS, MM_FIT, MM_ANIMATE, MM_SUGGEST_WALLS, MM_CALIBRATE,
	MM_SHOW_WALLS, MM_COVER, MM_COVER_ALL, MM_REVEAL_ALL, MM_AUTO_REVEAL }
## Headers, separators and submenu entries get ids from here on (never an action id).
const NON_ACTION_ID := 1000
const CLEAR_EFFECTS_ID := 999

var root: Control
var top_bar: HudTopBar
var title_label: Label
var dock: CombatDock
var dock_button: Button
var effects_button: MenuButton
var player_view_button: Button
## 💬: the phones' messages and waiting requests (count of the unseen ones); hidden while the player view is off.
var messages_button: Button
var living_popover: LivingMapPopover
## Casting, Resolve, the Concentration prompt and the level-up wizard.
var spells_ui: HudSpells
## The phones' requests waiting for one tap, and their latest changes (Undo).
var requests_panel: PlayerRequestsPanel
## 📖 Story: the campaign's session, date, read-aloud texts, handouts and notes at the table.
var story_ui: HudStory
var dm_agent_ui: HudDmAgent
## "Calibrate grid…" (2D: drag a rectangle over N × M cells) and "Suggest walls…" panels, under the top bar.
var calibration_panel: GridCalibrationPanel
## "⚔ Attack…" on the map: the line, the rings and the hover tag.
var targeting: AttackTargeting
var wall_suggest_panel: WallSuggestPanel
## 3D: names of crowded standees only when selected / hovered / active (⋯ menu).
var smart_names: bool = true
## StringName tool -> Button (&"walls", &"ruler")
var tool_buttons: Dictionary = {}
## StringName toggle -> Button (&"grid", &"fog", &"names", &"living")
var toggle_buttons: Dictionary = {}
var active_tool: StringName = &"select"
var selected_creature_id: String = ""
var view_mode: StringName = &"2d"
var fullscreen: bool = false
## Walls drawn while playing (⋯ menu / map menu "Show walls", Shift+W).
var walls_visible: bool = true
## 3D: trees on the map's canopies (⋯ menu).
var trees_3d: bool = false
## 3D: the kit's walls and props (⋯ menu).
var kit_3d: bool = false
## 3D: the torchlit look (⋯ menu).
var mood_3d: bool = false
## 3D: the close camera that follows the turn (⋯ menu, C).
var close_cam_3d: bool = false
## 3D: the map raised by its depth estimate (⋯ menu).
var relief_3d: bool = false
## 3D: grass blades where the map is green (⋯ menu).
var grass_3d: bool = false

var _theme: Theme
var _toast_box: VBoxContainer
var _smart_names_item: bool = false
var _menu: PopupMenu = null
var _dialog: Window = null
var _pv_popup: Window = null
var _animate_dialog: AnimateMapDialog = null
var _pv: Node = null
var _pv_running: bool = false
var _pv_urls: PackedStringArray = []
var _pv_clients: int = 0
var _encounter: EncounterState = null
## error text -> ticks of its last toast (the same error is repeated at most every 30 s)
var _error_toasts: Dictionary = {}


func _init() -> void:
	name = "HUD"
	layer = 10


func _ready() -> void:
	_theme = ThemeBuilder.create_theme()
	if get_tree().root.theme == null:
		get_tree().root.theme = _theme # popups, tooltips and dialogs share it
	root = Control.new()
	root.name = "HUDRoot"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = _theme
	add_child(root)
	targeting = AttackTargeting.new()
	targeting.picked.connect(func(who: String, target_id: String) -> void: open_attack(who, target_id))
	root.add_child(targeting)
	_build_top_bar()
	dock = CombatDock.new()
	root.add_child(dock)
	dock.place_right_of_window(TOP_BAR_HEIGHT + MARGIN, MARGIN)
	dock.creature_activated.connect(_on_dock_creature_activated)
	dock.message.connect(show_toast)
	dock.hp_dialog_requested.connect(open_hp_dialog)
	dock.edit_requested.connect(open_creature_editor)
	dock.initiative_dialog_requested.connect(open_enter_initiative)
	dock.remove_requested.connect(confirm_remove_creature)
	dock.sheet_requested.connect(open_sheet_for_creature)
	dock.initiative_panel.player_of = player_name
	dock.combat_ended.connect(_on_combat_ended)
	dock.collapsed_changed.connect(func(collapsed: bool) -> void: dock_button.set_pressed_no_signal(not collapsed))
	dock_button.set_pressed_no_signal(true)
	living_popover = LivingMapPopover.new()
	living_popover.settings_changed.connect(_on_living_patch)
	living_popover.toggle_requested.connect(func() -> void: toggle_requested.emit(&"living"))
	living_popover.more_requested.connect(open_animate_dialog)
	root.add_child(living_popover)
	calibration_panel = GridCalibrationPanel.new()
	_place_bottom_left(calibration_panel)
	calibration_panel.candidate_changed.connect(func(cal: Dictionary) -> void: calibration_preview_changed.emit(cal))
	calibration_panel.applied.connect(func(cal: Dictionary) -> void:
		show_toast("Grid calibrated and saved: " + MapCalibration.describe(cal).get_slice("\n", 0), &"success"))
	root.add_child(calibration_panel)
	wall_suggest_panel = WallSuggestPanel.new()
	_place_bottom_left(wall_suggest_panel)
	wall_suggest_panel.preview_changed.connect(func(cells: Array) -> void: wall_suggestion_changed.emit(cells))
	wall_suggest_panel.accepted.connect(func(n: int) -> void:
		show_toast("Added %d wall cell%s from the map." % [n, "" if n == 1 else "s"], &"success"))
	root.add_child(wall_suggest_panel)
	_toast_box = VBoxContainer.new()
	_toast_box.name = "Toasts"
	_toast_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_box.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_toast_box.grow_horizontal = Control.GROW_DIRECTION_END
	_toast_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_toast_box.offset_left = 16
	_toast_box.offset_bottom = -16
	_toast_box.alignment = BoxContainer.ALIGNMENT_END
	_toast_box.add_theme_constant_override("separation", 4)
	root.add_child(_toast_box)
	Session.save_failed.connect(_on_save_failed)
	Session.character_sync_failed.connect(_on_character_sync_failed)
	Session.encounter_started.connect(_bind_encounter)
	Session.encounter_ended.connect(_unbind_encounter)
	Session.calibration_changed.connect(_on_calibration_changed)
	spells_ui = HudSpells.new(self)
	_place_bottom_left(spells_ui.concentration)
	root.add_child(spells_ui.concentration)
	requests_panel = PlayerRequestsPanel.new()
	requests_panel.hud = self
	requests_panel.message.connect(show_toast)
	requests_panel.open_requested.connect(open_player_requests)
	requests_panel.visibility_changed.connect(_layout_panels)
	requests_panel.item_rect_changed.connect(_layout_panels)
	root.add_child(requests_panel)
	story_ui = HudStory.new(self)
	story_ui.panel.visibility_changed.connect(_layout_panels)
	dm_agent_ui = HudDmAgent.new(self)
	dm_agent_ui.panel.visibility_changed.connect(_layout_panels)
	story_ui.panel.speak = dm_agent_ui.read_out
	story_ui.panel.language_changed = dm_agent_ui.set_language
	dock.visibility_changed.connect(_layout_panels)
	_bind_encounter(Session.encounter)
	Session.history.changed.connect(_refresh_undo)
	_refresh_undo()
	_bind_player_view()
	set_view_mode(view_mode)


func _exit_tree() -> void:
	_unbind_encounter()
	if spells_ui != null:
		spells_ui.detach()
	if story_ui != null:
		story_ui.detach()
	if dm_agent_ui != null:
		dm_agent_ui.detach()
	for pair: Array in [[Session.save_failed, _on_save_failed], [Session.character_sync_failed, _on_character_sync_failed],
			[Session.encounter_started, _bind_encounter],
			[Session.encounter_ended, _unbind_encounter], [Session.calibration_changed, _on_calibration_changed],
			[Session.history.changed, _refresh_undo]]:
		var sig: Signal = pair[0]
		if sig.is_connected(pair[1]):
			sig.disconnect(pair[1])
	if _pv != null:
		if _pv.status_changed.is_connected(_on_pv_status):
			_pv.status_changed.disconnect(_on_pv_status)
		if _pv.notice.is_connected(show_toast):
			_pv.notice.disconnect(show_toast)
		if _pv.clients_changed.is_connected(_on_pv_clients):
			_pv.clients_changed.disconnect(_on_pv_clients)
		for sig: Signal in [_pv.dm_message, _pv.requests_changed]:
			if sig.is_connected(_on_pv_messages):
				sig.disconnect(_on_pv_messages)


## Highlights the active tool's button (&"select" = none).
func set_active_tool(tool: StringName) -> void:
	active_tool = tool
	for t: StringName in tool_buttons:
		(tool_buttons[t] as Button).set_pressed_no_signal(t == tool)


## The map's lighting on its button (Vision.LIGHTINGS).
func set_lighting(value: String) -> void:
	top_bar.set_text(&"lighting", Vision.LIGHTING_LABELS.get(value, Vision.LIGHTING_LABELS["bright"]))


## Shows the state of a toggle (&"grid", &"fog", &"names", &"living", &"fullscreen", &"dock").
func set_toggle_state(what: StringName, on: bool) -> void:
	match what:
		&"dock":
			dock.set_collapsed(not on)
		&"fullscreen":
			fullscreen = on
		&"living":
			(toggle_buttons[&"living"] as Button).set_pressed_no_signal(on)
			living_popover.set_enabled_state(on)
		&"smart_names":
			smart_names = on
		&"walls":
			walls_visible = on
		&"trees":
			trees_3d = on
		&"grass":
			grass_3d = on
		&"relief":
			relief_3d = on
		&"kit":
			kit_3d = on
		&"mood":
			mood_3d = on
		&"close_cam":
			close_cam_3d = on
		_:
			if toggle_buttons.has(what):
				(toggle_buttons[what] as Button).set_pressed_no_signal(on)


## &"2d" or &"3d": the view button offers the other table; 2D-only tools are disabled in 3D.
func set_view_mode(mode: StringName) -> void:
	view_mode = &"3d" if mode == &"3d" else &"2d"
	var to_3d := view_mode == &"2d"
	top_bar.set_text(&"view", "🎲 3D" if to_3d else "🗺 2D")
	top_bar.set_tooltip(&"view", "Switch to the 3D table (same encounter)" if to_3d else "Switch to the 2D table (same encounter)")
	top_bar.set_available(&"fog", view_mode == &"2d", "Fog of war / vision is available on the 2D table")
	if view_mode == &"2d":
		top_bar.set_tooltip(&"fog", "Fog of war / vision (V)")
	elif not _smart_names_item:
		_smart_names_item = true
		top_bar.add_more_item("🏷 Crowded names only when selected or hovered", func() -> void: toggle_requested.emit(&"smart_names"),
			true, func() -> bool: return smart_names)
		top_bar.add_more_item("🌲 3D trees", func() -> void: toggle_requested.emit(&"trees"), true, func() -> bool: return trees_3d)
		top_bar.add_more_item("⛰ Map relief from depth (test)", func() -> void: toggle_requested.emit(&"relief"), true,
			func() -> bool: return relief_3d)
		top_bar.add_more_item("🌿 3D grass", func() -> void: toggle_requested.emit(&"grass"), true, func() -> bool: return grass_3d)
		top_bar.add_more_item("🏰 3D walls and props", func() -> void: toggle_requested.emit(&"kit"), true, func() -> bool: return kit_3d)
		top_bar.add_more_item("🕯 Torchlit dungeon look (test)", func() -> void: toggle_requested.emit(&"mood"), true,
			func() -> bool: return mood_3d)
		top_bar.add_more_item("🎥 Close camera on whoever acts (C; Q/E turn it)", func() -> void:
			toggle_requested.emit(&"close_cam"), true, func() -> bool: return close_cam_3d)
		top_bar.add_more_submenu("🧍 Mini size", TokenDisplay.mini_size_menu)
		top_bar.add_more_item("✨ Rich 3D look (shading, glow; off on a slow computer)", func() -> void:
			toggle_requested.emit(&"look"), true, TableLook3D.rich_enabled)
		top_bar.add_more_item("🗿 3D figures (where a token has one)", func() -> void:
			TokenDisplay.set_figures_enabled(not TokenDisplay.figures_enabled()), true, TokenDisplay.figures_enabled)
		top_bar.add_more_item("🎭 Animated minis (hop, lunge, topple)", func() -> void:
			TokenDisplay.set_animated(not TokenDisplay.animated()), true, TokenDisplay.animated)


## Fills the living-map popover with the map's effective settings (MapLayer.get_living_settings()).
func set_living_settings(settings: Dictionary) -> void:
	living_popover.set_settings(settings)
	if settings.has("enabled"):
		(toggle_buttons[&"living"] as Button).set_pressed_no_signal(bool(settings["enabled"]))


func open_token_menu(creature_id: String, screen_pos: Vector2) -> void:
	var enc := Session.encounter
	var c := enc.get_creature(creature_id) if enc != null else null
	if c == null:
		return
	var m := _new_menu()
	HudMenus.fill_token_menu(self, m, c)
	_popup(m, screen_pos)


func open_effect_menu(effect_id: String, screen_pos: Vector2) -> void:
	var enc := Session.encounter
	var e := enc.get_effect(effect_id) if enc != null else null
	if e == null:
		return
	var m := _new_menu()
	HudMenus.fill_effect_menu(self, m, e)
	_popup(m, screen_pos)


func open_map_menu(cell: Vector2i, screen_pos: Vector2) -> void:
	var m := _new_menu()
	HudMenus.fill_map_menu(self, m, cell)
	_popup(m, screen_pos)


## [param mode]: &"damage", &"heal", &"set", &"temp".
func open_hp_dialog(creature_ids: Array, mode: StringName) -> void:
	var enc := Session.encounter
	if enc == null or creature_ids.is_empty():
		return
	var d := HpDialog.new()
	d.setup(enc, creature_ids, mode)
	if d.creature_ids.is_empty():
		d.queue_free()
		return
	d.applied.connect(func(_m: StringName, summary: String) -> void: show_toast(summary, &"success"))
	d.message.connect(show_toast)
	_show_dialog(d)


## [param attacker_id] attacks (the target preselected when given).
func open_attack(attacker_id: String, target_id: String = "") -> AttackDialog:
	var enc := Session.encounter
	var who := enc.get_creature(attacker_id) if enc != null else null
	if who == null:
		return null
	var d := AttackDialog.new()
	d.open_for(enc, who, target_id, Session.spells.table_ruleset(), creature_record)
	d.message.connect(show_toast)
	d.resolved.connect(func(summary: String) -> void: show_toast(summary, &"success"))
	d.attacked.connect(func(c: CreatureState, o: Dictionary) -> void:
		AttackMath.draw_weapon(Session.characters, Session.characters.character_of(c.id), o))
	_show_dialog(d)
	return d


## The attack window with a phone's attack ({creature, attack}, PlayerRequests.attack_of) to check and confirm.
func open_attack_review(request: Dictionary) -> AttackDialog:
	var enc := Session.encounter
	var who := enc.get_creature(str(request["creature"])) if enc != null else null
	var d := AttackDialog.new()
	if who == null or enc.get_creature(str(request["attack"]["target"])) == null \
			or not d.open_review(enc, who, request["attack"], creature_record):
		d.queue_free()
		return null
	d.message.connect(show_toast)
	_show_dialog(d)
	return d


## "⚔ Attack…": [param attacker_id] picks its target on the map (Enter: the attack window with its list).
func begin_targeting(attacker_id: String) -> bool:
	var enc := Session.encounter
	var who := enc.get_creature(attacker_id) if enc != null else null
	if who == null or who.is_dead():
		return false
	var rec := creature_record(who)
	targeting.begin(enc, who, AttackDialog.attacks_of(who, rec, Session.spells.table_ruleset()),
		CharacterModel.new(rec).exhaustion_effects() if not rec.is_empty() else {})
	targeting_started.emit(attacker_id)
	show_toast("⚔ Click the creature %s attacks · Enter: pick from a list · Esc / right-click: cancel" % who.name)
	return true


## Enter while targeting: the attack window without a target chosen on the map.
func targeting_to_list() -> void:
	var who := targeting.attacker
	targeting.end()
	if who != null:
		open_attack(who.id)


## The character record of a creature on the table ({} for a monster or a creature without character).
static func creature_record(c: CreatureState) -> Dictionary:
	var cid := Session.characters.character_of(c.id) if c != null else ""
	return Session.characters.record(cid) if cid != "" else {}


## Who attacks from a creature's menu: the active creature in a fight, else the selected one.
func acting_creature() -> CreatureState:
	var enc := Session.encounter
	if enc == null:
		return null
	if enc.initiative.in_combat and enc.initiative.get_active() != null:
		return enc.initiative.get_active()
	return enc.get_creature(selected_creature_id) if selected_creature_id != "" else null


func open_creature_editor(creature_id: String) -> void:
	var enc := Session.encounter
	if enc == null or enc.get_creature(creature_id) == null:
		return
	var d := CreatureEditorDialog.new()
	d.setup_edit(enc, creature_id)
	d.saved.connect(func(id: String, keys: PackedStringArray) -> void:
		var c := Session.encounter.get_creature(id) if Session.encounter != null else null
		if c != null and not keys.is_empty():
			show_toast("%s saved (%s)" % [c.name, ", ".join(keys)], &"success"))
	_show_dialog(d)


## The creature editor in "add" mode, prefilled at [param cell] (NO_CELL = top-left).
func open_add_creature(cell: Vector2i) -> void:
	var enc := Session.encounter
	if enc == null:
		return
	var d := CreatureEditorDialog.new()
	d.setup_add(enc, cell if cell != NO_CELL else Vector2i.ZERO)
	d.added.connect(func(c: CreatureState) -> void:
		show_toast("%s added at (%d, %d)" % [c.name, c.position.x, c.position.y], &"success")
		select_creature_requested.emit(c.id))
	_show_dialog(d)


## The character sheet of [param character_id] (edits go through Session.characters: the creature follows).
func open_character_sheet(character_id: String) -> void:
	var d := CharacterSheetDialog.new()
	if character_id == "" or not d.open_for(character_id, Session.characters, Session.spells):
		d.queue_free()
		show_toast("Cannot open the character sheet: %s" % (d.last_error if d.last_error != "" else "not a character"), &"error")
		return
	d.message.connect(show_toast)
	d.cast_done.connect(func(r: Dictionary) -> void:
		if r.get("effect") != null and not bool(r.get("placed", false)) and Session.encounter != null:
			d.hide()
		spells_ui.on_cast_done(r))
	_show_dialog(d)


## The sheet of the character [param creature_id] is linked to; a toast when it is none.
func open_sheet_for_creature(creature_id: String) -> void:
	var cid := Session.characters.character_of(creature_id)
	var c := Session.encounter.get_creature(creature_id) if Session.encounter != null else null
	if cid == "" and c != null and not c.is_player:
		open_stat_block(c)
		return
	if cid == "":
		show_toast("Not a character: adopt the party in the launcher's Characters tab to get a sheet.", &"info")
		return
	open_character_sheet(cid)


## A monster's stat block (StatBlockDialog): defenses, traits, spells, actions.
func open_stat_block(c: CreatureState) -> void:
	var d := StatBlockDialog.new()
	d.open_for(c, AttackMath.monster_of(c, Session.spells.table_ruleset()))
	_show_dialog(d)


## The real name of [param c]'s player ("" = not a character or none written down).
static func player_name(c: CreatureState) -> String:
	var cid := Session.characters.character_of(c.id) if c != null else ""
	return Coerce.to_str(Session.characters.record(cid).get("player"), "").strip_edges() if cid != "" else ""


## The characters on the open map (linked creatures), in the creatures' order.
func party_character_ids() -> PackedStringArray:
	var out := PackedStringArray()
	var enc := Session.encounter
	if enc == null:
		return out
	for c in enc.creatures:
		var cid := Session.characters.character_of(c.id)
		if cid != "" and not cid in out:
			out.append(cid)
	return out


## The party's Short or Long Rest ([param kind] &"short" | &"long").
func open_rest_dialog(kind: StringName) -> void:
	var ids := party_character_ids()
	if ids.is_empty():
		show_toast("No character on this map: adopt the party in the launcher's Characters tab.", &"info")
		return
	var d := RestDialog.new()
	d.setup(kind, Session.characters, ids, PackedStringArray(), Session.spells)
	d.message.connect(show_toast)
	d.rested.connect(func(lines: PackedStringArray) -> void:
		if not lines.is_empty():
			show_toast("%s Rest: %d character%s" % ["Long" if kind == RestDialog.LONG else "Short", lines.size(),
				"" if lines.size() == 1 else "s"], &"success"))
	_show_dialog(d)


## XP or a milestone for the party; [param chosen] (empty = everyone) are ticked.
func open_xp_award(chosen: PackedStringArray = PackedStringArray()) -> void:
	var ids := party_character_ids()
	if ids.is_empty():
		show_toast("No character on this map: adopt the party in the launcher's Characters tab.", &"info")
		return
	var d := XpAwardDialog.new()
	d.setup(Session.characters, ids, chosen)
	d.message.connect(show_toast)
	d.awarded.connect(func(lines: PackedStringArray) -> void:
		if not lines.is_empty():
			show_toast(lines[0] if lines.size() == 1 else "%d characters advanced" % lines.size(), &"success"))
	_show_dialog(d)


## End of combat: XP for the characters who fought when one of them levels by XP.
func _on_combat_ended(creature_ids: Array) -> void:
	var chosen := PackedStringArray()
	var by_xp := false
	for id: Variant in creature_ids:
		var cid := Session.characters.character_of(str(id))
		if cid == "":
			continue
		chosen.append(cid)
		by_xp = by_xp or Advancement.mode_of(Session.characters.record(cid)) == "xp"
	if by_xp:
		open_xp_award(chosen)


## "Enter player rolls…": [param creature_ids] empty = every PC in the initiative.
func open_enter_initiative(creature_ids: Array = []) -> void:
	var enc := Session.encounter
	if enc == null:
		return
	var d := EnterInitiativeDialog.new()
	d.setup(enc, creature_ids)
	if d.creature_ids.is_empty():
		d.queue_free()
		show_toast("No player character in the initiative.", &"info")
		return
	d.applied.connect(func(n: int) -> void:
		if n > 0:
			show_toast("Initiative entered for %d creature%s" % [n, "" if n == 1 else "s"], &"success"))
	_show_dialog(d)


## Opens the web player view popup (start/stop, URLs, QR code, client count).
func open_player_view_popup() -> void:
	if _pv_popup != null and is_instance_valid(_pv_popup):
		_pv_popup.popup_centered()
		return
	var p := PlayerViewPopup.new()
	if p.theme == null:
		p.theme = _theme
	root.add_child(p)
	p.popup_centered()
	_pv_popup = p


## The players' requests, changes and messages (the Players window's Requests tab).
func open_player_requests() -> void:
	open_player_view_popup()
	if _pv_popup is PlayerViewPopup:
		var p := _pv_popup as PlayerViewPopup
		p.tabs.current_tab = 2
		p.requests_tab.refresh()
		if not p.visibility_changed.is_connected(_refresh_messages):
			p.visibility_changed.connect(_refresh_messages)
	_refresh_messages()


func _on_pv_messages(_entry: Variant = null) -> void:
	_refresh_messages()


## 💬 N: waiting requests plus messages the DM has not seen in the Requests tab.
func _refresh_messages() -> void:
	if messages_button == null or not is_instance_valid(messages_button):
		return
	var req: Object = _pv.get("requests") if _pv != null and _pv_running else null
	messages_button.visible = req != null
	if req == null:
		return
	var unread := int(req.call("unread_count"))
	var waiting := (req.call("waiting") as Array).size()
	var n := unread + waiting
	messages_button.text = "💬 %d" % n if n > 0 else "💬"
	messages_button.theme_type_variation = &"LiveButton" if n > 0 else &"ToolbarButton"
	messages_button.tooltip_text = ("%d new message%s, %d waiting request%s — click to read and reply" % [unread,
		"" if unread == 1 else "s", waiting, "" if waiting == 1 else "s"]) if n > 0 else "Messages and requests from the phones"


## A check or save the players roll on their phones; [param preselect]: seat ids ticked (empty = those with a phone).
func open_roll_request(preselect: PackedStringArray = PackedStringArray()) -> void:
	var d := RollRequestDialog.new()
	d.setup(preselect)
	d.asked.connect(func(text: String) -> void: show_toast(text, &"success"))
	_show_dialog(d)


## The media "Animate map" dialog (living-map settings with preview, Veo generation).
func open_animate_dialog() -> void:
	var enc := Session.encounter
	if enc == null or Session.map_path == "":
		show_toast("No map is open.", &"warning")
		return
	if _animate_dialog == null or not is_instance_valid(_animate_dialog):
		var d := AnimateMapDialog.new()
		d.theme = _theme
		d.living_settings_saved.connect(_on_living_saved)
		d.map_imported.connect(func(path: String) -> void:
			show_toast("'%s' is in the map library — pick it in the launcher." % path.get_file(), &"success"))
		d.map_generated.connect(func(path: String) -> void:
			show_toast("'%s' is ready — open it from the launcher." % path.get_file(), &"success"))
		root.add_child(d)
		_animate_dialog = d
	var geo := enc.geometry
	_animate_dialog.open_for_map(Session.map_path, geo.cols, geo.rows, Session.map_path.get_base_dir())


## The tool panels sit in the bottom-left corner at a fixed width (their labels wrap to it); the toasts
## stack above an open one. Positioned by hand: anchoring a container of autowrap labels to a corner lets
## it grow to the whole screen.
func _place_bottom_left(panel: Control) -> void:
	panel.size = Vector2(panel.custom_minimum_size.x, 0.0)
	panel.visibility_changed.connect(_layout_panels)
	panel.resized.connect(_layout_panels)
	if not root.resized.is_connected(_layout_panels):
		root.resized.connect(_layout_panels)


func _layout_panels() -> void:
	var lift := 0.0
	var h := root.size.y if root.size.y > 0.0 else root.get_viewport_rect().size.y
	for p: Control in [calibration_panel, wall_suggest_panel, spells_ui.concentration if spells_ui != null else null]:
		if p == null:
			continue
		p.size = Vector2(p.custom_minimum_size.x, 0.0) # back to the content's height once the labels have their width
		p.position = Vector2(MARGIN * 2.0, h - MARGIN * 2.0 - p.size.y)
		if p.visible:
			lift = maxf(lift, p.size.y + MARGIN)
	# Beside an open Story panel the Phones panel keeps clear of it, its toasts' column and the dock.
	if requests_panel != null:
		var lane := Vector2.ZERO
		var left_panel: Control = story_ui.panel if story_ui != null and story_ui.panel.visible \
			else dm_agent_ui.panel if dm_agent_ui != null and dm_agent_ui.panel.visible else null
		if left_panel != null:
			var w := root.size.x if root.size.x > 0.0 else root.get_viewport_rect().size.x
			lane = Vector2(maxf(left_panel.get_global_rect().end.x, 16.0 + _toast_width()) + 24.0, w - MARGIN)
			if dock != null and dock.visible:
				lane.y = minf(lane.y, dock.get_global_rect().position.x - MARGIN)
		requests_panel.set_lane(lane)
	# The Phones panel (bottom centre) covers the toasts' column in a narrow window: they rise above it.
	if requests_panel != null and requests_panel.visible and requests_panel.position.x < 16.0 + _toast_width() + 24.0:
		lift = maxf(lift, h - requests_panel.position.y - 8.0)
	if _toast_box != null:
		_toast_box.offset_bottom = -16.0 - lift


## Shows the grid-calibration panel (the 2D controller's calibrate tool drives its rectangle).
func open_calibration() -> void:
	if wall_suggest_panel.is_open():
		wall_suggest_panel.close()
	calibration_panel.open()


func close_calibration() -> void:
	if calibration_panel.is_open():
		calibration_panel.close()


## Runs the wall suggestion for the open map and shows its panel (both tables).
func open_wall_suggestions() -> void:
	if Session.encounter == null:
		show_toast("No map is open.", &"warning")
		return
	if calibration_panel.is_open():
		calibration_panel.close(true)
	wall_suggest_panel.open()


func close_wall_suggestions() -> void:
	if wall_suggest_panel.is_open():
		wall_suggest_panel.close()


## Short message in the bottom-left corner (off the map center); [param kind]: &"info", &"success", &"warning",
## &"error". At most MAX_TOASTS show at once; a repeated text bumps a "×N" counter instead of stacking.
func show_toast(text: String, kind: StringName = &"info") -> void:
	if _toast_box == null:
		return
	for i in _toast_box.get_child_count():
		var same := _toast_box.get_child(i) as PanelContainer
		if same != null and str(same.get_meta("toast_text", "")) == text and not same.is_queued_for_deletion():
			var n := int(same.get_meta("toast_count", 1)) + 1
			same.set_meta("toast_count", n)
			(same.get_child(0) as Label).text = "%s  ×%d" % [text, n]
			same.modulate.a = 1.0
			_toast_timer(same)
			return
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.set_meta("toast_text", text)
	panel.set_meta("toast_count", 1)
	var sb := ThemeBuilder.box(TOAST_COLORS.get(kind, TOAST_COLORS[&"info"]), Color.WHITE, 5, 9, 5)
	sb.bg_color.a = 0.92
	sb.border_color = sb.bg_color.lightened(0.35)
	sb.border_width_left = 3
	sb.shadow_color = Color(0, 0, 0, 0.35)
	sb.shadow_size = 4
	panel.add_theme_stylebox_override("panel", sb)
	var lbl := Label.new()
	lbl.text = text
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.custom_minimum_size = Vector2(_toast_width(), 0) # autowrap needs a width
	lbl.add_theme_color_override("font_color", ThemeBuilder.TEXT)
	lbl.add_theme_font_size_override("font_size", 12)
	panel.add_child(lbl)
	_toast_box.add_child(panel)
	while _toast_box.get_child_count() > MAX_TOASTS:
		var old := _toast_box.get_child(0)
		_toast_box.remove_child(old)
		old.queue_free()
	_toast_timer(panel)


func _toast_width() -> float:
	var width := root.size.x if root.size.x > 0.0 else root.get_viewport_rect().size.x
	return clampf(width * 0.3, 240.0, 420.0)


## (Re)starts a toast's fade-out.
func _toast_timer(panel: PanelContainer) -> void:
	if panel.has_meta("toast_tween"):
		var old: Variant = panel.get_meta("toast_tween")
		if old is Tween and (old as Tween).is_valid():
			(old as Tween).kill()
	var tw := panel.create_tween()
	tw.tween_interval(TOAST_SECONDS)
	tw.tween_property(panel, "modulate:a", 0.0, 0.4)
	tw.tween_callback(panel.queue_free)
	panel.set_meta("toast_tween", tw)


## Screen rects (viewport coordinates) covered by HUD panels, e.g. for fit-to-screen.
func get_blocking_rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	if top_bar != null and top_bar.visible:
		out.append(top_bar.get_global_rect())
	if dock != null and dock.visible:
		out.append(dock.get_global_rect())
	if story_ui != null and story_ui.panel.visible:
		out.append(story_ui.panel.get_global_rect())
	if dm_agent_ui != null and dm_agent_ui.panel.visible:
		out.append(dm_agent_ui.panel.get_global_rect())
	return out


## True while typing in a text field or while one of the HUD's dialogs/popovers is open, so the
## controller's hotkeys stay out of the way.
func is_text_input_focused() -> bool:
	if root == null or not root.is_inside_tree():
		return false
	var f := root.get_viewport().gui_get_focus_owner()
	return f is LineEdit or f is TextEdit or has_open_dialog() or (living_popover != null and living_popover.visible) \
		or _window_open(_pv_popup) or _window_open(_animate_dialog)


## Esc while a HUD panel is open closes it (true when one was).
func close_panels() -> bool:
	if wall_suggest_panel != null and wall_suggest_panel.is_open():
		wall_suggest_panel.close()
		return true
	return false


func has_open_dialog() -> bool:
	return _window_open(_dialog)


## The HUD's open dialog (null when none).
func current_dialog() -> Window:
	return _dialog if _window_open(_dialog) else null


## Shows [param d] as the HUD's dialog (the open one closes).
func show_dialog(d: Window) -> void:
	_show_dialog(d)


## Hands a built effect to the table's placement tool (place_map_effect_requested).
func place_map_effect(e: MapEffect, aim_only: bool) -> void:
	place_map_effect_requested.emit(e, aim_only)


## Untyped: the dialogs free themselves when closed, and a typed parameter rejects a freed object.
static func _window_open(w: Variant) -> bool:
	return is_instance_valid(w) and (w as Window).visible


## Presses OK on the open dialog (tests, and the controller's Enter handling). False when none.
func accept_dialog() -> bool:
	if not has_open_dialog() or not (_dialog is AcceptDialog):
		return false
	(_dialog as AcceptDialog).get_ok_button().pressed.emit()
	return true


func set_selected_creature(id: String) -> void:
	selected_creature_id = id
	if dock != null:
		dock.set_selected_creature(id)


func _build_top_bar() -> void:
	top_bar = HudTopBar.new()
	root.add_child(top_bar)
	top_bar.add_button(&"exit", "⬅ Exit", "Back to the launcher (Esc) — everything is saved",
		func() -> void: exit_requested.emit())
	top_bar.add_button(&"undo", "↶", "", undo, false, 1, &"ToolbarButton", "↶ Undo")
	top_bar.add_button(&"redo", "↷", "", redo, false, 2, &"ToolbarButton", "↷ Redo")
	title_label = top_bar.add_title()
	effects_button = top_bar.add_menu_button(&"effects", "✨ Effects", "Place an area effect at the view center", 1)
	_fill_effects_menu(effects_button.get_popup())
	tool_buttons[&"walls"] = top_bar.add_button(&"walls", "🧱 Walls",
		"Wall tool (W): drag to paint walls, right-drag to erase, Esc to leave",
		func() -> void: tool_requested.emit(&"walls"), true, 3)
	tool_buttons[&"cover"] = top_bar.add_button(&"cover", "🌑 Cover", COVER_TIP,
		func() -> void: tool_requested.emit(&"cover"), true, 3)
	tool_buttons[&"ruler"] = top_bar.add_button(&"ruler", "📏 Ruler", "Measure distances (R)",
		func() -> void: tool_requested.emit(&"ruler"), true, 5)
	toggle_buttons[&"grid"] = top_bar.add_button(&"grid", "▦ Grid", "Show/hide the grid (G)",
		func() -> void: toggle_requested.emit(&"grid"), true, 6)
	toggle_buttons[&"fog"] = top_bar.add_button(&"fog", "🌫 Fog", "Fog of war / vision (V)",
		func() -> void: toggle_requested.emit(&"fog"), true, 7)
	top_bar.add_button(&"lighting", Vision.LIGHTING_LABELS["bright"], LIGHTING_TIP,
		func() -> void: toggle_requested.emit(&"lighting"), false, 7)
	toggle_buttons[&"names"] = top_bar.add_button(&"names", "🏷 Names", "Show/hide token names (N)",
		func() -> void: toggle_requested.emit(&"names"), true, 8)
	toggle_buttons[&"living"] = top_bar.add_button(&"living", "✨ Living",
		"Living map: animated water, fire, foliage and weather (L)",
		func() -> void: toggle_requested.emit(&"living"), true, 4)
	top_bar.add_button(&"living_settings", "▾", "Living-map settings: layer strengths, wind, weather, lights",
		func() -> void: living_popover.open_below(toggle_buttons[&"living"]), false, 4, &"ToolbarButton", "✨ Living-map settings…")
	top_bar.add_button(&"zoom_out", "−", "Zoom out (-)", func() -> void: zoom_requested.emit(1.0 / ZOOM_STEP), false, 9,
		&"ToolbarButton", "− Zoom out")
	top_bar.add_button(&"fit", "⛶ Fit", "Fit the map to the screen (Home / 0)", func() -> void: fit_requested.emit(), false, 2)
	top_bar.add_button(&"zoom_in", "+", "Zoom in (+)", func() -> void: zoom_requested.emit(ZOOM_STEP), false, 9,
		&"ToolbarButton", "+ Zoom in")
	top_bar.add_button(&"view", "🎲 3D", "Switch to the 3D table",
		func() -> void: switch_view_requested.emit(&"2d" if view_mode == &"3d" else &"3d"), false, 2)
	player_view_button = top_bar.add_button(&"players", "📡 Players", "Web player view", open_player_view_popup)
	messages_button = top_bar.add_button(&"messages", "💬", "Messages and requests from the phones", open_player_requests,
		false, 3, &"ToolbarButton", "💬 Messages")
	messages_button.visible = false
	dock_button = top_bar.add_button(&"dock", "⚔ Combat", "Show/hide the combat dock (initiative, dice, log)",
		func() -> void: dock.set_collapsed(not dock_button.button_pressed), true)
	top_bar.add_more_button()
	top_bar.add_more_submenu("↶ Undo back to…", _undo_steps)
	top_bar.add_more_item("⛶ Fullscreen  (F)", func() -> void: toggle_requested.emit(&"fullscreen"), true,
		func() -> bool: return fullscreen)
	top_bar.add_more_item("🎬 Animate map…", open_animate_dialog)
	top_bar.add_more_item("▦ Calibrate grid…", func() -> void: tool_requested.emit(&"calibrate"))
	top_bar.add_more_item("🧱 Suggest walls…", open_wall_suggestions)
	top_bar.add_more_item("🧱 Show walls  (Shift+W)", func() -> void: toggle_requested.emit(&"walls"), true,
		func() -> bool: return walls_visible)
	top_bar.add_more_item("🌑 Cover the whole map", cover_all)
	top_bar.add_more_item("☀ Reveal the whole map", reveal_all)
	top_bar.add_more_item("🌑 Reveal around the party as it moves", toggle_auto_reveal, true,
		func() -> bool: return bool(Session.get_setting(HiddenAreas.SETTING_AUTO)))
	top_bar.add_more_item("🏕 Short rest…", open_rest_dialog.bind(RestDialog.SHORT))
	top_bar.add_more_item("🛏 Long rest…", open_rest_dialog.bind(RestDialog.LONG))
	top_bar.add_more_item("🏆 Award XP / milestone…", func() -> void: open_xp_award())
	top_bar.add_more_item("🎲 Ask players to roll…", func() -> void: open_roll_request())
	top_bar.add_more_item("📱 Open the players' attacks to confirm them", func() -> void:
		Session.set_setting(SETTING_REVIEW, not bool(Session.get_setting(SETTING_REVIEW, true))), true,
		func() -> bool: return bool(Session.get_setting(SETTING_REVIEW, true)))
	top_bar.add_more_item("Clear all effects…", confirm_clear_effects)
	top_bar.add_more_item("Clear walls…", confirm_clear_walls)
	top_bar.add_more_submenu("🖼 Token outline", TokenDisplay.outline_menu)


## The table's last change goes back (↶, Ctrl+Z).
func undo() -> void:
	_tell_undo(Session.history.undo(), "Undone", "Nothing to undo.")


## ↷, Ctrl+Shift+Z.
func redo() -> void:
	_tell_undo(Session.history.redo(), "Redone", "Nothing to redo.")


func _tell_undo(r: Dictionary, what: String, nothing: String) -> void:
	if not r["ok"]:
		show_toast(nothing)
		return
	if active_tool == &"place_effect": # the area may belong to the cast that is gone
		tool_requested.emit(&"select")
	var missed: PackedStringArray = r["missed"]
	show_toast("%s: %s%s" % [what, r["label"], "" if missed.is_empty() else ". Changed since and left as it is: %s" % ", ".join(missed)],
		&"info" if missed.is_empty() else &"warning")


## The ⋯ menu's list of the last steps, newest first: picking one undoes everything back to it.
func _undo_steps() -> Array:
	var out := []
	for s in Session.history.steps():
		out.append([s["label"], false, func() -> void:
			var n := Session.history.undo_to(int(s["id"]))
			show_toast("%d step%s undone." % [n, "" if n == 1 else "s"])])
	if out.is_empty():
		out.append(["Nothing to undo", false, func() -> void: pass])
	return out


func _refresh_undo() -> void:
	var h := Session.history
	for row: Array in [[&"undo", h.can_undo(), "Undo", h.undo_label(), "Ctrl+Z"], [&"redo", h.can_redo(), "Redo", h.redo_label(), "Ctrl+Shift+Z"]]:
		(top_bar.buttons[row[0]] as Button).disabled = not row[1]
		top_bar.set_tooltip(row[0], "%s: %s  (%s)" % [row[2], row[3], row[4]] if row[3] != "" else "%s the last change on the table  (%s)" % [row[2], row[4]])


## Ctrl+Z / Ctrl+Shift+Z (Ctrl+Y) on both tables; a text field keeps its own.
func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.alt_pressed or not k.is_command_or_control_pressed() or not k.keycode in [KEY_Z, KEY_Y] \
			or is_text_input_focused():
		return
	get_viewport().set_input_as_handled()
	if k.keycode == KEY_Y or k.shift_pressed:
		redo()
	else:
		undo()


func _fill_effects_menu(popup: PopupMenu) -> void:
	popup.clear()
	var categorized := AreaEffectsCatalog.get_effects_by_category()
	for cat: String in categorized:
		var sub := PopupMenu.new()
		sub.name = cat + "SubMenu"
		var spells: Array = categorized[cat]
		for i in spells.size():
			sub.add_item(str(spells[i]), i)
		sub.id_pressed.connect(func(idx: int) -> void: place_effect_requested.emit(str(spells[idx]), NO_CELL))
		popup.add_child(sub)
		popup.add_submenu_node_item(cat, sub, NON_ACTION_ID + popup.item_count)
	HudSpells.spell_menu(popup, "SrdSpellsSubMenu", Session.spells.table_ruleset(),
		func(spell_id: String) -> void: spells_ui.place_spell(spell_id, NO_CELL))
	popup.add_submenu_node_item("📖 SRD spells", popup.get_node("SrdSpellsSubMenu"), NON_ACTION_ID + popup.item_count)
	menu_sep(popup)
	popup.add_item("Clear all effects…", CLEAR_EFFECTS_ID)
	popup.id_pressed.connect(func(id: int) -> void:
		if id == CLEAR_EFFECTS_ID:
			confirm_clear_effects())


func _update_title() -> void:
	if title_label == null:
		return
	var enc := _encounter
	if enc == null:
		title_label.text = ""
		return
	var geo := enc.geometry
	var cal: Dictionary = Session.calibration if enc == Session.encounter else {}
	var grid := MapCalibration.short_label(cal)
	title_label.text = "%s  (%d×%d%s)%s" % [enc.map_file, geo.cols, geo.rows, "  · grid: " + grid if grid != "" else "",
		"  — READ-ONLY" if not enc.can_save() else ""]
	var about := MapCalibration.describe(cal)
	title_label.tooltip_text = enc.map_path if about == "" else enc.map_path + "\n" + about


func _on_calibration_changed(_cal: Dictionary) -> void:
	_update_title()


func _bind_encounter(enc: EncounterState) -> void:
	_unbind_encounter()
	_encounter = enc
	if enc != null:
		enc.geometry_changed.connect(_on_geometry_changed)
	_update_title()


func _unbind_encounter() -> void:
	if _encounter != null and _encounter.geometry_changed.is_connected(_on_geometry_changed):
		_encounter.geometry_changed.disconnect(_on_geometry_changed)
	_encounter = null


func _on_geometry_changed(_geo: GridGeometry) -> void:
	_update_title()


func _on_save_failed(error: String) -> void:
	_error_toast("Saving failed: " + error)


func _on_character_sync_failed(error: String) -> void:
	_error_toast("Character not saved: " + error)


## Persistent failures (a read-only table, a busy port) report again only after 30 s.
func _error_toast(text: String) -> void:
	var now := Time.get_ticks_msec()
	if now - int(_error_toasts.get(text, -100000)) < 30000:
		return
	_error_toasts[text] = now
	show_toast(text, &"error")


func _on_dock_creature_activated(id: String) -> void:
	select_creature_requested.emit(id)
	center_on_creature_requested.emit(id)


func _bind_player_view() -> void:
	_pv = get_node_or_null("/root/PlayerView")
	if _pv != null:
		_pv.status_changed.connect(_on_pv_status)
		_pv.clients_changed.connect(_on_pv_clients)
		_pv.notice.connect(show_toast)
		_pv.dm_message.connect(_on_pv_messages)
		_pv.requests_changed.connect(_on_pv_messages)
		_pv_running = _pv.is_running()
		_pv_urls = _pv.get_urls()
		_pv_clients = _pv.get_player_count()
	_refresh_player_view()


func _on_pv_status(running: bool, urls: PackedStringArray, error: String) -> void:
	var was_running := _pv_running
	_pv_running = running
	_pv_urls = urls
	if error != "":
		_error_toast("Player view: " + error)
	elif running and not was_running and not urls.is_empty():
		show_toast("Player view live at " + urls[0], &"success")
	_refresh_player_view()


func _on_pv_clients(count: int) -> void:
	_pv_clients = count
	_refresh_player_view()


func _refresh_player_view() -> void:
	if player_view_button == null:
		return
	if _pv == null:
		player_view_button.text = "📡 Players"
		player_view_button.tooltip_text = "The web player view is not available in this build"
		player_view_button.disabled = true
		return
	var running := _pv_running
	var n := _pv_clients
	var urls := _pv_urls
	top_bar.set_text(&"players", "📡 Players · %d" % n if running else "📡 Players")
	player_view_button.theme_type_variation = &"LiveButton" if running else &"ToolbarButton"
	if running:
		player_view_button.tooltip_text = "Web player view running at %s\n%d player%s connected — click for the QR code" % [
			", ".join(urls) if not urls.is_empty() else "?", n, "" if n == 1 else "s"]
	else:
		player_view_button.tooltip_text = "Web player view is stopped — click to start it (players open the URL on their phones)"
	_refresh_messages()


func _on_living_patch(patch: Dictionary) -> void:
	if patch.has("enabled"):
		(toggle_buttons[&"living"] as Button).set_pressed_no_signal(bool(patch["enabled"]))
	living_settings_changed.emit(patch)


func _on_living_saved(map_path: String, overrides: Dictionary) -> void:
	if map_path != MediaFiles.normalize_path(Session.map_path):
		return
	set_living_settings(overrides)
	living_overrides_saved.emit(overrides)


func _new_menu() -> PopupMenu:
	if _menu != null and is_instance_valid(_menu):
		_menu.hide()
	var m := PopupMenu.new()
	m.theme = _theme
	root.add_child(m)
	m.popup_hide.connect(m.queue_free)
	_menu = m
	return m


## A disabled first line naming what the menu acts on.
func menu_header(m: PopupMenu, text: String) -> void:
	m.add_item(text, non_action_id(m))
	m.set_item_disabled(m.item_count - 1, true)
	menu_sep(m)


func menu_sep(m: PopupMenu) -> void:
	m.add_separator("", non_action_id(m))


func non_action_id(m: PopupMenu) -> int:
	return NON_ACTION_ID + m.item_count


## Opens [param m] at [param screen_pos], kept inside the window.
func _popup(m: PopupMenu, screen_pos: Vector2) -> void:
	m.reset_size()
	var vp := Vector2i(root.get_viewport_rect().size)
	var pos := Vector2i(screen_pos)
	pos.x = clampi(pos.x, 0, maxi(0, vp.x - m.size.x))
	pos.y = clampi(pos.y, 0, maxi(0, vp.y - m.size.y))
	m.position = pos
	m.popup()


func _show_dialog(d: Window) -> void:
	if has_open_dialog():
		_dialog.hide()
	root.add_child(d)
	d.popup_centered()
	_dialog = d


func _confirm(p_title: String, text: String, on_ok: Callable, ok_text: String = "OK", danger: bool = false) -> void:
	if has_open_dialog():
		_dialog.hide()
	_dialog = ConfirmDialog.ask(root, p_title, text, on_ok, ok_text, danger)


func confirm_remove_creature(creature_id: String) -> void:
	var enc := Session.encounter
	var c := enc.get_creature(creature_id) if enc != null else null
	if c == null:
		return
	_confirm("Remove from map", "Remove %s from the map? Its HP, conditions and notes are lost." % c.name,
		func() -> void:
			if Session.encounter != null:
				Session.encounter.remove_creature(creature_id), "Remove", true)


func confirm_remove_effect(effect_id: String) -> void:
	var enc := Session.encounter
	var e := enc.get_effect(effect_id) if enc != null else null
	if e == null:
		return
	_confirm("Remove effect", "Remove the %s effect (%s, %d squares)?" % [e.name, e.shape, e.radius],
		func() -> void:
			if Session.encounter != null:
				Session.encounter.remove_effect(effect_id), "Remove", true)


## Covers the whole map from the players (around the party stays uncovered while auto-reveal is on).
func cover_all() -> void:
	if Session.encounter == null:
		return
	Session.hidden_areas.cover_all()
	show_toast("The map is covered: players see only what is revealed." + (" Around the party is revealed." \
		if Session.hidden_areas.auto_reveal else ""), &"info")


func reveal_all() -> void:
	if Session.encounter == null or Session.encounter.hidden.is_empty():
		show_toast("Nothing is covered.")
		return
	Session.hidden_areas.reveal_all()
	show_toast("The whole map is revealed.", &"info")


func toggle_auto_reveal() -> void:
	var on := not bool(Session.get_setting(HiddenAreas.SETTING_AUTO))
	Session.set_auto_reveal(on)
	show_toast("Covered squares are revealed as the party comes within %d ft." % Session.hidden_areas.reveal_ft if on
		else "Covered squares stay covered until you reveal them.", &"info")


func confirm_clear_walls() -> void:
	var enc := Session.encounter
	if enc == null or enc.walls.is_empty():
		show_toast("There are no walls to clear.")
		return
	_confirm("Clear walls", "Remove every painted wall cell of this map (%d)?" % enc.walls.size(),
		func() -> void:
			if Session.encounter != null:
				Session.encounter.clear_walls(), "Clear walls", true)


func confirm_clear_effects() -> void:
	var enc := Session.encounter
	if enc == null or enc.effects.is_empty():
		show_toast("There are no effects to clear.")
		return
	_confirm("Clear effects", "Remove all %d area effects?" % enc.effects.size(), _clear_effects, "Clear effects", true)


func _clear_effects() -> void:
	var enc := Session.encounter
	if enc == null:
		return
	var ids := PackedStringArray()
	for e in enc.effects:
		ids.append(e.id)
	for id in ids:
		enc.remove_effect(id)


## "Goblin" when neither it nor any "Goblin N" exists, else the first free "Goblin N" (N from 1 when
## the table only holds numbered copies, as the launcher names them; from 2 after a bare "Goblin").
## Used by Duplicate and Add creature.
func numbered_name(base: String) -> String:
	var enc := Session.encounter
	if enc == null:
		return base
	var taken := {}
	var numbered := false
	for c in enc.creatures:
		taken[c.name] = true
		if c.name.begins_with(base + " ") and c.name.substr(base.length() + 1).is_valid_int():
			numbered = true
	if not taken.has(base) and not numbered:
		return base
	var n := 2 if taken.has(base) else 1
	while taken.has(NameUtils.numbered(base, n - 1, 2)):
		n += 1
	return NameUtils.numbered(base, n - 1, 2)
