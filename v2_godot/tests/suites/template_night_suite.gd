extends RefCounted

## A ready-made campaign played with phones on the sandbox of tests/test_template_night.gd: The Witchwood Road (2024
## rules) installed for four characters; a session started with their phones connected; the first read-aloud text on the
## phones and the TV; a handout of the template for one seat only; Burning Hands aimed on a phone at the SRD wolves,
## accepted, their saves rolled with the stat block's bonus; End encounter: the SRD XP, the template's loot recorded and
## split, a template quest done; the chapter's milestone, then a level-up sent from a phone and approved; an AI stand-in
## map (local mock) replacing an encounter's library map, which keeps its MD5; allies of The Red Mesa Run on the party's
## side (no XP, no defeated foes, never foes on the phones).

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const Mock := preload("res://tests/media/gemini_mock.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const PORT := 19072
const JOBS := "user://test_sandbox/template_night_jobs"
const NB2 := "gemini-3.1-flash-image"
const PARTY := [["mira", "Mira", "Ana", "Elf_Cleric2.png", "wizard"], ["tova", "Tova", "Bo", "Aasimar_Cleric.png", "cleric"],
	["pip", "Pip", "Nika", "Half_Elf_Bard.png", "bard"], ["bran", "Bran", "Luka", "Human_Fighter.png", "fighter"]]

var t # the test script (test_template_night.gd)
var S: Node
var PV: Node
var launcher: LauncherUI = null
var hud: TabletopHUD = null
var camp := ""
## CampaignScanner.encounters() of the campaign, in play order.
var encs: Array[Dictionary] = []
## "mira", "tova", "pip", "bran" -> character id
var ids := {}
## "mira", "tova", "pip", "bran" and "tv" -> socket
var phones := {}
var _did := 0


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	PV = t.root.get_node("PlayerView")
	S.end_encounter()
	CampaignRun.current = {}
	S.load_settings(t.sandbox_abs("template_night_settings.cfg"))
	S.set_setting("grid_autodetect", false)
	RecoveryStore.base_dir = t.sandbox_abs("template_night_recovery")
	PV.seats.path = t.sandbox_abs("template_night_seats.json")
	PV.seats.load_file()
	StandInJobs.dir_override = JOBS
	PortraitBudget.reset()
	if _install() and await _test_table_with_phones():
		await _test_read_aloud()
		await _test_handout()
		await _test_aimed_spell()
		await _test_end()
		await _test_milestone()
	if camp != "":
		await _test_stand_in()
		await _test_allies()
	for c: RefCounted in phones.values():
		c.close()
	PV.handouts.stop_all()
	PV.stop()
	if hud != null and is_instance_valid(hud):
		hud.queue_free()
	if launcher != null and is_instance_valid(launcher):
		launcher.queue_free()
	await _frames(2)
	S.end_encounter()
	CampaignRun.current = {}
	StandInJobs.dir_override = ""
	PortraitBudget.reset()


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


func _install() -> bool:
	t.section("The Witchwood Road installed for four characters (2024 rules)")
	var db := RulesDB.load_ruleset("srd-5.2.1")
	var party := []
	for row: Array in PARTY:
		Fixture.write_png(ConfigManager.get_base_dir().path_join("player_sprites").path_join(row[3]), 24, Color.STEEL_BLUE)
		var rec := CharacterBuilder.build(CharacterStore.new_id(), {"name": row[1], "player": row[2], "sprite": row[3],
			"species": "human", "background": "sage" if row[0] == "mira" else "acolyte", "class": row[4], "level": 1,
			"scores": {"STR": 10, "DEX": 14, "CON": 13, "INT": 15 if row[0] == "mira" else 10, "WIS": 13, "CHA": 12}}, db)
		if row[0] == "mira":
			rec["spells"] = {"wizard": {"cantrips": ["fire-bolt", "light", "mage-hand"], "spellbook": ["burning-hands",
				"magic-missile", "shield", "thunderwave", "sleep", "detect-magic"], "prepared": ["burning-hands", "magic-missile",
				"shield", "thunderwave"]}}
		rec["state"]["updated"] = CharacterStore.now_iso()
		ids[row[0]] = str(CharacterStore.create(rec).get("id", ""))
		party.append(ids[row[0]])
	var r := TemplateInstaller.install("witchwood-road", {"ruleset": "srd-5.2.1", "party": party})
	t.check(r["ok"] and int(r["party_size"]) == 4 and (r["warnings"] as PackedStringArray).is_empty(),
		"installed for the party of four (%s)" % (str(r["error"]) if not r["ok"] else "; ".join(r["warnings"])))
	if not r["ok"]:
		return false
	camp = str(r["dir"])
	encs = CampaignScanner.encounters(CampaignScanner.scan(camp))
	return encs.size() == 6


func _pc(key: String) -> CreatureState:
	return S.characters.creature_for(ids[key])


func _seat(key: String) -> String:
	return str(PV.seats.seat_for_character(ids[key]).get("id", ""))


func _phone(key: String) -> RefCounted:
	_did += 1
	var c := V2.new(t)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": str(PV.seats.get_seat(_seat(key)).get("token", "")), "inst": "%016x" % (0xe900 + _did),
		"did": "%016x" % (0xf900 + _did), "dev": "phone %d" % _did})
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


func _progress() -> Dictionary:
	return CampaignTracker.progress(camp)


func _test_table_with_phones() -> bool:
	t.section("the first encounter at the table, the party's phones connected, a session started")
	t.check(PV.start(PORT) == OK, "the player view runs on %d" % PV.get_port())
	launcher = load("res://scenes/launcher.tscn").instantiate()
	t.root.add_child(launcher)
	await _frames(3)
	var tab := launcher.campaign_tab
	tab.select_campaign(camp)
	await _frames(1)
	t.check(tab.select_encounter(str(encs[0]["id"])) and SafeFiles.is_link(str(encs[0]["map_path"])),
		"the Campaign tab shows Wolves at the Lantern Lodge on its linked library map")
	var err: Error = tab.start_selected()
	S.set_map_pixel_size(Vector2(ImageHeader.read_size(str(encs[0]["map_path"]))))
	await _frames(2)
	var enc: EncounterState = S.encounter
	var ok := err == OK and enc != null and PARTY.all(func(row: Array) -> bool: return _pc(row[0]) != null and _seat(row[0]) != "")
	t.check(ok, "Run: the table opens with the four characters, each with a seat")
	if not ok:
		return false
	hud = TabletopHUD.new()
	t.root.add_child(hud)
	await _frames(2)
	for row: Array in PARTY:
		phones[row[0]] = await _phone(row[0])
	var tv := V2.new(t)
	await tv.open(PV.get_port())
	tv.hello({"mode": "tv"})
	await tv.wait_type("state")
	phones["tv"] = tv
	tab.session_bar.open_start()
	await _frames(3)
	var d := tab.current_dialog() as SessionDialog
	t.check(d != null and PARTY.all(func(row: Array) -> bool: return (d.checks[ids[row[0]]] as CheckBox).button_pressed),
		"▶ Start session…: every player ticked, their phones connected")
	if d == null:
		return false
	d.get_ok_button().pressed.emit()
	await _frames(2)
	var running := CampaignTracker.running(camp)
	t.check(CampaignSessions.present_of(running).size() == 4, "session %d runs with the four of them" % int(running.get("n", 0)))
	return not running.is_empty()


func _test_read_aloud() -> void:
	t.section("the encounter's first read-aloud text on the phones and the TV")
	hud.story_ui.set_open(true)
	await _frames(2)
	var panel := hud.story_ui.panel
	var texts: Array = encs[0]["data"]["read_aloud"]
	t.check(panel.context.get("enc_id") == encs[0]["id"] and panel.read_box.get_child_count() == texts.size(),
		"the Story panel shows the template's read-aloud card (%d)" % texts.size())
	var marks := _marks()
	t.check(panel.show_read_aloud(0), "📨 Show to everyone")
	await _pump_all(500)
	var words := str(texts[0]["text"]).left(40)
	for key: String in ["mira", "tova", "pip", "bran", "tv"]:
		var st := _last(phones[key], "state", marks[key])
		t.check(JSON.stringify(st.get("handouts", [])).contains(words), "%s shows \"%s\"" % [key, texts[0]["title"]])
	var tl := CampaignSessions.timeline(CampaignTracker.running(camp)).filter(func(e: Dictionary) -> bool: return e.get("kind") == "read_aloud")
	t.check(tl.size() == 1, "the session's timeline notes it")
	PV.handouts.stop_all()
	await _pump_all(200)


func _test_handout() -> void:
	t.section("a handout of the template for one seat")
	var letter := {}
	for h: Dictionary in CampaignHandouts.list(camp):
		if h.get(TemplateInstaller.KEY) == "h-letter":
			letter = h
	t.check(not letter.is_empty() and letter["encounter"] == encs[1]["id"], "The Courier's Satchel is the campaign's handout, of The Fallen Oak")
	if letter.is_empty():
		return
	var marks := _marks()
	t.check(hud.story_ui.panel.show_handout(str(letter["id"]), PackedStringArray([_seat("tova")])), "📨 Only Tova")
	await _pump_all(500)
	var mine: Array = _last(phones["tova"], "me", marks["tova"]).get("handouts", [])
	t.check(JSON.stringify(mine).contains(str(letter["text"]).left(40)), "Tova's phone has its text")
	for key: String in ["mira", "pip", "bran", "tv"]:
		t.check(not _texts(key).contains(str(letter["title"])), "%s never sees it" % key)
	PV.handouts.stop_all()
	await _pump_all(200)


func _test_aimed_spell() -> void:
	t.section("Burning Hands aimed on Mira's phone at the SRD wolves")
	var enc: EncounterState = S.encounter
	var wolves: Array[CreatureState] = []
	for c in enc.creatures:
		if (c.extra.get(MonsterFields.KEY, {}) as Dictionary).get("id") == "wolf":
			wolves.append(c)
	t.check(wolves.size() == 5, "Greymuzzle and four wolves of the SRD stand on the map (%d)" % wolves.size())
	if wolves.is_empty():
		return
	var target := wolves[0]
	for w in wolves:
		if w.position.x > target.position.x:
			target = w
	var mira := _pc("mira")
	var spot := Vector2i(-1, -1)
	for dx in [-2, -1]:
		var cell := target.position + Vector2i(dx, 0)
		if not enc.has_wall(cell) and enc.creatures.all(func(c: CreatureState) -> bool: return c == mira or c.position != cell):
			spot = cell
			break
	t.check(spot.x >= 0 and enc.move_creature(mira.id, spot), "the DM moves Mira next to %s" % target.name)
	var from := Vector2(mira.position) + Vector2(0.5, 0.5)
	var rot := fposmod(roundf(rad_to_deg((Vector2(target.position) + Vector2(0.5, 0.5) - from).angle()) / 15.0) * 15.0, 360.0)
	var ack := await _act(phones["mira"], {"t": "cast", "spell": "burning-hands", "option": {"kind": "slot", "level": 1},
		"area": {"rotation": rot}})
	t.check(ack.get("ok") == true and ack.has("pid"), "the cone waits for the DM %s" % str(ack))
	var res: Dictionary = PV.requests.approve(str(ack.get("pid", "")))
	var fx: MapEffect = null
	for e in enc.effects:
		if e.name.begins_with("Burning Hands"):
			fx = e
	t.check(res.get("ok", false) and fx != null and fx.contains_point(Vector2(target.position) + Vector2(0.5, 0.5)),
		"Accept: the cone lands on the table over %s" % target.name)
	if fx == null:
		return
	hud.spells_ui.open_resolve(fx.id)
	await _frames(2)
	var d := hud.current_dialog() as ResolveSpellDialog
	var row := {}
	for r: Dictionary in (d.rows if d != null else []):
		if r["id"] == target.id:
			row = r
	var save: Variant = MonsterFields.save_bonus(target, "DEX")
	t.check(not row.is_empty() and save == 2 and (row["bonus"] as LineEdit).text == "+2" and not (row["bonus"] as LineEdit).editable
		and (row["bonus"] as LineEdit).tooltip_text.contains("stat block"), "Resolve: the wolf's DEX save +2 comes from its stat block")
	if d == null:
		return
	var before := enc.log.get_entries().size()
	d.roll_all_saves()
	var rolls := enc.log.get_entries().slice(before).filter(func(e: Dictionary) -> bool: return str(e["type"]) == "dice")
	t.check(not rolls.is_empty() and rolls.all(func(e: Dictionary) -> bool: return str(e["text"]).contains("1d20+2")),
		"Roll all: the wolves' saves are rolled 1d20+2 (%d)" % rolls.size())
	d.hide()
	enc.remove_effect(fx.id)


func _test_end() -> void:
	t.section("End encounter: the SRD XP, the template's loot, a quest")
	var enc: EncounterState = S.encounter
	var xp := 0
	for c in enc.creatures:
		var link: Dictionary = c.extra.get(MonsterFields.KEY, {})
		if not c.is_player and not c.is_ally() and not link.is_empty():
			xp += int(link.get("xp", 0))
			enc.damage(c.id, c.hp + 20)
	var db := RulesDB.load_ruleset("srd-5.2.1")
	t.check(xp == 5 * int(db.monster("wolf")["xp"]) and int(encs[0]["data"]["xp"]) == xp, "encounter.json's XP is the SRD's: %d" % xp)
	var tab := launcher.campaign_tab
	tab.detail.open_end()
	await _frames(2)
	var d := tab.current_dialog() as EndEncounterDialog
	if not t.check(d != null, "🏁 End encounter… opens"):
		return
	var road := ""
	for id: String in d.quest_checks:
		if (d.quest_checks[id] as CheckBox).text.contains("Clear the Witchwood Road"):
			road = id
	t.check(int(d.xp_spin.value) == xp and d.loot_check.visible and d.loot_check.button_pressed and d.loot_check.text.contains("30 sp")
		and d.loot_check.text.contains("Potion of Healing") and road != "" and not (d.quest_checks[road] as CheckBox).button_pressed
		and not d.award_check.button_pressed and not d.milestone_label.visible,
		"the dialog: %d XP, the loot found here ticked, the quest open, no milestone (no award)" % int(d.xp_spin.value))
	if road == "":
		return
	(d.quest_checks[road] as CheckBox).button_pressed = true
	d.get_ok_button().pressed.emit()
	await _frames(3)
	var p := _progress()
	var entry: Dictionary = p["encounters"].get(encs[0]["id"], {})
	t.check(entry.get("status") == "cleared" and int(entry.get("xp", 0)) == xp and (entry.get("defeated", []) as Array).size() == 5,
		"progress.json: cleared, %d XP, five wolves defeated" % int(entry.get("xp", 0)))
	var loot := CampaignLoot.entries(p.get("loot"))
	var coins: Dictionary = {}
	for e: Dictionary in loot:
		if CampaignLoot.is_coins(e):
			coins = e
	t.check(loot.size() == 3 and coins.get("coins") == {"sp": 30} and loot.all(func(e: Dictionary) -> bool:
		return e["found"].get("encounter") == encs[0]["id"] and e["holder"] == "") and (entry.get(CampaignRun.LOOT_IDS, []) as Array).size() == 3,
		"the template's loot is recorded: 30 sp, a Potion of Healing, a red-thread collar, found here, nobody's yet")
	var page := LootPage.new()
	t.root.add_child(page)
	page.open(camp, [{"id": encs[0]["id"], "title": encs[0]["title"]}] as Array[Dictionary])
	t.check(page.split(str(coins.get("id", ""))), "⚖ Split evenly")
	page.queue_free()
	var shares := CampaignLoot.entries(_progress().get("loot")).filter(func(e: Dictionary) -> bool: return CampaignLoot.is_coins(e))
	t.check(shares.size() == 4 and shares.all(func(e: Dictionary) -> bool: return e["coins"] == {"sp": 7, "cp": 5} and ids.values().has(e["holder"])),
		"30 sp split among the four playing: 7 sp 5 cp each")
	var quest: Dictionary = CampaignLoot.entries(_progress().get("quests"))[CampaignLoot.index_of(CampaignLoot.entries(_progress().get("quests")), road)]
	t.check(CampaignJournal.status_of(quest) == "done", "the quest Clear the Witchwood Road is done")
	var tl := CampaignSessions.timeline(CampaignTracker.running(camp)).map(func(e: Dictionary) -> String: return str(e["text"]))
	t.check(tl.any(func(s: String) -> bool: return s.begins_with("Found in Wolves at the Lantern Lodge: 30 sp"))
		and tl.has("Quest done: Clear the Witchwood Road"), "the session's timeline has the loot and the quest")
	t.check(CampaignRun.loot_waiting(camp, encs[0]).is_empty(), "the encounter's loot is recorded once")


func _test_milestone() -> void:
	t.section("the chapter's milestone: a level-up from Tova's phone, approved by the DM")
	var tab := launcher.campaign_tab
	t.check(tab.select_encounter(str(encs[1]["id"])), "The Fallen Oak, the chapter's last encounter")
	tab.detail.open_end()
	await _frames(2)
	var d := tab.current_dialog() as EndEncounterDialog
	if not t.check(d != null and d.milestone_label.visible and d.milestone_label.text.contains("level 2") and d.award_check.button_pressed,
			"End encounter names the milestone and awards it"):
		return
	d.get_ok_button().pressed.emit()
	await _frames(3)
	var a := tab.current_dialog() as XpAwardDialog
	if not t.check(a != null and a.award_kind == XpAwardDialog.MILESTONE and a.note_label.visible and a.note_label.text.contains("level 2")
			and a.chosen_ids().size() == 4, "the award opens on the milestone for the four characters"):
		return
	var tova: RefCounted = phones["tova"]
	var mark: int = tova.got.size()
	a.get_ok_button().pressed.emit()
	var me: Dictionary = await tova.wait_for(func(m: Dictionary) -> bool:
		var sheet: Dictionary = (m.get("character", {}) as Dictionary).get("sheet", {})
		return m.get("t") == "me" and int(sheet.get("levels_available", 0)) >= 1, mark, 8000)
	t.check(not me.is_empty(), "the milestone reaches Tova's phone: a level is available")
	if me.is_empty():
		return
	var ack := await _act(tova, {"t": "levelup", "base_rev": str(me["character"]["sheet"].get("levelup_rev", "")),
		"plan": {"class": "cleric", "hp": "fixed", "picks": {}}})
	var r: Dictionary = PV.requests.approve(str(ack.get("pid", "")))
	var level := CharacterModel.new(S.characters.live_record(ids["tova"])).total_level()
	t.check(ack.get("ok") == true and r.get("ok", false) and level == 2, "approved: Tova is a level 2 cleric (%d)" % level)


## A battle map as the model might paint it: soft ground and a few ponds, no grid lines.
static func _picture(w: int, h: int) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var img := Image.create(24, 16, false, Image.FORMAT_RGB8)
	for y in 16:
		for x in 24:
			var v := rng.randf_range(0.35, 0.75)
			img.set_pixel(x, y, Color(v * 0.8, v, v * 0.7))
	img.resize(w, h, Image.INTERPOLATE_CUBIC)
	return img


func _test_stand_in() -> void:
	t.section("an AI stand-in map replaces Puffcap Hollow's library map")
	var enc: Dictionary = CampaignScanner.encounters(CampaignScanner.scan(camp))[2]
	var old := str(enc["map_file"])
	var lib_file := str(t.library).path_join("Forest").path_join("Mushroom Village - 43x29.jpg")
	var md5 := FileAccess.get_md5(lib_file)
	var mock: RefCounted = Mock.new()
	if not t.check(await mock.call("start", t, t.sandbox_abs("template_night_mock")), "the Gemini mock runs (python3)"):
		return
	var p := StandInPipeline.new()
	p.jobs_dir = JOBS
	t.root.add_child(p)
	p.client.generate_timeout_s = 5.0
	await _frames(1)
	t.check(p.open_for(enc) == OK, "the AI map pipeline opens for the encounter")
	await p.refresh_models()
	var answer: String = t.sandbox_abs("template_night_answer.png")
	_picture(2528, 1696).save_png(answer)
	await mock.call("scenario", "png", answer)
	var box := {"gen": {}, "index": -2}
	p.generated.connect(func(r: Dictionary) -> void: box["gen"] = r)
	p.reviewed.connect(func(i: int) -> void: box["index"] = i)
	var err := p.start({"description": "A mushroom village in a dark wood.", "style": "painted", "cols": 30, "rows": 20,
		"model": NB2, "size": "2K", "confirmed_cost_usd": StandInCatalog.estimate_cost_usd(NB2, "2K")})
	var made := err == OK and await _wait(func() -> bool: return not (box["gen"] as Dictionary).is_empty() and int(box["index"]) >= 0, 30.0)
	t.check(made, "the mock's picture came and its grid was checked %s" % p.last_error)
	var saved: Dictionary = await p.accept("WWR", true) if made else {}
	p.queue_free()
	mock.call("stop")
	var data: Dictionary = CampaignStore.load_encounter(str(enc["path"])).get("data", {})
	var variants: Array = data.get("variants", [])
	t.check(saved.get("ok", false) and data.get("map") == saved.get("file") and (data.get("map_source", {}) as Dictionary).get("kind") == "ai"
		and not variants.is_empty() and variants[0]["file"] == old and SafeFiles.is_link(str(enc["path"]).path_join(old)),
		"\"Use this map\" instead of %s: the AI map is the encounter's map, the library map a variant, still a link" % old)
	t.check(FileAccess.get_md5(lib_file) == md5 and md5 != "", "the library file keeps its MD5")


func _test_allies() -> void:
	t.section("allies stay on the party's side (The Red Mesa Run)")
	var r := TemplateInstaller.install("the-red-mesa-run", {"ruleset": "srd-5.2.1"})
	if not t.check(r["ok"], "installed (%s)" % r["error"]):
		return
	var dir := str(r["dir"])
	var enc: Dictionary = {}
	for e in CampaignScanner.encounters(CampaignScanner.scan(dir)):
		if (e["data"]["creatures"] as Array).any(func(row: Dictionary) -> bool: return row.get(CreatureState.ALLY_KEY, false)):
			enc = e
	if not t.check(not enc.is_empty(), "an encounter with allies: %s" % enc.get("title", "none")):
		return
	var rows: Array[Dictionary] = CampaignRun.creature_rows(str(enc["path"]), enc["data"])["rows"]
	var ally_names := {}
	var xp := 0
	for row in rows:
		if row.get(CreatureState.ALLY_KEY, false):
			ally_names[row["name"]] = true
		else:
			xp += int(row[MonsterFields.KEY]["xp"]) * int(row["count"])
	t.check(not ally_names.is_empty() and rows.any(func(row: Dictionary) -> bool: return not row.has(CreatureState.ALLY_KEY)),
		"CampaignRun.creature_rows carries the ally key (%s)" % ", ".join(ally_names.keys()))
	t.check(int(enc["data"]["xp"]) == xp, "the encounter's XP leaves the allies out (%d)" % xp)
	var balance := EncounterBalance.evaluate({"party": PackedStringArray(), "ruleset": "srd-5.2.1"}, enc["data"], [])
	t.check(int(balance.get("xp", -1)) == xp, "…and so does its difficulty (%d XP)" % int(balance.get("xp", -1)))
	var tab := launcher.campaign_tab if launcher != null else null
	if tab == null:
		return
	tab.select_campaign(dir)
	await _frames(1)
	tab.select_encounter(str(enc["id"]))
	var marks := _marks()
	var err: Error = tab.start_selected()
	await _frames(2)
	var state: EncounterState = S.encounter
	var allies := state.creatures.filter(func(c: CreatureState) -> bool: return c.is_ally())
	var foes := state.creatures.filter(func(c: CreatureState) -> bool: return not c.is_ally() and not c.is_player)
	t.check(err == OK and not allies.is_empty() and allies.all(func(c: CreatureState) -> bool: return ally_names.has(CampaignRun._base_name(c.name))),
		"at the table the allies are allies (%d) among %d foes" % [allies.size(), foes.size()])
	await _pump_all(500)
	if phones.has("mira"):
		var snap: Dictionary = _last(phones["mira"], "state", marks["mira"]).get("snap", {})
		var on_phone := {}
		for c: Dictionary in snap.get("creatures", []):
			on_phone[c["id"]] = c.get(CreatureState.ALLY_KEY, false)
		t.check(allies.all(func(c: CreatureState) -> bool: return on_phone.get(c.id) == true)
			and foes.all(func(c: CreatureState) -> bool: return on_phone.get(c.id, true) == false),
			"the phones get them as allies, the others as foes")
	for c in state.creatures:
		state.damage(c.id, c.hp + 20)
	var summary := CampaignRun.summary(dir, enc)
	var defeated: PackedStringArray = summary["defeated"]
	var down: PackedStringArray = summary["allies_down"]
	t.check(defeated.size() == foes.size() and down.size() == allies.size() and not Array(defeated).any(func(n: String) -> bool:
		return ally_names.has(CampaignRun._base_name(n))) and str(summary["text"]).contains("allies down:"),
		"the summary: %s" % summary["text"])
	t.check(CampaignRun.end(dir, enc, {"status": "cleared", "defeated": Array(defeated), "allies_down": Array(down), "xp": xp}) == OK
		and (CampaignRun.progress_entry(dir, str(enc["id"])).get("defeated", []) as Array).size() == foes.size(),
		"progress.json counts only the foes as defeated")
	S.end_encounter()
