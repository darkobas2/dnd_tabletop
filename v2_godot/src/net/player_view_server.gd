extends Node

## Web player view (autoload "PlayerView"): the classic page on /ws and the per-player app on /v2/ws, one port.

signal status_changed(running: bool, urls: PackedStringArray, error: String)
## The number of players connected changed (see get_player_count()).
signal clients_changed(count: int)
## A browser used an address that is not one of this computer's names (first time per name and run).
signal host_refused(host: String)
## A device outside this network was turned away (first time per address and run).
signal peer_refused(ip: String)
## Seats, or who is connected to them, changed.
signal seats_changed()
## Something for the DM from the phones (a 2nd device, a roll for the DM only); the HUD toasts it.
signal notice(text: String, kind: StringName)
## A player's roll for the DM only or a device notice (the Players window's Requests tab).
signal dm_message(entry: Dictionary)
## What waits for the DM changed (requests, phone changes, roll requests, claims, photos).
signal requests_changed()
## A player pinged a cell of the map.
signal ping(cell: Vector2i, name: String)

const DEFAULT_PORT := 8080
## Ports tried after a busy one (8081..8090 for the default).
const PORT_FALLBACKS := 10
## Change pushes are coalesced to at most 5 per second; a full snapshot goes out every 2 s anyway.
const PUSH_MIN_INTERVAL_MS := 200
const KEEPALIVE_MS := 2000
const CLIENT_PATH := "res://web/player_client.html"
const LIVING_JS_PATH := "res://web/living_map.js"
const SETTING_PORT := "player_view_port"
const SETTING_AUTOSTART := "player_view_autostart"
const SETTING_LIVING := "player_view_living"
const SETTING_EXTRA_HOSTS := "player_view_extra_hosts"
## Players move only on their own turn while a fight runs (decision D25).
const SETTING_MOVE_OWN_TURN := "player_view_move_own_turn"
## May the shared page (/) move player tokens: "auto" (until every PC on the map has a phone linked, D29), "on", "off".
const SETTING_CLASSIC_MOVES := "player_view_classic_moves"
## The address join links, QR codes and cards use.
const SETTING_LINK_BASE := "player_view_link_base"
## Phones may join through the download site's room as well (SiteTunnel).
const SETTING_TUNNEL := "player_view_tunnel"
## Phones may send a photo for an AI token (the DM approves each paid call).
const SETTING_PORTRAITS := PhonePortraits.SETTING
## Token art is re-checked (file mtime/size, processed art ready) at most this often for the "?v=" tag on token URLs.
const ART_CHECK_MS := 2000
## The same seat-file failure is toasted again at most this often.
const SEAT_ERROR_REPEAT_MS := 60000
const MAX_REFUSED_PEERS := 8
## While a test run protects the DM's files (DND_ASSETS_READONLY), the links and cards default to the test sandbox.
const TEST_SEATS_PATH := "user://test_sandbox/player_seats.json"
const TEST_CARDS_PATH := "user://test_sandbox/join_cards.html"

## Where the living-map analysis is cached (shared with MapLayer; tests redirect it).
var living_cache_dir := LivingMapAnalyzer.DEFAULT_CACHE_DIR
## The players' seats (user://player_seats.json; tests redirect seats.path).
var seats := SeatRegistry.new()
var hub: PlayerHub
## The DM's side of the phones: approvals, undo, roll requests, whispers, policies.
var requests: PlayerRequests
## Handouts showing on the phones and the TV.
var handouts := PlayerHandouts.new()
## Where "Print join cards" writes (tests redirect it).
var join_cards_path := JoinCards.DEFAULT_PATH
## The room on the download site that phones may join through (no open port needed).
var tunnel := SiteTunnel.new()

var _server := PlayerHttpServer.new()
var _guard := PlayerViewGuard.new()
var _running := false
var _port := 0
var _urls := PackedStringArray()
var _last_error := ""
var _notice := ""
var _client_html := PackedByteArray()
var _client_html_living := PackedByteArray()
var _living_js := PackedByteArray()
var _living := PlayerViewLiving.new()
var _enc: EncounterState = null
var _map := {}
var _map_key := ""
var _dirty := true
var _last_push_ms := 0
var _last_clients := 0
## token_path -> TokenArt.web_art() + {"checked": ticks ms}
var _art := {}
var _app_files := PlayerAppFiles.new()
var _last_players := 0
var _seat_error := ""
var _seat_error_ms := -SEAT_ERROR_REPEAT_MS
var _refused_peers := PackedStringArray()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	_client_html = FileAccess.get_file_as_bytes(CLIENT_PATH)
	if _client_html.is_empty():
		push_warning("PlayerView: cannot read %s; the browser page will be missing" % CLIENT_PATH)
	_living_js = FileAccess.get_file_as_bytes(LIVING_JS_PATH)
	# The living-map add-on is a separate script appended to the page only when the setting is on.
	# Spliced as text: the page holds multi-byte characters, so a character index is not a byte index.
	var text := _client_html.get_string_from_utf8()
	var end := text.rfind("</body>")
	if end >= 0:
		_client_html_living = (text.substr(0, end) + "<script src=\"/living.js\"></script>\n" + text.substr(end)).to_utf8_buffer()
	_living.changed.connect(_mark_dirty)
	TokenDisplay.events.changed.connect(_on_token_art_setting)
	_server.route = _route
	_server.guard = _guard.check
	_server.ws_paths = PackedStringArray(["/ws", PlayerHub.PATH])
	_server.peer_filter = allow_peer
	_server.upgrade_guard = func(c: PlayerHttpServer.Conn, _path: String, _headers: Dictionary) -> Dictionary:
		return hub.upgrade_refusal(c.host)
	_guard.refused.connect(func(host: String) -> void: host_refused.emit(host))
	_server.ws_opened.connect(_on_ws_opened)
	_server.ws_text.connect(_on_ws_text)
	_server.ws_closed.connect(_on_ws_closed)
	tunnel.changed.connect(_on_tunnel_changed)
	hub = PlayerHub.new(_server, seats)
	hub.desk.session = Session
	Session.turns.changed.connect(_on_turns_changed)
	hub.snapshot_source = func() -> Dictionary:
		return {"snap": _snapshot(false), "map_key": _map_key, "handouts": handouts.public_list()}
	hub.push_request = _push_all
	hub.handouts_source = handouts.for_seat
	handouts.bind(hub, _push_all)
	hub.notice.connect(func(t: String, kind: StringName) -> void: notice.emit(t, kind))
	hub.seats_changed.connect(seats_changed.emit)
	hub.seats_changed.connect(_update_players)
	hub.dm_message.connect(dm_message.emit)
	hub.requests_changed.connect(requests_changed.emit)
	hub.pinged.connect(func(cell: Vector2i, n: String, _sid: String) -> void: ping.emit(cell, n))
	hub.portraits.host = self
	hub.portraits.enabled = is_portraits_enabled()
	hub.portraits.adventure_dir_source = func() -> String: return Session.adventure_dir
	requests = PlayerRequests.new(hub)
	seats.changed.connect(seats_changed.emit)
	seats.changed.connect(hub.refresh_lobby)
	seats.failed.connect(_on_seats_failed)
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV):
		seats.path = TEST_SEATS_PATH
		join_cards_path = TEST_CARDS_PATH
	_app_files.load_files()
	Session.encounter_started.connect(_on_encounter_started)
	Session.encounter_ended.connect(_on_encounter_ended)
	_bind(Session.encounter)


func _exit_tree() -> void:
	_shutdown(false)   # the app is closing: no log line, so a clean encounter is not saved again
	hub.portraits.shutdown()
	hub.dispose()
	_server.route = Callable()
	_server.guard = Callable()
	_server.peer_filter = Callable()
	_server.upgrade_guard = Callable()
	for sig in ["ws_opened", "ws_text", "ws_closed"]:
		for con: Dictionary in _server.get_signal_connection_list(sig):
			_server.disconnect(sig, con["callable"])


## Starts on [param port] (0 = the configured port, default 8080), falling back to the next
## PORT_FALLBACKS ports when it is busy. The real address is in get_urls(); get_notice() says
## when another port had to be used.
func start(port: int = 0) -> Error:
	var wanted := port if port > 0 else get_configured_port()
	if _running:
		if _port == wanted:
			return OK
		stop()
	_last_error = ""
	_notice = ""
	_guard.reset()
	_guard.extra_hosts = get_extra_hosts()
	var err: Error = ERR_CANT_CREATE
	for p in range(wanted, wanted + PORT_FALLBACKS + 1):
		if p > 65535:
			break
		err = _server.start(p)
		if err == OK:
			_port = p
			break
	if err != OK:
		_last_error = "Could not start the player view: port %d is in use (ports %d-%d were tried too)." % [
			wanted, wanted + 1, mini(65535, wanted + PORT_FALLBACKS)]
		if err != ERR_ALREADY_IN_USE:
			_last_error = "Could not start the player view on port %d (%s)." % [wanted, error_string(err)]
		if _enc != null:
			_enc.log_event("info", "Server error: %s" % _last_error)   # V1 logged bind failures the same way
		status_changed.emit(false, PackedStringArray(), _last_error)
		return err
	if _port != wanted:
		_notice = "Port %d was busy, so port %d is used instead." % [wanted, _port]
	_running = true
	_urls = _make_urls(_port)
	if is_tunnel_enabled():
		tunnel.start(_server)
	_seat_error = ""
	_refused_peers.clear()
	seats.load_file()
	hub.start()
	hub.move_own_turn = is_move_own_turn()
	hub.portraits.enabled = is_portraits_enabled()
	sync_seats()
	_refresh_map()
	_dirty = true
	_last_push_ms = Time.get_ticks_msec()
	_last_clients = 0
	set_process(true)
	if _enc != null:
		_enc.log_event("info", "Player view live at %s" % _urls[0])
	status_changed.emit(true, _urls, "")
	return OK


func stop() -> void:
	_shutdown(true)


func _shutdown(log_it: bool) -> void:
	if not _running:
		return
	tunnel.stop()
	_server.stop()
	_running = false
	set_process(false)
	_urls = PackedStringArray()
	_art.clear()
	_last_clients = 0
	if _last_players != 0:
		_last_players = 0
		clients_changed.emit(0)
	if log_it and _enc != null:
		_enc.log_event("info", "Player view server stopped")
	status_changed.emit(false, PackedStringArray(), "")


func is_running() -> bool:
	return _running


## http://<lan ip>:<port>/ for every LAN address, best first (loopback when there is none).
## The site's room comes first while it is live.
func get_urls() -> PackedStringArray:
	var out := _urls.duplicate()
	if _running and tunnel.is_live():
		out.insert(0, tunnel.base)
	return out


func get_port() -> int:
	return _port if _running else 0


## Open sockets of every kind (players, the TV, the shared page, ones still saying hello).
func get_client_count() -> int:
	return _server.client_count() if _running else 0


## Players connected now: one per seat with a phone, plus every browser on the shared page (the TV is no player).
func get_player_count() -> int:
	if not _running:
		return 0
	var c := get_connection_counts()
	return int(c["seats"]) + int(c["shared"])


## {seats (with a phone), phones (their sockets), tv, shared (the page at /), connecting}.
func get_connection_counts() -> Dictionary:
	var out := {"seats": 0, "phones": 0, "tv": 0, "shared": 0, "connecting": 0}
	if not _running:
		return out
	var seen := {}
	for c: Dictionary in hub.connections():
		match str(c["role"]):
			"player":
				out["phones"] += 1
				seen[c["seat"]] = true
			"tv":
				out["tv"] += 1
			"classic":
				out["shared"] += 1
			_:
				out["connecting"] += 1
	out["seats"] = seen.size()
	return out


func get_last_error() -> String:
	return _last_error


## Non-empty when the server runs on another port than the one asked for.
func get_notice() -> String:
	return _notice


func get_configured_port() -> int:
	return clampi(int(Session.get_setting(SETTING_PORT, DEFAULT_PORT)), 1, 65535)


func set_configured_port(port: int) -> void:
	Session.set_setting(SETTING_PORT, clampi(port, 1, 65535))


func is_autostart() -> bool:
	return bool(Session.get_setting(SETTING_AUTOSTART, false))


## Start the server whenever an encounter opens (remembered in user://settings.cfg).
func set_autostart(on: bool) -> void:
	Session.set_setting(SETTING_AUTOSTART, on)


## Living map in browsers: still maps with the living map on are animated in the browser too
## (WebGL); open pages pick it up after a reload. Remembered in user://settings.cfg.
func is_living_web_enabled() -> bool:
	return bool(Session.get_setting(SETTING_LIVING, false))


func set_living_web_enabled(on: bool) -> void:
	Session.set_setting(SETTING_LIVING, on)
	_refresh_living()
	_mark_dirty()


## Other names of this computer that browsers may use, e.g. a router's "dm-laptop.lan" (user://settings.cfg).
func get_extra_hosts() -> PackedStringArray:
	var v: Variant = Session.get_setting(SETTING_EXTRA_HOSTS, "")
	if v is Array or v is PackedStringArray:
		return PlayerViewGuard.parse_names(", ".join(PackedStringArray(v)))
	return PlayerViewGuard.parse_names(str(v))


## Applies at once, also while running.
func set_extra_hosts(names: PackedStringArray) -> void:
	var clean := PlayerViewGuard.parse_names(", ".join(names))
	Session.set_setting(SETTING_EXTRA_HOSTS, ", ".join(clean))
	_apply_hosts()


func is_tunnel_enabled() -> bool:
	return bool(Session.get_setting(SETTING_TUNNEL, false))


## Phones over the internet through 5e.illegal.audio (needs the DM signed in there); applies at once.
func set_tunnel_enabled(on: bool) -> void:
	Session.set_setting(SETTING_TUNNEL, on)
	if not on:
		tunnel.stop()
	elif _running:
		tunnel.start(_server)


## "" when live or off, otherwise what keeps the room from opening.
func get_tunnel_message() -> String:
	return tunnel.message


func _on_tunnel_changed() -> void:
	_apply_hosts()
	if _running:
		status_changed.emit(true, get_urls(), "")


## The DM's names, plus the site's address for phones while the room is live.
func _apply_hosts() -> void:
	var names := get_extra_hosts()
	if tunnel.is_live():
		names.append(PlayerViewGuard.split_authority(tunnel.base.get_slice("://", 1).get_slice("/", 0))[0])
	_guard.extra_hosts = names


## Every host name browsers may use right now (IPv6 in full form).
func get_allowed_hosts() -> PackedStringArray:
	return _guard.allowed_hosts()


## For the server: whether a peer may connect (decision D30); a refused one is noted for the DM.
func allow_peer(ip: String) -> bool:
	if _guard.allows_peer(ip):
		return true
	if not _refused_peers.has(ip):
		if _refused_peers.size() >= MAX_REFUSED_PEERS:
			_refused_peers.remove_at(0)
		_refused_peers.append(ip)
		notice.emit("A device outside this network (%s) was turned away from the player view." % ip, &"warning")
		peer_refused.emit(ip)
	return false


## Addresses outside this network that tried to connect since the server started, oldest first.
func get_refused_peers() -> PackedStringArray:
	return _refused_peers.duplicate()


## The last failure of the seat file this run ("" when none).
func get_seat_error() -> String:
	return _seat_error


## Names browsers used since the server started that were refused and are still not allowed.
func get_refused_hosts() -> PackedStringArray:
	var out := PackedStringArray()
	for host in _guard.refused_hosts():
		if not _guard.allows_host(host):
			out.append(host)
	return out


## The snapshot players receive right now (what a new connection gets when [param map_changed]).
func get_state_snapshot(map_changed: bool = false) -> Dictionary:
	return _snapshot(map_changed)


## Seats for the characters on the open map (created when missing, labelled with the character's player; the shared
## table's party).
func sync_seats() -> void:
	if _enc == null:
		return
	var sync: CharacterSync = Session.characters
	for creature_id: String in sync.links:
		var c := _enc.get_creature(creature_id)
		var cid := str(sync.links[creature_id])
		seats.ensure(cid, c.name if c != null else "", Coerce.to_str(sync.record(cid).get("player"), ""))


## The Seats tab's rows: every seat ({id, character_id, name, player_label, paired, last_seen, locked, max_devices,
## on_map, creature_id, devices, conns}), the ones on the open map first; then the player creatures of the map that
## are no character yet ({missing: true, name, creature_id}).
func get_seat_rows() -> Array[Dictionary]:
	var sync: CharacterSync = Session.characters
	var on: Array[Dictionary] = []
	var off: Array[Dictionary] = []
	for s in seats.list():
		var cid := str(s["character_id"])
		var c := sync.creature_for(cid) if _enc != null else null
		var row := s.duplicate()
		row.erase("token")
		row["name"] = c.name if c != null else str(s["name"])
		row["on_map"] = c != null
		row["creature_id"] = c.id if c != null else ""
		row.merge(hub.seat_status(str(s["id"])), true)
		(on if c != null else off).append(row)
	on.append_array(off)
	if _enc != null:
		for c in _enc.creatures:
			if c.is_player and sync.character_of(c.id) == "":
				on.append({"missing": true, "name": c.name, "creature_id": c.id})
	return on


## The shared table tablet's link: http://<address>/play#t=<token> (the token is made the first time).
func table_link(base: String = "") -> String:
	var b := base if base != "" else get_link_base()
	return "%splay#t=%s" % [b if b.ends_with("/") else b + "/", seats.table_token()]


## A new table link; the tablet on the old one must scan again.
func revoke_table_link() -> String:
	hub.revoke_table()
	return table_link()


## http://<address>/play#k=<token>; [param base] "" = the chosen address (get_link_base()).
func join_link(seat_id: String, base: String = "") -> String:
	var s := seats.get_seat(seat_id)
	if s.is_empty():
		return ""
	var b := base if base != "" else get_link_base()
	return "%splay#k=%s" % [b if b.ends_with("/") else b + "/", s["token"]]


## Addresses links can use: the site's room while live, this computer's LAN addresses, then <hostname>.local (phones
## resolve it on iOS and Android 12+).
func get_link_bases() -> PackedStringArray:
	var out := get_urls()
	var host := PlayerViewGuard.machine_hostname()
	if _running and host != "":
		out.append("http://%s.local:%d/" % [host.get_slice(".", 0), _port])
	return out


## The internet address while the room on 5e.illegal.audio is live, else the DM's pick of the local ones.
func get_link_base() -> String:
	if _running and tunnel.is_live():
		return tunnel.base
	var bases := get_link_bases()
	var chosen := str(Session.get_setting(SETTING_LINK_BASE, ""))
	if chosen in bases:
		return chosen
	return bases[0] if not bases.is_empty() else "http://127.0.0.1:%d/" % get_configured_port()


func set_link_base(url: String) -> void:
	Session.set_setting(SETTING_LINK_BASE, url)


## Closes the seat's phones (4001; they stay away until the player taps Reconnect). Returns how many.
func kick_seat(seat_id: String) -> int:
	return hub.kick(seat_id)


## A new link for the seat; the old one and its phones (4003) stop working. Returns the new token.
func repair_seat(seat_id: String) -> String:
	return hub.revoke(seat_id)


func remove_seat(seat_id: String) -> bool:
	return hub.remove_seat(seat_id)


## A locked seat's phone shows everything but cannot move or roll.
func lock_seat(seat_id: String, on: bool) -> void:
	hub.set_locked(seat_id, on)


## 1 or 2 devices (decision D26); a 3rd closes the oldest.
func set_seat_devices(seat_id: String, n: int) -> void:
	seats.set_max_devices(seat_id, n)


func set_seat_label(seat_id: String, label: String) -> void:
	seats.set_label(seat_id, label)


## Every socket for the DM: {role (player, tv, classic, hello), seat, name, ip, device, since, msgs, rejected}.
func get_connections() -> Array[Dictionary]:
	return hub.connections()


func get_dm_messages() -> Array[Dictionary]:
	return hub.dm_messages()


func is_move_own_turn() -> bool:
	return bool(Session.get_setting(SETTING_MOVE_OWN_TURN, false))


func set_move_own_turn(on: bool) -> void:
	Session.set_setting(SETTING_MOVE_OWN_TURN, on)
	hub.move_own_turn = on
	hub.flush_me()


## "auto", "on" or "off" (see SETTING_CLASSIC_MOVES).
func get_classic_moves() -> String:
	var v := str(Session.get_setting(SETTING_CLASSIC_MOVES, "auto"))
	return v if v in ["auto", "on", "off"] else "auto"


## Phones may send a photo for an AI token (every paid call still needs the DM's approval).
func is_portraits_enabled() -> bool:
	return bool(Session.get_setting(SETTING_PORTRAITS, false))


func set_portraits_enabled(on: bool) -> void:
	Session.set_setting(SETTING_PORTRAITS, on)
	hub.portraits.enabled = on
	hub.flush_me()


## Every phone shows the table but cannot act (not remembered: the next start lets them act again).
func is_paused() -> bool:
	return hub.paused


func set_paused(on: bool) -> void:
	hub.set_paused(on)


func set_classic_moves(mode: String) -> void:
	Session.set_setting(SETTING_CLASSIC_MOVES, mode if mode in ["auto", "on", "off"] else "auto")


## Whether the shared page's token drags are applied now (decision D29).
func classic_moves_allowed() -> bool:
	match get_classic_moves():
		"on":
			return true
		"off":
			return false
	return not every_pc_linked()


## Every player creature on the open map is a character whose seat a phone has joined (since its last re-pair).
func every_pc_linked() -> bool:
	if _enc == null:
		return false
	var sync: CharacterSync = Session.characters
	var any := false
	for c in _enc.creatures:
		if not c.is_player:
			continue
		any = true
		var cid := sync.character_of(c.id)
		var seat := seats.seat_for_character(cid) if cid != "" else {}
		if seat.is_empty() or not bool(seat.get("paired", false)):
			return false
	return any


## Printable join cards for every seat (or [param seat_ids]) at [param path] ("" = join_cards_path); the written
## file's path ("" on failure).
func write_join_cards(seat_ids: PackedStringArray = PackedStringArray(), path: String = "") -> String:
	var cards: Array[Dictionary] = []
	for row in get_seat_rows():
		if row.get("missing", false) or (not seat_ids.is_empty() and not str(row["id"]) in seat_ids):
			continue
		cards.append({"name": row["name"], "player": row["player_label"], "url": join_link(str(row["id"])),
			"image": JoinCards.image_data(seat_art(row))})
	return JoinCards.write(cards, path if path != "" else join_cards_path)


## The art of a seat row for the DM (names repeat): its creature's token, else the character's portrait or sprite.
func seat_art(row: Dictionary) -> String:
	if str(row.get("creature_id", "")) != "" and _enc != null:
		var c := _enc.get_creature(str(row["creature_id"]))
		if c != null and c.token_path != "" and FileAccess.file_exists(c.token_path):
			return c.token_path
	var cid := str(row.get("character_id", ""))
	if not CharacterRecord.is_valid_id(cid):
		return ""
	var rec: Dictionary = CharacterStore.load_record(cid).get("data", {})
	var portrait := PlayerProjection.portrait_file(rec)
	if portrait != "":
		return portrait
	var sprite := Coerce.to_str(rec.get("sprite"), "")
	var p := ConfigManager.get_base_dir().path_join("player_sprites").path_join(sprite)
	return p if sprite != "" and FileAccess.file_exists(p) else ""


## LAN IPv4 addresses players can reach, best first: private ranges before others, VPN/tunnel
## interfaces last, virtual bridges skipped.
static func lan_addresses() -> PackedStringArray:
	var scored: Array = []
	for iface in IP.get_local_interfaces():
		var iface_name := str(iface.get("name", "")).to_lower()
		if iface_name == "lo" or _has_prefix(iface_name, ["docker", "br-", "veth", "virbr", "vmnet", "vboxnet"]):
			continue
		for a in iface.get("addresses", []):
			var ip := str(a)
			if not _is_lan_ipv4(ip):
				continue
			var pri := 0 if _is_private_ipv4(ip) else 1
			if _has_prefix(iface_name, ["tun", "tailscale", "wg", "zt", "utun"]):
				pri = 2
			scored.append([pri, iface_name, ip])
	if scored.is_empty():
		for a in IP.get_local_addresses():
			if _is_lan_ipv4(str(a)):
				scored.append([1, "", str(a)])
	scored.sort_custom(func(x: Array, y: Array) -> bool:
		return x[0] < y[0] if x[0] != y[0] else (x[1] < y[1] if x[1] != y[1] else x[2] < y[2]))
	var out := PackedStringArray()
	for s: Array in scored:
		if not out.has(s[2]):
			out.append(s[2])
	return out


func _process(_delta: float) -> void:
	_server.poll()
	tunnel.poll()
	hub.poll(Time.get_ticks_msec())
	var n := _server.client_count()
	if n != _last_clients:
		_last_clients = n
		_update_players()
	if n == 0:
		return
	var now := Time.get_ticks_msec()
	var since := now - _last_push_ms
	if (_dirty and since >= PUSH_MIN_INTERVAL_MS) or since >= KEEPALIVE_MS:
		if since >= KEEPALIVE_MS:
			if _map_key != PlayerViewMedia.file_key(str(_map.get("serve_path", ""))) \
					or str(_map.get("player_version", "")) != PlayerViewMedia.player_version(Session.map_path if _enc != null else ""):
				_refresh_map()   # the map file itself changed on disk, or its player version came or went
			elif _living.enabled or is_living_web_enabled():
				_refresh_living()   # the DM may have changed the map's living settings
		_push_all()


func _route(_method: String, path: String, headers: Dictionary) -> Dictionary:
	var app := _app_files.route(path, headers, Session.APP_TITLE)
	if not app.is_empty():
		return app
	match path:
		"/", "/index.html":
			var living_on := is_living_web_enabled() and not _client_html_living.is_empty()
			return {"status": 200, "mime": "text/html; charset=utf-8", "body": _client_html_living if living_on else _client_html}
		"/living.js":
			if not is_living_web_enabled() or _living_js.is_empty():
				return {}
			return {"status": 200, "mime": "application/javascript; charset=utf-8", "body": _living_js}
		"/living/mask.png":
			if not _living.enabled:
				return {}
			return {"status": 200, "mime": "image/png", "body": _living.mask_png, "cache": "public, max-age=300"}
		"/living/noise.png":
			if not _living.enabled or _living.noise_png.is_empty():
				return {}
			return {"status": 200, "mime": "image/png", "body": _living.noise_png, "cache": "public, max-age=300"}
		"/favicon.ico":
			return {"status": 204}   # browsers ask for it on every load; keep their console clean
		"/map":
			if not _map.get("exists", false):
				return {"status": 204}
			# The client first probes /map with an <img>; for a video that would download the whole
			# file for nothing (Accept: image/...), so it gets an empty answer and the <video> the bytes.
			if _map["is_video"] and str(headers.get("accept", "")).begins_with("image/"):
				return {"status": 204}
			return {"status": 200, "mime": _map["mime"], "file": _map["serve_path"]}
	if path.begins_with(PhonePortraits.DRAFT_PREFIX):
		return hub.portraits.draft_route(path)
	if path.begins_with("/portrait/"):
		return _portrait(path.substr(10))
	if path.begins_with(PlayerHandouts.PREFIX):
		return handouts.route(path)
	if path.begins_with("/token/"):
		# /token/<id> = the processed art (the original until it is ready), /token/<id>/original = the file itself
		var parts := path.substr(7).split("/")
		var original := parts.size() == 2 and parts[1] == "original"
		var c := _enc.get_creature(parts[0]) if _enc != null and (parts.size() == 1 or original) else null
		if c == null or not c.is_visible or c.token_path == "" or not FileAccess.file_exists(c.token_path):
			return {"status": 404, "mime": "text/plain", "body": "Token not found".to_utf8_buffer()}
		var art := {"file": c.token_path, "png": false} if original else _art_info(c.token_path)
		return {"status": 200, "mime": "image/png" if art["png"] else PlayerViewMedia.token_mime(c.token_path),
			"file": art["file"], "cache": "public, max-age=300", "ranges": false}
	return {}


func _on_ws_opened(conn: PlayerHttpServer.Conn) -> void:
	if conn.path == PlayerHub.PATH:
		hub.on_open(conn)
		return
	_send_state(conn)


func _on_ws_closed(conn: PlayerHttpServer.Conn) -> void:
	if conn.path == PlayerHub.PATH:
		hub.on_closed(conn)


func _on_ws_text(conn: PlayerHttpServer.Conn, text: String) -> void:
	if conn.path == PlayerHub.PATH:
		hub.on_text(conn, text)
		return
	var json := JSON.new()
	if json.parse(text) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return
	var msg: Dictionary = json.data
	if typeof(msg.get("type")) != TYPE_STRING or msg["type"] != "token_move" or typeof(msg.get("id")) != TYPE_STRING:
		return
	if not classic_moves_allowed() or not _classic_may_move(msg["id"]):
		_mark_dirty()   # the next snapshot puts the token back
		return
	var v := PlayerViewState.validate_move(_enc, msg)
	if v["ok"] and _enc.move_creature(v["id"], v["cell"], &"player"):
		_push_all()
	else:
		_mark_dirty()   # the next (coalesced) snapshot puts the token back where it belongs


## The phones' rules hold on the shared page too: a paused seat's tokens stay put, and with the own-turn switch on,
## only the creature whose turn it is (or its summons) moves during a fight.
func _classic_may_move(id: String) -> bool:
	var c := _enc.get_creature(id) if _enc != null else null
	if c == null:
		return true   # validate_move refuses it
	var owner_id := c.summoned_by if c.summoned_by != "" else c.id
	var cid: String = Session.characters.character_of(owner_id)
	if cid != "" and (hub.paused or bool(seats.seat_for_character(cid).get("locked", false))):
		return false
	if is_move_own_turn() and _enc.initiative.in_combat:
		var active := _enc.initiative.get_active()
		return active != null and (active.id == c.id or active.id == c.summoned_by)
	return true


func _update_players() -> void:
	var n := get_player_count()
	if n != _last_players:
		_last_players = n
		clients_changed.emit(n)


func _on_seats_failed(message: String) -> void:
	var now := Time.get_ticks_msec()
	if message == _seat_error and now - _seat_error_ms < SEAT_ERROR_REPEAT_MS:
		return
	_seat_error = message
	_seat_error_ms = now
	notice.emit(message, &"error")
	seats_changed.emit()


## One snapshot to one client; map_changed when this client has not seen the current map yet.
func _send_state(conn: PlayerHttpServer.Conn) -> void:
	var map_changed: bool = conn.data.get("map_key", null) != _map_key
	conn.data["map_key"] = _map_key
	_server.send_text(conn, JSON.stringify(_snapshot(map_changed)))


func _push_all() -> void:
	_dirty = false
	_last_push_ms = Time.get_ticks_msec()
	if not hub.conns().is_empty():
		hub.push_state(_snapshot(false), _map_key, handouts.public_list())
	var clients := _server.ws_clients("/ws")
	if clients.is_empty():
		return
	var st := _snapshot(false)
	var text := JSON.stringify(st)
	var changed_text := ""
	for conn in clients:
		if conn.data.get("map_key", null) != _map_key:
			if changed_text == "":
				st["map_changed"] = true
				changed_text = JSON.stringify(st)
			conn.data["map_key"] = _map_key
			_server.send_text(conn, changed_text)
		else:
			_server.send_text(conn, text)


func _on_encounter_started(enc: EncounterState) -> void:
	handouts.end_read_aloud_elsewhere(enc.map_path if enc != null else "")
	_bind(enc)
	if is_autostart() and not _running:
		start()


func _on_encounter_ended() -> void:
	_bind(null)


func _bind(enc: EncounterState) -> void:
	if _enc != null:
		for pair: Array in _signal_map():
			if (pair[0] as Signal).is_connected(pair[1]):
				(pair[0] as Signal).disconnect(pair[1])
	_enc = enc
	if _enc != null:
		for pair: Array in _signal_map():
			(pair[0] as Signal).connect(pair[1])
	hub.bind(_enc, Session.characters)
	if _running:
		sync_seats()
	_refresh_map()
	_mark_dirty()


func _signal_map() -> Array:
	return [
		[_enc.creature_added, _on_creature], [_enc.creature_removed, _on_creature],
		[_enc.creature_changed, _on_creature_changed], [_enc.effect_added, _on_effect],
		[_enc.effect_removed, _on_effect], [_enc.effect_changed, _on_effect],
		[_enc.combat_changed, _mark_dirty], [_enc.geometry_changed, _on_geometry], [_enc.hidden_changed, _mark_dirty],
	]


func _on_creature(_c: CreatureState) -> void:
	_mark_dirty()


func _on_creature_changed(_c: CreatureState, _what: StringName) -> void:
	_mark_dirty()


func _on_effect(_e: MapEffect) -> void:
	_mark_dirty()


func _on_geometry(_geo: GridGeometry) -> void:
	_refresh_living()
	_mark_dirty()


func _on_turns_changed(_id: String) -> void:
	hub.flush_me.call_deferred()


func _mark_dirty() -> void:
	_dirty = true


## The V1 snapshot, plus "living" when the living-map-in-browsers setting is on.
func _snapshot(map_changed: bool) -> Dictionary:
	var st := PlayerViewState.snapshot(_enc, _map, map_changed, _art_versions())
	if is_living_web_enabled():
		var entry := _living.state_entry()
		st["living"] = entry if not entry.is_empty() else {"enabled": false}
	return st


## token_path -> {"v": version, "fill": drawn share of the served image} for the visible creatures' art; the
## version changes when the file or its processed art changes, so browsers refetch it.
func _art_versions() -> Dictionary:
	var out := {}
	if _enc == null:
		return out
	for c in _enc.creatures:
		var p := c.token_path
		if p == "" or out.has(p) or not c.is_visible:
			continue
		var e := _art_info(p)
		out[p] = {"v": e["version"], "fill": e["fill"]}
	return out


## TokenArt.web_art(path), looked up again at most every ART_CHECK_MS (or once processed art is ready).
func _art_info(p: String) -> Dictionary:
	var now := Time.get_ticks_msec()
	var entry: Dictionary = _art.get(p, {})
	if entry.is_empty() or now - int(entry["checked"]) >= ART_CHECK_MS:
		entry = TokenArt.web_art(p, TokenDisplay.outline_mode(), _on_token_art_ready)
		entry["checked"] = now
		_art[p] = entry
	return entry


func _on_token_art_ready() -> void:
	_art.clear()
	_mark_dirty()


func _on_token_art_setting(what: StringName) -> void:
	if what == &"outline":
		_on_token_art_ready()


## Players see the map's player version when it has one (decision D35).
func _refresh_map() -> void:
	var path: String = Session.map_path if _enc != null else ""
	var player := PlayerViewMedia.player_version(path)
	_map = PlayerViewMedia.describe(player if player != "" else path)
	_map["player_version"] = player
	_map_key = str(_map.get("key", ""))
	_refresh_living()
	_dirty = true


func _refresh_living() -> void:
	if _enc == null or not is_living_web_enabled() or _map.get("kind", &"") != MediaFiles.KIND_IMAGE:
		_living.reset()
		return
	var geo := _enc.geometry
	_living.cache_dir = living_cache_dir
	_living.request(str(_map["serve_path"]), Vector2(int(_map["width"]), int(_map["height"])),
		Vector2i(geo.cols, geo.rows) if geo != null else _enc.dims,
		Session.get_map_settings().get("living", {}), bool(Session.get_setting("living_map_default", false)))


## A seat's accepted portrait (BASE/_characters/<id>/portrait.png, PlayerProjection.portrait_file); raw photos are
## never served.
func _portrait(character_id: String) -> Dictionary:
	if not CharacterRecord.is_valid_id(character_id) or seats.seat_for_character(character_id).is_empty():
		return {}
	var p := PlayerProjection.portrait_file(CharacterStore.load_record(character_id).get("data", {}))
	if p == "":
		return {}
	return {"status": 200, "mime": "image/png", "file": p, "cache": "public, max-age=300", "ranges": false}


func _make_urls(port: int) -> PackedStringArray:
	var out := PackedStringArray()
	for ip in lan_addresses():
		out.append("http://%s:%d/" % [ip, port])
	if out.is_empty():
		out.append("http://127.0.0.1:%d/" % port)
	return out


static func _has_prefix(s: String, prefixes: Array) -> bool:
	for p: String in prefixes:
		if s.begins_with(p):
			return true
	return false


static func _is_lan_ipv4(ip: String) -> bool:
	return ip.is_valid_ip_address() and not ip.contains(":") and not ip.begins_with("127.") \
		and not ip.begins_with("169.254.") and ip != "0.0.0.0"


static func _is_private_ipv4(ip: String) -> bool:
	if ip.begins_with("10.") or ip.begins_with("192.168."):
		return true
	if ip.begins_with("172."):
		var second := ip.split(".")[1].to_int()
		return second >= 16 and second <= 31
	return false
