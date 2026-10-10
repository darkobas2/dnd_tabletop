extends RefCounted

## Checks for tests/net/test_story_showings.gd (loaded at runtime: the Story panel and the dialogs run with the Session and
## PlayerView autoloads), on user://test_sandbox/story_showings: a campaign with two encounters, two seats, a TV and the
## phones as protocol clients.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const FOREST := "map_library/Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 19060
const SECRET_FLAG := "Harlan is the Redthorn spy"

var t # the test script (assertions.gd)
var S: Node
var PV: Node
var base := ""
var dir := ""
var e1_map := ""
var e2_map := ""
var e1_id := ""
var e2_id := ""
var mira := ""
var bran := ""
var seat_a := ""
var seat_b := ""
var tv: RefCounted
var phone_a: RefCounted
var phone_b: RefCounted
var panel: StoryPanel


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	PV = t.root.get_node("PlayerView")
	_setup()
	if t.check(PV.start(PORT) == OK, "the player view runs"):
		await _join_all()
		await _test_encounter_switch()
		await _test_stop_all()
		await _test_recap_privacy()
		await _test_hand_edited_recap()
		await _test_correction()
		await _test_order()
	for c: RefCounted in [tv, phone_a, phone_b]:
		if c != null:
			c.close()
	if panel != null:
		panel.queue_free()
	PV.handouts.stop_all()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""


func _setup() -> void:
	S.end_encounter()
	PV.handouts.stop_all()
	base = Fixture.build(t, "story_showings", false)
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
	var e1 := CampaignStore.add_encounter(dir, ch, "Goblin Ambush")
	var e2 := CampaignStore.add_encounter(dir, ch, "Crowfoot Hideout")
	e1_id = CampaignStore.encounter_id(ch, e1.get_file())
	e2_id = CampaignStore.encounter_id(ch, e2.get_file())
	e1_map = e1.path_join("WWR 1.1 Goblin Ambush.jpg")
	e2_map = e2.path_join("WWR 1.2 Crowfoot Hideout.jpg")
	t.copy_file(base.path_join(FOREST), e1_map)
	t.copy_file(base.path_join(FOREST), e2_map)
	CampaignStore.update_encounter(e1, {"map": e1_map.get_file(), "read_aloud": [{"title": "The trail", "text": "RA_TRAIL_TEXT"}]})
	CampaignStore.update_encounter(e2, {"map": e2_map.get_file(), "read_aloud": [{"title": "The cave", "text": "RA_CAVE_TEXT"}]})
	t.check(CampaignTracker.start_session(dir, PackedStringArray([mira, bran]), "2026-10-03") == OK, "a campaign, two encounters, session 1 runs")
	seat_a = str(PV.seats.ensure(mira, "Mira", "Ana")["id"])
	seat_b = str(PV.seats.ensure(bran, "Bran", "Luka")["id"])
	_open(e1_map)
	panel = StoryPanel.new()
	panel.show_dialog = func(d: Window) -> void:
		t.root.add_child(d)
		d.popup_centered()
	t.root.add_child(panel)
	_follow()


func _open(map: String) -> void:
	S.start_encounter(map, Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))


## The Story panel on the open map's campaign and encounter (as the HUD does on every encounter).
func _follow() -> void:
	panel.show_context(StoryPanel.context_for(S.map_path, ""), S.map_path)


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _pump(ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		for c: RefCounted in [tv, phone_a, phone_b]:
			await c.pump(0)
		await t.process_frame


func _join(seat_id: String) -> RefCounted:
	var c := V2.new(t)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": PV.seats.get_seat(seat_id)["token"], "inst": Crypto.new().generate_random_bytes(8).hex_encode(),
		"did": Crypto.new().generate_random_bytes(8).hex_encode(), "dev": "phone"})
	await c.wait_type("me")
	return c


func _join_all() -> void:
	tv = V2.new(t)
	await tv.open(PV.get_port())
	tv.hello({"mode": "tv"})
	await tv.wait_type("state")
	phone_a = await _join(seat_a)
	phone_b = await _join(seat_b)
	t.check(not tv.got.is_empty() and not phone_a.got.is_empty() and not phone_b.got.is_empty(), "the TV and two phones joined")


## The newest message of [param kind] client [param c] got from index [param from] on.
func _last(c: RefCounted, kind: String, from: int = 0) -> Dictionary:
	var list: Array = c.of_type(kind, from)
	return list.back() if not list.is_empty() else {}


## The TV's public handouts as its newest state lists them.
func _tv_handouts() -> String:
	return JSON.stringify(_last(tv, "state").get("handouts", []))


func _rows(box: ShowingNowBox) -> Array:
	return box.rows.get_children().filter(func(n: Node) -> bool: return n is HBoxContainer)


func _test_encounter_switch() -> void:
	t.section("a read-aloud text ends with its encounter; \"📨 Showing now\" lists the rest")
	t.check(panel.show_read_aloud(0), "Goblin Ambush: \"The trail\" read aloud to everyone")
	var letter := CampaignHandouts.add_text(dir, "Letter from Gunnar", "LETTER_TEXT")
	t.check(panel.show_handout(str(letter["id"])), "a campaign handout to everyone too")
	await _pump(400)
	t.check(_tv_handouts().contains("RA_TRAIL_TEXT") and _tv_handouts().contains("LETTER_TEXT"), "the TV shows both")
	await _frames(2)
	t.check(panel.showing_box.visible and _rows(panel.showing_box).size() == 2, "📨 Showing now lists both")
	_open(e2_map)
	_follow()
	await _pump(400)
	var ra1 := "%s%s:0" % [HandoutShow.READ_ALOUD_PREFIX, e1_id]
	t.check(PV.handouts.showing_of(ra1, dir).is_empty() and not PV.handouts.showing_of(str(letter["id"]), dir).is_empty(),
		"on to Crowfoot Hideout: the trail's text ends, the campaign handout stays")
	t.check(not _tv_handouts().contains("RA_TRAIL_TEXT") and _tv_handouts().contains("LETTER_TEXT"), "the TV no longer shows the old text")
	await _frames(2)
	var rows := _rows(panel.showing_box)
	t.check(rows.size() == 1 and (rows[0].get_child(0) as Label).text.contains("Letter from Gunnar"),
		"the Story panel on the new encounter still lists the letter, with ■")
	(rows[0].get_child(1) as Button).pressed.emit()
	await _pump(400)
	await _frames(2)
	t.check(PV.handouts.showing().is_empty() and not _last(tv, "state").has("handouts") and not panel.showing_box.visible,
		"■ takes it off the phones and the TV")
	t.check(panel.show_read_aloud(0), "Crowfoot Hideout: \"The cave\" read aloud")
	_open(e2_map)
	t.check(PV.handouts.showing().size() == 1, "the same encounter opened again keeps its text")
	_open(base.path_join(FOREST))
	t.check(PV.handouts.showing().is_empty(), "a library map ends it")
	_open(e2_map)
	_follow()


func _test_stop_all() -> void:
	t.section("■ Stop all")
	panel.show_read_aloud(0)
	var note := CampaignHandouts.add_text(dir, "Note", "NOTE_TEXT")
	panel.show_handout(str(note["id"]), PackedStringArray([seat_a]))
	await _frames(2)
	var rows := _rows(panel.showing_box)
	var who := HandoutShow.audience_text(PackedStringArray([seat_a]))
	t.check(rows.size() == 2 and (rows[0].get_child(0) as Label).text == "✉ Note · " + who
		and (rows[1].get_child(0) as Label).text == "📖 The cave · everyone", "two showings, the newest first, each with its audience")
	panel.showing_box.stop_all_btn.pressed.emit()
	await _pump(400)
	await _frames(2)
	t.check(PV.handouts.showing().is_empty() and not panel.showing_box.visible and not _tv_handouts().contains("RA_CAVE_TEXT")
		and not _last(phone_a, "me").has("handouts"), "everything is off the TV and Mira's phone")


func _test_recap_privacy() -> void:
	t.section("\"Previously…\": no NPC attitude or story flag reaches a phone or the TV")
	var npc := CampaignJournal.new_npc("Harlan West", "friendly")
	var hostile := npc.duplicate(true)
	hostile["attitude"] = "hostile"
	CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		p["npcs"] = [hostile]
		return p, CampaignJournal.npc_line(npc, hostile), "npc")
	CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary:
		p["flags"] = CampaignJournal.with_flag(p.get("flags"), SECRET_FLAG, true)
		return p, "%s: yes" % SECRET_FLAG, "flag")
	CampaignTracker.note(dir, "loot", "Found in Goblin Ambush: 25 gp")
	var d := SessionDialog.new()
	t.root.add_child(d)
	d.setup_end(dir)
	d.popup_centered()
	var draft := d.recap_edit.text
	t.check(draft.contains("Found in Goblin Ambush: 25 gp") and not draft.contains(SECRET_FLAG) and not draft.contains("hostile"),
		"■ End session drafts the recap without the flag or the attitude")
	d.get_ok_button().pressed.emit()
	await _frames(1)
	t.check(CampaignTracker.running(dir).is_empty(), "the DM ends the session without editing")
	_follow()
	var from := [tv.got.size(), phone_a.got.size(), phone_b.got.size()]
	var preview := panel.confirm_recap()
	var edit := preview.find_child("RecapText", true, false) as TextEdit if preview != null else null
	t.check(edit != null and edit.text == draft and preview.ok_button_text == "📨 Show to everyone",
		"📨 ▾ → Everyone on \"Previously…\" first shows the whole text")
	if preview == null:
		return
	preview.get_ok_button().pressed.emit()
	await _pump(500)
	t.check(_tv_handouts().contains("Found in Goblin Ambush: 25 gp") and _tv_handouts().contains("Previously… (session 1)"),
		"…then the TV shows it")
	var all := "\n".join(tv.texts) + "\n".join(phone_a.texts) + "\n".join(phone_b.texts)
	t.check(not all.contains(SECRET_FLAG) and not all.contains("is now hostile"),
		"no frame to the TV or either phone ever carried the flag or the attitude")
	t.check(tv.got.size() > from[0] and phone_a.got.size() > from[1] and phone_b.got.size() > from[2], "(all three got the recap's frames)")


func _test_hand_edited_recap() -> void:
	t.section("\"Previously…\" reads the recap the DM edited in the session file")
	var s := CampaignSessions.last(CampaignTracker.progress(dir))
	var path := SessionFile.path_of(dir, s)
	var text: String = t.read_text(path)
	var cut := text.find(SessionFile.RECAP)
	var end := text.find(SessionFile.NOTES)
	t.write_text(path, text.substr(0, cut) + SessionFile.RECAP + "\n\nHAND_EDITED_RECAP: they saved Silas.\n\n" + text.substr(end))
	var prev := StoryPanel.previously(CampaignTracker.progress(dir))
	t.check(str(prev.get("text", "")) == "HAND_EDITED_RECAP: they saved Silas.", "the Story panel's \"Previously…\" is the hand edit")
	var start := SessionDialog.new()
	t.root.add_child(start)
	start.setup_start(dir)
	var shown := start.find_children("*", "Label", true, false).any(func(l: Node) -> bool:
		return (l as Label).text.begins_with("HAND_EDITED_RECAP"))
	t.check(shown, "…and the ▶ Start session dialog's \"Previously\"")
	start.queue_free()
	var preview := panel.confirm_recap()
	var edit := preview.find_child("RecapText", true, false) as TextEdit if preview != null else null
	t.check(edit != null and edit.text == "HAND_EDITED_RECAP: they saved Silas.", "the preview starts from it")
	if edit == null:
		return
	edit.text = "SHORTER_RECAP: Silas is safe."
	var from: int = tv.got.size()
	preview.get_ok_button().pressed.emit()
	await _pump(500)
	var tv_now := JSON.stringify(_last(tv, "state", from).get("handouts", []))
	t.check(tv_now.contains("SHORTER_RECAP") and not tv_now.contains("HAND_EDITED_RECAP"), "what the DM left in the preview is what the TV shows")
	var kept := CampaignSessions.by_number(CampaignTracker.progress(dir), int(s["n"]))
	t.check(kept.get("recap") == "SHORTER_RECAP: Silas is safe." and SessionFile.sections(t.read_text(path)).get("recap") == "SHORTER_RECAP: Silas is safe.",
		"…kept as the session's recap, in progress.json and its file")
	PV.handouts.stop_all()


func _test_correction() -> void:
	t.section("a handout corrected while it shows")
	var page := HandoutsPage.new()
	page.show_dialog = func(_d: Window, _center: bool = true) -> void: pass
	t.root.add_child(page)
	page.open(dir)
	page.title_add.text = "Ransom note"
	var h := page.add_text_handout()
	page.text_edit_box.text = "Bring 100 gp to the mill. TYPO_VERSION"
	page.text_edit_box.text_changed.emit()
	page.flush_pending()
	t.check(page.show_to(str(h["id"]), PackedStringArray()), "shown to everyone")
	await _pump(400)
	var from: int = tv.got.size()
	page.text_edit_box.text = "Bring 100 gp to the mill. FIXED_VERSION"
	page.text_edit_box.text_changed.emit()
	page.flush_pending()
	await _pump(500)
	t.check(str(PV.handouts.showing_of(str(h["id"]), dir).get("text", "")).ends_with("FIXED_VERSION")
		and JSON.stringify(_last(tv, "state", from).get("handouts", [])).contains("FIXED_VERSION"), "the TV gets the corrected text")
	t.check(tv.of_type("event", from).filter(func(e: Dictionary) -> bool: return e.get("kind") == "handout").is_empty(),
		"…in place: nothing opens again")
	page.title_add.text = "For Mira"
	var own := page.add_text_handout()
	page.text_edit_box.text = "MIRA_TYPO"
	page.text_edit_box.text_changed.emit()
	page.flush_pending()
	page.show_to(str(own["id"]), PackedStringArray([seat_a]))
	await _pump(300)
	var fa: int = phone_a.got.size()
	page.title_edit.text = "For Mira only"
	page.title_edit.text_changed.emit(page.title_edit.text)
	page.text_edit_box.text = "MIRA_FIXED"
	page.text_edit_box.text_changed.emit()
	page.flush_pending()
	await _pump(500)
	var mine := JSON.stringify(_last(phone_a, "me", fa).get("handouts", []))
	t.check(mine.contains("MIRA_FIXED") and mine.contains("For Mira only"), "Mira's phone gets the corrected title and text")
	t.check(not "\n".join(phone_b.texts).contains("MIRA_") and not "\n".join(tv.texts).contains("MIRA_"), "Bran's phone and the TV never see it")
	await _frames(2)
	t.check(page.showing_box.visible and _rows(page.showing_box).size() == 2, "📒 Progress → Handouts lists what shows too")
	page.queue_free()
	PV.handouts.stop_all()


func _test_order() -> void:
	t.section("handouts shown within one second keep their order")
	for i in 3:
		PV.handouts.show({"id": "h_clue%d" % i, "title": "Clue %d" % i, "text": "CLUE_%d" % i}, "", PackedStringArray(), dir)
	await _pump(400)
	var list: Array = _last(tv, "state").get("handouts", [])
	var orders := list.map(func(e: Dictionary) -> int: return int(e.get("order", 0)))
	t.check(list.size() == 3 and orders[0] < orders[1] and orders[1] < orders[2], "every showing carries a growing order %s" % str(orders))
	PV.handouts.show({"id": "h_clue0", "title": "Clue 0", "text": "CLUE_0"}, "", PackedStringArray(), dir)
	await _pump(400)
	list = _last(tv, "state").get("handouts", [])
	var top := list.reduce(func(a: Dictionary, b: Dictionary) -> Dictionary:
		return a if int(a.get("order", 0)) > int(b.get("order", 0)) else b) as Dictionary
	t.check(str(top.get("title")) == "Clue 0", "shown again, a handout is the newest")
	PV.handouts.stop_all()
