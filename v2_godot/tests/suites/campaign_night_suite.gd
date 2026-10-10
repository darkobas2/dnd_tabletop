extends RefCounted

## A campaign night on user://test_sandbox/campaign_night: the party panel's ✨ New character opens the wizard with the
## campaign's rules (2014); the character, made with an AI token from the local mock, is written once and joins the
## campaign's party; its encounter runs with the party linked and the goblins hidden; the character's seat carries its
## player's name and its phone sees the 2014 sheet, the AI token and the portrait (gone once the player withdraws); the
## join card shows them; the next encounter keeps the phone; the level-up follows the campaign's rules; everything the
## night writes under BASE is git-ignored and no seat token or photo lands there.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const Fx := preload("res://tests/media/portrait_fixtures.gd")
const Mock := preload("res://tests/media/gemini_mock.gd")
const SynthCam := preload("res://tests/media/synthetic_camera.gd")
const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const PORT := 19040
const JOBS := "user://test_sandbox/portrait_jobs"
const FOREST_MAP := "map_library/Forest/Witchs Herbgarden - 32x22.jpg"
## What the DND repository ignores (its .gitignore): private data may only go there.
const IGNORED_DIRS: PackedStringArray = ["campaigns/", "_characters/", "_rules_custom/"]

var t # the test script (assertions.gd)
var S: Node
var PV: Node
var base := ""
var mock: RefCounted = null
var model_png := ""
var photo_jpg := ""
var launcher: LauncherUI = null
var camp := ""
var encounters: PackedStringArray = []
var cid := ""
var token_file := ""
var phone: RefCounted = null
## BASE file (relative) -> MD5 before the night.
var before := {}


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	PV = t.root.get_node("PlayerView")
	_setup()
	mock = Mock.new()
	var up: bool = await mock.call("start", t, t.sandbox_abs("mock"))
	t.check(up, "the Gemini mock runs (python3)")
	if up:
		await _test_new_character()
		if cid != "":
			await _test_run_with_phone()
		if phone != null:
			await _test_withdrawn_portrait()
			await _test_next_encounter()
		if cid != "":
			await _test_level_up_rules()
		_test_private_files()
	mock.call("stop")
	if phone != null:
		phone.close()
	PV.stop()
	if launcher != null and is_instance_valid(launcher):
		launcher.queue_free()
	S.end_encounter()
	CampaignRun.current = {}
	ConfigManager.base_dir_override = ""
	PortraitJobs.dir_override = ""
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


## The fixture tree, then a 2014 campaign with two encounters (two hidden goblins each); the settings, seats, cards and
## emergency copies live in the sandbox next to BASE, as user:// does at the table.
func _setup() -> void:
	S.end_encounter()
	CampaignRun.current = {}
	base = Fixture.build(t, "campaign_night", false)
	ConfigManager.base_dir_override = base
	RecoveryStore.base_dir = t.sandbox_abs("campaign_night_recovery")
	S.load_settings(t.sandbox_abs("campaign_night_settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = t.sandbox_abs("campaign_night_seats.json")
	PV.join_cards_path = t.sandbox_abs("campaign_night_cards.html")
	PortraitJobs.dir_override = JOBS
	PortraitBudget.reset()
	model_png = t.sandbox_abs("campaign_night_model.png")
	(Fx.sticker(512, PortraitPrompts.KEY_GREEN, false)["image"] as Image).save_png(model_png)
	photo_jpg = t.sandbox_abs("campaign_night_player.jpg")
	var f := FileAccess.open(photo_jpg, FileAccess.WRITE)
	f.store_buffer(Fx.jpeg_with_exif(SynthCam.draw_person(), "GPSFAKE"))
	f.close()
	_files(base, "", before)
	camp = CampaignStore.create_campaign({"title": "Witchwood Road", "code": "WWR", "ruleset": "srd-5.1", "advancement": "xp"})
	var chapter := CampaignStore.add_chapter(camp, "Goblin Trails")
	var i := 0
	for title: String in ["Goblin Ambush", "Crowfoot Hideout"]:
		i += 1
		var dir := CampaignStore.add_encounter(camp, chapter, title)
		var file := "WWR 1.%d %s.jpg" % [i, title]
		t.copy_file(base.path_join(FOREST_MAP), dir.path_join(file))
		CampaignStore.update_encounter(dir, {"map": file, "rights": "own", "creatures": [{"token": "Goblin.png", "name": "Goblin",
			"count": 2, "hp": 7, "ac": 15, "positions": [[3, 3], [4, 3]], "hidden": true}]})
		encounters.append(CampaignStore.encounter_id(chapter, dir.get_file()))
	t.check(camp != "" and encounters.size() == 2 and encounters[1] != "", "a 2014 campaign with two encounters")


func _pick(o: OptionButton, id: String) -> bool:
	for k in o.item_count:
		if str(o.get_item_metadata(k)) == id:
			o.select(k)
			return true
	return false


func _test_new_character() -> void:
	t.section("the party's new character: the campaign's rules, an AI token, written once")
	launcher = load("res://scenes/launcher.tscn").instantiate()
	t.root.add_child(launcher)
	await _frames(3)
	var tab := launcher.campaign_tab
	tab.select_campaign(camp)
	await _frames(1)
	var count := CharacterStore.list().size()
	tab.party.open_new_character()
	await _frames(2)
	var d := tab.current_dialog() as NewCharacterDialog
	t.check(d != null and d.visible and d.db().id == "srd-5.1" and not d.party_check.visible,
		"✨ New character opens the wizard with the campaign's 2014 rules")
	if d == null:
		return
	d.name_edit.text = "Tamsin"
	d.player_edit.text = "Ana"
	_pick(d.species_option, "dwarf")
	d._on_species_changed()
	_pick(d.lineage_option, "hill-dwarf")
	_pick(d.class_option, "fighter")
	d._on_class_changed()
	_pick(d.background_option, "acolyte")
	d._on_background_changed()
	d.show_step("token")
	d.set_token_mode(NewCharacterDialog.TOKEN_AI)
	var p := d.token_ui.ai_panel
	await _frames(1)
	var ready := p != null and await _wait(func() -> bool: return p.blocker() == "", 10.0)
	t.check(ready, "the AI token can be made here (a key, the model list, a real player_sprites folder)")
	if not ready:
		return
	p.attest(true)
	p.give_consent(PortraitConsent.record(PortraitConsent.BOTH, true, "Ana"))
	p.choose_file(photo_jpg)
	await mock.call("scenario", "png", model_png)
	p.approve(true)
	var made := p.generate() == OK and await _wait(func() -> bool:
		return not p.pipeline.is_busy() and p.pipeline.get_state() != PortraitPipeline.STATE_KEYING, 20.0)
	t.check(made and p.pipeline.keyed != null, "the AI token is made (local mock)")
	p.use_token()
	token_file = d.sprite_file()
	var id := d.character_id
	var messages: Array = []
	tab.message.connect(func(text: String, kind: StringName) -> void: messages.append([text, kind]))
	d.show_step("review")
	d.get_ok_button().pressed.emit()
	await _frames(3)
	var errors := messages.filter(func(m: Array) -> bool: return m[1] == &"error")
	t.check(CharacterStore.list().size() == count + 1 and errors.is_empty(), "Create writes the character once, without an error %s" % str(errors))
	var rec: Dictionary = CharacterStore.load_record(id)["data"]
	t.check(rec.get("ruleset") == "srd-5.1" and rec.get("sprite") == token_file and rec.get("player") == "Ana"
		and PortraitFiles.is_token_file(token_file) and FileAccess.file_exists(PortraitFiles.sprites_dir().path_join(token_file))
		and FileAccess.file_exists(PortraitFiles.portrait_path(id)), "a 2014 character showing its AI token %s, with its portrait" % token_file)
	t.check(_json(camp.path_join("campaign.json")).get("party") == [id] and Array(tab.campaign.get("party", [])) == [id],
		"…in the campaign's party")
	t.check(launcher.scanner.find_token(token_file, "player") != null and launcher.characters.any(func(r: Dictionary) -> bool:
		return r["id"] == id), "the launcher lists the character and its new token file")
	cid = id if rec.get("sprite") == token_file else ""


func _test_run_with_phone() -> void:
	t.section("the encounter runs with the party; the character's phone joins through its seat")
	t.check(PV.start(PORT) == OK, "the player view runs on %d" % PV.get_port())
	var tab := launcher.campaign_tab
	t.check(tab.select_encounter(encounters[0]), "the first encounter is selected")
	var err: Error = tab.start_selected()
	await _frames(2)
	var enc: EncounterState = S.encounter
	var c: CreatureState = S.characters.creature_for(cid) if enc != null else null
	t.check(err == OK and c != null and c.token_path.get_file() == token_file, "Run: the character's creature shows its AI token")
	if c == null:
		return
	var goblins := enc.creatures.filter(func(x: CreatureState) -> bool: return not x.is_player)
	t.check(goblins.size() == 2 and goblins.all(func(x: CreatureState) -> bool: return not x.is_visible), "the goblins start hidden")
	var seat: Dictionary = PV.seats.seat_for_character(cid)
	t.check(not seat.is_empty() and seat["player_label"] == "Ana", "a seat for the character, labelled with its player")
	phone = V2.new(t)
	await phone.open(PV.get_port())
	phone.hello({"mode": "player", "k": str(seat.get("token", "")), "inst": "00000000000c0a01", "did": "00000000000c0b01", "dev": "Ana's phone"})
	var me: Dictionary = await phone.wait_type("me")
	var ch: Dictionary = me.get("character", {})
	var sheet: Dictionary = ch.get("sheet", {})
	t.check(me.get("creature_id") == c.id and me.get("on_map") == true and ch.get("name") == "Tamsin" and sheet.get("edition") == "2014"
		and sheet.get("classes") == "Fighter 1" and sheet.get("player") == "Ana", "the phone: its character on the map, the 2014 sheet")
	var url := str(sheet.get("portrait", ""))
	t.check(url.begins_with("/portrait/%s?v=" % cid), "the sheet carries the AI portrait's URL: %s" % url)
	var r := await _fetch(url)
	t.check(r.get("status") == 200 and r.get("body") == FileAccess.get_file_as_bytes(PortraitFiles.portrait_path(cid)), "/portrait/<id>: the portrait")
	var st: Dictionary = await phone.wait_type("state")
	var shown: Array = (st.get("snap", {}) as Dictionary).get("creatures", [])
	var mine := shown.filter(func(x: Dictionary) -> bool: return x.get("id") == c.id)
	t.check(shown.size() == 1 and mine.size() == 1 and str(mine[0].get("token_url", "")).begins_with("/token/" + c.id),
		"the map shows the character, the hidden goblins stay hidden")
	r = await _fetch("/token/%s/original" % c.id)
	t.check(r.get("status") == 200 and r.get("body") == FileAccess.get_file_as_bytes(PortraitFiles.sprites_dir().path_join(token_file)),
		"the token is the AI token")
	var cards: String = PV.write_join_cards()
	var html := FileAccess.get_file_as_string(cards)
	t.check(cards != "" and not cards.begins_with(base + "/") and html.contains("Tamsin") and html.contains("Ana") and html.contains(str(seat["token"])),
		"the join card: the character, its player and its link, written outside BASE")


func _test_withdrawn_portrait() -> void:
	t.section("the player withdraws: the portrait leaves the phone")
	var from: int = phone.got.size()
	var err: Error = S.characters.edit(cid, func(r: Dictionary) -> Dictionary:
		r["portrait"]["consent"] = PortraitConsent.withdrawn(r["portrait"]["consent"])
		return r, "", "edit", true)
	t.check(err == OK, "the withdrawal is in the character file")
	var me: Dictionary = await phone.wait_for(func(m: Dictionary) -> bool:
		return m.get("t") == "me" and str((m.get("character", {}) as Dictionary).get("sheet", {}).get("portrait", "x")) == "", from, 9000)
	t.check(not me.is_empty(), "the phone's sheet drops the portrait")
	t.check((await _fetch("/portrait/" + cid)).get("status") == 404, "/portrait/<id>: 404 while the files wait for the DM's Delete")


func _test_next_encounter() -> void:
	t.section("the next encounter: the same phone follows its character")
	var seen: Array = phone.of_type("state")
	var first: Dictionary = seen.back() if not seen.is_empty() else {}
	S.end_encounter()
	await _frames(2)
	var tab := launcher.campaign_tab
	t.check(tab.select_encounter(encounters[1]), "the next encounter is selected")
	var from: int = phone.got.size()
	var err: Error = tab.start_selected()
	await _frames(2)
	var c: CreatureState = S.characters.creature_for(cid) if S.encounter != null else null
	var me: Dictionary = await phone.wait_for(func(m: Dictionary) -> bool:
		return m.get("t") == "me" and m.get("on_map") == true and c != null and m.get("creature_id") == c.id, from, 9000)
	var states: Array = phone.of_type("state", from)
	t.check(err == OK and not me.is_empty() and phone.close_code < 0, "the phone stays connected and sees its new creature")
	t.check(not states.is_empty() and states.back().get("map_id") != first.get("map_id"), "…on the new map")


func _test_level_up_rules() -> void:
	t.section("level-ups follow the campaign's rules")
	var d := LevelUpDialog.new()
	t.root.add_child(d)
	var opened := d.open_for(cid, S.characters)
	var features: Array = d.the_plan.get("features", [])
	t.check(opened and d.db.id == "srd-5.1" and d.the_plan.get("level") == 2 and "fighter-action-surge-1-use" in features
		and not "fighter-tactical-mind" in features, "the 2014 fighter's level 2: %s" % str(features))
	d.queue_free()
	await _frames(1)


func _test_private_files() -> void:
	t.section("private data stays in git-ignored places")
	var after := {}
	_files(base, "", after)
	var outside := PackedStringArray()
	for rel: String in after:
		if before.get(rel) != after[rel] and not _ignored(rel):
			outside.append(rel)
	t.check(outside.is_empty(), "every file the night wrote under BASE is git-ignored %s" % str(outside))
	var hits := []
	var seat: Dictionary = PV.seats.seat_for_character(cid) if cid != "" else {}
	for needle: String in [str(seat.get("token", "no seat")), "GPSFAKE"]:
		_scan(base, needle.to_utf8_buffer(), hits)
	t.check(not seat.is_empty() and hits.is_empty(), "no seat token and no photo in any file under BASE %s" % str(hits))
	var mode := FileAccess.get_unix_permissions(PV.seats.path)
	t.check(FileAccess.file_exists(PV.seats.path) and (mode & 63) == 0, "the seats file (outside BASE) is owner-only (no group or other bits)")


static func _ignored(rel: String) -> bool:
	for d in IGNORED_DIRS:
		if rel.begins_with(d):
			return true
	return rel.get_base_dir() == "player_sprites" and rel.get_file().begins_with("pc_") and rel.get_extension() == "png"


func _files(dir: String, rel: String, out: Dictionary) -> void:
	for f in DirAccess.get_files_at(dir):
		out[f if rel == "" else rel + "/" + f] = FileAccess.get_md5(dir.path_join(f))
	for sub in SafeFiles.subfolders(dir):
		_files(dir.path_join(sub), sub if rel == "" else rel + "/" + sub, out)


func _scan(dir: String, needle: PackedByteArray, hits: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		if Fx.find_bytes(FileAccess.get_file_as_bytes(dir.path_join(f)), needle) >= 0:
			hits.append(dir.path_join(f))
	for sub in SafeFiles.subfolders(dir):
		_scan(dir.path_join(sub), needle, hits)


func _json(path: String) -> Dictionary:
	var p := JsonCodec.parse(t.read_text(path))
	return p["data"] if p["ok"] and typeof(p["data"]) == TYPE_DICTIONARY else {}


func _fetch(path: String) -> Dictionary:
	var p := TcpProbe.new(t)
	await p.connect_to(PV.get_port())
	var r: Dictionary = await p.request("GET", path, {"Host": "127.0.0.1:%d" % PV.get_port()})
	p.close()
	return r
