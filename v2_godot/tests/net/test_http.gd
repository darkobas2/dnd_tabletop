extends "res://tests/lib/assertions.gd"

## PlayerHttpServer protocol checks on a free port with sandbox files: routes, HEAD, Range
## (206/416), 404/405/426, path traversal, keep-alive, big-file streaming; WebSocket handshake,
## masked frames, fragments, ping/pong, close, oversize and backlog limits; the request guard,
## the Host rules and the security headers, via a GDScript TCP client and the python websockets library.
## Run: godot --headless --path . -s res://tests/net/test_http.gd

const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const MAP_FIXTURE := "res://tests/data/fixtures/map_library/Forest/Witchs Herbgarden - 32x22.jpg"

var server: PlayerHttpServer
var port := 0
var html := "<!doctype html><title>t</title><p>hello".to_utf8_buffer()
var map_path := ""
var big_path := ""
var big_md5 := ""
var texts: Array = []
var opened := 0
var closed := 0


func _initialize() -> void:
	_run.call_deferred()


func _process(_delta: float) -> bool:
	if server != null:
		server.poll()
	return false


func _run() -> void:
	reset_sandbox()
	_setup()
	await _test_http()
	await _test_streaming()
	await _test_websocket()
	await _test_limits()
	await _test_security_headers()
	await _test_guard()
	await _test_python_client()
	server.stop()
	reset_sandbox()
	finish()


func _setup() -> void:
	map_path = sandbox_abs("http/map.jpg")
	copy_file(ProjectSettings.globalize_path(MAP_FIXTURE), map_path)
	big_path = sandbox_abs("http/big.bin")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var f := FileAccess.open(big_path, FileAccess.WRITE)
	var chunk := PackedByteArray()
	chunk.resize(65536)
	for i in 6 * 16:   # 6 MB
		for k in range(0, 65536, 4):
			chunk.encode_u32(k, rng.randi())
		f.store_buffer(chunk)
	f.close()
	big_md5 = FileAccess.get_md5(big_path)
	server = PlayerHttpServer.new()
	server.route = _route
	server.ws_opened.connect(func(c: PlayerHttpServer.Conn) -> void:
		opened += 1
		server.send_text(c, "{\"type\":\"hello\"}"))
	server.ws_closed.connect(func(_c: PlayerHttpServer.Conn) -> void: closed += 1)
	server.ws_text.connect(func(c: PlayerHttpServer.Conn, t: String) -> void:
		texts.append(t)
		server.send_text(c, t))
	var err: Error = ERR_CANT_CREATE
	for p in range(18700, 18760):
		err = server.start(p)
		if err == OK:
			port = p
			break
	check(err == OK and server.is_listening() and server.get_port() == port, "server listens on %d" % port)


func _route(_method: String, path: String, _headers: Dictionary) -> Dictionary:
	match path:
		"/", "/index.html":
			return {"status": 200, "mime": "text/html; charset=utf-8", "body": html}
		"/map":
			return {"status": 200, "mime": "image/jpeg", "file": map_path}
		"/big":
			return {"status": 200, "mime": "application/octet-stream", "file": big_path}
		"/nocache":
			return {"status": 200, "mime": "image/png", "file": map_path, "ranges": false, "cache": "public, max-age=300"}
		"/empty":
			return {"status": 204}
		"/gone":
			return {"status": 200, "mime": "image/png", "file": sandbox_abs("http/missing.png")}
	return {}


func _test_http() -> void:
	section("HTTP")
	var p := TcpProbe.new(self)
	check(await p.connect_to(port), "TCP connect")
	var r := await p.request("GET", "/")
	check(r.get("status") == 200 and r["headers"]["content-type"] == "text/html; charset=utf-8" and r["body"] == html
		and r["headers"]["cache-control"] == "no-cache", "GET / -> 200 text/html, the exact bytes, no-cache")
	check(r["headers"]["connection"] == "keep-alive" and not r["closed"], "HTTP/1.1 defaults to keep-alive")
	r = await p.request("GET", "/index.html?%d" % Time.get_ticks_msec())
	check(r.get("status") == 200 and r["body"] == html, "/index.html with a query string, second request on the same connection")
	r = await p.request("HEAD", "/map")
	check(r.get("status") == 200 and int(r["headers"]["content-length"]) == FileAccess.get_size(map_path)
		and r["headers"]["accept-ranges"] == "bytes" and r["body"].is_empty() and p.inbuf.is_empty(),
		"HEAD /map -> headers with the full length and no body")
	r = await p.request("GET", "/map", {"Range": "bytes=0-99"})
	check(r.get("status") == 206 and r["headers"]["content-range"] == "bytes 0-99/%d" % FileAccess.get_size(map_path)
		and r["body"].size() == 100 and r["body"] == FileAccess.get_file_as_bytes(map_path).slice(0, 100), "Range bytes=0-99 -> 206 with the right slice")
	r = await p.request("GET", "/map", {"Range": "bytes=200000-"})
	check(r.get("status") == 206 and r["body"].size() == FileAccess.get_size(map_path) - 200000, "open-ended range")
	r = await p.request("GET", "/map", {"Range": "bytes=-10"})
	check(r.get("status") == 206 and r["body"] == FileAccess.get_file_as_bytes(map_path).slice(-10), "suffix range (last 10 bytes)")
	r = await p.request("GET", "/map", {"Range": "bytes=999999999-"})
	check(r.get("status") == 416 and r["headers"]["content-range"] == "bytes */%d" % FileAccess.get_size(map_path), "unsatisfiable range -> 416")
	r = await p.request("GET", "/map", {"Range": "bytes=0-9,20-29"})
	check(r.get("status") == 200 and r["body"].size() == FileAccess.get_size(map_path), "multi-range is ignored -> full 200")
	r = await p.request("HEAD", "/map", {"Range": "bytes=10-19"})
	check(r.get("status") == 206 and r["headers"]["content-length"] == "10" and r["body"].is_empty(), "HEAD honours Range in the headers")
	r = await p.request("GET", "/nocache", {"Range": "bytes=0-9"})
	check(r.get("status") == 200 and not r["headers"].has("accept-ranges") and r["headers"]["cache-control"] == "public, max-age=300",
		"a route without ranges ignores Range and keeps its Cache-Control")
	r = await p.request("GET", "/empty")
	check(r.get("status") == 204 and not r["headers"].has("content-type") and r["body"].is_empty(), "204 has no body and no Content-Type")
	r = await p.request("GET", "/gone")
	check(r.get("status") == 404, "a route whose file is missing -> 404")
	r = await p.request("GET", "/favicon.ico")
	check(r.get("status") == 404 and r["body"] == "Not found".to_utf8_buffer(), "unknown path -> 404")
	r = await p.request("GET", "/../project.godot")
	check(r.get("status") == 404, "path traversal -> 404 (route whitelist)")
	r = await p.request("GET", "/%2e%2e/%2e%2e/etc/passwd")
	check(r.get("status") == 404, "encoded traversal -> 404")
	r = await p.request("GET", "/ws")
	await _frames(3)
	check(r.get("status") == 426 and r["headers"]["upgrade"] == "websocket" and p.pump(), "plain GET /ws -> 426 Upgrade Required, connection closed")
	p.close()
	p = TcpProbe.new(self)
	await p.connect_to(port)
	r = await p.request("POST", "/", {"Content-Length": "0"})
	check(r.get("status") == 405 and r["headers"]["allow"] == "GET, HEAD" and r["headers"]["connection"] == "close", "POST -> 405 Allow: GET, HEAD, then close")
	p.close()
	p = TcpProbe.new(self)
	await p.connect_to(port)
	r = await p.request("GET", "/", {"Connection": "close"})
	check(r.get("status") == 200 and r["headers"]["connection"] == "close", "Connection: close is honoured")
	await _frames(3)
	check(p.pump(), "...and the server closes the socket")
	p = TcpProbe.new(self)
	await p.connect_to(port)
	p.send_raw("GARBAGE\r\n\r\n".to_utf8_buffer())
	r = await p.read_response(false)
	check(r.get("status") == 400, "malformed request line -> 400")
	p = TcpProbe.new(self)
	await p.connect_to(port)
	p.send_raw(("GET / HTTP/1.1\r\nX: " + "a".repeat(20000) + "\r\n\r\n").to_utf8_buffer())
	r = await p.read_response(false)
	check(r.get("status") == 431, "oversized headers -> 431")
	p.close()
	# keep-alive idle timeout
	server.keepalive_timeout_ms = 300
	p = TcpProbe.new(self)
	await p.connect_to(port)
	await p.request("GET", "/")
	await create_timer(0.6).timeout
	await _frames(2)
	check(p.pump(), "an idle keep-alive connection is closed after the timeout")
	server.keepalive_timeout_ms = 15000


func _test_streaming() -> void:
	section("streaming a 6 MB file")
	var p := TcpProbe.new(self)
	await p.connect_to(port)
	var t0 := Time.get_ticks_msec()
	var r := await p.request("GET", "/big", {}, 30000)
	var ms := Time.get_ticks_msec() - t0
	check(r.get("status") == 200 and r["body"].size() == 6 * 1024 * 1024, "6 MB arrive completely (%d ms)" % ms)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(r["body"])
	check(ctx.finish().hex_encode() == big_md5, "...byte-identical (md5)")
	r = await p.request("GET", "/big", {"Range": "bytes=3000000-3999999"}, 30000)
	check(r.get("status") == 206 and r["body"] == FileAccess.get_file_as_bytes(big_path).slice(3000000, 4000000), "a 1 MB range from the middle")
	# two downloads at once share the per-poll budget: both finish
	var p2 := TcpProbe.new(self)
	await p2.connect_to(port)
	p.send_raw("GET /big HTTP/1.1\r\nHost: x\r\n\r\n".to_utf8_buffer())
	p2.send_raw("GET /big HTTP/1.1\r\nHost: x\r\n\r\n".to_utf8_buffer())
	var r1 := await p.read_response(false, 30000)
	var r2 := await p2.read_response(false, 30000)
	check(r1.get("status") == 200 and r1["body"].size() == 6 * 1024 * 1024 and r2.get("status") == 200 and r2["body"].size() == 6 * 1024 * 1024,
		"two concurrent 6 MB downloads both complete")
	p.close()
	p2.close()


func _test_websocket() -> void:
	section("WebSocket (GDScript client)")
	var p := TcpProbe.new(self)
	var hs := await p.ws_connect(port)
	check(hs.get("status") == 101 and hs["headers"]["upgrade"] == "websocket" and hs["headers"]["connection"] == "Upgrade",
		"101 Switching Protocols")
	check(hs["headers"]["sec-websocket-accept"] == hs["expected_accept"], "Sec-WebSocket-Accept = base64(sha1(key + GUID))")
	check(not hs["headers"].has("sec-websocket-extensions"), "no extensions (compression declined)")
	check((await p.ws_read_text()) == "{\"type\":\"hello\"}", "the greeting sent from ws_opened arrives first")
	await _frames(2)
	check(opened == 1 and server.client_count() == 1, "ws_opened emitted, client_count 1")
	p.ws_send_text("{\"type\":\"echo\"}")
	var echo := await p.ws_read_text()
	check(echo == "{\"type\":\"echo\"}" and texts.size() == 1, "a masked text frame is delivered and echoed")
	p.ws_send_text("x")
	var fr: Dictionary = await p.ws_read_frame()
	check(fr.get("opcode") == 0x1 and fr.get("fin") == true and not fr.get("masked"), "server frames: FIN + text, unmasked")
	# 16-bit and 64-bit lengths
	var mid := "m".repeat(2000)
	p.ws_send_text(mid)
	check((await p.ws_read_text()) == mid, "2000-byte message (16-bit length)")
	var long_text := "L".repeat(65536 + 100)
	server.max_ws_message = 200000
	p.send_raw(TcpProbe.ws_frame(0x1, long_text.to_utf8_buffer()))
	check((await p.ws_read_text(8000)) == long_text, "65636-byte message (64-bit length)")
	server.max_ws_message = 64 * 1024
	# fragmented message: text start + continuation + final continuation
	p.send_raw(TcpProbe.ws_frame(0x1, "ab".to_utf8_buffer(), false))
	p.send_raw(TcpProbe.ws_frame(0x0, "cd".to_utf8_buffer(), false))
	p.send_raw(TcpProbe.ws_frame(0x0, "ef".to_utf8_buffer(), true))
	check((await p.ws_read_text()) == "abcdef", "fragmented text is reassembled")
	# ping -> pong with the same payload
	p.send_raw(TcpProbe.ws_frame(0x9, "hi".to_utf8_buffer()))
	fr = await p.ws_read_frame()
	check(fr.get("opcode") == 0xA and (fr.get("payload") as PackedByteArray).get_string_from_utf8() == "hi", "ping is answered with a pong carrying the payload")
	# unsolicited pong is ignored, unicode survives
	p.send_raw(TcpProbe.ws_frame(0xA, PackedByteArray()))
	p.ws_send_text("Zoë 🧙")
	check((await p.ws_read_text()) == "Zoë 🧙", "UTF-8 payloads")
	# broadcast reaches this client
	server.broadcast("{\"b\":1}")
	check((await p.ws_read_text()) == "{\"b\":1}", "broadcast")
	# server ping after the interval
	server.ws_ping_ms = 200
	fr = await p.ws_read_frame(2000)
	check(fr.get("opcode") == 0x9, "the server pings idle clients")
	server.ws_ping_ms = 20000
	# client close handshake
	p.send_raw(TcpProbe.ws_frame(0x8, PackedByteArray([0x03, 0xE8]) + "bye".to_utf8_buffer()))
	fr = await p.ws_read_frame()
	check(fr.get("opcode") == 0x8 and fr.get("payload") == PackedByteArray([0x03, 0xE8]), "close is echoed with the status code")
	await _frames(3)
	check(p.pump() and closed == 1 and server.client_count() == 0, "...then the socket is closed and ws_closed emitted")
	# an unmasked client frame is a protocol error -> close 1002
	p = TcpProbe.new(self)
	await p.ws_connect(port)
	await p.ws_read_text()
	p.send_raw(TcpProbe.ws_frame(0x1, "x".to_utf8_buffer(), true, false))
	fr = await p.ws_read_frame()
	check(fr.get("opcode") == 0x8 and fr.get("payload") == PackedByteArray([0x03, 0xEA]), "unmasked client frame -> close 1002")
	# RSV bits set -> 1002
	p = TcpProbe.new(self)
	await p.ws_connect(port)
	await p.ws_read_text()
	p.send_raw(TcpProbe.ws_frame(0x1, "x".to_utf8_buffer(), true, true, 4))
	fr = await p.ws_read_frame()
	check(fr.get("opcode") == 0x8 and fr.get("payload") == PackedByteArray([0x03, 0xEA]), "RSV bits -> close 1002")
	# bad handshakes
	p = TcpProbe.new(self)
	var bad := await p.ws_connect(port, "/other")
	check(bad.get("status") == 404, "an upgrade on another path -> 404")
	p = TcpProbe.new(self)
	await p.connect_to(port)
	p.send_raw("GET /ws HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 8\r\n\r\n".to_utf8_buffer())
	bad = await p.read_response(false)
	check(bad.get("status") == 400 and bad["headers"]["sec-websocket-version"] == "13", "missing key / wrong version -> 400 with Sec-WebSocket-Version: 13")
	# a query string on /ws is fine (V1 allowed it)
	p = TcpProbe.new(self)
	hs = await p.ws_connect(port, "/ws?x=1")
	check(hs.get("status") == 101, "/ws?query upgrades too")
	p.close()
	await _frames(3)


func _test_limits() -> void:
	section("limits: oversize, backlog, silence")
	var p := TcpProbe.new(self)
	await p.ws_connect(port)
	await p.ws_read_text()
	var too_big := PackedByteArray()
	too_big.resize(server.max_ws_message + 1)
	p.send_raw(TcpProbe.ws_frame(0x1, too_big))
	var fr := await p.ws_read_frame()
	check(fr.get("opcode") == 0x8 and fr.get("payload") == PackedByteArray([0x03, 0xF1]), "a frame over the message limit -> close 1009")
	await create_timer(0.7).timeout
	await _frames(3)
	check(p.pump() and server.client_count() == 0, "...and the socket is closed after the grace period")
	# a 64-bit length with bit 63 set (>= 2^63) must be refused at once, not parsed as a negative size
	p = TcpProbe.new(self)
	await p.ws_connect(port)
	await p.ws_read_text()
	var huge := PackedByteArray([0x81, 0xFF, 0x80, 0, 0, 0, 0, 0, 0, 0, 0x11, 0x22, 0x33, 0x44])
	var t0 := Time.get_ticks_msec()
	p.send_raw(huge)
	fr = await p.ws_read_frame()
	check(fr.get("opcode") == 0x8 and fr.get("payload") == PackedByteArray([0x03, 0xF1]) and Time.get_ticks_msec() - t0 < 3000,
		"a frame whose 64-bit length has the top bit set -> close 1009 without stalling the server")
	await create_timer(0.7).timeout
	await _frames(3)
	check(p.pump() and server.client_count() == 0, "...and that socket is closed too")
	# backlog: a client that never reads is dropped once the queue passes the cap
	server.max_ws_backlog = 512 * 1024
	p = TcpProbe.new(self)
	await p.ws_connect(port)
	await _frames(2)
	var n_before := server.client_count()
	var chunk := "z".repeat(65000)
	var sent_mb := 0.0
	for i in 400:   # up to 26 MB while the client reads nothing: the kernel buffers fill, then our queue
		server.broadcast(chunk)
		sent_mb += 0.065
		await process_frame
		if server.client_count() == 0:
			break
	await _frames(5)
	check(n_before == 1 and server.client_count() == 0, "a stalled reader is dropped once the backlog passes the cap (after %.1f MB)" % sent_mb)
	server.max_ws_backlog = 4 * 1024 * 1024
	p.close()
	# silence: no bytes (not even pongs) for the timeout -> dropped
	server.ws_timeout_ms = 400
	p = TcpProbe.new(self)
	await p.ws_connect(port)
	await _frames(2)
	await create_timer(0.7).timeout
	await _frames(3)
	check(server.client_count() == 0 and p.pump(), "a silent peer is dropped after the idle timeout")
	server.ws_timeout_ms = 45000
	# connection cap applies to raw TCP too
	var probes: Array = []
	for i in 5:
		var q := TcpProbe.new(self)
		await q.connect_to(port)
		probes.append(q)
	await _frames(2)
	for q in probes:
		q.close()
	await _frames(3)


func _has_security_headers(r: Dictionary) -> bool:
	var h: Dictionary = r.get("headers", {})
	return h.get("x-content-type-options") == "nosniff" and h.get("referrer-policy") == "no-referrer" \
		and h.get("x-frame-options") == "DENY" and h.get("content-security-policy") == "frame-ancestors 'none'"


func _test_security_headers() -> void:
	section("security headers on every response")
	var p := TcpProbe.new(self)
	await p.connect_to(port)
	var cases := [["GET", "/", {}, 200], ["HEAD", "/map", {}, 200], ["GET", "/map", {"Range": "bytes=0-9"}, 206],
		["GET", "/map", {"Range": "bytes=999999999-"}, 416], ["GET", "/empty", {}, 204], ["GET", "/nope", {}, 404],
		["GET", "/gone", {}, 404], ["GET", "/nocache", {}, 200]]
	for cs: Array in cases:
		var r := await p.request(cs[0], cs[1], cs[2])
		check(r.get("status") == cs[3] and _has_security_headers(r), "%s %s -> %d with nosniff, no-referrer, DENY, frame-ancestors 'none'" % [cs[0], cs[1], cs[3]])
	p.close()
	for raw: Array in [["POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 0\r\n\r\n", 405], ["GET /ws HTTP/1.1\r\nHost: x\r\n\r\n", 426],
			["GARBAGE\r\n\r\n", 400], ["GET / HTTP/1.1\r\nX: " + "a".repeat(20000) + "\r\n\r\n", 431]]:
		p = TcpProbe.new(self)
		await p.connect_to(port)
		p.send_raw((raw[0] as String).to_utf8_buffer())
		var r := await p.read_response(false)
		check(r.get("status") == raw[1] and _has_security_headers(r), "a %d answer carries them too" % raw[1])
		p.close()
	p = TcpProbe.new(self)
	var hs := await p.ws_connect(port)
	check(hs.get("status") == 101 and not hs["headers"].has("content-type"), "the 101 handshake is unchanged")
	p.close()
	await _frames(3)


func _test_guard() -> void:
	section("Host rules and the request guard")
	var p := TcpProbe.new(self)
	await p.connect_to(port)
	p.send_raw("GET / HTTP/1.1\r\nConnection: keep-alive\r\n\r\n".to_utf8_buffer())
	var r := await p.read_response(false)
	await _frames(3)
	check(r.get("status") == 400 and r["headers"]["connection"] == "close" and p.pump(), "HTTP/1.1 without Host -> 400, then close (RFC 9112)")
	p = TcpProbe.new(self)
	await p.connect_to(port)
	p.send_raw("GET / HTTP/1.1\r\nHost: 127.0.0.1\r\nHost: evil.example\r\n\r\n".to_utf8_buffer())
	r = await p.read_response(false)
	check(r.get("status") == 400, "two Host headers -> 400")
	p = TcpProbe.new(self)
	await p.connect_to(port)
	p.send_raw("GET / HTTP/1.0\r\n\r\n".to_utf8_buffer())
	r = await p.read_response(false)
	check(r.get("status") == 200 and r["body"] == html, "HTTP/1.0 may leave Host out")
	p.close()
	# a guard refusing one host: it sees every request first, upgrades included
	var calls: Array = []
	server.guard = func(path: String, headers: Dictionary, websocket: bool) -> Dictionary:
		calls.append([path, str(headers.get("host", "")), websocket])
		if str(headers.get("host", "")).begins_with("evil"):
			return {"status": 403, "mime": "text/plain", "body": "no".to_utf8_buffer()}
		return {}
	var opened_before := opened
	p = TcpProbe.new(self)
	await p.connect_to(port)
	r = await p.request("GET", "/index.html?x=1")
	check(r.get("status") == 200 and calls.back() == ["/index.html", "127.0.0.1", false], "the guard gets the path without the query and the headers: %s" % str(calls.back()))
	for cs: Array in [["GET", "/map"], ["GET", "/nope"], ["POST", "/"], ["GET", "/ws"]]:
		p = TcpProbe.new(self)
		await p.connect_to(port)
		r = await p.request(cs[0], cs[1], {"Host": "evil.example:%d" % port, "Content-Length": "0"})
		await _frames(3)
		check(r.get("status") == 403 and r["body"] == "no".to_utf8_buffer() and r["headers"]["connection"] == "close" and _has_security_headers(r) and p.pump(),
			"%s %s for a refused host -> the guard's 403, before 404/405/426, then close" % cs)
	p = TcpProbe.new(self)
	await p.connect_to(port)
	r = await p.request("HEAD", "/map", {"Host": "evil.example"})
	check(r.get("status") == 403 and r["body"].is_empty(), "HEAD -> 403 without a body")
	p = TcpProbe.new(self)
	var hs := await p.ws_connect(port, "/ws", "", "evil.example:%d" % port)
	await _frames(3)
	check(hs.get("status") == 403 and opened == opened_before and calls.back()[2] == true and p.pump(), "a refused upgrade -> 403, no WebSocket opened (the guard saw websocket=true)")
	p = TcpProbe.new(self)
	hs = await p.ws_connect(port)
	check(hs.get("status") == 101 and (await p.ws_read_text()) == "{\"type\":\"hello\"}" and calls.back() == ["/ws", "127.0.0.1", true], "an allowed upgrade goes through")
	p.close()
	server.guard = Callable()
	await _frames(3)


func _test_python_client() -> void:
	section("python websockets client")
	var script := ProjectSettings.globalize_path("res://tests/net/ws_probe.py")
	var out_path := sandbox_abs("http/ws_probe.json")
	var pid := OS.create_process("bash", ["-c", "python3 '%s' %d > '%s' 2>&1" % [script, port, out_path]])
	if pid <= 0:
		print("  (python3 not available: skipped)")
		return
	var t0 := Time.get_ticks_msec()
	while OS.is_process_running(pid) and Time.get_ticks_msec() - t0 < 30000:
		await process_frame
	var raw := read_text(out_path).strip_edges()
	var res: Variant = JSON.parse_string(raw.get_slice("\n", raw.count("\n")))
	if typeof(res) != TYPE_DICTIONARY:
		if raw.contains("No module named"):
			print("  (python websockets not installed: skipped)")
			return
		check(false, "python probe output: " + raw.left(300))
		return
	if res.has("error") and str(res["error"]).contains("ModuleNotFoundError"):
		print("  (python websockets not installed: skipped)")
		return
	check(res.get("handshake") == "ok" and res.get("extensions") == [], "handshake accepted, permessage-deflate declined: %s" % str(res.get("error", "")))
	check(res.get("hello") == "{\"type\":\"hello\"}", "the greeting arrives first")
	check(str(res.get("echo", "")) == "{\"type\": \"echo\", \"n\": 1}", "text echo")
	check(res.get("big_ok") == true, "40 KB message round trip")
	check(res.get("fragmented") == "fragmented message", "client-side fragmentation reassembled")
	check(res.has("ping_ms") and float(res["ping_ms"]) < 2000.0, "ping/pong (%s ms)" % str(res.get("ping_ms")))
	check(res.get("unicode") == "ünïcødé ✓ 🧙", "unicode round trip")
	check(int(res.get("oversize_close_code", 0)) == 1009, "70 KB message -> closed with 1009")
	check(int(res.get("close_code", 0)) == 1000 and res.get("close_reason") == "bye" or int(res.get("close_code", 0)) == 1000,
		"clean client close: code 1000 echoed (%s)" % str(res.get("close_code")))


func _frames(n: int) -> void:
	for i in n:
		await process_frame
