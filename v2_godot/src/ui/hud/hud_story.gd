class_name HudStory
extends RefCounted

## The HUD's 📖 Story: the top-bar button and the StoryPanel on the table's left (both tables).

const BOTTOM_ROOM := 150.0

var hud: TabletopHUD
var panel: StoryPanel
var button: Button


func _init(p_hud: TabletopHUD) -> void:
	hud = p_hud
	panel = StoryPanel.new()
	panel.visible = false
	panel.show_dialog = hud.show_dialog
	panel.award_xp = award_xp
	panel.message.connect(hud.show_toast)
	panel.closed.connect(func() -> void: button.set_pressed_no_signal(false))
	hud.root.add_child(panel)
	button = hud.top_bar.add_button(&"story", "📖 Story",
		"The campaign at the table: session, in-game date, read-aloud texts, handouts, notes and loot", toggle, true, 4)
	if hud.top_bar.more_button != null:
		hud.top_bar.box.move_child(button, hud.top_bar.more_button.get_index())
	hud.root.resized.connect(layout)
	Session.encounter_started.connect(_on_encounter_started)
	SessionAttendance.watch()
	layout()


func detach() -> void:
	if Session.encounter_started.is_connected(_on_encounter_started):
		Session.encounter_started.disconnect(_on_encounter_started)
	panel.flush_pending()


func toggle() -> void:
	set_open(not panel.visible)


func set_open(on: bool) -> void:
	if on and hud.dm_agent_ui != null and hud.dm_agent_ui.panel.visible:
		hud.dm_agent_ui.set_open(false)
	if on:
		refresh_context()
	panel.visible = on
	button.set_pressed_no_signal(on)
	layout()


func refresh_context() -> void:
	var last := str(Session.get_setting(CampaignTab.SETTING_CAMPAIGN, ""))
	panel.show_context(StoryPanel.context_for(Session.map_path, last), Session.map_path)


## Top-left under the top bar, leaving the bottom-left corner to the toasts and tool panels.
func layout() -> void:
	var h := hud.root.size.y if hud.root.size.y > 0.0 else hud.root.get_viewport_rect().size.y
	var top := TabletopHUD.TOP_BAR_HEIGHT + TabletopHUD.MARGIN
	panel.position = Vector2(TabletopHUD.MARGIN, top)
	panel.size = Vector2(StoryPanel.WIDTH, maxf(320.0, h - top - BOTTOM_ROOM))


## The XP / milestone award for the characters on the map (with the open encounter's milestone, when it has one); the
## running session's timeline gets its lines.
func award_xp() -> void:
	hud.open_xp_award()
	var d := hud.current_dialog() as XpAwardDialog
	var dir := str(panel.context.get("dir", ""))
	var enc_dir := str(panel.context.get("enc_dir", ""))
	if d != null and enc_dir != "":
		var milestone := Coerce.to_str((CampaignStore.load_encounter(enc_dir)["data"] as Dictionary).get("milestone"), "")
		if milestone.strip_edges() != "":
			d.set_note("🏁 " + milestone.strip_edges())
	if d != null and dir != "":
		d.awarded.connect(func(lines: PackedStringArray) -> void:
			if not lines.is_empty():
				CampaignTracker.note(dir, "xp", "; ".join(lines), str(panel.context.get("enc_id", "")))
				panel.refresh())


func _on_encounter_started(_enc: EncounterState) -> void:
	if panel.visible:
		refresh_context()
