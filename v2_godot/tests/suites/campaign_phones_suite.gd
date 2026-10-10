extends RefCounted

## Phones in a campaign night on user://test_sandbox/campaign_phones (ROADMAP §4 A4-A6 with B3 and B4): an AI stand-in
## map from the local Gemini mock for a campaign encounter, run from the Campaign tab with the party's phones (its exact
## grid on the phones and at /map, a phone moving its token there); the session's attendance from the connected seats
## (the ▶ Start ticks, a phone joining later marks its player present once); handouts to everyone and to one seat
## reaching exactly their phones (both devices of a seat and the TV; never another seat, a lobby phone or a re-paired
## link), also while the phones are paused; a Fireball aimed on a phone and accepted on the AI map; a milestone the DM
## awards at the table reaching a phone, which sends its level-up for the DM's approval.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const Mock := preload("res://tests/media/gemini_mock.gd")
const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const PORT := 19060
const JOBS := "user://test_sandbox/campaign_phones_jobs"
const NB2 := "gemini-3.1-flash-image"
const NOTES := "A forest road through tall pines; a fallen tree blocks the way and thick bushes line both sides."
const MAP_FILE := "WWR 1.1 Goblin Ambush - 30x20.jpg"

var t # the test script (assertions.gd)
var S: Node
var PV: Node
var base := ""
var mock: RefCounted = null
var launcher: LauncherUI = null
var camp := ""
var enc_dir := ""
var enc_id := ""
## "mira" (wizard 5), "tova", "pip", "bran" -> character id
var ids := {}
## The sockets: "mira" and "mira2" (one seat, two devices), "tova", "bran", "tv", "lobby".
var phones := {}
var _did := 0


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	PV = t.root.get_node("PlayerView")
	_setup()
	mock = Mock.new()
	var up: bool = await mock.call("start", t, t.sandbox_abs("campaign_phones_mock"))
	t.check(up, "the Gemini mock runs (python3)")
	if up and await _test_stand_in_map() and await _test_run_with_phones():
		await _test_attendance()
		await _test_handouts()
		await _test_aimed_spell()
		await _test_milestone()
	mock.call("stop")
	for c: RefCounted in phones.values():
		c.close()
	PV.handouts.stop_all()
	PV.stop()
	if launcher != null and is_instance_valid(launcher):
		launcher.queue_free()
	S.end_encounter()
	CampaignRun.current = {}
	ConfigManager.base_dir_override = ""
	StandInJobs.dir_override = ""
	PortraitBudget.reset()
	OS.unset_environment(GeminiHttp.ENV_KEY)


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _wait(cond: Callable, timeout_s: float) -> bool:
	var until := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while not cond.call():
		if Time.get_ticks_msec() > until:
			return false
		await t.process_frame
	return true


func _setup() -> void:
	S.end_encounter()
	CampaignRun.current = {}
	base = Fixture.build(t, "campaign_phones", false)
	ConfigManager.base_dir_override = base
	RecoveryStore.base_dir = t.sandbox_abs("campaign_phones_recovery")
	S.load_settings(t.sandbox_abs("campaign_phones_settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = t.sandbox_abs("campaign_phones_seats.json")
	PV.seats.load_file()
	StandInJobs.dir_override = JOBS
	PortraitBudget.reset()
	var db := RulesDB.load_ruleset("srd-5.2.1")
	var mira := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "player": "Ana", "sprite": "Elf_Cleric2.png",
		"species": "elf", "lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1},
		"class": "wizard", "subclass": "evoker", "level": 5,
		"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, db)
	mira["spells"] = {"wizard": {"cantrips": ["fire-bolt", "light", "mage-hand"], "spellbook": ["magic-missile", "shield",
		"fireball", "web", "misty-step", "detect-magic"], "prepared": ["magic-missile", "shield", "fireball", "web", "misty-step"]}}
	ids["mira"] = _create(mira)
	for row: Array in [["tova", "Tova", "Bo", "Aasimar_Cleric.png", "cleric"], ["pip", "Pip", "Nika", "Half_Elf_Bard.png", "bard"],
			["bran", "Bran", "Luka", "Human_Fighter.png", "fighter"]]:
		ids[row[0]] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": row[1], "player": row[2], "sprite": row[3],
			"species": "human", "background": "acolyte", "class": row[4], "level": 1,
			"scores": {"STR": 12, "DEX": 12, "CON": 14, "INT": 10, "WIS": 13, "CHA": 12}}, db))
	camp = CampaignStore.create_campaign({"title": "Witchwood Road", "code": "WWR",
		"party": [ids["mira"], ids["tova"], ids["pip"], ids["bran"]]})
	var ch := CampaignStore.add_chapter(camp, "Goblin Trails")
	enc_dir = CampaignStore.add_encounter(camp, ch, "Goblin Ambush", {"notes": NOTES,
		"read_aloud": [{"title": "The road", "text": "RA_ROAD_TEXT"}],
		"creatures": [{"token": "Goblin.png", "name": "Goblin", "count": 2, "hp": 7, "ac": 15, "positions": [[20, 9], [21, 9]]}]})
	enc_id = CampaignStore.encounter_id(ch, enc_dir.get_file())
	t.check(camp != "" and enc_dir != "" and ids.values().all(func(i: Variant) -> bool: return str(i) != ""),
		"a campaign with a party of four and an encounter without a map")


func _create(rec: Dictionary) -> String:
	rec["state"]["updated"] = CharacterStore.now_iso()
	return str(CharacterStore.create(rec).get("id", ""))


func _pc(key: String) -> CreatureState:
	return S.characters.creature_for(ids[key])


func _seat(key: String) -> String:
	return str(PV.seats.seat_for_character(ids[key]).get("id", ""))


func _phone(key: String) -> RefCounted:
	_did += 1
	var c := V2.new(t)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": str(PV.seats.get_seat(_seat(key)).get("token", "")), "inst": "%016x" % (0xc900 + _did),
		"did": "%016x" % (0xd900 + _did), "dev": "phone %d" % _did})
	await c.wait_type("me")
	return c


func _act(c: RefCounted, msg: Dictionary) -> Dictionary:
	var n: int = c.act(msg)
	return await c.wait_ack(n)


func _pump_all(ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		for c: RefCounted in phones.values():
			await c.pump(0)
		await t.process_frame


func _marks() -> Dictionary:
	var out := {}
	for k: String in phones:
		out[k] = (phones[k].got as Array).size()
	return out


func _last(c: RefCounted, kind: String, from: int = 0) -> Dictionary:
	var list: Array = c.of_type(kind, from)
	return list.back() if not list.is_empty() else {}


func _texts(key: String) -> String:
	return "\n".join(phones[key].texts as PackedStringArray)


func _fetch(path: String) -> Dictionary:
	var p := TcpProbe.new(t)
	await p.connect_to(PV.get_port())
	var r: Dictionary = await p.request("GET", path, {"Host": "127.0.0.1:%d" % PV.get_port()})
	p.close()
	return r


## A battle map as the model might paint it: soft ground and a few ponds, no grid lines.
static func _picture(w: int, h: int) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var img := Image.create(24, 16, false, Image.FORMAT_RGB8)
	for y in 16:
		for x in 24:
			var v := rng.randf_range(0.35, 0.75)
			img.set_pixel(x, y, Color(v * 0.85, v, v * 0.7))
	img.resize(w, h, Image.INTERPOLATE_CUBIC)
	for i in 3:
		var r := rng.randf_range(60.0, 140.0)
		var at := Vector2i(rng.randi_range(200, w - 200), rng.randi_range(200, h - 200))
		img.fill_rect(Rect2i(at - Vector2i(int(r), int(r)), Vector2i(int(r) * 2, int(r) * 2)), Color(0.2, 0.3, 0.45))
	return img


func _test_stand_in_map() -> bool:
	t.section("an AI stand-in map for the campaign encounter (local mock)")
	var p := StandInPipeline.new()
	p.jobs_dir = JOBS
	t.root.add_child(p)
	p.client.generate_timeout_s = 5.0
	await _frames(1)
	var enc := CampaignScanner.find_encounter(CampaignScanner.scan(camp), enc_id)
	t.check(p.open_for(enc) == OK, "the AI map pipeline opens for the encounter")
	await p.refresh_models()
	var answer: String = t.sandbox_abs("campaign_phones_answer.png")
	_picture(2528, 1696).save_png(answer)
	await mock.call("scenario", "png", answer)
	var box := {"gen": {}, "index": -2}
	p.generated.connect(func(r: Dictionary) -> void: box["gen"] = r)
	p.reviewed.connect(func(i: int) -> void: box["index"] = i)
	var err := p.start({"description": NOTES, "style": "painted", "cols": 30, "rows": 20, "model": NB2, "size": "2K",
		"confirmed_cost_usd": StandInCatalog.estimate_cost_usd(NB2, "2K")})
	var made := err == OK and await _wait(func() -> bool: return not (box["gen"] as Dictionary).is_empty() and int(box["index"]) >= 0, 30.0)
	t.check(made, "the mock's picture came and its grid was checked %s" % p.last_error)
	if not made:
		p.queue_free()
		return false
	var saved: Dictionary = await p.accept("WWR")
	p.queue_free()
	var data: Dictionary = CampaignStore.load_encounter(enc_dir).get("data", {})
	var source: Dictionary = data.get("map_source", {})
	var ok: bool = saved.get("ok", false) and saved.get("file") == MAP_FILE and data.get("map") == MAP_FILE and data.get("rights") == "ai" \
		and source.get("kind") == "ai"
	t.check(ok, "saved as the encounter's map \"%s\", rights ai (%s)" % [MAP_FILE, saved.get("error", "")])
	return ok


func _test_run_with_phones() -> bool:
	t.section("the encounter runs on its AI map with the party's phones")
	t.check(PV.start(PORT) == OK, "the player view runs on %d" % PV.get_port())
	launcher = load("res://scenes/launcher.tscn").instantiate()
	t.root.add_child(launcher)
	await _frames(3)
	var tab := launcher.campaign_tab
	tab.select_campaign(camp)
	await _frames(1)
	t.check(tab.select_encounter(enc_id) and tab.detail.selected_map_file() == MAP_FILE, "the Campaign tab shows the AI map")
	var err: Error = tab.start_selected()
	await _frames(2)
	var enc: EncounterState = S.encounter
	var ok := err == OK and enc != null and enc.geometry.cols == 30 and enc.geometry.rows == 20
	t.check(ok, "Run: the table opens on the AI map with its exact 30 × 20 grid")
	if not ok:
		return false
	ok = ["mira", "tova", "pip", "bran"].all(func(k: String) -> bool: return _pc(k) != null and _seat(k) != "")
	t.check(ok, "the party is on the map, each character with a seat")
	if not ok:
		return false
	phones["mira"] = await _phone("mira")
	phones["mira2"] = await _phone("mira")
	phones["tova"] = await _phone("tova")
	var tv := V2.new(t)
	await tv.open(PV.get_port())
	tv.hello({"mode": "tv"})
	await tv.wait_type("state")
	phones["tv"] = tv
	var lobby := V2.new(t)
	await lobby.open(PV.get_port())
	lobby.hello({"mode": "lobby", "dev": "a guest's phone"})
	await lobby.wait_type("lobby")
	phones["lobby"] = lobby
	t.check(PV.hub.seat_status(_seat("mira")).get("devices") == 2, "Mira's seat has two devices, Tova's one, a TV and a lobby phone")
	var snap: Dictionary = _last(phones["mira"], "state").get("snap", {})
	var cell := float(snap.get("grid_cell_px", 0.0))
	t.check(int(snap.get("map_width_sq", 0)) == 30 and int(snap.get("map_height_sq", 0)) == 20 and int(snap.get("map_width_px", 0)) == 2528
		and int(snap.get("map_height_px", 0)) == 1685 and absf(cell - 2528.0 / 30.0) < 0.01,
		"the phones get the AI map's exact grid (30 × 20 squares of %.2f px on 2528 × 1685)" % cell)
	var r := await _fetch("/map")
	t.check(r.get("status") == 200 and r.get("body") == FileAccess.get_file_as_bytes(enc_dir.path_join(MAP_FILE)), "/map serves the AI map")
	var c := _pc("mira")
	var to := c.position + Vector2i(1, 1)
	var ack := await _act(phones["mira"], {"t": "move", "id": c.id, "cell": [to.x, to.y]})
	t.check(ack.get("ok") == true and c.position == to, "Mira's phone moves her token on the AI map %s" % str(ack))
	return true


func _test_attendance() -> void:
	t.section("the session's attendance comes from the connected seats")
	# Bran's phone used his link once, three hours ago; Pip has no phone yet.
	var file: Dictionary = JSON.parse_string(t.read_text(PV.seats.path))
	for s: Dictionary in file["seats"]:
		if s["id"] == _seat("bran"):
			s["paired"] = true
			s["last_seen"] = Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system()) - 3 * 3600) + "Z"
	t.write_text(PV.seats.path, JSON.stringify(file, "\t"))
	PV.seats.load_file()
	var states := SessionAttendance.phones(PackedStringArray([ids["mira"], ids["tova"], ids["pip"], ids["bran"]]))
	t.check_eq(states, {ids["mira"]: "here", ids["tova"]: "here", ids["pip"]: "", ids["bran"]: "away"},
		"phones: Mira and Tova here, Bran's away for three hours, Pip has none")
	var tab := launcher.campaign_tab
	tab.session_bar.open_start()
	await _frames(3)
	var d := tab.current_dialog() as SessionDialog
	t.check(d != null and d.visible, "▶ Start session… opens")
	if d == null:
		return
	var box := func(key: String) -> CheckBox: return d.checks[ids[key]] as CheckBox
	t.check(box.call("mira").button_pressed and box.call("tova").button_pressed and box.call("pip").button_pressed
		and not box.call("bran").button_pressed, "ticked: the connected phones' players and Pip (no phone); Bran is not")
	t.check(box.call("mira").text.ends_with("📱") and box.call("bran").text.contains("not connected") and not box.call("pip").text.contains("📱"),
		"the names say whose phone is connected (%s / %s / %s)" % [box.call("mira").text, box.call("bran").text, box.call("pip").text])
	d.get_ok_button().pressed.emit()
	await _frames(2)
	var cur := CampaignTracker.running(camp)
	var present := CampaignSessions.present_of(cur)
	t.check(present.size() == 3 and not present.has(ids["bran"]), "session %d starts with Mira, Tova and Pip" % int(cur.get("n", 0)))
	phones["bran"] = await _phone("bran")
	await _frames(4)
	cur = CampaignTracker.running(camp)
	var lines := CampaignSessions.timeline(cur).filter(func(e: Dictionary) -> bool: return e.get("kind") == "attendance")
	t.check(CampaignSessions.present_of(cur).has(ids["bran"]) and lines.size() == 1 and str(lines[0]["text"]) == "Bran (Luka) joined on a phone",
		"Bran's phone joins: he is present, with a 👥 line in the timeline %s" % str(lines))
	t.check(t.read_text(SessionFile.path_of(camp, cur)).contains("Bran (Luka)"), "…and in the session's file")
	CampaignTracker.set_session(camp, int(cur["n"]), {"present": [ids["mira"], ids["tova"], ids["pip"]]})
	phones["bran"].close()
	await _wait(func() -> bool: return PV.hub.seat_status(_seat("bran")).get("devices") == 0, 3.0)
	phones["bran"] = await _phone("bran")
	await _frames(4)
	cur = CampaignTracker.running(camp)
	t.check(not CampaignSessions.present_of(cur).has(ids["bran"]), "the DM unticks him: his phone joining again changes nothing")
	await _pump_all(200)


func _test_handouts() -> void:
	t.section("handouts reach the right phones")
	var marks := _marks()
	var letter := CampaignHandouts.add_text(camp, "HANDOUT_ALL", "Meet me at the inn.")
	t.check(not HandoutShow.show(camp, letter).is_empty(), "the DM shows a letter to everyone")
	await _pump_all(500)
	for key: String in ["mira", "mira2", "tova", "bran", "tv"]:
		var st := _last(phones[key], "state", marks[key])
		var ev: Array = (phones[key].of_type("event", marks[key]) as Array).filter(func(e: Dictionary) -> bool: return e.get("kind") == "handout")
		t.check(JSON.stringify(st.get("handouts", [])).contains("HANDOUT_ALL") and ev.size() == 1, "%s: in the state, opened by an event" % key)
	t.check(not _texts("lobby").contains("HANDOUT_ALL"), "a lobby phone gets nothing")
	var pic: String = t.sandbox_abs("campaign_phones_pic.png")
	var img := Image.create(320, 200, false, Image.FORMAT_RGB8)
	img.fill(Color(0.5, 0.4, 0.3))
	img.save_png(pic)
	var map_h := CampaignHandouts.add_image(camp, pic, "HANDOUT_TOVA", enc_id)
	marks = _marks()
	t.check(not HandoutShow.show(camp, map_h, PackedStringArray([_seat("tova")])).is_empty(), "a picture for Tova only")
	await _pump_all(500)
	var mine: Array = _last(phones["tova"], "me", marks["tova"]).get("handouts", [])
	var url := str(mine[0].get("image", "")) if mine.size() == 1 else ""
	t.check(url.begins_with(PlayerHandouts.PREFIX) and mine[0]["title"] == "HANDOUT_TOVA", "Tova's \"me\" carries it with its picture")
	var key := url.substr(PlayerHandouts.PREFIX.length())
	for k: String in ["mira", "mira2", "bran", "tv", "lobby"]:
		t.check(not _texts(k).contains("HANDOUT_TOVA") and (key == "" or not _texts(k).contains(key)), "%s never sees it or its address" % k)
	t.check((await _fetch(url)).get("status") == 200, "its picture is served at its address")
	var note := CampaignHandouts.add_text(camp, "HANDOUT_MIRA", "The rune reads: north.")
	marks = _marks()
	HandoutShow.show(camp, note, PackedStringArray([_seat("mira")]))
	await _pump_all(500)
	t.check(["mira", "mira2"].all(func(k: String) -> bool:
		return JSON.stringify(_last(phones[k], "me", marks[k]).get("handouts", [])).contains("HANDOUT_MIRA")), "one seat, both its devices")
	t.check(not _texts("tova").contains("HANDOUT_MIRA") and not _texts("tv").contains("HANDOUT_MIRA"), "…and nobody else")
	PV.set_paused(true)
	marks = _marks()
	var late := CampaignHandouts.add_text(camp, "HANDOUT_PAUSED", "The bridge is out.")
	HandoutShow.show(camp, late)
	await _pump_all(500)
	t.check(["mira", "tova", "bran", "tv"].all(func(k: String) -> bool:
		return JSON.stringify(_last(phones[k], "state", marks[k]).get("handouts", [])).contains("HANDOUT_PAUSED")),
		"paused phones still get what the DM shows")
	PV.set_paused(false)
	var old_tova: RefCounted = phones["tova"]
	PV.repair_seat(_seat("tova"))
	t.check(await old_tova.wait_closed() == 4003, "Tova's link is re-paired: her old phone is closed")
	HandoutShow.show(camp, CampaignHandouts.add_text(camp, "HANDOUT_NEW_LINK", "Only for the new link."), PackedStringArray([_seat("tova")]))
	await _pump_all(300)
	t.check(not "\n".join(old_tova.texts as PackedStringArray).contains("HANDOUT_NEW_LINK"), "the old link never sees what follows")
	phones["tova"] = await _phone("tova")
	var me := _last(phones["tova"], "me")
	t.check(JSON.stringify(me.get("handouts", [])).contains("HANDOUT_NEW_LINK") and JSON.stringify(me.get("handouts", [])).contains("HANDOUT_TOVA"),
		"the new link's first \"me\" has both of Tova's handouts")
	var tl := CampaignSessions.timeline(CampaignTracker.running(camp)).filter(func(e: Dictionary) -> bool: return e.get("kind") == "handout")
	t.check(tl.size() == 5 and str(tl[1]["text"]) == "Handout \"HANDOUT_TOVA\" shown to Tova (Bo)",
		"the session's timeline names each audience %s" % str(tl.map(func(e: Dictionary) -> String: return str(e["text"]))))
	PV.handouts.stop_all()
	await _pump_all(300)


func _test_aimed_spell() -> void:
	t.section("a Fireball aimed on a phone, accepted on the AI map")
	var enc: EncounterState = S.encounter
	var goblin: CreatureState = null
	for c in enc.creatures:
		if c.name.begins_with("Goblin"):
			goblin = c
			break
	var caster := _pc("mira")
	var at := Vector2(goblin.position) + Vector2(0.5, 0.5) if goblin != null else Vector2.ZERO
	var marks := _marks()
	var ack := await _act(phones["mira"], {"t": "cast", "spell": "fireball", "option": {"kind": "slot", "level": 3},
		"area": {"center": [at.x, at.y]}})
	if ack.get("code") == "out_of_range":
		var near := Vector2(caster.position) + Vector2(4.5, 0.5)
		ack = await _act(phones["mira"], {"t": "cast", "spell": "fireball", "option": {"kind": "slot", "level": 3},
			"area": {"center": [near.x, near.y]}})
	t.check(ack.get("ok") == true and ack.has("pid"), "Fireball aimed on Mira's phone waits for the DM %s" % str(ack))
	await _pump_all(300)
	var ghosts: Array = PV.requests.ghosts()
	t.check(ghosts.size() == 1 and str(ghosts[0]["label"]) == "Mira – Fireball (3rd)", "the DM's table shows its ghost")
	for k: String in ["tova", "bran", "tv"]:
		t.check(not _texts(k).contains("Fireball"), "%s never hears of the aimed area" % k)
	var res: Dictionary = PV.requests.approve(str(ack.get("pid", "")))
	var fx: MapEffect = null
	for e in enc.effects:
		if e.name.begins_with("Fireball"):
			fx = e
	var used: Array = CharacterEdits.nine(S.characters.live_record(ids["mira"]).get("state", {}).get("slots_used"))
	t.check(res.get("ok", false) and fx != null and int(used[2]) == 1, "Accept: the area lands on the AI map, a 3rd-level slot spent")
	await _pump_all(400)
	for k: String in ["mira", "tova", "tv"]:
		var st := _last(phones[k], "state", marks[k])
		t.check(JSON.stringify(st.get("snap", {}).get("effects", [])).contains("Fireball"), "%s's map shows it now" % k)
	var logged: Array = enc.log.get_entries().filter(func(e: Dictionary) -> bool:
		return str(e.get("text", "")).contains("Fireball") and str((e.get("data", {}) as Dictionary).get("source", "")) == "player:" + _seat("mira"))
	t.check(not logged.is_empty(), "the combat log says the phone did it")


func _test_milestone() -> void:
	t.section("a milestone at the table: Tova's phone offers the level-up, the DM approves it")
	var tova: RefCounted = phones["tova"]
	var mark: int = tova.got.size()
	var d := XpAwardDialog.new()
	t.root.add_child(d)
	d.setup(S.characters, PackedStringArray([ids["tova"]]))
	d.set_kind(XpAwardDialog.MILESTONE)
	var lines := d.apply()
	d.queue_free()
	var me: Dictionary = await tova.wait_for(func(m: Dictionary) -> bool:
		var sheet: Dictionary = (m.get("character", {}) as Dictionary).get("sheet", {})
		return m.get("t") == "me" and int(sheet.get("levels_available", 0)) >= 1, mark, 8000)
	t.check(lines.size() == 1 and not me.is_empty(), "the milestone reaches Tova's phone: a level is available %s" % str(lines))
	if me.is_empty():
		return
	var rev := str(me["character"]["sheet"].get("levelup_rev", ""))
	var ack := await _act(tova, {"t": "levelup", "base_rev": rev, "plan": {"class": "cleric", "hp": "fixed", "picks": {}}})
	t.check(ack.get("ok") == true and ack.has("pid"), "her phone sends level 2 to the DM %s" % str(ack))
	var r: Dictionary = PV.requests.approve(str(ack.get("pid", "")))
	var level := CharacterModel.new(S.characters.live_record(ids["tova"])).total_level()
	t.check(r.get("ok", false) and level == 2, "approved: Tova is a level 2 cleric (%d)" % level)
