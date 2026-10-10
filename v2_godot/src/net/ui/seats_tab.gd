class_name PlayersSeatsTab
extends VBoxContainer

## The Players window's Seats tab: a row per seat (devices, link, QR, kick, re-pair, what its phone may change, a
## message), pairing, cards, move rules, phone photos and pausing every phone.

const THUMB_PX := 40
const QR_PX := 296
const MENU_REPAIR := 0
const MENU_LOCK := 1
const MENU_ONE_DEVICE := 2
const MENU_REMOVE := 3
const MENU_MESSAGE := 4
const CLASSIC_MODES: PackedStringArray = ["auto", "on", "off"]

var list_box: VBoxContainer
var pair_box: HBoxContainer
var base_pick: OptionButton
var own_turn_check: CheckBox
var portraits_check: CheckBox
var pause_check: CheckBox
var classic_pick: OptionButton
var cards_note: Label
## seat id -> {box, thumb, name, status, label_edit, kick, menu, art}
var rows := {}

var _scroll: ScrollContainer
var _options: VBoxContainer
var _stopped: Label
var _seat_error: Label
var _missing: Label
var _classic_note: Label
var _portraits_note: Label
var _pair_ids := PackedStringArray()
var _pair_index := 0
var _pair_qr: TextureRect
var _pair_name: Label
var _pair_player: Label
var _pair_status: Label
var _pair_link: LineEdit
var _thumbs: ThumbnailLoader
var _queued := false
var _confirm: ConfirmationDialog
var _message: ConfirmationDialog
var _message_edit: LineEdit
var _message_seat := ""


func _init() -> void:
	name = "Seats"
	add_theme_constant_override("separation", 8)


func _ready() -> void:
	_thumbs = ThumbnailLoader.new(THUMB_PX * 2)
	add_child(_thumbs)
	_thumbs.thumb_ready.connect(_on_thumb)
	_build()
	PlayerView.seats_changed.connect(queue_refresh)
	PlayerView.status_changed.connect(func(_r: bool, _u: PackedStringArray, _e: String) -> void: queue_refresh())
	refresh()


func _exit_tree() -> void:
	if PlayerView.seats_changed.is_connected(queue_refresh):
		PlayerView.seats_changed.disconnect(queue_refresh)


func queue_refresh() -> void:
	if not _queued:
		_queued = true
		refresh.call_deferred()


func _build() -> void:
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	add_child(top)
	top.add_child(PlayerViewPopup.dim_label("Links use"))
	base_pick = OptionButton.new()
	base_pick.focus_mode = Control.FOCUS_NONE
	base_pick.custom_minimum_size = Vector2(260, 0)
	base_pick.tooltip_text = "The address in the join links, QR codes and cards. A fixed address (a DHCP reservation) or <name>.local keeps printed cards working."
	base_pick.item_selected.connect(func(i: int) -> void:
		PlayerView.set_link_base(base_pick.get_item_text(i))
		_update_pair())
	top.add_child(base_pick)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(spacer)
	top.add_child(_button("📱 Pair phones…", "Show each character's QR code in turn, so the whole table joins in a minute", func() -> void: open_pair(0)))
	top.add_child(_button("🖨 Print join cards…", "A page of cards with each character's QR code and link, to print and hand out", print_cards))
	_stopped = PlayerViewPopup.dim_label("Start the player view (Connection tab) to hand out links.")
	_stopped.add_theme_color_override("font_color", PlayerViewPopup.COLOR_GOLD)
	add_child(_stopped)
	_seat_error = PlayerViewPopup.dim_label("")
	_seat_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_seat_error.custom_minimum_size = Vector2(600, 0)
	_seat_error.add_theme_color_override("font_color", PlayerViewPopup.COLOR_ERROR)
	_seat_error.visible = false
	add_child(_seat_error)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.custom_minimum_size = Vector2(0, 220)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	list_box = VBoxContainer.new()
	list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_box.add_theme_constant_override("separation", 6)
	_scroll.add_child(list_box)
	_missing = PlayerViewPopup.dim_label("")
	_missing.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_missing.custom_minimum_size = Vector2(600, 0)
	list_box.add_child(_missing)
	cards_note = PlayerViewPopup.dim_label("")
	cards_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cards_note.custom_minimum_size = Vector2(600, 0)
	cards_note.visible = false
	add_child(cards_note)
	_options = VBoxContainer.new()
	_options.add_theme_constant_override("separation", 6)
	add_child(_options)
	own_turn_check = CheckBox.new()
	own_turn_check.text = "Players move their tokens only on their own turn (in a fight)"
	own_turn_check.tooltip_text = "On phones and on the shared page. Off: players move their own tokens any time, as on the table. The DM always moves everything."
	own_turn_check.focus_mode = Control.FOCUS_NONE
	own_turn_check.add_theme_icon_override("unchecked", PlayerViewPopup.check_icon(false))
	own_turn_check.add_theme_icon_override("checked", PlayerViewPopup.check_icon(true))
	own_turn_check.toggled.connect(func(on: bool) -> void: PlayerView.set_move_own_turn(on))
	_options.add_child(own_turn_check)
	var classic := HBoxContainer.new()
	classic.add_theme_constant_override("separation", 8)
	_options.add_child(classic)
	classic.add_child(PlayerViewPopup.dim_label("The shared page (/) may move player tokens"))
	classic_pick = OptionButton.new()
	classic_pick.focus_mode = Control.FOCUS_NONE
	for t in ["until every character has a phone", "always", "never (read only)"]:
		classic_pick.add_item(t)
	classic_pick.item_selected.connect(func(i: int) -> void:
		PlayerView.set_classic_moves(CLASSIC_MODES[i])
		_update_classic_note())
	classic.add_child(classic_pick)
	_classic_note = PlayerViewPopup.dim_label("")
	classic.add_child(_classic_note)
	portraits_check = _option("Players may send a photo for an AI token (you approve every paid call)",
		"Their phone offers \"AI token from a photo\": consent, the photo, then your request card with the price.",
		func(on: bool) -> void:
			PlayerView.set_portraits_enabled(on)
			_update_portraits_note())
	_portraits_note = PlayerViewPopup.dim_label("")
	_portraits_note.add_theme_color_override("font_color", PlayerViewPopup.COLOR_ERROR)
	_portraits_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_portraits_note.custom_minimum_size = Vector2(560, 0)
	_portraits_note.visible = false
	_options.add_child(_portraits_note)
	pause_check = _option("Pause every phone (they show the table but cannot act)", "Not remembered: the next start lets them act again.",
		func(on: bool) -> void: PlayerView.set_paused(on))
	_build_pair()
	_confirm = ConfirmationDialog.new()
	_confirm.ok_button_text = "Make a new link"
	add_child(_confirm)
	_message = ConfirmationDialog.new()
	_message.ok_button_text = "Send"
	_message_edit = LineEdit.new()
	_message_edit.max_length = PlayerDesk.MAX_WHISPER
	_message_edit.custom_minimum_size = Vector2(420, 0)
	_message_edit.placeholder_text = "Only this player's phone sees it"
	_message_edit.text_submitted.connect(func(_t: String) -> void:
		_message.hide()
		send_message())
	_message.add_child(_message_edit)
	_message.register_text_enter(_message_edit)
	_message.confirmed.connect(send_message)
	add_child(_message)


func _build_pair() -> void:
	pair_box = HBoxContainer.new()
	pair_box.add_theme_constant_override("separation", 18)
	pair_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pair_box.visible = false
	add_child(pair_box)
	move_child(pair_box, _scroll.get_index())
	var frame := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color.WHITE
	sb.set_corner_radius_all(6)
	frame.add_theme_stylebox_override("panel", sb)
	frame.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	pair_box.add_child(frame)
	_pair_qr = TextureRect.new()
	_pair_qr.custom_minimum_size = Vector2(QR_PX, QR_PX)
	_pair_qr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_pair_qr.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	_pair_qr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	frame.add_child(_pair_qr)
	var side := VBoxContainer.new()
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.add_theme_constant_override("separation", 8)
	pair_box.add_child(side)
	_pair_name = Label.new()
	_pair_name.add_theme_font_size_override("font_size", 24)
	_pair_name.add_theme_color_override("font_color", PlayerViewPopup.COLOR_TEXT)
	side.add_child(_pair_name)
	_pair_player = PlayerViewPopup.dim_label("")
	side.add_child(_pair_player)
	_pair_status = Label.new()
	_pair_status.add_theme_font_size_override("font_size", 15)
	side.add_child(_pair_status)
	var how := PlayerViewPopup.dim_label("The player scans this with the phone camera; the page opens with this character's sheet. Keep the link private: it is the key to the character.")
	how.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	how.custom_minimum_size = Vector2(300, 0)
	side.add_child(how)
	_pair_link = LineEdit.new()
	_pair_link.editable = false
	_pair_link.add_theme_color_override("font_uneditable_color", PlayerViewPopup.COLOR_TEXT)
	side.add_child(_pair_link)
	var nav := HBoxContainer.new()
	nav.add_theme_constant_override("separation", 8)
	side.add_child(nav)
	nav.add_child(_button("◀ Previous", "", func() -> void: _step_pair(-1)))
	nav.add_child(_button("Next ▶", "", func() -> void: _step_pair(1)))
	nav.add_child(_button("Copy link", "", func() -> void: DisplayServer.clipboard_set(_pair_link.text)))
	nav.add_child(_button("Done", "", close_pair))


func refresh() -> void:
	_queued = false
	if not is_inside_tree():
		return
	var running: bool = PlayerView.is_running()
	_stopped.visible = not running
	var err: String = PlayerView.get_seat_error()
	_seat_error.text = err
	_seat_error.visible = err != ""
	if running:
		PlayerView.sync_seats()
	var bases: PackedStringArray = PlayerView.get_link_bases()
	base_pick.clear()
	for b in bases:
		base_pick.add_item(b)
	var chosen: String = PlayerView.get_link_base()
	for i in base_pick.item_count:
		if base_pick.get_item_text(i) == chosen:
			base_pick.select(i)
	base_pick.disabled = not running
	own_turn_check.set_pressed_no_signal(PlayerView.is_move_own_turn())
	portraits_check.set_pressed_no_signal(PlayerView.is_portraits_enabled())
	_update_portraits_note()
	pause_check.set_pressed_no_signal(PlayerView.is_paused())
	classic_pick.select(maxi(0, CLASSIC_MODES.find(PlayerView.get_classic_moves())))
	_update_classic_note()
	var seen := {}
	var missing := PackedStringArray()
	var i := 0
	for row: Dictionary in PlayerView.get_seat_rows():
		if row.get("missing", false):
			missing.append(str(row["name"]))
			continue
		var id := str(row["id"])
		seen[id] = true
		if not rows.has(id):
			rows[id] = _make_row(id)
		var r: Dictionary = rows[id]
		list_box.move_child(r["box"], i)
		i += 1
		_fill_row(r, row, running)
	for id: String in rows.keys():
		if not seen.has(id):
			(rows[id]["box"] as Node).queue_free()
			rows.erase(id)
	list_box.move_child(_missing, list_box.get_child_count() - 1)
	_missing.visible = not missing.is_empty()
	_missing.text = "Not characters yet, so no phone link: %s. Create or adopt them in the launcher's Characters tab." % ", ".join(missing)
	if rows.is_empty() and missing.is_empty():
		_missing.visible = true
		_missing.text = "No player characters on this map."
	_update_pair()


func _make_row(id: String) -> Dictionary:
	var box := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = PlayerViewPopup.COLOR_SURFACE
	sb.border_color = PlayerViewPopup.COLOR_BORDER
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(6)
	box.add_theme_stylebox_override("panel", sb)
	list_box.add_child(box)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	box.add_child(h)
	var thumb := TextureRect.new()
	thumb.custom_minimum_size = Vector2(THUMB_PX, THUMB_PX)
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	h.add_child(thumb)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.add_theme_constant_override("separation", 0)
	h.add_child(texts)
	var nm := Label.new()
	nm.add_theme_font_size_override("font_size", 15)
	nm.add_theme_color_override("font_color", PlayerViewPopup.COLOR_TEXT)
	nm.clip_text = true
	texts.add_child(nm)
	var status := Label.new()
	status.add_theme_font_size_override("font_size", 12)
	status.clip_text = true
	texts.add_child(status)
	var label_edit := LineEdit.new()
	label_edit.placeholder_text = "Player"
	label_edit.custom_minimum_size = Vector2(110, 0)
	label_edit.tooltip_text = "Who plays this character (shown on the cards)"
	label_edit.add_theme_stylebox_override("normal", PlayerViewPopup.inset_box())
	label_edit.text_submitted.connect(func(t: String) -> void: PlayerView.set_seat_label(id, t))
	label_edit.focus_exited.connect(func() -> void: PlayerView.set_seat_label(id, label_edit.text))
	h.add_child(label_edit)
	h.add_child(_button("QR", "Show this character's QR code", func() -> void: open_pair(_pair_order().find(id))))
	h.add_child(_button("Copy link", "Copy the join link (send it to the player's phone)", func() -> void:
		DisplayServer.clipboard_set(PlayerView.join_link(id))))
	var kick := _button("Kick", "Disconnect this character's phones (they can tap Reconnect)", func() -> void:
		var n: int = PlayerView.kick_seat(id)
		_note("%d device%s disconnected." % [n, "" if n == 1 else "s"]))
	h.add_child(kick)
	var menu := MenuButton.new()
	menu.text = "⋯"
	menu.flat = false
	menu.focus_mode = Control.FOCUS_NONE
	menu.tooltip_text = "More: new link, pause, devices, remove"
	var pm := menu.get_popup()
	pm.add_item("New link (re-pair)…", MENU_REPAIR)
	pm.add_check_item("Pause this phone (view only)", MENU_LOCK)
	pm.add_check_item("One device only (a new one replaces the old)", MENU_ONE_DEVICE)
	pm.add_item("✉ Send a message…", MENU_MESSAGE)
	pm.add_separator("The phone may")
	var subs := {}
	for key: String in PlayerPolicy.DEFAULTS:
		var sub := PopupMenu.new()
		sub.name = "Policy_" + key
		var modes: Array = PlayerPolicy.MODES[key]
		for i in modes.size():
			sub.add_radio_check_item(PlayerPolicy.MODE_LABELS[modes[i]], i)
		sub.id_pressed.connect(func(i: int) -> void:
			PlayerView.requests.set_seat_policy(id, key, str(modes[i]))
			queue_refresh())
		pm.add_child(sub)
		pm.add_submenu_node_item(PlayerPolicy.LABELS[key], sub)
		subs[key] = sub
	pm.add_separator()
	pm.add_item("Remove seat…", MENU_REMOVE)
	pm.set_item_tooltip(pm.get_item_index(MENU_REMOVE), "For a character that no longer plays here. On the open map a character always has a seat: use New link to stop its old link.")
	pm.id_pressed.connect(func(item: int) -> void: _on_menu(id, item))
	h.add_child(menu)
	return {"box": box, "thumb": thumb, "name": nm, "status": status, "label_edit": label_edit, "kick": kick, "menu": menu, "art": "",
		"policy": subs}


func _fill_row(r: Dictionary, row: Dictionary, running: bool) -> void:
	(r["name"] as Label).text = str(row["name"]) + ("" if row["on_map"] else "  · not on this map")
	var st := status_text(row)
	(r["status"] as Label).text = st[0]
	(r["status"] as Label).add_theme_color_override("font_color", st[1])
	var edit: LineEdit = r["label_edit"]
	if not edit.has_focus() and edit.text != str(row["player_label"]):
		edit.text = str(row["player_label"])
	(r["kick"] as Button).disabled = int(row.get("devices", 0)) == 0
	var pm := (r["menu"] as MenuButton).get_popup()
	pm.set_item_checked(pm.get_item_index(MENU_LOCK), bool(row["locked"]))
	pm.set_item_checked(pm.get_item_index(MENU_ONE_DEVICE), int(row["max_devices"]) == 1)
	pm.set_item_disabled(pm.get_item_index(MENU_REMOVE), bool(row["on_map"]))
	var policy: Dictionary = PlayerView.requests.seat_policy(str(row["id"]))
	for key: String in r["policy"]:
		var sub: PopupMenu = r["policy"][key]
		var modes: Array = PlayerPolicy.MODES[key]
		for i in modes.size():
			sub.set_item_checked(i, modes[i] == policy[key])
		pm.set_item_text(_submenu_index(pm, sub), "%s: %s" % [PlayerPolicy.LABELS[key],
			str(PlayerPolicy.MODE_LABELS[policy[key]]).get_slice(" (", 0)])
	for c in (r["box"] as Node).get_child(0).get_children():
		if c is Button and c != r["kick"]:
			(c as Button).disabled = not running
	var art: String = PlayerView.seat_art(row)
	if art != r["art"]:
		r["art"] = art
		(r["thumb"] as TextureRect).texture = _thumbs.get_cached(art) if art != "" else null
		if art != "" and (r["thumb"] as TextureRect).texture == null:
			_thumbs.request_one(art)


## [text, color] of a seat's state: connected devices, offline since, not linked yet; paused; one device only.
static func status_text(row: Dictionary) -> Array:
	var parts := PackedStringArray()
	var color := PlayerViewPopup.COLOR_DIM
	var n := int(row.get("devices", 0))
	if n > 0:
		var devs := PackedStringArray()
		for c: Dictionary in row.get("conns", []):
			devs.append("%s %s" % [c["device"], c["ip"]])
		parts.append("● Connected on %s (%s)" % ["1 device" if n == 1 else "%d devices" % n, ", ".join(devs)])
		color = PlayerViewPopup.COLOR_LIVE
	elif bool(row.get("paired", false)):
		parts.append("○ Offline · last seen %s" % _local_time(str(row.get("last_seen", ""))))
	else:
		parts.append("○ No phone yet: show the QR code or send the link")
		color = PlayerViewPopup.COLOR_GOLD
	if bool(row.get("locked", false)):
		parts.append("paused")
	if int(row.get("max_devices", 2)) == 1:
		parts.append("one device only")
	return [" · ".join(parts), color]


func _on_thumb(path: String, tex: Texture2D) -> void:
	for id: String in rows:
		if rows[id]["art"] == path:
			(rows[id]["thumb"] as TextureRect).texture = tex


func _on_menu(id: String, item: int) -> void:
	var row := _row_data(id)
	match item:
		MENU_REPAIR:
			_ask("Make a new link for %s? The old link, its QR code and printed card stop working, and phones using it are disconnected." % row.get("name", ""),
				func() -> void:
					PlayerView.repair_seat(id)
					_note("New link made for %s." % row.get("name", "")))
		MENU_LOCK:
			PlayerView.lock_seat(id, not bool(row.get("locked", false)))
		MENU_ONE_DEVICE:
			PlayerView.set_seat_devices(id, 2 if int(row.get("max_devices", 2)) == 1 else 1)
		MENU_MESSAGE:
			open_message(id)
		MENU_REMOVE:
			if bool(row.get("on_map", false)):
				_note("%s is on the open map, so it keeps a seat. Use New link to stop its old link." % row.get("name", ""))
			else:
				_ask("Remove the seat of %s? Its link, QR code and printed card stop working. It gets a new seat if it is on an open map again." % row.get("name", ""),
					func() -> void: PlayerView.remove_seat(id))
	queue_refresh()


func _row_data(id: String) -> Dictionary:
	for row: Dictionary in PlayerView.get_seat_rows():
		if str(row.get("id", "")) == id:
			return row
	return {}


func _ask(text: String, on_ok: Callable) -> void:
	_confirm.dialog_text = text
	for c in _confirm.confirmed.get_connections():
		_confirm.confirmed.disconnect(c["callable"])
	_confirm.confirmed.connect(on_ok, CONNECT_ONE_SHOT)
	_confirm.popup_centered(Vector2i(520, 0))


## The seats in the order the QR view walks them (the rows' order).
func _pair_order() -> PackedStringArray:
	var out := PackedStringArray()
	for c in list_box.get_children():
		for id: String in rows:
			if rows[id]["box"] == c:
				out.append(id)
	return out


func open_pair(index: int) -> void:
	_pair_ids = _pair_order()
	if _pair_ids.is_empty() or not PlayerView.is_running():
		_note("Start the player view first; then each character on the map gets a link.")
		return
	_pair_index = clampi(index, 0, _pair_ids.size() - 1)
	pair_box.visible = true
	_scroll.visible = false
	_options.visible = false
	_update_pair()


func close_pair() -> void:
	pair_box.visible = false
	_scroll.visible = true
	_options.visible = true


func is_pairing() -> bool:
	return pair_box.visible


## The character the QR view shows now ("" when closed).
func pair_seat() -> String:
	return _pair_ids[_pair_index] if pair_box.visible and _pair_index < _pair_ids.size() else ""


func _step_pair(d: int) -> void:
	if _pair_ids.is_empty():
		return
	_pair_index = posmod(_pair_index + d, _pair_ids.size())
	_update_pair()


func _update_pair() -> void:
	if not pair_box.visible:
		return
	var id := pair_seat()
	var row := _row_data(id)
	if row.is_empty():
		close_pair()
		return
	var link: String = PlayerView.join_link(id)
	_pair_link.text = link
	_pair_name.text = "%s  (%d of %d)" % [row["name"], _pair_index + 1, _pair_ids.size()]
	_pair_player.text = "Player: %s" % row["player_label"] if str(row["player_label"]) != "" else "Type the player's name in the list to print it on the card."
	var st := status_text(row)
	_pair_status.text = st[0]
	_pair_status.add_theme_color_override("font_color", st[1])
	var q := QrCode.encode(link)
	if q["ok"]:
		var quiet := 3
		@warning_ignore("integer_division")
		var module_px := maxi(2, QR_PX / (int(q["size"]) + 2 * quiet))
		_pair_qr.texture = ImageTexture.create_from_image(QrCode.make_image(link, module_px, quiet, Color("#12141a"), Color.WHITE))


## Writes the cards and opens them in the browser for printing.
func print_cards() -> String:
	if not PlayerView.is_running():
		_note("Start the player view first: the cards carry this computer's address.")
		return ""
	var path: String = PlayerView.write_join_cards()
	if path == "":
		_note("The join cards could not be written.")
		return ""
	_note("Join cards saved to %s and opened in your browser for printing. The file holds the links' keys: keep it private." % path)
	if DisplayServer.get_name() != "headless":
		OS.shell_open(path)
	return path


## A message for one seat's phone.
func open_message(seat_id: String) -> void:
	_message_seat = seat_id
	_message.title = "✉ To %s" % _row_data(seat_id).get("name", "the player")
	_message_edit.text = ""
	_message.popup_centered(Vector2i(460, 0))
	_message_edit.grab_focus()


func send_message() -> bool:
	var ok: bool = PlayerView.requests.whisper(_message_seat, _message_edit.text)
	_note("Sent to %s." % _row_data(_message_seat).get("name", "the player") if ok else "Nothing sent: type a message.")
	return ok


## The menu index of the item that opens [param sub].
static func _submenu_index(pm: PopupMenu, sub: PopupMenu) -> int:
	for i in pm.item_count:
		if pm.get_item_submenu_node(i) == sub:
			return i
	return -1


func _option(text: String, tip: String, on_toggle: Callable) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.tooltip_text = tip
	c.focus_mode = Control.FOCUS_NONE
	c.add_theme_icon_override("unchecked", PlayerViewPopup.check_icon(false))
	c.add_theme_icon_override("checked", PlayerViewPopup.check_icon(true))
	c.toggled.connect(on_toggle)
	_options.add_child(c)
	return c


## Why the phones do not offer the photo although the switch is on (no API key, nowhere to keep tokens).
func _update_portraits_note() -> void:
	var why: String = PlayerView.hub.portraits.problem() if PlayerView.is_portraits_enabled() else ""
	_portraits_note.text = "Phones do not offer it now: %s" % why if why != "" else ""
	_portraits_note.visible = why != ""


func _update_classic_note() -> void:
	var on: bool = PlayerView.classic_moves_allowed()
	_classic_note.text = "now: players may drag there" if on else "now: read only"
	_classic_note.add_theme_color_override("font_color", PlayerViewPopup.COLOR_DIM if on else PlayerViewPopup.COLOR_LIVE)


func _note(text: String) -> void:
	cards_note.text = text
	cards_note.visible = text != ""


func _button(text: String, tip: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	return b


static func _local_time(iso_utc: String) -> String:
	if iso_utc == "":
		return "never"
	var unix := Time.get_unix_time_from_datetime_string(iso_utc.trim_suffix("Z"))
	var bias: int = Time.get_time_zone_from_system().get("bias", 0)
	var d := Time.get_datetime_dict_from_unix_time(int(unix) + bias * 60)
	return "%02d:%02d" % [d["hour"], d["minute"]]
