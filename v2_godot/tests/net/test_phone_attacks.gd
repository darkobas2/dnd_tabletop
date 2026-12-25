extends "res://tests/lib/assertions.gd"

## Attacks from the phone over raw sockets: the sheet's attacks, /app/attack.js, an attack rolled at once (everyone hears
## hit or miss, never the AC) once the DM confirms it, as rolled or changed, undo, a miss, the "apply" policy, refusals
## (out of reach, a hidden target, an unknown attack, the policy off) and a save cantrip (Sacred Flame). What is in
## hand: an attack with a weapon not in hand draws it, the phone swaps weapons and the shield (the AC follows).
## Run: godot --headless --path . -s res://tests/net/test_phone_attacks.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18957

var S: Node
var PV: Node
var base := ""
var ids := {}
var goblin: CreatureState
var _did := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	_setup()
	await _test_sheet()
	await _test_attack_waits()
	await _test_miss_and_apply()
	await _test_hands_before()
	await _test_refusals()
	await _test_hands_after()
	await _test_save_cantrip()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _setup() -> void:
	base = Fixture.build(self, "attacks", false)
	var lib := base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	var db := RulesDB.load_ruleset("srd-5.2.1")
	var brak := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Brak", "player": "Ana", "sprite": "Elf_Cleric2.png",
		"species": "human", "background": "soldier", "class": "fighter", "level": 3,
		"scores": {"STR": 16, "DEX": 14, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, db)
	brak["equipment"] = "Chain mail, longsword, shield, longbow and 20 arrows"
	ids["brak"] = _create(brak)
	var tova := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Tova", "player": "Bo", "sprite": "Aasimar_Cleric.png",
		"species": "human", "background": "acolyte", "class": "cleric", "level": 5,
		"scores": {"STR": 10, "DEX": 12, "CON": 14, "INT": 10, "WIS": 16, "CHA": 13}}, db)
	tova["spells"] = {"cleric": {"cantrips": ["sacred-flame", "guidance"], "prepared": ["healing-word"]}}
	ids["tova"] = _create(tova)
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.resolve_character_edits(false)
	S.set_map_pixel_size(Vector2(795, 555))
	S.encounter.end_combat()
	check(PV.start(PORT) == OK, "the player view runs")
	_pc("brak").position = Vector2i(4, 4)
	_pc("tova").position = Vector2i(2, 8)
	goblin = CreatureState.from_dict(MonsterFields.creature_fields(db.monster("goblin-warrior"), "srd-5.2.1"))
	goblin.position = Vector2i(5, 4)
	goblin.hp = 40
	goblin.hp_max = 40
	S.encounter.add_creature(goblin)


func _create(rec: Dictionary) -> String:
	rec["state"]["updated"] = CharacterStore.now_iso()
	return str(CharacterStore.create(rec).get("id", ""))


func _pc(key: String) -> CreatureState:
	return S.characters.creature_for(ids[key])


func _seat(key: String) -> String:
	return str(PV.seats.seat_for_character(ids[key]).get("id", ""))


func _phone(key: String) -> RefCounted:
	_did += 1
	var c := V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": str(PV.seats.get_seat(_seat(key))["token"]), "inst": "%016x" % (0x9000 + _did),
		"did": "%016x" % (0xa000 + _did), "dev": "test phone"})
	await c.wait_type("me")
	return c


func _me(c: RefCounted) -> Dictionary:
	var list: Array = c.of_type("me", 0)
	return list[-1] if not list.is_empty() else {}


func _act(c: RefCounted, msg: Dictionary) -> Dictionary:
	var mark: int = c.got.size()
	var n: int = c.act(msg)
	return await c.wait_ack(n, mark)


func _fetch(path: String) -> Dictionary:
	var p := TcpProbe.new(self)
	await p.connect_to(PV.get_port())
	var r: Dictionary = await p.request("GET", path, {"Host": "127.0.0.1:%d" % PV.get_port()})
	p.close()
	return r


func _attack_logs() -> Array:
	return S.encounter.log.get_entries().filter(func(e: Dictionary) -> bool: return str(e["type"]) == "attack")


func _key(c: RefCounted, name: String) -> String:
	for a: Dictionary in _me(c).get("character", {}).get("sheet", {}).get("attacks", []):
		if str(a["name"]) == name:
			return str(a["key"])
	return ""


func _test_sheet() -> void:
	section("the sheet's attacks")
	var page := ((await _fetch("/play"))["body"] as PackedByteArray).get_string_from_utf8()
	check(page.contains("/app/attack.js?v=") and page.find("/app/actions.js") < page.find("/app/attack.js"), "/play loads attack.js after actions.js")
	var js: Dictionary = await _fetch("/app/attack.js")
	var text := (js.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
	check(js.get("status") == 200 and js["body"] == FileAccess.get_file_as_bytes("res://web/play/attack.js"), "/app/attack.js is served")
	for sink in ["innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "eval(", "new Function"]:
		check(not text.contains(sink), "no %s in attack.js" % sink)
	var c: RefCounted = await _phone("brak")
	var names := (_me(c)["character"]["sheet"]["attacks"] as Array).map(func(a: Dictionary) -> String: return a["name"])
	check("Longsword" in names and "Longsword (two-handed)" in names and "Longbow" in names and "Unarmed Strike" in names,
		"Brak's attacks from the equipment text: %s" % ", ".join(names))
	var welcome: Array = c.of_type("welcome", 0)
	check(not welcome.is_empty() and welcome[0]["policy"]["attacks"] == "approve" and "attack" in welcome[0]["features"],
		"policy: attacks wait for the DM; the feature is announced")
	c.close()


func _test_attack_waits() -> void:
	section("an attack waits for the DM")
	var c: RefCounted = await _phone("brak")
	var other: RefCounted = await _phone("tova")
	var mark: int = other.got.size()
	var mine: int = c.got.size()
	var logs := _attack_logs().size()
	var hp := goblin.hp
	var ack := await _act(c, {"t": "attack", "key": _key(c, "Longsword"), "target": goblin.id, "d20": 20})
	check(ack.get("ok") == true and ack.get("waiting") == true and not ack.has("hit") and str(ack.get("text", "")).contains("rolled 25"),
		"the phone hears its roll, not the result (%s)" % str(ack))
	check(goblin.hp == hp and _attack_logs().size() == logs, "nothing happened yet, nothing is logged")
	var waiting: Array = PV.requests.waiting()
	check(waiting.size() == 1 and str(waiting[0]["text"]).contains("crits %s" % goblin.name) and str(waiting[0]["text"]).contains("vs AC"),
		"the DM's list has the result: %s" % (waiting[0]["text"] if waiting.size() else ""))
	var told: Array = (_me(c).get("pending", []) as Array).map(func(p: Dictionary) -> String: return str(p.get("what", "")))
	check(not ", ".join(told).contains("damage"), "what waits on the phone says no result: %s" % ", ".join(told))
	S.history.settle()
	var steps: int = S.history.steps(100).size()
	var r: Dictionary = PV.requests.approve(str(ack["pid"]))
	var dmg := hp - goblin.hp
	check(r.get("ok") == true and dmg >= 5, "confirmed: %d damage (1d8 twice + 3)" % dmg)
	S.history.settle()
	check(S.history.steps(100).size() == steps + 1, "one step for undo")
	var ev: Dictionary = await other.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == "attack", mark, 3000)
	check(str(ev.get("text", "")).begins_with("Brak — Longsword at %s" % goblin.name) and not str(ev.get("text", "")).contains("AC"),
		"now the others hear it, without the AC: %s" % ev.get("text", ""))
	ev = await c.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == "proposal", mine, 3000)
	check(str(ev.get("text", "")).contains("CRITICAL HIT"), "and the attacker: %s" % ev.get("text", ""))
	check(_attack_logs().size() == logs + 1 and str(_attack_logs()[-1]["text"]).contains("vs AC"), "the DM's log has the roll vs AC")
	var ch: Array = PV.requests.changes(_seat("brak"))
	var u: Dictionary = PV.requests.undo(str(ch[0]["uid"]))
	check(u.get("ok") == true and goblin.hp == hp, "undo gives the HP back")

	section("the DM changes it")
	ack = await _act(c, {"t": "attack", "key": _key(c, "Longsword"), "target": goblin.id, "d20": 19, "damage": 4})
	var req: Dictionary = PV.requests.attack_of(str(ack["pid"]))
	check(req.get("creature") == _pc("brak").id and int(req["attack"]["damage"]) == 7, "their die shows 4: 4 + 3 = 7 damage")
	var tova := _pc("tova")
	var thp := tova.hp
	r = PV.requests.approve(str(ack["pid"]), {"target": tova.id, "target_name": tova.name, "damage": 2, "hit": true, "text": "x", "public": "y"})
	check(r["ok"] and goblin.hp == hp and tova.hp == thp - 2, "another target, another damage")
	S.history.undo()
	check(tova.hp == thp, "undone")
	c.close()
	other.close()


func _test_miss_and_apply() -> void:
	section("a miss, and the apply policy")
	var c: RefCounted = await _phone("brak")
	var ack := await _act(c, {"t": "attack", "key": _key(c, "Longsword"), "target": goblin.id, "d20": 1})
	check(ack.get("waiting") == true and str(PV.requests.waiting()[0]["text"]).contains("misses"), "a natural 1: the DM sees the miss too")
	check(PV.requests.approve(str(ack["pid"]))["ok"] and PV.requests.waiting().is_empty(), "...and confirms it")
	PV.requests.set_seat_policy(_seat("brak"), "attacks", "apply")
	var hp := goblin.hp
	ack = await _act(c, {"t": "attack", "key": _key(c, "Longsword"), "target": goblin.id, "d20": 19, "damage": 4})
	check(ack.get("ok") == true and ack.get("hit") == true and goblin.hp == hp - 7, "apply: 4 on the die + 3 lands at once")
	PV.requests.set_seat_policy(_seat("brak"), "attacks", "")
	c.close()


func _test_refusals() -> void:
	section("refusals")
	var c: RefCounted = await _phone("brak")
	var tova := _pc("tova")
	var far := await _act(c, {"t": "attack", "key": _key(c, "Longsword"), "target": tova.id, "d20": 10})
	check(far.get("ok") == false and far.get("code") == "attack_range" and str(far.get("msg")).contains("ft away"),
		"out of reach: %s" % far.get("msg", ""))
	var bow := await _act(c, {"t": "attack", "key": _key(c, "Longbow"), "target": tova.id, "d20": 1})
	check(bow.get("ok") == true and PV.requests.approve(str(bow["pid"]))["ok"], "the longbow reaches her (a miss, so no harm)")
	S.encounter.set_visible(goblin.id, false)
	var hid := await _act(c, {"t": "attack", "key": _key(c, "Longsword"), "target": goblin.id})
	check(hid.get("code") == "no_target", "a hidden creature cannot be picked")
	S.encounter.set_visible(goblin.id, true)
	var bad := await _act(c, {"t": "attack", "key": "w:greataxe:0", "target": goblin.id})
	check(bad.get("code") == "no_attack", "an attack not on the sheet")
	PV.requests.set_seat_policy(_seat("brak"), "attacks", "off")
	var off := await _act(c, {"t": "attack", "key": _key(c, "Longsword"), "target": goblin.id})
	check(off.get("code") == "not_allowed", "the policy off")
	PV.requests.set_seat_policy(_seat("brak"), "attacks", "")
	c.close()


func _hands(c: RefCounted) -> Dictionary:
	return _me(c).get("character", {}).get("sheet", {}).get("hands", {})


func _wkey(c: RefCounted, name: String) -> String:
	for w: Dictionary in _hands(c).get("weapons", []):
		if str(w["name"]) == name:
			return str(w["key"])
	return ""


func _test_hands_before() -> void:
	section("in hand")
	var c: RefCounted = await _phone("brak")
	var h := _hands(c)
	check(h.get("main") == _wkey(c, "Longsword") and h.get("off") == "shield" and h.get("shield") == true,
		"sword and shield in hand: %s" % h)
	var bow: Array = (h.get("weapons", []) as Array).filter(func(w: Dictionary) -> bool: return w["name"] == "Longbow")
	check(bow.size() == 1 and bow[0]["two_handed"] == true, "the longbow is two-handed")
	c.close()


func _test_hands_after() -> void:
	section("drawn, swapped")
	var c: RefCounted = await _phone("brak")
	await c.wait_type("me")
	var h := _hands(c)
	check(h.get("main") == _wkey(c, "Longbow") and h.get("off") == "", "shooting the longbow drew it into both hands: %s" % h)
	var ac: int = _pc("brak").ac
	var ack := await _act(c, {"t": "wield", "hand": "off", "key": "shield"})
	check(ack.get("ok") == true and not ack.has("pid"), "the phone takes up the shield")
	var rec: Dictionary = S.characters.record(ids["brak"])
	var hold := AttackMath.wielding(CharacterModel.new(rec))
	check(hold["off"] == "shield" and hold["main"] == "", "the bow went away for it: %s" % hold)
	check(_pc("brak").ac == ac + 2, "the AC on the table goes up by 2 (%d → %d)" % [ac, _pc("brak").ac])
	ack = await _act(c, {"t": "wield", "hand": "main", "key": _wkey(c, "Longsword")})
	check(ack.get("ok") == true and AttackMath.wielding(CharacterModel.new(S.characters.record(ids["brak"])))["main"] == _wkey(c, "Longsword"),
		"and the longsword")
	check((await _act(c, {"t": "wield", "hand": "main", "key": "w:greataxe:0"})).get("code") == "bad_request", "not a weapon of theirs")
	check((await _act(c, {"t": "wield", "hand": "main", "key": "shield"})).get("code") == "bad_request", "no shield in the main hand")
	c.close()


func _test_save_cantrip() -> void:
	section("a save cantrip")
	var c: RefCounted = await _phone("tova")
	var key := _key(c, "Sacred Flame")
	check(key != "", "Sacred Flame is among Tova's attacks")
	var ack := await _act(c, {"t": "attack", "key": key, "target": goblin.id})
	var asked := str(PV.requests.waiting()[0]["text"])
	check(ack.get("waiting") == true and (asked.contains("saves") or asked.contains("fails")), "the goblin rolls its DEX save, the DM confirms: %s" % asked)
	for w: Dictionary in PV.requests.waiting():
		PV.requests.deny(str(w["id"]))
	c.close()
