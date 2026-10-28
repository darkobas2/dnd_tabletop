class_name PlayerHttpServer
extends RefCounted

## Non-blocking HTTP/1.1 + WebSocket (RFC 6455) server on one port, polled from _process: [member guard]
## vets each request, [member route] answers it, the [member ws_paths] upgrade in place; the owner sends with
## send_text/send_many/broadcast.

signal ws_opened(conn: Conn)
signal ws_text(conn: Conn, text: String)
signal ws_closed(conn: Conn)

const CHUNK := 64 * 1024
## Bytes sent per poll across all connections (~120 MB/s at 60 fps) so a big video never stalls a frame.
const SEND_BUDGET_PER_POLL := 2 * 1024 * 1024
const MAX_CONNECTIONS := 128
const MAX_HEADER_BYTES := 16 * 1024
const WS_GUID := "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
const CLOSE_GRACE_MS := 500
const STATUS_TEXT := {
	200: "OK", 204: "No Content", 206: "Partial Content", 400: "Bad Request", 403: "Forbidden",
	404: "Not Found", 405: "Method Not Allowed", 416: "Range Not Satisfiable", 426: "Upgrade Required",
	429: "Too Many Requests", 431: "Request Header Fields Too Large", 500: "Internal Server Error",
}
## On every HTTP response: no MIME sniffing, no Referer to other sites, never inside a frame.
const SECURITY_HEADERS := "X-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nX-Frame-Options: DENY\r\nContent-Security-Policy: frame-ancestors 'none'\r\n"
const BASE_HEADERS := "X-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nX-Frame-Options: DENY\r\n"


class Conn:
	extends RefCounted
	var tcp: StreamPeerTCP
	## Set instead of [member tcp] for a phone that came through the site (SiteTunnel).
	var tunnel: TunnelPeer
	var host := ""
	var inbuf := PackedByteArray()
	var out := PackedByteArray()
	var file: FileAccess = null
	var file_remaining := 0
	var responding := false
	var keep_alive := true
	var last_activity_ms := 0
	var dead := false
	var is_ws := false
	var close_when_flushed := false
	var last_ping_ms := 0
	## Set when a Close frame was sent first by the server: the TCP socket stays open briefly so
	## the peer receives it (closing it at once would turn into a reset that discards the frame).
	var closing_ms := 0
	var peer_closed := false
	var frag_opcode := 0
	var frag := PackedByteArray()
	## The upgrade request: path (no query), Origin and User-Agent.
	var path := ""
	var origin := ""
	var user_agent := ""
	var opened_ms := 0
	## Per-connection overrides of the server's limits (0 = the server's).
	var max_message := 0
	var ping_ms := 0
	var timeout_ms := 0
	## Free for the owner (per-client state such as the map key last sent).
	var data := {}


## func(method: String, path: String, headers: Dictionary) -> Dictionary. Return {} for 404, or
## {status, mime, body: PackedByteArray} / {status, mime, file: abs_path, ranges := true} /
## {status: 204}; optional "cache" (Cache-Control value) and "extra" (raw header lines).
var route: Callable
## func(path: String, headers: Dictionary, websocket: bool) -> Dictionary, asked before anything else for
## every request, WebSocket upgrades included: {} lets it through, otherwise the response sent instead
## (then the connection closes). Unset: everything goes through.
var guard: Callable
## func(conn: Conn, path: String, headers: Dictionary) -> Dictionary, asked for an upgrade on one of the
## [member ws_paths] after [member guard]: {} accepts it, otherwise the response sent instead (e.g. 429).
var upgrade_guard: Callable
## Paths a WebSocket may be opened on (without the query).
var ws_paths := PackedStringArray(["/ws"])
## func(ip: String) -> bool: whether a peer may connect at all; others are dropped at once. Unset: everyone.
var peer_filter: Callable
var bytes_sent_last_poll := 0
var max_ws_message := 64 * 1024
## A WebSocket peer that stops reading is dropped once this much output is queued for it.
var max_ws_backlog := 4 * 1024 * 1024
var keepalive_timeout_ms := 15000
var ws_ping_ms := 20000
## A peer that sent nothing (not even a pong) for this long is dropped.
var ws_timeout_ms := 45000

var _listener := TCPServer.new()
var _conns: Array[Conn] = []
var _fair_share := SEND_BUDGET_PER_POLL
var _budget_left := SEND_BUDGET_PER_POLL
var _rr := 0


func start(port: int, bind: String = "*") -> Error:
	return _listener.listen(port, bind)


## A connection through the site's room from the phone at [param ip]: false when the server is full.
func add_tunnel(peer: TunnelPeer, ip: String) -> bool:
	if _conns.size() >= MAX_CONNECTIONS:
		return false
	var c := Conn.new()
	c.tunnel = peer
	c.host = ip
	c.last_activity_ms = Time.get_ticks_msec()
	c.last_ping_ms = c.last_activity_ms
	_conns.append(c)
	return true


## Flushes what it can, closes every connection and stops listening.
func stop() -> void:
	for c in _conns:
		if c.is_ws and not c.close_when_flushed:
			c.out.append_array(ws_frame(0x8, _close_payload(1001, "Server shutting down")))
		if not c.dead and not c.out.is_empty():
			_put(c, c.out)
		_drop(c)
	_conns.clear()
	_listener.stop()


func is_listening() -> bool:
	return _listener.is_listening()


func get_port() -> int:
	return _listener.get_local_port() if _listener.is_listening() else 0


func client_count() -> int:
	var n := 0
	for c in _conns:
		if c.is_ws and not c.dead:
			n += 1
	return n


## Open WebSockets, all of them or those opened on [param path].
func ws_clients(path: String = "") -> Array[Conn]:
	var out: Array[Conn] = []
	for c in _conns:
		if c.is_ws and not c.dead and not c.close_when_flushed and (path == "" or c.path == path):
			out.append(c)
	return out


## WebSockets (closing ones included) from the peer address [param ip].
func ws_count_from(ip: String) -> int:
	var n := 0
	for c in _conns:
		if c.is_ws and not c.dead and c.host == ip:
			n += 1
	return n


## Accepts, reads, routes and pumps every connection. Call once per frame.
func poll() -> void:
	var now := Time.get_ticks_msec()
	while _listener.is_connection_available():
		var tcp := _listener.take_connection()
		if tcp == null:
			break
		if _conns.size() >= MAX_CONNECTIONS:
			tcp.disconnect_from_host()
			continue
		if peer_filter.is_valid() and not peer_filter.call(tcp.get_connected_host()):
			tcp.disconnect_from_host()
			continue
		tcp.set_no_delay(true)
		var c := Conn.new()
		c.tcp = tcp
		c.host = tcp.get_connected_host()
		c.last_activity_ms = now
		c.last_ping_ms = now
		_conns.append(c)
	if _conns.is_empty():
		bytes_sent_last_poll = 0
		return
	var senders := 0
	for c in _conns:
		if not c.out.is_empty() or c.file_remaining > 0:
			senders += 1
	_fair_share = maxi(CHUNK, int(SEND_BUDGET_PER_POLL / float(maxi(senders, 1))))
	_budget_left = SEND_BUDGET_PER_POLL
	bytes_sent_last_poll = 0
	_rr = (_rr + 1) % _conns.size()   # rotate who gets bandwidth first
	var alive: Array[Conn] = []
	for i in _conns.size():
		var c := _conns[(i + _rr) % _conns.size()]
		_poll_conn(c, now)
		if not c.dead:
			alive.append(c)
	_conns = alive


func send_text(c: Conn, text: String) -> Error:
	if c == null or c.dead or not c.is_ws or c.close_when_flushed:
		return ERR_UNAVAILABLE
	c.out.append_array(ws_frame(0x1, text.to_utf8_buffer()))
	return OK


func broadcast(text: String) -> void:
	var frame := ws_frame(0x1, text.to_utf8_buffer())   # encode once for everybody
	for c in _conns:
		if c.is_ws and not c.dead and not c.close_when_flushed:
			c.out.append_array(frame)


## One text message to several sockets, encoded once.
func send_many(conns: Array[Conn], text: String) -> void:
	var frame := PackedByteArray()
	for c in conns:
		if c == null or c.dead or not c.is_ws or c.close_when_flushed:
			continue
		if frame.is_empty():
			frame = ws_frame(0x1, text.to_utf8_buffer())
		c.out.append_array(frame)


func close_ws(c: Conn, code: int = 1000, reason: String = "") -> void:
	if c == null or c.dead or not c.is_ws or c.close_when_flushed:
		return
	c.out.append_array(ws_frame(0x8, _close_payload(code, reason)))
	c.close_when_flushed = true


## Drops the connection at once, without a Close frame (a peer that went silent cannot answer one).
func disconnect_conn(c: Conn) -> void:
	if c != null and not c.dead:
		_drop(c)


func _poll_conn(c: Conn, now: int) -> void:
	if c.tunnel != null:
		if not c.tunnel.is_open():
			_drop(c)
			return
		if not c.tunnel.inbox.is_empty():
			c.inbuf.append_array(c.tunnel.read_all())
			c.last_activity_ms = now
	else:
		c.tcp.poll()
		if c.tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_drop(c)
			return
		var avail := c.tcp.get_available_bytes()
		if avail > 0:
			var r: Array = c.tcp.get_partial_data(avail)
			if r[0] != OK:
				_drop(c)
				return
			c.inbuf.append_array(r[1])
			c.last_activity_ms = now
	if c.is_ws:
		if c.close_when_flushed:
			c.inbuf.clear()   # only the peer's Close reply is expected now
		else:
			_ws_read(c)
		if not c.dead and not c.close_when_flushed:
			if now - c.last_activity_ms > (c.timeout_ms if c.timeout_ms > 0 else ws_timeout_ms) or c.out.size() > max_ws_backlog:
				_drop(c)
				return
			if now - c.last_ping_ms > (c.ping_ms if c.ping_ms > 0 else ws_ping_ms):
				c.out.append_array(ws_frame(0x9, PackedByteArray()))
				c.last_ping_ms = now
	elif not c.responding:
		var idx := _find_header_end(c.inbuf)
		if (idx < 0 and c.inbuf.size() > MAX_HEADER_BYTES) or idx > MAX_HEADER_BYTES:
			c.keep_alive = false
			_respond(c, {"status": 431}, false)
		elif idx >= 0:
			var head := c.inbuf.slice(0, idx).get_string_from_ascii()
			c.inbuf = c.inbuf.slice(idx + 4)
			_handle_request(c, head)
	if c.dead:
		return
	_pump(c)
	if not c.dead and not c.is_ws and not c.responding and now - c.last_activity_ms > keepalive_timeout_ms:
		_drop(c)


static func _find_header_end(b: PackedByteArray) -> int:
	var i := b.find(13)
	while i >= 0 and i + 3 < b.size():
		if b[i + 1] == 10 and b[i + 2] == 13 and b[i + 3] == 10:
			return i
		i = b.find(13, i + 1)
	return -1


func _handle_request(c: Conn, head: String) -> void:
	var lines := head.split("\r\n")
	var rl := lines[0].split(" ")
	if rl.size() != 3 or not rl[2].begins_with("HTTP/1."):
		c.keep_alive = false
		_respond(c, {"status": 400}, false)
		return
	var method := rl[0]
	var h := {}
	var hosts := 0
	for i in range(1, lines.size()):
		var k := lines[i].find(":")
		if k > 0:
			var key := lines[i].substr(0, k).strip_edges().to_lower()
			h[key] = lines[i].substr(k + 1).strip_edges()
			if key == "host":
				hosts += 1
	var path := rl[1].split("?")[0].uri_decode()
	var conn_hdr := str(h.get("connection", "")).to_lower()
	c.keep_alive = (rl[2] == "HTTP/1.1" and not conn_hdr.contains("close")) or conn_hdr.contains("keep-alive")
	if hosts > 1 or (hosts == 0 and rl[2] == "HTTP/1.1"):   # RFC 9112 §3.2: exactly one Host
		c.keep_alive = false
		_respond(c, {"status": 400}, false)
		return
	var upgrade := str(h.get("upgrade", "")).to_lower() == "websocket"
	if guard.is_valid():
		var refusal: Dictionary = guard.call(path, h, upgrade)
		if not refusal.is_empty():
			c.keep_alive = false
			_respond(c, refusal, method == "HEAD")
			return
	if upgrade:
		if path in ws_paths:
			var refusal: Dictionary = upgrade_guard.call(c, path, h) if upgrade_guard.is_valid() else {}
			if not refusal.is_empty():
				c.keep_alive = false
				_respond(c, refusal, false)
				return
			c.path = path
			c.origin = str(h.get("origin", ""))
			c.user_agent = str(h.get("user-agent", "")).left(256)
			_ws_accept(c, h)
		else:
			c.keep_alive = false
			_respond(c, {"status": 404}, false)
		return
	if path in ws_paths:
		c.keep_alive = false
		_respond(c, {"status": 426, "mime": "text/plain", "extra": "Upgrade: websocket\r\n",
			"body": "This address is the player view's WebSocket endpoint; open / instead.".to_utf8_buffer()}, false)
		return
	if method != "GET" and method != "HEAD":
		c.keep_alive = false   # a request body, if any, is never read
		_respond(c, {"status": 405, "extra": "Allow: GET, HEAD\r\n"}, false)
		return
	var res: Dictionary = route.call(method, path, h) if route.is_valid() else {}
	if res.is_empty():
		_respond(c, {"status": 404, "mime": "text/plain", "body": "Not found".to_utf8_buffer()}, method == "HEAD")
	elif res.has("file"):
		_serve_file(c, res, str(h.get("range", "")), method == "HEAD")
	else:
		_respond(c, res, method == "HEAD")


func _respond(c: Conn, res: Dictionary, head_only: bool) -> void:
	var status := int(res.get("status", 200))
	var body: PackedByteArray = res.get("body", PackedByteArray())
	var hdr := "HTTP/1.1 %d %s\r\n" % [status, STATUS_TEXT.get(status, "OK")]
	if status != 204:
		hdr += "Content-Type: %s\r\nContent-Length: %d\r\n" % [str(res.get("mime", "text/plain")), body.size()]
	hdr += "Cache-Control: %s\r\n%s%sConnection: %s\r\n\r\n" % [str(res.get("cache", "no-cache")),
		_security_headers(res), str(res.get("extra", "")), "keep-alive" if c.keep_alive else "close"]
	c.out.append_array(hdr.to_utf8_buffer())
	if not head_only and status != 204:
		c.out.append_array(body)
	c.responding = true


## A route's "csp" replaces the default Content-Security-Policy (frame-ancestors 'none' is always added).
static func _security_headers(res: Dictionary) -> String:
	var csp := str(res.get("csp", ""))
	if csp == "":
		return SECURITY_HEADERS
	return BASE_HEADERS + "Content-Security-Policy: %s; frame-ancestors 'none'\r\n" % csp


## "Range: bytes=a-b" -> [start, end] inclusive; [-1, -1] = ignore (full 200); [-2, -2] = 416.
static func parse_range(h: String, size: int) -> Array:
	h = h.strip_edges()
	if not h.to_lower().begins_with("bytes="):
		return [-1, -1]
	var spec := h.substr(6).strip_edges()
	if spec.contains(","):
		return [-1, -1]   # multi-range: RFC 9110 allows ignoring it
	var dash := spec.find("-")
	if dash < 0:
		return [-1, -1]
	var a := spec.substr(0, dash).strip_edges()
	var b := spec.substr(dash + 1).strip_edges()
	if a == "":   # suffix range: the last N bytes
		if not b.is_valid_int():
			return [-1, -1]
		var n := b.to_int()
		if n <= 0 or size == 0:
			return [-2, -2]
		return [maxi(0, size - n), size - 1]
	if not a.is_valid_int() or (b != "" and not b.is_valid_int()):
		return [-1, -1]
	var s := a.to_int()
	if b != "" and b.to_int() < s:
		return [-1, -1]
	if s >= size:
		return [-2, -2]
	return [s, size - 1 if b == "" else mini(b.to_int(), size - 1)]


func _serve_file(c: Conn, res: Dictionary, range_hdr: String, head_only: bool) -> void:
	var path: String = res["file"]
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		_respond(c, {"status": 404, "mime": "text/plain", "body": "Not found".to_utf8_buffer()}, head_only)
		return
	var size := f.get_length()
	var allow_ranges: bool = res.get("ranges", true)
	var r := parse_range(range_hdr, size) if allow_ranges else [-1, -1]
	if r[0] == -2:
		_respond(c, {"status": 416, "extra": "Content-Range: bytes */%d\r\n" % size}, head_only)
		return
	var first := 0
	var last := size - 1
	var status := 200
	var extra := "Accept-Ranges: bytes\r\n" if allow_ranges else ""
	if r[0] >= 0:
		first = r[0]
		last = r[1]
		status = 206
		extra += "Content-Range: bytes %d-%d/%d\r\n" % [first, last, size]
	var hdr := "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %d\r\nCache-Control: %s\r\n%s%sConnection: %s\r\n\r\n" % [
		status, STATUS_TEXT[status], str(res.get("mime", "application/octet-stream")), last - first + 1,
		str(res.get("cache", "no-cache")), _security_headers(res), extra, "keep-alive" if c.keep_alive else "close"]
	c.out.append_array(hdr.to_utf8_buffer())
	c.responding = true
	if not head_only and last >= first:
		f.seek(first)
		c.file = f
		c.file_remaining = last - first + 1


## Non-blocking send: put_partial_data until the socket buffer is full or the budget is used.
func _pump(c: Conn) -> void:
	var budget := mini(_fair_share, _budget_left)
	while budget > 0:
		if c.out.is_empty():
			if c.file != null and c.file_remaining > 0:
				c.out = c.file.get_buffer(mini(CHUNK, c.file_remaining))
				if c.out.is_empty():
					c.file_remaining = 0
					break
				c.file_remaining -= c.out.size()
			else:
				break
		var sent := _put(c, c.out)
		if sent < 0:
			_drop(c)
			return
		budget -= sent
		_budget_left -= sent
		bytes_sent_last_poll += sent
		if sent < c.out.size():
			c.out = c.out.slice(sent)
			break
		c.out.clear()
	if c.out.is_empty() and c.file_remaining <= 0:
		c.file = null
		if c.close_when_flushed and c.is_ws and not c.peer_closed:
			var now := Time.get_ticks_msec()
			if c.closing_ms == 0:
				c.closing_ms = now
			elif now - c.closing_ms > CLOSE_GRACE_MS:
				_drop(c)
		elif c.close_when_flushed or (c.responding and not c.keep_alive and not c.is_ws):
			_drop(c)
		elif not c.is_ws:
			c.responding = false


## Bytes taken by the socket (or the tunnel), -1 when it failed.
func _put(c: Conn, data: PackedByteArray) -> int:
	if c.tunnel != null:
		return c.tunnel.write(data)
	var r: Array = c.tcp.put_partial_data(data)
	return int(r[1]) if r[0] == OK else -1


func _drop(c: Conn) -> void:
	if c.dead:
		return
	c.dead = true
	c.file = null
	if c.tunnel != null:
		c.tunnel.close()
	else:
		c.tcp.disconnect_from_host()
	if c.is_ws:
		ws_closed.emit(c)


func _ws_accept(c: Conn, h: Dictionary) -> void:
	var key := str(h.get("sec-websocket-key", ""))
	if key == "" or str(h.get("sec-websocket-version", "")) != "13":
		c.keep_alive = false
		_respond(c, {"status": 400, "extra": "Sec-WebSocket-Version: 13\r\n"}, false)
		return
	var accept := Marshalls.raw_to_base64((key + WS_GUID).sha1_buffer())
	# No Sec-WebSocket-Extensions in the reply: permessage-deflate offers are declined (RFC 7692).
	c.out.append_array(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n" % accept).to_utf8_buffer())
	c.is_ws = true
	c.responding = false
	c.last_ping_ms = Time.get_ticks_msec()
	c.opened_ms = c.last_ping_ms
	ws_opened.emit(c)
	_ws_read(c)


## Server frames are never masked.
static func ws_frame(opcode: int, payload: PackedByteArray) -> PackedByteArray:
	var n := payload.size()
	var f := PackedByteArray([0x80 | opcode])
	if n < 126:
		f.append(n)
	elif n < 65536:
		f.append_array(PackedByteArray([126, n >> 8, n & 0xFF]))
	else:
		f.append(127)
		for i in range(7, -1, -1):
			f.append((n >> (8 * i)) & 0xFF)
	f.append_array(payload)
	return f


static func _close_payload(code: int, reason: String) -> PackedByteArray:
	var p := PackedByteArray([code >> 8, code & 0xFF])
	p.append_array(reason.to_utf8_buffer())
	return p


static func _unmask(p: PackedByteArray, mask: PackedByteArray) -> PackedByteArray:
	var n := p.size()
	var m4 := mask.decode_u32(0)
	var m8 := m4 | (m4 << 32)
	var i := 0
	while i + 8 <= n:
		p.encode_u64(i, p.decode_u64(i) ^ m8)
		i += 8
	while i < n:
		p[i] = p[i] ^ mask[i & 3]
		i += 1
	return p


func _ws_read(c: Conn) -> void:
	while not c.dead and not c.close_when_flushed:
		var b := c.inbuf
		if b.size() < 2:
			return
		var fin := (b[0] & 0x80) != 0
		var opcode: int = b[0] & 0x0F
		if (b[0] & 0x70) != 0 or (b[1] & 0x80) == 0:   # RSV bits set / client frame not masked
			_ws_fail(c, 1002)
			return
		var n: int = b[1] & 0x7F
		var off := 2
		if n == 126:
			if b.size() < 4:
				return
			n = (b[2] << 8) | b[3]
			off = 4
		elif n == 127:
			if b.size() < 10:
				return
			n = 0
			for i in 8:
				n = (n << 8) | b[2 + i]
			off = 10
		# A 64-bit length with the top bit set (RFC 6455 forbids it) reads as a negative int here;
		# it must be refused like any oversize frame, or every guard below would pass it through.
		var limit := c.max_message if c.max_message > 0 else max_ws_message
		if n < 0 or n > limit or c.frag.size() + n > limit:
			_ws_fail(c, 1009)
			return
		if b.size() < off + 4 + n:
			return
		var payload := _unmask(b.slice(off + 4, off + 4 + n), b.slice(off, off + 4))
		c.inbuf = b.slice(off + 4 + n)
		match opcode:
			0x0:
				c.frag.append_array(payload)
				if fin:
					_ws_deliver(c, c.frag_opcode, c.frag)
					c.frag = PackedByteArray()
			0x1, 0x2:
				if fin:
					_ws_deliver(c, opcode, payload)
				else:
					c.frag_opcode = opcode
					c.frag = payload
			0x8:
				c.out.append_array(ws_frame(0x8, payload.slice(0, 2)))   # echo the status code, then close
				c.close_when_flushed = true
				c.peer_closed = true
			0x9:
				c.out.append_array(ws_frame(0xA, payload))
			0xA:
				pass
			_:
				_ws_fail(c, 1002)
				return


func _ws_deliver(c: Conn, opcode: int, payload: PackedByteArray) -> void:
	if opcode == 0x1:
		ws_text.emit(c, payload.get_string_from_utf8())


func _ws_fail(c: Conn, code: int) -> void:
	c.out.append_array(ws_frame(0x8, PackedByteArray([code >> 8, code & 0xFF])))
	c.close_when_flushed = true
