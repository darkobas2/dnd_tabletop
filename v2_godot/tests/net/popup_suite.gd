extends RefCounted

## PlayerViewPopup checks, run by tests/net/test_popup.gd through run_suite().

const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"

var t # the test script (assertions.gd)
var S: Node
var PV: Node


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	PV = t.root.get_node("PlayerView")
	_setup()
	await _test_contract_and_layout()
	await _test_start_stop()
	await _test_settings()
	await _test_other_names()
	await _test_seats_tab()
	await _test_requests_tab()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


var base := ""


func _setup() -> void:
	base = t.sandbox_abs("popup")
	var lib := base.path_join("map_library")
	var map := lib.path_join("Forest/" + MAP_FILE)
	t.copy_file(t.fixture_file("map_library/Forest/" + MAP_FILE), map)
	t.copy_file(t.fixture_file("map_library/Forest/config.json"), lib.path_join("Forest/config.json"))
	t.copy_file(t.fixture_file("map_library/config.json"), lib.path_join("config.json"))
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.start_encounter(map, Vector2i.ZERO)
	PV.set_configured_port(18990)
	PV.set_autostart(false)
	PV.seats.path = base.path_join("player_seats.json")
	PV.join_cards_path = base.path_join("join_cards.html")


func _open() -> PlayerViewPopup:
	var host := Control.new()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	t.root.add_child(host)
	var p := PlayerViewPopup.new()
	host.add_child(p)
	p.popup_centered()
	await _frames(4)
	return p


func _texts(node: Node, out: PackedStringArray) -> PackedStringArray:
	if node is Label or node is LineEdit or node is Button:
		out.append(str(node.get("text")))
	for c in node.get_children():
		_texts(c, out)
	return out


func _test_contract_and_layout() -> void:
	t.section("popup contract and layout")
	var p := await _open()
	t.check(p is AcceptDialog and p.visible and p.title.contains("Player View"), "PlayerViewPopup.new() + add_child + popup_centered shows it")
	var win: Vector2i = t.root.get_visible_rect().size
	t.check(p.size.y <= win.y and p.size.x <= win.x, "the dialog fits the window (%s in %s)" % [p.size, win])
	t.check(p.size.y < 560, "...and is not taller than needed (%d px)" % p.size.y)
	t.check(p.get_ok_button().visible and p.get_ok_button().text == "Close", "the OK button says Close")
	var texts := _texts(p, PackedStringArray())
	t.check("\n".join(texts).contains("Stopped") and "\n".join(texts).contains("Start"), "stopped state: status + Start button")
	t.check("\n".join(texts).contains("Auto-start"), "auto-start checkbox present")
	var host := p.get_parent()
	p.get_ok_button().pressed.emit()
	await _frames(3)
	t.check(not is_instance_valid(p) or p.is_queued_for_deletion(), "pressing Close frees the popup")
	p = await _open()
	p.close_requested.emit()
	await _frames(3)
	t.check(not is_instance_valid(p) or p.is_queued_for_deletion(), "the window X frees it too")
	host.queue_free()
	await _frames(2)


func _test_start_stop() -> void:
	t.section("start / stop from the popup")
	var p := await _open()
	t.check(not PV.is_running(), "stopped before")
	p._on_toggle_pressed()
	await _frames(3)
	t.check(PV.is_running() and PV.get_port() == 18990, "Start hosts on the configured port (%d)" % PV.get_port())
	var texts := "\n".join(_texts(p, PackedStringArray()))
	t.check(texts.contains("Live on port 18990") and texts.contains("nobody connected"), "status line: live, nobody connected")
	t.check(texts.contains("http://") and texts.contains(":18990/") and texts.contains("Copy") and texts.contains("Open"), "URL rows with Copy/Open buttons")
	t.check(texts.contains("localhost:18990"), "the local address is mentioned")
	t.check(p._qr_rect.texture != null and p._qr_rect.texture.get_width() >= 200 and p._qr_url == PV.get_urls()[0] + "play", "a QR code for the first URL's /play (players pick their character)")
	t.check(not p._port_spin.editable, "the port cannot change while running")
	t.check(p.size.y <= t.root.get_visible_rect().size.y, "still fits the window while running (%s)" % p.size)
	# a client shows up in the status line
	var probe: RefCounted = load("res://tests/net/tcp_probe.gd").new(t)
	await probe.ws_connect(PV.get_port())
	await probe.ws_read_text()
	await _frames(3)
	t.check("\n".join(_texts(p, PackedStringArray())).contains("1 shared page"), "the status counts the shared page")
	var tv = load("res://tests/net/v2_client.gd").new(t)
	await tv.open(PV.get_port())
	tv.hello({"mode": "tv"})
	await tv.wait_type("state")
	await _frames(3)
	t.check(p._status_label.text.ends_with("1 shared page, 1 TV"), "...and a TV apart from the players: " + p._status_label.text)
	tv.close()
	probe.close()
	await _frames(6)
	t.check("\n".join(_texts(p, PackedStringArray())).contains("nobody connected"), "...and drops back to none")
	p._on_toggle_pressed()
	await _frames(3)
	t.check(not PV.is_running() and p._qr_rect.texture == null and p._port_spin.editable, "Stop: server down, QR gone, port editable")
	# a bind failure is shown
	var blocker := TCPServer.new()
	blocker.listen(18990)
	for i in 10:
		var b := TCPServer.new()
		b.listen(18991 + i)
		blocker.set_meta("b%d" % i, b)
	p._on_toggle_pressed()
	await _frames(3)
	t.check(not PV.is_running() and p._error_label.visible and p._error_label.text.contains("18990"), "a bind failure shows the error text: " + p._error_label.text)
	var last: Dictionary = S.encounter.log.get_entries()[-1]
	t.check(last["type"] == "info" and str(last["text"]).begins_with("Server error: "), "...and is written to the combat log (auto-start has no dialog open)")
	for i in 10:
		(blocker.get_meta("b%d" % i) as TCPServer).stop()
	blocker.stop()
	p.get_parent().queue_free()
	await _frames(2)


func _test_settings() -> void:
	t.section("settings")
	var p := await _open()
	p._autostart_check.button_pressed = true
	await _frames(1)
	t.check(PV.is_autostart() and bool(S.get_setting("player_view_autostart", false)), "the checkbox stores the auto-start setting")
	p._autostart_check.button_pressed = false
	p._port_spin.value = 18995
	await _frames(1)
	t.check(PV.get_configured_port() == 18995, "the port spin box stores the port")
	p._tunnel_check.button_pressed = true
	await _frames(2)
	var signin: Array = p.get_children().filter(func(n: Node) -> bool: return n is ApiKeyDialog)
	t.check(PV.is_tunnel_enabled() and signin.size() == 1 and (signin[0] as ApiKeyDialog).visible,
		"phones over the internet while signed out: the sign-in window opens by itself")
	t.check(p._tunnel_sign_in.visible, "and the Sign in… button stays beside the note")
	(signin[0] as ApiKeyDialog).hide()
	p._tunnel_check.button_pressed = false
	await _frames(2)
	t.check(not PV.is_tunnel_enabled() and not p._tunnel_sign_in.visible, "off again: no sign-in note")
	p.get_parent().queue_free()
	await _frames(2)


func _test_other_names() -> void:
	t.section("other names for this computer")
	var p := await _open()
	t.check(p._names_edit != null and p._names_edit.text == "" and not p._refused_label.visible, "an empty names field, no refusal notice")
	t.check(p._names_edit.tooltip_text.contains(PlayerViewGuard.machine_hostname() + ".local"), "the tooltip names <hostname>.local")
	p._on_toggle_pressed()
	await _frames(3)
	var probe: RefCounted = load("res://tests/net/tcp_probe.gd").new(t)
	await probe.connect_to(PV.get_port())
	var r: Dictionary = await probe.request("GET", "/", {"Host": "DM-Laptop.lan:%d" % PV.get_port()})
	probe.close()
	await _frames(2)
	t.check(r.get("status") == 403 and p._refused_label.visible and p._refused_label.text.contains("“dm-laptop.lan”"),
		"a refused browser shows up at once: " + p._refused_label.text)
	t.check(p.size.y <= t.root.get_visible_rect().size.y, "the dialog still fits the window (%s)" % p.size)
	p._names_edit.text = "http://DM-Laptop.lan:%d/, other.lan other.lan" % PV.get_port()
	p._apply_names()
	await _frames(2)
	t.check(PV.get_extra_hosts() == PackedStringArray(["dm-laptop.lan", "other.lan"]) and p._names_edit.text == "dm-laptop.lan, other.lan",
		"the field stores the normalized names: " + p._names_edit.text)
	t.check(not p._refused_label.visible, "the notice goes away once the name is allowed")
	probe = load("res://tests/net/tcp_probe.gd").new(t)
	await probe.connect_to(PV.get_port())
	r = await probe.request("GET", "/", {"Host": "dm-laptop.lan:%d" % PV.get_port()})
	probe.close()
	t.check(r.get("status") == 200, "...and that name now reaches the page")
	p._on_toggle_pressed()
	await _frames(2)
	p.get_parent().queue_free()
	await _frames(2)
	p = await _open()
	t.check(p._names_edit.text == "dm-laptop.lan, other.lan", "reopened: the field shows the saved names")
	p._names_edit.text = ""
	p._apply_names()
	t.check(PV.get_extra_hosts().is_empty(), "clearing the field clears the setting")
	p.get_parent().queue_free()
	await _frames(2)


func _test_seats_tab() -> void:
	t.section("Seats tab")
	var p := await _open()
	t.check(p.tabs.get_tab_count() == 3 and p.tabs.get_tab_title(1) == "Seats" and p.tabs.get_tab_title(2) == "Requests", "tabs: Connection | Seats | Requests")
	p.tabs.current_tab = 1
	await _frames(3)
	var tab: PlayersSeatsTab = p.seats_tab
	t.check(tab._stopped.visible and tab.rows.is_empty(), "stopped: the tab asks to start the player view first")
	t.check(tab._missing.visible and tab._missing.text.contains("Not characters yet") and tab._missing.text.contains("Elf Cleric"),
		"player creatures that are no characters are named, with where to fix it: " + tab._missing.text)
	p.get_parent().queue_free()
	await _frames(2)
	# the party becomes characters: a seat each
	var map: String = S.map_path
	CharacterStore.adopt_party(base.path_join("map_library"))
	S.start_encounter(map, Vector2i.ZERO)
	PV.start(18990)
	p = await _open()
	p.tabs.current_tab = 1
	tab = p.seats_tab
	tab.refresh()
	await _frames(3)
	t.check(tab.rows.size() == 5 and not tab._stopped.visible and not tab._missing.visible, "running: a row per character (%d)" % tab.rows.size())
	t.check(p.size.y <= t.root.get_visible_rect().size.y and p.size.x <= t.root.get_visible_rect().size.x, "the dialog fits the window (%s)" % p.size)
	var ids: Array = tab.rows.keys()
	var first: Dictionary = tab.rows[ids[0]]
	t.check((first["status"] as Label).text.contains("No phone yet"), "a seat without a phone says so: " + (first["status"] as Label).text)
	t.check((first["kick"] as Button).disabled, "Kick is off while no device is connected")
	(first["label_edit"] as LineEdit).text = "Ana"
	(first["label_edit"] as LineEdit).text_submitted.emit("Ana")
	t.check(PV.seats.get_seat(ids[0])["player_label"] == "Ana", "the player's name is saved with the seat")
	t.check(tab.base_pick.item_count >= 1 and tab.base_pick.get_item_text(tab.base_pick.selected) == PV.get_link_base(), "links use the chosen address")
	tab.open_pair(0)
	await _frames(2)
	t.check(tab.is_pairing() and tab.pair_seat() == ids[0] and tab._pair_link.text == PV.join_link(ids[0]) and tab._pair_qr.texture != null,
		"Pair phones: the first character's QR code and link")
	t.check(tab._pair_player.text == "Player: Ana" and tab._pair_name.text.contains("1 of 5"), "...with the player's name, 1 of 5")
	tab._step_pair(1)
	t.check(tab.pair_seat() == ids[1] and tab._pair_name.text.contains("2 of 5"), "Next ▶ shows the next character")
	tab._step_pair(-2)
	t.check(tab.pair_seat() == ids[4], "◀ from the first goes round to the last")
	tab.close_pair()
	t.check(not tab.is_pairing() and tab._scroll.visible, "Done goes back to the list")
	var phone = load("res://tests/net/v2_client.gd").new(t)
	await phone.open(PV.get_port())
	phone.hello({"mode": "player", "k": PV.seats.get_seat(ids[0])["token"], "dev": "Ana's phone"})
	await phone.wait_type("me")
	tab.refresh()
	await _frames(2)
	t.check((first["status"] as Label).text.contains("Connected on 1 device (Ana's phone 127.0.0.1)") and not (first["kick"] as Button).disabled,
		"the connected phone shows: " + (first["status"] as Label).text)
	(first["kick"] as Button).pressed.emit()
	t.check(await phone.wait_closed() == 4001, "Kick disconnects it (4001)")
	var old_token := str(PV.seats.get_seat(ids[0])["token"])
	tab._on_menu(ids[0], PlayersSeatsTab.MENU_REPAIR)
	await _frames(2)
	t.check(tab._confirm.visible and tab._confirm.dialog_text.contains("old link"), "New link asks first")
	tab._confirm.confirmed.emit()
	t.check(str(PV.seats.get_seat(ids[0])["token"]) != old_token, "...then makes a new one")
	tab._on_menu(ids[1], PlayersSeatsTab.MENU_LOCK)
	tab._on_menu(ids[1], PlayersSeatsTab.MENU_ONE_DEVICE)
	t.check(PV.seats.get_seat(ids[1])["locked"] == true and int(PV.seats.get_seat(ids[1])["max_devices"]) == 1, "the ⋯ menu pauses a phone and limits it to one device")
	tab.refresh()
	t.check((tab.rows[ids[1]]["status"] as Label).text.contains("paused") and (tab.rows[ids[1]]["status"] as Label).text.contains("one device only"),
		"...and the row says so")
	var path := tab.print_cards()
	var html := FileAccess.get_file_as_string(path)
	t.check(path != "" and html.count("<section class=\"card\">") == 5 and html.contains("Player: Ana") and FileAccess.get_unix_permissions(path) & 511 == 384,
		"Print join cards: a private page with 5 cards")
	t.check(path == base.path_join("join_cards.html"), "...written where PlayerView.join_cards_path says (%s)" % path)
	t.check(tab.cards_note.visible and tab.cards_note.text.contains(path), "...and where it was saved")
	tab.own_turn_check.button_pressed = true
	t.check(PV.is_move_own_turn(), "the own-turn switch (D25)")
	tab.own_turn_check.button_pressed = false
	tab.classic_pick.select(2)
	tab.classic_pick.item_selected.emit(2)
	t.check(PV.get_classic_moves() == "off" and tab._classic_note.text.contains("read only"), "the shared page can be made read only (D29)")
	tab.classic_pick.select(0)
	tab.classic_pick.item_selected.emit(0)
	t.check(PV.get_classic_moves() == "auto" and tab._classic_note.text.contains("may drag"), "...or left to the rule: " + tab._classic_note.text)
	# Remove seat: only for a character away from the open map (one on it always has a seat; New link replaces its link)
	var pm := (tab.rows[ids[2]]["menu"] as MenuButton).get_popup()
	t.check(pm.is_item_disabled(pm.get_item_index(PlayersSeatsTab.MENU_REMOVE)), "Remove seat is off for a character on the map")
	var token_2 := str(PV.seats.get_seat(ids[2])["token"])
	tab._confirm.hide()
	tab._on_menu(ids[2], PlayersSeatsTab.MENU_REMOVE)
	await _frames(2)
	t.check(not tab._confirm.visible and PV.seats.get_seat(ids[2])["token"] == token_2 and tab.cards_note.text.contains("New link"),
		"...asked anyway, it explains instead of making a new seat: " + tab.cards_note.text)
	var away: Dictionary = PV.seats.ensure("c_0a0a0a0a", "Away Character")
	tab.refresh()
	await _frames(2)
	pm = (tab.rows[away["id"]]["menu"] as MenuButton).get_popup()
	t.check(not pm.is_item_disabled(pm.get_item_index(PlayersSeatsTab.MENU_REMOVE)), "...and on for a seat of a character away from the map")
	tab._on_menu(str(away["id"]), PlayersSeatsTab.MENU_REMOVE)
	await _frames(2)
	t.check(tab._confirm.visible and tab._confirm.dialog_text.contains("stop working"), "Remove seat asks first")
	tab._confirm.confirmed.emit()
	tab.refresh()
	await _frames(2)
	t.check(PV.seats.get_seat(str(away["id"])).is_empty() and PV.seats.seat_for_character("c_0a0a0a0a").is_empty() and not tab.rows.has(away["id"]),
		"...then the seat is gone and stays gone")
	# a seat file failure is shown in the tab
	PV.seats.failed.emit("The player links could not be saved (disk full).")
	tab.refresh()
	t.check(tab._seat_error.visible and tab._seat_error.text.contains("disk full"), "a seat file failure is shown: " + tab._seat_error.text)
	p.get_parent().queue_free()
	await _frames(2)


func _test_requests_tab() -> void:
	t.section("Requests tab")
	var p := await _open()
	var tab: PlayersRequestsTab = p.requests_tab
	PV.hub.clear_dm_messages()
	tab.refresh()
	t.check(tab.count() == 0 and "\n".join(_texts(tab.list, PackedStringArray())).contains("Nothing yet."), "empty at first")
	var seat: Dictionary = PV.seats.list()[2]
	var phone = load("res://tests/net/v2_client.gd").new(t)
	await phone.open(PV.get_port())
	phone.hello({"mode": "player", "k": seat["token"]})
	await phone.wait_type("me")
	phone.act({"t": "roll", "check": {"kind": "skill", "key": "insight"}, "vis": "dm"})
	await phone.wait_type("ack")
	await _frames(3)
	var texts := "\n".join(_texts(tab.list, PackedStringArray()))
	t.check(tab.count() == 1 and texts.contains("Messages") and texts.contains("for you only: Insight"), "a roll for the DM only is listed: " + texts)
	t.check(p.tabs.get_tab_title(2) == "Requests (1)", "the tab counts it")
	p.tabs.current_tab = 2
	await _frames(3)
	t.check(p.tabs.get_tab_title(2) == "Requests" and tab.count() == 0, "seen: the count drops (it counts what waits and the unseen messages)")
	p.tabs.current_tab = 0
	await _frames(2)
	var pc: CreatureState = S.characters.creature_for(str(seat["character_id"]))
	var hp0 := pc.hp
	var mark: int = phone.got.size()
	var n: int = phone.act({"t": "hp", "op": "damage", "amount": 3})
	await phone.wait_ack(n, mark)
	await _frames(3)
	var yes := _button(tab.list, "✓")
	t.check(yes != null and "\n".join(_texts(tab.list, PackedStringArray())).contains("Waiting for you (1)"), "a damage request waits with ✓ / ✗")
	yes.pressed.emit()
	await _frames(3)
	t.check(pc.hp == hp0 - 3 and not "\n".join(_texts(tab.list, PackedStringArray())).contains("Waiting for you"), "✓ applies it; nothing waits any more")
	t.check(tab.status.text.ends_with("3 damage"), "the tab says what happened: " + tab.status.text)
	var undo := _button(tab.list, "↶ Undo")
	t.check(undo != null, "the approved change has Undo")
	undo.pressed.emit()
	await _frames(3)
	t.check(pc.hp == hp0 and _button(tab.list, "undone") != null, "Undo puts the HP back; the row says undone")
	for i in range(1, 14):
		n = phone.act({"t": "hp", "op": "temp", "amount": i, "base": i - 1})
		await phone.wait_ack(n)
	await _frames(3)
	var all := _button(tab.list, "Show all 14 changes")
	t.check(all != null and _count_buttons(tab.list, "↶ Undo") == PlayersRequestsTab.SHOWN_CHANGES, "the newest %d changes, then \"Show all 14 changes\"" % PlayersRequestsTab.SHOWN_CHANGES)
	all.pressed.emit()
	await _frames(3)
	t.check(_count_buttons(tab.list, "↶ Undo") == 13 and _button(tab.list, "Show all 14 changes") == null, "...every one the phones may still undo")
	S.encounter.set_temp_hp(pc.id, 0)
	phone.act({"t": "whisper", "text": "Can I talk to the innkeeper alone?"})
	await phone.wait_type("ack", phone.got.size())
	await _frames(3)
	var reply := _button(tab.list, "Reply…")
	t.check(reply != null, "a whisper gets Reply…")
	reply.pressed.emit()
	t.check(tab.reply_box.visible and tab.reply_label.text.begins_with("To "), "the reply line opens: " + tab.reply_label.text)
	tab.reply_edit.text = "Yes, after supper."
	mark = phone.got.size()
	t.check(tab.send_reply() and not tab.reply_box.visible, "sent")
	var back: Dictionary = await phone.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == "whisper" and m.get("from") == "DM", mark)
	t.check(back.get("text") == "Yes, after supper.", "the phone hears the answer")
	var d := tab.open_roll_request(PackedStringArray([str(seat["id"])]))
	await _frames(2)
	t.check(d.visible and d.chosen() == PackedStringArray([str(seat["id"])]), "Ask for a roll… opens with that character ticked")
	d.select("save", "WIS")
	d.dc_spin.value = 13
	d.vis_pick.select(2)
	mark = phone.got.size()
	t.check(d.ask(), "asked")
	var req: Dictionary = await phone.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == "roll_request", mark)
	t.check(req.get("label") == "Wisdom save" and req.get("vis") == "blind" and not req.has("dc"), "the phone gets a blind Wisdom save, no DC shown")
	t.check(tab.status.text.begins_with("Asked ") and tab.status.text.contains("a Wisdom save (DC 13)"), tab.status.text)
	d.hide()
	await _frames(3)
	var cancel := _button(tab.list, "Cancel")
	t.check(cancel != null and "\n".join(_texts(tab.list, PackedStringArray())).contains("Wisdom save →"), "the open request is listed")
	cancel.pressed.emit()
	await _frames(3)
	t.check(PV.requests.roll_requests().is_empty() and _button(tab.list, "Cancel") == null, "Cancel takes it back")
	PV.hub.clear_dm_messages()
	tab.refresh()
	t.check(PV.requests.messages().is_empty() and "\n".join(_texts(tab.list, PackedStringArray())).contains("Changes from phones"),
		"Clear empties the messages; the changes stay")
	phone.close()
	p.get_parent().queue_free()
	await _frames(2)
	await _test_seat_controls()


## The Seats tab's phone controls: what each phone may change, a message, photos for AI tokens, pausing every phone.
func _test_seat_controls() -> void:
	t.section("Seats tab: phone permissions, message, photos, pause")
	var p := await _open()
	p.tabs.current_tab = 1
	var tab: PlayersSeatsTab = p.seats_tab
	tab.refresh()
	await _frames(2)
	var id: String = tab.rows.keys()[0]
	var pm := (tab.rows[id]["menu"] as MenuButton).get_popup()
	var sub: PopupMenu = tab.rows[id]["policy"]["hp"]
	t.check(pm.get_item_text(PlayersSeatsTab._submenu_index(pm, sub)) == "Damage and healing: Ask me first", "the ⋯ menu shows the policy: " + pm.get_item_text(PlayersSeatsTab._submenu_index(pm, sub)))
	sub.id_pressed.emit(1)
	tab.refresh()
	t.check(PV.requests.seat_policy(id)["hp"] == "apply" and pm.get_item_text(PlayersSeatsTab._submenu_index(pm, sub)) == "Damage and healing: Apply at once"
		and sub.is_item_checked(1), "picking \"Apply at once\" changes the seat's policy")
	sub.id_pressed.emit(0)
	var phone = load("res://tests/net/v2_client.gd").new(t)
	await phone.open(PV.get_port())
	phone.hello({"mode": "player", "k": PV.seats.get_seat(id)["token"]})
	await phone.wait_type("me")
	tab._on_menu(id, PlayersSeatsTab.MENU_MESSAGE)
	await _frames(2)
	t.check(tab._message.visible and tab._message.title.contains("To "), "✉ Send a message…")
	tab._message_edit.text = "Check your notes."
	var mark: int = phone.got.size()
	t.check(tab.send_message(), "sent")
	var m: Dictionary = await phone.wait_for(func(x: Dictionary) -> bool: return x.get("t") == "event" and x.get("kind") == "whisper", mark)
	t.check(m.get("text") == "Check your notes.", "the phone gets it")
	tab._message.hide()
	var key := OS.get_environment(GeminiHttp.ENV_KEY)
	OS.set_environment(GeminiHttp.ENV_KEY, "")
	tab.portraits_check.button_pressed = true
	t.check(PV.is_portraits_enabled(), "the photo switch")
	t.check(tab._portraits_note.visible and tab._portraits_note.text.contains("no Gemini API key"), "...says why phones do not offer it: " + tab._portraits_note.text)
	OS.set_environment(GeminiHttp.ENV_KEY, "TEST-KEY-not-a-real-key")
	tab.refresh()
	t.check(not tab._portraits_note.visible, "...and nothing once a key is set")
	OS.set_environment(GeminiHttp.ENV_KEY, key)
	tab.portraits_check.button_pressed = false
	tab.pause_check.button_pressed = true
	var me: Dictionary = await phone.wait_for(func(x: Dictionary) -> bool: return x.get("t") == "me" and x["locked"] == true, mark)
	t.check(PV.is_paused() and not me.is_empty(), "pause every phone")
	tab.pause_check.button_pressed = false
	t.check(not PV.is_paused(), "...and back")
	phone.close()
	p.get_parent().queue_free()
	await _frames(2)


func _count_buttons(node: Node, text: String) -> int:
	var n := 1 if node is Button and (node as Button).text == text else 0
	for c in node.get_children():
		n += _count_buttons(c, text)
	return n


func _button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node
	for c in node.get_children():
		var b := _button(c, text)
		if b != null:
			return b
	return null
