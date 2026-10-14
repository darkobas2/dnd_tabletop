extends "res://tests/lib/assertions.gd"

## Spells from the phone over raw sockets (ROADMAP §4 A6): the SRD catalog the app reads, the sheet's spell part, a cast
## waiting for the DM (the slot spent on approval), refusals (unknown, not ready, the wrong slot, none left, down,
## policy off), an aimed area kept for the caster and the DM only (D28) and accepted where the phone put it, the range
## and shapes from the rules data (a cone turning on the caster, a cube touching it, an emanation around it), the DM
## placing the area anew (Adjust), reject, cancel, two aimed casts at most, expiry, the "apply" policy with Undo (a
## concentration a cast ended comes back), prepared spells toggled under their own policy, and a character away from
## the map, casts waiting for the DM counted against the slots (and the DM told of a cast with none left), and a
## prepare waiting for the DM shown once, and a spell aimed at a creature (its spell attack rolled and logged when the
## phone asks, the damage landing as rolled on approval). Every change logged with data.source = player:<seat>.
## Run: godot --headless --path . -s res://tests/net/test_phone_spells.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18955

var S: Node
var PV: Node
var base := ""
## "mira" (2024 wizard 5), "tova" (2024 cleric 5), "ilse" (a wizard on no map) -> character id
var ids := {}
var _did := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	_setup()
	await _test_catalog_and_sheet()
	await _test_targets()
	await _test_cast_waits()
	await _test_refusals()
	await _test_aimed_area()
	await _test_shapes_and_range()
	await _test_adjust()
	await _test_slots_waiting()
	await _test_reject_cancel_limit()
	await _test_apply_and_undo()
	await _test_prepared()
	await _test_prepared_waiting()
	await _test_away()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _setup() -> void:
	base = Fixture.build(self, "spells", false)
	var lib := base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	var db := RulesDB.load_ruleset("srd-5.2.1")
	var mira := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "player": "Ana", "sprite": "Elf_Cleric2.png",
		"species": "elf", "lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1},
		"class": "wizard", "subclass": "evoker", "level": 5,
		"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, db)
	mira["spells"] = {"wizard": {"cantrips": ["fire-bolt", "light", "mage-hand"], "spellbook": ["magic-missile", "shield",
		"burning-hands", "thunderwave", "web", "fireball", "detect-magic", "sleep", "misty-step"],
		"prepared": ["magic-missile", "shield", "burning-hands", "thunderwave", "web", "fireball"]}}
	ids["mira"] = _create(mira)
	var tova := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Tova", "player": "Bo", "sprite": "Aasimar_Cleric.png",
		"species": "human", "background": "acolyte", "class": "cleric", "subclass": "life-domain", "level": 5,
		"scores": {"STR": 10, "DEX": 12, "CON": 14, "INT": 10, "WIS": 15, "CHA": 13}}, db)
	tova["spells"] = {"cleric": {"cantrips": ["sacred-flame", "guidance", "light", "thaumaturgy"],
		"prepared": ["spirit-guardians", "guiding-bolt", "healing-word"]}}
	ids["tova"] = _create(tova)
	var ilse := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Ilse", "sprite": "", "species": "human",
		"background": "sage", "class": "wizard", "level": 3, "scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, db)
	ilse["spells"] = {"wizard": {"cantrips": ["fire-bolt"], "spellbook": ["magic-missile", "web"], "prepared": ["magic-missile"]}}
	ids["ilse"] = _create(ilse)
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.resolve_character_edits(false)
	S.set_map_pixel_size(Vector2(795, 555))
	S.encounter.end_combat()
	_clear_effects()
	check(PV.start(PORT) == OK, "the player view runs")
	PV.seats.ensure(ids["ilse"], "Ilse", "")
	check(_pc("mira") != null and _pc("tova") != null and _pc("ilse") == null and _seat("ilse") != "",
		"Mira and Tova on the map, Ilse away from it with a seat")
	check(S.encounter.geometry.cols == 20 and S.encounter.geometry.rows == 14, "the map is 20 x 14 squares (the adventure's grid)")


func _create(rec: Dictionary) -> String:
	rec["state"]["updated"] = CharacterStore.now_iso()
	return str(CharacterStore.create(rec).get("id", ""))


func _pc(key: String) -> CreatureState:
	return S.characters.creature_for(ids[key])


func _seat(key: String) -> String:
	return str(PV.seats.seat_for_character(ids[key]).get("id", ""))


func _rec(key: String) -> Dictionary:
	return S.characters.live_record(ids[key])


func _used(key: String, level: int) -> int:
	return int(CharacterEdits.nine(_rec(key).get("state", {}).get("slots_used"))[level - 1])


func _phone(key: String) -> RefCounted:
	_did += 1
	var c := V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": str(PV.seats.get_seat(_seat(key))["token"]), "inst": "%016x" % (0x7000 + _did),
		"did": "%016x" % (0x8000 + _did), "dev": "test phone"})
	await c.wait_type("me")
	return c


func _close_all(list: Array) -> void:
	for c: RefCounted in list:
		c.close()
	var t0 := Time.get_ticks_msec()
	while PV.hub.conns().size() > 0 and Time.get_ticks_msec() - t0 < 3000:
		await process_frame


func _me(c: RefCounted, from: int = 0) -> Dictionary:
	var list: Array = c.of_type("me", from)
	return list[-1] if not list.is_empty() else {}


## The ack of an action sent now.
func _act(c: RefCounted, msg: Dictionary) -> Dictionary:
	var mark: int = c.got.size()
	var n: int = c.act(msg)
	return await c.wait_ack(n, mark)


func _event(c: RefCounted, kind: String, from: int, timeout_ms: int = 3000) -> Dictionary:
	return await c.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == kind, from, timeout_ms)


func _fetch(path: String) -> Dictionary:
	var p := TcpProbe.new(self)
	await p.connect_to(PV.get_port())
	var r: Dictionary = await p.request("GET", path, {"Host": "127.0.0.1:%d" % PV.get_port()})
	p.close()
	return r


func _effect(effect_name: String) -> MapEffect:
	for e in S.encounter.effects:
		if e.name == effect_name:
			return e
	return null


func _logs_with(text: String) -> Array:
	return S.encounter.log.get_entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(text))


func _clear_effects() -> void:
	for e in S.encounter.effects.duplicate():
		S.encounter.remove_effect(e.id)


func _test_catalog_and_sheet() -> void:
	section("the spell catalog and the sheet's spells")
	var page := ((await _fetch("/play"))["body"] as PackedByteArray).get_string_from_utf8()
	check(page.contains("/app/spells.js?v=") and page.contains("/app/levelup.js?v=") and page.find("/app/actions.js") < page.find("/app/spells.js")
		and page.find("/app/spells.js") < page.find("/app/levelup.js") and page.find("/app/board.js") < page.find("/app/aim.js")
		and page.find("/app/aim.js") < page.find("/app/app.js"), "/play loads aim.js after board.js, spells.js and levelup.js after actions.js")
	for f in ["aim.js", "spells.js", "levelup.js"]:
		var js: Dictionary = await _fetch("/app/" + f)
		var text := (js.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
		check(js.get("status") == 200 and str(js["headers"]["content-type"]).begins_with("application/javascript")
			and js["body"] == FileAccess.get_file_as_bytes("res://web/play/" + f), "/app/%s is served" % f)
		for sink in ["innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "createContextualFragment", "DOMParser", "srcdoc",
				"eval(", "new Function"]:
			check(not text.contains(sink), "no %s in %s (text is set with textContent)" % [sink, f])
	var r: Dictionary = await _fetch("/app/data/spells.json")
	check(r.get("status") == 200 and str(r["headers"]["content-type"]).begins_with("application/json")
		and str(r["headers"]["cache-control"]).contains("immutable"), "/app/data/spells.json is served, cached for good")
	var cat: Variant = JSON.parse_string((r["body"] as PackedByteArray).get_string_from_utf8())
	var spells24: Array = cat["spells"]["srd-5.2.1"] if cat is Dictionary else []
	var fb: Array = spells24.filter(func(s: Dictionary) -> bool: return s["id"] == "fireball")
	check(spells24.size() == RulesDB.load_ruleset("srd-5.2.1", "-").spell_ids().size() and fb.size() == 1
		and str(fb[0]["text"]).contains("bright streak") and (cat["spells"]["srd-5.1"] as Array).size() > 300,
		"both rulesets' SRD spells with their text (%d)" % spells24.size())
	check(str(cat["attribution"]["srd-5.2.1"]).contains("Creative Commons Attribution 4.0") and str(cat["attribution"]["srd-5.1"]).contains("SRD 5.1")
		and str(cat["notice"]).contains("reformatted into JSON"), "...with the exact CC-BY statements and the reformatting notice")
	var a := await _phone("mira")
	var w: Dictionary = a.got[0]
	check((w["features"] as Array).has("cast") and (w["features"] as Array).has("levelup"), "the welcome lists cast and levelup")
	check(w["policy"]["cast"] == "approve" and w["policy"]["prepared"] == "apply" and w["policy"]["levelup"] == "approve",
		"default policy: casts and level-ups wait for the DM, prepared spells apply (D20)")
	var me := _me(a)
	var sh: Dictionary = me["character"]["sheet"]
	var kinds := {}
	for s: Dictionary in sh["spells"]:
		kinds[s["id"]] = s["kind"]
	check(kinds.get("fire-bolt") == "cantrip" and kinds.get("fireball") == "prepared" and kinds.get("detect-magic") == "ritual"
		and kinds.get("sleep") == "spellbook", "the ready spells with their kind: %s" % str(kinds))
	check(sh["ruleset"] == "srd-5.2.1" and me["diagonal"] == "5-10-5" and sh["arcanum"] == [] and sh["concentration_info"] == {}
		and str(sh["levelup_rev"]).length() == 16 and sh["levels_available"] == 0 and sh["at_max"] == false,
		"the sheet names its ruleset; no Mystic Arcanum, no concentration, no level available")
	var prep: Array = sh["prepare"]
	check(prep.size() == 1 and prep[0]["class"] == "wizard" and prep[0]["from"] == "spellbook" and int(prep[0]["count"]) == 9
		and (prep[0]["options"] as Array).has("sleep") and not (prep[0]["options"] as Array).has("haste")
		and (prep[0]["prepared"] as Array).has("fireball"), "a Wizard prepares from the spellbook: %s" % str(prep))
	var b := await _phone("tova")
	var tp: Array = _me(b)["character"]["sheet"]["prepare"]
	check(tp.size() == 1 and tp[0]["from"] == "lists" and (tp[0]["options"] as Array).has("guiding-bolt")
		and not (tp[0]["options"] as Array).has("fireball"), "a Cleric prepares from the cleric list")
	await _close_all([a, b])


func _test_cast_waits() -> void:
	section("a cast waits for the DM; the slot is spent when it is accepted")
	var a := await _phone("mira")
	var mark: int = a.got.size()
	var ack := await _act(a, {"t": "cast", "spell": "magic-missile", "option": {"kind": "slot", "level": 1}})
	check(ack.get("ok") == true and str(ack.get("pid", "")).begins_with("p_") and _used("mira", 1) == 0,
		"acked with a pid, nothing spent yet (%s)" % str(ack))
	var me: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and not (m["pending"] as Array).is_empty(), mark)
	check(not me.is_empty() and me["pending"][0]["kind"] == "cast" and me["pending"][0]["what"] == "casts Magic Missile (1st level)"
		and not me["pending"][0].has("area"), "me.pending: the cast, no area: %s" % str(me.get("pending")))
	var waiting: Array = PV.requests.waiting()
	check(waiting.size() == 1 and waiting[0]["action"] == "cast" and str(waiting[0]["text"]).begins_with("Mira (Ana): casts Magic Missile"),
		"the DM sees it waiting: %s" % str(waiting))
	var r: Dictionary = PV.requests.approve(str(ack["pid"]))
	check(r["ok"] and _used("mira", 1) == 1, "the DM's tap casts it: a 1st-level slot is spent")
	var line: Array = _logs_with("Mira casts Magic Missile (1st level)")
	check(line.size() == 1 and line[0]["data"].get("source") == "player:" + _seat("mira"), "logged once, from the phone")
	var ev: Dictionary = await _event(a, "proposal", mark)
	check(ev.get("status") == "approved" and str(ev.get("text")).contains("Magic Missile"), "the phone hears it was approved")
	me = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and (m["character"]["sheet"]["slots"] as Array).any(
		func(s: Dictionary) -> bool: return s["level"] == 1.0 and s["used"] == 1.0), mark)
	check(not me.is_empty() and (me["pending"] as Array).is_empty(), "its sheet shows the slot spent")
	var ch: Array = PV.requests.changes(_seat("mira"))
	check(ch.size() == 1 and ch[0]["approved"] and ch[0]["what"] == "casts Magic Missile (1st level)", "the cast is among the seat's changes")
	r = PV.requests.undo(str(ch[0]["uid"]))
	check(r["ok"] and _used("mira", 1) == 0, "Undo gives the slot back")
	await _close_all([a])


func _test_refusals() -> void:
	section("what the phone may not cast")
	var a := await _phone("mira")
	check((await _act(a, {"t": "cast", "spell": "no-such-spell", "option": {"kind": "slot", "level": 9}})).get("code") == "bad_spell"
		and (await _act(a, {"t": "cast", "spell": ["fireball"], "option": {"kind": "slot", "level": 3}})).get("code") == "bad_spell",
		"no such spell (or not a string): bad_spell")
	check((await _act(a, {"t": "cast", "spell": "sleep", "option": {"kind": "slot", "level": 1}})).get("code") == "not_ready",
		"a spellbook spell that is not prepared: not_ready")
	check((await _act(a, {"t": "cast", "spell": "haste", "option": {"kind": "slot", "level": 3}})).get("code") == "not_ready",
		"a spell the character does not have: not_ready")
	check((await _act(a, {"t": "cast", "spell": "detect-magic", "option": {"kind": "slot", "level": 1}})).get("code") == "bad_option",
		"a spellbook ritual only as a ritual: bad_option")
	var rit := await _act(a, {"t": "cast", "spell": "detect-magic", "option": {"kind": "ritual", "level": 1}})
	check(rit.get("ok") == true and rit.has("pid"), "...as a ritual it waits for the DM")
	PV.requests.deny(str(rit["pid"]))
	check((await _act(a, {"t": "cast", "spell": "fireball", "option": {"kind": "slot", "level": 4}})).get("code") == "bad_option"
		and (await _act(a, {"t": "cast", "spell": "fireball", "slot": 2})).get("code") == "bad_option",
		"no 4th-level slot at level 5, and not below the spell's level: bad_option")
	S.characters.edit(ids["mira"], func(r: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(r, 3, 2,
		CharacterModel.new(r, RulesDB.load_ruleset("srd-5.2.1"))))
	var none := await _act(a, {"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [14, 6]}})
	check(none.get("code") == "none_left", "both 3rd-level slots spent: none_left")
	S.characters.edit(ids["mira"], func(r: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(r, 3, 0,
		CharacterModel.new(r, RulesDB.load_ruleset("srd-5.2.1"))))
	S.encounter.set_condition(_pc("mira").id, "Paralyzed", true)
	check((await _act(a, {"t": "cast", "spell": "fire-bolt", "option": {"kind": "cantrip", "level": 0}})).get("code") == "cannot_act",
		"a paralyzed caster: cannot_act")
	S.encounter.set_condition(_pc("mira").id, "Paralyzed", false)
	PV.requests.set_seat_policy(_seat("mira"), "cast", "off")
	check((await _act(a, {"t": "cast", "spell": "fire-bolt", "option": {"kind": "cantrip", "level": 0}})).get("code") == "not_allowed",
		"the DM switched casting off for this phone: not_allowed")
	PV.requests.set_seat_policy(_seat("mira"), "cast", "")
	check(PV.requests.waiting().is_empty() and _used("mira", 1) == 0 and _used("mira", 3) == 0, "nothing waits, nothing spent")
	await _close_all([a])


func _test_aimed_area() -> void:
	section("an aimed area: the caster and the DM see it, the DM accepts it there (D28)")
	var a := await _phone("mira")
	var b := await _phone("tova")
	var tv := V2.new(self)
	await tv.open(PV.get_port())
	tv.hello({"mode": "tv"})
	await tv.wait_type("state")
	var enc: EncounterState = S.encounter
	var effects0 := enc.effects.size()
	var mark: int = a.got.size()
	var ack := await _act(a, {"t": "cast", "spell": "fireball", "option": {"kind": "slot", "level": 3}, "area": {"center": [13.6, 6.2]}})
	check(ack.get("ok") == true and ack.has("pid"), "Fireball aimed at the Beholder waits for the DM")
	var me: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and not (m["pending"] as Array).is_empty(), mark)
	var p: Dictionary = me["pending"][0] if not me.is_empty() else {}
	check_eq(p.get("area"), {"shape": "circle", "center": [14.0, 6.0], "radius": 4.0, "width": 1.0, "rotation": 0.0,
		"color": "#ff5a1f", "footprint": 1.0}, "the caster's me holds the template, snapped to the grid intersection")
	check(p.get("aimed") == true and enc.effects.size() == effects0 and PV.get_state_snapshot()["effects"].size() == effects0,
		"not an effect yet: the table and the shared state have none")
	await _frames(20)
	check(not "\n".join(b.texts).contains("Fireball") and not "\n".join(tv.texts).contains("Fireball"),
		"another player's phone and the TV never hear of it")
	var ghosts: Array = PV.requests.ghosts()
	check(ghosts.size() == 1 and ghosts[0]["label"] == "Mira – Fireball (3rd)" and (ghosts[0]["effect"] as MapEffect).get_center() == Vector2(14, 6)
		and (ghosts[0]["effect"] as MapEffect).radius == 4 and ghosts[0]["adjusting"] == false, "the DM's tables get its ghost: %s" % str(ghosts))
	var w: Dictionary = PV.requests.waiting()[0]
	check(w["aimed"] == true and w["caster"] == _pc("mira").id and w["spell_name"] == "Fireball" and int(w["level"]) == 3,
		"the waiting row knows the caster and the spell")
	var r: Dictionary = PV.requests.approve(str(ack["pid"]))
	var fx := _effect("Fireball")
	check(r["ok"] and fx != null and fx.get_center() == Vector2(14, 6) and str(fx.spell().get("caster")) == _pc("mira").id
		and int(fx.spell().get("level")) == 3 and _used("mira", 3) == 1, "Accept: the area lands where the phone put it, the slot is spent")
	check(_logs_with("Fireball (4 sq) placed at (13.5, 5.5)").size() == 1 and PV.requests.ghosts().is_empty(), "logged; no ghost left")
	var st: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "state" and (m["snap"]["effects"] as Array).any(
		func(e: Dictionary) -> bool: return e["name"] == "Fireball"), mark)
	check(not st.is_empty(), "now everyone's state has the Fireball")
	var ch: Array = PV.requests.changes(_seat("mira"))
	check(ch[0]["effect"] == fx.id, "the change names the area (the DM's ⚡ Resolve)")
	_clear_effects()
	S.characters.edit(ids["mira"], func(x: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(x, 3, 0,
		CharacterModel.new(x, RulesDB.load_ruleset("srd-5.2.1"))))
	tv.close()
	await _close_all([a, b])


func _test_shapes_and_range() -> void:
	section("range and shape come from the rules data")
	var a := await _phone("mira")
	var far := await _act(a, {"t": "cast", "spell": "web", "slot": 2, "area": {"center": [19, 13]}})
	check(far.get("code") == "out_of_range" and str(far.get("msg")).contains("85 ft away; the range is 60 ft"),
		"Web 85 ft away (5-10-5): %s" % str(far.get("msg")))
	check((await _act(a, {"t": "cast", "spell": "web", "slot": 2})).get("code") == "bad_area", "an area spell without its place: bad_area")
	check((await _act(a, {"t": "cast", "spell": "web", "slot": 2, "area": {"center": [-5, 3]}})).get("code") == "outside",
		"a place off the map: outside")
	check((await _act(a, {"t": "cast", "spell": "web", "slot": 2, "area": {"center": ["9", "3"]}})).get("code") == "bad_area",
		"numbers as text: bad_area")
	var bh := await _act(a, {"t": "cast", "spell": "burning-hands", "slot": 1, "area": {"center": [20, 20], "rotation": 90}})
	var me := _me(a)
	var area: Dictionary = (me["pending"] as Array).filter(func(x: Dictionary) -> bool: return x["pid"] == bh["pid"])[0].get("area", {})
	check(area.get("shape") == "cone" and area.get("center") == [7.5, 0.5] and area.get("rotation") == 90.0,
		"Burning Hands starts at the caster whatever the phone says; only its direction counts: %s" % str(area))
	PV.requests.approve(str(bh["pid"]))
	var cone := _effect("Burning Hands")
	check(cone != null and cone.get_center() == Vector2(7.5, 0.5) and is_equal_approx(cone.rotation, 90.0), "accepted from the caster, facing south")
	check((await _act(a, {"t": "cast", "spell": "burning-hands", "slot": 1, "area": {"center": [8, 1]}})).get("code") == "bad_area",
		"a cone without its direction: bad_area")
	var tw_far := await _act(a, {"t": "cast", "spell": "thunderwave", "slot": 1, "area": {"center": [15, 10]}})
	check(tw_far.get("code") == "out_of_range" and str(tw_far.get("msg")).contains("must start next to Mira"),
		"Thunderwave's cube starts next to the caster: %s" % str(tw_far.get("msg")))
	var tw := await _act(a, {"t": "cast", "spell": "thunderwave", "slot": 1, "area": {"center": [9.0, 1.0]}})
	check(tw.get("ok") == true, "...touching Mira's space it waits")
	var tw_area: Dictionary = (_me(a)["pending"] as Array).filter(func(x: Dictionary) -> bool: return x["pid"] == tw["pid"])[0]["area"]
	check(tw_area["center"] == [9.5, 1.5] and tw_area["radius"] == 3.0, "an odd cube snaps to a cell centre")
	PV.requests.deny(str(tw["pid"]))
	var b := await _phone("tova")
	var sg := await _act(b, {"t": "cast", "spell": "spirit-guardians", "slot": 3})
	var sg_p: Dictionary = (_me(b)["pending"] as Array)[0]
	check(sg.get("ok") == true and sg_p["aimed"] == false and sg_p["area"]["shape"] == "emanation" and sg_p["area"]["center"] == [3.5, 9.5],
		"Spirit Guardians needs no aim: an emanation around Tova, waiting under the cast policy")
	PV.requests.approve(str(sg["pid"]))
	var em := _effect("Spirit Guardians")
	check(em != null and em.shape == MapEffect.EMANATION and em.anchor_id == _pc("tova").id and _pc("tova").has_condition("Concentrating"),
		"accepted: the emanation moves with Tova, who concentrates")
	S.spells.end_concentration(_pc("tova").id)
	_clear_effects()
	for k in ["mira", "tova"]:
		S.characters.edit(ids[k], func(x: Dictionary) -> Dictionary:
			var st: Dictionary = x["state"]
			st["slots_used"] = [0, 0, 0, 0, 0, 0, 0, 0, 0]
			return x)
	await _close_all([a, b])


func _test_adjust() -> void:
	section("Adjust: the DM places the area anew, the spell is cast where it lands")
	var a := await _phone("mira")
	var mark: int = a.got.size()
	var ack := await _act(a, {"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [14, 6]}})
	var r: Dictionary = PV.requests.adjust(str(ack["pid"]))
	var e: MapEffect = r.get("effect")
	check(r["ok"] and e != null and e.name == "Fireball" and r["aim"] == false and e.get_center() == Vector2(14, 6) and e.radius == 4
		and e.spell().is_empty(), "the area to place, where the phone put it")
	check(PV.requests.ghosts()[0]["adjusting"] == true and PV.requests.waiting().size() == 1, "it keeps waiting while the DM places it")
	e.set_center(Vector2(17, 10))
	S.encounter.add_effect(e)
	await _frames(3)
	var fx: MapEffect = S.encounter.get_effect(e.id)
	check(PV.requests.waiting().is_empty() and fx != null and fx.get_center() == Vector2(17, 10)
		and str(fx.spell().get("caster")) == _pc("mira").id and _used("mira", 3) == 1, "placed: cast there, the slot spent, the request done")
	check(S.encounter.effects.size() == 1, "one area, not two")
	var ev: Dictionary = await _event(a, "proposal", mark)
	check(ev.get("status") == "approved", "the phone hears it was approved")
	var sg := await _act(await _phone("tova"), {"t": "cast", "spell": "spirit-guardians", "slot": 3})
	check(not PV.requests.adjust(str(sg["pid"]))["ok"], "an emanation around its caster cannot be placed anew")
	PV.requests.deny(str(sg["pid"]))
	_clear_effects()
	ack = await _act(a, {"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [14, 6]}})
	r = PV.requests.adjust(str(ack["pid"]))
	await _act(a, {"t": "cancel", "pid": ack["pid"]})
	S.encounter.add_effect(r["effect"])
	await _frames(3)
	check(_used("mira", 3) == 1 and (S.encounter.get_effect((r["effect"] as MapEffect).id) as MapEffect).spell().is_empty(),
		"the phone took it back meanwhile: the DM's area stays, nothing is cast")
	var said: Array = PV.requests.messages()
	check(not said.is_empty() and str(said[-1]["text"]) == "Mira (Ana): Fireball was no longer waiting (taken back or expired), so nothing was cast; the area stays on the map.",
		"...and the DM is told so")
	_clear_effects()
	S.characters.edit(ids["mira"], func(x: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(x, 3, 0,
		CharacterModel.new(x, RulesDB.load_ruleset("srd-5.2.1"))))
	await _close_all([a])


func _test_reject_cancel_limit() -> void:
	section("reject, cancel, two aimed casts at most, expiry")
	var a := await _phone("mira")
	var mark: int = a.got.size()
	var one := await _act(a, {"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [14, 6]}})
	var two := await _act(a, {"t": "cast", "spell": "web", "slot": 2, "area": {"center": [9, 3]}})
	var three := await _act(a, {"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [12, 6]}})
	check(one.get("ok") == true and two.get("ok") == true and three.get("code") == "too_many"
		and str(three.get("msg")).contains("Two of your spells"), "a third aimed cast waits for the first two")
	check(PV.requests.ghosts().size() == 2, "two ghosts")
	PV.requests.deny(str(one["pid"]))
	var ev: Dictionary = await _event(a, "proposal", mark)
	check(ev.get("status") == "denied" and str(ev.get("text")) == "The DM declined: casts Fireball (3rd level).", "Reject: the phone is told")
	check((await _act(a, {"t": "cancel", "pid": two["pid"]})).get("ok") == true and PV.requests.ghosts().is_empty()
		and _used("mira", 3) == 0 and _used("mira", 2) == 0, "the phone takes the other back: nothing spent, no ghost")
	var late := await _act(a, {"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [14, 6]}})
	PV.hub.desk.poll(Time.get_ticks_msec() + PlayerDesk.WAIT_MS + 1000)
	ev = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == "proposal" and m.get("pid") == late["pid"])
	check(ev.get("status") == "expired" and PV.requests.ghosts().is_empty(), "unanswered for 10 minutes: expired")
	await _close_all([a])


func _test_apply_and_undo() -> void:
	section("the apply policy: cast at once, undone by the DM (a concentration it ended comes back)")
	var b := await _phone("tova")
	var tova := _pc("tova")
	PV.requests.set_seat_policy(_seat("tova"), "cast", "apply")
	var sg := await _act(b, {"t": "cast", "spell": "spirit-guardians", "slot": 3})
	var em := _effect("Spirit Guardians")
	check(sg.get("ok") == true and not sg.has("pid") and em != null and em.anchor_id == tova.id and tova.has_condition("Concentrating")
		and _used("tova", 3) == 1, "applied at once: around Tova, concentrating, a 3rd-level slot spent")
	var ch: Array = PV.requests.changes(_seat("tova"))
	var r: Dictionary = PV.requests.undo(str(ch[0]["uid"]))
	check(r["ok"] and _effect("Spirit Guardians") == null and not tova.has_condition("Concentrating") and _used("tova", 3) == 0
		and SpellTracker.concentration_of(_rec("tova")).is_empty(), "Undo: the area, the concentration and the slot are back as before")
	await _act(b, {"t": "cast", "spell": "spirit-guardians", "slot": 3})
	var sg_id := _effect("Spirit Guardians").id
	var bless := await _act(b, {"t": "cast", "spell": "bless", "slot": 1})
	check(bless.get("ok") == true and _effect("Spirit Guardians") == null and tova.has_condition("Concentrating")
		and str(SpellTracker.concentration_of(_rec("tova")).get("name")) == "Bless", "Bless ends the concentration on Spirit Guardians")
	ch = PV.requests.changes(_seat("tova"))
	r = PV.requests.undo(str(ch[0]["uid"]))
	check(r["ok"] and str(r["msg"]).contains("Spirit Guardians is back") and S.encounter.get_effect(sg_id) != null
		and tova.has_condition("Concentrating") and str(SpellTracker.concentration_of(_rec("tova")).get("name")) == "Spirit Guardians"
		and _used("tova", 1) == 0, "Undo Bless: Spirit Guardians is back (%s)" % str(r["msg"]))
	S.characters.edit(ids["tova"], func(x: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(x, 1, 1,
		CharacterModel.new(x, RulesDB.load_ruleset("srd-5.2.1"))))
	r = PV.requests.undo(str(PV.requests.changes(_seat("tova"))[1]["uid"]))
	check(not r["ok"], "a cast whose slots changed since is not undone: %s" % str(r["msg"]))
	S.spells.end_concentration(tova.id)
	_clear_effects()
	var a := await _phone("mira")
	PV.requests.set_seat_policy(_seat("mira"), "cast", "apply")
	var fb := await _act(a, {"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [14, 6]}})
	check(fb.get("ok") == true and fb.has("pid") and _effect("Fireball") == null, "an aimed area still waits for the DM")
	PV.requests.deny(str(fb["pid"]))
	PV.requests.set_seat_policy(_seat("mira"), "cast", "")
	PV.requests.set_seat_policy(_seat("tova"), "cast", "")
	for k in ["mira", "tova"]:
		S.characters.edit(ids[k], func(x: Dictionary) -> Dictionary:
			var st: Dictionary = x["state"]
			st["slots_used"] = [0, 0, 0, 0, 0, 0, 0, 0, 0]
			return x)
	await _close_all([a, b])


func _test_prepared() -> void:
	section("prepared spells from the phone")
	var b := await _phone("tova")
	var cleric := func() -> Array: return _rec("tova")["spells"]["cleric"]["prepared"]
	var off := await _act(b, {"t": "prepare", "class": "cleric", "spell": "guiding-bolt", "on": false})
	check(off.get("ok") == true and not (cleric.call() as Array).has("guiding-bolt")
		and _logs_with("Tova no longer prepares Guiding Bolt (Cleric)").size() == 1, "unprepared at once (logged)")
	var me: Dictionary = await b.wait_for(func(m: Dictionary) -> bool: return (m.get("t") == "me"
		and not (m["character"]["sheet"]["prepare"][0]["prepared"] as Array).has("guiding-bolt")))
	check(not me.is_empty(), "its sheet follows")
	var r: Dictionary = PV.requests.undo(str(PV.requests.changes(_seat("tova"))[0]["uid"]))
	check(r["ok"] and (cleric.call() as Array).has("guiding-bolt"), "Undo prepares it again")
	check((await _act(b, {"t": "prepare", "class": "cleric", "spell": "fireball", "on": true})).get("code") == "not_on_list",
		"a wizard spell: not_on_list")
	check((await _act(b, {"t": "prepare", "class": "wizard", "spell": "fireball", "on": true})).get("code") == "no_prepare",
		"a class Tova does not have: no_prepare")
	var full: Array = ["spirit-guardians", "guiding-bolt", "healing-word", "command", "shield-of-faith", "sanctuary", "inflict-wounds",
		"prayer-of-healing", "silence"]
	S.characters.edit(ids["tova"], func(x: Dictionary) -> Dictionary: return PlayerSpells.with_prepared(x, "cleric", full))
	check((await _act(b, {"t": "prepare", "class": "cleric", "spell": "spiritual-weapon", "on": true})).get("code") == "full",
		"nine of nine prepared: full")
	check((await _act(b, {"t": "prepare", "class": "cleric", "spell": "silence", "on": true})).get("ok") == true,
		"preparing one already prepared changes nothing")
	var a := await _phone("mira")
	check((await _act(a, {"t": "prepare", "class": "wizard", "spell": "sleep", "on": true})).get("ok") == true
		and (_rec("mira")["spells"]["wizard"]["prepared"] as Array).has("sleep"), "a Wizard prepares a spell of the spellbook")
	check((await _act(a, {"t": "prepare", "class": "wizard", "spell": "haste", "on": true})).get("code") == "not_on_list",
		"...not one outside it")
	PV.requests.set_seat_policy(_seat("mira"), "prepared", "approve")
	var ask := await _act(a, {"t": "prepare", "class": "wizard", "spell": "misty-step", "on": true})
	check(ask.has("pid") and not (_rec("mira")["spells"]["wizard"]["prepared"] as Array).has("misty-step"), "\"Ask me first\": it waits")
	PV.requests.approve(str(ask["pid"]))
	check((_rec("mira")["spells"]["wizard"]["prepared"] as Array).has("misty-step"), "approved: prepared")
	PV.requests.set_seat_policy(_seat("mira"), "prepared", "off")
	check((await _act(a, {"t": "prepare", "class": "wizard", "spell": "sleep", "on": false})).get("code") == "not_allowed", "\"Not from the phone\"")
	PV.requests.set_seat_policy(_seat("mira"), "prepared", "")
	await _close_all([a, b])


func _test_targets() -> void:
	section("a spell aimed at a creature")
	var b := await _phone("tova")
	var gb: Array = (_me(b)["character"]["sheet"]["spells"] as Array).filter(func(x: Dictionary) -> bool: return x["id"] == "guiding-bolt")
	check(gb.size() == 1 and (gb[0].get("target", {}) as Dictionary).get("kind") == "attack" and gb[0]["target"]["range_ft"] == 120
		and gb[0]["target"]["counts"][0] == 1, "the sheet tells the phone Guiding Bolt targets one creature within 120 ft")
	var none := await _act(b, {"t": "cast", "spell": "guiding-bolt", "slot": 1})
	check(none.get("code") == "no_target", "without a target: refused (%s)" % none.get("msg"))
	var cu: CreatureState = S.encounter.creatures.filter(func(x: CreatureState) -> bool: return x.name == "Cultist")[0]
	var hp := cu.hp
	var r := await _act(b, {"t": "cast", "spell": "guiding-bolt", "slot": 1, "targets": [cu.id]})
	check(r.get("ok") == true and r.has("pid") and str(r.get("text", "")).begins_with("Guiding Bolt: Cultist: ")
		and not str(r["text"]).contains("AC"), "waits for the DM; the phone learns hit or miss: %s" % r.get("text"))
	var logged := _logs_with("Tova: Guiding Bolt: Cultist: ")
	check(logged.size() == 1 and str(logged[0]["data"].get("source")) == "player:" + _seat("tova") and cu.hp == hp,
		"rolled and logged at once (with the AC); nothing lands before the DM approves")
	var ok: Dictionary = PV.requests.approve(str(r["pid"]))
	var hit := not str(r["text"]).contains("miss")
	check(ok["ok"] and (cu.hp < hp) == hit and _logs_with("Tova: Guiding Bolt: Cultist: ").size() == 1 and _used("tova", 1) == 1,
		"approved: the damage lands as rolled (%s), not rolled again" % ("hit" if hit else "miss"))
	var u: Dictionary = PV.requests.undo(str(PV.requests.changes(_seat("tova"))[0]["uid"]))
	check(u["ok"] and cu.hp == hp and _used("tova", 1) == 0, "Undo: the HP and the slot are back")
	await _close_all([b])


func _test_away() -> void:
	section("a character away from the map")
	var c := await _phone("ilse")
	var me := _me(c)
	check(me["on_map"] == false and (me["character"]["sheet"]["spells"] as Array).size() >= 2, "Ilse's phone shows her spells away from the map")
	var mm := await _act(c, {"t": "cast", "spell": "magic-missile", "slot": 1})
	check(mm.has("pid"), "a cast waits for the DM")
	PV.requests.approve(str(mm["pid"]))
	check(int(CharacterEdits.nine(CharacterStore.load_record(ids["ilse"])["data"]["state"].get("slots_used"))[0]) == 1,
		"approved: the slot is spent in her file")
	S.characters.edit(ids["ilse"], func(x: Dictionary) -> Dictionary: return PlayerSpells.with_prepared(x, "wizard", ["magic-missile", "web"]))
	var seen: Dictionary = await c.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and (m["character"]["sheet"]["spells"] as Array).any(
		func(s: Dictionary) -> bool: return s["id"] == "web" and s["kind"] == "prepared"), 0, 9000)
	check(not seen.is_empty(), "the DM's change of her file reaches her phone within seconds")
	var web := await _act(c, {"t": "cast", "spell": "web", "slot": 2, "area": {"center": [3, 3]}})
	var p: Dictionary = (_me(c)["pending"] as Array).filter(func(x: Dictionary) -> bool: return x["pid"] == web.get("pid"))[0]
	check(web.has("pid") and not p.has("area") and p["aimed"] == false, "off the map an area spell has no place: no area, no ghost")
	PV.requests.deny(str(web["pid"]))
	await _close_all([c])


func _test_slots_waiting() -> void:
	section("casts waiting for the DM count against the slots; a cast with none left is the DM's call")
	var a := await _phone("mira")
	var one := await _act(a, {"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [14, 6]}})
	var two := await _act(a, {"t": "cast", "spell": "magic-missile", "slot": 3})
	var three := await _act(a, {"t": "cast", "spell": "magic-missile", "slot": 3})
	check(one.get("ok") == true and two.get("ok") == true and three.get("code") == "none_left"
		and str(three.get("msg")) == "Your casts waiting for the DM use every 3rd-level slot left.",
		"two 3rd-level slots, two casts waiting: a third is refused (%s)" % three.get("msg"))
	var low := await _act(a, {"t": "cast", "spell": "magic-missile", "slot": 2})
	check(low.get("ok") == true, "...a 2nd-level one still waits")
	var p: Array = (_me(a)["pending"] as Array).filter(func(x: Dictionary) -> bool: return x["pid"] == two.get("pid"))
	check(not p.is_empty() and p[0].get("option") == {"kind": "slot", "level": 3.0}, "me.pending names the slot each cast spends")
	S.characters.edit(ids["mira"], func(r: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(r, 3, 1,
		CharacterModel.new(r, RulesDB.load_ruleset("srd-5.2.1"))))
	var r1: Dictionary = PV.requests.approve(str(one["pid"]))
	check(r1["ok"] and (r1.get("warnings", []) as Array).is_empty() and _used("mira", 3) == 2,
		"the DM's sheet spent a 3rd-level slot meanwhile: the first cast takes the last one")
	var r2: Dictionary = PV.requests.approve(str(two["pid"]))
	check(r2["ok"] and r2.get("warnings") == ["no 3rd-level slot left"] and str(r2["msg"]) == "Mira (Ana): casts Magic Missile (3rd level) — ⚠ no 3rd-level slot left"
		and _logs_with("Mira casts Magic Missile (3rd level)").size() == 1, "the second is cast at the DM's word, and the DM is told no slot was left")
	PV.requests.deny(str(low["pid"]))
	_clear_effects()
	S.characters.edit(ids["mira"], func(x: Dictionary) -> Dictionary:
		var st: Dictionary = x["state"]
		st["slots_used"] = [0, 0, 0, 0, 0, 0, 0, 0, 0]
		return x)
	await _close_all([a])


func _test_prepared_waiting() -> void:
	section("a prepared spell waiting for the DM")
	var b := await _phone("tova")
	var eight: Array = ["spirit-guardians", "guiding-bolt", "healing-word", "command", "shield-of-faith", "sanctuary", "inflict-wounds",
		"prayer-of-healing"]
	S.characters.edit(ids["tova"], func(x: Dictionary) -> Dictionary: return PlayerSpells.with_prepared(x, "cleric", eight))
	PV.requests.set_seat_policy(_seat("tova"), "prepared", "approve")
	var one := await _act(b, {"t": "prepare", "class": "cleric", "spell": "bless", "on": true})
	var again := await _act(b, {"t": "prepare", "class": "cleric", "spell": "bless", "on": true})
	check(one.has("pid") and again.get("ok") == true and again.get("pid") == one["pid"] and PV.requests.waiting().size() == 1,
		"the same change sent twice waits once")
	var p: Array = (_me(b)["pending"] as Array).filter(func(x: Dictionary) -> bool: return x["pid"] == one["pid"])
	check(not p.is_empty() and p[0].get("kind") == "prepare" and p[0].get("spell") == "bless" and p[0].get("class") == "cleric" and p[0].get("on") == true,
		"me.pending names the spell, so the phone marks it waiting")
	var more := await _act(b, {"t": "prepare", "class": "cleric", "spell": "aid", "on": true})
	check(more.get("code") == "full" and str(more.get("msg")).contains("waiting for the DM"), "eight prepared and one waiting of nine: another is full")
	PV.requests.deny(str(one["pid"]))
	PV.requests.set_seat_policy(_seat("tova"), "prepared", "")
	await _close_all([b])
