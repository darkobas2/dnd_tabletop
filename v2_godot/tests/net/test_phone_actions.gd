extends "res://tests/lib/assertions.gd"

## Phone actions over raw sockets (ROADMAP §6.4/§6.5): HP requests waiting for the DM's tap (approve, deny,
## cancel, a stale absolute value), temp HP, conditions, slots, Hit Point Dice, resources and notes applied at once and
## undone by the DM (only while nobody changed them since), a condition the DM set ending only with the DM's tap, Undo
## bringing back the spell a change ended, texts refused (never cut) over the limit, per-seat policies, End turn / Ready
## / Delay, initiative and death saves (own turn, once, a natural 20 under the HP policy), the DM's roll requests (DC,
## blind), pings, whispers, the lobby claim (dropped when the seat's own phone joins), pausing every phone, duplicates,
## expiry; every player change logged with data.source = player:<seat>.
## Run: godot --headless --path . -s res://tests/net/test_phone_actions.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18950

var S: Node
var PV: Node
var base := ""
var notices: Array = []
var rows: Array[Dictionary] = []
var _did := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	_setup()
	await _test_app_files()
	await _test_welcome()
	await _test_hp_requests()
	await _test_direct_and_undo()
	await _test_dm_conditions()
	await _test_concentration_undo()
	await _test_policies()
	await _test_resources_and_notes()
	await _test_turns()
	await _test_initiative_and_death()
	await _test_roll_requests()
	await _test_pings_and_whispers()
	await _test_lobby()
	await _test_pause_and_expiry()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _setup() -> void:
	base = Fixture.build(self, "actions", false)
	var lib := base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	S.encounter.end_combat()
	check(PV.start(PORT) == OK, "the player view runs")
	PV.notice.connect(func(text: String, kind: StringName) -> void: notices.append([text, kind]))
	for r: Dictionary in PV.get_seat_rows():
		if not r.get("missing", false):
			rows.append(r)
	check(rows.size() == 5, "a seat per character")


func _seat(i: int) -> String:
	return str(rows[i]["id"])


func _creature(i: int) -> CreatureState:
	return S.characters.creature_for(str(rows[i]["character_id"]))


func _cid(i: int) -> String:
	return str(rows[i]["character_id"])


func _player(i: int) -> RefCounted:
	_did += 1
	var c := V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": str(PV.seats.get_seat(_seat(i))["token"]), "inst": "%016x" % (0x5000 + _did),
		"did": "%016x" % (0x6000 + _did), "dev": "test phone"})
	await c.wait_type("me")
	return c


func _close_all(list: Array) -> void:
	for c: RefCounted in list:
		c.close()
	var t0 := Time.get_ticks_msec()
	while PV.hub.conns().size() > 0 and Time.get_ticks_msec() - t0 < 3000:
		await process_frame


## The last "me" received from [param from] on.
func _me(c: RefCounted, from: int = 0) -> Dictionary:
	var list: Array = c.of_type("me", from)
	return list[-1] if not list.is_empty() else {}


func _event(c: RefCounted, kind: String, from: int, timeout_ms: int = 3000) -> Dictionary:
	return await c.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == kind, from, timeout_ms)


func _last_log() -> Dictionary:
	return S.encounter.log.get_entries()[-1]


func _fetch(path: String) -> Dictionary:
	var p := TcpProbe.new(self)
	await p.connect_to(PV.get_port())
	var r: Dictionary = await p.request("GET", path, {"Host": "127.0.0.1:%d" % PV.get_port()})
	p.close()
	return r


func _test_app_files() -> void:
	section("the app's files")
	var page := ((await _fetch("/play"))["body"] as PackedByteArray).get_string_from_utf8()
	var all := ""
	for f in ["board.js", "app.js", "sheet.js", "actions.js", "photo.js"]:
		check(page.contains("/app/%s?v=" % f), "/play loads %s" % f)
		var r: Dictionary = await _fetch("/app/" + f)
		check(r.get("status") == 200 and str(r["headers"]["content-type"]).begins_with("application/javascript")
			and str(r["headers"]["cache-control"]).contains("immutable") and r["body"] == FileAccess.get_file_as_bytes("res://web/play/" + f),
			"/app/%s: the file, cached for good" % f)
		all += (r["body"] as PackedByteArray).get_string_from_utf8()
	check(page.find("/app/app.js") < page.find("/app/sheet.js") and page.find("/app/sheet.js") < page.find("/app/photo.js"), "...in order")
	for sink in ["innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "createContextualFragment", "DOMParser", "srcdoc", "eval(", "new Function"]:
		check(not all.contains(sink), "no %s in any of the app's scripts (text is set with textContent)" % sink)
	var c: Variant = JSON.parse_string(((await _fetch("/app/consent.json"))["body"] as PackedByteArray).get_string_from_utf8())
	check(c is Dictionary and int(c["version"]) == PortraitConsent.TEXT_VERSION and c["text"]["en"]["title"] == PortraitConsent.TEXT["en"]["title"]
		and (c["text"]["sl"]["points"] as Array).size() == 5 and str(c["adult"]["sl"]) != "", "/app/consent.json: the consent texts (English, Slovenian) and the 18+ line")
	check((await _fetch("/app/consent")).get("status") == 404 and (await _fetch("/portrait/draft/0123456789abcdef/x.png")).get("status") == 404,
		"no other path; no draft without a photo")


func _test_welcome() -> void:
	section("welcome and me")
	var a := await _player(0)
	var w: Dictionary = a.got[0]
	check(w["features"] == Array(PlayerHub.FEATURES) and (w["features"] as Array).has("edit") and (w["features"] as Array).has("whisper"),
		"the welcome lists the phone actions: %s" % str(w["features"]))
	var p: Dictionary = w["policy"]
	check(p["hp"] == "approve" and p["temp_hp"] == "apply" and p["conditions"] == "apply" and p["resources"] == "apply"
		and p["notes"] == "apply" and p["turn"] == "apply", "default policy (D21): damage and healing need the DM, the rest applies")
	var me := _me(a)
	check(me["policy"]["hp"] == "approve" and me["pending"] == [] and me["requests"] == [] and me["portrait"] == null,
		"me carries the policy, no requests and no photo")
	check(me["policy"]["portraits"] == false, "phone photos are off until the DM switches them on")
	await _close_all([a])


func _test_hp_requests() -> void:
	section("HP requests wait for the DM (D21)")
	var a := await _player(0)
	var b := await _player(1)
	var enc: EncounterState = S.encounter
	var pc := _creature(0)
	var hp0 := pc.hp
	notices.clear()
	var mark: int = a.got.size()
	var n: int = a.act({"t": "hp", "op": "damage", "amount": 7})
	var ack: Dictionary = await a.wait_ack(n, mark)
	check(ack.get("ok") == true and str(ack.get("pid", "")).begins_with("p_") and pc.hp == hp0, "damage from the phone: acked with a pid, HP unchanged (%s)" % str(ack))
	var me: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and not (m["pending"] as Array).is_empty(), mark)
	check(not me.is_empty() and me["pending"][0]["what"] == "7 damage" and me["pending"][0]["pid"] == ack["pid"], "me.pending lists it")
	var waiting: Array = PV.requests.waiting()
	check(waiting.size() == 1 and waiting[0]["kind"] == "proposal" and str(waiting[0]["text"]).ends_with("7 damage"), "the DM sees it waiting: %s" % str(waiting))
	check(notices.any(func(x: Array) -> bool: return str(x[0]).contains("asks: 7 damage")), "...and a toast")
	check(PV.requests.messages().filter(func(e: Dictionary) -> bool: return str(e.get("type", "")) == "ask").is_empty(),
		"...but no message-list entry (the waiting list holds it)")
	var n_log := enc.log.size()
	var r: Dictionary = PV.requests.approve(str(ack["pid"]))
	check(r["ok"] and pc.hp == hp0 - 7, "one tap: approved and applied (%d/%d)" % [pc.hp, pc.hp_max])
	var line: Dictionary = enc.log.get_entries()[n_log]
	check(str(line["text"]).begins_with("%s takes 7 damage" % pc.name) and line["data"].get("source") == "player:" + _seat(0),
		"the log line is the table's own, with source player:<seat>: %s" % str(line))
	var ev: Dictionary = await _event(a, "proposal", mark)
	check(ev.get("status") == "approved" and str(ev.get("text", "")).contains("7 damage"), "the phone hears it was approved")
	var note: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and str(m.get("text", "")).begins_with("You lose 7 HP"), mark)
	check(not note.is_empty(), "...and the usual \"You lose 7 HP\" notice")
	check(PV.requests.waiting().is_empty() and PV.requests.changes(_seat(0)).size() == 1 and PV.requests.changes(_seat(0))[0]["approved"],
		"the change is in the seat's undo list (approved)")
	mark = a.got.size()
	n = a.act({"t": "hp", "op": "heal", "amount": 3})
	ack = await a.wait_ack(n, mark)
	r = PV.requests.deny(str(ack["pid"]))
	ev = await _event(a, "proposal", mark)
	check(r["ok"] and pc.hp == hp0 - 7 and ev.get("status") == "denied", "deny: nothing changes, the phone is told")
	n = a.act({"t": "hp", "op": "heal", "amount": 2})
	ack = await a.wait_ack(n, mark)
	mark = a.got.size()
	n = a.act({"t": "cancel", "pid": ack["pid"]})
	check((await a.wait_ack(n, mark)).get("ok") == true and PV.requests.waiting().is_empty(), "the player cancels a waiting request")
	n = b.act({"t": "cancel", "pid": "p_1"})
	check((await b.wait_ack(n)).get("code") == "not_waiting", "another seat's request cannot be cancelled")
	n = a.act({"t": "hp", "op": "set", "amount": 3, "base": pc.hp + 4})
	ack = await a.wait_ack(n)
	check(ack.get("code") == "stale" and ack.get("current") == float(pc.hp), "an absolute HP with a stale base: refused with the current value")
	for bad: Dictionary in [{"op": "damage", "amount": 0}, {"op": "damage", "amount": 1000}, {"op": "damage", "amount": "7"},
			{"op": "poison", "amount": 3}, {"op": "heal"}]:
		var m := bad.duplicate()
		m["t"] = "hp"
		n = a.act(m)
		var code := str((await a.wait_ack(n)).get("code", ""))
		check(code in ["bad_amount", "bad_request"], "%s -> %s" % [JSON.stringify(bad), code])
	for i in 5:
		a.act({"t": "hp", "op": "damage", "amount": 1})
	n = a.act({"t": "hp", "op": "damage", "amount": 1})
	check((await a.wait_ack(n)).get("code") == "too_many" and PV.requests.waiting().size() == 5, "at most 5 requests wait per seat")
	for w2 in PV.requests.waiting():
		PV.requests.deny(str(w2["id"]))
	# The same (inst, n) again after a reconnect: the first answer, never a second request.
	var inst := "00000000000000e1"
	var c := V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": str(PV.seats.get_seat(_seat(2))["token"]), "inst": inst, "did": "00000000000000e2"})
	await c.wait_type("me")
	c.act({"t": "hp", "op": "damage", "amount": 2}, 70)
	var first: Dictionary = await c.wait_ack(70)
	c.close()
	await _frames(4)
	c = V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": str(PV.seats.get_seat(_seat(2))["token"]), "inst": inst, "did": "00000000000000e2"})
	await c.wait_type("me")
	var mk: int = c.got.size()
	c.act({"t": "hp", "op": "damage", "amount": 2}, 70)
	check((await c.wait_ack(70, mk)) == first and PV.requests.waiting().size() == 1, "a resent request is not queued twice")
	PV.requests.deny(str(first["pid"]))
	enc.heal(pc.id, 7)
	await _close_all([a, b, c])


func _test_direct_and_undo() -> void:
	section("temp HP and conditions apply at once; the DM can undo")
	var a := await _player(0)
	var enc: EncounterState = S.encounter
	var pc := _creature(0)
	var mark: int = a.got.size()
	var n: int = a.act({"t": "hp", "op": "temp", "amount": 5, "base": pc.hp_temp})
	var ack: Dictionary = await a.wait_ack(n, mark)
	check(ack.get("ok") == true and not ack.has("pid") and pc.hp_temp == 5, "temp HP applies at once")
	check(_last_log()["data"].get("source") == "player:" + _seat(0) and str(_last_log()["text"]).contains("temp HP set to 5"), "...logged with the seat as source")
	var ch: Array = PV.requests.changes(_seat(0))
	check(ch[0]["what"] == "temporary HP 5" and ch[0]["status"] == "applied", "the DM's undo list: %s" % str(ch[0]))
	n = a.act({"t": "hp", "op": "temp", "amount": 8, "base": 0})
	ack = await a.wait_ack(n)
	check(ack.get("code") == "stale" and ack.get("current") == 5.0, "temp HP with a stale base: refused, the current value sent back")
	var r: Dictionary = PV.requests.undo(str(ch[0]["uid"]))
	var ev: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and str(m.get("text", "")).begins_with("The DM undid"), mark)
	check(r["ok"] and pc.hp_temp == 0 and not ev.is_empty(), "Undo puts the temp HP back, and the phone hears of it")
	check(str(_last_log()["text"]).begins_with("Undone: %s temporary HP 5" % pc.name), "...logged: %s" % _last_log()["text"])
	check(not PV.requests.undo(str(ch[0]["uid"]))["ok"], "an undone change cannot be undone twice")
	n = a.act({"t": "hp", "op": "temp", "amount": 6, "base": 0})
	await a.wait_ack(n)
	mark = a.got.size()
	S.history.undo()
	ev = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and str(m.get("text", "")).begins_with("The DM undid"), mark)
	check(pc.hp_temp == 0 and PV.requests.changes(_seat(0))[0]["status"] == "undone" and not ev.is_empty(),
		"the table's undo takes a phone's change back too: its list and the phone say so")
	S.history.redo()
	check(pc.hp_temp == 6 and PV.requests.changes(_seat(0))[0]["status"] == "applied", "...and redo")
	S.history.undo()
	mark = a.got.size()
	n = a.act({"t": "condition", "name": "Prone", "on": true})
	check((await a.wait_ack(n, mark)).get("ok") == true and pc.has_condition("Prone"), "a condition applies at once")
	var uid := str(PV.requests.changes(_seat(0))[0]["uid"])
	enc.set_condition(pc.id, "Poisoned", true)
	r = PV.requests.undo(uid)
	check(not r["ok"] and str(r["msg"]).contains("changed since") and pc.has_condition("Prone"), "the table changed since: nothing is undone (%s)" % r["msg"])
	enc.set_condition(pc.id, "Poisoned", false)
	r = PV.requests.undo(uid)
	check(r["ok"] and not pc.has_condition("Prone"), "...back as it was: undone")
	for spec: Array in [["Dead", "dm_only"], ["Unconscious", "dm_only"], ["Exhaustion", "dm_only"], ["Sleepy", "bad_request"]]:
		n = a.act({"t": "condition", "name": spec[0], "on": true})
		check((await a.wait_ack(n)).get("code") == spec[1], "%s -> %s" % spec)
	n = a.act({"t": "condition", "name": "Prone", "on": false})
	check((await a.wait_ack(n)).get("ok") == true and PV.requests.changes(_seat(0))[0]["what"] != "no longer Prone", "a condition already off: nothing to change or undo")
	await _close_all([a])


func _test_dm_conditions() -> void:
	section("a condition the DM set: ending it waits for the DM")
	var a := await _player(0)
	var enc: EncounterState = S.encounter
	var pc := _creature(0)
	for cond: String in ["Paralyzed", "Restrained", "Charmed", "Grappled"]:
		enc.set_condition(pc.id, cond, true)
		var n: int = a.act({"t": "condition", "name": cond, "on": false})
		var ack: Dictionary = await a.wait_ack(n)
		check(ack.get("ok") == true and str(ack.get("pid", "")) != "" and pc.has_condition(cond),
			"the DM set %s; the phone's \"no longer %s\" waits for the DM" % [cond, cond])
		if cond == "Paralyzed":
			var w: Array = PV.requests.waiting()
			check(w.size() == 1 and str(w[0]["text"]).ends_with("no longer Paralyzed"), "the DM sees it: %s" % str(w))
			PV.requests.approve(str(ack["pid"]))
			check(not pc.has_condition("Paralyzed"), "...and one tap ends it")
		else:
			PV.requests.deny(str(ack["pid"]))
			check(pc.has_condition(cond), "declined: still %s" % cond)
			enc.set_condition(pc.id, cond, false)
	var n2: int = a.act({"t": "condition", "name": "Prone", "on": true})
	await a.wait_ack(n2)
	n2 = a.act({"t": "condition", "name": "Prone", "on": false})
	var ack2: Dictionary = await a.wait_ack(n2)
	check(ack2.get("ok") == true and not ack2.has("pid") and not pc.has_condition("Prone"), "a condition the phone set: it ends it itself")
	n2 = a.act({"t": "condition", "name": "Prone", "on": true})
	await a.wait_ack(n2)
	enc.set_condition(pc.id, "Prone", false)
	enc.set_condition(pc.id, "Prone", true)
	n2 = a.act({"t": "condition", "name": "Prone", "on": false})
	ack2 = await a.wait_ack(n2)
	check(ack2.has("pid") and pc.has_condition("Prone"), "the DM ended it and set it again: now it is the DM's")
	PV.requests.deny(str(ack2["pid"]))
	enc.set_condition(pc.id, "Concentrating", true)
	n2 = a.act({"t": "condition", "name": "Concentrating", "on": false})
	ack2 = await a.wait_ack(n2)
	check(ack2.get("ok") == true and not ack2.has("pid") and not pc.has_condition("Concentrating"), "Concentration the player ends at will")
	PV.requests.set_seat_policy(_seat(0), "conditions_dm", "apply")
	n2 = a.act({"t": "condition", "name": "Prone", "on": false})
	check((await a.wait_ack(n2)).get("ok") == true and not pc.has_condition("Prone"), "\"End conditions you set\" on apply: at once (the DM can undo)")
	enc.set_condition(pc.id, "Prone", true)
	PV.requests.set_seat_policy(_seat(0), "conditions_dm", "off")
	n2 = a.act({"t": "condition", "name": "Prone", "on": false})
	check((await a.wait_ack(n2)).get("code") == "not_allowed" and pc.has_condition("Prone"), "...on off: refused")
	PV.requests.set_seat_policy(_seat(0), "conditions_dm", "apply")
	PV.requests.set_seat_policy(_seat(0), "conditions", "off")
	n2 = a.act({"t": "condition", "name": "Prone", "on": false})
	check((await a.wait_ack(n2)).get("code") == "not_allowed" and pc.has_condition("Prone"), "conditions off for the phone: none ends, whatever the other choice")
	PV.requests.set_seat_policy(_seat(0), "conditions_dm", "")
	PV.requests.set_seat_policy(_seat(0), "conditions", "")
	enc.set_condition(pc.id, "Prone", false)
	check(PV.requests.waiting().is_empty(), "nothing left waiting")
	await _close_all([a])


func _test_concentration_undo() -> void:
	section("Undo brings back the spell a phone's change ended")
	var a := await _player(0)
	var enc: EncounterState = S.encounter
	var pc := _creature(0)
	var cid := _cid(0)
	var how_msg := {"Concentrating off": {"t": "condition", "name": "Concentrating", "on": false},
		"Incapacitated on": {"t": "condition", "name": "Incapacitated", "on": true}, "damage to 0 HP": {"t": "hp", "op": "damage"}}
	for how: String in how_msg:
		var r: Dictionary = S.spells.cast({"character_id": cid, "spell": "spirit-guardians", "option": {"kind": "free", "level": 3}})
		var e: MapEffect = r.get("effect")
		check(r.get("ok", false) and e != null and enc.get_effect(e.id) != null and pc.has_condition("Concentrating")
			and not SpellTracker.concentration_of(S.characters.record(cid)).is_empty(), "[%s] setup: Spirit Guardians around %s" % [how, pc.name])
		var msg: Dictionary = (how_msg[how] as Dictionary).duplicate()
		if how == "damage to 0 HP":
			msg["amount"] = pc.hp + pc.hp_temp
		var hp0 := pc.hp
		var n: int = a.act(msg)
		var ack: Dictionary = await a.wait_ack(n)
		if ack.has("pid"):
			PV.requests.approve(str(ack["pid"]))
		check(enc.get_effect(e.id) == null and not pc.has_condition("Concentrating") and SpellTracker.concentration_of(S.characters.record(cid)).is_empty(),
			"[%s] the spell ended: its area is gone" % how)
		var u: Dictionary = PV.requests.undo(str(PV.requests.changes(_seat(0))[0]["uid"]))
		var back := enc.get_effect(e.id)
		check(u["ok"] and str(u["msg"]).ends_with("Spirit Guardians is back") and back != null and pc.has_condition("Concentrating")
			and pc.hp == hp0 and str(SpellTracker.concentration_of(S.characters.record(cid)).get("spell", "")) == "spirit-guardians",
			"[%s] Undo: the condition, the area and the character's concentration are back (%s)" % [how, u["msg"]])
		check(back != null and back.shape == MapEffect.EMANATION and back.anchor_id == pc.id and str(_last_log()["text"]).ends_with("Spirit Guardians is back"),
			"[%s] ...the same emanation around the caster; the log says so" % how)
		S.spells.end_concentration(pc.id)
		enc.set_condition(pc.id, "Incapacitated", false)
	S.spells.cast({"character_id": cid, "spell": "spirit-guardians", "option": {"kind": "free", "level": 3}})
	var k: int = a.act({"t": "condition", "name": "Concentrating", "on": false})
	await a.wait_ack(k)
	var uid := str(PV.requests.changes(_seat(0))[0]["uid"])
	var bless: Dictionary = S.spells.cast({"character_id": cid, "spell": "bless", "option": {"kind": "free", "level": 1}})
	var u2: Dictionary = PV.requests.undo(uid)
	check(bless.get("ok", false) and not u2["ok"] and str(u2["msg"]).contains("changed since")
		and str(SpellTracker.concentration_of(S.characters.record(cid)).get("spell", "")) == "bless",
		"the DM cast another spell meanwhile: nothing is undone, the new concentration stays (%s)" % u2["msg"])
	S.spells.end_concentration(pc.id)
	for x: MapEffect in enc.effects.duplicate():
		enc.remove_effect(x.id)
	await _close_all([a])


func _test_policies() -> void:
	section("per-seat policies")
	var a := await _player(0)
	var pc := _creature(0)
	var hp0 := pc.hp
	PV.requests.set_seat_policy(_seat(0), "hp", "apply")
	var me: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and m["policy"]["hp"] == "apply")
	check(not me.is_empty() and PV.seats.get_seat(_seat(0))["policy"] == {"hp": "apply"}, "the DM lets this phone apply damage itself (kept with the seat)")
	var n: int = a.act({"t": "hp", "op": "damage", "amount": 2})
	check((await a.wait_ack(n)).get("ok") == true and pc.hp == hp0 - 2 and PV.requests.waiting().is_empty(), "...damage applies at once")
	PV.requests.undo(str(PV.requests.changes(_seat(0))[0]["uid"]))
	check(pc.hp == hp0, "...and the DM undoes it")
	PV.requests.set_seat_policy(_seat(0), "hp", "off")
	n = a.act({"t": "hp", "op": "heal", "amount": 2})
	check((await a.wait_ack(n)).get("code") == "not_allowed", "off: refused")
	PV.requests.set_seat_policy(_seat(0), "conditions", "approve")
	n = a.act({"t": "condition", "name": "Blinded", "on": true})
	var ack: Dictionary = await a.wait_ack(n)
	check(ack.has("pid") and not pc.has_condition("Blinded"), "conditions set to \"ask me\": the condition waits")
	PV.requests.approve(str(ack["pid"]))
	check(pc.has_condition("Blinded"), "...until the DM approves")
	S.encounter.set_condition(pc.id, "Blinded", false)
	PV.requests.set_seat_policy(_seat(0), "hp", "")
	PV.requests.set_seat_policy(_seat(0), "conditions", "")
	check(PV.seats.get_seat(_seat(0))["policy"] == {}, "back to the defaults: nothing kept with the seat")
	PV.requests.set_seat_policy(_seat(0), "hp", "sometimes")
	check(PV.seats.get_seat(_seat(0))["policy"] == {}, "an unknown mode is ignored")
	await _close_all([a])


func _test_resources_and_notes() -> void:
	section("slots, Hit Point Dice, resources and notes")
	var cid := _cid(1)
	S.characters.edit(cid, func(r: Dictionary) -> Dictionary:
		r["classes"] = [{"id": "cleric", "subclass": ""}]
		r["level_log"] = [{"n": 1, "class": "cleric", "hp": {"method": "max"}}, {"n": 2, "class": "cleric", "hp": {"method": "fixed"}}]
		return r)
	var m := CharacterModel.new(S.characters.record(cid))
	var res := m.resources()
	check(m.total_level() == 2 and not res.is_empty(), "a level-2 Cleric with a limited feature: %s" % str(res.map(func(x: Dictionary) -> String: return x["id"])))
	var b := await _player(1)
	var n: int = b.act({"t": "resource", "key": "slot:1", "delta": -1})
	var ack: Dictionary = await b.wait_ack(n)
	var st: Dictionary = S.characters.record(cid)["state"]
	check(ack.get("ok") == true and int(st["slots_used"][0]) == 1, "a 1st-level slot is spent")
	check(str(_last_log()["text"]) == "%s uses a 1st-level spell slot (2 of 3 left)" % _creature(1).name and _last_log()["data"].get("source") == "player:" + _seat(1),
		"logged: %s" % _last_log()["text"])
	var me: Dictionary = await b.wait_for(func(x: Dictionary) -> bool: return x.get("t") == "me" and int(x["character"]["sheet"]["slots"][0]["used"]) == 1)
	check(not me.is_empty(), "the phone's sheet shows it")
	for i in 2:
		b.act({"t": "resource", "key": "slot:1", "delta": -1})
	n = b.act({"t": "resource", "key": "slot:1", "delta": -1})
	check((await b.wait_ack(n)).get("code") == "none_left", "no slot left: refused")
	n = b.act({"t": "resource", "key": "slot:1", "delta": 1})
	check((await b.wait_ack(n)).get("ok") == true and int(S.characters.record(cid)["state"]["slots_used"][0]) == 2, "one back")
	for spec: Array in [["slot:2", -1, "no_resource"], ["pact", -1, "no_resource"], ["slot:x", -1, "no_resource"], ["slot:1", 0, "bad_request"],
			["hit_die:d12", -1, "no_resource"]]:
		n = b.act({"t": "resource", "key": spec[0], "delta": spec[1]})
		check((await b.wait_ack(n)).get("code") == spec[2], "%s %+d -> %s" % spec)
	n = b.act({"t": "resource", "key": "hit_die:d8", "delta": -1})
	check((await b.wait_ack(n)).get("ok") == true and int(S.characters.record(cid)["state"]["hit_dice_used"]["d8"]) == 1, "a Hit Point Die spent")
	var rid := str(res[0]["id"])
	n = b.act({"t": "resource", "key": rid, "delta": -1})
	check((await b.wait_ack(n)).get("ok") == true and int(S.characters.record(cid)["state"]["resources_used"][rid]) == 1, "%s used once" % res[0]["name"])
	var uid := str(PV.requests.changes(_seat(1))[0]["uid"])
	check(PV.requests.undo(uid)["ok"] and int((S.characters.record(cid)["state"]["resources_used"] as Dictionary).get(rid, 0)) == 0, "the DM undoes it")
	n = b.act({"t": "sheet", "patch": {"player_notes": "Owe Bram 5 gp\nFind the map"}, "base": {"player_notes": ""}})
	check((await b.wait_ack(n)).get("ok") == true and S.characters.record(cid)["player_notes"] == "Owe Bram 5 gp\nFind the map", "notes saved from the phone")
	check(not str(_last_log()["text"]).contains("Owe Bram") and str(_last_log()["text"]).ends_with("changes notes"), "the log names the change, never the text (config.json is public)")
	n = b.act({"t": "sheet", "patch": {"player_notes": "other"}, "base": {"player_notes": ""}})
	ack = await b.wait_ack(n)
	check(ack.get("code") == "stale" and ack["current"]["player_notes"] == "Owe Bram 5 gp\nFind the map", "edited meanwhile: refused with the current text")
	n = b.act({"t": "sheet", "patch": {"notes": "DM notes"}, "base": {"notes": ""}})
	check((await b.wait_ack(n)).get("code") == "bad_request" and str(S.characters.record(cid).get("notes", "")) == "", "the DM's notes are not the phone's")
	var eq0 := str(S.characters.record(cid).get("equipment", ""))
	n = b.act({"t": "sheet", "patch": {"equipment": "rope " + "x".repeat(PlayerEdits.MAX_TEXT)}, "base": {"equipment": eq0}})
	check((await b.wait_ack(n)).get("code") == "too_long" and str(S.characters.record(cid).get("equipment", "")) == eq0,
		"equipment over %d characters: refused, nothing cut or stored" % PlayerEdits.MAX_TEXT)
	n = b.act({"t": "sheet", "patch": {"equipment": "rope\u0007 50 ft"}, "base_rev": {"equipment": PlayerEdits.text_rev(eq0)}})
	check((await b.wait_ack(n)).get("ok") == true and S.characters.record(cid)["equipment"] == "rope 50 ft",
		"saved against the revision the phone showed (base_rev); control characters dropped")
	var me2: Dictionary = await b.wait_for(func(x: Dictionary) -> bool: return x.get("t") == "me" and x["character"]["sheet"]["equipment"] == "rope 50 ft")
	check(not me2.is_empty() and me2["character"]["sheet"]["text_rev"]["equipment"] == PlayerEdits.text_rev("rope 50 ft")
		and me2["character"]["sheet"]["too_long"] == [], "the phone's sheet carries each text's revision")
	n = b.act({"t": "sheet", "patch": {"equipment": "a lantern"}, "base_rev": {"equipment": PlayerEdits.text_rev(eq0)}})
	ack = await b.wait_ack(n)
	check(ack.get("code") == "stale" and ack["current"]["equipment"] == "rope 50 ft" and ack["current_rev"]["equipment"] == PlayerEdits.text_rev("rope 50 ft"),
		"an old revision: refused with the current text and its revision")
	n = b.act({"t": "sheet", "patch": {"equipment": "a lantern"}, "base_rev": ack["current_rev"]})
	check((await b.wait_ack(n)).get("ok") == true and S.characters.record(cid)["equipment"] == "a lantern", "...saved over it with that revision")
	uid = str(PV.requests.changes(_seat(1))[0]["uid"])
	PV.requests.undo(uid)
	check(str(S.characters.record(cid).get("equipment", "")) == "rope 50 ft", "the equipment change is undone")
	var long := ""
	for i in 120:
		long += "Item %03d: a fine thing worth keeping\n" % i
	S.characters.edit(cid, func(r: Dictionary) -> Dictionary:
		r["equipment"] = long
		return r)
	var me3: Dictionary = await b.wait_for(func(x: Dictionary) -> bool: return x.get("t") == "me" and str(x["character"]["sheet"]["equipment"]).length() > 4000)
	check(not me3.is_empty() and me3["character"]["sheet"]["equipment"] == long and me3["character"]["sheet"]["too_long"] == ["equipment"],
		"the DM's text of %d characters: the phone gets all of it, marked too long to edit there" % long.length())
	n = b.act({"t": "sheet", "patch": {"equipment": "Rope\n" + long}, "base_rev": {"equipment": PlayerEdits.text_rev(long)}})
	check((await b.wait_ack(n)).get("code") == "too_long" and S.characters.record(cid)["equipment"] == long, "...and a phone edit of it is refused: the DM's last items stay")
	S.characters.edit(cid, func(r: Dictionary) -> Dictionary:
		r["equipment"] = eq0
		return r)
	await _close_all([b])


func _test_turns() -> void:
	section("End turn, Ready, Delay")
	var a := await _player(0)
	var enc: EncounterState = S.encounter
	var pc := _creature(0)
	var other := _creature(1)
	var n: int = a.act({"t": "end_turn"})
	check((await a.wait_ack(n)).get("code") == "no_combat", "no fight: nothing to end")
	enc.start_combat()
	for c in enc.initiative.combatants:
		enc.set_initiative(c.id, 5)
	enc.set_initiative(other.id, 20)
	enc.set_initiative(pc.id, 15)
	check(enc.initiative.get_active() == other, "another PC acts first")
	n = a.act({"t": "end_turn"})
	check((await a.wait_ack(n)).get("code") == "not_your_turn", "not my turn: refused")
	enc.next_turn()
	var round0 := enc.initiative.round_number
	notices.clear()
	n = a.act({"t": "end_turn", "ready": "Shoot the first goblin through the door"})
	check((await a.wait_ack(n)).get("ok") == true and enc.initiative.get_active() != pc, "Ready: the turn passes on")
	var lines := enc.log.get_entries().slice(-3).map(func(e: Dictionary) -> String: return str(e["text"]))
	check(lines.has("%s readies an action" % pc.name) and not "\n".join(lines).contains("goblin through"), "the log says so, without the player's text: %s" % str(lines))
	check(notices.any(func(x: Array) -> bool: return str(x[0]).contains("readies an action: Shoot the first goblin")), "the DM gets the text as a toast")
	check(PV.requests.messages()[-1].get("type") == "turn", "...and in the message list")
	var uid := str(PV.requests.changes(_seat(0))[0]["uid"])
	check(PV.requests.undo(uid)["ok"] and enc.initiative.get_active() == pc and enc.initiative.round_number == round0, "Undo gives the turn back")
	n = a.act({"t": "end_turn", "delay": true, "ready": "x"})
	check((await a.wait_ack(n)).get("code") == "bad_request", "Ready and Delay at once: refused")
	n = a.act({"t": "end_turn", "delay": true})
	check((await a.wait_ack(n)).get("ok") == true and str(PV.requests.messages()[-1]["text"]).contains("delays"), "Delay: the turn passes, the DM is told")
	while enc.initiative.get_active() != pc:
		enc.next_turn()
	PV.requests.set_seat_policy(_seat(0), "turn", "off")
	n = a.act({"t": "end_turn"})
	check((await a.wait_ack(n)).get("code") == "not_allowed", "End turn switched off for this seat")
	PV.requests.set_seat_policy(_seat(0), "turn", "")
	n = a.act({"t": "end_turn"})
	check((await a.wait_ack(n)).get("ok") == true and enc.initiative.get_active() != pc, "a plain End turn")
	enc.end_combat()
	await _close_all([a])


func _test_initiative_and_death() -> void:
	section("initiative and death saves from the phone")
	var a := await _player(0)
	var enc: EncounterState = S.encounter
	var pc := _creature(0)
	var other := _creature(1)
	enc.set_initiative(pc.id, null)
	var pending := enc.start_combat()
	check(pending.has(pc), "a fight: the PC's initiative is pending")
	var me: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and m["character"]["initiative"]["pending"] == true)
	check(not me.is_empty(), "me.initiative.pending")
	var n: int = a.act({"t": "roll", "check": {"kind": "initiative"}, "manual": {"d20": 12}, "vis": "public"})
	await a.wait_ack(n)
	check(pc.initiative_rolled and int(pc.initiative) == 12 + pc.initiative_modifier, "a real d20 for initiative goes into the order (%s)" % str(pc.initiative))
	check(_last_log()["data"].get("source") == "player:" + _seat(0) or enc.log.get_entries().slice(-3).any(func(e: Dictionary) -> bool:
		return e["type"] == "initiative" and e["data"].get("source") == "player:" + _seat(0)), "the initiative line has the seat as source")
	var before := pc.initiative
	n = a.act({"t": "roll", "check": {"kind": "initiative"}, "vis": "public"})
	await a.wait_ack(n)
	check(pc.initiative == before, "rolled already: another roll changes nothing (the DM wins)")
	enc.end_combat()
	n = a.act({"t": "roll", "check": {"kind": "death"}})
	check((await a.wait_ack(n)).get("code") == "not_dying", "a death save while not dying: refused")
	section("death saves out of a fight: the DM confirms each")
	enc.damage(pc.id, pc.hp + pc.hp_temp)
	check(pc.is_dying(), "down at 0 HP")
	me = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and m.get("death_save") == "ask")
	check(not me.is_empty(), "me.death_save: \"ask\" (no fight runs)")
	var mark: int = a.got.size()
	n = a.act({"t": "roll", "check": {"kind": "death"}, "manual": {"d20": 14}, "vis": "public"})
	var ack: Dictionary = await a.wait_ack(n, mark)
	check(ack.get("ok") == true and str(ack.get("pid", "")) != "" and int(pc.death_saves["successes"]) == 0, "it waits for the DM; nothing rolled yet")
	n = a.act({"t": "roll", "check": {"kind": "death"}, "vis": "public"})
	check((await a.wait_ack(n)).get("code") == "too_many", "one at a time")
	var w: Array = PV.requests.waiting()
	check(w.size() == 1 and str(w[0]["text"]).ends_with("a death save (real d20: 14)"), "the DM sees: %s" % str(w))
	PV.requests.approve(str(ack["pid"]))
	var ev: Dictionary = await _event(a, "roll", mark)
	check(int(pc.death_saves["successes"]) == 1 and ev.get("label") == "Death save" and ev.get("total") == 14.0 and str(ev.get("detail", "")).contains("success"),
		"approved: the real 14 is a success (%s)" % str(ev.get("detail")))
	section("death saves in a fight: on the creature's own turn, once")
	enc.start_combat()
	for c in enc.initiative.combatants:
		enc.set_initiative(c.id, 5)
	enc.set_initiative(other.id, 20)
	enc.set_initiative(pc.id, 10)
	check(enc.initiative.get_active() == other, "another creature acts")
	me = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and m.get("death_save") == "" and m["my_turn"] == false)
	check(not me.is_empty(), "me.death_save: \"\" on another creature's turn")
	n = a.act({"t": "roll", "check": {"kind": "death"}, "manual": {"d20": 15}})
	ack = await a.wait_ack(n)
	check(ack.get("code") == "not_your_turn" and int(pc.death_saves["successes"]) == 1, "refused on another creature's turn: %s" % ack.get("msg", ""))
	_turn_of(pc)
	me = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and m.get("death_save") == "due")
	check(not me.is_empty() and enc.initiative.get_active() == pc, "its own turn: \"due\"")
	await a.pump(2000)   # rolls are limited to 2 a second (burst 6)
	mark = a.got.size()
	n = a.act({"t": "roll", "check": {"kind": "death"}, "manual": {"d20": 11}, "vis": "public"})
	ack = await a.wait_ack(n, mark)
	check(ack.get("ok") == true and not ack.has("pid") and int(pc.death_saves["successes"]) == 2, "rolled at once: a second success (%s)" % str(ack))
	var ch: Array = PV.requests.changes(_seat(0))
	check(str(ch[0]["what"]) == "rolls a death save: 11, success" and enc.log.get_entries().slice(-2).any(func(e: Dictionary) -> bool:
		return str(e["text"]).contains("death save") and e["data"].get("source") == "player:" + _seat(0)), "in the DM's undo list and the log: %s" % ch[0]["what"])
	n = a.act({"t": "roll", "check": {"kind": "death"}, "vis": "public"})
	check((await a.wait_ack(n)).get("code") == "rolled", "once a turn")
	me = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and m.get("death_save") == "", mark)
	check(not me.is_empty(), "...and the phone no longer offers it")
	check(PV.requests.undo(str(ch[0]["uid"]))["ok"] and int(pc.death_saves["successes"]) == 1, "the DM undoes it")
	n = a.act({"t": "roll", "check": {"kind": "death"}, "manual": {"d20": 1}, "vis": "dm"})
	await a.wait_ack(n)
	check(int(pc.death_saves["failures"]) == 2, "rolled again after the undo: a natural 1, two failures")
	check(str(PV.requests.messages()[-1]["text"]).contains("death save 1"), "a death save for the DM only goes to the DM's list")
	section("a natural 20 brings the character back: healing, under the HP policy")
	_turn_of(pc)
	await a.pump(2000)
	mark = a.got.size()
	n = a.act({"t": "roll", "check": {"kind": "death"}, "manual": {"d20": 20}, "vis": "public"})
	ack = await a.wait_ack(n, mark)
	ev = await _event(a, "roll", mark)
	check(ack.has("pid") and pc.hp == 0 and ev.get("total") == 20.0 and str(ev.get("detail", "")).contains("DM confirms"),
		"damage and healing on \"ask me\": the 20 shows, back up with 1 HP waits (%s)" % str(ev.get("detail", "")))
	check(str(PV.requests.waiting()[0]["what"]) == "a natural 20 on a death save: back up with 1 HP", "the DM sees what it does")
	mark = a.got.size()
	PV.requests.approve(str(ack["pid"]))
	check(pc.hp == 1 and not pc.has_condition("Unconscious"), "approved: back up with 1 HP")
	await a.pump(200)
	check(a.of_type("event", mark).filter(func(e: Dictionary) -> bool: return e["kind"] == "roll").is_empty(), "...without a second roll")
	enc.damage(pc.id, pc.hp + pc.hp_temp)
	PV.requests.set_seat_policy(_seat(0), "hp", "off")
	_turn_of(pc)
	n = a.act({"t": "roll", "check": {"kind": "death"}, "manual": {"d20": 20}})
	ack = await a.wait_ack(n)
	check(ack.has("pid") and pc.hp == 0, "healing off for this phone: a typed 20 still waits for the DM")
	PV.requests.deny(str(ack["pid"]))
	PV.requests.set_seat_policy(_seat(0), "hp", "apply")
	_turn_of(pc)
	n = a.act({"t": "roll", "check": {"kind": "death"}, "manual": {"d20": 20}})
	ack = await a.wait_ack(n)
	check(ack.get("ok") == true and not ack.has("pid") and pc.hp == 1, "the seat may apply healing itself: back up at once")
	PV.requests.set_seat_policy(_seat(0), "hp", "")
	section("death saves under the seat's policy")
	await a.pump(1500)
	enc.damage(pc.id, pc.hp + pc.hp_temp)
	PV.requests.set_seat_policy(_seat(0), "death_saves", "off")
	_turn_of(pc)
	n = a.act({"t": "roll", "check": {"kind": "death"}, "manual": {"d20": 12}})
	check((await a.wait_ack(n)).get("code") == "not_allowed" and PV.hub.desk.death_save_state(PV.seats.get_seat(_seat(0))) == "",
		"off: the DM rolls them")
	PV.requests.set_seat_policy(_seat(0), "death_saves", "approve")
	n = a.act({"t": "roll", "check": {"kind": "death"}, "manual": {"d20": 12}})
	ack = await a.wait_ack(n)
	check(ack.has("pid") and int(pc.death_saves["successes"]) == 0, "\"ask me\": even on its own turn it waits")
	PV.requests.deny(str(ack["pid"]))
	PV.requests.set_seat_policy(_seat(0), "death_saves", "")
	enc.end_combat()
	enc.heal(pc.id, pc.hp_max)
	check(PV.requests.waiting().is_empty(), "nothing left waiting")
	await _close_all([a])


## The next turn of [param c] in the running fight.
func _turn_of(c: CreatureState) -> void:
	var enc: EncounterState = S.encounter
	enc.next_turn()
	for i in 40:
		if enc.initiative.get_active() == c:
			return
		enc.next_turn()


func _test_roll_requests() -> void:
	section("roll requests from the DM (DC, blind)")
	var a := await _player(0)
	var b := await _player(1)
	var tv := V2.new(self)
	await tv.open(PV.get_port())
	tv.hello({"mode": "tv"})
	await tv.wait_type("state")
	var enc: EncounterState = S.encounter
	var marks := [a.got.size(), b.got.size(), tv.got.size()]
	var rids: PackedStringArray = PV.requests.request_roll(PackedStringArray([_seat(0)]), {"kind": "skill", "key": "perception", "dc": 15, "vis": "blind"})
	var req: Dictionary = await _event(a, "roll_request", marks[0])
	check(rids.size() == 1 and req.get("rid") == rids[0] and req.get("label") == "Perception" and req.get("vis") == "blind" and not req.has("dc"),
		"the phone gets the request, without the DC: %s" % str(req))
	var me := _me(a)
	check((me.get("requests", []) as Array).size() == 1 and me["requests"][0]["rid"] == rids[0], "me.requests lists it (for a reconnect)")
	var n: int = b.act({"t": "roll", "rid": rids[0], "check": {"kind": "skill", "key": "perception"}})
	check((await b.wait_ack(n)).get("code") == "no_request", "another seat cannot answer it")
	n = a.act({"t": "roll", "rid": rids[0], "manual": {"d20": 18}})
	check((await a.wait_ack(n)).get("code") == "blind_manual", "a blind check is rolled by the table, not typed in")
	var n_log := enc.log.size()
	n = a.act({"t": "roll", "rid": rids[0], "check": {"kind": "skill", "key": "stealth"}, "vis": "public"})
	check((await a.wait_ack(n)).get("ok") == true, "answered")
	var ev: Dictionary = await _event(a, "roll", marks[0])
	check(ev.get("blind") == true and ev.get("label") == "Perception" and not ev.has("total") and not ev.has("detail") and not ev.has("crit"),
		"blind: the roller learns it was rolled, not the result (and the check is the DM's, not the phone's): %s" % str(ev))
	var line: Dictionary = enc.log.get_entries()[n_log]
	var total := int(line["data"]["total"])
	check(str(line["text"]).contains("Perception 1d20") and str(line["text"]).contains("vs DC 15") and str(line["text"]).ends_with("— blind"),
		"the DM's log has the total and the verdict: %s" % line["text"])
	var msg: Dictionary = PV.requests.messages()[-1]
	check(msg.get("type") == "answer" and str(msg["text"]).contains("Perception %d vs DC 15" % total) and str(msg["text"]).ends_with("(blind)"), "...and the message list: %s" % msg["text"])
	await b.pump(300)
	await tv.pump(10)
	check(b.of_type("event", marks[1]).filter(func(e: Dictionary) -> bool: return e["kind"] == "roll").is_empty()
		and tv.of_type("event", marks[2]).filter(func(e: Dictionary) -> bool: return e["kind"] == "roll").is_empty(), "nobody else hears of a blind roll")
	check(_me(a).get("requests", []) == [] and PV.requests.roll_requests().is_empty(), "the request is answered and gone")
	rids = PV.requests.request_roll(PackedStringArray([_seat(0), _seat(1)]), {"kind": "save", "key": "DEX", "dc": 14, "vis": "public", "show_dc": true})
	req = await _event(b, "roll_request", marks[1])
	check(rids.size() == 2 and req.get("dc") == 14.0 and req.get("label") == "Dexterity save", "a group save with the DC shown: both phones")
	marks = [a.got.size(), b.got.size(), tv.got.size()]
	n = b.act({"t": "roll", "rid": rids[1], "manual": {"d20": 11}})
	await b.wait_ack(n)
	var et: Dictionary = await _event(tv, "roll", marks[2])
	var bonus := CharacterModel.new(S.characters.record(_cid(1))).save_bonus("DEX")
	check(et.get("total") == float(11 + bonus) and et.get("dc") == 14.0 and et.get("success") == (11 + bonus >= 14) and et.get("rid") == rids[1],
		"public: the TV sees the total and the verdict (real d20 11, bonus %+d)" % bonus)
	check(PV.requests.roll_requests().size() == 1, "one still open")
	check(PV.requests.cancel_roll(rids[0]) and PV.requests.roll_requests().is_empty(), "the DM cancels the other")
	var note: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and str(m.get("text", "")).contains("no longer needs"), marks[0])
	check(not note.is_empty() and _me(a)["requests"] == [], "...and that phone hears of it")
	rids = PV.requests.request_roll(PackedStringArray([_seat(0)]), {"kind": "ability", "key": "STR", "dc": 0, "vis": "dm"})
	marks[1] = b.got.size()
	n = a.act({"t": "roll", "rid": rids[0]})
	await a.wait_ack(n)
	await b.pump(300)
	check(b.of_type("event", marks[1]).filter(func(e: Dictionary) -> bool: return e["kind"] == "roll").is_empty()
		and str(PV.requests.messages()[-1]["text"]).contains("Strength check") and str(PV.requests.messages()[-1]["text"]).ends_with("(for you only)"),
		"for the DM only: the roller and the DM")
	check(PV.requests.request_roll(PackedStringArray([_seat(0)]), {"kind": "skill", "key": "juggling"}).is_empty(), "an unknown skill asks nothing")
	await _close_all([a, b, tv])


func _test_pings_and_whispers() -> void:
	section("pings and whispers")
	var a := await _player(0)
	var b := await _player(1)
	var tv := V2.new(self)
	await tv.open(PV.get_port())
	tv.hello({"mode": "tv"})
	await tv.wait_type("state")
	var pinged: Array = []
	PV.ping.connect(func(cell: Vector2i, who: String) -> void: pinged.append([cell, who]))
	PV.seats.set_label(_seat(0), "Ana")
	var marks := [b.got.size(), tv.got.size()]
	var n: int = a.act({"t": "ping", "cell": [5, 6]})
	check((await a.wait_ack(n)).get("ok") == true, "a ping")
	var eb: Dictionary = await _event(b, "ping", marks[0])
	var et: Dictionary = await _event(tv, "ping", marks[1])
	check(eb.get("cell") == [5.0, 6.0] and eb["by"]["name"] == _creature(0).name and et.get("cell") == [5.0, 6.0], "every phone and the TV see it")
	check(pinged.size() == 1 and pinged[0][0] == Vector2i(5, 6) and pinged[0][1] == _creature(0).name + " (Ana)",
		"the DM's table hears of it, with the player's name: %s" % str(pinged))
	PV.seats.set_label(_seat(0), "")
	n = a.act({"t": "ping", "cell": [500, 6]})
	check((await a.wait_ack(n)).get("code") == "outside", "off the map: refused")
	var refused := 0
	for i in 4:
		n = a.act({"t": "ping", "cell": [1, 1]})
		if (await a.wait_ack(n)).get("code") == "rate_limited":
			refused += 1
	check(refused >= 2, "pings are limited (burst 3, then 1 a second): %d refused" % refused)
	notices.clear()
	var mark: int = a.got.size()
	n = a.act({"t": "whisper", "text": "  I pocket the ring.\u0007  "})
	check((await a.wait_ack(n)).get("ok") == true, "a whisper to the DM")
	var msg: Dictionary = PV.requests.messages()[-1]
	check(msg.get("type") == "whisper" and msg.get("body") == "I pocket the ring." and msg.get("seat") == _seat(0), "the DM's list has it, trimmed: %s" % str(msg))
	check(notices.any(func(x: Array) -> bool: return str(x[0]) == "✉ %s: I pocket the ring." % _creature(0).name), "...and a toast")
	var echo: Dictionary = await _event(a, "whisper", mark)
	check(echo.get("mine") == true and echo.get("text") == "I pocket the ring.", "the phone keeps its own message")
	check(not "\n".join(S.encounter.log.get_entries().map(func(e: Dictionary) -> String: return str(e["text"]))).contains("pocket the ring"),
		"whispers never go into the combat log")
	await b.pump(200)
	check(b.of_type("event", marks[0]).filter(func(e: Dictionary) -> bool: return e["kind"] == "whisper").is_empty(), "another phone never sees it")
	check(PV.requests.whisper(_seat(0), "Roll Sleight of Hand."), "the DM answers")
	var back: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == "whisper" and m.get("from") == "DM", mark)
	check(back.get("text") == "Roll Sleight of Hand.", "...only that phone hears it")
	check(not PV.requests.whisper(_seat(0), "   ") and not PV.requests.whisper("s_nobody", "hi"), "an empty message or an unknown seat: nothing sent")
	n = a.act({"t": "whisper", "text": "   "})
	check((await a.wait_ack(n)).get("code") == "empty", "an empty whisper: refused")
	n = a.act({"t": "whisper", "text": "y".repeat(800)})
	await a.wait_ack(n)
	check(str(PV.requests.messages()[-1].get("body", "")).length() == PlayerDesk.MAX_WHISPER, "at most %d characters" % PlayerDesk.MAX_WHISPER)
	refused = 0
	for i in 6:
		n = a.act({"t": "whisper", "text": "spam %d" % i})
		if (await a.wait_ack(n)).get("code") == "rate_limited":
			refused += 1
	check(refused >= 2, "whispers are limited too: %d refused" % refused)
	await _close_all([a, b, tv])


func _test_lobby() -> void:
	section("the lobby: a phone without a link")
	for i in rows.size():
		PV.repair_seat(_seat(i))   # no phone joined any link
	var phone := await _player(0)   # this one has a phone now
	var lob := V2.new(self)
	await lob.open(PV.get_port())
	lob.hello({"mode": "lobby", "inst": "00000000000000f1", "dev": "Ana's phone"})
	var list: Dictionary = await lob.wait_type("lobby")
	var ids: Array = (list.get("seats", []) as Array).map(func(s: Dictionary) -> String: return s["id"])
	check(lob.got[0]["t"] == "welcome" and lob.got[0]["role"] == "lobby" and not lob.got[0].has("seat"), "welcome as a lobby")
	check(ids.size() == 4 and not _seat(0) in ids and _seat(1) in ids, "the characters on the map without a phone are offered: %d" % ids.size())
	check(not JSON.stringify(list).contains("token") and not JSON.stringify(list).contains(str(PV.seats.get_seat(_seat(1))["token"])), "names only, never a key")
	await lob.pump(300)
	check(lob.of_type("state").is_empty() and lob.of_type("me").is_empty(), "a lobby gets no table state")
	notices.clear()
	var n: int = lob.act({"t": "claim", "seat": _seat(1)})
	var ack: Dictionary = await lob.wait_ack(n)
	var w: Array = PV.requests.waiting()
	check(ack.get("ok") == true and w.size() == 1 and w[0]["kind"] == "claim" and str(w[0]["text"]).contains("Ana's phone (127.0.0.1) wants to play"),
		"the DM sees who asks: %s" % str(w))
	check(notices.any(func(x: Array) -> bool: return str(x[0]).contains("wants to play")), "...as a toast too")
	n = lob.act({"t": "claim", "seat": _seat(2)})
	check((await lob.wait_ack(n)).get("code") == "rate_limited", "one claim at a time per phone")
	n = lob.act({"t": "move", "id": "x", "cell": [1, 1]})
	check((await lob.wait_ack(n)).get("code") == "read_only", "a lobby can only claim")
	var r: Dictionary = PV.requests.approve(str(w[0]["id"]))
	var paired: Dictionary = await lob.wait_type("paired")
	check(r["ok"] and paired.get("k") == PV.seats.get_seat(_seat(1))["token"] and paired["seat"]["id"] == _seat(1), "Allow: the phone gets that seat's key once")
	check(await lob.wait_closed() == 1000, "...and the lobby socket closes")
	var c := V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": paired["k"]})
	check(not (await c.wait_type("me")).is_empty(), "the key works")
	await _frames(3)
	var lob2 := V2.new(self)
	await lob2.open(PV.get_port())
	lob2.hello({"mode": "lobby"})
	list = await lob2.wait_type("lobby")
	check(not _seat(1) in (list["seats"] as Array).map(func(s: Dictionary) -> String: return s["id"]), "a paired seat is no longer offered")
	n = lob2.act({"t": "claim", "seat": _seat(2)})
	await lob2.wait_ack(n)
	var mark: int = lob2.got.size()
	r = PV.requests.deny(str(PV.requests.waiting()[0]["id"]))
	var again: Dictionary = await lob2.wait_type("lobby", mark)
	check(r["ok"] and again.get("denied") == _seat(2) and await lob2.pump(200), "Deny: the phone hears no and stays in the lobby")
	n = lob2.act({"t": "claim", "seat": _seat(0)})
	check((await lob2.wait_ack(n)).get("code") in ["rate_limited", "not_available"], "a seat with a phone cannot be claimed")
	lob2.close()
	await _frames(4)
	check(PV.requests.waiting().is_empty(), "a phone that leaves takes its claim with it")
	var lob3 := V2.new(self)
	await lob3.open(PV.get_port())
	lob3.hello({"mode": "lobby", "dev": "stranger"})
	await lob3.wait_type("lobby")
	n = lob3.act({"t": "claim", "seat": _seat(3)})
	check((await lob3.wait_ack(n)).get("ok") == true and PV.requests.waiting().size() == 1, "a phone asks for a character")
	mark = lob3.got.size()
	var own := await _player(3)
	var gone: Dictionary = await lob3.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "lobby" and m.get("gone") == _seat(3), mark)
	check(not gone.is_empty() and PV.requests.waiting().is_empty() and lob3.of_type("paired").is_empty(),
		"its own phone joined meanwhile: the claim is dropped, the asking phone is told (\"gone\") and gets no key")
	var lob4 := V2.new(self)
	await lob4.open(PV.get_port())
	lob4.hello({"mode": "lobby", "dev": "tablet"})
	await lob4.wait_type("lobby")
	n = lob4.act({"t": "claim", "seat": _seat(4)})
	await lob4.wait_ack(n)
	var claim_id := str(PV.requests.waiting()[0]["id"]) if PV.requests.waiting().size() == 1 else ""
	var offer_source: Callable = PV.hub.lobby.offer_source
	PV.hub.lobby.offer_source = func() -> Array: return []
	mark = lob4.got.size()
	r = PV.requests.approve(claim_id)
	PV.hub.lobby.offer_source = offer_source
	var told: Dictionary = await lob4.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "lobby" and m.get("gone") == _seat(4), mark)
	await lob4.pump(200)
	check(claim_id != "" and not r["ok"] and str(r["msg"]).contains("already has a phone") and not told.is_empty() and lob4.of_type("paired").is_empty(),
		"Allow checks again that the seat is still free: no key otherwise (%s)" % r["msg"])
	lob3.close()
	lob4.close()
	await _close_all([phone, c, own])


func _test_pause_and_expiry() -> void:
	section("pause every phone; expiry")
	var a := await _player(0)
	var enc: EncounterState = S.encounter
	PV.set_paused(true)
	var me: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and m["locked"] == true)
	check(not me.is_empty() and me["policy"]["locked"] == true, "paused: every phone is view only")
	for m: Dictionary in [{"t": "hp", "op": "damage", "amount": 1}, {"t": "roll", "expr": "1d4"}, {"t": "ping", "cell": [1, 1]},
			{"t": "move", "id": _creature(0).id, "cell": [1, 1]}, {"t": "whisper", "text": "hi"}]:
		var k: int = a.act(m)
		check((await a.wait_ack(k)).get("code") == "paused", "%s -> paused" % m["t"])
	PV.set_paused(false)
	me = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and m["locked"] == false)
	check(not me.is_empty(), "unpaused")
	var n: int = a.act({"t": "hp", "op": "damage", "amount": 1})
	var ack: Dictionary = await a.wait_ack(n)
	var mark: int = a.got.size()
	PV.hub.desk.poll(Time.get_ticks_msec() + PlayerDesk.WAIT_MS + 1000)
	var ev: Dictionary = await _event(a, "proposal", mark)
	check(ev.get("pid") == ack["pid"] and ev.get("status") == "expired" and PV.requests.waiting().is_empty(), "a request nobody answered expires (10 minutes)")
	n = a.act({"t": "hp", "op": "damage", "amount": 1})
	await a.wait_ack(n)
	mark = a.got.size()
	S.start_encounter(S.map_path, Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	ev = await _event(a, "proposal", mark)
	check(ev.get("status") == "expired" and str(ev.get("text", "")).contains("map changed") and PV.requests.waiting().is_empty(), "the map changed: waiting requests expire")
	enc = S.encounter
	check(enc != null, "the map is open again")
	await _close_all([a])
