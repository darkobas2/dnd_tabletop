class_name PlayerProposals
extends RefCounted

## The phones' casts and level-ups waiting for the DM: limits, ghosts (decision D28), Adjust and the DM's Review….

var desk: PlayerDesk
## character id -> {"<level>:<class>": the die the table rolled} (kept in the character file too)
var hp_rolls := {}
var enc: EncounterState = null

var _adjusting := {}   # effect id -> {pid, who, spell}: the DM places that request's area


func _init(p_desk: PlayerDesk) -> void:
	desk = p_desk


func clear() -> void:
	hp_rolls.clear()
	_adjusting.clear()


func bind(p_enc: EncounterState) -> void:
	if enc == p_enc:
		return
	if enc != null and enc.effect_added.is_connected(_on_effect_added):
		enc.effect_added.disconnect(_on_effect_added)
	enc = p_enc
	_adjusting.clear()
	if enc != null:
		enc.effect_added.connect(_on_effect_added)


## {} to go on, a refusal, or the ack of the same prepare already waiting: two aimed casts per seat, casts within the
## slots their waiting ones leave, prepared spells within the count, one level-up.
func limit(seat: Dictionary, a: Dictionary) -> Dictionary:
	var mine := desk.pending_for(str(seat["id"]))
	match str(a.get("t", "")):
		"cast":
			if bool(a.get("aimed", false)) and mine.filter(func(p: Dictionary) -> bool: return bool(p.get("aimed", false))).size() \
					>= PlayerSpells.MAX_AIMED:
				var no := PlayerActions.refuse("too_many")
				no["msg"] = "Two of your spells wait for the DM already."
				return no
			var opt: Dictionary = a.get("option", {})
			var left := int(a.get("left", -1))
			if left >= 0 and mine.filter(func(p: Dictionary) -> bool:
					return p.get("kind") == "cast" and same_option(p.get("option", {}), opt)).size() >= left:
				var none := PlayerActions.refuse("none_left")
				none["msg"] = "Your casts waiting for the DM use %s." % _slot_words(opt)
				return none
		"prepare":
			var same_class := mine.filter(func(p: Dictionary) -> bool: return p.get("kind") == "prepare" and p.get("class") == a.get("class"))
			for p: Dictionary in same_class:
				if p.get("spell") == a.get("spell") and p.get("on") == a.get("on"):
					return {"ok": true, "pid": p["pid"]}
			var adding := same_class.filter(func(p: Dictionary) -> bool: return bool(p.get("on", false))).size()
			if bool(a.get("on", false)) and (a.get("after", []) as Array).size() + adding > int(a.get("count", 0)):
				var full := PlayerActions.refuse("full")
				full["msg"] = "With the ones waiting for the DM you have prepared as many as you can."
				return full
		"levelup":
			if mine.any(func(p: Dictionary) -> bool: return p.get("kind") == "levelup"):
				return PlayerActions.refuse("levelup_waits")
	return {}


## True when two casts spend the same: a slot of one level, a pact slot, or one level's Mystic Arcanum.
static func same_option(a: Variant, b: Variant) -> bool:
	if typeof(a) != TYPE_DICTIONARY or typeof(b) != TYPE_DICTIONARY or str(a.get("kind", "")) != str(b.get("kind", "")):
		return false
	return str(a.get("kind", "")) == "pact" or int(a.get("level", -1)) == int(b.get("level", -2))


static func _slot_words(opt: Dictionary) -> String:
	match str(opt.get("kind", "")):
		"pact":
			return "every pact slot left"
		"arcanum":
			return "your %s-level Mystic Arcanum" % SpellMath.ordinal(int(opt.get("level", 0)))
	return "every %s-level slot left" % SpellMath.ordinal(int(opt.get("level", 0)))


## What the caster's phone shows of a waiting request: a cast's slot and template (D28: the caster's own), a prepared
## spell, a level-up's level.
func pending_extra(e: Dictionary) -> Dictionary:
	var a: Dictionary = e.get("a", {})
	match str(a.get("t", "")):
		"cast":
			var out := {"spell": str(a.get("spell", "")), "aimed": bool(a.get("aimed", false)), "option": a.get("option", {})}
			if not (a.get("area", {}) as Dictionary).is_empty():
				out["area"] = a["area"]
			return out
		"prepare":
			return {"spell": str(a.get("spell", "")), "class": str(a.get("class", "")), "on": bool(a.get("on", false))}
		"levelup":
			return {"level": int(a.get("level", 0))}
	return {}


## What the DM's lists show of a waiting request: a cast's spell, caster and template; a level-up's level and warnings.
func waiting_extra(e: Dictionary) -> Dictionary:
	var a: Dictionary = e.get("a", {})
	match str(a.get("t", "")):
		"cast":
			return {"spell": str(a.get("spell", "")), "spell_name": str(a.get("name", "")), "level": int(a.get("level", 0)),
				"area": a.get("area", {}), "aimed": bool(a.get("aimed", false)), "caster": str(e.get("creature", "")),
				"warnings": Array(a.get("warnings", PackedStringArray()))}
		"levelup":
			return {"level": int(a.get("level", 0)), "warnings": Array(a.get("warnings", PackedStringArray())),
				"summary": str(a.get("summary", ""))}
	return {}


## The phone's level-up wizard asks what its next level offers (PlayerLevelUp.plan_for): {ok, plan} or a refusal.
func levelup_plan(seat: Dictionary, msg: Dictionary) -> Dictionary:
	if bool(seat.get("locked", false)):
		return PlayerActions.refuse("locked")
	if str(PlayerPolicy.of(seat)["levelup"]) == PlayerPolicy.OFF:
		return PlayerActions.refuse("not_allowed")
	return PlayerLevelUp.plan_for(desk.context(seat), msg)


## The DM places a waiting cast's area anew: {ok, effect (to place; the cast happens once it lands), aim (only its
## direction: a cone or line from the caster), msg}.
func adjust(pid: String) -> Dictionary:
	var e := desk.find(pid)
	var a: Dictionary = e.get("a", {})
	if e.is_empty() or a.get("t") != "cast":
		return {"ok": false, "msg": "That request is no longer waiting."}
	var area: Dictionary = a.get("area", {})
	if area.is_empty() or not bool(a.get("aimed", false)):
		return {"ok": false, "msg": "%s goes around its caster: accept or reject it." % a.get("name", "")}
	var seat := desk.seats.get_seat(str(e["seat"]))
	var rec: Dictionary = desk.context(seat).get("rec", {}) if not seat.is_empty() else {}
	var ghost := PlayerSpells.effect_of(area, str(a.get("name", "")))
	var fx := SpellMath.make_effect(PlayerSpells.db_of(rec).spell(str(a["spell"])), {}, ghost.get_center())
	if fx == null:
		return {"ok": false, "msg": "That spell has no area."}
	fx.extra.erase(MapEffect.SPELL_KEY)
	fx.name = str(a.get("name", fx.name))
	fx.rotation = ghost.rotation
	for id: String in _adjusting.keys():
		if _adjusting[id]["pid"] == pid:
			_adjusting.erase(id)
	_adjusting[fx.id] = {"pid": pid, "who": str(e["name"]), "spell": fx.name}
	desk.changed.emit()
	return {"ok": true, "effect": fx, "aim": bool(a.get("from_self", false)) and fx.is_directional(), "msg": ""}


## True while the DM places [param pid]'s area.
func is_adjusting(pid: String) -> bool:
	return _adjusting.values().any(func(x: Dictionary) -> bool: return x["pid"] == pid)


## The waiting casts' templates for the DM's tables: [{pid, label ("Mira – Fireball (3rd)"), effect (a MapEffect drawn
## from the phone's template), caster, adjusting (the DM began placing it anew)}].
func ghosts() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for w in desk.waiting():
		var area: Dictionary = w.get("area", {}) if typeof(w.get("area")) == TYPE_DICTIONARY else {}
		if w.get("action") != "cast" or area.is_empty():
			continue
		var c := enc.get_creature(str(w.get("caster", ""))) if enc != null else null
		var lvl := int(w.get("level", 0))
		var label := "%s – %s (%s)" % [c.name if c != null else str(w["name"]), w.get("spell_name", ""),
			"cantrip" if lvl == 0 else SpellMath.ordinal(lvl)]
		out.append({"pid": w["id"], "label": label, "effect": PlayerSpells.effect_of(area, label, str(w.get("caster", ""))),
			"caster": str(w.get("caster", "")), "adjusting": is_adjusting(str(w["id"]))})
	return out


## A waiting level-up for the DM's wizard: {ok, seat, character_id, class, subclass, hp, picks, note} ({ok: false, msg}).
func review(pid: String) -> Dictionary:
	var e := desk.find(pid)
	var a: Dictionary = e.get("a", {})
	if e.is_empty() or a.get("t") != "levelup":
		return {"ok": false, "msg": "That request is no longer waiting."}
	var seat := desk.seats.get_seat(str(e["seat"]))
	if seat.is_empty():
		return {"ok": false, "msg": "%s has no seat any more." % e["name"]}
	return {"ok": true, "seat": str(seat["id"]), "character_id": str(seat["character_id"]), "class": str(a["class"]),
		"subclass": str(a.get("subclass", "")), "hp": a["hp"], "picks": a["picks"],
		"note": "%s sent this level-up from the phone; change anything before you take it." % e["name"]}


## The DM took the level in the wizard for request [param pid] of [param seat_id] ([param text]: the wizard's log line):
## approved (the phone is told also when the request went meanwhile) and among the seat's changes with Undo.
func taken(pid: String, text: String, seat_id: String = "") -> void:
	var e := desk.take(pid)
	var seat := desk.seats.get_seat(str(e.get("seat", seat_id)))
	if not e.is_empty():
		desk.decide(e, "approved")
	elif not seat.is_empty():
		desk.event_out.emit("notice", {"text": "The DM applied your level-up: %s." % PlayerLevelUp.what_of(text), "level": "good"},
			str(seat["id"]), true)
		desk.seat_dirty.emit(str(seat["id"]))
	if seat.is_empty():
		return
	var ctx := desk.context(seat)
	var sync: CharacterSync = ctx["sync"]
	if sync != null and str(ctx["cid"]) != "":
		desk.note_change(seat, str(ctx["name"]), PlayerLevelUp.what_of(text),
			PlayerLevelUp.level_undo(str(ctx["cid"]), sync.live_record(str(ctx["cid"]))))


func _on_effect_added(e: MapEffect) -> void:
	if _adjusting.has(e.id):
		_accept_placed.call_deferred(e.id, _adjusting[e.id])


## The DM placed an adjusted area: the request is cast with it (checked again, the DM's relaxations included); the DM
## hears when it no longer waited or failed, and what the check warns about.
func _accept_placed(effect_id: String, info: Dictionary) -> void:
	_adjusting.erase(effect_id)
	var placed := enc.get_effect(effect_id) if enc != null else null
	if placed == null:
		return
	var w := desk.take(str(info["pid"]))
	if w.is_empty():
		_tell_dm("%s: %s was no longer waiting (taken back or expired), so nothing was cast; the area stays on the map."
			% [info["who"], info["spell"]])
		return
	var seat := desk.seats.get_seat(str(w["seat"]))
	if seat.is_empty():
		desk.decide(w, "failed")
		_tell_dm("%s has no seat any more: %s was not cast." % [w["name"], info["spell"]])
		return
	var ctx := desk.context(seat)
	ctx["dm"] = true
	var a := PlayerEdits.check(ctx, w["msg"])
	var fresh := PlayerDesk.fresh_warnings(w, a)
	if a["ok"]:
		a = desk.apply_action(seat, ctx, a, true, placed)
	if not a["ok"]:
		desk.decide(w, "failed", str(a.get("msg", "")))
		_tell_dm("%s: %s was not cast — %s" % [w["name"], info["spell"], a.get("msg", "")])
		return
	desk.decide(w, "approved")
	if not fresh.is_empty():
		_tell_dm("%s: %s — ⚠ %s" % [w["name"], w["what"], "; ".join(fresh)])


func _tell_dm(text: String) -> void:
	desk.dm_note.emit({"text": text, "kind": &"warning", "type": "note"})
