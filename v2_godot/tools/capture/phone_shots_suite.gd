extends RefCounted

## The work of tools/capture/phone_shots.gd: user://phone_fixture (the adventure config and the Forest map, a real
## player_sprites folder with copies of library sprites, the other token folders linked read-only, the party adopted),
## the 2D table with the player view running, phones over raw sockets asking for damage, changing temp HP and a
## condition, whispering, pinging, a phone without a link asking for a character and a photo for an AI token, then a
## screenshot of each DM view.

const V2 := preload("res://tests/net/v2_client.gd")
const Fx := preload("res://tests/media/portrait_fixtures.gd")
const Mock := preload("res://tests/media/gemini_mock.gd")
const FIXTURE := "user://phone_fixture"
const CATEGORY := "Forest"
const MAP := "Witchs Herbgarden - 32x22.jpg"
const LINKED: PackedStringArray = ["monster_tokens", "summon_tokens"]
const SPRITE_PREFIXES: PackedStringArray = ["Elf_Cleric", "Aasimar", "Artificer", "Human_", "Halfling_"]
const PORT := 18997

var tree: SceneTree
var session: Node
var pv: Node
var out_dir := ""
var fixture := ""
var ok := true
var phones: Array = []


func run(p_tree: SceneTree, p_out_dir: String) -> bool:
	tree = p_tree
	session = tree.root.get_node("Session")
	pv = tree.root.get_node("PlayerView")
	out_dir = ConfigManager.absolute_path(p_out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	fixture = ConfigManager.absolute_path(FIXTURE)
	if not _build_fixture(ConfigManager.get_base_dir()):
		return false
	var prev_override := ConfigManager.base_dir_override
	var prev_settings: String = session.settings_path
	ConfigManager.base_dir_override = fixture
	session.load_settings(fixture.path_join("settings.cfg"))
	session.set_setting("grid_autodetect", false)
	PortraitJobs.dir_override = fixture.path_join("jobs")
	PortraitBudget.reset()
	pv.seats.path = fixture.path_join("player_seats.json")
	CharacterStore.adopt_party(fixture.path_join("map_library"))
	var mock: RefCounted = Mock.new()
	var mocked: bool = await mock.call("start", tree, fixture.path_join("mock"))
	if mocked:
		var art := Image.load_from_file(fixture.path_join("player_sprites/Elf_Cleric2.png"))
		var output := fixture.path_join("model_output.png")
		(Fx.composite(art, 1024, PortraitPrompts.KEY_GREEN)["image"] as Image).save_png(output)
		await mock.call("scenario", "png", output)
	session.start_encounter(fixture.path_join("map_library").path_join(CATEGORY).path_join(MAP), Vector2i.ZERO)
	session.goto_tabletop_2d()
	await _frames(30)
	pv.start(PORT)
	pv.set_portraits_enabled(true)
	await _phones()
	await _frames(20)
	ok = await _save("dm_table_phone_requests") and ok
	var panel: Object = tree.current_scene.get("hud").get("requests_panel")
	panel.call("dismiss")
	await _frames(10)
	ok = await _save("dm_table_phone_requests_folded") and ok
	panel.call("unfold")
	await _popup_shots()
	if mocked:
		await _portrait_card()
	for c: RefCounted in phones:
		c.close()
	pv.set_portraits_enabled(false)
	pv.stop()
	mock.call("stop")
	session.end_encounter()
	ConfigManager.base_dir_override = prev_override
	PortraitJobs.dir_override = ""
	session.load_settings(prev_settings)
	return ok


func _rows() -> Array:
	return pv.get_seat_rows().filter(func(r: Dictionary) -> bool: return not r.get("missing", false))


func _phone(i: int) -> RefCounted:
	var c := V2.new(tree)
	await c.open(pv.get_port())
	c.hello({"mode": "player", "k": str(pv.seats.get_seat(str(_rows()[i]["id"]))["token"]), "dev": "Ana's phone"})
	await c.wait_type("me")
	phones.append(c)
	return c


func _phones() -> void:
	var rows := _rows()
	var players: PackedStringArray = ["Ana", "Bojan", "Cene", "Darja", "Eva"]
	for i in mini(rows.size(), players.size()):
		pv.set_seat_label(str(rows[i]["id"]), players[i])
	var a: RefCounted = await _phone(0)
	var enc: EncounterState = session.encounter
	var pc: CreatureState = session.characters.creature_for(str(rows[0]["character_id"]))
	a.act({"t": "hp", "op": "temp", "amount": 5, "base": 0})
	a.act({"t": "condition", "name": "Prone", "on": true})
	a.act({"t": "hp", "op": "damage", "amount": 7})
	a.act({"t": "whisper", "text": "I pocket the silver ring before anyone notices."})
	var b: RefCounted = await _phone(1)
	b.act({"t": "hp", "op": "heal", "amount": 4})
	b.act({"t": "ping", "cell": [pc.position.x + 2, pc.position.y + 1]})
	pv.requests.request_roll(PackedStringArray([str(rows[2]["id"]), str(rows[3]["id"])]), {"kind": "skill", "key": "perception", "dc": 15,
		"vis": "blind"})
	pv.repair_seat(str(rows[4]["id"]))
	var lobby := V2.new(tree)
	await lobby.open(pv.get_port())
	lobby.hello({"mode": "lobby", "dev": "Android phone"})
	await lobby.wait_type("lobby")
	lobby.act({"t": "claim", "seat": str(rows[4]["id"])})
	phones.append(lobby)
	var c: RefCounted = await _phone(2)
	var job := "0123456789abcdef"
	var up: Image = Fx.sticker(600, Color(0.45, 0.55, 0.62), false)["image"]
	var b64 := Marshalls.raw_to_base64(PhotoCapture.encode_jpeg(PhotoCapture.normalize(up)))
	var parts := ceili(b64.length() / 12288.0)
	for i in parts:
		c.act({"t": "upload", "job": job, "seq": i, "last": i == parts - 1, "data": b64.substr(i * 12288, 12288)})
	c.act({"t": "portrait", "job": job, "consent": {"lang": "en+sl", "text_version": PortraitConsent.TEXT_VERSION, "adult": true},
		"style": "sticker", "extra": "a red scarf"})
	var t0 := Time.get_ticks_msec()
	while pv.requests.waiting().size() < 4 and Time.get_ticks_msec() - t0 < 5000:
		for p: RefCounted in phones:
			await p.pump(0)
		await tree.process_frame
	if enc != null:
		enc.end_combat()


func _popup_shots() -> void:
	var hud: Object = tree.current_scene.get("hud")
	hud.call("open_player_requests")
	await _frames(15)
	ok = await _save("dm_players_requests_tab") and ok
	var popup: Object = hud.get("_pv_popup")
	popup.get("tabs").set("current_tab", 1)
	await _frames(15)
	ok = await _save("dm_players_seats_tab") and ok
	(popup as Window).hide()
	(popup as Node).queue_free()
	await _frames(5)
	hud.call("open_roll_request", PackedStringArray([str(_rows()[0]["id"])]))
	await _frames(15)
	ok = await _save("dm_roll_request") and ok
	var d: Window = hud.call("current_dialog")
	if d != null:
		d.hide()
	await _frames(5)


func _portrait_card() -> void:
	var seat := str(_rows()[2]["id"])
	pv.requests.approve("portrait:" + seat)
	var dlg: Object = pv.hub.portraits.job_of(seat).get("dialog")
	if dlg == null:
		ok = false
		return
	var t0 := Time.get_ticks_msec()
	while str(dlg.get("panel").call("blocker")) != "" and Time.get_ticks_msec() - t0 < 8000:
		await tree.process_frame
	var panel: Object = dlg.get("panel")
	(panel.get("attest_check") as CheckBox).button_pressed = true
	panel.call("approve", true)
	await _frames(10)
	ok = await _save("dm_phone_photo_card") and ok
	panel.call("generate")
	t0 = Time.get_ticks_msec()
	while panel.get("pipeline").get("keyed") == null and Time.get_ticks_msec() - t0 < 20000:
		await tree.process_frame
	panel.call("use_token")
	await _frames(10)
	ok = await _save("dm_phone_photo_review") and ok
	pv.requests.deny("portrait:" + seat)
	await _frames(5)


func _build_fixture(real_base: String) -> bool:
	for sub in ["map_library", "player_sprites", CharacterStore.FOLDER, "jobs"]:
		_remove_tree(fixture.path_join(sub))
	# The characters are new each time: so are their seats.
	if FileAccess.file_exists(fixture.path_join("player_seats.json")):
		DirAccess.remove_absolute(fixture.path_join("player_seats.json"))
	var lib := fixture.path_join("map_library")
	DirAccess.make_dir_recursive_absolute(lib.path_join(CATEGORY))
	SafeFiles.copy_file(real_base.path_join("map_library/config.json"), lib.path_join("config.json"))
	var src := real_base.path_join("map_library").path_join(CATEGORY)
	for f in [MAP, "config.json"]:
		SafeFiles.copy_file(src.path_join(f), lib.path_join(CATEGORY).path_join(f))
	var sprites := fixture.path_join("player_sprites")
	DirAccess.make_dir_recursive_absolute(sprites)
	for f in DirAccess.get_files_at(real_base.path_join("player_sprites")):
		if Array(SPRITE_PREFIXES).any(func(p: String) -> bool: return f.begins_with(p)):
			SafeFiles.copy_file(real_base.path_join("player_sprites").path_join(f), sprites.path_join(f))
	var da := DirAccess.open(fixture)
	for d in LINKED:
		if not DirAccess.dir_exists_absolute(fixture.path_join(d)) and da != null:
			da.create_link(real_base.path_join(d), fixture.path_join(d))
	return FileAccess.file_exists(sprites.path_join("Elf_Cleric2.png"))


## Refuses anything outside the fixture.
func _remove_tree(path: String) -> void:
	if not path.begins_with(fixture) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to


func _frames(n: int) -> void:
	for i in n:
		for p: RefCounted in phones:
			await p.pump(0)
		await tree.process_frame


func _save(name: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	var path := out_dir.path_join(name + ".png")
	var err := img.save_png(path)
	print("phone_shots: ", path if err == OK else "FAILED " + path)
	return err == OK
