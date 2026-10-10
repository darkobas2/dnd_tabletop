extends RefCounted

## Raw TCP client for the network tests: plain HTTP requests and a hand-rolled WebSocket client
## (masked frames), all awaited frame by frame so the server keeps being polled meanwhile.

var tcp := StreamPeerTCP.new()
var inbuf := PackedByteArray()
var _tree: SceneTree


func _init(tree: SceneTree) -> void:
	_tree = tree


func connect_to(port: int, timeout_ms: int = 3000) -> bool:
	tcp = StreamPeerTCP.new()
	inbuf = PackedByteArray()
	if tcp.connect_to_host("127.0.0.1", port) != OK:
		return false
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		tcp.poll()
		var st := tcp.get_status()
		if st == StreamPeerTCP.STATUS_CONNECTED:
			tcp.set_no_delay(true)
			return true
		if st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE:
			return false
		await _tree.process_frame
	return false


func is_connected_to_host() -> bool:
	tcp.poll()
	return tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED


func close() -> void:
	tcp.disconnect_from_host()


func send_raw(bytes: PackedByteArray) -> void:
	tcp.put_data(bytes)


## Reads what is available; true when the peer closed the connection.
func pump() -> bool:
	tcp.poll()
	if tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return true
	var avail := tcp.get_available_bytes()
	if avail > 0:
		var r: Array = tcp.get_partial_data(avail)
		if r[0] == OK:
			inbuf.append_array(r[1])
	return tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED


## One HTTP request on the open connection -> {status, headers (lower-case), body, closed}.
## {} when no complete response arrived in time. "Host: 127.0.0.1" unless [param headers] has a Host.
func request(method: String, path: String, headers: Dictionary = {}, timeout_ms: int = 8000) -> Dictionary:
	var req := "%s %s HTTP/1.1\r\n" % [method, path]
	if not headers.has("Host"):
		req += "Host: 127.0.0.1\r\n"
	for k: String in headers:
		req += "%s: %s\r\n" % [k, str(headers[k])]
	send_raw((req + "\r\n").to_utf8_buffer())
	return await read_response(method == "HEAD", timeout_ms)


func read_response(head_only: bool, timeout_ms: int = 8000) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var head_end := -1
	var closed := false
	while Time.get_ticks_msec() - t0 < timeout_ms:
		closed = pump() or closed
		head_end = _find_crlfcrlf(inbuf)
		if head_end >= 0:
			var head := inbuf.slice(0, head_end).get_string_from_ascii()
			var res := _parse_head(head)
			var want := int(res["headers"].get("content-length", "0")) if not head_only else 0
			if int(res["status"]) == 204:
				want = 0
			while inbuf.size() < head_end + 4 + want and Time.get_ticks_msec() - t0 < timeout_ms:
				closed = pump() or closed
				if closed and inbuf.size() < head_end + 4 + want:
					await _tree.process_frame
					closed = pump() or closed
					if closed and inbuf.size() < head_end + 4 + want:
						break
				await _tree.process_frame
			res["body"] = inbuf.slice(head_end + 4, head_end + 4 + want)
			inbuf = inbuf.slice(head_end + 4 + want)
			res["closed"] = closed
			return res
		if closed:
			return {}
		await _tree.process_frame
	return {}


static func _parse_head(head: String) -> Dictionary:
	var lines := head.split("\r\n")
	var parts := lines[0].split(" ", false, 2)
	var res := {"status": int(parts[1]) if parts.size() > 1 else 0, "reason": parts[2] if parts.size() > 2 else "",
		"headers": {}, "body": PackedByteArray()}
	for i in range(1, lines.size()):
		var k := lines[i].find(":")
		if k > 0:
			res["headers"][lines[i].substr(0, k).strip_edges().to_lower()] = lines[i].substr(k + 1).strip_edges()
	return res


static func _find_crlfcrlf(b: PackedByteArray) -> int:
	var i := b.find(13)
	while i >= 0 and i + 3 < b.size():
		if b[i + 1] == 10 and b[i + 2] == 13 and b[i + 3] == 10:
			return i
		i = b.find(13, i + 1)
	return -1


## Opens /ws (or [param path]) on a fresh connection; returns the handshake response ({} on failure).
## [param extra_headers]: raw lines, e.g. "Origin: http://x\r\n".
func ws_connect(port: int, path: String = "/ws", extra_headers: String = "", host: String = "127.0.0.1") -> Dictionary:
	if not await connect_to(port):
		return {}
	var key := Marshalls.raw_to_base64(Crypto.new().generate_random_bytes(16))
	send_raw(("GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n%s\r\n" % [
		path, host, key, extra_headers]).to_utf8_buffer())
	var res := await read_response(true)
	if not res.is_empty():
		res["expected_accept"] = Marshalls.raw_to_base64((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").sha1_buffer())
	return res


## Client frames are masked (RFC 6455 requires it).
static func ws_frame(opcode: int, payload: PackedByteArray, fin: bool = true, masked: bool = true, rsv: int = 0) -> PackedByteArray:
	var n := payload.size()
	var f := PackedByteArray([(0x80 if fin else 0) | (rsv << 4) | opcode])
	var mask_bit := 0x80 if masked else 0
	if n < 126:
		f.append(mask_bit | n)
	elif n < 65536:
		f.append_array(PackedByteArray([mask_bit | 126, n >> 8, n & 0xFF]))
	else:
		f.append(mask_bit | 127)
		for i in range(7, -1, -1):
			f.append((n >> (8 * i)) & 0xFF)
	if not masked:
		f.append_array(payload)
		return f
	var mask := Crypto.new().generate_random_bytes(4)
	f.append_array(mask)
	var p := payload.duplicate()
	for i in n:
		p[i] = p[i] ^ mask[i % 4]
	f.append_array(p)
	return f


func ws_send_text(text: String) -> void:
	send_raw(ws_frame(0x1, text.to_utf8_buffer()))


## Next server frame -> {opcode, fin, payload}; {} when none arrives in time.
func ws_read_frame(timeout_ms: int = 5000) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		var closed := pump()
		var fr := _parse_frame()
		if not fr.is_empty():
			return fr
		if closed:
			return {}
		await _tree.process_frame
	return {}


## Next text message (skipping pings/pongs, which are answered) -> String, or "" on timeout.
func ws_read_text(timeout_ms: int = 5000) -> String:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		var fr := await ws_read_frame(timeout_ms - (Time.get_ticks_msec() - t0))
		if fr.is_empty():
			return ""
		if fr["opcode"] == 0x9:
			send_raw(ws_frame(0xA, fr["payload"]))
		elif fr["opcode"] == 0x1:
			return (fr["payload"] as PackedByteArray).get_string_from_utf8()
	return ""


## Every text message that arrives within [param window_ms].
func ws_collect_texts(window_ms: int) -> PackedStringArray:
	var out := PackedStringArray()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < window_ms:
		var closed := pump()
		var fr := _parse_frame()
		while not fr.is_empty():
			if fr["opcode"] == 0x1:
				out.append((fr["payload"] as PackedByteArray).get_string_from_utf8())
			elif fr["opcode"] == 0x9:
				send_raw(ws_frame(0xA, fr["payload"]))
			fr = _parse_frame()
		if closed:
			break
		await _tree.process_frame
	return out


func _parse_frame() -> Dictionary:
	var b := inbuf
	if b.size() < 2:
		return {}
	var fin := (b[0] & 0x80) != 0
	var opcode: int = b[0] & 0x0F
	var n: int = b[1] & 0x7F
	var off := 2
	if n == 126:
		if b.size() < 4:
			return {}
		n = (b[2] << 8) | b[3]
		off = 4
	elif n == 127:
		if b.size() < 10:
			return {}
		n = 0
		for i in 8:
			n = (n << 8) | b[2 + i]
		off = 10
	if b.size() < off + n:
		return {}
	var payload := b.slice(off, off + n)
	inbuf = b.slice(off + n)
	return {"opcode": opcode, "fin": fin, "payload": payload, "masked": (b[1] & 0x80) != 0}
