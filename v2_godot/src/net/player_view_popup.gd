class_name PlayerViewPopup
extends AcceptDialog

## "📡 Player View" dialog with Connection, Seats and Requests tabs; talks only to PlayerView, frees itself when closed.

const QR_PX := 216
const MAX_URL_ROWS := 4
const COLOR_LIVE := Color("#4ade80")
const COLOR_OFF := Color("#64748b")
const COLOR_DIM := Color("#94a3b8")
const COLOR_TEXT := Color("#e2e8f0")
const COLOR_ERROR := Color("#fca5a5")
const COLOR_GOLD := Color("#fbbf24")
const COLOR_SURFACE := Color("#1a1d26")
const COLOR_INSET := Color("#14161f")
const COLOR_BORDER := Color("#32384a")

var _status_dot: Label
var _status_label: Label
var _toggle_btn: Button
var _port_spin: SpinBox
var _autostart_check: CheckBox
var _living_check: CheckBox
var _tunnel_check: CheckBox
var _tunnel_label: Label
var _tunnel_sign_in: Button
var _names_edit: LineEdit
var _refused_label: Label
var _error_label: Label
var _url_box: VBoxContainer
var _qr_rect: TextureRect
var _qr_caption: Label
var _qr_pick: OptionButton
var _local_label: Label
var _qr_url := ""
var tabs: TabContainer
var seats_tab: PlayersSeatsTab
var requests_tab: PlayersRequestsTab
var _conn_list: ItemList


func _init() -> void:
	title = "📡 Player View"
	ok_button_text = "Close"
	min_size = Vector2i(860, 0)
	size = Vector2i(900, 580)
	confirmed.connect(_close_self)
	canceled.connect(_close_self)
	close_requested.connect(_close_self)


func _ready() -> void:
	if theme == null and not _inherits_theme():
		theme = ThemeBuilder.create_theme()
	_style_dialog()
	_build()
	PlayerView.status_changed.connect(_on_status_changed)
	PlayerView.clients_changed.connect(_on_clients_changed)
	PlayerView.host_refused.connect(_on_host_refused)
	PlayerView.peer_refused.connect(_on_host_refused)
	PlayerView.seats_changed.connect(_refresh_connections)
	_refresh()


func _exit_tree() -> void:
	if PlayerView.status_changed.is_connected(_on_status_changed):
		PlayerView.status_changed.disconnect(_on_status_changed)
	if PlayerView.clients_changed.is_connected(_on_clients_changed):
		PlayerView.clients_changed.disconnect(_on_clients_changed)
	if PlayerView.host_refused.is_connected(_on_host_refused):
		PlayerView.host_refused.disconnect(_on_host_refused)
	if PlayerView.peer_refused.is_connected(_on_host_refused):
		PlayerView.peer_refused.disconnect(_on_host_refused)
	if PlayerView.seats_changed.is_connected(_refresh_connections):
		PlayerView.seats_changed.disconnect(_refresh_connections)


func _close_self() -> void:
	if not is_queued_for_deletion():
		queue_free()


## True when a parent Control/Window carries a theme (the HUD's), which this window then inherits.
func _inherits_theme() -> bool:
	var n := get_parent()
	while n != null:
		if (n is Control or n is Window) and n.get("theme") != null:
			return true
		n = n.get_parent()
	return false


func _style_dialog() -> void:
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("#12141a")
	panel.border_color = COLOR_BORDER
	panel.set_border_width_all(1)
	panel.set_content_margin_all(16)
	add_theme_stylebox_override("panel", panel)
	add_theme_color_override("title_color", COLOR_TEXT)


func _build() -> void:
	tabs = TabContainer.new()
	tabs.focus_mode = Control.FOCUS_NONE
	add_child(tabs)
	var root := VBoxContainer.new()
	root.name = "Connection"
	root.add_theme_constant_override("separation", 8)
	tabs.add_child(root)
	# status + start/stop
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	root.add_child(top)
	_status_dot = Label.new()
	_status_dot.text = "●"
	_status_dot.add_theme_font_size_override("font_size", 18)
	top.add_child(_status_dot)
	_status_label = Label.new()
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_label.add_theme_font_size_override("font_size", 15)
	_status_label.add_theme_color_override("font_color", COLOR_TEXT)
	top.add_child(_status_label)
	_toggle_btn = Button.new()
	_toggle_btn.custom_minimum_size = Vector2(140, 36)
	_toggle_btn.focus_mode = Control.FOCUS_NONE
	_toggle_btn.pressed.connect(_on_toggle_pressed)
	top.add_child(_toggle_btn)
	# port + auto-start
	var opts := HBoxContainer.new()
	opts.add_theme_constant_override("separation", 10)
	root.add_child(opts)
	opts.add_child(dim_label("Port"))
	_port_spin = SpinBox.new()
	_port_spin.min_value = 1024
	_port_spin.max_value = 65535
	_port_spin.step = 1
	_port_spin.value = PlayerView.get_configured_port()
	_port_spin.custom_minimum_size = Vector2(120, 0)
	_port_spin.tooltip_text = "Players connect to this port (default 8080). When it is busy the next free one up to +10 is used."
	_port_spin.value_changed.connect(func(v: float) -> void: PlayerView.set_configured_port(int(v)))
	_style_spin(_port_spin)
	opts.add_child(_port_spin)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(12, 0)
	opts.add_child(spacer)
	_autostart_check = CheckBox.new()
	_autostart_check.text = "Auto-start when an encounter opens"
	_autostart_check.focus_mode = Control.FOCUS_NONE
	_autostart_check.button_pressed = PlayerView.is_autostart()
	_autostart_check.add_theme_color_override("font_color", COLOR_TEXT)
	_autostart_check.add_theme_color_override("font_hover_color", COLOR_GOLD)
	_autostart_check.add_theme_color_override("font_pressed_color", COLOR_TEXT)
	_autostart_check.add_theme_color_override("font_hover_pressed_color", COLOR_GOLD)
	_autostart_check.add_theme_icon_override("unchecked", check_icon(false))
	_autostart_check.add_theme_icon_override("checked", check_icon(true))
	_autostart_check.toggled.connect(func(on: bool) -> void: PlayerView.set_autostart(on))
	opts.add_child(_autostart_check)
	_living_check = CheckBox.new()
	_living_check.text = "Animate living maps in players' browsers too (WebGL; open pages need a reload)"
	_living_check.tooltip_text = "Still maps with the living map switched on are animated in the players' browsers as well: water, fire, foliage, glow, clouds and fog."
	_living_check.focus_mode = Control.FOCUS_NONE
	_living_check.button_pressed = PlayerView.is_living_web_enabled()
	for prop in ["font_color", "font_pressed_color"]:
		_living_check.add_theme_color_override(prop, COLOR_TEXT)
	for prop in ["font_hover_color", "font_hover_pressed_color"]:
		_living_check.add_theme_color_override(prop, COLOR_GOLD)
	_living_check.add_theme_icon_override("unchecked", check_icon(false))
	_living_check.add_theme_icon_override("checked", check_icon(true))
	_living_check.toggled.connect(func(on: bool) -> void: PlayerView.set_living_web_enabled(on))
	root.add_child(_living_check)
	_tunnel_check = CheckBox.new()
	_tunnel_check.text = "Phones over the internet (5e.illegal.audio)"
	_tunnel_check.tooltip_text = "Phones open the 5e.illegal.audio address in the list below, from any network: no firewall or port to open on this computer. Needs you signed in to 5e.illegal.audio (🔑 API key in the launcher)."
	_tunnel_check.focus_mode = Control.FOCUS_NONE
	_tunnel_check.button_pressed = PlayerView.is_tunnel_enabled()
	for prop in ["font_color", "font_pressed_color"]:
		_tunnel_check.add_theme_color_override(prop, COLOR_TEXT)
	for prop in ["font_hover_color", "font_hover_pressed_color"]:
		_tunnel_check.add_theme_color_override(prop, COLOR_GOLD)
	_tunnel_check.add_theme_icon_override("unchecked", check_icon(false))
	_tunnel_check.add_theme_icon_override("checked", check_icon(true))
	_tunnel_check.toggled.connect(func(on: bool) -> void:
		PlayerView.set_tunnel_enabled(on)
		_refresh()
		if on and not SiteAccount.signed_in():
			open_sign_in())
	opts.add_child(_tunnel_check)
	var tunnel_row := HBoxContainer.new()
	tunnel_row.add_theme_constant_override("separation", 8)
	root.add_child(tunnel_row)
	_tunnel_label = dim_label("")
	_tunnel_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tunnel_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tunnel_label.add_theme_color_override("font_color", COLOR_GOLD)
	_tunnel_label.visible = false
	tunnel_row.add_child(_tunnel_label)
	_tunnel_sign_in = Button.new()
	_tunnel_sign_in.text = "🔑 Sign in…"
	_tunnel_sign_in.tooltip_text = "Sign in to 5e.illegal.audio: the table opens there a moment later"
	_tunnel_sign_in.focus_mode = Control.FOCUS_NONE
	_tunnel_sign_in.visible = false
	_tunnel_sign_in.pressed.connect(open_sign_in)
	tunnel_row.add_child(_tunnel_sign_in)
	var names_row := HBoxContainer.new()
	names_row.add_theme_constant_override("separation", 10)
	root.add_child(names_row)
	names_row.add_child(dim_label("Other names for this computer"))
	_names_edit = LineEdit.new()
	_names_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_names_edit.placeholder_text = "e.g. dm-laptop.lan, separated by commas"
	_names_edit.text = ", ".join(PlayerView.get_extra_hosts())
	var local := PlayerViewGuard.machine_hostname()
	_names_edit.tooltip_text = "Browsers may open the player view through this computer's IP addresses, localhost%s. Any other name is refused, so a web page cannot reach it through a name of its own (DNS rebinding). Add the names your network gives this computer." % (
		" and %s.local" % local if local != "" else "")
	_names_edit.add_theme_stylebox_override("normal", inset_box())
	_names_edit.add_theme_color_override("font_color", COLOR_TEXT)
	_names_edit.text_submitted.connect(func(_t: String) -> void: _apply_names())
	_names_edit.focus_exited.connect(_apply_names)
	names_row.add_child(_names_edit)
	_refused_label = Label.new()
	_refused_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_refused_label.custom_minimum_size = Vector2(680, 0)
	_refused_label.add_theme_color_override("font_color", COLOR_GOLD)
	_refused_label.visible = false
	root.add_child(_refused_label)
	_error_label = Label.new()
	_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_label.custom_minimum_size = Vector2(680, 0)   # autowrap needs a width, or the dialog grows without end
	_error_label.add_theme_color_override("font_color", COLOR_ERROR)
	_error_label.visible = false
	root.add_child(_error_label)
	root.add_child(HSeparator.new())
	# addresses (left) + QR (right)
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 20)
	root.add_child(body)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 8)
	body.add_child(left)
	var head := Label.new()
	head.text = "Players open (each picks their character, you approve)"
	head.add_theme_font_size_override("font_size", 15)
	head.add_theme_color_override("font_color", COLOR_GOLD)
	left.add_child(head)
	_url_box = VBoxContainer.new()
	_url_box.add_theme_constant_override("separation", 6)
	left.add_child(_url_box)
	_local_label = dim_label("")
	_local_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_local_label.custom_minimum_size = Vector2(380, 0)
	left.add_child(_local_label)
	var hint := dim_label("Phones must be on this computer's Wi-Fi. A phone on /play shows its character: sheet, items, spells, slots, roll requests. The Seats tab has each player's own link and card (no approval needed).")
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(380, 0)
	hint.size_flags_vertical = Control.SIZE_SHRINK_END | Control.SIZE_EXPAND
	left.add_child(hint)
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 6)
	right.alignment = BoxContainer.ALIGNMENT_BEGIN
	body.add_child(right)
	var qr_frame := PanelContainer.new()
	var qr_sb := StyleBoxFlat.new()
	qr_sb.bg_color = Color.WHITE
	qr_sb.set_corner_radius_all(6)
	qr_sb.set_content_margin_all(0)
	qr_frame.add_theme_stylebox_override("panel", qr_sb)
	right.add_child(qr_frame)
	_qr_rect = TextureRect.new()
	_qr_rect.custom_minimum_size = Vector2(QR_PX, QR_PX)
	_qr_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_qr_rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED   # 1:1, the image is made to fit QR_PX
	_qr_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	qr_frame.add_child(_qr_rect)
	_qr_pick = OptionButton.new()
	_qr_pick.focus_mode = Control.FOCUS_NONE
	_qr_pick.custom_minimum_size = Vector2(QR_PX, 0)
	_qr_pick.item_selected.connect(func(i: int) -> void: _set_qr_url(_qr_pick.get_item_text(i)))
	_qr_pick.visible = false
	right.add_child(_qr_pick)
	_qr_caption = dim_label("Scan with a phone camera")
	_qr_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_qr_caption.custom_minimum_size = Vector2(QR_PX, 0)
	right.add_child(_qr_caption)
	root.add_child(dim_label("Connected now"))
	_conn_list = ItemList.new()
	_conn_list.custom_minimum_size = Vector2(0, 62)
	_conn_list.add_theme_stylebox_override("panel", inset_box())
	_conn_list.add_theme_color_override("font_color", COLOR_TEXT)
	root.add_child(_conn_list)
	seats_tab = PlayersSeatsTab.new()
	tabs.add_child(seats_tab)
	requests_tab = PlayersRequestsTab.new()
	requests_tab.counted.connect(func(n: int) -> void: tabs.set_tab_title(2, "Requests (%d)" % n if n > 0 else "Requests"))
	tabs.add_child(requests_tab)


## A visible check box for the dark theme: bordered square, gold fill with a tick when checked.
static func check_icon(checked: bool) -> ImageTexture:
	var n := 18
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color.TRANSPARENT)
	img.fill_rect(Rect2i(1, 1, n - 2, n - 2), COLOR_DIM)
	img.fill_rect(Rect2i(2, 2, n - 4, n - 4), COLOR_GOLD if checked else COLOR_INSET)
	if checked:
		for i in 4:
			img.fill_rect(Rect2i(4 + i, 8 + i, 2, 2), Color("#12141a"))
		for i in 6:
			img.fill_rect(Rect2i(7 + i, 11 - i, 2, 2), Color("#12141a"))
	return ImageTexture.create_from_image(img)


static func dim_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", COLOR_DIM)
	return l


func _style_spin(spin: SpinBox) -> void:
	var le := spin.get_line_edit()
	le.add_theme_stylebox_override("normal", inset_box())
	le.add_theme_color_override("font_color", COLOR_TEXT)


static func inset_box() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = COLOR_INSET
	sb.border_color = COLOR_BORDER
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.set_content_margin_all(6)
	return sb


func _url_row(url: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var field := LineEdit.new()
	field.text = url
	field.editable = false
	field.selecting_enabled = true
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.add_theme_color_override("font_uneditable_color", COLOR_TEXT)
	field.add_theme_font_size_override("font_size", 15)
	row.add_child(field)
	var copy := Button.new()
	copy.text = "Copy"
	copy.tooltip_text = "Copy the address to the clipboard"
	copy.focus_mode = Control.FOCUS_NONE
	copy.pressed.connect(func() -> void:
		DisplayServer.clipboard_set(url)
		copy.text = "Copied"
		get_tree().create_timer(1.5).timeout.connect(func() -> void:
			if is_instance_valid(copy):
				copy.text = "Copy"))
	row.add_child(copy)
	var open := Button.new()
	open.text = "Open"
	open.tooltip_text = "Open the player view in this computer's browser"
	open.focus_mode = Control.FOCUS_NONE
	open.pressed.connect(func() -> void: OS.shell_open(url))
	row.add_child(open)
	return row


func _refresh() -> void:
	var running: bool = PlayerView.is_running()
	var urls: PackedStringArray = PlayerView.get_urls()
	_status_dot.add_theme_color_override("font_color", COLOR_LIVE if running else COLOR_OFF)
	_status_label.text = _status_text(running)
	_toggle_btn.text = "■  Stop" if running else "▶  Start"
	_port_spin.editable = not running
	if running and int(_port_spin.value) != PlayerView.get_port():
		_port_spin.set_value_no_signal(PlayerView.get_port())
	var err: String = PlayerView.get_last_error()
	_error_label.text = err
	_error_label.visible = err != "" and not running
	for child in _url_box.get_children():
		_url_box.remove_child(child)
		child.queue_free()
	if running:
		for i in mini(urls.size(), MAX_URL_ROWS):
			_url_box.add_child(_url_row(urls[i] + "play"))
		if not urls.is_empty():
			_url_box.add_child(dim_label("Shared map only (no character), and the TV or a second screen:"))
			_url_box.add_child(_url_row(urls[0]))
			_url_box.add_child(_url_row(urls[0] + "tv"))
			_url_box.add_child(dim_label("One tablet for the whole table (it plays whoever's turn it is; tap a name to switch):"))
			var table_row := _url_row(PlayerView.table_link(urls[0]))
			var renew := Button.new()
			renew.text = "New link"
			renew.tooltip_text = "The tablet on the old link must scan the new QR code"
			renew.focus_mode = Control.FOCUS_NONE
			renew.pressed.connect(func() -> void:
				PlayerView.revoke_table_link()
				_refresh())
			table_row.add_child(renew)
			_url_box.add_child(table_row)
		_local_label.text = "On this computer: http://localhost:%d/" % PlayerView.get_port()
		var notice: String = PlayerView.get_notice()
		if notice != "":
			_local_label.text += "\n" + notice
	else:
		_url_box.add_child(dim_label("Press Start to host the player view."))
		_local_label.text = ""
	_qr_pick.clear()
	_qr_pick.visible = running and urls.size() > 1
	for u in urls:
		_qr_pick.add_item(u + "play")
	if running and not urls.is_empty():
		_qr_pick.add_item(PlayerView.table_link(urls[0]))
	_qr_pick.visible = running and _qr_pick.item_count > 1
	_set_qr_url(urls[0] + "play" if running and not urls.is_empty() else "")
	_update_refused()
	_refresh_tunnel()
	_refresh_connections()


## The sign-in window (the room opens a moment after signing in).
func open_sign_in() -> ApiKeyDialog:
	var d := ApiKeyDialog.new()
	d.visibility_changed.connect(func() -> void:
		if not d.visible:
			_refresh_tunnel()
			d.queue_free())
	add_child(d)
	d.popup_centered()
	d.site_user.grab_focus.call_deferred()
	return d


func _refresh_tunnel() -> void:
	var why: String = PlayerView.get_tunnel_message()
	var text := ""
	if PlayerView.is_tunnel_enabled() and PlayerView.is_running() and not PlayerView.tunnel.is_live():
		text = why if why != "" else "Opening the table on 5e.illegal.audio…"
	elif why != "":
		text = why
	_tunnel_label.text = text
	_tunnel_label.visible = text != ""
	_tunnel_sign_in.visible = PlayerView.is_tunnel_enabled() and not SiteAccount.signed_in()


## One line per socket: who (the character, the TV, the shared page), the device and address, since when, messages.
func _refresh_connections() -> void:
	if _conn_list == null:
		return
	_status_label.text = _status_text(PlayerView.is_running())
	_conn_list.clear()
	var roles := {"player": "", "tv": "TV view", "classic": "shared page", "hello": "connecting", "lobby": "a phone picking a character"}
	for c: Dictionary in PlayerView.get_connections():
		var who := str(c["name"]) if str(c["role"]) == "player" else str(roles.get(c["role"], c["role"]))
		_conn_list.add_item("%s · %s %s · since %s · %d msg%s%s" % [who, c["device"], c["ip"],
			CombatLog.format_time(Time.get_unix_time_from_system() - (Time.get_ticks_msec() - int(c["since"])) / 1000.0),
			int(c["msgs"]), "" if int(c["msgs"]) == 1 else "s", ", %d refused" % int(c["rejected"]) if int(c["rejected"]) > 0 else ""])
	if _conn_list.item_count == 0:
		_conn_list.add_item("Nobody yet.")
		_conn_list.set_item_disabled(0, true)



func _apply_names() -> void:
	PlayerView.set_extra_hosts(PlayerViewGuard.parse_names(_names_edit.text))
	_names_edit.text = ", ".join(PlayerView.get_extra_hosts())
	_update_refused()


func _update_refused() -> void:
	var running: bool = PlayerView.is_running()
	var refused: PackedStringArray = PlayerView.get_refused_hosts() if running else PackedStringArray()
	var peers: PackedStringArray = PlayerView.get_refused_peers() if running else PackedStringArray()
	var lines := PackedStringArray()
	if refused.size() == 1:
		lines.append("A browser used the address “%s”, which is not one of this computer's names, so it was turned away. If it is this computer, add it above." % refused[0])
	elif refused.size() > 1:
		lines.append("Browsers used addresses that are not this computer's names and were turned away: %s. Add the ones that are this computer above." % ", ".join(refused))
	if not peers.is_empty():
		lines.append("Devices outside this network were turned away: %s. Phones must use this computer's Wi-Fi (or a VPN such as Tailscale)." % ", ".join(peers))
	_refused_label.text = "\n".join(lines)
	_refused_label.visible = not lines.is_empty()


func _on_host_refused(_host: String) -> void:
	_update_refused()


func _status_text(running: bool) -> String:
	if not running:
		return "Stopped — players cannot connect"
	var n: Dictionary = PlayerView.get_connection_counts()
	var parts := PackedStringArray()
	if int(n["seats"]) > 0:
		parts.append("1 player on a phone" if int(n["seats"]) == 1 else "%d players on phones" % int(n["seats"]))
	if int(n["shared"]) > 0:
		parts.append("1 shared page" if int(n["shared"]) == 1 else "%d shared pages" % int(n["shared"]))
	if int(n["tv"]) > 0:
		parts.append("1 TV" if int(n["tv"]) == 1 else "%d TVs" % int(n["tv"]))
	return "Live on port %d — %s" % [PlayerView.get_port(), "nobody connected" if parts.is_empty() else ", ".join(parts)]


func _set_qr_url(url: String) -> void:
	_qr_url = url
	if url == "":
		_qr_rect.texture = null
		_qr_rect.get_parent().visible = false
		_qr_caption.visible = false
		return
	var img := _qr_image(url)
	_qr_rect.texture = ImageTexture.create_from_image(img) if img != null else null
	_qr_rect.get_parent().visible = img != null
	_qr_caption.visible = img != null


## Whole pixels per module (no resampling blur), a 3-module quiet zone, as large as fits QR_PX.
static func _qr_image(url: String) -> Image:
	var q := QrCode.encode(url)
	if not q["ok"]:
		return null
	var quiet := 3
	@warning_ignore("integer_division")
	var module_px := maxi(2, QR_PX / (int(q["size"]) + 2 * quiet))
	return QrCode.make_image(url, module_px, quiet, Color("#12141a"), Color.WHITE)


func _on_toggle_pressed() -> void:
	if PlayerView.is_running():
		PlayerView.stop()
	else:
		PlayerView.set_configured_port(int(_port_spin.value))
		PlayerView.start(int(_port_spin.value))
	_refresh()


func _on_status_changed(_running: bool, _urls: PackedStringArray, _error: String) -> void:
	_refresh()


func _on_clients_changed(_count: int) -> void:
	_status_label.text = _status_text(PlayerView.is_running())
	_refresh_connections()
