extends "res://tests/lib/assertions.gd"

## SiteTunnel against a fake room (a GDScript WebSocket server standing in for the site's Durable Object): the game
## signs in to its room, a phone's request arrives as a stream into PlayerHttpServer and its answer goes back in chunks
## within the window; the site's refusals (signed out, an address of another account, opened elsewhere) reach the DM.
## The site's own side (tools/release/site/src/room.js) is checked against wrangler dev (docs/ARCHITECTURE.md).
## Run: godot --headless --path . -s res://tests/net/test_tunnel.gd

const CODE := "abcdefghjk23"

var server := PlayerHttpServer.new()
var tunnel := SiteTunnel.new()
var room := TCPServer.new()
var ws: WebSocketPeer
var got: Array[PackedByteArray] = []
var big := PackedByteArray()


func _initialize() -> void:
	_run.call_deferred()


func _process(_delta: float) -> bool:
	server.poll()
	tunnel.poll()
	if ws == null and room.is_connection_available():
		ws = WebSocketPeer.new()
		ws.inbound_buffer_size = SiteTunnel.BUFFER
		ws.accept_stream(room.take_connection())
	if ws != null:
		ws.poll()
		while ws.get_available_packet_count() > 0:
			got.append(ws.get_packet())
	return false


func _run() -> void:
	reset_sandbox()
	OS.set_environment(ConfigManager.ASSETS_READONLY_ENV, "1")
	OS.set_environment(SiteTunnel.ENV_ROOM, CODE)
	OS.set_environment(SiteAccount.ENV_TOKEN, "5e_test")
	var port := 0
	for p in range(18600, 18700):
		if room.listen(p, "127.0.0.1") == OK:
			port = p
			break
	OS.set_environment(SiteAccount.ENV_URL, "http://127.0.0.1:%d" % port)
	big.resize(TunnelPeer.WINDOW * 5 / 2)
	for i in big.size():
		big[i] = i % 251
	server.route = func(_m: String, path: String, _h: Dictionary) -> Dictionary:
		if path == "/big":
			return {"status": 200, "mime": "application/octet-stream", "body": big}
		return {"status": 200, "mime": "text/plain", "body": ("hello " + path).to_utf8_buffer()}

	section("codes and addresses")
	check(SiteTunnel.room_code() == CODE and SiteTunnel.is_valid_code(SiteTunnel.new_code()), "the room code: the env's, or a new valid one")
	check(not SiteTunnel.is_valid_code("abcdefghij1l"), "no look-alike characters (1, l, 0, o)")
	check(SiteTunnel.room_url(CODE) == "ws://127.0.0.1:%d/api/room/%s" % [port, CODE], "ws:// for a local site")
	OS.set_environment(SiteAccount.ENV_URL, "https://5e.example")
	check(SiteTunnel.room_url(CODE) == "wss://5e.example/api/room/" + CODE, "wss:// for the real one")
	OS.set_environment(SiteAccount.ENV_URL, "http://127.0.0.1:%d" % port)

	section("a phone through the room")
	tunnel.start(server)
	check(await _until(func() -> bool: return ws != null and ws.get_ready_state() == WebSocketPeer.STATE_OPEN), "the game opens its room")
	ws.send_text(JSON.stringify({"t": "ready", "base": "https://play.5e.example/join/%s/" % CODE}))
	check(await _until(tunnel.is_live) and tunnel.base.ends_with("/join/%s/" % CODE), "live, with the phones' address")
	_send(SiteTunnel.T_OPEN, 7, JSON.stringify({"ip": "203.0.113.9"}).to_utf8_buffer())
	_send(SiteTunnel.T_DATA, 7, "GET /play HTTP/1.1\r\nHost: play.5e.example\r\nConnection: close\r\n\r\n".to_utf8_buffer())
	var answer := await _stream(7)
	check(answer.begins_with("HTTP/1.1 200") and answer.ends_with("hello /play"), "the server's answer comes back whole")
	check(_types(7).back() == SiteTunnel.T_CLOSE, "then the stream closes (Connection: close)")

	section("flow control")
	got.clear()
	_send(SiteTunnel.T_OPEN, 8, "{}".to_utf8_buffer())
	_send(SiteTunnel.T_DATA, 8, "GET /big HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n".to_utf8_buffer())
	await _frames(20)
	var sent := _bytes(8)
	check(sent > 0 and sent <= TunnelPeer.WINDOW,
		"no more than the window goes out unacknowledged (%d bytes)" % sent)
	var total := sent
	for i in 200:
		var ack := PackedByteArray([0, 0, 0, 0])
		ack.encode_u32(0, total)
		_send(SiteTunnel.T_ACK, 8, ack)
		await _frames(2)
		var now := _bytes(8)
		if now == total:
			break
		total = now
	check(total > big.size() and _types(8).back() == SiteTunnel.T_CLOSE, "with acknowledgements the whole file arrives (%d bytes)" % total)
	var chunks := got.filter(func(p: PackedByteArray) -> bool: return p[0] == SiteTunnel.T_DATA)
	check(chunks.all(func(p: PackedByteArray) -> bool: return p.size() - 5 <= SiteTunnel.CHUNK), "in chunks of at most 64 KB")

	section("the phone goes away; the room closes")
	_send(SiteTunnel.T_OPEN, 9, "{}".to_utf8_buffer())
	await _frames(3)
	check(server.client_count() == 0, "an open stream is no WebSocket yet")
	_send(SiteTunnel.T_CLOSE, 9, PackedByteArray())
	await _frames(3)
	ws.close(SiteTunnel.CLOSE_TAKEN, "This table address belongs to another account.")
	check(await _until(func() -> bool: return tunnel.state == SiteTunnel.State.WAITING), "an address of another account: the game waits")
	check(not tunnel.is_live() and tunnel.base == "", "and phones' address is gone")
	ws = null
	check(await _until(func() -> bool: return ws != null), "and comes back at once (with a new code outside tests)")
	await _until(func() -> bool: return ws.get_ready_state() == WebSocketPeer.STATE_OPEN)
	ws.close(SiteTunnel.CLOSE_SIGNED_OUT, "Sign in to 5e.illegal.audio again.")
	check(await _until(func() -> bool: return tunnel.message == "Sign in to 5e.illegal.audio again."), "signed out: the site's words for the DM")
	tunnel.stop()
	check(tunnel.state == SiteTunnel.State.OFF and tunnel.message == "", "stopped")
	OS.unset_environment(SiteAccount.ENV_TOKEN)
	tunnel.start(server)
	await _frames(3)
	check(tunnel.message.begins_with("Sign in to 5e.illegal.audio first"), "not signed in: says so, no connection")
	tunnel.stop()
	room.stop()
	for k in [SiteAccount.ENV_URL, SiteTunnel.ENV_ROOM]:
		OS.unset_environment(k)
	finish()


func _send(type: int, id: int, payload: PackedByteArray) -> void:
	var pkt := PackedByteArray([type, 0, 0, 0, 0])
	pkt.encode_u32(1, id)
	pkt.append_array(payload)
	ws.put_packet(pkt)


func _types(id: int) -> Array:
	return got.filter(func(p: PackedByteArray) -> bool: return p.decode_u32(1) == id).map(func(p: PackedByteArray) -> int: return p[0])


func _bytes(id: int) -> int:
	var n := 0
	for p in got:
		if p[0] == SiteTunnel.T_DATA and p.decode_u32(1) == id:
			n += p.size() - 5
	return n


func _stream(id: int) -> String:
	await _until(func() -> bool: return _types(id).has(SiteTunnel.T_CLOSE))
	var out := PackedByteArray()
	for p in got:
		if p[0] == SiteTunnel.T_DATA and p.decode_u32(1) == id:
			out.append_array(p.slice(5))
	return out.get_string_from_utf8()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _until(cond: Callable, frames: int = 300) -> bool:
	for i in frames:
		if cond.call():
			return true
		await process_frame
	return bool(cond.call())
