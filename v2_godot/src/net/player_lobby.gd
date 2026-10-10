class_name PlayerLobby
extends RefCounted

## Phones opened without a link (ROADMAP §6.2): a lobby socket asks for a character still without a phone; the DM allows
## (the key goes to that socket once) or denies.

## The DM's waiting list changed.
signal changed()
## For the DM (a toast and the message list).
signal dm_note(entry: Dictionary)

const MAX_WAITING := 5
## One claim per socket this often.
const CLAIM_GAP_MS := 10000

var server: PlayerHttpServer
var seats: SeatRegistry
## func() -> Array[Dictionary]: the seats a phone may claim now, [{id, name}].
var offer_source: Callable
## func(conn) -> String: a short device name.
var device_name: Callable

var _claims: Array[Dictionary] = []
var _next := 0


func _init(p_server: PlayerHttpServer = null, p_seats: SeatRegistry = null) -> void:
	server = p_server
	seats = p_seats


func clear() -> void:
	_claims.clear()


func offer() -> Array:
	return offer_source.call() if offer_source.is_valid() else []


## The list for one lobby socket ([param why]: "denied", the DM said no to [param seat]; "gone", it is no longer free).
func send_offer(c: PlayerHttpServer.Conn, seat: String = "", why: String = "denied") -> void:
	var msg := {"t": "lobby", "seats": offer()}
	if seat != "":
		msg[why] = seat
	server.send_text(c, JSON.stringify(msg))


## Every lobby socket gets the current list (a phone joined, the map changed); a claim for a seat no longer free is
## dropped, and its phone hears why.
func refresh(conns: Array[PlayerHttpServer.Conn]) -> void:
	var list := offer()
	var free := list.map(func(x: Dictionary) -> String: return str(x["id"]))
	var gone := {}
	for e in _claims.duplicate():
		if not str(e["seat"]) in free:
			_claims.erase(e)
			gone[e["conn"]] = str(e["seat"])
	var text := JSON.stringify({"t": "lobby", "seats": list})
	for c in conns:
		if gone.has(c):
			server.send_text(c, JSON.stringify({"t": "lobby", "seats": list, "gone": gone[c]}))
		else:
			server.send_text(c, text)
	if not gone.is_empty():
		changed.emit()


## A lobby socket asks to play a seat: {ok, code, msg, pid}.
func claim(c: PlayerHttpServer.Conn, msg: Dictionary) -> Dictionary:
	var seat_id := PlayerActions.text_of(msg.get("seat"))
	var now := Time.get_ticks_msec()
	var d: Dictionary = c.data.get("v2", {})
	if now - int(d.get("claimed_ms", -CLAIM_GAP_MS)) < CLAIM_GAP_MS:
		return {"ok": false, "code": "rate_limited", "msg": "Wait a few seconds before asking again."}
	if not offer().any(func(s: Dictionary) -> bool: return s["id"] == seat_id):
		return {"ok": false, "code": "not_available", "msg": "That character is not free (any more)."}
	for e in _claims:
		if e["conn"] == c:
			return {"ok": false, "code": "too_many", "msg": "Wait for the DM's answer first."}
	if _claims.size() >= MAX_WAITING:
		return {"ok": false, "code": "too_many", "msg": "The DM has several phones waiting; try again in a moment."}
	d["claimed_ms"] = now
	_next += 1
	var seat := seats.get_seat(seat_id)
	var name := PlayerDesk.dm_name(seat, str(seat.get("name", "")) if str(seat.get("name", "")) != "" else "a character")
	var device := str(device_name.call(c)) if device_name.is_valid() else "A phone"
	var e := {"id": "l_%d" % _next, "seat": seat_id, "name": name, "conn": c, "ip": c.host, "device": device,
		"at": Time.get_unix_time_from_system()}
	_claims.append(e)
	dm_note.emit({"text": "📱 %s (%s) wants to play %s" % [device, c.host, name], "kind": &"warning", "type": "claim",
		"list": false})
	changed.emit()
	return {"ok": true, "pid": e["id"]}


## Waiting claims for the DM: [{id, kind "claim", seat, name, text, at}].
func waiting() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in _claims:
		out.append({"id": e["id"], "kind": "claim", "seat": e["seat"], "name": e["name"],
			"text": "%s (%s) wants to play %s" % [e["device"], e["ip"], e["name"]], "at": e["at"]})
	return out


## The phone gets the seat's key once; {ok, msg}.
func allow(id: String) -> Dictionary:
	var e := _take(id)
	if e.is_empty():
		return {"ok": false, "msg": "That phone is no longer waiting."}
	var seat := seats.get_seat(str(e["seat"]))
	var c: PlayerHttpServer.Conn = e["conn"]
	if seat.is_empty() or c.dead or c.close_when_flushed:
		return {"ok": false, "msg": "The phone left before it got %s." % e["name"]}
	# Its own phone may have joined meanwhile: the key goes only to a seat still free.
	if not offer().any(func(s: Dictionary) -> bool: return s["id"] == seat["id"]):
		send_offer(c, str(seat["id"]), "gone")
		return {"ok": false, "msg": "%s already has a phone; the asking phone was told." % e["name"]}
	server.send_text(c, JSON.stringify({"t": "paired", "k": seat["token"], "seat": {"id": seat["id"], "name": e["name"]}}))
	server.close_ws(c, 1000, "paired")
	return {"ok": true, "msg": "%s now plays %s." % [e["device"], e["name"]]}


func deny(id: String) -> Dictionary:
	var e := _take(id)
	if e.is_empty():
		return {"ok": false, "msg": "That phone is no longer waiting."}
	var c: PlayerHttpServer.Conn = e["conn"]
	if not c.dead:
		send_offer(c, str(e["seat"]), "denied")
	return {"ok": true, "msg": "%s may not play %s." % [e["device"], e["name"]]}


func on_closed(c: PlayerHttpServer.Conn) -> void:
	var before := _claims.size()
	_claims.assign(_claims.filter(func(e: Dictionary) -> bool: return e["conn"] != c))
	if _claims.size() != before:
		changed.emit()


func _take(id: String) -> Dictionary:
	for e in _claims:
		if e["id"] == id:
			_claims.erase(e)
			changed.emit()
			return e
	return {}
