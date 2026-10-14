class_name PlayerHub
extends RefCounted

## The per-player protocol on /v2/ws (ROADMAP §6): hello, state, "me", events, acks, devices, kick and rate limits; the
## phones' actions go to the desk (PlayerDesk), the lobby (PlayerLobby) and the photo flow (PhonePortraits).

## For the DM (a HUD toast): a 2nd device, a roll for the DM only, refused attempts.
signal notice(text: String, kind: StringName)
## A seat's connections or status changed (the Seats tab refreshes).
signal seats_changed()
## A player's roll for the DM only, or a device notice (the Requests tab).
signal dm_message(entry: Dictionary)
## The DM's lists changed: waiting requests, phone changes, roll requests, claims, photos.
signal requests_changed()
## A player pinged a cell of the map.
signal pinged(cell: Vector2i, name: String, seat_id: String)

const PATH := "/v2/ws"
const VERSION := 2
const MAX_FRAME := 16 * 1024
const HELLO_TIMEOUT_MS := 5000
const TICK_MS := 5000
const PING_MS := 5000
## A phone that answers no ping for this long is gone (iOS kills sockets in the background without a word).
const SILENCE_MS := 15000
const EVENT_RING := 100
const FAILED_HELLOS := 10
const FAILED_WINDOW_MS := 60000
const BLOCK_MS := 60000
const MAX_SOCKETS_PER_IP := 8
const STRIKES_TO_CLOSE := 20.0
const ACKS_KEPT := 32
const INSTS_KEPT := 4
## Another device of the seat silent this long is a dead socket, not a device.
const STALE_MS := 7000
const RECORD_CHECK_MS := 5000
const DM_MESSAGES_KEPT := 50

const CLOSE_PROTOCOL := 4000
const CLOSE_KICKED := 4001
const CLOSE_REVOKED := 4003
const CLOSE_REPLACED := 4009
const CLOSE_TOO_MANY := 4029
const CLOSE_ABUSE := 1008

const FEATURES: PackedStringArray = ["move", "roll", "sheet", "edit", "turn", "requests", "ping", "whisper", "claim", "portrait",
	"cast", "levelup", "attack"]
## What each action may do per socket and second (burst): pings, whispers (10 a minute), photo chunks.
const PING_RATE := [1.0, 3.0]
const WHISPER_RATE := [10.0 / 60.0, 5.0]
const UPLOAD_RATE := [20.0, 40.0]
const SEAT_ACTIONS: PackedStringArray = ["move", "roll", "hp", "condition", "resource", "sheet", "end_turn", "cancel", "ping",
	"whisper", "upload", "portrait", "portrait_answer", "cast", "prepare", "levelup", "levelup_plan", "table_pick", "attack", "wield"]

var server: PlayerHttpServer
var seats: SeatRegistry
var enc: EncounterState = null
var sync: CharacterSync = null
var desk: PlayerDesk
var lobby: PlayerLobby
var portraits: PhonePortraits
## Every phone is paused (view only).
var paused := false
## Players move only on their own turn while a fight runs (decision D25).
var move_own_turn := false
## Photo chunks per second and burst, per socket.
var upload_rate: Array = UPLOAD_RATE.duplicate()
var max_sockets_per_ip := MAX_SOCKETS_PER_IP
## Random per start: clients learn that event numbers started over.
var boot := ""
## func() -> {"snap": Dictionary, "map_key": String}: the public snapshot right now.
var snapshot_source: Callable
## func(): push the state to every page at once (after an accepted move).
var push_request: Callable
## func(seat_id) -> Array: the handouts showing to that seat alone (its "me" carries them).
var handouts_source: Callable
var rng: RandomNumberGenerator = null

var _state_body := ""
var _handouts_body := ""
var _state_text := ""
var _state_rev := 0
var _map_key := ""
var _turn_sig := ""
var _seq := 0
var _events: Array[Dictionary] = []   # {seq, aud ("" = everyone), text}
var _me := {}        # seat id -> {rev, body, text, character, creature}
var _acks := {}      # seat id -> {inst: {max, acks: {n: text}, used}}
var _fails := {}     # ip -> [ms]
var _blocked := {}   # ip -> until ms
var _records := {}   # character id -> {rec, checked, mtime}: characters not on the open map
var _sheets := {}    # character id -> {key, sheet}
var _dm_messages: Array[Dictionary] = []
var _last_tick := 0
var _last_record_check := 0


func _init(p_server: PlayerHttpServer = null, p_seats: SeatRegistry = null) -> void:
	server = p_server
	seats = p_seats
	desk = PlayerDesk.new(seats)
	desk.record_source = _live_record
	desk.event_out.connect(_on_out)
	desk.dm_note.connect(_note_dm)
	desk.seat_dirty.connect(func(sid: String) -> void:
		_forget_record(sid)
		_send_me(sid, false))
	desk.changed.connect(requests_changed.emit)
	desk.pinged.connect(func(cell: Vector2i, n: String, sid: String) -> void: pinged.emit(cell, n, sid))
	lobby = PlayerLobby.new(server, seats)
	lobby.offer_source = _lobby_offer
	lobby.device_name = _device_name
	lobby.dm_note.connect(_note_dm)
	lobby.changed.connect(requests_changed.emit)
	portraits = PhonePortraits.new(seats)
	portraits.event_out.connect(_on_out)
	portraits.dm_note.connect(_note_dm)
	portraits.seat_dirty.connect(func(sid: String) -> void: _send_me(sid, false))
	portraits.changed.connect(requests_changed.emit)


## The app is closing: drops the links between the hub and its parts (their signals hold lambdas that hold the
## hub), so nothing is left alive at exit.
func dispose() -> void:
	for part: Object in [desk, lobby, portraits]:
		if part == null:
			continue
		for sig: Dictionary in part.get_signal_list():
			for con: Dictionary in part.get_signal_connection_list(sig["name"]):
				part.disconnect(sig["name"], con["callable"])
	if desk != null:
		desk.record_source = Callable()
		desk.session = null
		if desk.spells != null:
			desk.spells.desk = null
			desk.spells.enc = null
		desk.spells = null
		desk.sync = null
		desk.enc = null
		desk.seats = null
	if lobby != null:
		lobby.offer_source = Callable()
		lobby.device_name = Callable()
	snapshot_source = Callable()
	push_request = Callable()
	handouts_source = Callable()
	desk = null
	lobby = null
	portraits = null
	server = null
	seats = null
	enc = null
	sync = null


## A new run: event numbers, acknowledgements and blocks start over.
func start() -> void:
	boot = Crypto.new().generate_random_bytes(4).hex_encode()
	_state_body = ""
	_handouts_body = ""
	_state_text = ""
	_state_rev = 0
	_turn_sig = ""
	_seq = 0
	_events.clear()
	_me.clear()
	_acks.clear()
	_fails.clear()
	_blocked.clear()
	_records.clear()
	_sheets.clear()
	_last_tick = Time.get_ticks_msec()
	desk.clear()
	lobby.clear()
	set_paused(false)


func bind(p_enc: EncounterState, p_sync: CharacterSync) -> void:
	enc = p_enc
	sync = p_sync
	_records.clear()
	desk.bind(enc, sync)
	portraits.sync = sync
	refresh_lobby()


## Helloed v2 sockets: players and TVs, or those of one [param role] ("player", "tv", "lobby": never in the others).
func conns(role: String = "") -> Array[PlayerHttpServer.Conn]:
	var out: Array[PlayerHttpServer.Conn] = []
	if server == null:
		return out
	for c in server.ws_clients(PATH):
		var r := str(_data(c).get("role", ""))
		if r != "" and ((role == "" and r != "lobby") or r == role):
			out.append(c)
	return out


func seat_conns(seat_id: String) -> Array[PlayerHttpServer.Conn]:
	var out: Array[PlayerHttpServer.Conn] = []
	for c in conns("player"):
		if _data(c).get("seat") == seat_id:
			out.append(c)
	return out


func on_open(c: PlayerHttpServer.Conn) -> void:
	var now := Time.get_ticks_msec()
	c.max_message = MAX_FRAME
	c.ping_ms = PING_MS
	c.timeout_ms = SILENCE_MS
	c.data["v2"] = {"role": "", "opened": now, "joined": 0, "seat": "", "inst": "", "did": "", "dev": "",
		"bucket": TokenBucket.new(10.0, 30.0), "rolls": TokenBucket.new(2.0, 6.0), "strikes": 0.0, "strike_ms": now,
		"pings": TokenBucket.new(PING_RATE[0], PING_RATE[1]), "whispers": TokenBucket.new(WHISPER_RATE[0], WHISPER_RATE[1]),
		"uploads": TokenBucket.new(float(upload_rate[0]), float(upload_rate[1])), "msgs": 0, "rejected": 0}
	if is_blocked(c.host):
		_bye(c, CLOSE_TOO_MANY, "too many failed attempts; try again in a minute")


func on_closed(c: PlayerHttpServer.Conn) -> void:
	var d := _data(c)
	if str(d.get("role", "")) == "lobby":
		lobby.on_closed(c)
	if str(d.get("role", "")) == "player" and seat_conns(str(d["seat"])).is_empty():
		seats.note_left(str(d["seat"]))
	if str(d.get("role", "")) != "":
		seats_changed.emit()


func on_text(c: PlayerHttpServer.Conn, text: String) -> void:
	var d := _data(c)
	if d.is_empty() or c.close_when_flushed:
		return
	d["msgs"] = int(d["msgs"]) + 1
	var json := JSON.new()
	var msg: Variant = json.data if json.parse(text) == OK else null
	if str(d["role"]) == "":
		if typeof(msg) != TYPE_DICTIONARY or _text((msg as Dictionary).get("t")) != "hello":
			_fail(c, CLOSE_PROTOCOL, "say hello first")
			return
		_hello(c, msg)
		return
	var t := _text((msg as Dictionary).get("t")) if typeof(msg) == TYPE_DICTIONARY else ""
	# Photo chunks have their own budget: a photo is some 30 messages in a second.
	if not (d["uploads" if t == "upload" else "bucket"] as TokenBucket).take():
		_strike(c)
		if typeof(msg) == TYPE_DICTIONARY and not c.close_when_flushed:
			_ack(c, _n_of(msg), {"ok": false, "code": "rate_limited", "msg": "Too many messages; slow down."})
		return
	if typeof(msg) != TYPE_DICTIONARY:
		d["rejected"] = int(d["rejected"]) + 1
		return
	if t == "hello":
		return
	if t in SEAT_ACTIONS or t == "claim":
		_action(c, msg)
	elif _n_of(msg) >= 0:
		_ack(c, _n_of(msg), {"ok": false, "code": "unknown", "msg": "This server does not know that action."})


## Hello deadlines, ticks, characters away from the map.
func poll(now: int) -> void:
	if server == null:
		return
	for c in server.ws_clients(PATH):
		var d := _data(c)
		if not d.is_empty() and str(d["role"]) == "" and now - int(d["opened"]) > HELLO_TIMEOUT_MS:
			_fail(c, CLOSE_PROTOCOL, "no hello in time")
	if now - _last_tick >= TICK_MS:
		_last_tick = now
		for c in conns() + conns("lobby"):
			var me_rev := int((_me.get(str(_data(c).get("seat", "")), {}) as Dictionary).get("rev", 0))
			server.send_text(c, JSON.stringify({"t": "tick", "rev": _state_rev, "me_rev": me_rev, "seq": _seq}))
	if now - _last_record_check >= RECORD_CHECK_MS:
		_last_record_check = now
		if not conns("player").is_empty():
			flush_me()
	desk.poll(now)
	portraits.poll()


## The public snapshot changed (or the keepalive came round): the state goes out when its bytes changed, a turn
## event when the visible turn moved, and every seat's "me" when it changed. [param handouts]: the ones showing to
## everyone (the state carries them only while there are some).
func push_state(snap: Dictionary, map_key: String, handouts: Array = []) -> void:
	var body := JSON.stringify(snap)
	var shown := JSON.stringify(handouts) if not handouts.is_empty() else ""
	if body != _state_body or map_key != _map_key or shown != _handouts_body:
		_state_body = body
		_handouts_body = shown
		_map_key = map_key
		_state_rev += 1
		_state_text = "{\"t\":\"state\",\"rev\":%d,\"map_id\":\"%s\",\"snap\":%s%s}" % [_state_rev, PlayerProjection.map_id(map_key), body,
			",\"handouts\":" + shown if shown != "" else ""]
		server.send_many(conns(), _state_text)
	_note_turn(snap)
	flush_me()


## Rebuilds every connected seat's "me" and sends the ones that changed.
func flush_me() -> void:
	_retable()
	var done := {}
	for c in conns("player"):
		var sid := str(_data(c)["seat"])
		if done.has(sid):
			continue
		done[sid] = true
		_send_me(sid, false)


func is_blocked(ip: String) -> bool:
	var until := int(_blocked.get(ip, 0))
	if until == 0:
		return false
	if Time.get_ticks_msec() >= until:
		_blocked.erase(ip)
		return false
	return true


## Why an upgrade from [param ip] is refused ({} = allowed): blocked after failed hellos, or too many sockets.
func upgrade_refusal(ip: String) -> Dictionary:
	if is_blocked(ip):
		return {"status": 429, "mime": "text/plain; charset=utf-8", "extra": "Retry-After: 60\r\n",
			"body": "Too many failed attempts from this device; try again in a minute.".to_utf8_buffer()}
	if server != null and server.ws_count_from(ip) >= max_sockets_per_ip:
		return {"status": 429, "mime": "text/plain; charset=utf-8",
			"body": "Too many open connections from this device.".to_utf8_buffer()}
	return {}


## Closes the seat's sockets with 4001; the page does not reconnect by itself.
func kick(seat_id: String) -> int:
	var list := seat_conns(seat_id)
	for c in list:
		_bye(c, CLOSE_KICKED, "disconnected by the DM")
	return list.size()


## Re-pair: a new token, the old link and its sockets (4003) stop working. Returns the new token.
func revoke(seat_id: String) -> String:
	var token := seats.rotate(seat_id)
	for c in seat_conns(seat_id):
		if not _data(c).get("table", false):
			_bye(c, CLOSE_REVOKED, "this link was replaced by a new one")
	_acks.erase(seat_id)
	_me.erase(seat_id)
	return token


func remove_seat(seat_id: String) -> bool:
	for c in seat_conns(seat_id):
		_bye(c, CLOSE_REVOKED, "this seat was removed")
	_acks.erase(seat_id)
	_me.erase(seat_id)
	desk.forget_seat(seat_id)
	return seats.remove(seat_id)


## Pauses every phone (view only) or lets them act again.
func set_paused(on: bool) -> void:
	paused = on
	desk.paused = on
	flush_me()


## Lobby sockets hear which characters are still free.
func refresh_lobby() -> void:
	lobby.refresh(conns("lobby"))


## The seats a phone without a link may ask for: characters on the open map whose link no phone used yet, with what
## tells equal names apart (the player, the token the shared page shows anyway).
func _lobby_offer() -> Array:
	var out: Array = []
	if sync == null or enc == null:
		return out
	for s in seats.list():
		var c := sync.creature_for(str(s["character_id"]))
		if c != null and not bool(s.get("paired", false)):
			var e := {"id": s["id"], "name": c.name, "player": str(s.get("player_label", ""))}
			if c.is_visible:
				e["creature"] = c.id
			out.append(e)
	return out


## A new table link; the tablet using the old one is closed (4003).
func revoke_table() -> String:
	var token := seats.rotate_table()
	for c in conns("player"):
		if _data(c).get("table", false):
			_bye(c, CLOSE_REVOKED, "this table link was replaced by a new one")
	return token


## The characters the shared tablet can play: the player characters on the open map, [{id (seat), name, creature}].
func table_offer() -> Array:
	var out: Array = []
	if sync == null or enc == null:
		return out
	for c in enc.creatures:
		if not c.is_player:
			continue
		var cid := sync.character_of(c.id)
		if cid == "":
			continue
		var s := seats.seat_for_character(cid)
		if s.is_empty():
			s = seats.ensure(cid, c.name)
		if not s.is_empty():
			out.append({"id": s["id"], "name": c.name, "creature": c.id})
	return out


## Whose turn the tablet plays: in a fight the active player character's (a monster's turn keeps the last one),
## otherwise the character tapped last, else the first one.
func _table_seat(d: Dictionary) -> Dictionary:
	var offer := table_offer()
	if offer.is_empty():
		return {}
	var ids := offer.map(func(e: Dictionary) -> String: return str(e["id"]))
	if enc.initiative.in_combat:
		var active := enc.initiative.get_active()
		if active != null:
			var owner := enc.get_creature(active.summoned_by) if active.summoned_by != "" else active
			for e: Dictionary in offer:
				if owner != null and e["creature"] == owner.id:
					return seats.get_seat(str(e["id"]))
	for key in ["pick", "seat"]:
		if str(d.get(key, "")) in ids:
			return seats.get_seat(str(d[key]))
	return seats.get_seat(str(ids[0]))


## Moves each table socket to the character it should play now; it hears the change and the new "me".
func _retable() -> void:
	for c in conns("player"):
		var d := _data(c)
		if not d.get("table", false):
			continue
		var seat := _table_seat(d)
		var sid := str(seat.get("id", ""))
		var offer := JSON.stringify(table_offer())
		if sid == str(d["seat"]) and offer == str(d.get("offer", "")):
			continue
		var moved := sid != str(d["seat"])
		d["seat"] = sid
		_send_table(c)
		if moved and sid != "":
			_send_me(sid, true, c)


func _send_table(c: PlayerHttpServer.Conn) -> void:
	var d := _data(c)
	var offer := table_offer()
	d["offer"] = JSON.stringify(offer)
	var seat := seats.get_seat(str(d["seat"]))
	var msg := {"t": "table", "offer": offer, "current": str(d["seat"]), "follow": enc != null and enc.initiative.in_combat,
		"seat": null, "policy": _policy(seat)}
	if not seat.is_empty():
		msg["seat"] = {"id": seat["id"], "character_id": seat["character_id"], "name": _seat_name(seat)}
	server.send_text(c, JSON.stringify(msg))


## The tablet taps a character (outside a fight; in one it follows the turn).
func _table_pick(c: PlayerHttpServer.Conn, msg: Dictionary) -> Dictionary:
	var d := _data(c)
	if not d.get("table", false):
		return {"ok": false, "code": "read_only", "msg": "Only the table's tablet switches characters."}
	if enc != null and enc.initiative.in_combat:
		return {"ok": false, "code": "follows_turn", "msg": "In a fight the tablet follows the turn."}
	var sid := _text(msg.get("seat"))
	if not table_offer().any(func(e: Dictionary) -> bool: return e["id"] == sid):
		return {"ok": false, "code": "bad_request", "msg": "That character is not on the map."}
	d["pick"] = sid
	_retable()
	return {"ok": true}


func set_locked(seat_id: String, on: bool) -> void:
	seats.set_locked(seat_id, on)
	_send_me(seat_id, false)
	_event("notice", {"text": "The DM paused your phone." if on else "The DM unpaused your phone.", "level": "info"}, seat_id)


## {devices, conns: [{ip, device, since}]} of a seat.
func seat_status(seat_id: String) -> Dictionary:
	var dids := {}
	var list: Array = []
	for c in seat_conns(seat_id):
		var d := _data(c)
		dids[d["did"]] = true
		list.append({"ip": c.host, "device": _device_name(c), "since": int(d["joined"])})
	return {"devices": dids.size(), "conns": list}


## Every connection for the DM's list: {role, seat, name, ip, device, since, msgs, rejected}; the classic page too.
func connections() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if server == null:
		return out
	for c in server.ws_clients():
		var d := _data(c)
		var role := "classic" if c.path != PATH else (str(d.get("role", "")) if str(d.get("role", "")) != "" else "hello")
		var seat := seats.get_seat(str(d.get("seat", ""))) if role == "player" else {}
		out.append({"role": role, "seat": str(seat.get("id", "")), "name": _seat_name(seat) if not seat.is_empty() else "",
			"ip": c.host, "device": _device_name(c), "since": c.opened_ms, "msgs": int(d.get("msgs", 0)),
			"rejected": int(d.get("rejected", 0))})
	return out


## The latest rolls for the DM only and device notices, newest last.
func dm_messages() -> Array[Dictionary]:
	return _dm_messages.duplicate()


func clear_dm_messages() -> void:
	_dm_messages.clear()


## The newest event number.
func last_seq() -> int:
	return _seq


## An event for every phone and the TV ([param audience] "") or one seat, kept for replay.
func post_event(kind: String, payload: Dictionary, audience: String = "") -> void:
	_event(kind, payload, audience)


func _hello(c: PlayerHttpServer.Conn, msg: Dictionary) -> void:
	var d := _data(c)
	# Before this socket counts as greeted, so it gets the state once (below), not from the refresh's broadcast too.
	_refresh_state()
	if is_blocked(c.host):
		_bye(c, CLOSE_TOO_MANY, "too many failed attempts; try again in a minute")
		return
	if Coerce.to_int(msg.get("v"), 0) != VERSION:
		_fail(c, CLOSE_PROTOCOL, "this server speaks protocol 2")
		return
	d["inst"] = _hex_id(msg.get("inst"))
	if d["inst"] == "":
		d["inst"] = Crypto.new().generate_random_bytes(8).hex_encode()
	d["did"] = _hex_id(msg.get("did"))
	if d["did"] == "":
		d["did"] = d["inst"]
	d["dev"] = SeatRegistry.clean_text(_text(msg.get("dev")), 40)
	var welcome := {"t": "welcome", "v": VERSION, "role": "", "policy": _policy({}), "features": Array(FEATURES), "boot": boot}
	var seat := {}
	var role := _text(msg.get("mode"))
	match role:
		"tv":
			welcome["features"] = []
		"lobby":
			welcome["features"] = ["claim"]
		"player":
			seat = seats.find_by_token(_text(msg.get("k")))
			if seat.is_empty():
				_fail(c, CLOSE_REVOKED, "this link is not valid (any more)")
				return
			d["seat"] = seat["id"]
			welcome["seat"] = {"id": seat["id"], "character_id": seat["character_id"], "name": _seat_name(seat)}
			welcome["policy"] = _policy(seat)
		"table":
			if not seats.is_table_token(_text(msg.get("k"))):
				_fail(c, CLOSE_REVOKED, "this table link is not valid (any more)")
				return
			d["table"] = true
			d["pick"] = ""
			seat = _table_seat(d)
			d["seat"] = str(seat.get("id", ""))
			if not seat.is_empty():
				welcome["seat"] = {"id": seat["id"], "character_id": seat["character_id"], "name": _seat_name(seat)}
				welcome["policy"] = _policy(seat)
			role = "player"
		_:
			_fail(c, CLOSE_PROTOCOL, "unknown mode")
			return
	d["joined"] = Time.get_ticks_msec()
	# Before this socket counts as one of the seat's: a 2nd-device notice goes to the other devices, never to it.
	if not seat.is_empty() and not d.get("table", false):
		_join(c, seat)
	d["role"] = role
	welcome["role"] = role
	welcome["seq"] = _seq
	server.send_text(c, JSON.stringify(welcome))
	if role == "lobby":
		lobby.send_offer(c)
		seats_changed.emit()
		return
	if _state_text != "":
		server.send_text(c, _state_text)
	if d.get("table", false):
		_send_table(c)
	if not seat.is_empty():
		_send_me(str(seat["id"]), true, c)
	_replay(c, Coerce.to_int(msg.get("last_seq"), 0) if _text(msg.get("boot")) == boot else 0)
	seats_changed.emit()


## Devices of a seat (decision D26): the same device or page replaces its older socket, a silent one is dropped, a
## device over the seat's limit closes the oldest (4009), and a 2nd device is announced to the DM and the seat.
func _join(c: PlayerHttpServer.Conn, seat: Dictionary) -> void:
	var now := Time.get_ticks_msec()
	var d := _data(c)
	var sid := str(seat["id"])
	var name := _seat_name(seat)
	var others: Array[PlayerHttpServer.Conn] = []
	var same_device := false
	for o in seat_conns(sid):
		if o == c:
			continue
		var od := _data(o)
		if od["did"] == d["did"] or od["inst"] == d["inst"]:
			same_device = true
			_bye(o, CLOSE_REPLACED, "opened again on this device")
		elif now - o.last_activity_ms > STALE_MS:
			server.disconnect_conn(o)
		else:
			others.append(o)
	var devices := {}   # did -> oldest join
	for o in others:
		var od := _data(o)
		devices[od["did"]] = mini(int(devices.get(od["did"], int(od["joined"]))), int(od["joined"]))
	var limit := clampi(int(seat.get("max_devices", SeatRegistry.DEFAULT_MAX_DEVICES)), 1, 2)
	var replaced := false
	while devices.size() >= limit and not devices.is_empty():
		var oldest := ""
		for did: String in devices:
			if oldest == "" or int(devices[did]) < int(devices[oldest]):
				oldest = did
		devices.erase(oldest)
		for o in others:
			if _data(o)["did"] == oldest:
				_bye(o, CLOSE_REPLACED, "%s was opened on another device" % name)
		replaced = true
	if replaced:
		_tell_dm("📱 %s moved to another device" % name if limit == 1 else "📱 A new device of %s replaced its oldest one" % name, &"info")
	elif not devices.is_empty() and not same_device:
		_tell_dm("📱 A 2nd device joined %s" % name, &"warning")
		_event("notice", {"text": "Another device joined as %s." % name, "level": "warn"}, sid, str(d["did"]))
	seats.note_joined(sid)


func _action(c: PlayerHttpServer.Conn, msg: Dictionary) -> void:
	var d := _data(c)
	var n := _n_of(msg)
	var t := str(msg["t"])
	if str(d["role"]) == "lobby" and t == "claim":
		_ack(c, n, lobby.claim(c, msg))
		return
	if str(d["role"]) != "player" or t == "claim":
		_ack(c, n, {"ok": false, "code": "read_only", "msg": "This view cannot act."})
		return
	if d.get("table", false) and t == "table_pick":
		_ack(c, n, _table_pick(c, msg))
		return
	var seat := seats.get_seat(str(d["seat"]))
	if seat.is_empty():
		if d.get("table", false):
			_ack(c, n, {"ok": false, "code": "no_character", "msg": "No character is playing on this tablet yet."})
			return
		_bye(c, CLOSE_REVOKED, "this seat was removed")
		return
	var book := _book(str(seat["id"]), str(d["inst"]))
	if n >= 0:
		if (book["acks"] as Dictionary).has(n):
			server.send_text(c, book["acks"][n])
			return
		if n <= int(book["max"]):
			_ack(c, n, {"ok": false, "code": "duplicate", "msg": "Already handled."})
			return
	var res := {}
	var limit: Variant = {"roll": "rolls", "attack": "rolls", "ping": "pings", "whisper": "whispers"}.get(t)
	if limit != null and not (d[limit] as TokenBucket).take():
		_strike(c)
		res = {"ok": false, "code": "rate_limited", "msg": "Too many %s; wait a moment." % {"roll": "rolls", "attack": "attacks",
			"ping": "pings", "whisper": "messages"}[t]}
	# A request can always be taken back, and a photo always withdrawn (the consent screen promises it).
	elif paused and not t in ["cancel", "portrait_answer"]:
		res = PlayerActions.refuse("paused")
	elif bool(seat.get("locked", false)) and t in ["ping", "upload", "portrait"]:
		res = PlayerActions.refuse("locked")
	else:
		desk.rng = rng
		match t:
			"move":
				res = _move(seat, msg)
			"roll":
				res = desk.roll(seat, msg)
			"attack":
				res = desk.attack(seat, msg)
			"ping":
				res = desk.ping(seat, msg)
			"whisper":
				res = desk.whisper(seat, msg)
			"upload":
				res = portraits.upload(seat, msg)
			"portrait":
				res = portraits.request(seat, msg)
			"portrait_answer":
				res = portraits.answer(seat, msg)
			"levelup_plan":
				res = desk.spells.levelup_plan(seat, msg)
			_:
				res = desk.handle(seat, msg)
	_forget_record(str(seat["id"]))
	var text := _ack(c, n, res)
	if n >= 0:
		book["max"] = n
		var acks: Dictionary = book["acks"]
		# A plan is big and asked again at once: a resend gets "duplicate" and asks anew.
		if t == "levelup_plan":
			text = JSON.stringify({"t": "ack", "re": n, "ok": false, "code": "duplicate", "msg": "Already handled."})
		acks[n] = text
		if acks.size() > ACKS_KEPT:
			acks.erase(acks.keys().min())


func _move(seat: Dictionary, msg: Dictionary) -> Dictionary:
	var r := PlayerActions.move(enc, _creature_id(seat), msg, move_own_turn, bool(seat.get("locked", false)))
	if not r["ok"]:
		return r
	var c := enc.get_creature(str(r["id"]))
	var turns: TurnEconomy = desk.session.get("turns") if desk.session != null else null
	if c != null and turns != null and turns.encounter == enc:
		var why := turns.move_refusal(c.id, r["cell"])
		if why != "":
			var no := PlayerActions.refuse("too_far")
			no["msg"] = why
			return no
	if c != null and c.position != r["cell"]:
		enc.move_creature(c.id, r["cell"], &"player")
		if push_request.is_valid():
			push_request.call()
	return {"ok": true}


## The "me" of one seat; sent to its sockets (or only [param to]) when it changed or [param force].
func _send_me(seat_id: String, force: bool, to: PlayerHttpServer.Conn = null) -> void:
	var seat := seats.get_seat(seat_id)
	if seat.is_empty():
		return
	var cid := str(seat["character_id"])
	var creature := sync.creature_for(cid) if sync != null and enc != null else null
	var rec := sync.record(cid) if creature != null else _stored_record(cid)
	var sheet := _sheet_of(cid, rec)
	var summons := PackedStringArray()
	if creature != null:
		summons = PlayerActions.owned_ids(enc, creature.id).slice(1)
	var body := PlayerProjection.me(enc, creature, rec, sheet, summons)
	if rec.is_empty() and creature == null:
		(body["character"] as Dictionary)["name"] = _seat_name(seat)
	body["locked"] = bool(seat.get("locked", false)) or paused
	body["move"] = "own_turn" if move_own_turn else "free"
	var turns: TurnEconomy = desk.session.get("turns") if desk.session != null else null
	if creature != null and turns != null and turns.encounter == enc and turns.in_combat():
		var st := turns.state_of(creature.id)
		body["turn"] = {"action": st["action"], "bonus": st["bonus"], "reaction": st["reaction"], "attacks": st["attacks"],
			"per_action": st["per_action"], "left": turns.movement_left(creature.id), "speed": st["speed"]}
	body["policy"] = _policy(seat)
	body["pending"] = desk.pending_for(seat_id)
	body["requests"] = desk.requests_for(seat_id)
	body["death_save"] = desk.death_save_state(seat)
	body["portrait"] = portraits.status_for(seat_id)
	body["diagonal"] = "5" if desk.session != null and int(desk.session.call("get_diagonal_rule")) \
		== TabletopPathfinder.DiagonalRule.FIVE_FEET else "5-10-5"
	var own: Array = handouts_source.call(seat_id) if handouts_source.is_valid() else []
	if not own.is_empty():
		body["handouts"] = own
	var text := JSON.stringify(body)
	var prev: Dictionary = _me.get(seat_id, {})
	var changed: bool = prev.get("body", "") != text
	if not changed and not force:
		return
	var rev := int(prev.get("rev", 0)) + (1 if changed else 0)
	if changed and not prev.is_empty() and prev.get("creature") == body["creature_id"]:
		_note_changes(seat_id, prev.get("character", {}), body["character"])
	var msg := "{\"t\":\"me\",\"rev\":%d,%s" % [rev, text.substr(1)]
	_me[seat_id] = {"rev": rev, "body": text, "creature": body["creature_id"], "character": body["character"]}
	if changed or to == null:
		server.send_many(seat_conns(seat_id), msg)
	else:
		server.send_text(to, msg)


## The phone hears what changed its character on the table: damage, healing, temporary HP, conditions.
func _note_changes(seat_id: String, before: Dictionary, after: Dictionary) -> void:
	if before.is_empty():
		return
	var hp0 := int(before.get("hp", 0))
	var hp1 := int(after.get("hp", 0))
	var mx := int(after.get("hp_max", 0))
	if hp1 < hp0:
		_event("notice", {"text": "You lose %d HP (%d/%d)." % [hp0 - hp1, hp1, mx], "level": "bad"}, seat_id)
	elif hp1 > hp0:
		_event("notice", {"text": "You regain %d HP (%d/%d)." % [hp1 - hp0, hp1, mx], "level": "good"}, seat_id)
	if int(after.get("hp_temp", 0)) != int(before.get("hp_temp", 0)):
		_event("notice", {"text": "Temporary HP: %d." % int(after.get("hp_temp", 0)), "level": "info"}, seat_id)
	var was: Array = before.get("conditions", [])
	var now: Array = after.get("conditions", [])
	for cond: Variant in now:
		if not cond in was:
			_event("notice", {"text": "You are now %s." % str(cond), "level": "bad", "condition": str(cond)}, seat_id)
	for cond: Variant in was:
		if not cond in now:
			_event("notice", {"text": "You are no longer %s." % str(cond), "level": "good", "condition": str(cond)}, seat_id)


## A turn event when the visible turn or round changed (or a fight started or ended).
func _note_turn(snap: Dictionary) -> void:
	var sig := "%s|%s|%s" % [snap.get("combat_started"), snap.get("round_number"), snap.get("active_creature_id")]
	if sig == _turn_sig:
		return
	var first := _turn_sig == ""
	_turn_sig = sig
	if first and not bool(snap.get("combat_started", false)):
		return
	var active: Variant = null
	var aid: Variant = snap.get("active_creature_id")
	for c: Dictionary in snap.get("creatures", []):
		if aid != null and c.get("id") == aid:
			active = {"id": c["id"], "name": c["name"]}
	_event("turn", {"combat": bool(snap.get("combat_started", false)), "round": int(snap.get("round_number", 0)),
		"active": active}, "")


## Kept for replay; sent at once to its audience ("" = every player and TV, else one seat), never to the device
## [param skip_did] (the one the event is about).
func _event(kind: String, payload: Dictionary, audience: String, skip_did: String = "", keep: bool = true) -> void:
	_seq += 1
	var ev := payload.duplicate()
	ev["t"] = "event"
	ev["seq"] = _seq
	ev["kind"] = kind
	var text := JSON.stringify(ev)
	if keep:
		_events.append({"seq": _seq, "aud": audience, "skip_did": skip_did, "text": text})
		if _events.size() > EVENT_RING:
			_events = _events.slice(_events.size() - EVENT_RING)
	var to: Array[PlayerHttpServer.Conn] = []
	for o in (conns() if audience == "" else seat_conns(audience)):
		if skip_did == "" or _data(o).get("did") != skip_did:
			to.append(o)
	server.send_many(to, text)


func _replay(c: PlayerHttpServer.Conn, last: int) -> void:
	var d := _data(c)
	var sid := str(d.get("seat", ""))
	for e in _events:
		if int(e["seq"]) > last and (e["aud"] == "" or e["aud"] == sid) and (e["skip_did"] == "" or e["skip_did"] != d.get("did")):
			server.send_text(c, e["text"])


func _refresh_state() -> void:
	if snapshot_source.is_valid():
		var s: Dictionary = snapshot_source.call()
		push_state(s.get("snap", {}), str(s.get("map_key", "")), s.get("handouts", []))


func _policy(seat: Dictionary) -> Dictionary:
	var out := {"move": "own_turn" if move_own_turn else "free", "roll_vis": Array(PlayerActions.ROLL_VIS),
		"manual_dice": true, "locked": bool(seat.get("locked", false)) or paused, "portraits": portraits.problem() == ""}
	if not seat.is_empty():
		out.merge(PlayerPolicy.of(seat))
	return out


func _ack(c: PlayerHttpServer.Conn, n: int, res: Dictionary) -> String:
	var a := {"t": "ack", "re": null, "ok": bool(res.get("ok", false))}
	if n >= 0:
		a["re"] = n
	if str(res.get("code", "")) != "":
		a["code"] = res["code"]
		a["msg"] = str(res.get("msg", ""))
	for k: String in ["pid", "current", "current_rev", "plan", "hit", "crit", "text", "waiting"]:
		if res.has(k):
			a[k] = res[k]
	var text := JSON.stringify(a)
	server.send_text(c, text)
	return text


func _bye(c: PlayerHttpServer.Conn, code: int, reason: String) -> void:
	server.send_text(c, JSON.stringify({"t": "bye", "code": code, "reason": reason}))
	server.close_ws(c, code, reason)


## A refused hello: counted per address; too many in a minute block it for a minute.
func _fail(c: PlayerHttpServer.Conn, code: int, reason: String) -> void:
	var ip := c.host
	var now := Time.get_ticks_msec()
	var list: Array = (_fails.get(ip, []) as Array).filter(func(t: int) -> bool: return now - t < FAILED_WINDOW_MS)
	list.append(now)
	_fails[ip] = list
	if list.size() >= FAILED_HELLOS:
		_fails.erase(ip)
		_blocked[ip] = now + BLOCK_MS
		_tell_dm("Too many failed connection attempts from %s; refused for a minute" % ip, &"warning")
		for o in server.ws_clients(PATH):
			if o != c and o.host == ip and str(_data(o).get("role", "")) == "":
				_bye(o, CLOSE_TOO_MANY, "too many failed attempts; try again in a minute")
		code = CLOSE_TOO_MANY
	_bye(c, code, reason)


## A message over the rate limit; persistent abuse closes the socket with 1008.
func _strike(c: PlayerHttpServer.Conn) -> void:
	var d := _data(c)
	var now := Time.get_ticks_msec()
	d["strikes"] = maxf(0.0, float(d["strikes"]) - (now - int(d["strike_ms"])) / 1000.0) + 1.0
	d["strike_ms"] = now
	d["rejected"] = int(d["rejected"]) + 1
	if float(d["strikes"]) >= STRIKES_TO_CLOSE:
		_bye(c, CLOSE_ABUSE, "too many messages")


func _tell_dm(text: String, kind: StringName) -> void:
	_note_dm({"text": text, "kind": kind, "type": "device"})


## A message for the DM: kept for the Requests tab (unless entry.list is false) and toasted (unless entry.toast is false).
func _note_dm(entry: Dictionary) -> void:
	var e := entry.duplicate()
	e["time"] = Time.get_unix_time_from_system()
	e["kind"] = str(e.get("kind", "info"))
	if e.get("list", true):
		e.erase("list")
		_dm_messages.append(e)
		if _dm_messages.size() > DM_MESSAGES_KEPT:
			_dm_messages = _dm_messages.slice(_dm_messages.size() - DM_MESSAGES_KEPT)
		dm_message.emit(e)
	if e.get("toast", true):
		notice.emit(str(e["text"]), StringName(e["kind"]))


func _on_out(kind: String, payload: Dictionary, audience: String, keep: bool) -> void:
	_event(kind, payload, audience, "", keep)


func _book(seat_id: String, inst: String) -> Dictionary:
	var books: Dictionary = _acks.get(seat_id, {})
	_acks[seat_id] = books
	var now := Time.get_ticks_msec()
	if not books.has(inst):
		if books.size() >= INSTS_KEPT:
			var oldest := ""
			for k: String in books:
				if oldest == "" or int(books[k]["used"]) < int(books[oldest]["used"]):
					oldest = k
			books.erase(oldest)
		books[inst] = {"max": -1, "acks": {}, "used": now}
	books[inst]["used"] = now
	return books[inst]


func _creature_id(seat: Dictionary) -> String:
	if sync == null or enc == null:
		return ""
	return sync.creature_of(str(seat["character_id"]))


func _seat_name(seat: Dictionary) -> String:
	var cid := str(seat.get("character_id", ""))
	if sync != null:
		var c := sync.creature_for(cid) if enc != null else null
		if c != null:
			return c.name
		var rec := sync.record(cid)
		if not rec.is_empty() and Coerce.to_str(rec.get("name"), "") != "":
			return str(rec["name"])
	return str(seat.get("name", "")) if str(seat.get("name", "")) != "" else "Player"


## On the map: the record as the next write would store it (live HP and Exhaustion); away from it: the file.
func _live_record(cid: String, creature: CreatureState) -> Dictionary:
	if creature != null and sync != null:
		return sync.live_record(cid)
	return _stored_record(cid)


## A character away from the open map, re-read when its file changed (checked every few seconds; the time and the size,
## as a write within the same second keeps the time).
func _stored_record(cid: String) -> Dictionary:
	var now := Time.get_ticks_msec()
	var entry: Dictionary = _records.get(cid, {})
	if not entry.is_empty() and now - int(entry["checked"]) < RECORD_CHECK_MS:
		return entry["rec"]
	var path := CharacterStore.path_for(cid)
	var stamp := 0
	if CharacterRecord.is_valid_id(cid) and FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		stamp = FileAccess.get_modified_time(path) * 100000000 + (f.get_length() if f != null else 0)
	if entry.is_empty() or int(entry["stamp"]) != stamp:
		var r := CharacterStore.load_record(cid)
		entry = {"rec": r["data"] if r["ok"] else {}, "stamp": stamp}
	entry["checked"] = now
	_records[cid] = entry
	return entry["rec"]


func _sheet_of(cid: String, rec: Dictionary) -> Dictionary:
	if rec.is_empty():
		return {}
	var key := "%s|%s|%s|%s" % [rec.get("rev"), rec.get("ruleset"), JSON.stringify(rec.get("state", {})).hash(),
		PlayerProjection.portrait_url(rec)]
	var cached: Dictionary = _sheets.get(cid, {})
	if cached.get("key") != key:
		cached = {"key": key, "sheet": PlayerProjection.sheet(rec)}
		_sheets[cid] = cached
	return cached["sheet"]


## The seat's character changed through the desk (a cast, a level-up away from the map): read it again.
func _forget_record(seat_id: String) -> void:
	_records.erase(str(seats.get_seat(seat_id).get("character_id", "")))


## A short device name from the hello or the browser ("iPhone", "Android", ...).
func _device_name(c: PlayerHttpServer.Conn) -> String:
	var dev := str(_data(c).get("dev", ""))
	if dev != "":
		return dev
	var ua := c.user_agent
	for k: String in ["iPhone", "iPad", "Android", "Windows", "Macintosh", "Linux", "CrOS"]:
		if ua.contains(k):
			return {"Macintosh": "Mac", "CrOS": "Chromebook"}.get(k, k)
	return "browser"


static func _data(c: PlayerHttpServer.Conn) -> Dictionary:
	var d: Variant = c.data.get("v2")
	return d if typeof(d) == TYPE_DICTIONARY else {}


## An action's "n" (a non-negative integer), -1 when it has none.
static func _n_of(msg: Variant) -> int:
	if typeof(msg) != TYPE_DICTIONARY:
		return -1
	var v: Variant = (msg as Dictionary).get("n")
	if typeof(v) == TYPE_INT and int(v) >= 0:
		return int(v)
	if typeof(v) == TYPE_FLOAT and is_finite(float(v)) and float(v) >= 0.0 and float(v) < 1e12 and float(v) == floorf(float(v)):
		return int(v)
	return -1


## Up to 32 hex digits, else "".
static func _hex_id(v: Variant) -> String:
	var s := _text(v).to_lower()
	if s.length() < 8 or s.length() > 32 or not s.is_valid_hex_number():
		return ""
	return s


## A client's string field, "" for anything else (never stringified: nested arrays would flood the log).
static func _text(v: Variant) -> String:
	return v if typeof(v) == TYPE_STRING else ""
