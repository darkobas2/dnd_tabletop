class_name SiteTunnel
extends RefCounted

## Players over the internet: the game keeps one WebSocket open to its room on the download site (signed in with
## SiteAccount), and every phone that opens the room's address arrives through it as a TunnelPeer on [member server],
## so no port has to be open on this computer. Messages are binary: [type u8][stream id u32 LE][payload]; the site
## also sends text JSON ({t: "ready", base}). Polled by PlayerViewServer.

signal changed

enum State { OFF, CONNECTING, LIVE, WAITING }

const T_OPEN := 1
const T_DATA := 2
const T_CLOSE := 3
const T_ACK := 4
const CHUNK := 64 * 1024
const BUFFER := 8 * 1024 * 1024
## Bytes queued on the site's socket before the peers wait.
const OUT_LIMIT := 4 * 1024 * 1024
const RETRY_MIN_MS := 2000
const RETRY_MAX_MS := 30000
const ROOM_FILE := "user://site_room.cfg"
const ENV_ROOM := "DND_ROOM_CODE"
## Close codes the site uses.
const CLOSE_SIGNED_OUT := 4401
const CLOSE_TAKEN := 4403
const CLOSE_REPLACED := 4409
const CODE_CHARS := "abcdefghijkmnpqrstuvwxyz23456789"
const CODE_LEN := 12

var server: PlayerHttpServer
var state := State.OFF
## The address phones open (https://play.../join/<code>/), from the site; "" until live.
var base := ""
## Why the room is not live, for the DM ("" when it is).
var message := ""

var _ws: WebSocketPeer
var _peers := {}
var _retry_at := 0
var _backoff := RETRY_MIN_MS


func start(srv: PlayerHttpServer) -> void:
	server = srv
	if state != State.OFF:
		return
	_set_state(State.CONNECTING, "")
	_retry_at = 0
	_backoff = RETRY_MIN_MS


func stop() -> void:
	if _ws != null:
		_ws.close(1000, "table closed")
		_ws = null
	_end_peers()
	base = ""
	_set_state(State.OFF, "")


func is_live() -> bool:
	return state == State.LIVE and base != ""


## The room's code: random, kept for this computer so printed join cards keep working.
static func room_code() -> String:
	var env := OS.get_environment(ENV_ROOM).strip_edges().to_lower()
	if is_valid_code(env):
		return env
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV):
		return new_code()
	var cfg := ConfigFile.new()
	if cfg.load(ROOM_FILE) == OK and is_valid_code(str(cfg.get_value("room", "code", ""))):
		return str(cfg.get_value("room", "code"))
	return renew_code()


## A new code (the old address stops working).
static func renew_code() -> String:
	var code := new_code()
	if not OS.has_environment(ConfigManager.ASSETS_READONLY_ENV):
		var cfg := ConfigFile.new()
		cfg.set_value("room", "code", code)
		cfg.save(ROOM_FILE)
	return code


static func new_code() -> String:
	var bytes := Crypto.new().generate_random_bytes(CODE_LEN)
	var out := ""
	for b in bytes:
		out += CODE_CHARS[b % CODE_CHARS.length()]
	return out


static func is_valid_code(code: String) -> bool:
	if code.length() != CODE_LEN:
		return false
	for ch in code:
		if not CODE_CHARS.contains(ch):
			return false
	return true


static func room_url(code: String) -> String:
	var site := SiteAccount.url()
	var ws := "wss://" + site.substr(8) if site.begins_with("https://") else "ws://" + site.trim_prefix("http://")
	return ws + "/api/room/" + code


func poll() -> void:
	if state == State.OFF:
		return
	var now := Time.get_ticks_msec()
	if _ws == null:
		if now >= _retry_at:
			_connect()
		return
	_ws.poll()
	match _ws.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			while _ws.get_available_packet_count() > 0:
				var pkt := _ws.get_packet()
				if _ws.was_string_packet():
					_on_text(pkt.get_string_from_utf8())
				else:
					_on_binary(pkt)
			_flush()
		WebSocketPeer.STATE_CLOSED:
			_on_closed(_ws.get_close_code(), _ws.get_close_reason())


func _connect() -> void:
	var tok := SiteAccount.token()
	if tok == "":
		_wait("Sign in to 5e.illegal.audio first (🔑 API key in the launcher).", RETRY_MIN_MS)   # opens soon after signing in
		return
	var url := room_url(room_code())
	var refused := GeminiHttp.refusal(url.replace("wss://", "https://").replace("ws://", "http://"))
	if refused != "":
		_wait(refused, RETRY_MAX_MS)
		return
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = BUFFER
	_ws.outbound_buffer_size = BUFFER
	_ws.handshake_headers = PackedStringArray(["Authorization: Bearer " + tok])
	if _ws.connect_to_url(url) != OK:
		_ws = null
		_wait("Could not reach %s." % SiteAccount.url(), _next_backoff())
		return
	_set_state(State.CONNECTING, "")


func _on_text(text: String) -> void:
	var msg: Variant = JSON.parse_string(text)
	if not msg is Dictionary:
		return
	if str(msg.get("t", "")) == "ready":
		base = str(msg.get("base", ""))
		_backoff = RETRY_MIN_MS
		_set_state(State.LIVE, "")


func _on_binary(pkt: PackedByteArray) -> void:
	if pkt.size() < 5:
		return
	var type := pkt[0]
	var id := pkt.decode_u32(1)
	var payload := pkt.slice(5)
	match type:
		T_OPEN:
			var info: Variant = JSON.parse_string(payload.get_string_from_utf8())
			var peer := TunnelPeer.new()
			peer.id = id
			var ip := str(info.get("ip", "")) if info is Dictionary else ""
			if server == null or not server.add_tunnel(peer, ip if ip != "" else "tunnel"):
				_send(T_CLOSE, id, PackedByteArray())
				return
			_peers[id] = peer
		T_DATA:
			var peer: TunnelPeer = _peers.get(id)
			if peer != null:
				peer.inbox.append_array(payload)
		T_CLOSE:
			var peer: TunnelPeer = _peers.get(id)
			if peer != null:
				peer.remote_closed = true
				_peers.erase(id)
		T_ACK:
			var peer: TunnelPeer = _peers.get(id)
			if peer != null and payload.size() >= 4:
				peer.unacked = maxi(0, peer.unacked - payload.decode_u32(0))


func _flush() -> void:
	for id: int in _peers.keys():
		var peer: TunnelPeer = _peers[id]
		while not peer.outbox.is_empty() and _ws.get_current_outbound_buffered_amount() < OUT_LIMIT:
			var n := mini(CHUNK, peer.outbox.size())
			_send(T_DATA, id, peer.outbox.slice(0, n))
			peer.unacked += n
			peer.outbox = peer.outbox.slice(n)
		if peer.local_closed and peer.outbox.is_empty():
			_send(T_CLOSE, id, PackedByteArray())
			_peers.erase(id)


func _send(type: int, id: int, payload: PackedByteArray) -> void:
	var pkt := PackedByteArray([type, 0, 0, 0, 0])
	pkt.encode_u32(1, id)
	pkt.append_array(payload)
	_ws.put_packet(pkt)


func _on_closed(code: int, reason: String) -> void:
	_ws = null
	_end_peers()
	base = ""
	match code:
		CLOSE_SIGNED_OUT:
			_wait(reason if reason != "" else "Sign in to 5e.illegal.audio again.", RETRY_MAX_MS)
		CLOSE_TAKEN:
			renew_code()
			_wait("", 0)
		CLOSE_REPLACED:
			_set_state(State.OFF, reason if reason != "" else "The table was opened on another computer.")
		_:
			_wait("Lost the connection to %s; trying again." % SiteAccount.url(), _next_backoff())


func _wait(why: String, ms: int) -> void:
	_retry_at = Time.get_ticks_msec() + ms
	_set_state(State.WAITING, why)


func _next_backoff() -> int:
	var b := _backoff
	_backoff = mini(_backoff * 2, RETRY_MAX_MS)
	return b


func _end_peers() -> void:
	for peer: TunnelPeer in _peers.values():
		peer.remote_closed = true
	_peers.clear()


func _set_state(s: State, why: String) -> void:
	if s == state and why == message:
		return
	state = s
	message = why
	changed.emit()
