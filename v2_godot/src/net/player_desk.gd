class_name PlayerDesk
extends RefCounted

## The phones' game actions under each seat's policy and the DM's side of them (ROADMAP §6.4/§6.5); in memory only.

## An event for phones: [param audience] "" = every phone and TV, else one seat; [param keep]: replayed on reconnect.
signal event_out(kind: String, payload: Dictionary, audience: String, keep: bool)
## For the DM's message list (and a toast unless entry.toast is false): {text, kind, type, seat, name, ...}.
signal dm_note(entry: Dictionary)
## A seat's private view changed: its "me" goes out again.
signal seat_dirty(seat_id: String)
## The DM's lists changed: waiting requests, changes, roll requests.
signal changed()
## A player pinged a map cell.
signal pinged(cell: Vector2i, name: String, seat_id: String)

const MAX_WAITING := 5
const WAIT_MS := 10 * 60 * 1000
const RING := 20
const MAX_REQUESTS := 6
const MAX_WHISPER := 500
const MAX_NOTE := 80
const REQUEST_KINDS: PackedStringArray = ["skill", "ability", "save"]
const REQUEST_VIS: PackedStringArray = ["public", "dm", "blind"]
## What a waiting request keeps of the phone's action.
const KEPT_KEYS: PackedStringArray = ["t", "op", "amount", "base", "base_rev", "name", "on", "key", "delta", "patch", "ready",
	"delay", "d20", "vis", "real", "announced", "turn", "spell", "option", "slot", "class", "area", "plan", "targets"]

var enc: EncounterState = null
var sync: CharacterSync = null
var seats: SeatRegistry
var rng: RandomNumberGenerator = null
## Every phone is paused (view only).
var paused := false
## func(character_id: String, creature: CreatureState) -> Dictionary: the character as the table shows it.
var record_source: Callable
## The Session (its spells and the table's diagonal rule); null in tests without one.
var session: Node = null:
	set(s):
		session = s
		_follow_history()
## Casts with areas and level-ups waiting for the DM.
var spells: PlayerProposals

var _history: TableHistory = null
var _waiting: Array[Dictionary] = []
var _changes: Array[Dictionary] = []
var _requests: Dictionary = {}
var _next := 0
var _own := {}           # creature id -> {condition: true}: what its phone put on it (gone once the condition is)
var _death_turns := {}   # creature id -> the turn ("round:active id") of its last death save from the phone


func _init(p_seats: SeatRegistry = null) -> void:
	seats = p_seats
	spells = PlayerProposals.new(self)


## A new run: nothing waits, nothing to undo.
func clear() -> void:
	_waiting.clear()
	_changes.clear()
	_requests.clear()
	_own.clear()
	_death_turns.clear()
	spells.clear()


## Another map: requests about creatures of the old one are void (roll requests stay: they are about characters).
func bind(p_enc: EncounterState, p_sync: CharacterSync) -> void:
	if enc != p_enc:
		if enc != null and enc.creature_changed.is_connected(_on_creature_changed):
			enc.creature_changed.disconnect(_on_creature_changed)
		_own.clear()
		_death_turns.clear()
		if p_enc != null:
			p_enc.creature_changed.connect(_on_creature_changed)
	enc = p_enc
	sync = p_sync
	spells.bind(enc)
	for e in _waiting.duplicate():
		if str(e["creature"]) != "" and (enc == null or enc.get_creature(str(e["creature"])) == null):
			_waiting.erase(e)
			_decided(e, "expired", "The map changed; ask again.")
	_changes.assign(_changes.filter(func(e: Dictionary) -> bool: return e["undo"].get("kind") == "record"))


## A phone's sheet edit, End turn or cancel: the ack's result ({ok, code, msg, pid, current}).
func handle(seat: Dictionary, msg: Dictionary) -> Dictionary:
	if str(msg.get("t")) == "cancel":
		return _cancel(seat, msg)
	if str(msg.get("t")) == "death":
		return PlayerActions.refuse("bad_request")   # a death save comes as a roll
	if bool(seat.get("locked", false)):
		return PlayerActions.refuse("locked")
	var ctx := _ctx(seat)
	var a := PlayerEdits.check(ctx, msg)
	if not a["ok"]:
		return a
	var policy := PlayerPolicy.of(seat)
	var key := PlayerEdits.policy_key(a)
	var mode := str(policy.get(key, PlayerPolicy.OFF))
	if key == "conditions_dm":
		mode = PlayerPolicy.stricter(mode, str(policy["conditions"]))
	if mode == PlayerPolicy.OFF:
		return PlayerActions.refuse("not_allowed")
	if bool(a.get("noop", false)):
		return {"ok": true}
	var limit := spells.limit(seat, a)
	if not limit.is_empty():
		return limit
	# An area the phone placed waits for the DM, who sees where it lands.
	if a.get("t") == "cast" and bool(a.get("aimed", false)):
		mode = PlayerPolicy.APPROVE
	var aimed_at: Array = a.get("hits", []) if a.get("t") == "cast" and typeof(a.get("hits")) == TYPE_ARRAY else []
	if not aimed_at.is_empty():
		_announce_hits(seat, ctx, a)
	var res := _propose(seat, ctx, a, msg) if mode == PlayerPolicy.APPROVE else _apply(seat, ctx, a, false)
	if res["ok"] and not aimed_at.is_empty():
		res["text"] = str(a.get("public", ""))
	return res


## A cast's saves or spell attacks were rolled when the phone asked: logged and shown to every phone at once (like an
## attack), so a cast taken back and sent again does not roll anew.
func _announce_hits(seat: Dictionary, ctx: Dictionary, a: Dictionary) -> void:
	var c: CreatureState = ctx["creature"]
	var hits: Array = a["hits"]
	var src := "player:%s" % seat["id"]
	var warn: PackedStringArray = a.get("warnings", PackedStringArray())
	enc.log_event("spell", "%s: %s%s" % [ctx["name"], a.get("text", ""), " (%s)" % ", ".join(warn) if not warn.is_empty() else ""],
		{"id": c.id if c != null else "", "spell": a["spell"], "targets": a.get("targets", []), "source": src})
	var landed := hits.filter(func(h: Dictionary) -> bool: return bool(h.get("hit", false)) or h.get("saved") == false)
	var total := 0
	for h: Dictionary in hits:
		total += int(h.get("damage", 0))
	event_out.emit("attack", {"by": {"seat": seat["id"], "name": ctx["name"]}, "text": "%s — %s" % [ctx["name"], a.get("public", "")],
		"hit": not landed.is_empty(), "crit": false, "target": str(hits[0].get("id", "")), "damage": total}, "", true)


## A roll from the sheet or the dice, an answer to a roll request ("rid"), a death save or initiative.
func roll(seat: Dictionary, msg: Dictionary) -> Dictionary:
	var ctx := _ctx(seat)
	var m := msg
	var req := {}
	var rid := PlayerActions.text_of(msg.get("rid"))
	if rid != "":
		req = _requests.get(rid, {})
		if req.is_empty() or req["seat"] != seat["id"]:
			return PlayerActions.refuse("no_request")
		if req["vis"] == "blind" and msg.get("manual") != null:
			return PlayerActions.refuse("blind_manual")
		# The request decides the check and who sees it, whatever the phone sent.
		m = msg.duplicate()
		m["check"] = {"kind": req["kind"], "key": req["key"]}
		m["vis"] = "public" if req["vis"] == "public" else "dm"
	var check: Variant = m.get("check")
	if typeof(check) == TYPE_DICTIONARY and PlayerActions.text_of((check as Dictionary).get("kind")) == "death":
		return _death_save(seat, ctx, m)
	var creature: CreatureState = ctx["creature"]
	var r := PlayerActions.roll(m, ctx["rec"], creature, bool(seat.get("locked", false)), rng)
	if not r["ok"]:
		return r
	var kind := PlayerActions.text_of((check as Dictionary).get("kind")) if typeof(check) == TYPE_DICTIONARY else ""
	var src := "player:%s" % seat["id"]
	if kind == "initiative" and creature != null and enc != null and enc.initiative.in_combat \
			and enc.initiative.has_combatant(creature) and not creature.initiative_rolled:
		enc.log_source = src
		enc.set_initiative(creature.id, int(r["total"]))
		enc.log_source = ""
	var vis := str(req.get("vis", r["vis"]))
	var dc := int(req.get("dc", 0))
	var ok_dc: Variant = null
	if dc > 0:
		ok_dc = int(r["total"]) >= dc
	var name := str(ctx["name"])
	var ev := {"by": {"seat": seat["id"], "name": name}, "label": r["label"], "expr": r["expr"], "total": r["total"],
		"detail": r["detail"], "crit": r["crit"], "fumble": r["fumble"], "vis": vis, "manual": r["manual"]}
	if rid != "":
		ev["rid"] = rid
		if bool(req.get("show_dc", false)) and dc > 0:
			ev["dc"] = dc
			ev["success"] = ok_dc
	if enc != null:
		var shown := r.duplicate()
		shown["vis"] = "public" if vis == "blind" else vis
		var line := PlayerActions.log_text(name, shown)
		if dc > 0:
			line += " vs DC %d: %s" % [dc, "success" if ok_dc else "failure"]
		if vis == "blind":
			line += " — blind"
		enc.log_event("dice", line, {"details": r["detail"], "expression": r["expr"], "total": r["total"],
			"is_crit": r["crit"], "is_fumble": r["fumble"], "roller": name, "label": r["label"], "vis": vis,
			"manual": r["manual"], "source": src, "rid": rid, "dc": dc})
	if vis == "blind":
		# The roller learns that the table rolled, never the result.
		event_out.emit("roll", {"by": ev["by"], "label": r["label"], "expr": r["expr"], "vis": "blind", "blind": true,
			"manual": false, "rid": rid}, str(seat["id"]), true)
	else:
		event_out.emit("roll", ev, "" if vis == "public" else str(seat["id"]), true)
	if rid != "":
		_requests.erase(rid)
		var verdict := "" if dc <= 0 else (" vs DC %d %s" % [dc, "✓" if ok_dc else "✗"])
		dm_note.emit({"text": "🎲 %s: %s %d%s%s" % [ctx["who"], r["label"], int(r["total"]), verdict,
			{"public": "", "dm": " (for you only)", "blind": " (blind)"}[vis]], "kind": &"info", "type": "answer",
			"seat": seat["id"], "name": name, "rid": rid, "total": r["total"], "success": ok_dc})
		seat_dirty.emit(str(seat["id"]))
		changed.emit()
	elif vis == "dm":
		dm_note.emit({"text": "🎲 %s, for you only: %s %d" % [ctx["who"], r["label"] if str(r["label"]) != "" else r["expr"], int(r["total"])],
			"kind": &"info", "type": "roll", "seat": seat["id"], "name": name})
	return {"ok": true}


## An attack from the phone, rolled at once. By the seat's "attacks" policy it waits for the DM, hit or miss, and nobody
## hears the result before the DM confirms it; or it counts at once and the ack carries {hit, text}.
func attack(seat: Dictionary, msg: Dictionary) -> Dictionary:
	if bool(seat.get("locked", false)):
		return PlayerActions.refuse("locked")
	var mode := str(PlayerPolicy.of(seat).get("attacks", PlayerPolicy.OFF))
	if mode == PlayerPolicy.OFF:
		return PlayerActions.refuse("not_allowed")
	if mode == PlayerPolicy.APPROVE and _waiting.filter(func(e: Dictionary) -> bool: return e["seat"] == seat["id"]).size() >= MAX_WAITING:
		return PlayerActions.refuse("too_many")
	var ctx := _ctx(seat)
	ctx["rng"] = rng
	var a := PlayerAttacks.check(ctx, msg)
	if not a["ok"]:
		return a
	if mode == PlayerPolicy.APPROVE:
		var p := _propose(seat, ctx, a, msg)
		return p if not p["ok"] else {"ok": true, "pid": p["pid"], "waiting": true, "text": a["ask"]}
	_announce_attack(seat, ctx, a)
	var out := {"ok": true, "hit": a["hit"], "crit": a["crit"], "text": a["public"]}
	if not a["hit"] or int(a["damage"]) <= 0:
		return out
	var r := _apply(seat, ctx, a, false)
	return out if r["ok"] else r


## The attack counts now: the log with the AC, everyone's phone without it, the weapon in hand.
func _announce_attack(seat: Dictionary, ctx: Dictionary, a: Dictionary) -> void:
	var c: CreatureState = ctx["creature"]
	var src := "player:%s" % seat["id"]
	enc.log_event("attack", "%s: %s%s" % [ctx["name"], a["text"], " (%s)" % ", ".join(a["warnings"]) if not (a["warnings"] as PackedStringArray).is_empty() else ""],
		{"id": c.id if c != null else "", "target": a["target"], "attack": a["name"], "damage": a["damage"], "source": src, "manual": a["manual"],
			"missile": a["missile"], "bonus_action": a["bonus_action"]})
	event_out.emit("attack", {"by": {"seat": seat["id"], "name": ctx["name"]}, "text": "%s — %s" % [ctx["name"], a["public"]],
		"hit": a["hit"], "crit": a["crit"], "target": a["target"], "damage": a["damage"]}, "", true)
	PlayerAttacks.draw(ctx, str(a["key"]))


## A cell on the map for everyone to see.
func ping(seat: Dictionary, msg: Dictionary) -> Dictionary:
	if enc == null or enc.geometry == null:
		return PlayerActions.refuse("no_map")
	var cell: Variant = msg.get("cell")
	if typeof(cell) != TYPE_ARRAY or (cell as Array).size() != 2:
		return PlayerActions.refuse("bad_request")
	var x: Variant = PlayerEdits.whole(cell[0], -1000, 100000)
	var y: Variant = PlayerEdits.whole(cell[1], -1000, 100000)
	if x == null or y == null:
		return PlayerActions.refuse("bad_request")
	var at := Vector2i(int(x), int(y))
	if not enc.geometry.in_bounds(at):
		return PlayerActions.refuse("outside")
	var name := _name_of(seat)
	event_out.emit("ping", {"by": {"seat": seat["id"], "name": name}, "cell": [at.x, at.y]}, "", false)
	pinged.emit(at, dm_name(seat, name), str(seat["id"]))
	return {"ok": true}


## A message to the DM only (never logged: the combat log goes into config.json).
func whisper(seat: Dictionary, msg: Dictionary) -> Dictionary:
	if bool(seat.get("locked", false)):
		return PlayerActions.refuse("locked")
	var text := PlayerEdits.clean_text(PlayerActions.text_of(msg.get("text")), MAX_WHISPER, true).strip_edges()
	if text == "":
		return PlayerActions.refuse("empty")
	var name := _name_of(seat)
	dm_note.emit({"text": "✉ %s: %s" % [dm_name(seat, name), text], "kind": &"info", "type": "whisper", "seat": seat["id"],
		"name": dm_name(seat, name), "body": text})
	event_out.emit("whisper", {"from": name, "to": "DM", "text": text, "mine": true}, str(seat["id"]), true)
	return {"ok": true}


## The DM's answer to a seat; false when the text is empty or the seat unknown.
func whisper_to(seat_id: String, text: String) -> bool:
	var clean := PlayerEdits.clean_text(text, MAX_WHISPER, true).strip_edges()
	var seat := seats.get_seat(seat_id)
	if clean == "" or seat.is_empty():
		return false
	event_out.emit("whisper", {"from": "DM", "text": clean}, seat_id, true)
	dm_note.emit({"text": "✉ to %s: %s" % [dm_name(seat, _name_of(seat)), clean], "kind": &"info", "type": "whisper_out",
		"seat": seat_id, "name": dm_name(seat, _name_of(seat)), "body": clean, "toast": false})
	return true


## Waiting requests: [{id, kind "proposal", action (the phone's "t"), seat, name, text, at}, plus a cast's or level-up's
## details (PlayerProposals.waiting_extra)], oldest first.
func waiting() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in _waiting:
		var w := {"id": e["pid"], "kind": "proposal", "action": str(e["msg"].get("t", "")), "seat": e["seat"], "name": e["name"],
			"text": "%s: %s" % [e["name"], e["what"]], "what": e["what"], "at": e["at"]}
		w.merge(spells.waiting_extra(e))
		if w["action"] == "attack":
			w["text"] = "%s: %s" % [e["name"], e["a"]["text"]]
			w["warnings"] = Array(e["a"]["warnings"])
		out.append(w)
	return out


## [param changed_to]: an attack as the DM changed it (AttackDialog.outcome()).
func approve(pid: String, changed_to: Dictionary = {}) -> Dictionary:
	var e := _take(pid)
	if e.is_empty():
		return {"ok": false, "msg": "That request is no longer waiting."}
	var seat := seats.get_seat(str(e["seat"]))
	if seat.is_empty():
		_decided(e, "failed", "")
		return {"ok": false, "msg": "%s has no seat any more." % e["name"]}
	(e["a"] as Dictionary).merge(changed_to, true)
	var ctx := _ctx(seat)
	ctx["dm"] = true
	ctx["rolled"] = e["a"]
	# Checked again: the table may have changed since the phone asked (an absolute value then is stale). An attack was
	# rolled when it was made: only its target is checked; a cast keeps the saves and spell attacks it rolled.
	var a := PlayerAttacks.recheck(ctx, e["a"]) if str((e["a"] as Dictionary).get("t", "")) == "attack" \
		else PlayerEdits.check(ctx, e["msg"])
	var fresh := fresh_warnings(e, a)
	if a["ok"] and a.get("t") == "attack":
		_announce_attack(seat, ctx, a)
		if int(a["damage"]) > 0:
			var r := _apply(seat, ctx, a, true)
			a = a if r["ok"] else r
	elif a["ok"] and not bool(a.get("noop", false)):
		a = _apply(seat, ctx, a, true)
	if not a["ok"]:
		_decided(e, "failed", str(a.get("msg", "")))
		return {"ok": false, "msg": "%s: %s" % [e["name"], a.get("msg", "")]}
	_decided(e, "approved", "")
	var text := "%s: %s" % [e["name"], a["text"] if a.get("t") == "attack" else e["what"]]
	if not fresh.is_empty():
		text += " — ⚠ %s" % "; ".join(fresh)
	return {"ok": true, "msg": text, "warnings": Array(fresh)}


## What the check on approval warns about that the request did not show yet (a slot spent meanwhile, the caster moved).
static func fresh_warnings(e: Dictionary, a: Dictionary) -> PackedStringArray:
	var told: Array = Array((e.get("a", {}) as Dictionary).get("warnings", PackedStringArray()))
	var out := PackedStringArray()
	for w: Variant in a.get("warnings", PackedStringArray()):
		if not str(w) in told:
			out.append(str(w))
	return out


func deny(pid: String) -> Dictionary:
	var e := _take(pid)
	if e.is_empty():
		return {"ok": false, "msg": "That request is no longer waiting."}
	_decided(e, "denied", "")
	return {"ok": true, "msg": "%s: %s — declined" % [e["name"], e["what"]]}


## Applied phone changes, newest first ([param seat_id] "" = every seat): {uid, seat, name, what, text, at, status}.
func changes(seat_id: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(_changes.size() - 1, -1, -1):
		var e := _changes[i]
		if seat_id == "" or e["seat"] == seat_id:
			out.append({"uid": e["uid"], "seat": e["seat"], "name": e["name"], "what": e["what"], "text": e["text"],
				"at": e["at"], "status": e["status"], "approved": e["approved"], "effect": str(e.get("effect", ""))})
	return out


## [param e] was undone or done again, here or with the table's own undo: the phone is told.
func _mark(e: Dictionary, status: String) -> void:
	e["status"] = status
	# An undone death save may be rolled again in the same turn.
	var c := str(e["undo"].get("creature", ""))
	var turn := str(e.get("death_turn", ""))
	if turn != "" and status == "applied":
		_death_turns[c] = turn
	elif turn != "" and _death_turns.get(c) == turn:
		_death_turns.erase(c)
	event_out.emit("notice", {"text": "The DM %s: %s." % ["undid" if status == "undone" else "did again", e["what"]], "level": "warn"},
		str(e["seat"]), true)
	seat_dirty.emit(str(e["seat"]))
	changed.emit()


## The table's undo and redo reach the changes the phones made.
func _follow_history() -> void:
	if _history != null:
		_history.step_undone.disconnect(_on_step.bind(true))
		_history.step_redone.disconnect(_on_step.bind(false))
	_history = session.get("history") if session != null else null
	if _history != null:
		_history.step_undone.connect(_on_step.bind(true))
		_history.step_redone.connect(_on_step.bind(false))


func _on_step(id: int, undone: bool) -> void:
	for e in _changes:
		if int(e.get("step", 0)) == id:
			_mark(e, "undone" if undone else "applied")
		elif int(e.get("undo_step", 0)) == id:
			_mark(e, "applied" if undone else "undone")


## Takes a phone's change back (the table must still show what it made): {ok, msg}.
func undo(uid: String) -> Dictionary:
	var e := {}
	for x in _changes:
		if x["uid"] == uid:
			e = x
	if e.is_empty() or e["status"] != "applied":
		return {"ok": false, "msg": "That change is already undone." if not e.is_empty() else "That change is gone."}
	var r := PlayerEdits.undo({"enc": enc, "sync": sync, "tracker": session.get("spells") if session != null else null}, e)
	if r["ok"]:
		e["undo_step"] = _history.settle() if _history != null else 0
		_mark(e, "undone")
		r["msg"] = "Undone: %s%s" % [e["text"], "; " + str(r["msg"]) if str(r["msg"]) != "" else ""]
	return r


## Asks seats for a roll ({kind: skill | ability | save, key, dc, vis: public | dm | blind, show_dc, note}); the ids.
func request_roll(seat_ids: PackedStringArray, spec: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var kind := str(spec.get("kind", ""))
	var key := str(spec.get("key", ""))
	var label := request_label(kind, key)
	if label == "":
		return out
	var vis := str(spec.get("vis", "public")) if str(spec.get("vis", "public")) in REQUEST_VIS else "public"
	var dc := clampi(int(spec.get("dc", 0)), 0, 40)
	var note := PlayerEdits.clean_text(str(spec.get("note", "")), MAX_NOTE, false)
	for sid in seat_ids:
		var seat := seats.get_seat(sid)
		if seat.is_empty():
			continue
		var open := _requests.values().filter(func(x: Dictionary) -> bool: return x["seat"] == sid)
		if open.size() >= MAX_REQUESTS:
			_requests.erase(open[0]["rid"])
		_next += 1
		var rid := "r_%d" % _next
		var q := {"rid": rid, "seat": sid, "name": dm_name(seat, _name_of(seat)), "kind": kind, "key": key, "label": label, "dc": dc,
			"vis": vis, "show_dc": bool(spec.get("show_dc", false)), "note": note, "at": Time.get_unix_time_from_system()}
		_requests[rid] = q
		event_out.emit("roll_request", for_phone(q), sid, true)
		seat_dirty.emit(sid)
		out.append(rid)
	if not out.is_empty():
		changed.emit()
	return out


func cancel_request(rid: String) -> bool:
	var q: Dictionary = _requests.get(rid, {})
	if q.is_empty():
		return false
	_requests.erase(rid)
	event_out.emit("notice", {"text": "The DM no longer needs the %s." % q["label"], "level": "info"}, str(q["seat"]), true)
	seat_dirty.emit(str(q["seat"]))
	changed.emit()
	return true


## Open roll requests for the DM, oldest first.
func requests() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for q: Dictionary in _requests.values():
		out.append(q.duplicate())
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["rid"].substr(2)) < int(b["rid"].substr(2)))
	return out


## What a phone may see of a request: never the DC unless the DM shows it.
static func for_phone(q: Dictionary) -> Dictionary:
	var out := {"rid": q["rid"], "kind": q["kind"], "key": q["key"], "label": q["label"], "vis": q["vis"], "note": q["note"]}
	if bool(q.get("show_dc", false)) and int(q.get("dc", 0)) > 0:
		out["dc"] = q["dc"]
	return out


## The seat's open roll requests, for its "me".
func requests_for(seat_id: String) -> Array:
	var out: Array = []
	for q in requests():
		if q["seat"] == seat_id:
			out.append(for_phone(q))
	return out


## The seat's waiting requests, for its "me": [{pid, kind, what, status, at}; a cast's area, a level-up's level].
func pending_for(seat_id: String) -> Array:
	var out: Array = []
	for e in _waiting:
		if e["seat"] == seat_id:
			var p := {"pid": e["pid"], "kind": e["msg"]["t"], "what": e["what"], "status": "waiting", "at": e["at"]}
			p.merge(spells.pending_extra(e))
			out.append(p)
	return out


## "Perception", "Strength check", "Dexterity save"; "" when the request names nothing.
static func request_label(kind: String, key: String) -> String:
	match kind:
		"skill":
			var db := RulesDB.load_ruleset()
			return db.skill_name(key) if key in db.skill_ids() else ""
		"ability":
			return "%s check" % PlayerActions.ABILITY_NAMES[key] if PlayerActions.ABILITY_NAMES.has(key) else ""
		"save":
			return "%s save" % PlayerActions.ABILITY_NAMES[key] if PlayerActions.ABILITY_NAMES.has(key) else ""
	return ""


## Whether the seat's character may roll a death save now: "due" (its own turn in a fight, not rolled yet), "ask" (out
## of a fight: the DM confirms it), "" (not dying, paused, off, or not now).
func death_save_state(seat: Dictionary) -> String:
	var c: CreatureState = _ctx_creature(seat)
	if c == null or not c.is_dying() or paused or bool(seat.get("locked", false)):
		return ""
	if str(PlayerPolicy.of(seat)["death_saves"]) == PlayerPolicy.OFF or _death_waits(str(seat["id"])):
		return ""
	if not enc.initiative.in_combat:
		return "ask"
	var active := enc.initiative.get_active()
	return "due" if active != null and active.id == c.id and _death_turns.get(c.id) != _turn_key() else ""


## Waiting requests past their time expire; a level-up waits until the DM answers it (often after the fight).
func poll(now_ms: int) -> void:
	for e in _waiting.duplicate():
		if now_ms - int(e["at_ms"]) > WAIT_MS and str((e["a"] as Dictionary).get("t", "")) != "levelup":
			_waiting.erase(e)
			_decided(e, "expired", "The DM did not answer in time.")


## A seat removed: its requests go.
func forget_seat(seat_id: String) -> void:
	_waiting.assign(_waiting.filter(func(e: Dictionary) -> bool: return e["seat"] != seat_id))
	for rid: String in _requests.keys():
		if _requests[rid]["seat"] == seat_id:
			_requests.erase(rid)
	changed.emit()


func _propose(seat: Dictionary, ctx: Dictionary, a: Dictionary, msg: Dictionary) -> Dictionary:
	if _waiting.filter(func(e: Dictionary) -> bool: return e["seat"] == seat["id"]).size() >= MAX_WAITING:
		return PlayerActions.refuse("too_many")
	_next += 1
	var pid := "p_%d" % _next
	var keep := {}
	for k in KEPT_KEYS:
		if msg.has(k):
			keep[k] = msg[k]
	var what := str(a.get("ask", PlayerEdits.describe(a))) # an attack's result is not told before the DM confirms it
	# A level-up is the character's, not the map's: it outlives a map change.
	var on_map: bool = ctx["creature"] != null and a.get("t") != "levelup"
	_waiting.append({"pid": pid, "seat": seat["id"], "name": ctx["who"], "creature": (ctx["creature"] as CreatureState).id
		if on_map else "", "msg": keep, "what": what, "at": Time.get_unix_time_from_system(),
		"at_ms": Time.get_ticks_msec(), "a": a})
	dm_note.emit({"text": "📱 %s asks: %s" % [ctx["who"], what], "kind": &"info", "type": "ask", "seat": seat["id"],
		"name": ctx["who"], "pid": pid, "list": false})
	seat_dirty.emit(str(seat["id"]))
	changed.emit()
	return {"ok": true, "pid": pid}


## For PlayerProposals: the context of a seat's actions, a waiting request taken off the list, an action applied (into
## the undo ring), a request decided.
func context(seat: Dictionary) -> Dictionary:
	return _ctx(seat)


func take(pid: String) -> Dictionary:
	return _take(pid)


func find(pid: String) -> Dictionary:
	for e in _waiting:
		if e["pid"] == pid:
			return e
	return {}


func apply_action(seat: Dictionary, ctx: Dictionary, a: Dictionary, approved: bool, placed: MapEffect = null) -> Dictionary:
	return _apply(seat, ctx, a, approved, placed)


func decide(e: Dictionary, status: String, why: String = "") -> void:
	_decided(e, status, why)


## A change the DM made for a phone (a level-up taken in the wizard) goes into the seat's undo ring.
func note_change(seat: Dictionary, name: String, what: String, undo_entry: Dictionary, approved: bool = true) -> void:
	_next += 1
	_changes.append({"uid": "u_%d" % _next, "seat": seat["id"], "name": name, "what": what, "text": "%s: %s" % [dm_name(seat, name), what],
		"undo": undo_entry, "at": Time.get_unix_time_from_system(), "status": "applied", "approved": approved, "death_turn": "",
		"step": _history.settle() if _history != null else 0})
	var mine := _changes.filter(func(e: Dictionary) -> bool: return e["seat"] == seat["id"])
	if mine.size() > RING:
		_changes.erase(mine[0])
	changed.emit()


func _apply(seat: Dictionary, ctx: Dictionary, a: Dictionary, approved: bool, placed: MapEffect = null) -> Dictionary:
	if _history != null:
		if placed != null:
			_history.join_last()
		elif _history.settle() > 0 and a.get("t") == "attack":
			_history.join_last() # its roll and its damage are one step
	if enc != null:
		enc.log_source = "player:%s" % seat["id"]
	var r := PlayerEdits.apply(ctx, a) if placed == null else PlayerSpells.apply_cast(ctx, a, placed)
	if enc != null:
		enc.log_source = ""
	if not r["ok"]:
		return r
	var what := str(r.get("what", PlayerEdits.describe(a)))
	var c: CreatureState = ctx["creature"]
	if a.get("t") == "condition" and bool(a.get("on", false)) and c != null and c.has_condition(str(a["name"])):
		(_own.get_or_add(c.id, {}) as Dictionary)[str(a["name"])] = true
	if a.get("t") == "death" and not bool(a.get("announced", false)):
		_death_event(seat, ctx, a, int(r["roll"]), PlayerEdits.death_text(int(r["roll"]), str(r["result"])))
	var step := _history.settle() if _history != null else 0
	if r.has("undo"):
		_next += 1
		_changes.append({"uid": "u_%d" % _next, "seat": seat["id"], "name": ctx["name"], "what": what,
			"text": "%s: %s" % [ctx["who"], what], "undo": r["undo"], "at": Time.get_unix_time_from_system(),
			"status": "applied", "approved": approved, "death_turn": str(a.get("turn", "")), "effect": str(r.get("effect", "")),
			"step": step})
		var mine := _changes.filter(func(e: Dictionary) -> bool: return e["seat"] == seat["id"])
		if mine.size() > RING:
			_changes.erase(mine[0])
	if a.get("t") == "end_turn" and (str(a.get("ready", "")) != "" or bool(a.get("delay", false))):
		dm_note.emit({"text": "📱 %s %s" % [ctx["who"], what], "kind": &"info", "type": "turn", "seat": seat["id"],
			"name": ctx["who"]})
	changed.emit()
	return {"ok": true}


func _cancel(seat: Dictionary, msg: Dictionary) -> Dictionary:
	var pid := PlayerActions.text_of(msg.get("pid"))
	for e in _waiting:
		if e["pid"] == pid and e["seat"] == seat["id"]:
			_waiting.erase(e)
			_decided(e, "cancelled", "")
			return {"ok": true}
	return PlayerActions.refuse("not_waiting")


## A death save from the phone (the table rolls it, or a real d20): in a fight on the creature's own turn and once a
## turn; out of a fight, or with the seat's death saves on "ask me", the DM confirms it first. A natural 20 brings the
## character back with 1 HP: healing, so it waits for the DM unless the seat may apply damage and healing itself.
func _death_save(seat: Dictionary, ctx: Dictionary, m: Dictionary) -> Dictionary:
	if bool(seat.get("locked", false)):
		return PlayerActions.refuse("locked")
	var manual: Variant = m.get("manual")
	var d20: Variant = 0
	if manual != null:
		d20 = PlayerEdits.whole((manual as Dictionary).get("d20"), 1, 20) if typeof(manual) == TYPE_DICTIONARY else null
		if d20 == null:
			return PlayerActions.refuse("bad_request")
	var a := PlayerEdits.check(ctx, {"t": "death", "d20": d20, "vis": m.get("vis", "public"), "real": manual != null})
	if not a["ok"]:
		return a
	var policy := PlayerPolicy.of(seat)
	if str(policy["death_saves"]) == PlayerPolicy.OFF:
		return PlayerActions.refuse("not_allowed")
	if _death_waits(str(seat["id"])):
		var no := PlayerActions.refuse("too_many")
		no["msg"] = "Your death save is waiting for the DM."
		return no
	if _waiting.filter(func(e: Dictionary) -> bool: return e["seat"] == seat["id"]).size() >= MAX_WAITING:
		return PlayerActions.refuse("too_many")
	if not enc.initiative.in_combat:
		return _propose(seat, ctx, a, a)
	var c: CreatureState = ctx["creature"]
	var active := enc.initiative.get_active()
	if active == null or active.id != c.id:
		var no := PlayerActions.refuse("not_your_turn")
		no["msg"] = "A death save is rolled at the start of your turn."
		return no
	var turn := _turn_key()
	if _death_turns.get(c.id) == turn:
		return PlayerActions.refuse("rolled")
	_death_turns[c.id] = turn
	a["turn"] = turn
	if str(policy["death_saves"]) == PlayerPolicy.APPROVE:
		return _propose(seat, ctx, a, a)
	if int(a["d20"]) == 0:
		a["d20"] = rng.randi_range(1, 20) if rng != null else randi_range(1, 20)
	if int(a["d20"]) == 20 and str(policy["hp"]) != PlayerPolicy.APPLY:
		_death_event(seat, ctx, a, 20, "natural 20: the DM confirms you are back with 1 HP")
		a["announced"] = true
		return _propose(seat, ctx, a, a)
	return _apply(seat, ctx, a, false)


## The death save's roll for the phones (DM-only ones to the roller, and to the DM's list).
func _death_event(seat: Dictionary, ctx: Dictionary, a: Dictionary, die: int, detail: String) -> void:
	var name := str(ctx["name"])
	var vis := str(a["vis"])
	var real := bool(a.get("real", false))
	var ev := {"by": {"seat": seat["id"], "name": name}, "label": "Death save", "expr": "1d20", "total": die,
		"detail": ("real d20 · " if real else "") + detail, "crit": die == 20, "fumble": die == 1, "vis": vis, "manual": real}
	event_out.emit("roll", ev, "" if vis == "public" else str(seat["id"]), true)
	if vis == "dm":
		dm_note.emit({"text": "🎲 %s, for you only: death save %d (%s)" % [ctx["who"], die, ev["detail"]], "kind": &"info",
			"type": "roll", "seat": seat["id"], "name": name})


func _death_waits(seat_id: String) -> bool:
	return _waiting.any(func(e: Dictionary) -> bool: return e["seat"] == seat_id and e["msg"].get("t") == "death")


func _turn_key() -> String:
	var active := enc.initiative.get_active() if enc != null else null
	return "%d:%s" % [enc.initiative.round_number if enc != null else 0, active.id if active != null else ""]


## The conditions a phone gave a creature stay its own only while they last.
func _on_creature_changed(c: CreatureState, what: StringName) -> void:
	if what != &"conditions" or not _own.has(c.id):
		return
	var own: Dictionary = _own[c.id]
	for name: String in own.keys():
		if not c.has_condition(name):
			own.erase(name)
	if own.is_empty():
		_own.erase(c.id)


func _decided(e: Dictionary, status: String, why: String) -> void:
	var text: String = {"approved": "The DM approved: %s.", "denied": "The DM declined: %s.", "cancelled": "Cancelled: %s.",
		"expired": "Not applied: %s.", "failed": "Not applied: %s."}[status] % e["what"]
	if status == "approved" and e["a"].get("t") == "attack":
		text = "⚔ " + str(e["a"]["public"])
	if why != "":
		text += " " + why
	event_out.emit("proposal", {"pid": e["pid"], "status": status, "what": e["what"], "text": text}, str(e["seat"]), true)
	seat_dirty.emit(str(e["seat"]))
	changed.emit()


func _take(pid: String) -> Dictionary:
	for e in _waiting:
		if e["pid"] == pid:
			_waiting.erase(e)
			return e
	return {}


func _ctx(seat: Dictionary) -> Dictionary:
	var cid := str(seat.get("character_id", ""))
	var creature := _ctx_creature(seat)
	var rec: Dictionary = record_source.call(cid, creature) if record_source.is_valid() else {}
	var name := creature.name if creature != null else Coerce.to_str(rec.get("name"), "")
	var shown := name if name != "" else _name_of(seat)
	var own: Array = (_own.get(creature.id, {}) as Dictionary).keys() if creature != null else []
	return {"enc": enc, "sync": sync, "creature": creature, "cid": cid, "rec": rec, "name": shown, "who": dm_name(seat, shown),
		"own": own, "rng": rng, "seat_id": str(seat.get("id", "")), "hp_rolls": spells.hp_rolls,
		"tracker": session.get("spells") if session != null else null,
		"turns": session.get("turns") if session != null else null,
		"diagonal": int(session.call("get_diagonal_rule")) if session != null else TabletopPathfinder.DiagonalRule.FIVE_TEN_FIVE}


func _ctx_creature(seat: Dictionary) -> CreatureState:
	var cid := str(seat.get("character_id", ""))
	return sync.creature_for(cid) if sync != null and enc != null else null


## A name for the DM's lists: the character's, with its player when the seat names one (names repeat).
static func dm_name(seat: Dictionary, name: String) -> String:
	var who := str(seat.get("player_label", ""))
	return name if who == "" else "%s (%s)" % [name, who]


func _name_of(seat: Dictionary) -> String:
	var cid := str(seat.get("character_id", ""))
	var c: CreatureState = sync.creature_for(cid) if sync != null and enc != null else null
	if c != null:
		return c.name
	var n := str(seat.get("name", ""))
	return n if n != "" else "Player"
