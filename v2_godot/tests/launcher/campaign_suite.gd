extends RefCounted

## Checks for tests/launcher/test_campaign_ui.gd (loaded at runtime: the launcher uses the Session autoload). Everything
## runs on user://test_sandbox/campaign_ui.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const CROWFOOT := "01 Goblin Trails/02 Crowfoot Hideout"
const PEBBLEFORD := "02 Pebbleford/01 Pebbleford"

var t # the test script (assertions.gd)
var S: Node
var base := ""
var launcher: LauncherUI = null
var mira_id := ""
var bran_id := ""


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	base = Fixture.build(t, "campaign_ui", false)
	ConfigManager.base_dir_override = base
	RecoveryStore.base_dir = base.path_join("recovery")
	S.load_settings(base.path_join("settings.cfg"))
	CampaignRun.current = {}
	await _test_empty()
	await _test_new_campaign()
	await _test_import()
	await _test_party()
	await _test_prepare_keep_reset()
	await _test_grid_dialog()
	await _test_notes_and_title()
	await _test_recovery()
	await _test_guard()
	await _test_run_and_end()
	await _test_scene_run()
	_close()
	CampaignRun.current = {}
	S.end_encounter()
	ConfigManager.base_dir_override = ""


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _wait(seconds: float) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < seconds * 1000.0:
		await t.process_frame


func _open() -> LauncherUI:
	_close()
	launcher = load("res://scenes/launcher.tscn").instantiate()
	t.root.add_child(launcher)
	return launcher


func _close() -> void:
	if launcher != null and is_instance_valid(launcher):
		t.root.remove_child(launcher)
		launcher.free()
	launcher = null


func _json(path: String) -> Dictionary:
	var p := JsonCodec.parse(t.read_text(path))
	return p["data"] if p["ok"] and typeof(p["data"]) == TYPE_DICTIONARY else {}


func _dir() -> String:
	return base.path_join("campaigns/Witchwood Road")


func _ok(d: Window) -> void:
	(d as AcceptDialog).get_ok_button().pressed.emit()


func _map_png(path: String, w: int, h: int, cell: float, seed_: int = 3) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	for by in range(0, h, 8):
		for bx in range(0, w, 8):
			var v := rng.randf_range(0.45, 0.7)
			img.fill_rect(Rect2i(bx, by, 8, 8), Color(v * 0.95, v, v * 0.8))
	for i in 6:
		img.fill_rect(Rect2i(rng.randi_range(0, w - 90), rng.randi_range(0, h - 90), rng.randi_range(30, 90),
			rng.randi_range(30, 90)), Color(0.25, 0.2, 0.15))
	if cell > 0.0:
		var x := 0.0
		while x < w:
			img.fill_rect(Rect2i(roundi(x), 0, 1, h), Color(0.08, 0.08, 0.08))
			x += cell
		var y := 0.0
		while y < h:
			img.fill_rect(Rect2i(0, roundi(y), w, 1), Color(0.08, 0.08, 0.08))
			y += cell
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	img.save_jpg(path, 0.92)


func _test_empty() -> void:
	t.section("campaign tab: no campaign yet")
	var l := _open()
	await _frames(2)
	var tab := l.campaign_tab
	t.check(l.tab_container.get_tab_count() == 6 and l.tab_container.get_tab_title(5) == "🏰 Campaign" and tab.get_index() == 5,
		"the launcher's sixth tab is the Campaign tab")
	t.check(tab.campaigns.is_empty() and tab.empty_panel.visible and not tab.detail.visible and tab.empty_new_btn.visible
		and not tab.tree.visible, "no campaign: the welcome text and New campaign…")
	l.tab_container.current_tab = 5
	await _frames(2)
	t.check(not l.launch_btn.visible and not l.launch_3d_btn.visible and not l.fresh_btn.visible,
		"on the Campaign tab the map library's launch buttons are hidden (the tab has its own Run)")
	t.check(l.selection_label.text.contains("No campaign") and l.status_label.text == l.CAMPAIGN_TIP, "the header and the tip follow the tab")
	l.tab_container.current_tab = 0
	await _frames(1)
	t.check(l.launch_btn.visible and l.status_label.text == l.DEFAULT_TIP, "back on the Maps tab they return")


func _test_new_campaign() -> void:
	t.section("campaign tab: a new campaign, a chapter and an encounter")
	var tab := launcher.campaign_tab
	tab.open_new_campaign()
	await _frames(2)
	var d := tab.current_dialog() as CampaignEditDialog
	t.check(d != null and d.visible and d.is_new, "New… opens the campaign dialog")
	d.title_edit.text = "Witchwood Road"
	d.code_edit.text = "ww r"
	CampaignEditDialog._select(d.ruleset_option, "srd-5.1")
	CampaignEditDialog._select(d.advancement_option, "xp")
	_ok(d)
	await _frames(2)
	var m := _json(_dir().path_join("campaign.json"))
	t.check(m.get("title") == "Witchwood Road" and m.get("code") == "WWR" and m.get("ruleset") == "srd-5.1" and m.get("advancement") == "xp",
		"campaign.json: title, code (letters, upper case), 2014 rules, XP")
	t.check(tab.campaign.get("dir") == _dir() and tab.empty_panel.visible and tab.empty_import_btn.visible and tab.tree.visible,
		"the tab shows it: no encounters yet, Import maps… offered")
	tab.open_add_chapter()
	await _frames(2)
	var p := tab.current_dialog() as ConfirmationDialog
	var edit: LineEdit = p.find_children("", "LineEdit", true, false)[0]
	edit.text = "Goblin Trails"
	_ok(p)
	await _frames(2)
	t.check(DirAccess.dir_exists_absolute(_dir().path_join("01 Goblin Trails")) and tab.tree.get_root().get_child_count() == 1,
		"+ Chapter: the folder \"01 Goblin Trails\" and its tree row")
	tab.open_add_encounter()
	await _frames(2)
	p = tab.current_dialog() as ConfirmationDialog
	edit = p.find_children("", "LineEdit", true, false)[0]
	edit.text = "Goblin Ambush"
	_ok(p)
	await _frames(2)
	t.check(tab.encounter.get("title") == "Goblin Ambush" and tab.detail.visible and tab.detail.run_btn.disabled
		and _item_state(tab, "map") == "todo" and tab.detail.ready_label.text.contains("to do"),
		"+ Encounter: selected, no map yet (Run disabled, the checklist says what is missing)")
	tab.detail.open_library_maps()
	await _frames(2)
	var pick := tab.current_dialog() as LibraryMapDialog
	t.check(pick != null and pick.visible and pick.list.item_count == 1 and pick.list.get_item_text(0) == "Forest / Witchs Herbgarden - 32x22",
		"＋ Map ▾ → a library map: the library's maps are listed")
	pick.search.text = "nothing like it"
	pick.search.text_changed.emit(pick.search.text)
	t.check(pick.list.item_count == 0, "…searchable")
	pick.search.text = "herb"
	pick.search.text_changed.emit(pick.search.text)
	pick.list.select(0)
	pick.list.item_selected.emit(0)
	_ok(pick)
	await _frames(2)
	var ambush := str(tab.encounter["path"])
	t.check(tab.encounter["map_file"] == "WWR 1.1 Goblin Ambush.jpg" and FileAccess.file_exists(ambush.path_join("WWR 1.1 Goblin Ambush.jpg"))
		and not tab.detail.run_btn.disabled and _item_state(tab, "map") == "ok", "the copy is the encounter's map: Run is possible")
	var src: Dictionary = _json(ambush.path_join("encounter.json"))["map_source"]
	t.check(src == {"kind": "library", "file": "Forest/Witchs Herbgarden - 32x22.jpg"} and
		FileAccess.file_exists(base.path_join("map_library/Forest/Witchs Herbgarden - 32x22.jpg")), "noted as a library stand-in; the library keeps its map")
	tab.detail.open_end()
	await _frames(2)
	var skip := tab.current_dialog() as EndEncounterDialog
	t.check(skip != null and skip.visible and not skip.award_check.visible and skip.summary_edit.text == "",
		"End on an encounter never run: nothing logged, no party to award yet")
	skip.set_status("skipped")
	_ok(skip)
	await _frames(1)
	t.check(tab.encounter["status"] == "skipped" and tab.detail.end_btn.disabled
		and _json(_dir().path_join("progress.json"))["encounters"]["01 Goblin Trails/01 Goblin Ambush"]["status"] == "skipped",
		"…it can be marked skipped")


func _item_state(tab: CampaignTab, key: String) -> String:
	for i: Dictionary in tab.detail.readiness.get("items", []):
		if i["key"] == key:
			return i["state"]
	return ""


func _item_text(tab: CampaignTab, key: String) -> String:
	for i: Dictionary in tab.detail.readiness.get("items", []):
		if i["key"] == key:
			return i["text"]
	return ""


func _test_import() -> void:
	t.section("campaign tab: importing a folder of maps")
	var tab := launcher.campaign_tab
	var src: String = t.sandbox_abs("campaign_pack")
	_map_png(src.path_join("Map 1.2 - Crowfoot Hideout (Gridded).jpg"), 640, 448, 32.0)
	_map_png(src.path_join("Map 1.2 - Crowfoot Hideout.jpg"), 640, 448, 0.0)
	_map_png(src.path_join("Chapter 2 - Pebbleford/Map 2.1 - Pebbleford.jpg"), 600, 400, 0.0, 9)
	var d := tab.open_import_from(src)
	t.check(d != null and d.visible and d.groups.size() == 2, "the review lists 2 encounters")
	for i in 300:
		await t.process_frame
		if not d.is_analysing():
			break
	t.check(not d.is_analysing() and not d.get_ok_button().disabled, "the grids are analysed, Import is enabled")
	t.check(d._items[0].get_text(CampaignImportDialog.Col.GRID).begins_with("20 × 14 · detected"),
		"the gridded twin gives the printed grid: %s" % d._items[0].get_text(CampaignImportDialog.Col.GRID))
	var picked := d.chosen_groups()
	t.check(picked[0].get("chapter_folder") == "01 Goblin Trails" and not picked[0].has("chapter_title")
		and picked[1].get("chapter_title") == "Pebbleford" and not picked[1].has("chapter_folder"),
		"\"Map 1.2\" joins the existing chapter 1, the Pebbleford folder is a new chapter")
	var labels := d.chapters.map(func(c: Dictionary) -> String: return str(c["label"]))
	t.check(labels == ["01 Goblin Trails", "Pebbleford (new)"] and d.chapter_shown(0) == "01 Goblin Trails" and d.chapter_shown(1) == "Pebbleford (new)",
		"the Chapter cells show their chapters, the new one as \"Pebbleford (new)\" (%s)" % ", ".join(labels))
	var shown_ok := true
	for j in labels.size():
		d._items[0].set_range(CampaignImportDialog.Col.CHAPTER, j)
		shown_ok = shown_ok and d.chapter_shown(0) == labels[j] and not str(labels[j]).contains(":")
	t.check(shown_ok and d.chosen_groups()[0].get("chapter_title") == "Pebbleford", "each option picked shows its own label; a row moved to the new chapter imports there")
	d._items[0].set_range(CampaignImportDialog.Col.CHAPTER, 0)
	d.set_grid_text(1, "30x20")
	for i in 300:
		await t.process_frame
		if not d.is_analysing():
			break
	t.check(d._items[1].get_text(CampaignImportDialog.Col.GRID) == "30 × 20 · yours", "a typed 30x20 is the DM's grid")
	t.check(d.ok_button_text == "Import 2 encounters" and d.summary_label.text.begins_with("3 images → 2 encounters in 2 chapters"),
		"summary: %s" % d.summary_label.text)
	_ok(d)
	await _frames(2)
	t.check(tab.encounter.get("id") == CROWFOOT and (tab.encounter["maps"] as PackedStringArray).size() == 2
		and tab.encounter["map_file"] == "WWR 1.2 Crowfoot Hideout.jpg", "imported: the first new encounter is selected with its map and variant")
	t.check(_item_state(tab, "grid") == "ok" and _item_text(tab, "grid").contains("20 × 14") and _item_text(tab, "grid").contains("detected"),
		"its grid is the detected one, saved")
	var adv := _json(base.path_join("campaigns/config.json"))
	t.check(adv["maps"]["WWR 2.1 Pebbleford.jpg"]["w"] == 30 and adv["maps"]["WWR 2.1 Pebbleford.jpg"]["scan_data"]["v2_grid"]["source"] == "dm",
		"Pebbleford keeps the typed 30 × 20 as the DM's grid")
	t.check(tab.tree.get_root().get_child_count() == 2 and tab.detail.preview.calibration.get("cols") == 20, "the tree has both chapters; the preview draws the grid")
	for i in 120:
		await t.process_frame
		if tab.detail.preview.texture != null:
			break
	t.check(tab.detail.preview.texture != null, "the map preview loads off the main thread")
	var pack: String = t.sandbox_abs("campaign_pack_folders")
	for sub in ["Gridded", "Gridless"]:
		_map_png(pack.path_join(sub).path_join("Wave Hollow Cave.jpg"), 640, 448, 32.0 if sub == "Gridded" else 0.0)
	var d2 := tab.open_import_from(pack)
	t.check(d2 != null and d2.groups.size() == 1 and str(d2.groups[0]["main"]).contains("/Gridless/") and d2.chapter_shown(0) == "01 Goblin Trails",
		"a pack's Gridded/ and Gridless/ folders: one row, the gridless map with its gridded twin, in the selected chapter")
	d2.hide()
	await _frames(2)


func _test_party() -> void:
	t.section("campaign tab: the party and the campaign's rules")
	var tab := launcher.campaign_tab
	var mira := CharacterStore.create({"name": "Mira", "sprite": "Elf_Cleric2.png", "ruleset": "srd-5.2.1",
		"classes": [{"id": "cleric", "level": 3}], "overrides": {"ac": 16, "hp_max": 21, "speed": null, "hp_bonus_per_level": 0}})
	var bran := CharacterStore.create({"name": "Bran", "sprite": "Human_Fighter.png", "ruleset": "srd-5.1",
		"classes": [{"id": "fighter", "level": 3}], "overrides": {"ac": 17, "hp_max": 28, "speed": null, "hp_bonus_per_level": 0}})
	mira_id = str(mira["id"])
	bran_id = str(bran["id"])
	tab.refresh()
	tab.party.fill_menu()
	var pm := tab.party.add_menu.get_popup()
	t.check(pm.item_count == 4 and pm.get_item_text(3).begins_with("✨ New character (2014"), "＋ Add lists both characters and a new one with the campaign's rules")
	tab.party.add_to_party(bran_id)
	await _frames(1)
	t.check(tab.campaign["party"] == PackedStringArray([bran_id]) and tab.party.box.get_child_count() == 1, "Bran (2014 rules) joins at once")
	tab.party.add_to_party(mira_id)
	await _frames(2)
	var ask := tab.current_dialog() as ConfirmationDialog
	t.check(ask != null and ask.dialog_text.contains("2024") and ask.dialog_text.contains("2014"), "Mira plays 2024: switch to the campaign's rules?")
	_ok(ask)
	await _frames(2)
	t.check(CharacterStore.load_record(mira_id)["data"]["ruleset"] == "srd-5.1" and ConfigManager.list_backups(CharacterStore.path_for(mira_id)).size() == 1
		and tab.campaign["party"] == PackedStringArray([bran_id, mira_id]), "switched (character.json backed up first) and added")
	t.check(_item_state(tab, "party") == "ok" and _item_text(tab, "party") == "2: Bran, Mira", "readiness: the party")
	tab.party.remove_from_party(bran_id)
	t.check(tab.campaign["party"] == PackedStringArray([mira_id]), "Remove from the party")
	tab.party.add_to_party(bran_id)
	tab.open_settings()
	await _frames(2)
	var s := tab.current_dialog() as CampaignEditDialog
	t.check(s != null and not s.is_new and s.title_edit.text == "Witchwood Road", "⚙ opens the campaign's settings")
	CampaignEditDialog._select(s.ruleset_option, "srd-5.2.1")
	_ok(s)
	await _frames(2)
	var again := tab.current_dialog() as ConfirmationDialog
	t.check(_json(_dir().path_join("campaign.json"))["ruleset"] == "srd-5.2.1" and again != null and again.dialog_text.contains("Bran"),
		"the campaign now plays 2024: switching the party is offered")
	_ok(again)
	await _frames(1)
	t.check(CharacterStore.load_record(bran_id)["data"]["ruleset"] == "srd-5.2.1" and CharacterStore.load_record(mira_id)["data"]["ruleset"] == "srd-5.2.1",
		"both characters follow (their level-ups use the campaign's rules)")


func _test_prepare_keep_reset() -> void:
	t.section("campaign tab: Prepare, Keep setup, Reset")
	var tab := launcher.campaign_tab
	tab.select_encounter(CROWFOOT)
	var enc_dir := str(tab.encounter["path"])
	CampaignStore.update_encounter(enc_dir, {"creatures": [{"token": "Goblin.png", "name": "Goblin", "count": 2, "hp": 7, "ac": 15,
		"positions": [[4, 4], [5, 4]], "hidden": true}], "xp": 100})
	tab.reload()
	t.check(_item_state(tab, "creatures") == "todo" and not tab.detail.ready_label.text.begins_with("✔"), "starting creatures not placed: to do")
	tab.detail.prepare()
	await _frames(1)
	var cfg := _json(enc_dir.path_join("config.json"))
	t.check((cfg["creatures"] as Array).size() == 2 and cfg["creatures"][0]["is_visible"] == false and tab.encounter["status"] == "ready"
		and tab.detail.readiness["ready"] and tab.detail.ready_label.text == "Can run · 1 warning",
		"🛠 Prepare: 2 hidden goblins placed, the encounter is ready; the headline counts the warning (no walls)")
	t.check(tab.detail.markers.creatures.size() == 2 and tab.detail.markers.creatures[0]["is_visible"] == false, "the preview marks them (hollow: hidden)")
	var st := ConfigManager.load_encounter(enc_dir, str(tab.encounter["map_file"]))
	st.move_creature(st.creatures[1].id, Vector2i(9, 9))
	ConfigManager.save_encounter(st)
	tab.reload()
	tab.detail.keep_setup()
	t.check(_json(enc_dir.path_join("encounter.json"))["creatures"][0]["positions"] == [[4, 4], [9, 9]], "📌 Keep setup: the places as they stand")
	tab.detail.confirm_reset()
	await _frames(2)
	var d := tab.current_dialog() as ConfirmationDialog
	t.check(d != null and d.dialog_text.contains("backed up"), "Reset… asks first")
	_ok(d)
	await _frames(1)
	t.check(ConfigManager.list_backups(enc_dir.path_join("config.json")).size() >= 1 and tab.encounter["status"] == "ready", "reset with a backup; still ready")


func _test_grid_dialog() -> void:
	t.section("campaign tab: the grid dialog")
	var tab := launcher.campaign_tab
	tab.select_encounter(PEBBLEFORD)
	tab.detail.open_grid()
	var d := tab.current_dialog() as CampaignGridDialog
	for i in 120:
		await t.process_frame
		if d != null and d.panel.preview.texture != null:
			break
	t.check(d != null and d.visible and d.panel.calibration.get("source") == "dm" and bool(d.panel.calibration.get("saved", false))
		and d.panel.get_dims() == Vector2i(30, 20), "📐 Grid…: the saved 30 × 20 in the Maps tab's panel")
	t.check(d.size.y <= int(t.root.get_visible_rect().size.y), "the dialog fits the window")
	d.panel.set_dims(Vector2i(32, 21), true)
	await _wait(0.8)
	var entry := ConfigManager.get_map_entry(CampaignStore.root_dir(), "WWR 2.1 Pebbleford.jpg")
	t.check(entry["w"] == 32 and entry["h"] == 21 and entry["scan_data"]["v2_grid"]["cols"] == 32, "Cols/Rows typed there are saved to campaigns/config.json")
	t.check(_item_text(tab, "grid").begins_with("32 × 21"), "the checklist follows")
	d.hide()
	await _frames(1)


func _test_notes_and_title() -> void:
	t.section("campaign tab: notes and title")
	var tab := launcher.campaign_tab
	tab.select_encounter(CROWFOOT)
	tab.detail.notes_edit.text = "Kessk waits in the cave."
	tab.detail.notes_edit.text_changed.emit()
	await _wait(1.1)
	t.check(_json(str(tab.encounter["path"]).path_join("encounter.json"))["notes"] == "Kessk waits in the cave.", "notes are saved as you type")
	tab.detail.title_edit.text = "Crowfoot Hideout (cave)"
	tab.detail.title_edit.text_submitted.emit(tab.detail.title_edit.text)
	await _frames(1)
	t.check(_json(str(tab.encounter["path"]).path_join("encounter.json"))["title"] == "Crowfoot Hideout (cave)"
		and tab.tree.get_selected().get_text(0).contains("Crowfoot Hideout (cave)"), "the title too; the folder keeps its name")
	var enc_json := str(tab.encounter["path"]).path_join("encounter.json")
	_type_notes(tab, "Typed just before Prepare")
	await _wait(0.2)
	tab.detail.prepare()
	t.check(_json(enc_json)["notes"] == "Typed just before Prepare" and tab.detail.notes_edit.text == "Typed just before Prepare",
		"notes typed a moment before 🛠 Prepare are saved first")
	_type_notes(tab, "Typed just before End")
	await _wait(0.2)
	tab.detail.open_end()
	await _frames(2)
	var end := tab.current_dialog() as EndEncounterDialog
	t.check(end != null and end.notes_edit.text == "Typed just before End" and _json(enc_json)["notes"] == "Typed just before End",
		"…and before 🏁 End encounter…, whose dialog shows them")
	end.hide()
	await _frames(1)
	var beta := CampaignStore.create_campaign({"title": "Beta"})
	tab.refresh()
	tab.select_encounter(CROWFOOT)
	_type_notes(tab, "Typed just before another campaign")
	await _wait(0.2)
	for i in tab.campaigns.size():
		if tab.campaigns[i]["dir"] == beta:
			tab.campaign_option.item_selected.emit(i)
	t.check(tab.campaign.get("dir") == beta and _json(enc_json)["notes"] == "Typed just before another campaign",
		"…and before another campaign is picked")
	tab.select_campaign(_dir())
	tab.select_encounter(CROWFOOT)
	t.check(tab.detail.notes_edit.text == "Typed just before another campaign", "back: the note is there")


func _type_notes(tab: CampaignTab, text: String) -> void:
	tab.detail.notes_edit.text = text
	tab.detail.notes_edit.text_changed.emit()


func _test_recovery() -> void:
	t.section("campaign tab: an emergency copy of a campaign encounter is offered for restore")
	var tab := launcher.campaign_tab
	launcher.tab_container.current_tab = tab.get_index()
	tab.select_encounter(PEBBLEFORD)
	await _frames(1)
	var folder := str(tab.encounter["path"])
	t.check(tab.encounter["status"] == "unvisited" and int(tab.detail.readiness["todo"]) == 0 and tab.detail.status_label.text.contains("Never run")
		and tab.detail.ready_label.text.begins_with("Can run"), "never run, nothing to do: the badge says \"Never run\", not \"Not prepared\"")
	t.check(not launcher.restore_btn.visible, "no emergency copy: no Restore button")
	var kept := CreatureState.create("Kept Goblin", 7, 15).to_dict()
	var rec := RecoveryStore.write(folder, {"creatures": [kept]}, {"map_path": folder.path_join(str(tab.encounter["map_file"])), "error": "disk full"})
	tab.reload()
	t.check(rec != "" and launcher.restore_btn.visible and _item_state(tab, "recovery") == "warn",
		"a save that failed at the table: the launcher's Restore unsaved changes… and the checklist point at it")
	launcher._restore_recovery(rec, folder)
	var names := (_json(folder.path_join("config.json")).get("creatures", []) as Array).map(func(c: Dictionary) -> String: return str(c["name"]))
	t.check(names == ["Kept Goblin"] and not FileAccess.file_exists(rec) and not launcher.restore_btn.visible
		and _item_state(tab, "recovery") == "" and int(tab.detail.readiness["placed"]) == 1,
		"restored into the encounter's config.json, the copy removed, the tab re-read")


func _test_guard() -> void:
	t.section("campaign tab: Run refuses a checkout that does not ignore campaigns/")
	var tab := launcher.campaign_tab
	tab.select_encounter(CROWFOOT)
	var enc_dir := str(tab.encounter["path"])
	DirAccess.make_dir_recursive_absolute(base.path_join(".git"))
	t.write_text(base.path_join(".gitignore"), "__pycache__/\n_characters/\n")
	tab.reload()
	var before := {}
	for f in [enc_dir.path_join("config.json"), base.path_join("campaigns/config.json"), _dir().path_join("progress.json")]:
		before[f] = t.read_text(f)
	t.check(tab.detail.run_btn.disabled and tab.detail.run3d_btn.disabled and tab.detail.run_btn.tooltip_text.contains(".gitignore")
		and tab.store_label.text.contains(".gitignore"), "▶ Run 2D and 🎲 Run 3D are disabled, saying why")
	var err := tab.start_selected()
	launcher._run_campaign_encounter(&"2d")
	await _frames(2)
	var same := true
	for f: String in before:
		same = same and t.read_text(f) == before[f]
	t.check(err == ERR_UNAUTHORIZED and S.encounter == null and same, "start_selected() refuses: no table opens, nothing is written (%s)" % error_string(err))
	DirAccess.remove_absolute(base.path_join(".git"))
	DirAccess.remove_absolute(base.path_join(".gitignore"))
	tab.reload()
	t.check(not tab.detail.run_btn.disabled, "with the guard gone Run is possible again")


func _test_run_and_end() -> void:
	t.section("campaign tab: Run 2D with the party, End encounter, the award")
	var tab := launcher.campaign_tab
	tab.select_encounter(CROWFOOT)
	_map_png(str(tab.encounter["path"]).path_join("Side Cave.jpg"), 640, 448, 0.0, 11)
	tab.reload()
	launcher._run_campaign_encounter(&"2d")
	await _frames(3)
	var side := ConfigManager.get_map_entry(CampaignStore.root_dir(), "Side Cave.jpg")
	t.check(side.get("w") == 20 and side.get("h") == 14, "Run registers a map dropped into a prepared encounter with its own shape (%s)" % JSON.stringify(side))
	var enc: EncounterState = S.encounter
	t.check(enc != null and S.map_path.ends_with("WWR 1.2 Crowfoot Hideout.jpg"), "Run 2D opens the encounter's map")
	var pcs := 0
	for c in enc.creatures:
		if c.is_player and S.characters.character_of(c.id) in [mira_id, bran_id]:
			pcs += 1
	t.check(enc.creatures.size() == 4 and pcs == 2, "the 2 goblins and the party's 2 characters, linked")
	t.check(CampaignRun.current.get("id") == CROWFOOT and _json(_dir().path_join("progress.json"))["encounters"][CROWFOOT]["status"] == "in_progress",
		"progress.json: in progress")
	enc.start_combat()
	for i in 6:
		enc.next_turn()
	for c in enc.creatures.duplicate():
		if not c.is_player:
			enc.damage(c.id, 10)
	S.goto_launcher()
	await _frames(3)
	var l2 := t.current_scene as LauncherUI
	t.check(l2 != null and l2.tab_container.current_tab == l2.campaign_tab.get_index() and l2.campaign_tab.encounter.get("id") == CROWFOOT
		and not l2.campaign_tab.detail.end_btn.disabled, "back in the launcher: the Campaign tab with the encounter, End enabled")
	var tab2 := l2.campaign_tab
	tab2.detail.open_end()
	await _frames(2)
	var d := tab2.current_dialog() as EndEncounterDialog
	t.check(d != null and d.summary_edit.text.contains("defeated: Goblin 1, Goblin 2") and d.facts_label.text.contains("whole log")
		and d.xp_spin.value == 100, "End encounter: the summary from the table's whole log, the encounter's XP")
	d.xp_spin.value = 300
	_ok(d)
	await _frames(2)
	var entry: Dictionary = _json(_dir().path_join("progress.json"))["encounters"][CROWFOOT]
	t.check(entry["status"] == "cleared" and str(entry["summary"]).contains("Goblin 2") and entry["xp"] == 300 and entry["defeated"] == ["Goblin 1", "Goblin 2"],
		"progress.json: cleared with its summary, the defeated and the XP")
	var award := tab2.current_dialog() as XpAwardDialog
	t.check(award != null and award.award_kind == XpAwardDialog.XP and award.amount_spin.value == 300 and award.chosen_ids().size() == 2,
		"the award follows: XP (the campaign's advancement), 300 split between the 2 who took part")
	_ok(award)
	await _frames(2)
	t.check(Advancement.xp_of(CharacterStore.load_record(mira_id)["data"]) == 150 + 900 and (_json(_dir().path_join("progress.json"))["encounters"][CROWFOOT]["awarded"] as Array).size() == 2,
		"each gets 150 XP (on top of level 3's 900); progress notes the award")
	t.check(tab2.encounter["status"] == "cleared" and tab2.detail.end_btn.disabled and CampaignRun.current.is_empty(), "the encounter shows cleared")
	t.current_scene.queue_free()
	await _frames(1)


## A brain that only notes what it is told.
class BeginBrain:
	extends RefCounted
	var got: PackedStringArray = []

	func chat(_system: String, contents: Array, _tools: Array) -> Dictionary:
		got.append(str((contents.back() as Dictionary)["parts"][0]["text"]))
		await Engine.get_main_loop().process_frame
		return {"ok": true, "content": {"role": "model", "parts": [{"text": "DM: ok"}]}, "text": "DM: ok", "calls": []}

	func cancel() -> void:
		pass


func _test_scene_run() -> void:
	t.section("campaign tab: a scene before an encounter, played on the 2D table, on to the encounter with the AI DM")
	var tab := _open().campaign_tab
	await _frames(2)
	t.check(tab.select_encounter(CROWFOOT), "Crowfoot Hideout selected")
	tab.open_add_scene()
	await _frames(2)
	var p := tab.current_dialog() as ConfirmationDialog
	t.check(p != null and p.title.contains("before Crowfoot Hideout"), "＋ Scene: before the selected encounter (%s)" % (p.title if p != null else "no dialog"))
	var edit: LineEdit = p.find_children("", "LineEdit", true, false)[0]
	edit.text = "The Road"
	_ok(p)
	await _frames(2)
	t.check(CampaignStore.is_scene(tab.encounter["data"]) and tab.encounter["title"] == "The Road"
		and tab.detail.run_btn.text == "▶ Run scene" and not tab.detail.run_btn.disabled and tab.detail.run3d_btn.disabled,
		"the scene is selected: ▶ Run scene, no 3D")
	var labels := PackedStringArray()
	var chapter := tab.tree.get_root().get_child(0)
	for it in chapter.get_children():
		labels.append(it.get_text(0))
	t.check(labels.size() >= 3 and labels[1].ends_with("🎭 The Road") and labels[2].contains("Crowfoot Hideout"),
		"the tree shows it with 🎭 just above Crowfoot Hideout (%s)" % ", ".join(labels))
	t.check(_item_state(tab, "map") == "ok" and _item_text(tab, "scene").contains("Crowfoot Hideout"), "ready: its picture, and where it leads")
	var scene_id := str(tab.encounter["id"])
	launcher._run_campaign_encounter(&"3d")
	await _frames(3)
	t.check(t.current_scene != null and t.current_scene.scene_file_path == S.SCENE_TABLETOP_2D and S.map_path.ends_with("The Road scene.png"),
		"a scene opens on the 2D table, even from Run 3D")
	var ui: HudDmAgent = t.current_scene.hud.dm_agent_ui
	t.check(ui.agent.tools.next_title.call() == "Crowfoot Hideout (cave)" and HudDmAgent.campaign().get("next") == "Crowfoot Hideout (cave)"
		and CampaignStore.is_scene(HudDmAgent.campaign()["encounter"]), "the AI DM knows it is in a scene and what comes next (%s / %s)"
		% [ui.agent.tools.next_title.call(), JSON.stringify(HudDmAgent.campaign()).left(300)])
	ui.set_open(true)
	ui.agent.entries.append({"kind": &"say", "text": "The road winds into the hills."})
	var r := ui.go_to_next("They took the road north.")
	t.check(r["ok"] and CampaignTab.pending_run.get("id") == CROWFOOT and CampaignTab.pending_run.get("view") == &"2d",
		"go_to_next: the next encounter waits for the launcher")
	await _wait(2.0)
	await _frames(5)
	t.check(S.map_path.ends_with("WWR 1.2 Crowfoot Hideout.jpg") and CampaignTab.pending_run.is_empty()
		and t.current_scene.scene_file_path == S.SCENE_TABLETOP_2D, "the table left and the launcher ran Crowfoot Hideout at once")
	var entry: Dictionary = _json(_dir().path_join("progress.json"))["encounters"][scene_id]
	t.check(entry["status"] == "cleared" and entry["summary"] == "They took the road north.", "the scene is cleared with its summary")
	var ui2: HudDmAgent = t.current_scene.hud.dm_agent_ui
	t.check(ui2.agent.entries.any(func(e: Dictionary) -> bool: return e["text"] == "The road winds into the hills.")
		and ui2.agent.entries.back()["text"] == "On to Crowfoot Hideout (cave)" and ui2.panel.visible,
		"the AI DM's conversation came along, the panel open (%d entries, last %s, open %s)" % [ui2.agent.entries.size(),
		JSON.stringify(ui2.agent.entries.back() if not ui2.agent.entries.is_empty() else {}), ui2.panel.visible])
	t.check(not ui2.agent.entries.any(func(e: Dictionary) -> bool: return str(e["text"]).begins_with("(The table opened")),
		"without a key the AI DM is not asked to begin")
	var brain := BeginBrain.new()
	ui2.agent.brain = brain
	await ui2._begin("Crowfoot Hideout (cave)")
	await _frames(3)
	t.check(brain.got.size() == 1 and brain.got[0].contains("(The table opened Crowfoot Hideout (cave).)")
		and brain.got[0].contains("show_read_aloud"), "with a brain it is asked to begin with the first read-aloud text (%s)" % [brain.got])

	# 📖 Story: 🔊 Read aloud speaks a text in the AI DM's voice and marks it read for the prompt
	var story: StoryPanel = t.current_scene.hud.story_ui.panel
	t.check(story.speak.is_valid(), "the Story panel can read out loud")
	var enc_dir := str(StoryPanel.context_for(S.map_path, "").get("enc_dir", ""))
	CampaignStore.update_encounter(enc_dir, {"read_aloud": [{"title": "Cave mouth", "text": "Cold air breathes out of the dark."}]})
	t.current_scene.hud.story_ui.set_open(true)
	await _frames(3)
	var read_btn: Button = null
	for b: Button in story.read_box.find_children("", "Button", true, false):
		if b.text == "🔊 Read aloud":
			read_btn = b
	t.check(read_btn != null, "each read-aloud text has 🔊 Read aloud")
	var said := []
	ui2.panel.speak_check.set_pressed_no_signal(false)
	if read_btn != null:
		ui2.agent.said.connect(func(x: String) -> void: said.append(x))
		ui2.panel.status_label.text = ""
		read_btn.pressed.emit()
		await _frames(2)
		# offline the voice answers at once that there is no key: that it tried is what counts here
		t.check(ui2._speaking or ui2.panel.status_label.text.begins_with("🔊 "), "it is spoken even with 🔊 off: the DM asked for it (%s)"
			% ui2.panel.status_label.text)
		t.check(0 in HudDmAgent.read_so_far(enc_dir) and 0 in (HudDmAgent.campaign().get("read", []) as Array),
			"and marked read, so the AI DM will not read it again")
	t.check(said.is_empty(), "reading out is not the AI DM narrating")
	await _wait(1.0)
	ui2.audio.stop_speaking()
	S.goto_launcher()
	await _frames(3)
	t.current_scene.queue_free()
	await _frames(1)
