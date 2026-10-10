extends RefCounted

## The work of tools/capture/template_night_shots.gd: user://template_night_fixture (token copies, the template maps as
## file links into the library, four characters), The Witchwood Road installed for them, then the shots.

const V2 := preload("res://tests/net/v2_client.gd")
const Driver := preload("res://tests/net/browser_driver.gd")
const FIXTURE := "user://template_night_fixture"
const TOKEN_DIRS: PackedStringArray = ["monster_tokens", "summon_tokens", "player_sprites"]
const PORT := 18998
const PARTY := [["Mira", "Ana", "Elf_Cleric2.png", "wizard"], ["Tova", "Bo", "Aasimar_Cleric.png", "cleric"],
	["Pip", "Nika", "Half_Elf_Bard.png", "rogue"], ["Bran", "Luka", "Human_Fighter.png", "fighter"]]

var tree: SceneTree
var session: Node
var pv: Node
var out_dir := ""
var fixture := ""
var camp := ""
var ids: Array = []
var browser: RefCounted = null


func run(p_tree: SceneTree, shots: PackedStringArray, p_out_dir: String) -> bool:
	tree = p_tree
	session = tree.root.get_node("Session")
	pv = tree.root.get_node("PlayerView")
	out_dir = ConfigManager.absolute_path(p_out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var real_base := ConfigManager.get_base_dir()
	var prev_override := ConfigManager.base_dir_override
	var prev_settings: String = session.settings_path
	var prev_seats: String = pv.seats.path
	fixture = ConfigManager.absolute_path(FIXTURE)
	_remove_tree(fixture)
	DirAccess.make_dir_recursive_absolute(fixture)
	_copy_tokens(real_base)
	_link_maps(real_base.path_join(CampaignTemplate.LIBRARY_FOLDER))
	ConfigManager.base_dir_override = fixture
	session.load_settings(fixture.path_join("settings.cfg"))
	session.set_setting("grid_autodetect", false)
	pv.seats.path = fixture.path_join("player_seats.json")
	pv.seats.load_file()
	var ok := _install()
	if ok and "picker" in shots:
		ok = await _picker_shot() and ok
	if ok and ("campaign" in shots or "end" in shots):
		ok = await _campaign_shots(shots) and ok
	if ok and ("table" in shots or "phone_handout" in shots or "phone_aim" in shots):
		ok = await _table_shots(shots) and ok
	if browser != null:
		await browser.stop()
	pv.handouts.stop_all()
	pv.stop()
	session.end_encounter()
	ConfigManager.base_dir_override = prev_override
	session.load_settings(prev_settings)
	pv.seats.path = prev_seats
	pv.seats.load_file()
	return ok


func _copy_tokens(real_base: String) -> void:
	for d in TOKEN_DIRS:
		var src := real_base.path_join(d)
		if not DirAccess.dir_exists_absolute(src):
			continue
		for f in DirAccess.get_files_at(src):
			if f.get_extension().to_lower() in ["png", "webp", "jpg"]:
				SafeFiles.copy_file(src.path_join(f), fixture.path_join(d).path_join(f))


## A link to each template map in the fixture's map_library (real folders, file links).
func _link_maps(library: String) -> void:
	for id in CampaignTemplate.ids():
		for e in CampaignTemplate.encounters(CampaignTemplate.load_template(id)["data"]):
			var m: Dictionary = e["data"].get("map", {})
			var rel := str(m.get("category", "")).path_join(str(m.get("file", "")))
			var dst := fixture.path_join(CampaignTemplate.LIBRARY_FOLDER).path_join(rel)
			if FileAccess.file_exists(dst) or not FileAccess.file_exists(library.path_join(rel)):
				continue
			DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
			DirAccess.open(dst.get_base_dir()).create_link(library.path_join(rel), dst)


func _install() -> bool:
	var db := RulesDB.load_ruleset("srd-5.2.1")
	for row: Array in PARTY:
		var sprite := fixture.path_join("player_sprites").path_join(row[2])
		if not FileAccess.file_exists(sprite):
			SafeFiles.save_png(GenericToken.image(str(row[0]), "humanoid"), sprite)
		var rec := CharacterBuilder.build(CharacterStore.new_id(), {"name": row[0], "player": row[1], "sprite": row[2],
			"species": "human", "background": "sage" if row[3] == "wizard" else "acolyte", "class": row[3], "level": 1,
			"scores": {"STR": 10, "DEX": 14, "CON": 13, "INT": 15 if row[3] == "wizard" else 10, "WIS": 13, "CHA": 12}}, db)
		if row[3] == "wizard":
			rec["spells"] = {"wizard": {"cantrips": ["fire-bolt", "light", "mage-hand"], "spellbook": ["burning-hands",
				"magic-missile", "shield", "thunderwave", "sleep", "detect-magic"], "prepared": ["burning-hands", "magic-missile",
				"shield", "thunderwave"]}}
		rec["state"]["updated"] = CharacterStore.now_iso()
		ids.append(str(CharacterStore.create(rec).get("id", "")))
	var r := TemplateInstaller.install("witchwood-road", {"ruleset": "srd-5.2.1", "party": ids})
	print("template_night_shots: witchwood-road installed: %s %s" % [r["ok"], r["error"]])
	camp = str(r["dir"])
	return r["ok"]


func _open_launcher() -> LauncherUI:
	tree.change_scene_to_file("res://scenes/launcher.tscn")
	await _frames(8)
	var l := tree.current_scene as LauncherUI
	if l != null:
		l.tab_container.current_tab = l.campaign_tab.get_index()
	await _frames(6)
	return l


func _picker_shot() -> bool:
	var l := await _open_launcher()
	if l == null:
		return false
	var tab := l.campaign_tab
	tab.open_ready_made()
	await _frames(10)
	var d := tab.current_dialog()
	if d != null:
		var list: ItemList = d.get("list")
		for i in list.item_count:
			if list.get_item_text(i).contains("Witchwood"):
				list.select(i)
				d.call("_show", i)
		await _frames(6)
	var ok := await _save("picker")
	if d != null:
		d.hide()
	return ok


## The Campaign tab on The Fallen Oak (its checklist with the loot and the milestone) and its End encounter dialog.
func _campaign_shots(shots: PackedStringArray) -> bool:
	var enc: Dictionary = CampaignScanner.encounters(CampaignScanner.scan(camp))[1]
	session.set_setting(CampaignTab.SETTING_CAMPAIGN, camp)
	session.set_setting(CampaignTab.SETTING_ENCOUNTER, str(enc["id"]))
	var l := await _open_launcher()
	if l == null or not l.campaign_tab.select_encounter(str(enc["id"])):
		return false
	for i in 120:
		await tree.process_frame
		if l.campaign_tab.detail.preview.texture != null:
			break
	await _frames(6)
	var ok := true
	if "campaign" in shots:
		ok = await _save("campaign") and ok
	if "end" in shots:
		l.campaign_tab.detail.open_end()
		await _frames(8)
		ok = await _save("end") and ok
		var d := l.campaign_tab.current_dialog()
		if d != null:
			d.hide()
	return ok


func _table_shots(shots: PackedStringArray) -> bool:
	var encs := CampaignScanner.encounters(CampaignScanner.scan(camp))
	session.set_setting(CampaignTab.SETTING_CAMPAIGN, camp)
	session.set_setting(CampaignTab.SETTING_ENCOUNTER, str(encs[0]["id"]))
	var l := await _open_launcher()
	if l == null or not l.campaign_tab.select_encounter(str(encs[0]["id"])) or l.campaign_tab.start_selected() != OK:
		return false
	session.goto_tabletop_2d()
	for i in 600:
		await tree.process_frame
		if tree.current_scene != null and tree.current_scene.get("map_decided") == true:
			break
	await _frames(10)
	for i in 900:
		if not TokenArt.is_busy():
			break
		await tree.process_frame
	session.encounter.end_combat()
	pv.start(PORT)
	var hud: TabletopHUD = tree.current_scene.get("hud")
	var ok := true
	if "table" in shots:
		var phone := V2.new(tree)
		await phone.open(pv.get_port())
		phone.hello({"mode": "player", "k": _token(ids[0]), "dev": "Ana's phone"})
		await phone.wait_type("me")
		var wolf := _place_party()
		phone.act({"t": "cast", "spell": "burning-hands", "option": {"kind": "slot", "level": 1}, "area": {"rotation": 0}})
		if wolf == null:
			push_warning("template_night_shots: no wolf to aim at")
		for i in 120:
			await tree.process_frame
			if not pv.requests.waiting().is_empty():
				break
		hud.story_ui.set_open(true)
		await _frames(30)
		ok = await _save("table") and ok
		for w: Dictionary in pv.requests.waiting():
			pv.requests.deny(str(w["id"]))
		phone.close()
	if ("phone_handout" in shots or "phone_aim" in shots) and Driver.available():
		ok = await _phone_shots(shots) and ok
	return ok


func _phone_shots(shots: PackedStringArray) -> bool:
	browser = Driver.new(tree)
	if not browser.start():
		return false
	var seat := str(pv.seats.seat_for_character(ids[0]).get("id", ""))
	var link: String = pv.join_link(seat, "http://127.0.0.1:%d/" % pv.get_port())
	var r: Dictionary = await browser.command("open", {"url": link, "width": 390, "height": 844,
		"profile_dir": fixture.path_join("chrome")}, 40000)
	if not r.get("ok", false) or not await browser.wait("window.__app && __app.me && __board.mapLoaded", 15.0):
		return false
	var ok := true
	if "phone_handout" in shots:
		var letter := {}
		for h: Dictionary in CampaignHandouts.list(camp):
			if h.get(TemplateInstaller.KEY) == "h-letter":
				letter = h
		HandoutShow.show(camp, letter, PackedStringArray([seat]))
		await browser.wait("!document.getElementById('tab-handouts').classList.contains('hidden')", 5.0)
		await browser.eval("(function(){var c=document.querySelector('#handout .close');if(c)c.click();"
			+ "document.querySelector('#tabs button[data-tab=handouts]').click();return true;})()")
		await _frames(20)
		ok = await _phone_save("phone_handout") and ok
		pv.handouts.stop_all()
	if "phone_aim" in shots:
		var wolf := _place_party()
		await _frames(10)
		await browser.eval("document.querySelector('#tabs button[data-tab=spells]').click(); true")
		await browser.wait("__spells.catalog !== null && document.querySelectorAll('#spells .spellrow').length > 0", 10.0)
		await browser.eval("(function(){var l=document.querySelectorAll('#spells .spellrow');for(var i=0;i<l.length;i++)"
			+ "if(l[i].textContent.indexOf('Burning Hands')>=0){l[i].click();return true;}return false;})()")
		await browser.wait("!document.getElementById('rollsheet').classList.contains('hidden')", 3.0)
		await browser.eval("(function(){var l=document.querySelectorAll('#rollsheet button.primary');for(var i=0;i<l.length;i++)"
			+ "if(l[i].textContent.indexOf('Aim on the map')>=0){l[i].click();return true;}return false;})()")
		await browser.wait("!!__board.aim", 5.0)
		if wolf != null:
			await browser.eval(("(function(){var a=__board.aim,t=__board.find(%s);if(!t)return false;var p=__board.posOf(t),"
				+ "n=t.footprint||1,d=Math.atan2(p[1]+n/2-a.center[1],p[0]+n/2-a.center[0])*180/Math.PI;"
				+ "a.rotation=((Math.round(d/15)*15)%%360+360)%%360;__board.centerOnCell([a.center[0]+1.5,a.center[1]+1.5]);"
				+ "__board.dirty=true;if(__board.onAim)__board.onAim(a);return true;})()") % JSON.stringify(wolf.id))
		await _frames(20)
		ok = await _phone_save("phone_aim") and ok
	return ok


## The wolf furthest east, Mira two squares west of it and Pip beside its square (both inside her Burning Hands).
func _place_party() -> CreatureState:
	var wolf: CreatureState = null
	for c in session.encounter.creatures:
		if (c.extra.get(MonsterFields.KEY, {}) as Dictionary).get("id") == "wolf" and (wolf == null or c.position.x > wolf.position.x):
			wolf = c
	var mira := session.characters.creature_for(ids[0]) as CreatureState
	var pip := session.characters.creature_for(ids[2]) as CreatureState
	if wolf != null and mira != null and pip != null:
		session.encounter.move_creature(mira.id, wolf.position + Vector2i(-2, 0))
		session.encounter.move_creature(pip.id, wolf.position + Vector2i(0, -1))
	return wolf


func _token(character_id: String) -> String:
	return str(pv.seats.get_seat(str(pv.seats.seat_for_character(character_id).get("id", ""))).get("token", ""))


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _save(shot: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("template_night_shots: no image (is there a display?)")
		return false
	var path := out_dir.path_join("template_night_%s.png" % shot)
	var err := img.save_png(path)
	print("template_night_shots: %s -> %s (%s)" % [shot, path, error_string(err)])
	return err == OK


func _phone_save(shot: String) -> bool:
	var path := out_dir.path_join("template_night_%s_390x844.png" % shot)
	var r: Dictionary = await browser.command("shot", {"path": path})
	print("template_night_shots: %s -> %s (%s)" % [shot, path, r.get("ok", false)])
	return r.get("ok", false)


## Deletes the fixture; a link inside it is removed itself, never followed.
func _remove_tree(path: String) -> void:
	if not path.begins_with(ConfigManager.absolute_path(FIXTURE)) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to
