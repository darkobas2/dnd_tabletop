extends RefCounted

## For tests/test_template_packs.gd: an installed encounter at the table on its own map and on the library map beside it;
## Run with the ready-made characters as the party and a phone's lobby offering them; the 📚 picker's "Add the ready-made
## characters" and Install all on a fresh sandbox base.

const Fx := preload("res://tests/lib/template_fixtures.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const PORT := 19094

var t # the test script (test_template_packs.gd)
var S: Node
var PV: Node
var launcher: LauncherUI = null


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	PV = t.root.get_node("PlayerView")
	S.end_encounter()
	CampaignRun.current = {}
	S.load_settings(t.sandbox_abs("packs_settings.cfg"))
	S.set_setting("grid_autodetect", false)
	RecoveryStore.base_dir = t.sandbox_abs("packs_recovery")
	PV.seats.path = t.sandbox_abs("packs_seats.json")
	PV.seats.load_file()
	_test_table()
	launcher = load("res://scenes/launcher.tscn").instantiate()
	t.root.add_child(launcher)
	await _frames(4)
	await _test_lobby()
	await _test_picker()
	S.end_encounter()
	CampaignRun.current = {}
	launcher.queue_free()
	await _frames(2)


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _pack() -> Dictionary:
	var r: Dictionary = t.installs.get(Fx.PACK, {})
	return CampaignScanner.map_encounters(CampaignScanner.scan(str(r["dir"])))[0] if not r.is_empty() and r["ok"] else {}


func _test_table() -> void:
	t.section("an encounter on its own map at the table, and on the library map beside it")
	var e := _pack()
	if not t.check(not e.is_empty(), "the fixture campaign is installed"):
		return
	var tw: Dictionary = TemplateCheck.check(CampaignTemplate.load_template(Fx.PACK)["data"], t.call("_opts"))["encounters"][0]
	for map: String in e["maps"]:
		var path := str(e["path"]).path_join(map)
		var own := map == str(e["map_file"])
		t.check(S.start_encounter(path, Vector2i.ZERO, [], [], true) == OK, "%s opens" % map)
		S.set_map_pixel_size(Vector2(ImageHeader.read_size(path)))
		var enc: EncounterState = S.encounter
		var cal: Dictionary = S.calibration
		var monsters := enc.creatures.filter(func(c: CreatureState) -> bool: return not c.is_player)
		var walls: Array = tw["walls"] if own else tw["library"]["walls"]
		t.check(cal.get("source") == "dm" and bool(cal.get("saved", false)) and enc.geometry.cols == (23 if own else 22)
			and enc.walls.size() == walls.size() and monsters.size() == 6
			and monsters.all(func(c: CreatureState) -> bool: return FileAccess.file_exists(c.token_path) and enc.geometry.in_bounds(c.position)),
			"%s: its saved %d-column grid, its walls and the six creatures with their tokens" % ["its own map" if own else "the library map", enc.geometry.cols])
		S.end_encounter()


func _test_lobby() -> void:
	t.section("Run: the ready-made characters on the map, offered to phones in the lobby")
	var r: Dictionary = t.installs.get(Fx.PACK, {})
	if r.is_empty() or not r["ok"]:
		t.check(false, "the fixture campaign is installed")
		return
	t.check(PV.start(PORT) == OK, "the player view runs on %d" % PV.get_port())
	var tab: CampaignTab = launcher.campaign_tab
	launcher.tab_container.current_tab = tab.get_index()
	tab.refresh()
	tab.select_campaign(str(r["dir"]))
	await _frames(1)
	var e := _pack()
	t.check(tab.select_encounter(str(e["id"])), "the encounter is selected")
	var err: Error = tab.start_selected()
	S.set_map_pixel_size(Vector2(ImageHeader.read_size(str(e["map_path"]))))
	await _frames(2)
	var ids: PackedStringArray = r["characters"]
	var on_map := Array(ids).filter(func(id: String) -> bool: return S.characters.creature_for(id) != null)
	var seated := Array(ids).filter(func(id: String) -> bool: return str(PV.seats.seat_for_character(id).get("id", "")) != "")
	t.check(err == OK and on_map.size() == 4 and seated.size() == 4, "the four characters stand on the map, each with a seat")
	var lob := V2.new(t)
	await lob.open(PV.get_port())
	lob.hello({"mode": "lobby", "dev": "Phone"})
	var list: Dictionary = await lob.wait_type("lobby")
	var names: Array = (list.get("seats", []) as Array).map(func(s: Dictionary) -> String: return str(s.get("name", "")))
	names.sort()
	t.check(names == ["Brannoc Hale", "Ilsa Marrow", "Mara Stonebrow", "Tam Reedwhistle"], "a phone's lobby offers them: %s" % ", ".join(names))
	lob.close()
	S.end_encounter()
	PV.stop()


func _test_picker() -> void:
	t.section("the 📚 picker: ready-made characters, and Install all")
	var base: String = t.sandbox_abs("packs_ui_base")
	var templates: String = t.sandbox_abs("packs_ui_templates")
	DirAccess.make_dir_recursive_absolute(base)
	Fx.build(templates, base)
	var kept_base := ConfigManager.base_dir_override
	var kept_templates := CampaignTemplate.dir_override
	ConfigManager.base_dir_override = base
	CampaignTemplate.dir_override = templates
	var tab: CampaignTab = launcher.campaign_tab
	tab.refresh()
	tab.open_ready_made()
	await _frames(1)
	var d := tab.current_dialog() as TemplatePickerDialog
	if not t.check(d != null and d.list.item_count == 3, "the picker lists the three templates"):
		return
	var row := d.templates.map(func(x: Dictionary) -> String: return str(x["id"])).find(Fx.PACK)
	d.list.select(row)
	d._show(row)
	t.check(d.characters_check.visible and d.characters_check.button_pressed and d.characters_label.text.contains("Mara Stonebrow (Dwarf Cleric 3)")
		and d.characters().size() == 4 and d.characters_check.text.contains("(4 of 5)"),
		"\"Add the ready-made characters\" is on by default: the first four of five for four characters")
	d.party_spin.value = 3
	t.check(d.characters().size() == 3 and not d.characters_label.text.contains("Tam Reedwhistle"), "three characters play: three are added")
	var lodge := d.templates.map(func(x: Dictionary) -> String: return str(x["id"])).find(Fx.LODGE)
	d.list.select(lodge)
	d._show(lodge)
	t.check(not d.characters_check.visible and d.maps_label.text.contains("1 of its 1 encounters bring their own map")
		and not d.maps_label.text.contains("⚠"), "a template without characters hides the box; its own map makes a missing library map no problem")
	d.list.select(row)
	d._show(row)
	d.party_spin.value = 3
	d.get_ok_button().pressed.emit()
	await _frames(3)
	var made := CharacterStore.list()
	var camp := CampaignScanner.scan(str(tab.campaign.get("dir", "")))
	t.check(made.size() == 3 and (camp["party"] as PackedStringArray).size() == 3 and str(camp["title"]) == "Fixture Warrens",
		"Install: the campaign with three ready-made characters as its party")
	tab.open_ready_made()
	await _frames(1)
	d = tab.current_dialog() as TemplatePickerDialog
	t.check(d.list.get_item_text(d.templates.map(func(x: Dictionary) -> String: return str(x["id"])).find(Fx.PACK)).ends_with("✔")
		and d.install_all_button.text == "Install all (2)…" and not d.install_all_button.disabled, "installed templates are ticked; Install all (2)")
	d.party_spin.value = 3
	d.install_all_button.pressed.emit()
	await _frames(2)
	var q := tab.current_dialog() as ConfirmDialog
	t.check(q != null and q.dialog_text.contains("Fixture Lodge") and q.dialog_text.contains("Fixture Track")
		and not q.dialog_text.contains("Fixture Warrens") and q.dialog_text.contains("for 3 characters"),
		"one question names the two templates left, the rules and the party size")
	var said: Array[String] = []
	var listen := func(text: String, _kind: StringName) -> void: said.append(text)
	tab.message.connect(listen)
	if q != null:
		q.get_ok_button().pressed.emit()
	await _frames(3)
	tab.message.disconnect(listen)
	var done := TemplateInstaller.installed()
	t.check(done.size() == 3 and CampaignScanner.campaigns().size() == 3 and CharacterStore.list().size() == 3,
		"Install all: every template is installed once (no characters to add for them)")
	t.check(said.any(func(x: String) -> bool: return x.begins_with("2 ready-made campaigns installed")),
		"…and the status line counts them (%s)" % "; ".join(PackedStringArray(said)))
	tab.open_ready_made()
	await _frames(1)
	d = tab.current_dialog() as TemplatePickerDialog
	t.check(d.install_all_button.disabled and d.install_all_button.text == "All installed", "…then there is nothing left to install")
	d.hide()
	await _frames(1)
	ConfigManager.base_dir_override = kept_base
	CampaignTemplate.dir_override = kept_templates
