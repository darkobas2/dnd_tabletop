extends RefCounted

## The phones at the DM's table, run by tests/net/test_phone_hud.gd through run_suite().

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18985

var t # the test script (assertions.gd)
var S: Node
var PV: Node
var hud: TabletopHUD
var rows: Array = []


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	PV = t.root.get_node("PlayerView")
	var base: String = Fixture.build(t, "phone_hud", false)
	var lib := base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	PV.start(PORT)
	rows = PV.get_seat_rows().filter(func(r: Dictionary) -> bool: return not r.get("missing", false))
	hud = TabletopHUD.new()
	t.root.add_child(hud)
	await _frames(3)
	await _test_panel()
	await _test_attack_opens()
	await _test_token_menu()
	await _test_ping()
	await _test_messages()
	hud.queue_free()
	PV.stop()
	await _frames(2)
	S.end_encounter()
	ConfigManager.base_dir_override = ""


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _phone(i: int) -> RefCounted:
	var c = V2.new(t)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": str(PV.seats.get_seat(str(rows[i]["id"]))["token"])})
	await c.wait_type("me")
	return c


func _button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node
	for c in node.get_children():
		var b := _button(c, text)
		if b != null:
			return b
	return null


func _test_panel() -> void:
	t.section("the HUD's corner panel: one tap")
	var panel: PlayerRequestsPanel = hud.requests_panel
	t.check(panel != null and not panel.visible, "the panel waits, hidden")
	var a = await _phone(0)
	var pc: CreatureState = S.characters.creature_for(str(rows[0]["character_id"]))
	var hp0 := pc.hp
	var n: int = a.act({"t": "hp", "op": "damage", "amount": 4})
	await a.wait_ack(n)
	await _frames(3)
	t.check(panel.visible and panel.title_label.text.contains("1 waiting"), "a damage request shows it: " + panel.title_label.text)
	var vp := hud.root.get_viewport_rect().size
	var r := panel.get_global_rect()
	t.check(r.end.y <= vp.y and r.position.y > vp.y * 0.5 and absf(r.get_center().x - vp.x * 0.5) < 2.0, "bottom centre, inside the window (%s)" % r)
	var yes := _button(panel.list, "✓")
	t.check(yes != null and yes.theme_type_variation == &"LiveButton", "✓ in green")
	yes.pressed.emit()
	await _frames(3)
	t.check(pc.hp == hp0 - 4, "one tap applies it")
	t.check(panel.visible and _button(panel.list, "↶ Undo") != null and not panel.title_label.text.contains("waiting"), "the change stays a while with Undo")
	_button(panel.list, "↶ Undo").pressed.emit()
	await _frames(3)
	t.check(pc.hp == hp0, "Undo from the panel")
	panel.dismiss()
	t.check(not panel.visible, "✕ hides the changes shown")
	n = a.act({"t": "hp", "op": "heal", "amount": 2})
	await a.wait_ack(n)
	await _frames(3)
	t.check(panel.visible, "a new request brings it back")
	_button(panel.list, "✗").pressed.emit()
	await _frames(3)
	t.check(not panel.visible and pc.hp == hp0, "✗ declines it")
	for amount in [1, 2]:
		n = a.act({"t": "hp", "op": "damage", "amount": amount})
		await a.wait_ack(n)
	await _frames(3)
	var tall := panel.size.y
	panel.dismiss()
	await _frames(2)
	t.check(panel.visible and panel.folded and not panel.list.visible and panel.title_label.text.contains("2 waiting") and panel.size.y < tall * 0.6,
		"✕ folds it to its title line, still counting what waits (%d -> %d px)" % [tall, panel.size.y])
	n = a.act({"t": "hp", "op": "heal", "amount": 1})
	await a.wait_ack(n)
	await _frames(3)
	t.check(not panel.folded and panel.list.visible and panel.title_label.text.contains("3 waiting"), "something new unfolds it")
	panel.dismiss()
	await _frames(2)
	_button(panel, "▴").pressed.emit()
	await _frames(2)
	t.check(not panel.folded and panel.list.visible, "▴ unfolds it too")
	for w: Dictionary in PV.requests.waiting():
		PV.requests.deny(str(w["id"]))
	await _frames(3)
	t.check(not panel.visible and pc.hp == hp0, "declined, nothing left: hidden")
	PV.repair_seat(str(rows[3]["id"]))
	var lob = V2.new(t)
	await lob.open(PV.get_port())
	lob.hello({"mode": "lobby", "dev": "Tablet"})
	await lob.wait_type("lobby")
	lob.act({"t": "claim", "seat": str(rows[3]["id"])})
	await lob.wait_type("ack")
	await _frames(3)
	var allow := _button(panel.list, "✓ Allow")
	t.check(allow != null, "a phone asking for a character: Allow / Deny")
	allow.pressed.emit()
	var paired: Dictionary = await lob.wait_type("paired")
	t.check(not paired.is_empty(), "Allow sends it the key")
	panel.dismiss()
	hud.open_player_requests()
	await _frames(2)
	t.check(hud._pv_popup is PlayerViewPopup and (hud._pv_popup as PlayerViewPopup).tabs.current_tab == 2, "All… opens the Requests tab")
	hud._pv_popup.hide()
	await _frames(2)
	a.close()
	lob.close()


func _test_attack_opens() -> void:
	t.section("a player's attack opens for the DM")
	var panel: PlayerRequestsPanel = hud.requests_panel
	hud._pv_popup.hide()
	var enc: EncounterState = S.encounter
	var pc: CreatureState = S.characters.creature_for(str(rows[0]["character_id"]))
	var foe := CreatureState.create("Training Dummy", 50)
	foe.ac = 5
	foe.position = pc.position + Vector2i(1, 0)
	enc.add_creature(foe)
	var a = await _phone(0)
	var acks := []
	hud.open_hp_dialog([foe.id], &"damage")
	for d20 in [15, 12]:
		acks.append(await a.wait_ack(a.act({"t": "attack", "key": "unarmed", "target": foe.id, "d20": d20})))
	if not acks[0].get("ok", false):
		t.check(false, "the attack was refused: %s" % acks[0])
		return
	await _frames(3)
	t.check(not hud.current_dialog() is AttackDialog, "not over a window the DM has open")
	hud.current_dialog().hide()
	await _frames(2)
	panel.refresh()
	await _frames(2)
	var d := hud.current_dialog() as AttackDialog
	t.check(d != null and d.is_review() and d.target() == foe and d.d20_edit.text == "15", "then the first attack opens: target and roll filled in")
	var hp := foe.hp
	var deal := int(d.total_spin.value)
	d.get_ok_button().pressed.emit()
	await _frames(4)
	t.check(foe.hp == hp - deal and PV.requests.waiting().size() == 1, "confirmed: %d dealt" % deal)
	d = hud.current_dialog() as AttackDialog
	t.check(d != null and d.d20_edit.text == "12", "the next one opens")
	d.hide()
	await _frames(3)
	panel.refresh()
	await _frames(2)
	t.check(hud.current_dialog() == null and _button(panel.list, "Review…") != null, "Later: it waits in the panel and does not open again by itself")
	_button(panel.list, "Review…").pressed.emit()
	await _frames(2)
	d = hud.current_dialog() as AttackDialog
	t.check(d != null, "Review… opens it")
	PV.requests.deny(str(PV.requests.waiting()[0]["id"]))
	await _frames(4)
	t.check(hud.current_dialog() == null, "gone from the list: its window closes")
	enc.remove_creature(foe.id)
	panel.dismiss()


func _test_token_menu() -> void:
	t.section("the token menu asks for a roll")
	var pc: CreatureState = S.characters.creature_for(str(rows[1]["character_id"]))
	hud.open_token_menu(pc.id, Vector2(300, 300))
	await _frames(1)
	var m: PopupMenu = hud._menu
	var i := m.get_item_index(TabletopHUD.TM_ASK_ROLL)
	t.check(i >= 0 and not m.is_item_disabled(i), "a character's menu: 🎲 Ask for a roll…")
	m.id_pressed.emit(TabletopHUD.TM_ASK_ROLL)
	await _frames(2)
	var d := hud.current_dialog() as RollRequestDialog
	t.check(d != null and d.chosen() == PackedStringArray([str(rows[1]["id"])]), "the dialog opens with that character ticked")
	d.hide()
	await _frames(2)
	PV.stop()
	hud.open_token_menu(pc.id, Vector2(300, 300))
	await _frames(1)
	m = hud._menu
	t.check(m.is_item_disabled(m.get_item_index(TabletopHUD.TM_ASK_ROLL)), "the player view stopped: the item is off")
	m.hide()
	PV.start(PORT)
	await _frames(2)


func _test_messages() -> void:
	t.section("💬 messages button")
	var b: Button = hud.messages_button
	PV.requests.mark_read()
	hud._refresh_messages()
	t.check(b.visible and b.text == "💬", "shown while the player view runs, no count when all is read (%s)" % b.text)
	var phone = await _phone(0)
	phone.act({"t": "whisper", "text": "Can I sneak behind the bar?"})
	var t0 := Time.get_ticks_msec()
	while b.text == "💬" and Time.get_ticks_msec() - t0 < 3000:
		await t.process_frame
	t.check(b.text == "💬 1" and b.theme_type_variation == &"LiveButton", "a whisper lights it with a count (%s)" % b.text)
	hud.open_player_requests()
	await _frames(2)
	t.check(b.text == "💬", "reading it in the Requests tab clears the count (%s)" % b.text)
	var popup := hud._pv_popup as PlayerViewPopup
	t.check(popup != null and popup.tabs.current_tab == 2, "it opens the Requests tab")
	popup.hide()
	phone.close()
	await _frames(2)


func _test_ping() -> void:
	t.section("pings at the table")
	var layer := PingLayer.new()
	t.root.add_child(layer)
	var box: VBoxContainer = hud._toast_box
	PV.ping.emit(Vector2i(5, 6), "Mira")
	await _frames(2)
	var texts := box.get_children().map(func(c: Node) -> String: return (c.get_child(0) as Label).text)
	t.check(texts.has("📍 Mira points at (5, 6)"), "the HUD toasts it: %s" % str(texts))
	var geo: GridGeometry = S.encounter.geometry
	t.check(layer._pings.size() == 1 and layer._pings[0]["pos"] == geo.cell_center(Vector2i(5, 6)) and layer.is_processing(),
		"the 2D table draws rings on that cell")
	layer.queue_free()
	await _frames(1)
