extends RefCounted

## Checks for tests/ui/test_progress_ui.gd (loaded at runtime: the launcher and the HUD use the Session autoload), on
## user://test_sandbox/progress_ui: the Campaign tab's session bar, the progress window's pages, the read-aloud editor, a
## player version from the encounter's ＋ Map menu, and the table's 📖 Story panel.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const FOREST := "map_library/Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18975

var t # the test script (assertions.gd)
var S: Node
var PV: Node
var base := ""
var dir := ""
var enc_dir := ""
var enc_id := ""
var mira := ""
var bran := ""
var launcher: LauncherUI = null
var hud: TabletopHUD = null
var letter_id := ""


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	PV = t.root.get_node("PlayerView")
	_setup()
	await _test_session_bar()
	await _test_progress_window()
	await _test_read_aloud_and_player_version()
	_close()
	await _test_story_panel()
	await _test_story_elsewhere()
	await _test_failed_saves()
	if hud != null and is_instance_valid(hud):
		hud.queue_free()
	PV.handouts.stop_all()
	PV.stop()
	S.end_encounter()
	CampaignRun.current = {}
	ConfigManager.base_dir_override = ""


func _setup() -> void:
	S.end_encounter()
	CampaignRun.current = {}
	base = Fixture.build(t, "progress_ui", false)
	ConfigManager.base_dir_override = base
	RecoveryStore.base_dir = base.path_join("recovery")
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	PV.seats.load_file()
	mira = str(CharacterStore.create({"name": "Mira", "player": "Ana", "sprite": "Elf_Cleric2.png"})["id"])
	bran = str(CharacterStore.create({"name": "Bran", "player": "Luka", "sprite": "Human_Fighter.png"})["id"])
	dir = CampaignStore.create_campaign({"title": "Witchwood Road", "code": "WWR", "party": [mira, bran]})
	var ch := CampaignStore.add_chapter(dir, "Goblin Trails")
	enc_dir = CampaignStore.add_encounter(dir, ch, "Goblin Ambush")
	enc_id = CampaignStore.encounter_id(ch, enc_dir.get_file())
	t.copy_file(base.path_join(FOREST), enc_dir.path_join("WWR 1.1 Goblin Ambush.jpg"))
	CampaignStore.update_encounter(enc_dir, {"map": "WWR 1.1 Goblin Ambush.jpg", "read_aloud": [
		{"title": "The trail", "text": "Two dead horses block the trail (your own words)."}]})
	t.check(dir != "" and mira != "" and bran != "", "a campaign with a party of two and an encounter")


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _json(path: String) -> Dictionary:
	var p := JsonCodec.parse(t.read_text(path))
	return p["data"] if p["ok"] and typeof(p["data"]) == TYPE_DICTIONARY else {}


func _progress() -> Dictionary:
	return _json(dir.path_join("progress.json"))


func _lines() -> Array:
	var s := CampaignSessions.running(_progress())
	return CampaignSessions.timeline(s).map(func(e: Dictionary) -> String: return str(e["text"]))


func _close() -> void:
	if launcher != null and is_instance_valid(launcher):
		t.root.remove_child(launcher)
		launcher.free()
	launcher = null


func _ok(d: Window) -> void:
	(d as AcceptDialog).get_ok_button().pressed.emit()


func _test_session_bar() -> void:
	t.section("Campaign tab: the session bar")
	launcher = load("res://scenes/launcher.tscn").instantiate()
	t.root.add_child(launcher)
	await _frames(3)
	var tab := launcher.campaign_tab
	tab.select_campaign(dir)
	await _frames(1)
	var bar := tab.session_bar
	t.check(bar.visible and bar.status_label.text.begins_with("No session running") and bar.start_btn.visible and not bar.end_btn.visible,
		"no session yet: ▶ Start session…")
	bar.open_start()
	await _frames(2)
	var d := tab.current_dialog() as SessionDialog
	t.check(d != null and d.title == "▶ Start session 1" and d.checks.size() == 2 and d.date_edit.text == Time.get_date_string_from_system(),
		"the start dialog: session 1, today, the party ticked")
	if d == null:
		return
	_ok(d)
	await _frames(2)
	var s := CampaignSessions.running(_progress())
	t.check(int(s.get("n", 0)) == 1 and CampaignSessions.present_of(s) == PackedStringArray([mira, bran]), "session 1 runs with both")
	t.check(bar.status_label.text.begins_with("▶ Session 1") and bar.end_btn.visible and not bar.start_btn.visible, "the bar shows it")
	t.check(FileAccess.file_exists(SessionFile.path_of(dir, s)), "its file is written: %s" % SessionFile.path_of(dir, s).get_file())


func _test_progress_window() -> void:
	t.section("the progress window: loot, quests, NPCs, calendar and flags, handouts, sessions")
	var tab := launcher.campaign_tab
	var d := tab.session_bar.open_progress("loot")
	await _frames(2)
	t.check(d.visible and d.tabs.current_tab == 1 and d.tabs.get_tab_count() == 6, "📒 Progress opens on the page asked for")
	var loot := d.loot
	loot.item_edit.text = "Potion of Healing"
	loot.qty_spin.value = 2
	for i in loot.found_option.item_count:
		if str(loot.found_option.get_item_metadata(i)) == enc_id:
			loot.found_option.select(i)
	t.check(loot.add_from_fields(), "an item found in the encounter")
	loot.item_edit.text = "25 gp, 10 sp"
	loot.add_from_fields()
	var list := CampaignLoot.entries(_progress().get("loot"))
	t.check(list.size() == 2 and list[0]["qty"] == 2 and list[0]["found"]["encounter"] == enc_id and list[0]["found"]["session"] == 1
		and CampaignLoot.is_coins(list[1]) and list[1]["coins"] == {"gp": 25, "sp": 10}, "progress.json: the potion and the coins, where and when")
	t.check(loot.tree.get_root().get_child_count() == 2 and loot.tree.get_root().get_child(0).get_text(1) == "Unassigned",
		"the list shows them, nobody has them yet")
	t.check(loot.give(str(list[0]["id"]), mira), "the potion goes to Mira")
	t.check(loot.split(str(list[1]["id"])), "the coins are split")
	list = CampaignLoot.entries(_progress().get("loot"))
	var by := CampaignLoot.by_holder(list)
	t.check(by[mira]["items"] == ["Potion of Healing ×2"] and by[mira]["coins"] == {"gp": 13} and by[bran]["coins"] == {"gp": 13},
		"Mira has the potions; 26 gp each (25 gp 10 sp shared by the two playing)")
	t.check(loot.totals_label.text.contains("Mira: 13 gp, Potion of Healing ×2"), "the totals line: %s" % loot.totals_label.text)
	t.check(_lines().any(func(x: String) -> bool: return x.contains("Found in Goblin Ambush: Potion of Healing ×2"))
		and _lines().any(func(x: String) -> bool: return x.contains("→ Mira")), "the session's timeline notes the find and who got it")
	d.show_page("quests")
	await _frames(1)
	var quests := d.quests
	t.check(quests.add_quest("Find Gunnar"), "a quest")
	var qid := str(CampaignLoot.entries(_progress().get("quests"))[0]["id"])
	quests.notes_edit.text = "Gunnar went ahead to Pebbleford."
	quests.notes_edit.text_changed.emit()
	quests.flush_pending()
	t.check(quests.set_status(qid, "done"), "…done")
	var q: Dictionary = CampaignLoot.entries(_progress().get("quests"))[0]
	t.check(q["status"] == "done" and q["notes"] == "Gunnar went ahead to Pebbleford." and q.has("closed"), "progress.json: done, with its notes")
	d.show_page("npcs")
	await _frames(1)
	var npcs := d.npcs
	t.check(npcs.add_npc("Silas Hartwell", "friendly"), "an NPC")
	var nid := str(CampaignLoot.entries(_progress().get("npcs"))[0]["id"])
	npcs.set_attitude(nid, "hostile")
	var n: Dictionary = CampaignLoot.entries(_progress().get("npcs"))[0]
	t.check(n["attitude"] == "hostile" and n["where"] == "" and _lines().has("Silas Hartwell is now hostile (was friendly)"),
		"the attitude change, in the timeline")
	d.show_page("calendar")
	await _frames(1)
	var cal := d.calendar
	cal.months_edit.text = "Hammer 30\nMidwinter 1\nAlturiak 30\nChes 30"
	cal.apply_months()
	cal.year_spin.value = 1491
	cal.era_edit.text = "DR"
	cal.month_option.select(3)
	cal.day_spin.value = 14
	cal.hour_spin.value = 9
	cal.minute_spin.value = 30
	t.check(cal.set_from_fields(), "the date set")
	t.check(CampaignCalendar.format(_progress()["calendar"]) == "14 Ches 1491 DR · 09:30 (morning)" and cal.date_label.text.contains("14 Ches"),
		"14 Ches 1491 DR, the DM's own months")
	cal.advance(480)
	t.check(CampaignCalendar.format(_progress()["calendar"]) == "14 Ches 1491 DR · 17:30 (evening)"
		and _lines().has("14 Ches 1491 DR · 17:30 (evening) (+8 hours)"), "+8 h, in the timeline")
	cal.add_flag("Bridge down")
	cal.set_flag("Silas rescued", false)
	t.check(CampaignJournal.flags(_progress().get("flags")) == {"Bridge down": true, "Silas rescued": false}, "story flags")
	d.show_page("handouts")
	await _frames(1)
	var ho := d.handouts
	ho.title_add.text = "Letter from Gunnar"
	var h := ho.add_text_handout()
	ho.text_edit_box.text = "Meet me in Pebbleford."
	ho.text_edit_box.text_changed.emit()
	ho.flush_pending()
	letter_id = str(h.get("id", ""))
	t.check(CampaignHandouts.find(dir, letter_id).get("text") == "Meet me in Pebbleford." and CampaignHandouts.find(dir, letter_id)["encounter"] == "",
		"a text handout, its text typed")
	var png: String = t.sandbox_abs("progress_ui/seal.png")
	var img := Image.create(120, 80, false, Image.FORMAT_RGB8)
	img.fill(Color.DARK_RED)
	img.save_png(png)
	var pic := ho.add_picture(png)
	t.check(not pic.is_empty() and ho.preview.visible and ho.preview.texture != null, "a picture handout with its preview")
	t.check(PV.start(PORT) == OK, "the player view runs")
	t.check(ho.show_to(letter_id, PackedStringArray()) and HandoutShow.status_of(dir, letter_id) == "Showing to everyone"
		and ho.status_label.text == "Showing to everyone", "📨 Show → everyone")
	t.check(_lines().has("Handout \"Letter from Gunnar\" shown to everyone"), "…in the timeline")
	ho.select_handout(letter_id)
	t.check(not ho.stop_btn.disabled and ho.stop(letter_id) and HandoutShow.status_of(dir, letter_id) == "", "■ Stop showing")
	d.show_page("sessions")
	await _frames(1)
	var sp := d.sessions
	t.check(sp.shown == 1 and sp.timeline_list.item_count >= 8, "the Sessions page shows session 1's timeline (%d lines)" % sp.timeline_list.item_count)
	(sp.checks[bran] as CheckBox).button_pressed = false
	await _frames(1)
	t.check(CampaignSessions.present_of(CampaignSessions.running(_progress())) == PackedStringArray([mira]), "attendance corrected: Bran left early")
	sp.notes_edit.text = "Bran's player had to leave at nine."
	sp.notes_edit.text_changed.emit()
	sp.flush_pending()
	t.check(t.read_text(SessionFile.path_of(dir, CampaignSessions.running(_progress()))).contains("Bran's player had to leave at nine."),
		"session notes go into the session's file")
	d.hide()
	await _frames(2)


func _test_read_aloud_and_player_version() -> void:
	t.section("the encounter: read-aloud texts and a player version")
	var tab := launcher.campaign_tab
	tab.reload()
	tab.select_encounter(enc_id)
	await _frames(1)
	var view := tab.detail
	t.check(view.read_aloud_btn.text == "📖 Read-aloud… (1)", "the button counts the texts")
	view.open_read_aloud()
	await _frames(1)
	var d := tab.current_dialog() as ReadAloudDialog
	t.check(d != null and d.cards.size() == 1 and (d.cards[0]["title"] as LineEdit).text == "The trail", "the editor shows them")
	if d == null:
		return
	d.add_card("Kessk's cave", "A stream runs out of the cave mouth.")
	d.add_card("", "")
	d.move_card(1, -1)
	_ok(d)
	await _frames(2)
	var texts: Array = _json(enc_dir.path_join("encounter.json"))["read_aloud"]
	t.check(texts.size() == 2 and texts[0]["title"] == "Kessk's cave" and texts[1]["title"] == "The trail", "saved in order; empty ones dropped")
	t.check(tab.detail.read_aloud_btn.text == "📖 Read-aloud… (2)", "the count follows")
	var clean: String = t.sandbox_abs("progress_ui/clean.jpg")
	var img := Image.load_from_file(enc_dir.path_join("WWR 1.1 Goblin Ambush.jpg"))
	img.fill_rect(Rect2i(0, 0, 100, 60), Color.BLACK)
	img.save_jpg(clean, 0.9)
	tab.detail.add_player_version(clean)
	await _frames(1)
	t.check(FileAccess.file_exists(enc_dir.path_join("WWR 1.1 Goblin Ambush.player.jpg")), "＋ Map ▾ → a player version: copied next to the map")
	var item := {}
	for i: Dictionary in tab.detail.readiness.get("items", []):
		if i["key"] == "player_map":
			item = i
	t.check(item.get("state") == "ok" and item.get("text") == "Players see WWR 1.1 Goblin Ambush.player.jpg", "the checklist says what players see")


func _test_story_panel() -> void:
	t.section("the table's 📖 Story panel")
	var map := enc_dir.path_join("WWR 1.1 Goblin Ambush.jpg")
	S.start_encounter(map, Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	hud = TabletopHUD.new()
	t.root.add_child(hud)
	await _frames(2)
	t.check(hud.top_bar.buttons.has(&"story") and hud.top_bar.box.get_child(hud.top_bar.box.get_child_count() - 1) == hud.top_bar.more_button,
		"the top bar has 📖 Story (before ⋯)")
	hud.story_ui.toggle()
	await _frames(1)
	var p := hud.story_ui.panel
	t.check(p.visible and p.context["dir"] == dir and p.context["enc_id"] == enc_id and p.title_label.text == "📖 Witchwood Road · Goblin Ambush",
		"it opens on the open encounter's campaign")
	t.check(hud.get_blocking_rects().any(func(r: Rect2) -> bool: return r == p.get_global_rect()), "fit-to-screen leaves it room")
	t.check(p.session_label.text.begins_with("Session 1") and p.date_label.text.contains("14 Ches 1491 DR"), "the running session and the date")
	t.check(p.players_label.visible and p.players_label.text.contains("player.jpg"), "it says the players see the player version")
	t.check(p.read_box.get_child_count() == 2, "both read-aloud texts are there to read")
	t.check(p.show_read_aloud(1, PackedStringArray()) and not PV.handouts.showing_of("%s%s:1" % [HandoutShow.READ_ALOUD_PREFIX, enc_id], dir).is_empty(),
		"📨 Show → everyone: the read-aloud text goes to the phones")
	t.check(_lines().has("Read-aloud \"The trail\" shown to everyone"), "…in the timeline")
	var seat: Dictionary = PV.seats.ensure(mira, "Mira", "Ana")
	t.check(p.show_handout(letter_id, PackedStringArray([str(seat["id"])])) and PV.handouts.showing_of(letter_id, dir)["seats"] == PackedStringArray([str(seat["id"])]),
		"a handout for Mira's phone only")
	t.check(_lines().has("Handout \"Letter from Gunnar\" shown to Mira (Ana)"), "…named in the timeline")
	p.stop(letter_id)
	t.check(PV.handouts.showing_of(letter_id, dir).is_empty(), "■ stops it")
	p.advance(60)
	t.check(p.date_label.text.contains("18:30"), "+1 h")
	p.enc_notes.text = "Kessk is drunk tonight."
	p.enc_notes.text_changed.emit()
	p.session_notes.text = "Started late."
	p.session_notes.text_changed.emit()
	p.flush_pending()
	t.check(_json(enc_dir.path_join("encounter.json"))["notes"] == "Kessk is drunk tonight."
		and CampaignSessions.running(_progress())["notes_text"] == "Started late.", "encounter and session notes are saved")
	var d := p.open_progress("loot")
	await _frames(1)
	t.check(hud.current_dialog() == d and d.tabs.current_tab == 1 and d.loot.here == enc_id, "💰 Loot… opens the loot page, found here by default")
	d.hide()
	await _frames(1)
	var sd := p.open_session_dialog()
	await _frames(1)
	t.check(sd != null and sd.kind == SessionDialog.END and sd.recap_edit.text.contains("Present: Mira (Ana)."), "■ End… with a recap draft")
	if sd != null:
		_ok(sd)
		await _frames(1)
	t.check(CampaignSessions.running(_progress()).is_empty() and p.session_label.text == "No session running", "the session ended")
	hud.story_ui.toggle()
	t.check(not p.visible and not hud.top_bar.is_pressed(&"story"), "closed again")


func _test_story_elsewhere() -> void:
	t.section("the Story panel on a library map")
	CampaignTracker.start_session(dir, PackedStringArray([mira]), "2026-10-04")
	S.start_encounter(base.path_join(FOREST), Vector2i.ZERO)
	await _frames(1)
	hud.story_ui.set_open(true)
	var p := hud.story_ui.panel
	t.check(p.context["dir"] == dir and p.context["from"] == "session" and p.context["enc_id"] == "", "the campaign with a running session")
	t.check(p.read_box.get_child_count() == 1 and (p.read_box.get_child(0) as Label).text.contains("no campaign encounter"),
		"no read-aloud texts on a library map")
	var first := p.handout_box.get_child(0).get_child(0) as Label
	t.check(first != null and first.text.contains("Previously… (session 1)"), "the last session's recap heads the Handouts tab")
	t.check(p.show_recap() and str(PV.handouts.showing_of("%s1" % StoryPanel.RECAP_PREFIX, dir).get("text", "")).contains("Present: Mira (Ana)."),
		"…and goes to the phones as \"Previously…\"")
	CampaignTracker.end_session(dir, "", "")
	S.set_setting(CampaignTab.SETTING_CAMPAIGN, "")
	hud.story_ui.refresh_context()
	t.check(p.context["dir"] == "" and p.empty_label.visible and p.empty_label.text.contains("Campaign tab"),
		"no session, no campaign remembered: it says where campaigns are made")
	hud.story_ui.set_open(false)


## BASE becomes a git checkout that does not ignore campaigns/: every write of the campaign store is refused.
func _privacy_broken(on: bool) -> void:
	if on:
		DirAccess.make_dir_recursive_absolute(base.path_join(".git"))
		t.write_text(base.path_join(".gitignore"), "__pycache__/\n")
	else:
		DirAccess.remove_absolute(base.path_join(".gitignore"))
		DirAccess.remove_absolute(base.path_join(".git"))


func _test_failed_saves() -> void:
	t.section("a save that fails keeps the dialog and what was typed")
	t.check(CampaignTracker.start_session(dir, PackedStringArray([mira]), "2026-10-05") == OK, "session 3 runs")
	var d := SessionDialog.new()
	t.root.add_child(d)
	d.setup_end(dir)
	d.popup_centered()
	d.recap_edit.text = "A LONG RECAP THE DM TYPED"
	var errors := []
	d.message.connect(func(text: String, kind: StringName) -> void:
		if kind == &"error":
			errors.append(text))
	_privacy_broken(true)
	_ok(d)
	await _frames(2)
	t.check(is_instance_valid(d) and d.visible and d.recap_edit.text == "A LONG RECAP THE DM TYPED" and errors.size() == 1
		and not CampaignSessions.running(_progress()).is_empty(),
		"■ End session refused (campaigns/ not git-ignored): the error shows, the dialog stays with the recap, the session runs")
	_privacy_broken(false)
	if is_instance_valid(d):
		_ok(d)
	await _frames(2)
	t.check(not is_instance_valid(d) or not d.visible, "OK again once it can be saved: the dialog closes")
	t.check(CampaignSessions.running(_progress()).is_empty() and CampaignSessions.last(_progress())["recap"] == "A LONG RECAP THE DM TYPED",
		"…and the session ended with the recap typed")
	var r := ReadAloudDialog.new()
	t.root.add_child(r)
	r.open_for(enc_dir, "Goblin Ambush", _json(enc_dir.path_join("encounter.json")).get("read_aloud"))
	r.popup_centered()
	r.add_card("The ambush", "Arrows hiss out of the brush.")
	var count := r.cards.size()
	_privacy_broken(true)
	_ok(r)
	await _frames(2)
	t.check(is_instance_valid(r) and r.visible and r.cards.size() == count
		and not str(_json(enc_dir.path_join("encounter.json")).get("read_aloud")).contains("Arrows hiss"),
		"Read-aloud texts not saved: the editor stays open with the new text")
	_privacy_broken(false)
	if is_instance_valid(r):
		_ok(r)
	await _frames(2)
	t.check((not is_instance_valid(r) or not r.visible) and str(_json(enc_dir.path_join("encounter.json")).get("read_aloud")).contains("Arrows hiss"),
		"saved on the next OK, then it closes")
