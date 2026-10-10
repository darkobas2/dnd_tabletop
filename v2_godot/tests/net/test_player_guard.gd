extends "res://tests/lib/assertions.gd"

## The player view's guardrails: PlayerViewGuard (Host allowlist, Origin rule, name parsing), then on the
## PlayerView autoload over raw TCP: a foreign Host gets 403 on every route and on the WebSocket (DNS
## rebinding), a WebSocket from another page's Origin gets 403, the security headers, the DM's extra
## names setting, and the classic page never hands data to an HTML parser (stored XSS; test_e2e.gd
## checks it in a browser).
## Run: godot --headless --path . -s res://tests/net/test_player_guard.gd

const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"
const EVIL := "rebind.attacker.example"

var S: Node
var PV: Node
var base := ""
var refused_signals: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	_test_names()
	_test_allowlist()
	_test_origin_rule()
	_test_check()
	_setup()
	await _test_routes_refuse_foreign_host()
	await _test_allowed_spellings()
	await _test_websocket_origin()
	await _test_extra_names()
	await _test_client_page_is_text_only()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _test_names() -> void:
	section("host names")
	var loop := "0:0:0:0:0:0:0:1"
	var cases := [
		["127.0.0.1:8080", "127.0.0.1"], ["LocalHost", "localhost"], ["dm-laptop.local.:80", "dm-laptop.local"],
		["[::1]:8080", loop], ["[0:0:0:0:0:0:0:1]", loop], ["0:0:0:0:0:0:0:1", loop], ["::1", loop],
		["[FD00:dead:beef:1::65]", "fd00:dead:beef:1:0:0:0:65"], ["[::ffff:192.168.1.5]:80", "0:0:0:0:0:ffff:c0a8:105"],
		["", ""], ["[::1", ""], [":8080", ""], ["[::1::2]", ""],
	]
	for cs: Array in cases:
		check(PlayerViewGuard.host_name(cs[0]) == cs[1], "host_name(\"%s\") -> \"%s\"" % cs)
	check(PlayerViewGuard.ipv6_full("fe80::1%eth0") == "fe80:0:0:0:0:0:0:1" and PlayerViewGuard.ipv6_full("192.168.1.5") == "",
		"ipv6_full drops the zone index; IPv4 is not IPv6")
	var splits := [["127.0.0.1:8080", ["127.0.0.1", "8080"]], ["x.lan:80", ["x.lan", ""]], ["[::1]:443", [loop, ""]], ["x.lan:http", ["", ""]]]
	for cs: Array in splits:
		check(PlayerViewGuard.split_authority(cs[0]) == PackedStringArray(cs[1]), "split_authority(\"%s\") -> %s" % cs)
	check(PlayerViewGuard.normalize_name(" http://DM-Laptop.LAN:8080/play ") == "dm-laptop.lan", "a pasted URL -> its host")
	check(PlayerViewGuard.parse_names("dm-laptop.lan, Darkfund.fritz.box;10.0.0.9  dm-laptop.lan,,")
		== PackedStringArray(["dm-laptop.lan", "darkfund.fritz.box", "10.0.0.9"]), "a list with commas, semicolons and spaces, duplicates dropped")
	var hn := PlayerViewGuard.machine_hostname()
	check(hn != "" and hn == hn.to_lower() and not hn.ends_with(".local"), "this computer's host name: %s" % hn)


func _test_allowlist() -> void:
	section("Host allowlist")
	var g := PlayerViewGuard.new()
	var missing := PackedStringArray()
	for a in IP.get_local_addresses():
		var spelled: String = ("[%s]:8080" % a) if str(a).contains(":") else ("%s:8080" % a)
		if not g.allows_host(spelled):
			missing.append(spelled)
	check(missing.is_empty(), "every address of this computer (%d, IPv6 in brackets) %s" % [IP.get_local_addresses().size(), str(missing)])
	for h in ["127.0.0.1", "127.0.0.1:8080", "localhost", "localhost:8080", "LOCALHOST:8080", "[::1]:8080",
			g.hostname, g.hostname + ".local:8080", g.hostname.to_upper() + ".LOCAL"]:
		check(g.allows_host(h), "allowed: %s" % h)
	for h in [EVIL, EVIL + ":8080", "127.0.0.1." + EVIL, "localhost." + EVIL, g.hostname + "." + EVIL, "0.0.0.0:8080",
			"127.0.0.2", "[::2]:8080", "", ":8080", "evil.example@127.0.0.1", "192.168.1.101.nip.io:8080"]:
		check(not g.allows_host(h), "refused: \"%s\"" % h)
	g.extra_hosts = PackedStringArray(["http://DM-Laptop.lan:8080/"])
	check(g.allows_host("dm-laptop.lan:8080") and g.allows_host("DM-LAPTOP.LAN"), "an extra name is allowed at once, any spelling")
	g.extra_hosts = PackedStringArray()
	check(not g.allows_host("dm-laptop.lan:8080"), "...and refused again when removed")
	# an address this computer gets later (DHCP, another Wi-Fi) works without a restart
	var src := {"addrs": PackedStringArray(["10.9.8.7"])}
	g.address_source = func() -> PackedStringArray: return src["addrs"]
	g.refresh_ms = 0
	g.extra_hosts = PackedStringArray()
	check(g.allows_host("10.9.8.7") and not g.allows_host("10.9.8.6"), "the addresses come from the address source")
	src["addrs"] = PackedStringArray(["10.9.8.6"])
	check(g.allows_host("10.9.8.6:8080") and not g.allows_host("10.9.8.7"),
		"a new address is picked up on the next request; a dropped one is refused")
	g.refresh_ms = 600000
	src["addrs"] = PackedStringArray(["10.9.8.5"])
	check(not g.allows_host("10.9.8.5"), "unknown names re-read the addresses at most every refresh_ms")
	g.hostname = "tablebox"
	check(g.allows_host("tablebox.local:8080") and g.allows_host("tablebox") and not g.allows_host("tablebox.lan"),
		"<hostname> and <hostname>.local; other suffixes need the setting")
	g.hostname = "tablebox.home.example"
	check(g.allows_host("tablebox.home.example") and g.allows_host("tablebox.local"), "a full host name also allows its first label + .local")
	check(g.allowed_hosts().has("localhost") and g.allowed_hosts().has("127.0.0.1") and g.allowed_hosts().has(PlayerViewGuard.ipv6_full("::1")),
		"allowed_hosts() lists the loopback names")


func _test_origin_rule() -> void:
	section("WebSocket Origin rule")
	var same := [["http://127.0.0.1:8080", "127.0.0.1:8080"], ["http://192.168.1.20:8080", "192.168.1.20:8080"],
		["http://localhost", "localhost:80"], ["http://LocalHost:8080", "localhost:8080"],
		["http://[::1]:8080", "[0:0:0:0:0:0:0:1]:8080"], ["https://dm.example", "dm.example"]]
	for cs: Array in same:
		check(PlayerViewGuard.origin_allowed(cs[0], cs[1]), "Origin %s for Host %s: the page's own address" % cs)
	for o in ["http://127.0.0.1:9090", "http://localhost:8080", "http://" + EVIL + ":8080", "http://" + EVIL, "null", "",
			"file://", "chrome-extension://abc", "http://127.0.0.1:8080/page", "127.0.0.1:8080", "ws://127.0.0.1:8080"]:
		check(not PlayerViewGuard.origin_allowed(o, "127.0.0.1:8080"), "refused Origin \"%s\" for Host 127.0.0.1:8080" % o)


func _test_check() -> void:
	section("guard decisions")
	var g := PlayerViewGuard.new()
	g.refused.connect(func(h: String) -> void: refused_signals.append(h))
	check(g.check("/", {"host": "127.0.0.1:8080"}, false).is_empty(), "an allowed host goes through")
	var r := g.check("/map", {"host": EVIL + ":8080"}, false)
	check(r.get("status") == 403 and (r["body"] as PackedByteArray).get_string_from_utf8() == PlayerViewGuard.FORBIDDEN_HOST, "a foreign host -> 403 with the explanation")
	check(not (r["body"] as PackedByteArray).get_string_from_utf8().contains(EVIL), "the answer does not echo the host")
	check(g.check("/", {"host": "127.0.0.1:8080", "origin": "http://" + EVIL}, false).is_empty(), "plain requests do not need a same-site Origin")
	check(g.check("/ws", {"host": "127.0.0.1:8080"}, true).is_empty() and g.check("/ws", {"host": "127.0.0.1:8080", "origin": "http://127.0.0.1:8080"}, true).is_empty(),
		"a WebSocket without Origin (tools) or from its own page goes through")
	r = g.check("/ws", {"host": "127.0.0.1:8080", "origin": "http://" + EVIL}, true)
	check(r.get("status") == 403 and (r["body"] as PackedByteArray).get_string_from_utf8() == PlayerViewGuard.FORBIDDEN_ORIGIN, "a WebSocket from another page's Origin -> 403")
	g.check("/", {"host": EVIL.to_upper() + ":1"}, false)
	g.check("/", {}, false)
	g.check("/", {"host": "bad\u0001name<script>"}, false)
	check(g.refused_hosts() == PackedStringArray([EVIL, "badname<script>"]) and refused_signals == [EVIL, "badname<script>"],
		"refusals are recorded once per name, printable characters only: %s" % str(g.refused_hosts()))
	for i in 12:
		g.check("/", {"host": "n%d.example" % i}, false)
	check(g.refused_hosts().size() == PlayerViewGuard.MAX_REFUSED and g.refused_hosts()[-1] == "n11.example", "the list keeps the latest %d" % PlayerViewGuard.MAX_REFUSED)
	g.reset()
	check(g.refused_hosts().is_empty(), "reset() forgets them")


func _setup() -> void:
	base = sandbox_abs("guard")
	var lib := base.path_join("map_library")
	var map_path := lib.path_join("Forest/" + MAP_FILE)
	copy_file(fixture_file("map_library/Forest/" + MAP_FILE), map_path)
	copy_file(fixture_file("map_library/Forest/config.json"), lib.path_join("Forest/config.json"))
	copy_file(fixture_file("map_library/config.json"), lib.path_join("config.json"))
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	S.start_encounter(map_path, Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	var token := base.path_join("tokens/Hero.png")
	DirAccess.make_dir_recursive_absolute(token.get_base_dir())
	var img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color.ORANGE)
	img.save_png(token)
	S.encounter.update_creature(_pc().id, {"token_path": token})
	PV.host_refused.connect(func(h: String) -> void: refused_signals.append("pv:" + h))
	check(PV.start(19100) == OK, "player view started on port %d" % PV.get_port())


func _pc() -> CreatureState:
	for c in S.encounter.creatures:
		if c.is_player:
			return c
	return null


func _has_security_headers(r: Dictionary) -> bool:
	var h: Dictionary = r.get("headers", {})
	return h.get("x-content-type-options") == "nosniff" and h.get("referrer-policy") == "no-referrer" \
		and h.get("x-frame-options") == "DENY" and h.get("content-security-policy") == "frame-ancestors 'none'"


## One request on a fresh connection.
func _fetch(path: String, host: String, method: String = "GET") -> Dictionary:
	var p := TcpProbe.new(self)
	if not await p.connect_to(PV.get_port()):
		return {}
	var r := await p.request(method, path, {"Host": host})
	await _frames(3)
	r["socket_closed"] = p.pump()
	p.close()
	return r


## After a WebSocket handshake head: whether the server closed the socket, and every byte it sent after
## the head (a refusal's text; a WebSocket frame would show up here too).
func _after_head(p: RefCounted) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var closed := false
	while not closed and Time.get_ticks_msec() - t0 < 2000:
		closed = p.pump()
		if not closed:
			await process_frame
	return {"closed": closed, "text": (p.inbuf as PackedByteArray).get_string_from_utf8()}


func _test_routes_refuse_foreign_host() -> void:
	section("a foreign Host gets 403 on every route (DNS rebinding)")
	var port: int = PV.get_port()
	var pc := _pc()
	var routes := ["/", "/index.html", "/map", "/map?123", "/token/" + pc.id, "/token/%s/original" % pc.id, "/living.js",
		"/living/mask.png", "/living/noise.png", "/favicon.ico", "/no-such-page", "/ws", "/../project.godot"]
	var own := {}
	for path: String in routes:
		var r := await _fetch(path, "127.0.0.1:%d" % port)
		own[path] = r.get("status", 0)
	check(own["/"] == 200 and own["/map"] == 200 and own["/token/" + pc.id] == 200 and own["/favicon.ico"] == 204
		and own["/ws"] == 426 and own["/no-such-page"] == 404, "with this computer's address the routes answer as before: %s" % str(own))
	for path: String in routes:
		var r := await _fetch(path, "%s:%d" % [EVIL, port])
		var body := (r.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
		check(r.get("status") == 403 and body == PlayerViewGuard.FORBIDDEN_HOST and r["headers"]["connection"] == "close" and r["socket_closed"]
			and _has_security_headers(r), "GET %s with Host %s -> 403, connection closed" % [path, EVIL])
	var head := await _fetch("/map", EVIL, "HEAD")
	check(head.get("status") == 403 and (head["body"] as PackedByteArray).is_empty(), "HEAD /map -> 403 without a body")
	var post := await _fetch("/", EVIL, "POST")
	check(post.get("status") == 403, "POST / -> 403 (refused before the method check)")
	for h in ["0.0.0.0:%d" % port, "127.0.0.1.%s:%d" % [EVIL, port], "localhost.%s" % EVIL]:
		check((await _fetch("/", h)).get("status") == 403, "Host %s -> 403" % h)
	var p := TcpProbe.new(self)
	await p.connect_to(port)
	p.send_raw("GET / HTTP/1.0\r\n\r\n".to_utf8_buffer())
	check((await p.read_response(false)).get("status") == 403, "HTTP/1.0 without any Host -> 403")
	p = TcpProbe.new(self)
	await p.connect_to(port)
	p.send_raw(("GET / HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nHost: %s\r\n\r\n" % [port, EVIL]).to_utf8_buffer())
	check((await p.read_response(false)).get("status") == 400, "two Host headers -> 400")
	# the socket a rebinding page would open: refused before any state is sent
	var n_clients: int = PV.get_client_count()
	p = TcpProbe.new(self)
	var hs := await p.ws_connect(port, "/ws", "Origin: http://%s:%d\r\n" % [EVIL, port], "%s:%d" % [EVIL, port])
	var rest := await _after_head(p)
	check(hs.get("status") == 403 and rest["closed"] and rest["text"] == PlayerViewGuard.FORBIDDEN_HOST and PV.get_client_count() == n_clients,
		"WebSocket with a foreign Host (and its own Origin) -> 403 and close, no state frame")
	check(PV.get_refused_hosts() == PackedStringArray([EVIL, "0.0.0.0", "127.0.0.1." + EVIL, "localhost." + EVIL]), "the DM can see the refused names: %s" % str(PV.get_refused_hosts()))
	check(refused_signals.count("pv:" + EVIL) == 1, "host_refused fired once for that name")


func _test_allowed_spellings() -> void:
	section("this computer's names reach the page")
	var port: int = PV.get_port()
	var hosts := ["127.0.0.1:%d" % port, "127.0.0.1", "localhost:%d" % port, "[::1]:%d" % port, "%s.local:%d" % [PlayerViewGuard.machine_hostname(), port]]
	for ip in PV.lan_addresses():
		hosts.append("%s:%d" % [ip, port])
	var html := FileAccess.get_file_as_bytes("res://web/player_client.html")
	for h: String in hosts:
		var r := await _fetch("/", h)
		check(r.get("status") == 200 and r["body"] == html and _has_security_headers(r), "Host %s -> the classic page with the security headers" % h)
	var odd := PackedStringArray()
	for h in PV.get_allowed_hosts():
		if h.contains(":") and h.count(":") != 7:
			odd.append(h)
	check(PV.get_allowed_hosts().size() >= 4 and odd.is_empty(), "get_allowed_hosts(): names without ports, IPv6 in full form %s" % str(odd))


func _test_websocket_origin() -> void:
	section("WebSocket Origin")
	var port: int = PV.get_port()
	var own := "127.0.0.1:%d" % port
	var p := TcpProbe.new(self)
	var hs := await p.ws_connect(port, "/ws", "Origin: http://%s\r\n" % own, own)
	var st: Variant = JSON.parse_string(await p.ws_read_text())
	check(hs.get("status") == 101 and st is Dictionary and st.get("type") == "state", "Origin = the page's own address (the classic page) -> 101 and the state")
	p.close()
	p = TcpProbe.new(self)
	hs = await p.ws_connect(port, "/ws", "", own)
	check(hs.get("status") == 101 and not (await p.ws_read_text()).is_empty(), "no Origin (a tool, not a browser page) -> 101")
	p.close()
	var t0 := Time.get_ticks_msec()
	while PV.get_client_count() > 0 and Time.get_ticks_msec() - t0 < 3000:
		await process_frame
	var n_clients: int = PV.get_client_count()
	check(n_clients == 0, "the two sockets above are closed")
	for o in ["http://%s" % EVIL, "http://%s:%d" % [EVIL, port], "null", "http://127.0.0.1:%d" % (port + 1), "http://localhost:%d" % port, "https://evil.example"]:
		p = TcpProbe.new(self)
		hs = await p.ws_connect(port, "/ws", "Origin: %s\r\n" % o, own)
		var rest := await _after_head(p)
		check(hs.get("status") == 403 and rest["closed"] and rest["text"] == PlayerViewGuard.FORBIDDEN_ORIGIN and PV.get_client_count() == n_clients,
			"Origin %s -> 403 and close, no state frame" % o)
	# a refused socket cannot move anything either
	var pc := _pc()
	var before := pc.position
	p = TcpProbe.new(self)
	hs = await p.ws_connect(port, "/ws", "Origin: http://%s\r\n" % EVIL, own)
	p.ws_send_text(JSON.stringify({"type": "token_move", "id": pc.id, "gx": before.x + 1, "gy": before.y}))
	await _frames(6)
	check(hs.get("status") == 403 and pc.position == before, "a token_move sent after a refused handshake changes nothing")
	p.close()
	check(PV.get_refused_hosts().size() == 4, "Origin refusals do not add names to the DM's list")


func _test_extra_names() -> void:
	section("other names for this computer (setting)")
	var port: int = PV.get_port()
	var name := "dm-laptop.lan"
	refused_signals.clear()
	check((await _fetch("/", "%s:%d" % [name, port])).get("status") == 403 and PV.get_refused_hosts().has(name), "%s is refused at first and listed for the DM" % name)
	PV.set_extra_hosts(PackedStringArray(["http://DM-Laptop.lan:%d/" % port, "dm-laptop.lan"]))
	check(PV.get_extra_hosts() == PackedStringArray([name]), "set_extra_hosts normalizes and drops duplicates")
	var cfg := ConfigFile.new()
	cfg.load(S.settings_path)
	check(str(cfg.get_value("settings", PV.SETTING_EXTRA_HOSTS, "")) == name, "saved in settings.cfg")
	check(not PV.get_refused_hosts().has(name), "an allowed name leaves the refused list")
	var r := await _fetch("/", "%s:%d" % [name, port])
	check(r.get("status") == 200, "applies at once, while running")
	var p := TcpProbe.new(self)
	var hs := await p.ws_connect(port, "/ws", "Origin: http://%s:%d\r\n" % [name, port], "%s:%d" % [name, port])
	check(hs.get("status") == 101 and not (await p.ws_read_text()).is_empty(), "a page opened through that name gets its WebSocket")
	p.close()
	PV.stop()
	S.load_settings(S.settings_path)
	check(PV.start(19100) == OK and (await _fetch("/", name)).get("status") == 200, "kept across a restart")
	cfg.set_value("settings", PV.SETTING_EXTRA_HOSTS, PackedStringArray(["Other.Lan", "x.lan"]))
	cfg.save(S.settings_path)
	S.load_settings(S.settings_path)
	check(PV.get_extra_hosts() == PackedStringArray(["other.lan", "x.lan"]), "a hand-written list in settings.cfg is read too")
	PV.set_extra_hosts(PackedStringArray())
	check((await _fetch("/", "%s:%d" % [name, port])).get("status") == 403 and str(S.get_setting(PV.SETTING_EXTRA_HOSTS, "?")) == "", "cleared: refused again")


func _test_client_page_is_text_only() -> void:
	section("the classic page never parses data as HTML (stored XSS)")
	var r := await _fetch("/", "127.0.0.1")
	var page := (r.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
	check(page.length() > 20000, "the page was served")
	var addon := FileAccess.get_file_as_string("res://web/living_map.js")
	check(addon.length() > 1000, "the living-map add-on script was read")
	for sink in ["innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "createContextualFragment", "DOMParser", "srcdoc", "eval(", "new Function"]:
		check(not page.contains(sink) and not addon.contains(sink), "no %s in the page or its living-map add-on" % sink)
	var fn := page.substr(page.find("function updateInitiativePanel"))
	fn = fn.substr(0, fn.find("\n}\n"))
	check(fn.contains("textEl(\"span\", \"init-name\", c.name)"), "initiative names are set as text")
