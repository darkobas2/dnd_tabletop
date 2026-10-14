class_name PlayerSpells
extends RefCounted

## A phone's casts and prepared spells, checked against the character's own data, and the Spells tab's sheet part.

const MAX_ID := 64
## Waiting casts with an area a seat may have at once.
const MAX_AIMED := 2
## Creatures a cast may name (a spell's own count limits it further).
const MAX_TARGETS := 24
const STATE_KEYS: PackedStringArray = ["slots_used", "pact_used", "arcanum_used"]
const PREPARED_PREFIX := "prepared:"


## {ok, t: "cast", spell, name, level, option, left, class, area, aimed, from_self, concentration, warnings} or a refusal;
## with ctx["dm"] (the DM approves it) a spent slot and the range only warn. A spell aimed at creatures (SpellMath.targets_of)
## needs msg.targets and adds {targets, hits, text, public}: the saves or spell attacks rolled now (SpellTargets).
static func check_cast(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	var rec: Dictionary = ctx.get("rec", {})
	if rec.is_empty():
		return PlayerActions.refuse("no_sheet")
	var c: CreatureState = ctx.get("creature")
	if c != null and (c.is_dead() or _incapacitated(c)):
		return PlayerActions.refuse("cannot_act")
	var db := db_of(rec)
	var sid := PlayerActions.text_of(msg.get("spell")).left(MAX_ID)
	var spell := db.spell(sid)
	if sid == "" or spell.is_empty():
		return PlayerActions.refuse("bad_spell")
	var model := CharacterModel.new(rec, db)
	var ready := ready_entry(model, sid)
	if ready.is_empty() or str(ready["kind"]) == "spellbook":
		return PlayerActions.refuse("not_ready")
	var wanted := option_of(msg)
	var option := {}
	for o in SpellMath.cast_options(model, spell):
		if str(o["kind"]) == str(wanted.get("kind", "")) and int(o["level"]) == int(wanted.get("level", -1)):
			option = o
	if option.is_empty() or (str(ready["kind"]) == "ritual" and str(option["kind"]) != "ritual"):
		return PlayerActions.refuse("bad_option")
	var by_dm := bool(ctx.get("dm", false))
	var warnings := PackedStringArray()
	if str(option.get("warning", "")) != "":
		if not by_dm:
			var no := PlayerActions.refuse("bad_option")
			no["msg"] = "Not as a ritual: %s." % option["warning"]
			return no
		warnings.append(str(option["warning"]))
	if int(option["left"]) == 0:
		if not by_dm:
			return PlayerActions.refuse("none_left")
		warnings.append("no %s left" % SpellMath.option_label(option).get_slice(" (", 0).to_lower())
	var level := maxi(Coerce.to_int(spell.get("level"), 0), int(option["level"]))
	var out := {"ok": true, "t": "cast", "spell": sid, "name": str(spell.get("name", sid)), "level": level,
		"option": {"kind": str(option["kind"]), "level": int(option["level"])}, "left": int(option["left"]), "class": str(ready.get("class", "")),
		"area": {}, "aimed": false, "concentration": Coerce.to_bool(spell.get("concentration"), false)}
	var enc: EncounterState = ctx.get("enc")
	var tracker: SpellTracker = ctx.get("tracker")
	if tracker != null and c != null:
		warnings.append_array(tracker.turn_warnings(c.id, spell, out["option"], db))
	var turns: TurnEconomy = ctx.get("turns")
	if turns != null and c != null:
		warnings.append_array(turns.cast_warnings(c.id, str(spell.get("cast", "action"))))
	var area := SpellMath.area_of(spell)
	if not area.is_empty() and c != null and enc != null and enc.geometry != null:
		var placed := place(ctx, spell, area, msg.get("area"), by_dm)
		if not placed["ok"]:
			return placed
		out["area"] = placed["area"]
		out["aimed"] = bool(placed["aimed"])
		out["from_self"] = bool(area["self"])
		warnings.append_array(placed.get("warnings", PackedStringArray()))
	if not SpellMath.targets_of(spell, level).is_empty() and c != null and enc != null:
		var aimed_at := _targets(ctx, msg, model, spell, level, str(ready.get("class", "")), by_dm)
		if not aimed_at["ok"]:
			return aimed_at
		warnings.append_array(aimed_at["warnings"])
		for k: String in ["targets", "hits", "text", "public"]:
			out[k] = aimed_at[k]
	out["warnings"] = warnings
	return out


## The creatures a targeted spell is cast at (msg.targets) and its save or spell attack rolled for each: {ok, targets,
## hits, text, public, warnings} or a refusal. On approval (ctx.rolled: the request) the rolls made when the phone asked
## are kept.
static func _targets(ctx: Dictionary, msg: Dictionary, model: CharacterModel, spell: Dictionary, level: int, class_id: String,
		by_dm: bool) -> Dictionary:
	var enc: EncounterState = ctx.get("enc")
	var c: CreatureState = ctx.get("creature")
	var given: Array = msg.get("targets") if typeof(msg.get("targets")) == TYPE_ARRAY else []
	var picked := SpellTargets.pick(enc, c, spell, level, given.slice(0, MAX_TARGETS), by_dm)
	if not picked["ok"]:
		return picked
	var ids: Array = Array(picked["ids"])
	var out := {"ok": true, "targets": ids, "warnings": picked["warnings"]}
	var prior: Dictionary = ctx.get("rolled", {})
	if str(prior.get("spell", "")) == str(spell.get("id", "")) and typeof(prior.get("hits")) == TYPE_ARRAY:
		out["hits"] = (prior["hits"] as Array).filter(func(h: Dictionary) -> bool: return str(h.get("id", "")) in ids)
		out["text"] = str(prior.get("text", ""))
		out["public"] = str(prior.get("public", ""))
		return out
	var sc := SpellMath.casting_for(model, str(spell.get("id", "")), class_id)
	var exh := model.exhaustion_effects()
	var rng: RandomNumberGenerator = ctx.get("rng")
	out.merge(SpellTargets.roll(enc, c, spell, level, ids, {"dc": int(sc.get("save_dc", 10)), "attack": int(sc.get("attack", 0)),
		"penalty": int(exh.get("d20_penalty", 0)), "exhaustion": exh, "ruleset": model.db.id}, rng))
	return out


## The template of [param spell]'s [param area] where the phone put it ([param given]: {center: [x, y], rotation}), placed
## by the rules data's shape and range: {ok, area, aimed, warnings}.
static func place(ctx: Dictionary, spell: Dictionary, area: Dictionary, given: Variant, by_dm: bool) -> Dictionary:
	var enc: EncounterState = ctx.get("enc")
	var c: CreatureState = ctx.get("creature")
	var geo := enc.geometry
	var shape := str(area["shape"])
	var radius := int(area["radius"])
	var from_self := bool(area["self"])
	var n := c.get_footprint()
	var caster := Vector2(c.position) + Vector2.ONE * (n * 0.5)
	var g: Dictionary = given if typeof(given) == TYPE_DICTIONARY else {}
	var rot: Variant = _number(g.get("rotation"))
	var center := caster
	var aimed := true
	var warnings := PackedStringArray()
	if shape == MapEffect.EMANATION or (from_self and shape == "circle"):
		aimed = false
	elif from_self and shape in ["cone", "line"]:
		if rot == null:
			return PlayerActions.refuse("bad_area")
	else:
		var p: Variant = g.get("center")
		if typeof(p) != TYPE_ARRAY or (p as Array).size() != 2 or _number(p[0]) == null or _number(p[1]) == null:
			return PlayerActions.refuse("bad_area")
		center = MapEffect.snapped_center(shape, radius, Vector2(float(p[0]), float(p[1])))
		if center.x < 0.0 or center.y < 0.0 or center.x > geo.cols or center.y > geo.rows:
			return PlayerActions.refuse("outside")
		if shape in ["cone", "line"] and rot == null:
			return PlayerActions.refuse("bad_area")
		var problem := ""
		if from_self:
			if not touches(c, shape, radius, center):
				problem = "the %s must start next to %s" % [str(area.get("kind", shape)), c.name]
		else:
			var reach := Coerce.to_int(spell.get("range_ft"), -1)
			var ft := distance_ft(c, center, int(ctx.get("diagonal", TabletopPathfinder.DiagonalRule.FIVE_TEN_FIVE)))
			if reach >= 0 and ft > reach:
				problem = "%d ft away; the range is %d ft" % [ft, reach]
		if problem != "":
			if not by_dm:
				var no := PlayerActions.refuse("out_of_range")
				no["msg"] = "Out of range: %s." % problem
				return no
			warnings.append(problem)
	var e := MapEffect.create(str(spell.get("name", "Spell")), shape if shape != MapEffect.EMANATION else "circle", center, radius,
		SpellMath.color_of(spell), 0.35, SpellMath.animation_of(spell), fposmod(float(rot), 360.0) if rot != null else 0.0)
	e.width = int(area["width"])
	if shape == MapEffect.EMANATION:
		e.anchor_to(c)
		e.radius = radius
	return {"ok": true, "area": area_entry(e), "aimed": aimed, "warnings": warnings}


## What the phone and the DM draw of a template: {shape, center [x, y] (cells), radius, width, rotation, color, footprint}.
static func area_entry(e: MapEffect) -> Dictionary:
	var c := e.get_center()
	return {"shape": e.shape, "center": [_num(c.x), _num(c.y)], "radius": e.radius, "width": e.width, "rotation": _num(e.rotation),
		"color": e.color, "footprint": e.anchor_size if e.shape == MapEffect.EMANATION else 1}


## A MapEffect drawn from [param area] (area_entry()) and named [param effect_name] (a ghost or the DM's adjustable copy).
static func effect_of(area: Dictionary, effect_name: String, anchor_id: String = "") -> MapEffect:
	var shape := str(area.get("shape", "circle"))
	var p: Array = area.get("center", [0, 0]) if typeof(area.get("center")) == TYPE_ARRAY else [0, 0]
	var e := MapEffect.create(effect_name, shape if shape != MapEffect.EMANATION else "circle", Vector2(Coerce.to_float(p[0], 0.0),
		Coerce.to_float(p[1], 0.0)), Coerce.to_int(area.get("radius"), 1), Coerce.to_str(area.get("color"), "#ff4500"), 0.35, "",
		Coerce.to_float(area.get("rotation"), 0.0))
	e.width = Coerce.to_int(area.get("width"), 1)
	if shape == MapEffect.EMANATION:
		e.shape = MapEffect.EMANATION
		e.anchor_id = anchor_id
		e.anchor_size = clampi(Coerce.to_int(area.get("footprint"), 1), 1, 4)
	return e


## Feet from [param c]'s space to the point [param p] (cells) with the table's diagonal rule: 5-10-5 counts every second
## diagonal square as 10 ft.
static func distance_ft(c: CreatureState, p: Vector2, rule: int) -> int:
	var n := float(c.get_footprint())
	var x0 := float(c.position.x)
	var y0 := float(c.position.y)
	var dx := ceili(maxf(0.0, maxf(x0 - p.x, p.x - (x0 + n))) - 0.001)
	var dy := ceili(maxf(0.0, maxf(y0 - p.y, p.y - (y0 + n))) - 0.001)
	var diag := mini(dx, dy)
	if rule == TabletopPathfinder.DiagonalRule.FIVE_FEET:
		return 5 * maxi(dx, dy)
	return 5 * (maxi(dx, dy) + floori(diag * 0.5))


## A cube or sphere from the caster: it must touch the caster's space.
static func touches(c: CreatureState, shape: String, radius: int, center: Vector2) -> bool:
	var half := radius * 0.5 if shape == "cube" else float(radius)
	var n := float(c.get_footprint())
	var gx := maxf(0.0, maxf(c.position.x - (center.x + half), (center.x - half) - (c.position.x + n)))
	var gy := maxf(0.0, maxf(c.position.y - (center.y + half), (center.y - half) - (c.position.y + n)))
	return gx < 0.01 and gy < 0.01


## Casts it (the DM accepted, or the seat may cast at once): the slot is spent and Concentration starts through
## SpellTracker; the area goes where the phone put it ([param placed]: the DM placed it already); the targets' damage and
## conditions land (SpellTargets.apply). {ok, undo, effect}.
static func apply_cast(ctx: Dictionary, a: Dictionary, placed: MapEffect = null) -> Dictionary:
	var tracker: SpellTracker = ctx.get("tracker")
	var sync: CharacterSync = ctx.get("sync")
	var enc: EncounterState = ctx.get("enc")
	var c: CreatureState = ctx.get("creature")
	var cid := str(ctx.get("cid", ""))
	if tracker == null or sync == null or cid == "":
		return PlayerActions.refuse("no_sheet")
	var before := sync.live_record(cid)
	var held := PlayerEdits.held(ctx) if bool(a.get("concentration", false)) else {}
	var r := tracker.cast({"character_id": cid, "spell": a["spell"], "option": a["option"], "class": a.get("class", "")})
	var ids: Array = []
	var e: MapEffect = r.get("effect")
	if bool(r.get("ok", false)) and e != null and c != null and enc != null:
		if bool(r.get("placed", false)):
			ids.append(e.id)
		elif placed != null and enc.get_effect(placed.id) != null:
			enc.update_effect(placed.id, {MapEffect.SPELL_KEY: e.spell()}, false)
			ids.append(placed.id)
		elif not (a.get("area", {}) as Dictionary).is_empty():
			var area: Dictionary = a["area"]
			var at := effect_of(area, e.name)
			e.set_center(at.get_center() if bool(a.get("aimed", true)) else Vector2(c.position) + Vector2.ONE * (c.get_footprint() * 0.5))
			e.rotation = at.rotation
			if enc.add_effect(e):
				ids.append(e.id)
	if not bool(r.get("ok", false)):
		var no := PlayerActions.refuse("no_sheet")
		no["msg"] = "Not cast: %s" % r.get("error", "")
		return no
	var hit: Array = SpellTargets.apply(enc, a.get("hits", [])) if enc != null and typeof(a.get("hits")) == TYPE_ARRAY else []
	var after := sync.live_record(cid)
	var info: Dictionary = r.get("info", {})
	var undo := {"kind": "cast", "character": cid, "creature": c.id if c != null else "", "before": spent_state(before),
		"after": spent_state(after), "effects": ids, "cast_id": str(info.get("cast_id", "")), "spell": str(a.get("name", ""))}
	if not hit.is_empty():
		undo["targets"] = hit
	if not held.is_empty():
		var gone: Array = (held["effects"] as Array).filter(func(d: Dictionary) -> bool: return enc.get_effect(str(d.get("id", ""))) == null)
		var now := SpellTracker.concentration_of(after)
		if not gone.is_empty() or str(now.get("cast_id", "")) != str((held["entry"] as Dictionary).get("cast_id", "")):
			undo["ended"] = {"effects": gone, "entry": held["entry"], "character": cid}
	return {"ok": true, "undo": undo, "effect": ids[0] if not ids.is_empty() else ""}


## Takes a cast back while the character's slots still show it: Concentration on it ends, its areas go, the slot comes
## back, its targets get their HP and conditions back (where nothing changed since), and a concentration it ended
## returns. {ok, msg}.
static func undo_cast(ctx: Dictionary, entry: Dictionary) -> Dictionary:
	var u: Dictionary = entry.get("undo", {})
	var sync: CharacterSync = ctx.get("sync")
	var enc: EncounterState = ctx.get("enc")
	var tracker: SpellTracker = ctx.get("tracker")
	var cid := str(u.get("character", ""))
	var live := sync.live_record(cid) if sync != null else {}
	if live.is_empty():
		return {"ok": false, "msg": "The character could not be read."}
	if JSON.stringify(spent_state(live)) != JSON.stringify(u.get("after", {})):
		return {"ok": false, "msg": "%s changed since; nothing was undone." % entry.get("name", "")}
	var c := enc.get_creature(str(u.get("creature", ""))) if enc != null else null
	if tracker != null and str(SpellTracker.concentration_of(live).get("cast_id", "")) == str(u.get("cast_id", "")):
		if c != null and c.has_condition(SpellTracker.CONDITION):
			tracker.end_concentration(c.id, "undone")
		elif c == null:
			tracker.end_character_concentration(cid, sync)
	for id: Variant in u.get("effects", []):
		if enc != null and enc.get_effect(str(id)) != null:
			enc.remove_effect(str(id))
	var err := sync.edit(cid, func(r: Dictionary) -> Dictionary: return with_spent_state(r, u["before"]),
		"Undone: %s %s (from the phone)" % [entry.get("name", ""), entry.get("what", "")])
	if err != OK:
		return {"ok": false, "msg": sync.last_error}
	var back := ""
	var missed := SpellTargets.undo(enc, u.get("targets", [])) if enc != null and typeof(u.get("targets")) == TYPE_ARRAY \
		else PackedStringArray()
	if not missed.is_empty():
		back += "; %s changed since: not undone on them" % ", ".join(missed)
	var ended: Dictionary = u.get("ended", {})
	if not ended.is_empty() and c != null:
		enc.set_condition(c.id, SpellTracker.CONDITION, true)
		back += PlayerEdits.restore_ended(ctx, c, ended)
	return {"ok": true, "msg": back.trim_prefix("; ")}


## The record's spent slots, pact slots and Mystic Arcanum (what a cast spends), as plain values.
static func spent_state(rec: Dictionary) -> Dictionary:
	var st: Dictionary = rec.get("state", {}) if typeof(rec.get("state")) == TYPE_DICTIONARY else {}
	var out := {}
	for k in STATE_KEYS:
		out[k] = JSON.parse_string(JSON.stringify(st.get(k)))
	return out


static func with_spent_state(rec: Dictionary, values: Dictionary) -> Dictionary:
	var out := rec.duplicate(true)
	var st: Dictionary = out.get("state", {}) if typeof(out.get("state")) == TYPE_DICTIONARY else {}
	for k: String in values:
		if values[k] == null:
			st.erase(k)
		else:
			st[k] = Coerce.deep_copy(values[k])
	out["state"] = st
	return out


## {ok, t: "prepare", class, spell, on, name, label, key ("prepared:<class>"), before, after, count, noop} or a refusal:
## a spell the class may prepare, never more than the table allows.
static func check_prepare(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	var rec: Dictionary = ctx.get("rec", {})
	if rec.is_empty():
		return PlayerActions.refuse("no_sheet")
	var on: Variant = msg.get("on")
	var class_id := PlayerActions.text_of(msg.get("class")).left(MAX_ID)
	var sid := PlayerActions.text_of(msg.get("spell")).left(MAX_ID)
	if typeof(on) != TYPE_BOOL or class_id == "" or sid == "":
		return PlayerActions.refuse("bad_request")
	var db := db_of(rec)
	var model := CharacterModel.new(rec, db)
	var sec := prepare_section(model, class_id)
	if sec.is_empty():
		return PlayerActions.refuse("no_prepare")
	var current: Array = (sec["picks"] as Dictionary).get("prepared", [])
	var name := str(db.spell(sid).get("name", CharacterRecord.display_name(sid)))
	var out := {"ok": true, "t": "prepare", "class": class_id, "spell": sid, "on": on, "name": name, "label": str(sec["label"]),
		"key": PREPARED_PREFIX + class_id, "before": current.duplicate(), "after": current.duplicate(), "count": int(sec["part"]["count"]),
		"noop": (sid in current) == on}
	if out["noop"]:
		return out
	if on:
		if not sid in SpellLists.options(db, sec["part"], sec["picks"]):
			return PlayerActions.refuse("not_on_list")
		if current.size() >= int(sec["part"]["count"]):
			return PlayerActions.refuse("full")
		(out["after"] as Array).append(sid)
	else:
		(out["after"] as Array).erase(sid)
	return out


static func apply_prepare(ctx: Dictionary, a: Dictionary) -> Dictionary:
	var sync: CharacterSync = ctx.get("sync")
	var cid := str(ctx.get("cid", ""))
	if sync == null or cid == "":
		return PlayerActions.refuse("no_sheet")
	var after: Array = a["after"]
	var err := sync.edit(cid, func(r: Dictionary) -> Dictionary: return with_prepared(r, str(a["class"]), after),
		"%s %s" % [ctx.get("name", ""), PlayerEdits.describe(a)])
	if err != OK:
		var no := PlayerActions.refuse("no_sheet")
		no["msg"] = "Not saved: %s" % sync.last_error
		return no
	return {"ok": true, "undo": {"kind": "record", "character": cid, "before": {str(a["key"]): a["before"]},
		"after": {str(a["key"]): after}}}


static func with_prepared(rec: Dictionary, class_id: String, ids: Array) -> Dictionary:
	return SpellLists.apply(rec, {class_id: {"prepared": ids.duplicate()}})


## The prepared list of the class [param key] names ("prepared:<class>").
static func prepared_of(rec: Dictionary, key: String) -> Array:
	var spells: Dictionary = rec.get("spells", {}) if typeof(rec.get("spells")) == TYPE_DICTIONARY else {}
	var mine: Variant = spells.get(key.substr(PREPARED_PREFIX.length()))
	var list: Variant = (mine as Dictionary).get("prepared") if typeof(mine) == TYPE_DICTIONARY else null
	return (list as Array).duplicate() if typeof(list) == TYPE_ARRAY else []


## The class's prepared spells as a Spells-editor section: {label, part, picks}; {} when it prepares none from a list.
static func prepare_section(model: CharacterModel, class_id: String) -> Dictionary:
	var secs := SpellLists.sections(model)
	var picks := SpellLists.current(model.data, secs)
	for sec in secs:
		if str(sec["id"]) != class_id or bool(sec["feat"]):
			continue
		for part: Dictionary in sec["parts"]:
			if str(part["key"]) == "prepared":
				return {"label": str(sec["label"]), "part": part, "picks": picks.get(class_id, {})}
	return {}


## The Spells tab's part of the owner's sheet: ruleset, prepared lists, Mystic Arcanum, concentration, the DM's own spells.
static func sheet_part(rec: Dictionary, model: CharacterModel) -> Dictionary:
	var db := model.db
	var prepare: Array = []
	var custom := {}
	for sc in model.spellcasting():
		var sec := prepare_section(model, str(sc["class"]))
		if sec.is_empty():
			continue
		var options := SpellLists.options(db, sec["part"], sec["picks"])
		prepare.append({"class": str(sc["class"]), "label": str(sec["label"]), "count": int(sec["part"]["count"]),
			"from": str(sec["part"]["from"]), "prepared": (sec["picks"] as Dictionary).get("prepared", []), "options": Array(options)})
		for sid in options:
			_note_custom(db, sid, custom)
	for s in SpellMath.ready_spells(model):
		_note_custom(db, str(s["id"]), custom)
	var st: Dictionary = rec.get("state", {}) if typeof(rec.get("state")) == TYPE_DICTIONARY else {}
	var spent: Array = st.get("arcanum_used") if typeof(st.get("arcanum_used")) == TYPE_ARRAY else []
	var arcanum: Array = []
	for lvl in CharacterEdits.arcanum_levels(model):
		arcanum.append({"level": lvl, "used": spent.any(func(v: Variant) -> bool: return Coerce.to_int(v, 0) == lvl)})
	var conc := SpellTracker.concentration_of(rec)
	var info := {}
	if not conc.is_empty():
		info = {"name": Coerce.to_str(conc.get("name"), ""), "spell": Coerce.to_str(conc.get("spell"), ""),
			"level": Coerce.to_int(conc.get("level"), 0)}
		for k: String in ["ends_round", "rounds_left"]:
			if Coerce.to_num(conc.get(k)) != null:
				info[k] = Coerce.to_int(conc[k], 0)
	return {"ruleset": db.id, "prepare": prepare, "arcanum": arcanum, "concentration_info": info, "custom_spells": custom}


## What the phone needs to pick a spell's targets: {kind: "save" | "attack", range_ft, counts (creatures per slot level from
## the spell's own, counts[0] at its level)}; {} for a spell not aimed at creatures.
static func target_part(spell: Dictionary) -> Dictionary:
	var lvl := Coerce.to_int(spell.get("level"), 0)
	var t := SpellMath.targets_of(spell, lvl)
	if t.is_empty():
		return {}
	var counts: Array = []
	for l in range(lvl, 10):
		counts.append(SpellMath.target_count(spell, l))
	return {"kind": t["kind"], "range_ft": t["range_ft"], "counts": counts}


## The ready-spell entry ({id, class, kind}) of [param spell_id], {} when the character does not have it ready.
static func ready_entry(model: CharacterModel, spell_id: String) -> Dictionary:
	for r in SpellMath.ready_spells(model):
		if str(r["id"]) == spell_id:
			return r
	return {}


## {kind, level} from "option" ({kind, level}) or the short form "slot": N.
static func option_of(msg: Dictionary) -> Dictionary:
	var o: Variant = msg.get("option")
	if typeof(o) == TYPE_DICTIONARY:
		var lvl: Variant = PlayerEdits.whole((o as Dictionary).get("level"), 0, 9)
		return {"kind": PlayerActions.text_of(o.get("kind")).left(16), "level": int(lvl) if lvl != null else -1}
	var slot: Variant = PlayerEdits.whole(msg.get("slot"), 1, 9)
	return {"kind": "slot", "level": int(slot)} if slot != null else {}


## "casts Fireball (3rd level)", "casts Fire Bolt (cantrip)", "casts Detect Magic (ritual)", "casts Hideous Laughter
## (1st level) — Goblin fails the DC 13 Wisdom save (7) — Prone, Incapacitated".
static func cast_text(a: Dictionary) -> String:
	var how := "cantrip" if int(a.get("level", 0)) == 0 else "%s level" % SpellMath.ordinal(int(a.get("level", 0)))
	match str((a.get("option", {}) as Dictionary).get("kind", "")):
		"ritual": how = "ritual"
		"pact": how = "pact slot, " + how
		"arcanum": how = "Mystic Arcanum"
	var said := str(a.get("public", "")).trim_prefix(str(a.get("name", "")) + ": ")
	return "casts %s (%s)%s" % [a.get("name", ""), how, " — " + said if said != "" else ""]


static func db_of(rec: Dictionary) -> RulesDB:
	return RulesDB.load_ruleset(Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET))


static func _incapacitated(c: CreatureState) -> bool:
	for cond in ConditionCatalog.INCAPACITATING:
		if c.has_condition(cond):
			return true
	return false


static func _note_custom(db: RulesDB, sid: String, into: Dictionary) -> void:
	var sp := db.spell(sid)
	if into.has(sid) or sp.is_empty() or not Coerce.to_bool(sp.get("custom"), false):
		return
	var out := {}
	for k: String in ["name", "level", "school", "cast", "range", "range_ft", "components", "material", "concentration", "ritual",
			"save", "attack", "area", "rolls", "higher"]:
		if sp.has(k):
			out[k] = sp[k]
	out["duration"] = (sp.get("duration", {}) as Dictionary).get("text", "") if typeof(sp.get("duration")) == TYPE_DICTIONARY else ""
	out["text"] = str(sp.get("text", "")).left(PlayerEdits.MAX_TEXT)
	into[sid] = out


## A finite number a client sent (never a string), else null.
static func _number(v: Variant) -> Variant:
	if typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and is_finite(float(v)) and absf(float(v)) < 1e6):
		return float(v)
	return null


static func _num(f: float) -> Variant:
	var r := roundf(f * 1000.0) / 1000.0
	if r == floorf(r) and absf(r) < 1e9:
		return int(r)
	return r
