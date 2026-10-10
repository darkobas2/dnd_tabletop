extends RefCounted

## A per-player protocol client for the tests: a raw socket on /v2/ws (tests/net/tcp_probe.gd), the hello, and every
## message and the close code it received.

const TcpProbe := preload("res://tests/net/tcp_probe.gd")

var probe: RefCounted
## Every JSON message received, in order.
var got: Array[Dictionary] = []
## Every raw text frame received (the canary looks at the bytes).
var texts := PackedStringArray()
var close_code := -1
var handshake := {}
var _tree: SceneTree
var _n := 0


func _init(tree: SceneTree) -> void:
	_tree = tree
	probe = TcpProbe.new(tree)


## The handshake's HTTP status (101 when upgraded).
func open(port: int, path: String = "/v2/ws", extra_headers: String = "", host: String = "127.0.0.1") -> int:
	handshake = await probe.ws_connect(port, path, extra_headers, host)
	return int(handshake.get("status", 0))


func hello(fields: Dictionary) -> void:
	var msg := {"t": "hello", "v": 2}
	msg.merge(fields, true)
	send(msg)


func send(msg: Dictionary) -> void:
	probe.ws_send_text(JSON.stringify(msg))


func send_raw_text(text: String) -> void:
	probe.ws_send_text(text)


## An action with the next "n"; returns that n.
func act(msg: Dictionary, n: int = -1) -> int:
	_n = n if n >= 0 else _n + 1
	var m := msg.duplicate()
	m["n"] = _n
	send(m)
	return _n


## Reads whatever arrives for [param ms] (answering pings); true while the socket is open.
func pump(ms: int = 0) -> bool:
	var t0 := Time.get_ticks_msec()
	while true:
		var closed: bool = probe.pump()
		var fr: Dictionary = probe._parse_frame()
		while not fr.is_empty():
			_take(fr)
			fr = probe._parse_frame()
		if closed or close_code >= 0:
			return false
		if Time.get_ticks_msec() - t0 >= ms:
			return true
		await _tree.process_frame
	return true


## The first message from index [param from] on for which [param pred] is true; {} after [param timeout_ms].
func wait_for(pred: Callable, from: int = 0, timeout_ms: int = 4000) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var i := from
	while true:
		while i < got.size():
			if pred.call(got[i]):
				return got[i]
			i += 1
		if Time.get_ticks_msec() - t0 >= timeout_ms or not await pump(0):
			while i < got.size():
				if pred.call(got[i]):
					return got[i]
				i += 1
			return {}
		await _tree.process_frame
	return {}


func wait_type(t: String, from: int = 0, timeout_ms: int = 4000) -> Dictionary:
	return await wait_for(func(m: Dictionary) -> bool: return m.get("t") == t, from, timeout_ms)


func wait_ack(n: int, from: int = 0, timeout_ms: int = 4000) -> Dictionary:
	return await wait_for(func(m: Dictionary) -> bool: return m.get("t") == "ack" and m.get("re") == float(n), from, timeout_ms)


## The close code the server sent (-1 when the socket is still open after [param timeout_ms]).
func wait_closed(timeout_ms: int = 4000) -> int:
	var t0 := Time.get_ticks_msec()
	while close_code < 0 and Time.get_ticks_msec() - t0 < timeout_ms:
		if not await pump(0):
			break
		await _tree.process_frame
	return close_code


func of_type(t: String, from: int = 0) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(from, got.size()):
		if got[i].get("t") == t:
			out.append(got[i])
	return out


func close() -> void:
	probe.close()


func _take(fr: Dictionary) -> void:
	match int(fr["opcode"]):
		0x1:
			var text := (fr["payload"] as PackedByteArray).get_string_from_utf8()
			texts.append(text)
			var v: Variant = JSON.parse_string(text)
			if typeof(v) == TYPE_DICTIONARY:
				got.append(v)
		0x8:
			var p: PackedByteArray = fr["payload"]
			close_code = (p[0] << 8) | p[1] if p.size() >= 2 else 1005
		0x9:
			probe.send_raw(TcpProbe.ws_frame(0xA, fr["payload"]))
