class_name CampaignTab
extends HBoxContainer

## The Campaign tab: campaigns with their party, the chapter / encounter tree, and the selected encounter
## (CampaignEncounterView).

signal message(text: String, kind: StringName)
## Run the selected encounter: the launcher asks about the classic app's character edits, then calls start_selected().
signal run_requested(view: StringName)
## Characters were created or changed here.
signal characters_changed()
signal sheet_requested(character_id: String)
signal spells_requested(character_id: String)
## The selected campaign or encounter changed (the launcher's header follows selection_text()).
signal selection_changed()

const ICONS := {"unvisited": "○", "ready": "◉", "in_progress": "▶", "cleared": "✔", "skipped": "⤼"}
const STATUS_LABELS := {"unvisited": "Not prepared", "ready": "Ready", "in_progress": "In progress", "cleared": "Cleared",
	"skipped": "Skipped"}
const SETTING_CAMPAIGN := "campaign_last"
const SETTING_ENCOUNTER := "campaign_last_encounter"

## CampaignScanner.campaigns().
var campaigns: Array[Dictionary] = []
## CampaignScanner.scan() of the selected campaign; {} when none.
var campaign: Dictionary = {}
## The selected encounter (CampaignScanner.scan_encounter()); {} when none.
var encounter: Dictionary = {}
var selected_chapter := ""
## The characters (CharacterStore.list()) as last read.
var records: Array[Dictionary] = []

var campaign_option: OptionButton
var new_btn: Button
var ready_made_btn: Button
var settings_btn: Button
var meta_label: Label
## The running session, Start / End session and the 📒 Progress window.
var session_bar: CampaignSessionBar
var party: CampaignPartyPanel
var tree: Tree
var add_chapter_btn: Button
## The table's "on to the next encounter" (the AI DM's go_to_next_encounter): {dir, id, view (&"2d" | &"3d")}; the
## launcher runs it as soon as it opens (Launcher._run_pending), then it is cleared. Kept across the scene change.
static var pending_run: Dictionary = {}

var add_encounter_btn: Button
var add_scene_btn: Button
var import_btn: Button
var tree_buttons: HBoxContainer
var store_label: Label
var detail: CampaignEncounterView
var empty_panel: VBoxContainer
var empty_label: Label
var empty_new_btn: Button
var empty_ready_made_btn: Button
var empty_import_btn: Button

var _dialog: Window = null


func _init() -> void:
	add_theme_constant_override("separation", 14)
	_build_left()
	_build_right()


func _ready() -> void:
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree():
			reload())
	refresh()


func _build_left() -> void:
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(350, 0)
	left.add_theme_constant_override("separation", 6)
	add_child(left)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	left.add_child(row)
	campaign_option = OptionButton.new()
	campaign_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	campaign_option.clip_text = true
	campaign_option.fit_to_longest_item = false
	campaign_option.item_selected.connect(func(i: int) -> void:
		if i >= 0 and i < campaigns.size():
			select_campaign(str(campaigns[i]["dir"])))
	row.add_child(campaign_option)
	new_btn = _button(row, "＋ New…", "A new campaign: title, code, rules, advancement", open_new_campaign)
	ready_made_btn = _button(row, "📚", "Ready-made campaigns and one-shots on your library maps", open_ready_made)
	settings_btn = _button(row, "⚙", "Campaign settings: title, code, rules, advancement", open_settings)
	meta_label = Label.new()
	meta_label.theme_type_variation = &"LauncherFaint"
	meta_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	left.add_child(meta_label)
	session_bar = CampaignSessionBar.new()
	session_bar.show_dialog = _show_dialog
	session_bar.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	session_bar.changed.connect(reload)
	left.add_child(session_bar)
	party = CampaignPartyPanel.new()
	party.show_dialog = _show_dialog
	party.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	party.changed.connect(reload)
	party.characters_changed.connect(func() -> void: characters_changed.emit())
	party.sheet_requested.connect(func(id: String) -> void: sheet_requested.emit(id))
	party.spells_requested.connect(func(id: String) -> void: spells_requested.emit(id))
	left.add_child(party)
	tree = Tree.new()
	tree.columns = 2
	tree.hide_root = true
	tree.select_mode = Tree.SELECT_ROW
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.set_column_expand(0, true)
	tree.set_column_expand(1, false)
	tree.set_column_custom_minimum_width(1, 96)
	tree.item_selected.connect(_on_tree_selected)
	left.add_child(tree)
	tree_buttons = HBoxContainer.new()
	tree_buttons.add_theme_constant_override("separation", 6)
	left.add_child(tree_buttons)
	add_chapter_btn = _button(tree_buttons, "＋ Chapter", "A new chapter folder \"NN Title\"", open_add_chapter)
	add_encounter_btn = _button(tree_buttons, "＋ Encounter", "A new encounter in the selected chapter", open_add_encounter)
	add_scene_btn = _button(tree_buttons, "＋ Scene", "A scene without a battle map (travel, talk, roleplay) before the "
		+ "selected encounter, or at the end of the selected chapter", open_add_scene)
	import_btn = _button(tree_buttons, "📥 Import maps…", "Sort a folder of map images (a map pack, photos or scans of your books) into chapters and encounters", open_import)
	import_btn.theme_type_variation = &"LauncherAccent"
	store_label = Label.new()
	store_label.theme_type_variation = &"LauncherFaint"
	store_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	left.add_child(store_label)


func _build_right() -> void:
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(right)
	empty_panel = VBoxContainer.new()
	empty_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	empty_panel.alignment = BoxContainer.ALIGNMENT_CENTER
	empty_panel.add_theme_constant_override("separation", 12)
	right.add_child(empty_panel)
	empty_label = Label.new()
	empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	empty_label.theme_type_variation = &"LauncherDim"
	empty_panel.add_child(empty_label)
	var eb := HBoxContainer.new()
	eb.alignment = BoxContainer.ALIGNMENT_CENTER
	eb.add_theme_constant_override("separation", 10)
	empty_panel.add_child(eb)
	empty_new_btn = _button(eb, "🏰 New campaign…", "", open_new_campaign)
	empty_new_btn.theme_type_variation = &"LauncherAccent"
	empty_ready_made_btn = _button(eb, "📚 Ready-made…", "Ready-made campaigns and one-shots on your library maps", open_ready_made)
	empty_import_btn = _button(eb, "📥 Import maps…", "", open_import)
	detail = CampaignEncounterView.new()
	detail.show_dialog = _show_dialog
	detail.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	detail.changed.connect(reload)
	detail.run_requested.connect(func(view: StringName) -> void: run_requested.emit(view))
	detail.characters_changed.connect(func() -> void: characters_changed.emit())
	right.add_child(detail)


func _button(parent: Control, text: String, tip: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b


## Re-reads the campaigns and the characters; keeps the selection.
func refresh() -> void:
	records = CharacterStore.list()
	campaigns = CampaignScanner.campaigns()
	campaign_option.clear()
	for c in campaigns:
		campaign_option.add_item(("%s · %s" % [c["code"], c["title"]]) if str(c["code"]) != "" else str(c["title"]))
	var want := str(campaign.get("dir", Session.get_setting(SETTING_CAMPAIGN, "")))
	var dir := ""
	for c in campaigns:
		if c["dir"] == want:
			dir = c["dir"]
	if dir == "" and not campaigns.is_empty():
		dir = campaigns[0]["dir"]
	if dir == "":
		campaign = {}
		encounter = {}
		_fill_tree()
		party.show_party(campaign, records)
		_show_encounter()
		return
	select_campaign(dir)


func select_campaign(dir: String) -> void:
	detail.flush_notes()
	var keep := str(encounter.get("id", "")) if campaign.get("dir") == dir else str(Session.get_setting(SETTING_ENCOUNTER, ""))
	campaign = CampaignScanner.scan(dir)
	Session.set_setting(SETTING_CAMPAIGN, dir)
	for i in campaigns.size():
		if campaigns[i]["dir"] == dir:
			campaign_option.select(i)
	var p: Dictionary = campaign["progress"]
	encounter = CampaignScanner.find_encounter(campaign, keep)
	if encounter.is_empty():
		encounter = CampaignScanner.find_encounter(campaign, Coerce.to_str(p.get("current"), ""))
	if encounter.is_empty():
		for e in CampaignScanner.encounters(campaign):
			if e["status"] != "cleared" and e["status"] != "skipped":
				encounter = e
				break
	if encounter.is_empty() and not CampaignScanner.encounters(campaign).is_empty():
		encounter = CampaignScanner.encounters(campaign)[0]
	selected_chapter = str(encounter.get("chapter", ""))
	if selected_chapter == "" and not (campaign["chapters"] as Array).is_empty():
		selected_chapter = campaign["chapters"][0]["folder"]
	_fill_tree()
	party.show_party(campaign, records)
	_show_encounter()


func select_encounter(id: String) -> bool:
	var e := CampaignScanner.find_encounter(campaign, id)
	if e.is_empty():
		return false
	detail.flush_notes()
	encounter = e
	selected_chapter = str(e["chapter"])
	Session.set_setting(SETTING_ENCOUNTER, id)
	_select_tree_item(id)
	_show_encounter()
	return true


## Re-reads the campaign from disk (after a change) and shows the same encounter.
func reload() -> void:
	detail.flush_notes()
	if campaign.is_empty():
		refresh()
		return
	records = CharacterStore.list()
	var id := str(encounter.get("id", ""))
	campaign = CampaignScanner.scan(str(campaign["dir"]))
	encounter = CampaignScanner.find_encounter(campaign, id)
	_fill_tree()
	party.show_party(campaign, records)
	_show_encounter()


func _fill_tree() -> void:
	tree.clear()
	var root := tree.create_item()
	var dir := str(campaign.get("dir", ""))
	var meta := ""
	if not campaign.is_empty():
		var m: Dictionary = campaign["data"]
		var src: Variant = m.get("source")
		var kind := Coerce.to_str((src as Dictionary).get("kind"), "") if typeof(src) == TYPE_DICTIONARY else ""
		meta = "%s rules · %s · maps: %s%s" % [CharactersTab.ruleset_label(str(campaign["ruleset"])),
			"XP" if campaign["advancement"] == "xp" else "milestones",
			CampaignEditDialog.SOURCE_LABELS.get(kind, "your own"), "" if campaign["managed"] else " · no campaign.json yet"]
		if str(campaign["error"]) != "":
			meta = "⚠ " + str(campaign["error"])
	meta_label.text = meta
	meta_label.tooltip_text = dir
	for ch: Dictionary in campaign.get("chapters", []):
		var ci := tree.create_item(root)
		var encs: Array = ch["encounters"]
		var done := encs.filter(func(e: Dictionary) -> bool: return e["status"] == "cleared" or e["status"] == "skipped").size()
		ci.set_text(0, str(ch["folder"]) if CampaignStore.folder_title(str(ch["folder"])) == str(ch["title"]) \
			else "%s — %s" % [ch["folder"], ch["title"]])
		ci.set_custom_font_size(0, 15)
		ci.set_custom_color(0, LauncherStyle.GOLD_HOVER)
		ci.set_text(1, "%d / %d done" % [done, encs.size()] if not encs.is_empty() else "empty")
		ci.set_custom_color(1, LauncherStyle.TEXT_FAINT)
		ci.set_metadata(0, {"chapter": ch["folder"]})
		for e: Dictionary in encs:
			var it := tree.create_item(ci)
			var status := str(e["status"])
			var label := str(e["folder"])
			if CampaignStore.folder_title(label) != str(e["title"]):
				label = "%02d %s" % [maxi(0, CampaignStore.folder_number(label)), e["title"]] if CampaignStore.folder_number(label) >= 0 else str(e["title"])
			if CampaignStore.is_scene(e["data"]):
				label = "🎭 " + str(e["title"]) # a scene's place is its row: its folder number may not follow the order
			it.set_text(0, "%s  %s" % [ICONS.get(status, "○"), label])
			it.set_text(1, STATUS_LABELS.get(status, status))
			it.set_custom_color(1, status_color(status))
			it.set_custom_color(0, LauncherStyle.TEXT_DIM if status in ["cleared", "skipped"] else LauncherStyle.TEXT)
			it.set_tooltip_text(0, str(e["path"]))
			it.set_metadata(0, {"encounter": e["id"]})
	if not encounter.is_empty():
		_select_tree_item(str(encounter["id"]))
	var writable := CampaignStore.writable_error()
	store_label.text = ("⚠ " + writable) if writable != "" else "🔒 Private: campaigns/ is git-ignored and never shared"
	store_label.tooltip_text = CampaignStore.root_dir()
	store_label.add_theme_color_override("font_color", LauncherStyle.WARN if writable != "" else LauncherStyle.TEXT_FAINT)
	var has := not campaign.is_empty()
	for c: Control in [party, tree, tree_buttons, meta_label]:
		c.visible = has
	session_bar.show_campaign(dir)
	selection_changed.emit()
	settings_btn.disabled = not has
	add_chapter_btn.disabled = not has
	add_encounter_btn.disabled = not has or (campaign["chapters"] as Array).is_empty()
	add_scene_btn.disabled = add_encounter_btn.disabled
	import_btn.disabled = not has


static func status_color(status: String) -> Color:
	match status:
		"ready":
			return LauncherStyle.INFO
		"in_progress":
			return LauncherStyle.GOLD_HOVER
		"cleared":
			return LauncherStyle.SUCCESS
		"skipped":
			return LauncherStyle.TEXT_FAINT
	return LauncherStyle.TEXT_DIM


func _select_tree_item(id: String) -> void:
	var root := tree.get_root()
	if root == null:
		return
	for ci in root.get_children():
		for it in ci.get_children():
			if (it.get_metadata(0) as Dictionary).get("encounter") == id:
				it.select(0)
				tree.scroll_to_item(it)


func _on_tree_selected() -> void:
	var it := tree.get_selected()
	if it == null:
		return
	var meta: Dictionary = it.get_metadata(0)
	if meta.has("encounter"):
		if meta["encounter"] != encounter.get("id"):
			select_encounter(str(meta["encounter"]))
	elif meta.has("chapter"):
		selected_chapter = str(meta["chapter"])


func _show_encounter() -> void:
	selection_changed.emit()
	var has_campaign := not campaign.is_empty()
	var has := not encounter.is_empty()
	detail.visible = has
	empty_panel.visible = not has
	if has:
		detail.show_encounter(campaign, encounter, records)
		return
	detail.readiness = {}
	if not has_campaign:
		empty_label.text = ("No campaign yet.\n\nA campaign holds an adventure you own, chapter by chapter: each encounter has its map with "
			+ "its grid and walls, its starting monsters and your notes; the party's characters carry their HP, slots and levels "
			+ "from one encounter to the next.")
	else:
		empty_label.text = "%s has no encounters yet.\n\nImport a folder of map images (a map pack, photos or scans of your book), or add a chapter and an encounter." % campaign["title"]
	empty_new_btn.visible = not has_campaign
	empty_ready_made_btn.visible = not has_campaign
	empty_import_btn.visible = has_campaign


## "The Witchwood Road / The Fallen Oak · in progress" for the launcher's header.
func selection_text() -> String:
	if campaign.is_empty():
		return "No campaign yet — New… makes one"
	if encounter.is_empty():
		return str(campaign["title"])
	return "%s / %s · %s" % [campaign["title"], encounter["title"], str(STATUS_LABELS.get(encounter["status"], "")).to_lower()]


## The launcher shows this tab first when the last map opened was a campaign map.
func wants_focus() -> bool:
	return CampaignStore.is_enabled() and CampaignStore.is_campaign_path(str(Session.get_setting("last_map_path")))


## Opens the selected encounter in the Session (CampaignEncounterView.start_selected()).
func start_selected() -> Error:
	return detail.start_selected() if not encounter.is_empty() else ERR_UNCONFIGURED


## A paid AI map call runs here; leaving the launcher would drop it.
func ai_map_busy() -> bool:
	return detail != null and detail.stand_in != null and is_instance_valid(detail.stand_in) and detail.stand_in.is_busy()


func open_new_campaign() -> void:
	var d := CampaignEditDialog.new()
	d.theme = _theme()
	d.open_new()
	d.saved.connect(_on_campaign_saved.bind(true))
	_show_dialog(d)


## The ready-made campaigns (TemplatePickerDialog); the chosen one is installed and selected.
func open_ready_made() -> void:
	var d := TemplatePickerDialog.new()
	d.theme = _theme()
	d.install_requested.connect(install_ready_made)
	d.install_all_requested.connect(confirm_install_all)
	_show_dialog(d, false)
	d.open()
	d.popup_fit()


## [param with_characters]: the template's ready-made characters become the party (as many as [param party_size]).
func install_ready_made(template_id: String, ruleset: String, party_size: int = 0, with_characters: bool = false,
		language: String = "") -> void:
	var res := TemplateInstaller.install(template_id, {"ruleset": ruleset, "party_size": party_size,
		"characters": with_characters, "language": language})
	if not res["ok"]:
		message.emit("Not installed: " + str(res["error"]), &"error")
		if str(res["dir"]) == "":
			return
	var warnings: PackedStringArray = res["warnings"]
	var made: PackedStringArray = res["characters"]
	if res["ok"]:
		message.emit("%s installed: %d encounters ready%s%s" % [str(res["dir"]).get_file(), (res["encounters"] as Array).size(),
			", %d characters in its party" % made.size() if not made.is_empty() else "",
			" · " + "; ".join(warnings) if not warnings.is_empty() else ""], &"warning" if not warnings.is_empty() else &"success")
	campaign = {"dir": res["dir"]}
	refresh()
	if not made.is_empty():
		characters_changed.emit()


## One question for every ready-made campaign not installed yet, then install_all().
func confirm_install_all(ruleset: String, party_size: int, with_characters: bool) -> ConfirmDialog:
	var ids := ready_made_left()
	if ids.is_empty():
		message.emit("Every ready-made campaign is installed already", &"info")
		return null
	var titles := PackedStringArray()
	for id in ids:
		titles.append(str(CampaignTemplate.load_template(id)["data"].get("title", id)))
	var d := ConfirmDialog.new()
	d.title = "Install all ready-made campaigns"
	d.dialog_text = "Install %d ready-made campaigns with the %s rules for %d characters%s?\n\n%s" % [ids.size(),
		CharactersTab.ruleset_label(ruleset), party_size, ", each with its ready-made characters" if with_characters else "",
		"\n".join(Array(titles).map(func(x: String) -> String: return "• " + x))]
	d.ok_button_text = "Install %d" % ids.size()
	d.answered.connect(func(ok: bool) -> void:
		if ok:
			install_all(ids, ruleset, party_size, with_characters))
	_show_dialog(d)
	return d


## Ids of the templates no campaign was installed from yet.
func ready_made_left() -> PackedStringArray:
	var done := TemplateInstaller.installed()
	var out := PackedStringArray()
	for t in CampaignTemplate.list():
		if not done.has(t["id"]) and str(t["error"]) == "":
			out.append(str(t["id"]))
	return out


## Installs [param ids] one after the other (party size within each template's range); selects the first.
func install_all(ids: PackedStringArray, ruleset: String, party_size: int, with_characters: bool) -> Dictionary:
	var done := PackedStringArray()
	var failed := PackedStringArray()
	var warnings := 0
	var characters := 0
	var first := ""
	for id in ids:
		var t: Dictionary = CampaignTemplate.load_template(id)["data"]
		var sizes := CampaignTemplate.party_range(t)
		var sets := CampaignTemplate.rulesets(t)
		var res := TemplateInstaller.install(id, {"ruleset": ruleset if ruleset in sets else sets[0],
			"party_size": clampi(party_size, sizes.x, sizes.y), "characters": with_characters})
		if not res["ok"]:
			failed.append("%s (%s)" % [str(t.get("title", id)), res["error"]])
			continue
		done.append(str(res["dir"]).get_file())
		warnings += (res["warnings"] as PackedStringArray).size()
		characters += (res["characters"] as PackedStringArray).size()
		if first == "":
			first = str(res["dir"])
	message.emit("%d ready-made campaign%s installed%s%s%s" % [done.size(), "" if done.size() == 1 else "s",
		", %d characters" % characters if characters > 0 else "",
		" (%d warnings: see each campaign's checklist)" % warnings if warnings > 0 else "",
		" · not installed: " + "; ".join(failed) if not failed.is_empty() else ""],
		&"error" if not failed.is_empty() else (&"warning" if warnings > 0 else &"success"))
	if first != "":
		campaign = {"dir": first}
	refresh()
	if characters > 0:
		characters_changed.emit()
	return {"installed": done, "failed": failed, "warnings": warnings, "characters": characters}


func open_settings() -> void:
	if campaign.is_empty():
		return
	var d := CampaignEditDialog.new()
	d.theme = _theme()
	d.open_for(campaign["data"])
	d.saved.connect(_on_campaign_saved.bind(false))
	_show_dialog(d)


func _on_campaign_saved(fields: Dictionary, is_new: bool) -> void:
	var values := {"title": fields["title"], "code": fields["code"], "ruleset": fields["ruleset"],
		"advancement": fields["advancement"]}
	if is_new:
		values["source"] = {"kind": fields["source_kind"], "product": ""}
		var dir := CampaignStore.create_campaign(values)
		if dir == "":
			message.emit("Campaign not created: " + CampaignStore.last_error, &"error")
			return
		message.emit("%s created in %s" % [fields["title"], dir], &"success")
		campaign = {"dir": dir}
		refresh()
		return
	var old_rules := str(campaign["ruleset"])
	var err := CampaignStore.modify_campaign(str(campaign["dir"]), func(m: Dictionary) -> Dictionary:
		for k: String in values:
			m[k] = values[k]
		var src: Dictionary = m["source"] if typeof(m.get("source")) == TYPE_DICTIONARY else {}
		src["kind"] = fields["source_kind"]
		m["source"] = src
		return m)
	if err != OK:
		message.emit("Campaign not saved: " + CampaignStore.last_error, &"error")
		return
	refresh()
	if old_rules != str(fields["ruleset"]):
		party.offer_rules_switch(str(fields["ruleset"]))


func open_add_chapter() -> void:
	if campaign.is_empty():
		return
	_prompt("New chapter", "Chapter title", "The Ridge Road", func(text: String) -> void:
		var folder := CampaignStore.add_chapter(str(campaign["dir"]), text)
		if folder == "":
			message.emit("Chapter not added: " + CampaignStore.last_error, &"error")
			return
		selected_chapter = folder
		message.emit("Chapter %s added" % folder, &"success")
		reload())


func open_add_encounter() -> void:
	if campaign.is_empty() or (campaign["chapters"] as Array).is_empty():
		return
	var chapter := selected_chapter if selected_chapter != "" else str(campaign["chapters"][0]["folder"])
	_prompt("New encounter in %s" % chapter, "Encounter title", "Goblin Ambush", func(text: String) -> void:
		var enc_dir := CampaignStore.add_encounter(str(campaign["dir"]), chapter, text)
		if enc_dir == "":
			message.emit("Encounter not added: " + CampaignStore.last_error, &"error")
			return
		message.emit("%s added: put a map image into %s, or import maps" % [enc_dir.get_file(), enc_dir], &"success")
		campaign = CampaignScanner.scan(str(campaign["dir"]))
		select_encounter(CampaignStore.encounter_id(chapter, enc_dir.get_file()))
		_fill_tree())


## ＋ Scene: before the selected encounter (in its chapter), else at the end of the selected chapter.
func open_add_scene() -> void:
	if campaign.is_empty() or (campaign["chapters"] as Array).is_empty():
		return
	var chapter := selected_chapter if selected_chapter != "" else str(campaign["chapters"][0]["folder"])
	var before := ""
	if not encounter.is_empty() and str(encounter["chapter"]) == chapter:
		before = str(encounter["folder"])
	var where := ("before " + str(encounter["title"])) if before != "" else "at the end of " + chapter
	_prompt("New scene %s" % where, "Scene title (the road, the tavern, meeting the patron…)", "The road to town", func(text: String) -> void:
		var enc_dir := CampaignStore.add_scene(str(campaign["dir"]), chapter, text, before)
		if enc_dir == "":
			message.emit("Scene not added: " + CampaignStore.last_error, &"error")
			return
		message.emit("Scene %s added: write its read-aloud and notes; ▶ Run scene plays it with the AI DM" % enc_dir.get_file(), &"success")
		campaign = CampaignScanner.scan(str(campaign["dir"]))
		select_encounter(CampaignStore.encounter_id(chapter, enc_dir.get_file()))
		_fill_tree())


func _prompt(title: String, label: String, placeholder: String, on_ok: Callable) -> void:
	var d := ConfirmationDialog.new()
	d.title = title
	var box := VBoxContainer.new()
	d.add_child(box)
	var l := Label.new()
	l.text = label
	box.add_child(l)
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.custom_minimum_size = Vector2(380, 0)
	box.add_child(edit)
	d.register_text_enter(edit)
	d.confirmed.connect(func() -> void:
		if edit.text.strip_edges() != "":
			on_ok.call(edit.text.strip_edges()))
	_show_dialog(d)
	edit.grab_focus.call_deferred()


## A folder picker, then the import review (CampaignImportDialog).
func open_import() -> void:
	if campaign.is_empty():
		open_new_campaign()
		return
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.title = "Folder of map images to import into %s" % campaign["title"]
	fd.use_native_dialog = false
	fd.dir_selected.connect(open_import_from)
	_show_dialog(fd, false)
	fd.popup_centered_ratio(0.7)


func open_import_from(src_dir: String) -> CampaignImportDialog:
	var d := CampaignImportDialog.new()
	d.theme = _theme()
	d.import_requested.connect(_on_import)
	_show_dialog(d, false)
	var err := d.open_for(campaign, src_dir, selected_chapter)
	if err == "" and d.groups.is_empty():
		err = "no map images in it"
	if err != "":
		d.queue_free()
		message.emit("Cannot import %s: %s" % [src_dir, err], &"error")
		return null
	d.popup_fit()
	return d


func _on_import(groups: Array, options: Dictionary) -> void:
	var res := CampaignImport.run(str(campaign["dir"]), groups, options)
	if not res["ok"]:
		message.emit("Import stopped: " + str(res["error"]), &"error")
	var made: Array = res["encounters"]
	if not made.is_empty():
		message.emit("%d encounter%s imported (%d image%s), %d new chapter%s" % [made.size(), "" if made.size() == 1 else "s",
			int(res["maps"]), "" if int(res["maps"]) == 1 else "s", int(res["chapters_added"]),
			"" if int(res["chapters_added"]) == 1 else "s"], &"success")
		campaign = CampaignScanner.scan(str(campaign["dir"]))
		var first := str(made[0])
		select_encounter(CampaignStore.encounter_id(first.get_base_dir().get_file(), first.get_file()))
		_fill_tree()
		party.show_party(campaign, records)


## The open dialog (one at a time).
func current_dialog() -> Window:
	return _dialog if _dialog != null and is_instance_valid(_dialog) else null


func _show_dialog(d: Window, popup: bool = true) -> void:
	if current_dialog() != null and current_dialog() != d:
		_dialog.queue_free()
	if d.theme == null:
		d.theme = _theme()
	if d.get_parent() == null:
		add_child(d)
	_dialog = d
	if d is AcceptDialog:
		(d as AcceptDialog).visibility_changed.connect(func() -> void:
			if not d.visible and is_instance_valid(d) and not d.is_queued_for_deletion():
				d.queue_free())
	if popup:
		d.popup_centered()


func _theme() -> Theme:
	var n: Node = self
	while n != null:
		if n is Control and (n as Control).theme != null:
			return (n as Control).theme
		n = n.get_parent()
	return null
