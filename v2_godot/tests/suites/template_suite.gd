extends RefCounted

## The installed ready-made campaigns at the table (every encounter, one in 2D) and the Campaign tab's 📚 picker.

var t # the test script (assertions.gd)
var S: Node


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	S.end_encounter()
	S.load_settings(t.sandbox_abs("templates_settings.cfg"))
	S.set_setting("grid_autodetect", false)
	_test_open_all()
	await _test_2d()
	await _test_picker()
	S.end_encounter()
	CampaignRun.current = {}


func _test_open_all() -> void:
	t.section("installed encounters open at the table with their monsters, grid and walls")
	var opened := 0
	var problems := PackedStringArray()
	for c in CampaignScanner.campaigns():
		var scan := CampaignScanner.scan(str(c["dir"]))
		for e in CampaignScanner.map_encounters(scan):
			var p := _open(e)
			if p != "":
				problems.append("%s: %s" % [e["title"], p])
			opened += 1
	t.check(opened >= 24 and problems.is_empty(), "%d encounters opened%s" % [opened,
		(": " + "; ".join(problems.slice(0, 5))) if not problems.is_empty() else ""])


## "" when the encounter opened as installed, else what was wrong.
func _open(e: Dictionary) -> String:
	var rows: Array = e["data"]["creatures"]
	var want := 0
	for r: Dictionary in rows:
		want += int(r.get("count", 1))
	if S.start_encounter(str(e["map_path"]), Vector2i.ZERO, [], [], true) != OK:
		return "not opened (%s)" % S.last_error
	S.set_map_pixel_size(CampaignReadiness.map_size(str(e["map_path"])))
	var enc: EncounterState = S.encounter
	var cal: Dictionary = S.calibration
	if cal.get("source") != "dm" or not bool(cal.get("saved", false)):
		return "the saved grid was not used (%s)" % JSON.stringify(cal.get("source"))
	var monsters := enc.creatures.filter(func(c: CreatureState) -> bool: return not c.is_player)
	if monsters.size() != want:
		return "%d monsters, %d expected" % [monsters.size(), want]
	var walls := enc.walls
	for c: CreatureState in monsters:
		var link: Variant = c.extra.get(MonsterFields.KEY)
		if typeof(link) != TYPE_DICTIONARY or str(link.get("id", "")) == "" or c.hp < 1 or c.hp != c.hp_max:
			return "%s has no stat block" % c.name
		if not enc.geometry.in_bounds(c.position, c.get_footprint()):
			return "%s at %s is outside the %d × %d grid" % [c.name, c.position, enc.geometry.cols, enc.geometry.rows]
		for cell in c.footprint_cells():
			if walls.has(cell):
				return "%s stands on a wall at %s" % [c.name, cell]
		if not FileAccess.file_exists(c.token_path):
			return "%s has no token file" % c.name
	var spec := CampaignTemplate.walls_spec(_template_encounter(e))
	if not spec.is_empty() and walls.is_empty():
		return "no walls"
	S.end_encounter()
	return ""


## The template encounter an installed one came from.
func _template_encounter(e: Dictionary) -> Dictionary:
	var id := str(e["data"].get(TemplateInstaller.KEY, {}).get("id", ""))
	var t_data: Dictionary = CampaignTemplate.load_template(id)["data"]
	for te in CampaignTemplate.encounters(t_data):
		if str(te["data"].get("title")) == str(e["title"]):
			return te["data"]
	return {}


func _test_2d() -> void:
	t.section("an installed encounter at the 2D table")
	var c := CampaignScanner.campaigns().filter(func(x: Dictionary) -> bool: return x["folder"] == "Bones of Xibalba")
	if c.is_empty():
		t.check(false, "Bones of Xibalba was installed")
		return
	var e: Dictionary = CampaignScanner.map_encounters(CampaignScanner.scan(str(c[0]["dir"])))[2]
	S.start_encounter(str(e["map_path"]), Vector2i.ZERO, [], [], true)
	S.goto_tabletop_2d()
	var scene: Node = null
	for i in 300:
		await t.process_frame
		scene = t.current_scene
		if scene != null and scene.get("map_decided") == true:
			break
	t.check(scene != null and scene.get("map_decided") == true, "the 2D table opens %s" % e["map_file"])
	var tokens := 0
	if scene != null:
		for n in scene.find_children("*", "Node2D", true, false):
			if n.get("creature") is CreatureState:
				tokens += 1
	t.check(tokens == S.encounter.creatures.size() and tokens == 10, "its 9 monsters and Teo Vey stand on the map as tokens (%d)" % tokens)
	var te := _template_encounter(e)
	var own := CampaignTemplate.own_map(CampaignTemplate.load_template("bones-of-xibalba")["data"], te)
	var cols := int(own["cols"]) if not own.is_empty() else 22
	t.check(S.encounter.walls.size() > 0 and S.encounter.geometry.cols == cols, "with the template's walls and %d-column grid" % cols)
	S.goto_launcher()
	for i in 6:
		await t.process_frame


func _test_picker() -> void:
	t.section("the Campaign tab's ready-made campaigns")
	var launcher: LauncherUI = load("res://scenes/launcher.tscn").instantiate()
	t.root.add_child(launcher)
	for i in 4:
		await t.process_frame
	var tab := launcher.campaign_tab
	launcher.tab_container.current_tab = tab.get_index()
	await t.process_frame
	t.check(tab.ready_made_btn.visible and tab.ready_made_btn.tooltip_text.contains("Ready-made"), "📚 sits next to ＋ New…")
	tab.open_ready_made()
	await t.process_frame
	var d := tab.current_dialog() as TemplatePickerDialog
	t.check(d != null and d.list.item_count == CampaignTemplate.ids().size() and d.list.get_item_text(0).contains("level"),
		"the picker lists every template with its levels")
	var row := -1
	for i in d.list.item_count:
		if d.templates[i]["id"] == "the-moonsteel-commission":
			row = i
	d.list.select(row)
	d._show(row)
	t.check(d.title_label.text == "The Moonsteel Commission" and d.chapters_label.text.contains("Orla Venn's Smithy")
		and d.ruleset_option.item_count == 2 and not d.maps_label.text.contains("⚠"), "it shows the pick: pitch, encounters, rules, maps found")
	t.check(int(d.party_spin.min_value) == 3 and int(d.party_spin.max_value) == 5 and int(d.party_spin.value) == 4
		and d.party_note.text == "as written", "Characters: 3 to 5, the written 4 preselected")
	d.ruleset_option.select(1)
	d.party_spin.value = 3
	var before := CampaignScanner.campaigns().size()
	d.get_ok_button().pressed.emit()
	for i in 4:
		await t.process_frame
	var m := _manifest(str(tab.campaign.get("dir", "")))
	t.check(CampaignScanner.campaigns().size() == before + 1 and str(tab.campaign.get("title")) == "The Moonsteel Commission"
		and m.get("ruleset") == "srd-5.1" and not tab.encounter.is_empty() and tab.encounter["status"] == "ready",
		"Install makes the campaign with the chosen rules and selects its first encounter, ready to run")
	t.check(CampaignStore.is_scene(tab.encounter["data"]) and tab.encounter["title"] == "The Temple of the Lamp",
		"…its first encounter is the prelude scene (%s)" % tab.encounter.get("title", ""))
	tab.select_encounter(str(CampaignScanner.map_encounters(CampaignScanner.scan(str(tab.campaign["dir"])))[0]["id"]))
	await t.process_frame
	var items: Array = tab.detail.readiness.get("items", [])
	var balance := items.filter(func(i: Dictionary) -> bool: return i["key"] == "balance")
	t.check(int(m.get("template", {}).get("balanced_for", 0)) == 3 and int(tab.encounter["data"]["template"]["balanced_for"]) == 3
		and balance.size() == 1 and str(balance[0]["text"]).contains("3 characters of level 3"),
		"…counted for 3 characters, and the checklist shows the balance for them (%s)" % (balance[0]["text"] if not balance.is_empty() else "none"))
	await _test_skipped(tab)
	launcher.queue_free()
	await t.process_frame


## ⤼ Skipped: the encounter's loot is not found, its quests stay open and a ready-made encounter awards nothing unless
## the DM ticks them after choosing it.
func _test_skipped(tab: CampaignTab) -> void:
	t.section("End encounter, ⤼ Skipped: nothing found, nothing resolved")
	var c := CampaignScanner.campaigns().filter(func(x: Dictionary) -> bool: return x["folder"] == "The Witchwood Road")
	if not t.check(not c.is_empty(), "The Witchwood Road was installed"):
		return
	var dir := str(c[0]["dir"])
	tab.select_campaign(dir)
	await t.process_frame
	var garden: Dictionary = CampaignScanner.map_encounters(CampaignScanner.scan(dir))[5]
	t.check(tab.select_encounter(str(garden["id"])), "%s selected" % garden["title"])
	var loot_row: Label = null
	for row in tab.detail.checklist.get_children():
		if row.get_meta("key", "") == "loot":
			loot_row = row.get_child(2) as Label
	t.check(loot_row != null and loot_row.text.contains("Cloak of Protection") and loot_row.max_lines_visible == 2
		and loot_row.text_overrun_behavior == TextServer.OVERRUN_TRIM_ELLIPSIS and loot_row.tooltip_text == loot_row.text,
		"the checklist's Loot row: two lines at most, ending in \"…\" when more follows (the whole list in its tooltip)")
	tab.detail.open_end()
	await t.process_frame
	await t.process_frame
	var d := tab.current_dialog() as EndEncounterDialog
	if not t.check(d != null, "🏁 End encounter… opens"):
		return
	var ends := PackedStringArray()
	for q: Dictionary in CampaignRun.open_quests(dir, garden["data"]):
		if q.get("ends", false):
			ends.append(str(q["id"]))
	t.check(d.loot_check.visible and d.loot_check.button_pressed and ends.size() == 2 and d.done_quests() == ends,
		"Cleared: the loot found here and the two quests it resolves are ticked")
	d.skipped_button.pressed.emit()
	var r := d.result()
	t.check(r["status"] == "skipped" and not d.loot_check.button_pressed and not r["loot"] and (r["quests_done"] as PackedStringArray).is_empty(),
		"⤼ Skipped: the loot and the quests are unticked")
	(d.quest_checks[ends[0]] as CheckBox).button_pressed = true
	d.cleared_button.pressed.emit()
	t.check(d.loot_check.button_pressed and d.done_quests() == ends, "✔ Cleared again: its ticks come back")
	d.skipped_button.pressed.emit()
	t.check(not d.loot_check.button_pressed and d.done_quests() == PackedStringArray([ends[0]]),
		"…and Skipped keeps what the DM ticked after choosing it")
	(d.quest_checks[ends[0]] as CheckBox).button_pressed = false
	d.get_ok_button().pressed.emit()
	await t.process_frame
	await t.process_frame
	var p := CampaignTracker.progress(dir)
	var entry: Dictionary = (p.get("encounters", {}) as Dictionary).get(garden["id"], {})
	var found := CampaignLoot.entries(p.get("loot")).filter(func(e: Dictionary) -> bool:
		return (e.get("found", {}) as Dictionary).get("encounter") == garden["id"])
	var still_open := CampaignLoot.entries(p.get("quests")).filter(func(q: Dictionary) -> bool:
		return ends.has(str(q["id"])) and CampaignJournal.status_of(q) == "open")
	t.check(entry.get("status") == "skipped" and (entry.get(CampaignRun.LOOT_IDS, []) as Array).is_empty() and found.is_empty()
		and still_open.size() == 2 and not CampaignRun.loot_waiting(dir, garden).is_empty(),
		"progress.json: skipped, no loot found there, both quests still open, the loot still waiting")
	var a := EndEncounterDialog.new()
	a.setup(str(garden["title"]), {}, garden["data"], true, [], [], "milestone")
	var milestone_award := a.award_check.button_pressed
	a.set_status("skipped")
	var skipped_award := a.award_check.button_pressed
	a.set_status("cleared")
	var h := EndEncounterDialog.new()
	h.setup("A homebrew fight", {}, {}, true)
	h.set_status("skipped")
	t.check(milestone_award and not skipped_award and a.award_check.button_pressed and h.award_check.button_pressed,
		"the milestone's award: unticked when skipped, back when cleared; a homebrew encounter keeps its award")
	a.free()
	h.free()


func _manifest(dir: String) -> Dictionary:
	var r := CampaignStore.load_campaign(dir)
	return r["data"] if r["ok"] else {}
