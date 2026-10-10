class_name PlayerViewGuard
extends RefCounted

## Which requests the player view answers: a Host naming this computer (against DNS rebinding) and, on a
## WebSocket, an Origin that is absent (tools) or the page's own address (against other web pages).

## A name refused for the first time since the last reset (printable characters only).
signal refused(host: String)

const FORBIDDEN_HOST := "This address is not allowed by the player view. Open the address shown on the DM's screen; the DM can allow other names for this computer in the Player View window."
const FORBIDDEN_ORIGIN := "Only the player view's own page may open this connection."
## An unknown Host re-reads this computer's addresses at most this often (Wi-Fi and DHCP change them).
const REFRESH_MS := 3000
const MAX_REFUSED := 8

## Extra names the DM allows (any spelling; normalized when used).
var extra_hosts := PackedStringArray():
	set(v):
		extra_hosts = v
		_built_ms = -1
## This computer's name (lower case, no .local); read by reset().
var hostname := "":
	set(v):
		hostname = v
		_built_ms = -1
## Returns this computer's addresses (tests replace it).
var address_source := Callable(IP, "get_local_addresses")
var refresh_ms := REFRESH_MS

var _allowed := {}
var _built_ms := -1
var _refused := PackedStringArray()
var _v6_prefixes := {}
var _prefix_ms := -1


func _init() -> void:
	reset()


## Forgets the refusals and reads this computer's name and addresses again.
func reset() -> void:
	_refused.clear()
	hostname = machine_hostname()


## For PlayerHttpServer.guard: {} lets the request through, otherwise the 403 response.
func check(_path: String, headers: Dictionary, websocket: bool) -> Dictionary:
	var host := str(headers.get("host", ""))
	if not allows_host(host):
		_note_refused(host)
		return _forbidden(FORBIDDEN_HOST)
	if websocket and headers.has("origin") and not origin_allowed(str(headers["origin"]), host):
		return _forbidden(FORBIDDEN_ORIGIN)
	return {}


func allows_host(host_header: String) -> bool:
	var host := host_name(host_header)
	if host == "":
		return false
	if _built_ms < 0 or (not _allowed.has(host) and Time.get_ticks_msec() - _built_ms >= refresh_ms):
		_rebuild()
	return _allowed.has(host)


## Every allowed name, IPv6 addresses in full form.
func allowed_hosts() -> PackedStringArray:
	if _built_ms < 0:
		_rebuild()
	var out := PackedStringArray(_allowed.keys())
	out.sort()
	return out


## Names refused since the last reset, oldest first.
func refused_hosts() -> PackedStringArray:
	return _refused.duplicate()


## True when [param origin] is http(s)://<the request's Host>: the page this server sent.
static func origin_allowed(origin: String, host_header: String) -> bool:
	var o := origin.strip_edges().to_lower()
	var rest := ""
	if o.begins_with("http://"):
		rest = o.substr(7)
	elif o.begins_with("https://"):
		rest = o.substr(8)
	else:
		return false   # "null" (sandboxed frames, file pages) and other schemes
	if rest.contains("/"):
		return false
	var a := split_authority(rest)
	return a[0] != "" and a == split_authority(host_header)


## [host, port] of "host[:port]" (IPv6 in brackets); the port is "" when absent or 80/443.
static func split_authority(authority: String) -> PackedStringArray:
	var a := authority.strip_edges().to_lower()
	var port := ""
	if a.begins_with("["):
		var close := a.find("]")
		if close < 0:
			return PackedStringArray(["", ""])
		var tail := a.substr(close + 1)
		if tail.begins_with(":"):
			port = tail.substr(1)
		elif tail != "":
			return PackedStringArray(["", ""])
		a = a.substr(0, close + 1)
	elif a.count(":") == 1:
		port = a.get_slice(":", 1)
		a = a.get_slice(":", 0)
	if port == "80" or port == "443":
		port = ""
	if port != "" and not port.is_valid_int():
		return PackedStringArray(["", ""])
	return PackedStringArray([host_name(a), port])


## A peer on this network (decision D30): loopback, the private ranges (RFC 1918, IPv6 ULA), link-local, and the
## shared range VPNs such as Tailscale use; a remote player comes in over a VPN, never through a forwarded port.
static func is_lan_peer(ip: String) -> bool:
	var a := ip.strip_edges().to_lower().get_slice("%", 0)
	if a.begins_with("::ffff:") and a.count(".") == 3:
		a = a.substr(7)
	if a.count(".") == 3 and not a.contains(":"):
		var o := a.split(".")
		var x := o[0].to_int()
		var y := o[1].to_int()
		return x == 127 or x == 10 or (x == 192 and y == 168) or (x == 172 and y >= 16 and y <= 31) \
			or (x == 169 and y == 254) or (x == 100 and y >= 64 and y <= 127)
	var full := ipv6_full(a)
	if full == "":
		return false
	var first := full.get_slice(":", 0).hex_to_int()
	return full == ipv6_full("::1") or (first & 0xFE00) == 0xFC00 or (first & 0xFFC0) == 0xFE80


## A LAN peer, or an IPv6 address in the same /64 as one of this computer's global ones: a phone on the same
## dual-stack Wi-Fi may come in over its global address.
func allows_peer(ip: String) -> bool:
	if is_lan_peer(ip):
		return true
	var prefix := v6_prefix(ip)
	if prefix == "":
		return false
	if _prefix_ms < 0 or Time.get_ticks_msec() - _prefix_ms >= refresh_ms:
		_v6_prefixes.clear()
		for a in address_source.call():
			var p := v6_prefix(str(a))
			if p != "":
				_v6_prefixes[p] = true
		_prefix_ms = Time.get_ticks_msec()
	return _v6_prefixes.has(prefix)


## The first 64 bits of a global IPv6 address (2000::/3), "" for anything else.
static func v6_prefix(ip: String) -> String:
	var full := ipv6_full(ip.strip_edges())
	if full == "" or (full.get_slice(":", 0).hex_to_int() & 0xE000) != 0x2000:
		return ""
	return ":".join(full.split(":").slice(0, 4))


## The host of a Host header or address: lower case, no port, brackets or trailing dot, IPv6 in full
## form so every spelling matches; "" when there is none.
static func host_name(authority: String) -> String:
	var a := authority.strip_edges().to_lower()
	if a.begins_with("["):
		var close := a.find("]")
		return ipv6_full(a.substr(1, close - 1)) if close > 0 else ""
	if a.count(":") > 1:
		return ipv6_full(a)
	return a.get_slice(":", 0).trim_suffix(".")


## "::1" and "0:0:0:0:0:0:0:1" alike -> "0:0:0:0:0:0:0:1"; "" when [param s] is not IPv6.
static func ipv6_full(s: String) -> String:
	var a := s.get_slice("%", 0).to_lower()   # without the zone index
	if not a.contains(":") or not a.is_valid_ip_address():
		return ""
	var halves := a.split("::")
	var groups := _v6_groups(halves[0])
	if halves.size() == 2:
		var right := _v6_groups(halves[1])
		for i in 8 - groups.size() - right.size():
			groups.append("0")
		groups.append_array(right)
	return ":".join(groups) if groups.size() == 8 else ""


## The host in what the DM typed: "http://DM-Laptop.lan:8080/" -> "dm-laptop.lan".
static func normalize_name(text: String) -> String:
	var a := text.strip_edges().to_lower()
	var scheme := a.find("://")
	if scheme >= 0:
		a = a.substr(scheme + 3)
	return host_name(a.get_slice("/", 0))


## Names from a list separated by commas, semicolons or spaces: normalized, without duplicates.
static func parse_names(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	for part in text.replace(",", " ").replace(";", " ").split(" ", false):
		var n := normalize_name(part)
		if n != "" and not out.has(n):
			out.append(n)
	return out


## This computer's name, lower case, without .local ("" when unknown).
static func machine_hostname() -> String:
	var n := ""
	if OS.get_name() == "Windows":
		n = OS.get_environment("COMPUTERNAME")
	else:
		var f := FileAccess.open("/proc/sys/kernel/hostname", FileAccess.READ)
		if f != null:
			n = f.get_line()   # procfs reports a length of 0, so whole-file reads come back empty
		if n.strip_edges() == "":
			var out := []
			if OS.execute("hostname", [], out) == 0 and not out.is_empty():
				n = str(out[0])
	return n.strip_edges().to_lower().trim_suffix(".").trim_suffix(".local")


func _rebuild() -> void:
	_allowed = {"localhost": true, "127.0.0.1": true, ipv6_full("::1"): true}
	for a in address_source.call():
		var host := host_name(str(a))
		if host != "":
			_allowed[host] = true
	if hostname != "":
		var short := hostname.get_slice(".", 0)
		for host in [hostname, short, short + ".local"]:
			_allowed[host] = true
	for e in extra_hosts:
		var host := normalize_name(e)
		if host != "":
			_allowed[host] = true
	_built_ms = Time.get_ticks_msec()


func _note_refused(host_header: String) -> void:
	var host := host_name(host_header)
	var shown := ""
	for ch in (host if host != "" else host_header).left(64):
		if ch.unicode_at(0) > 32 and ch.unicode_at(0) < 127:
			shown += ch
	if shown == "" or _refused.has(shown):
		return
	if _refused.size() >= MAX_REFUSED:
		_refused.remove_at(0)
	_refused.append(shown)
	refused.emit(shown)


static func _v6_groups(part: String) -> PackedStringArray:
	var out := PackedStringArray()
	for g in part.split(":", false):
		if g.contains("."):   # IPv4 tail, as in ::ffff:192.0.2.1
			var o := g.split(".")
			out.append("%x" % ((o[0].to_int() << 8) | o[1].to_int()))
			out.append("%x" % ((o[2].to_int() << 8) | o[3].to_int()))
		else:
			out.append("%x" % g.hex_to_int())
	return out


static func _forbidden(text: String) -> Dictionary:
	return {"status": 403, "mime": "text/plain; charset=utf-8", "body": text.to_utf8_buffer()}
