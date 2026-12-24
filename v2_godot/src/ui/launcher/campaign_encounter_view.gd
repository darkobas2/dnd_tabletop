class_name CampaignEncounterView
extends VBoxContainer

## The Campaign tab's selected encounter: its map list and preview with the grid and the creatures, the readiness
## checklist, notes, and its actions (Prepare, Keep setup, Reset, Run 2D / 3D, End encounter).

signal message(text: String, kind: StringName)
## Something of the encounter was written: the tab re-reads the campaign.
signal changed()
## Run: the launcher asks about the classic app's character edits, then calls start_selected().
signal run_requested(view: StringName)
signal characters_changed()

const STATE_ICONS := {"ok": "✔", "warn": "!", "todo": "✗", "info": "·"}
const NOTES_SAVE_DELAY := 0.8
const PREVIEW_PX := 768

## CampaignScanner.scan() of the campaign and one of its encounters (scan_encounter()).
var campaign: Dictionary = {}
var encounter: Dictionary = {}
var records: Array[Dictionary] = []
## CampaignReadiness.check() of the encounter with the chosen map.
var readiness: Dictionary = {}
## Shows a dialog (the tab's one-at-a-time window).
var show_dialog: Callable

var title_edit: LineEdit
var status_label: Label
var map_option: OptionButton
var grid_btn: Button
var add_map_btn: MenuButton
var preview: MapGridPreview
var markers: EncounterMarkers
var ready_label: Label
var checklist: VBoxContainer
var prepare_btn: Button
var keep_btn: Button
var reset_btn: Button
var run_btn: Button
var run3d_btn: Button
var end_btn: Button
var notes_edit: TextEdit
## "📖 Read-aloud… (N)": the encounter's read-aloud texts (ReadAloudDialog).
var read_aloud_btn: Button
## AI stand-in maps (StandInDialog): kept here, so a paid call goes on when its dialog closes.
var stand_in: StandInPipeline = null
## The media Animate dialog for this encounter's maps, made on first use and kept (a Veo job outlives its window).
var animate_dialog: AcceptDialog = null

var _thumbs: ThumbnailLoader
var _notes_timer: Timer
var _preview_source := ""
var _filling := false


func _init() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 8)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	add_child(head)
	title_edit = LineEdit.new()
	title_edit.flat = true
	title_edit.add_theme_font_size_override("font_size", 20)
	title_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_edit.tooltip_text = "The encounter's title (encounter.json); its folder keeps its name"
	title_edit.text_submitted.connect(func(_t: String) -> void:
		_save_title()
		title_edit.release_focus())
	title_edit.focus_exited.connect(_save_title)
	head.add_child(title_edit)
	status_label = Label.new()
	status_label.theme_type_variation = &"LauncherBadge"
	head.add_child(status_label)
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 12)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(body)
	var map_col := VBoxContainer.new()
	map_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_col.size_flags_stretch_ratio = 1.1
	map_col.add_theme_constant_override("separation", 4)
	body.add_child(map_col)
	var map_row := HBoxContainer.new()
	map_row.add_theme_constant_override("separation", 6)
	map_col.add_child(map_row)
	map_option = OptionButton.new()
	map_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_option.clip_text = true
	map_option.fit_to_longest_item = false
	map_option.tooltip_text = "The map Run opens (variants: night, gridded, …)"
	map_option.item_selected.connect(func(_i: int) -> void: _show_map())
	map_row.add_child(map_option)
	add_map_btn = MenuButton.new()
	add_map_btn.text = "＋ Map ▾"
	add_map_btn.flat = false
	add_map_btn.focus_mode = Control.FOCUS_NONE
	add_map_btn.tooltip_text = "Add a map image to this encounter (its map when it has none, else a variant)"
	add_map_btn.get_popup().add_item("🖼 A map image…", 0)
	add_map_btn.get_popup().add_item("🗺 A library map as a stand-in…", 1)
	add_map_btn.get_popup().add_item("✨ An AI map from your description…", 4)
	add_map_btn.get_popup().add_separator()
	add_map_btn.get_popup().add_item("👁 A player version of this map…", 2)
	add_map_btn.get_popup().add_item("✕ Remove its player version", 3)
	add_map_btn.get_popup().add_separator()
	add_map_btn.get_popup().add_item("🎬 Animate this map…", 5)
	add_map_btn.about_to_popup.connect(func() -> void:
		var pm := add_map_btn.get_popup()
		pm.set_item_disabled(pm.get_item_index(2), selected_map_file() == "")
		pm.set_item_disabled(pm.get_item_index(3), PlayerViewMedia.player_candidate(_selected_map_path()) == "")
		pm.set_item_disabled(pm.get_item_index(5), selected_map_file() == ""))
	add_map_btn.get_popup().id_pressed.connect(_on_map_menu)
	map_row.add_child(add_map_btn)
	grid_btn = _button(map_row, "📐 Grid…", "Check or set this map's grid (saved in campaigns/config.json)", open_grid)
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"LauncherPreview"
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map_col.add_child(frame)
	preview = MapGridPreview.new()
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.empty_text = "No map yet: ＋ Map ▾ adds an image, a library map or an AI map"
	frame.add_child(preview)
	markers = EncounterMarkers.new()
	markers.preview = preview
	preview.add_child(markers)
	preview.resized.connect(markers.queue_redraw)
	var check_col := VBoxContainer.new()
	check_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	check_col.add_theme_constant_override("separation", 4)
	body.add_child(check_col)
	ready_label = Label.new()
	ready_label.theme_type_variation = &"LauncherHeading"
	check_col.add_child(ready_label)
	checklist = VBoxContainer.new()
	checklist.add_theme_constant_override("separation", 3)
	check_col.add_child(checklist)
	var notes_row := HBoxContainer.new()
	check_col.add_child(notes_row)
	var notes_head := Label.new()
	notes_head.text = "Notes"
	notes_head.theme_type_variation = &"LauncherDim"
	notes_head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	notes_row.add_child(notes_head)
	read_aloud_btn = _button(notes_row, "📖 Read-aloud…", "Your own read-aloud texts for this encounter (shown on the phones from the table)",
		open_read_aloud)
	notes_edit = TextEdit.new()
	notes_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	notes_edit.custom_minimum_size = Vector2(0, 70)
	notes_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	notes_edit.placeholder_text = "Your notes for this encounter (only in encounter.json)"
	notes_edit.text_changed.connect(func() -> void:
		if not _filling:
			_notes_timer.start())
	check_col.add_child(notes_edit)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	add_child(actions)
	prepare_btn = _button(actions, "🛠 Prepare", "Register the maps and place the starting creatures on the map (adds what is missing, never removes)", prepare)
	keep_btn = _button(actions, "📌 Keep setup", "The monsters on the map as they stand now (and the party's places) become the starting setup that Prepare and Reset place", keep_setup)
	reset_btn = _button(actions, "↺ Reset…", "Back to the starting setup: config.json is backed up first; walls stay", confirm_reset)
	reset_btn.theme_type_variation = &"LauncherDanger"
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_child(spacer)
	end_btn = _button(actions, "🏁 End encounter…", "Summary from the combat log, cleared or skipped, XP or a milestone for the party", open_end)
	run3d_btn = _button(actions, "🎲 Run 3D", "Open the encounter on the 3D table with the party", func() -> void: run_requested.emit(&"3d"))
	run_btn = _button(actions, "▶ Run 2D", "Open the encounter on the 2D table with the party", func() -> void: run_requested.emit(&"2d"))
	run_btn.theme_type_variation = &"LauncherAccent"
	run_btn.custom_minimum_size = Vector2(130, 40)


func _ready() -> void:
	_thumbs = ThumbnailLoader.new(PREVIEW_PX)
	add_child(_thumbs)
	_thumbs.thumb_ready.connect(_on_thumb)
	_notes_timer = Timer.new()
	_notes_timer.one_shot = true
	_notes_timer.wait_time = NOTES_SAVE_DELAY
	_notes_timer.timeout.connect(_save_notes)
	add_child(_notes_timer)


func _exit_tree() -> void:
	flush_notes()


static func _button(parent: Control, text: String, tip: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b


## Shows [param p_encounter] of [param p_campaign] (the map last run selected).
func show_encounter(p_campaign: Dictionary, p_encounter: Dictionary, p_records: Array[Dictionary]) -> void:
	campaign = p_campaign
	encounter = p_encounter
	records = p_records
	_filling = true
	title_edit.text = str(encounter["title"])
	map_option.clear()
	for f: String in encounter["maps"]:
		map_option.add_item(f)
	var last_map := Coerce.to_str(CampaignRun.progress_entry(str(campaign["dir"]), str(encounter["id"])).get("map"), "")
	var pick: int = (encounter["maps"] as PackedStringArray).find(last_map)
	if map_option.item_count > 0:
		map_option.select(pick if pick >= 0 else 0)
	map_option.disabled = (encounter["maps"] as PackedStringArray).size() < 2
	notes_edit.text = Coerce.to_str((encounter["data"] as Dictionary).get("notes"), "")
	_filling = false
	_show_map()


## The chosen map's preview, grid and the checklist.
func _show_map() -> void:
	var file := selected_map_file()
	var path := str(encounter["path"]).path_join(file) if file != "" else ""
	readiness = CampaignReadiness.check(campaign, encounter_for_map(), records)
	var balance := EncounterBalance.item(campaign, encounter["data"], records)
	if not balance.is_empty():
		(readiness["items"] as Array).append(balance)
	var px: Vector2 = readiness["map_px"]
	var entry := ConfigManager.get_map_entry(CampaignStore.root_dir(), file) if file != "" else {}
	var cal := MapCalibration.from_saved(entry, px)
	var dims := GridGeometry.resolve_dims(file, {file: entry} if not entry.is_empty() else {}, px)
	preview.calibration = cal
	preview.cols = dims.x
	preview.rows = dims.y
	markers.set_creatures(readiness["creatures"])
	var source := ""
	if path != "" and FileAccess.file_exists(path):
		source = path if MediaFiles.sniff(path)["kind"] == MediaFiles.KIND_IMAGE else MediaFiles.find_poster_sidecar(path)
	if source != _preview_source:
		_preview_source = source
		preview.texture = _thumbs.get_cached(source) if source != "" else null
		preview.empty_text = "Loading preview…" if source != "" else "No map yet: ＋ Map ▾ adds an image, a library map or an AI map"
		if source != "" and preview.texture == null:
			_thumbs.request_one(source)
	_fill_checklist()
	var status := str(encounter["status"])
	var label: String = CampaignTab.STATUS_LABELS.get(status, status)
	if status == "unvisited" and int(readiness.get("todo", 0)) == 0:
		label = "Never run"
	status_label.text = " %s %s " % [CampaignTab.ICONS.get(status, "○"), label]
	grid_btn.disabled = path == "" or not FileAccess.file_exists(path)
	var why := CampaignStore.writable_error()
	var can_write := why == ""
	add_map_btn.disabled = not can_write
	notes_edit.editable = can_write
	var texts: Variant = (encounter["data"] as Dictionary).get("read_aloud")
	read_aloud_btn.text = "📖 Read-aloud… (%d)" % (texts as Array).size() if typeof(texts) == TYPE_ARRAY and not (texts as Array).is_empty() \
		else "📖 Read-aloud…"
	read_aloud_btn.disabled = not can_write
	title_edit.editable = can_write
	prepare_btn.disabled = not can_write or status in ["in_progress", "cleared", "skipped"]
	keep_btn.disabled = not can_write or int(readiness.get("placed", 0)) == 0
	reset_btn.disabled = not can_write or path == ""
	var scene := CampaignStore.is_scene(encounter.get("data", {}))
	for b: Button in [run_btn, run3d_btn]: # the table saves into the encounter folder
		b.disabled = path == "" or not can_write or (scene and b == run3d_btn)
		b.tooltip_text = ("Cannot run: " + why) if why != "" \
			else "A scene plays on the 2D table" if scene and b == run3d_btn \
			else "Play the scene with the party: the AI DM narrates over its picture" if scene \
			else "Open the encounter on the %s table with the party" % ("2D" if b == run_btn else "3D")
	run_btn.text = "▶ Run scene" if scene else "▶ Run 2D"
	end_btn.disabled = not can_write or status in ["cleared", "skipped"]
	end_btn.theme_type_variation = &"LauncherAccent" if status == "in_progress" else &""


func _fill_checklist() -> void:
	for c in checklist.get_children():
		checklist.remove_child(c)
		c.queue_free()
	var todo := int(readiness.get("todo", 0))
	var warn := int(readiness.get("warn", 0))
	if todo > 0:
		ready_label.text = "%d thing%s to do before the table" % [todo, "" if todo == 1 else "s"]
	elif warn > 0:
		ready_label.text = "Can run · %d warning%s" % [warn, "" if warn == 1 else "s"]
	else:
		ready_label.text = "✔ Ready to run"
	ready_label.add_theme_color_override("font_color", LauncherStyle.SUCCESS if todo + warn == 0 else LauncherStyle.WARN)
	for item: Dictionary in readiness.get("items", []):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		checklist.add_child(row)
		var icon := Label.new()
		icon.text = STATE_ICONS.get(item["state"], "·")
		icon.custom_minimum_size = Vector2(16, 0)
		icon.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		icon.add_theme_color_override("font_color", _state_color(str(item["state"])))
		row.add_child(icon)
		var label := Label.new()
		label.text = str(item["label"])
		label.custom_minimum_size = Vector2(108, 0)
		row.add_child(label)
		var text := Label.new()
		text.text = str(item["text"])
		text.theme_type_variation = &"LauncherDim"
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.max_lines_visible = 2
		text.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS # "…" ends the last line shown when more follows
		text.tooltip_text = str(item["text"])
		text.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(text)
		row.set_meta("key", item["key"])


static func _state_color(state: String) -> Color:
	match state:
		"ok":
			return LauncherStyle.SUCCESS
		"warn":
			return LauncherStyle.WARN
		"todo":
			return LauncherStyle.DANGER
	return LauncherStyle.TEXT_FAINT


func selected_map_file() -> String:
	if encounter.is_empty() or map_option.item_count == 0:
		return ""
	return map_option.get_item_text(maxi(0, map_option.selected))


## The encounter with the map chosen in the map list.
func encounter_for_map() -> Dictionary:
	var enc := encounter.duplicate()
	var file := selected_map_file()
	enc["map_file"] = file
	enc["map_path"] = str(encounter["path"]).path_join(file) if file != "" else ""
	return enc


func _on_thumb(path: String, tex: Texture2D) -> void:
	if path == _preview_source:
		preview.texture = tex
		markers.queue_redraw()
		if tex == null:
			preview.empty_text = "The map could not be read"


## Registers the maps and places the starting creatures (adds only).
func prepare() -> void:
	if encounter.is_empty():
		return
	flush_notes()
	var res := CampaignRun.prepare(encounter_for_map())
	if not res["ok"]:
		message.emit("Not prepared: " + str(res["error"]), &"error")
		return
	if encounter["status"] == "unvisited":
		CampaignStore.update_encounter_progress(str(campaign["dir"]), str(encounter["id"]), {"status": "ready"})
	var missing: PackedStringArray = res["missing"]
	message.emit("%s prepared: %d creature%s placed, %d map%s registered%s" % [encounter["title"], int(res["added"]),
		"" if int(res["added"]) == 1 else "s", int(res["registered"]), "" if int(res["registered"]) == 1 else "s",
		" · token not found: " + ", ".join(missing) if not missing.is_empty() else ""], &"warning" if not missing.is_empty() else &"success")
	changed.emit()


func keep_setup() -> void:
	if encounter.is_empty():
		return
	flush_notes()
	var res := CampaignRun.capture_setup(encounter_for_map())
	if not res["ok"]:
		message.emit("Starting setup not saved: " + str(res["error"]), &"error")
		return
	if encounter["status"] == "unvisited":
		CampaignStore.update_encounter_progress(str(campaign["dir"]), str(encounter["id"]), {"status": "ready"})
	message.emit("Starting setup of %s: %d creature%s with their places (Prepare and Reset put them back)" % [
		encounter["title"], int(res["count"]), "" if int(res["count"]) == 1 else "s"], &"success")
	changed.emit()


func confirm_reset() -> void:
	if encounter.is_empty():
		return
	flush_notes()
	var cr := CampaignRun.creature_rows(str(encounter["path"]), encounter["data"])
	var d := ConfirmationDialog.new()
	d.title = "Reset %s" % encounter["title"]
	d.dialog_text = ("Back to the starting setup: the %d creature%s on the map are replaced by the %d of the starting setup at full HP "
		+ "(the party comes back with the next run, with the characters' own HP); spell areas, the fight and its log are cleared. "
		+ "Walls and the grid stay.\n\nconfig.json is backed up first (config.json.bak-<time>).") % [int(readiness.get("placed", 0)),
		"" if int(readiness.get("placed", 0)) == 1 else "s", int(cr["count"])]
	d.dialog_autowrap = true
	d.get_label().custom_minimum_size = Vector2(540, 0)
	d.ok_button_text = "Reset"
	d.confirmed.connect(reset)
	show_dialog.call(d)


func reset() -> void:
	var res := CampaignRun.reset(encounter_for_map())
	if not res["ok"]:
		message.emit("Not reset: " + str(res["error"]), &"error")
		return
	CampaignStore.update_encounter_progress(str(campaign["dir"]), str(encounter["id"]),
		{"status": "ready", "started": null, "ended": null})
	if CampaignRun.is_current(str(campaign["dir"]), str(encounter["id"])):
		CampaignRun.current = {}
	message.emit("%s reset: %d creature%s placed (backup %s)" % [encounter["title"], int(res["added"]),
		"" if int(res["added"]) == 1 else "s", str(res["backup"]).get_file()], &"success")
	changed.emit()


## Opens the encounter in the Session: the encounter as saved plus the party's characters (an encounter never prepared
## is prepared first; its maps are registered every time), then marks it in progress. OK or ERR_FILE_CORRUPT
## (read-only) mean the table may open; ERR_UNAUTHORIZED: campaigns/ may not be written (the table saves there).
func start_selected() -> Error:
	if encounter.is_empty() or selected_map_file() == "":
		return ERR_UNCONFIGURED
	var why := CampaignStore.writable_error()
	if why != "":
		message.emit("Cannot run %s: %s" % [encounter["title"], why], &"error")
		return ERR_UNAUTHORIZED
	if stand_in != null and stand_in.is_busy():
		message.emit("An AI map is still being made (a paid call): wait for it before the table opens.", &"warning")
		return ERR_BUSY
	if animate_dialog != null and is_instance_valid(animate_dialog) and animate_dialog.call("is_busy"):
		message.emit("A map animation is still being made: wait for it (or stop waiting in its dialog) before the table opens.", &"warning")
		return ERR_BUSY
	flush_notes()
	var file := selected_map_file()
	var enc := encounter_for_map()
	if encounter["status"] == "unvisited":
		var res := CampaignRun.prepare(enc)
		if not res["ok"]:
			message.emit("Not prepared: " + str(res["error"]), &"warning")
	else:
		CampaignRun.register_maps(enc) # a map dropped in later gets its grid from its own size
	var starts: Variant = (encounter["data"] as Dictionary).get("party_start")
	var party := CampaignRun.party_rows(campaign["party"], records, starts if typeof(starts) == TYPE_DICTIONARY else {})
	for p: String in party["problems"]:
		message.emit(p, &"warning")
	var err := Session.start_encounter(str(encounter["path"]).path_join(file), Vector2i.ZERO, [], party["rows"], true)
	if err != OK and err != ERR_FILE_CORRUPT:
		message.emit("Cannot open %s: %s" % [file, Session.last_error], &"error")
		return err
	if CampaignRun.begin(str(campaign["dir"]), encounter, file, Session.encounter) != OK:
		message.emit("Progress not saved: " + CampaignStore.last_error, &"warning")
	Session.set_setting(CampaignTab.SETTING_CAMPAIGN, str(campaign["dir"]))
	Session.set_setting(CampaignTab.SETTING_ENCOUNTER, str(encounter["id"]))
	return err


## The End encounter dialog (summary from the combat log, cleared / skipped, XP, the loot and quests of the encounter,
## its milestone, notes as typed).
func open_end() -> void:
	if encounter.is_empty():
		return
	flush_notes()
	var dir := str(campaign["dir"])
	var data: Dictionary = (encounter["data"] as Dictionary).duplicate()
	data["notes"] = notes_edit.text
	var d := EndEncounterDialog.new()
	d.setup(str(encounter["title"]), CampaignRun.summary(dir, encounter), data,
		not (campaign["party"] as PackedStringArray).is_empty(), CampaignRun.loot_waiting(dir, encounter),
		CampaignRun.open_quests(dir, data), str(campaign.get("advancement", "milestone")))
	d.ended.connect(_on_ended)
	show_dialog.call(d)


func _on_ended(result: Dictionary) -> void:
	var party: PackedStringArray = campaign["party"]
	var took_part := CampaignRun.participants(encounter, party)
	var err := CampaignRun.end(str(campaign["dir"]), encounter, result)
	if err != OK:
		message.emit("Not saved: " + CampaignStore.last_error, &"error")
		return
	var patch := {}
	if str(result["notes"]) != Coerce.to_str((encounter["data"] as Dictionary).get("notes"), ""):
		patch["notes"] = result["notes"]
	if int(result["xp"]) != Coerce.to_int((encounter["data"] as Dictionary).get("xp"), 0):
		patch["xp"] = int(result["xp"])
	if not patch.is_empty():
		CampaignStore.update_encounter(str(encounter["path"]), patch)
	message.emit("%s %s: %s" % [encounter["title"], "cleared" if result["status"] == "cleared" else "skipped",
		result["summary"] if str(result["summary"]) != "" else "no summary"], &"success")
	var dir := str(campaign["dir"])
	if bool(result.get("loot", false)):
		var found := CampaignRun.record_loot(dir, encounter)
		if not found.is_empty():
			message.emit("Loot found in %s: %s (📒 Progress → Loot)" % [encounter["title"],
				"; ".join(found.map(func(e: Dictionary) -> String: return CampaignLoot.describe(e)))], &"success")
	var done: PackedStringArray = result.get("quests_done", PackedStringArray())
	if not done.is_empty() and CampaignRun.close_quests(dir, done, "done", str(encounter["id"])) != OK:
		message.emit("Quests not saved: " + CampaignTracker.last_error, &"error")
	changed.emit()
	if bool(result["award"]):
		open_award(int(result["xp"]), took_part, str(result.get("milestone", "")))


## XpAwardDialog for the campaign's party (the ones who took part ticked), preset to the campaign's advancement;
## [param milestone]: the milestone the encounter reached (shown in the dialog).
func open_award(xp: int, chosen: PackedStringArray = PackedStringArray(), milestone: String = "") -> void:
	var ids := PackedStringArray()
	var known := {}
	for r in records:
		known[str(r["id"])] = true
	for id in campaign.get("party", PackedStringArray()):
		if known.has(id):
			ids.append(id)
	if ids.is_empty():
		return
	var award := XpAwardDialog.new()
	award.setup(Session.characters, ids, chosen)
	award.set_kind(XpAwardDialog.XP if campaign.get("advancement") == "xp" else XpAwardDialog.MILESTONE)
	award.amount_spin.value = xp
	if milestone != "":
		award.set_note("🏁 " + milestone)
	award.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	var id := str(encounter.get("id", ""))
	var dir := str(campaign.get("dir", ""))
	award.awarded.connect(func(lines: PackedStringArray) -> void:
		if not lines.is_empty():
			CampaignStore.update_encounter_progress(dir, id, {"awarded": Array(lines)})
			CampaignTracker.note(dir, "xp", "; ".join(lines), id)
			message.emit(lines[0] if lines.size() == 1 else "%s … (%d characters)" % [lines[0], lines.size()], &"success")
		characters_changed.emit()
		changed.emit())
	show_dialog.call(award)


func open_add_map_file() -> void:
	if encounter.is_empty():
		return
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.title = "A map image for %s" % encounter["title"]
	fd.use_native_dialog = false
	fd.filters = PackedStringArray(["*.jpg, *.jpeg, *.png, *.webp ; Map images"])
	fd.file_selected.connect(add_map_file)
	show_dialog.call(fd, false)
	fd.popup_centered_ratio(0.7)


func add_map_file(path: String) -> void:
	_add_map(path, "added", {}, {"file": path.get_file()})


func open_library_maps() -> void:
	if encounter.is_empty():
		return
	var scanner := AssetScanner.new()
	scanner.scan_all()
	var d := LibraryMapDialog.new()
	d.picked.connect(add_library_map.bind(scanner))
	show_dialog.call(d)
	d.open_with(scanner)


## A copy of the library map with its grid (a stand-in).
func add_library_map(m: AssetScanner.MapInfo, scanner: AssetScanner) -> void:
	var entry: Variant = scanner.adventure_maps.get(m.filename)
	_add_map(m.path, "stand-in", entry if typeof(entry) == TYPE_DICTIONARY else {},
		{"kind": "library", "file": "%s/%s" % [m.category, m.filename]})


func _add_map(src: String, label: String, entry: Dictionary, source: Dictionary) -> void:
	var res := CampaignImport.add_map(encounter, src, str(campaign.get("code", "")), label, entry, source)
	if not res["ok"]:
		message.emit("Map not added: " + str(res["error"]), &"error")
		return
	message.emit("%s added to %s" % [res["file"], encounter["title"]], &"success")
	changed.emit()
	for i in map_option.item_count:
		if map_option.get_item_text(i) == res["file"]:
			map_option.select(i)
			_show_map()


func _on_map_menu(which: int) -> void:
	match which:
		0:
			open_add_map_file()
		1:
			open_library_maps()
		2:
			open_player_version()
		3:
			remove_player_version()
		4:
			open_stand_in()
		5:
			open_animate(_selected_map_path())


func open_read_aloud() -> void:
	if encounter.is_empty():
		return
	flush_notes()
	var d := ReadAloudDialog.new()
	d.open_for(str(encounter["path"]), str(encounter["title"]), (encounter["data"] as Dictionary).get("read_aloud"))
	d.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	d.saved.connect(func(n: int) -> void:
		message.emit("%d read-aloud text%s saved for %s" % [n, "" if n == 1 else "s", encounter["title"]], &"success")
		changed.emit())
	show_dialog.call(d)


func open_player_version() -> void:
	if selected_map_file() == "":
		return
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.title = "The players' version of %s (no labels or secrets, the same proportions)" % selected_map_file()
	fd.use_native_dialog = false
	fd.filters = PackedStringArray(["*.jpg, *.jpeg, *.png, *.webp ; Map images"])
	fd.file_selected.connect(add_player_version)
	show_dialog.call(fd, false)
	fd.popup_centered_ratio(0.7)


## [param path] becomes what the players' views show for the selected map (decision D35).
func add_player_version(path: String) -> void:
	var res := PlayerMaps.add(str(encounter["path"]), selected_map_file(), path)
	if not res["ok"]:
		message.emit("Player version not added: " + str(res["error"]), &"error")
		return
	message.emit("Players now see %s instead of %s" % [res["file"], selected_map_file()], &"success")
	changed.emit()


func remove_player_version() -> void:
	if PlayerMaps.remove(str(encounter["path"]), selected_map_file()) == OK:
		message.emit("Players see %s itself again (the player version was backed up)" % selected_map_file(), &"success")
		changed.emit()


func _selected_map_path() -> String:
	var file := selected_map_file()
	return str(encounter["path"]).path_join(file) if file != "" else ""


func open_grid() -> void:
	var file := selected_map_file()
	if file == "":
		return
	var d := CampaignGridDialog.new()
	d.grid_saved.connect(func(_f: String) -> void: _show_map())
	show_dialog.call(d, false)
	d.open_for(str(encounter["path"]).path_join(file))
	d.popup_fit()


func _save_title() -> void:
	if encounter.is_empty() or _filling:
		return
	var t := title_edit.text.strip_edges()
	if t == "" or t == str(encounter["title"]):
		title_edit.text = str(encounter["title"])
		return
	if CampaignStore.update_encounter(str(encounter["path"]), {"title": t}) != OK:
		message.emit("Title not saved: " + CampaignStore.last_error, &"error")
		return
	changed.emit()


func _save_notes() -> void:
	if encounter.is_empty():
		return
	var text := notes_edit.text
	if text == Coerce.to_str((encounter["data"] as Dictionary).get("notes"), ""):
		return
	if CampaignStore.update_encounter(str(encounter["path"]), {"notes": text}) != OK:
		message.emit("Notes not saved: " + CampaignStore.last_error, &"error")
		return
	(encounter["data"] as Dictionary)["notes"] = text


## Saves notes typed within the save delay now.
func flush_notes() -> void:
	if _notes_timer != null and not _notes_timer.is_stopped():
		_notes_timer.stop()
		_save_notes()


func stand_in_pipeline() -> StandInPipeline:
	if stand_in == null or not is_instance_valid(stand_in):
		stand_in = StandInPipeline.new()
		stand_in.name = "StandInPipeline"
		add_child(stand_in)
	return stand_in


## The AI stand-in map dialog for this encounter (its drafts come back); refused while a call runs for another one.
func open_stand_in() -> StandInDialog:
	if encounter.is_empty():
		return null
	flush_notes()
	var p := stand_in_pipeline()
	if p.open_for(encounter) != OK:
		message.emit(p.last_error, &"warning")
		return null
	var d := StandInDialog.new()
	d.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	d.map_saved.connect(func(_file: String, _path: String) -> void: changed.emit())
	d.animate_requested.connect(func(path: String) -> void:
		d.hide()
		open_animate.call_deferred(path))
	show_dialog.call(d, false)
	d.setup(p, campaign, encounter)
	d.popup_fit()
	return d


## The Animate dialog (living map, Veo video) for [param map_path] with its saved grid; Veo refuses private maps itself.
func open_animate(map_path: String) -> void:
	if map_path == "" or not FileAccess.file_exists(map_path):
		return
	if animate_dialog == null or not is_instance_valid(animate_dialog):
		var dialog_script: GDScript = load("res://src/media/ui/animate_map_dialog.gd")
		animate_dialog = dialog_script.new()
		animate_dialog.set("project_root", ConfigManager.get_base_dir())
		add_child(animate_dialog)
		animate_dialog.connect("map_imported", func(_p: String) -> void: changed.emit())
	var file := map_path.get_file()
	var entry := ConfigManager.get_map_entry(CampaignStore.root_dir(), file)
	var px := CampaignReadiness.map_size(map_path)
	var cal := MapCalibration.from_saved(entry, px)
	var dims := Vector2i(int(cal["cols"]), int(cal["rows"])) if not cal.is_empty() \
		else GridGeometry.resolve_dims(file, {file: entry} if not entry.is_empty() else {}, px)
	animate_dialog.call("open_for_map", map_path, dims.x, dims.y, map_path.get_base_dir())
