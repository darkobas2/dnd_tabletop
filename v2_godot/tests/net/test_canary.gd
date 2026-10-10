extends "res://tests/lib/assertions.gd"

## The projection canary (ROADMAP §6.5): a sentinel in every DM-only field — creature notes, hidden creatures and
## effects, monster HP and AC, a V1 sheet of a monster, the raw combat log, file paths and the map's file name, walls,
## the DM's character notes and backstory, other seats' keys, devices and addresses, another player's rolls for the DM
## only, a Ready trigger, a lobby phone's device — while the DM plays a few rounds; no frame sent to a player, the TV, a
## lobby phone or the classic page may carry one. A seat's own private data (notes, whispers both ways, the DM's roll
## requests, a blind roll's total, an aimed spell waiting for the DM and a level-up — D28) reaches that seat and no one
## else.
## Run: godot --headless --path . -s res://tests/net/test_canary.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const SECRETS := ["CANARY_NOTES", "CANARY_HIDDEN_MONSTER", "CANARY_HIDDEN_EFFECT", "CANARY_LOG", "CANARY_SHEET",
	"CANARY_DIR", "CANARY_DM_NOTES", "CANARY_BACKSTORY", "CANARY_DEVICE", "987001", "987002", "987003",
	"Witchs Herbgarden", "walls", "127.0.0.1", "CANARY_READY", "CANARY_LOBBY_DEV"]
## Seat A's own: it must reach A and nobody else.
const OWN := ["CANARY_OWN_NOTE", "CANARY_OWN_ROLL", "CANARY_HIDDEN_PC"]
## Seat B's own, from the phone actions: only B.
const OWN_B := ["CANARY_WHISPER_B", "CANARY_DM_REPLY", "CANARY_REQ_NOTE", "CANARY_B_NOTES"]

var S: Node
var PV: Node
var base := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	base = Fixture.build(self, "canary", false)
	var lib := base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	PV.start(18940)
	await _plant()
	await _play()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


var _a: RefCounted
var _b: RefCounted
var _tv: RefCounted
var _classic: RefCounted
var _lobby: RefCounted
var _rows: Array[Dictionary] = []


func _plant() -> void:
	section("plant the sentinels")
	var enc: EncounterState = S.encounter
	for r: Dictionary in PV.get_seat_rows():
		if not r.get("missing", false):
			_rows.append(r)
	var art := base.path_join("CANARY_DIR/tokens")
	DirAccess.make_dir_recursive_absolute(art)
	var monster: CreatureState = null
	for c in enc.creatures:
		var p := art.path_join(c.token_path.get_file())
		Fixture.write_png(p, 24, Color.CORAL)
		enc.update_creature(c.id, {"token_path": p, "notes": "CANARY_NOTES secret plans"})
		if monster == null and not c.is_player:
			monster = c
	enc.update_creature(monster.id, {"hp": 987001, "hp_max": 987002, "ac": 987003,
		"character_sheet": {"race": "CANARY_SHEET", "character_class": "Wizard", "level": 3}})
	var hidden := CreatureState.create("CANARY_HIDDEN_MONSTER", 7)
	hidden.is_visible = false
	hidden.position = Vector2i(10, 10)
	enc.add_creature(hidden)
	var eff := MapEffect.create("CANARY_HIDDEN_EFFECT", "circle", Vector2(5, 5), 3, "#ff0000", 0.4, "")
	eff.visible = false
	enc.add_effect(eff)
	enc.paint_walls([Vector2i(1, 1), Vector2i(1, 2)], true)
	enc.log_event("damage", "CANARY_LOG takes 7 damage (3/10 HP)")
	var a_char := str(_rows[0]["character_id"])
	S.characters.edit(a_char, func(r: Dictionary) -> Dictionary:
		r["notes"] = "CANARY_DM_NOTES about this player"
		r["backstory"] = "CANARY_BACKSTORY"
		r["player_notes"] = "CANARY_OWN_NOTE"
		return r)
	var b_char := str(_rows[1]["character_id"])
	S.characters.edit(b_char, func(r: Dictionary) -> Dictionary:
		r["notes"] = "CANARY_DM_NOTES too"
		return r)
	check(S.characters.record(a_char).get("player_notes") == "CANARY_OWN_NOTE", "A's record holds the notes")
	_a = await _join(str(_rows[0]["id"]), "phone A")
	_b = await _join(str(_rows[1]["id"]), "CANARY_DEVICE")
	_tv = V2.new(self)
	await _tv.open(PV.get_port())
	_tv.hello({"mode": "tv"})
	_classic = TcpProbe.new(self)
	await _classic.ws_connect(PV.get_port())
	_lobby = V2.new(self)
	await _lobby.open(PV.get_port())
	_lobby.hello({"mode": "lobby", "dev": "CANARY_LOBBY_DEV"})
	check(not _a.got.is_empty() and not _b.got.is_empty(), "two phones joined")


func _join(seat_id: String, dev: String) -> RefCounted:
	var c := V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": PV.seats.get_seat(seat_id)["token"], "inst": Crypto.new().generate_random_bytes(8).hex_encode(),
		"did": Crypto.new().generate_random_bytes(8).hex_encode(), "dev": dev})
	await c.wait_type("me")
	return c


func _pump_all(ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	var classic_texts := PackedStringArray()
	while Time.get_ticks_msec() - t0 < ms:
		await _a.pump(0)
		await _b.pump(0)
		await _tv.pump(0)
		await _lobby.pump(0)
		classic_texts.append_array(await _classic.ws_collect_texts(1))
		await process_frame
	_classic_seen.append_array(classic_texts)


var _classic_seen := PackedStringArray()


## B becomes a level 5 Wizard with a level to take, aims a Fireball and asks for the level: both wait for the DM.
func _b_casts() -> void:
	var b_char := str(_rows[1]["character_id"])
	var wiz := CharacterBuilder.build(b_char, {"name": "x", "species": "human", "background": "sage", "class": "wizard", "level": 5,
		"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, RulesDB.load_ruleset("srd-5.2.1"))
	S.characters.edit(b_char, func(r: Dictionary) -> Dictionary:
		for k in ["classes", "level_log", "abilities", "background", "species", "proficiencies", "feats"]:
			r[k] = wiz[k]
		r["ruleset"] = "srd-5.2.1"
		r["spells"] = {"wizard": {"spellbook": ["fireball"], "prepared": ["fireball"]}}
		r["advancement"] = {"mode": "milestone", "milestone_level": 6}
		return r)
	await _pump_all(300)
	var me: Array = _b.of_type("me")
	_b.act({"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [6, 6]}})
	_b.act({"t": "levelup", "base_rev": me[-1]["character"]["sheet"]["levelup_rev"], "plan": {"class": "wizard", "hp": "fixed", "picks": {}}})
	await _pump_all(400)
	check(PV.requests.waiting().filter(func(w: Dictionary) -> bool: return w.get("action") in ["cast", "levelup"]).size() == 2,
		"B's aimed Fireball and level-up wait for the DM")


func _play() -> void:
	section("a few rounds at the table")
	var enc: EncounterState = S.encounter
	var a_pc := S.characters.creature_for(str(_rows[0]["character_id"])) as CreatureState
	var b_pc := S.characters.creature_for(str(_rows[1]["character_id"])) as CreatureState
	enc.start_combat()
	await _pump_all(400)
	for i in 6:
		if enc.initiative.get_active() == b_pc:
			_b.act({"t": "end_turn", "ready": "CANARY_READY when the door opens"})
			await _pump_all(250)
			continue
		enc.next_turn()
		await _pump_all(250)
	var b_seat := str(_rows[1]["id"])
	_b.act({"t": "whisper", "text": "CANARY_WHISPER_B"})
	PV.requests.whisper(b_seat, "CANARY_DM_REPLY")
	var rid: PackedStringArray = PV.requests.request_roll(PackedStringArray([b_seat]), {"kind": "skill", "key": "stealth", "dc": 12,
		"vis": "blind", "note": "CANARY_REQ_NOTE"})
	_b.act({"t": "sheet", "patch": {"player_notes": "CANARY_B_NOTES"}, "base": {"player_notes": ""}})
	_b.act({"t": "hp", "op": "damage", "amount": 1})
	_lobby.act({"t": "claim", "seat": str(_rows[2]["id"])})
	await _pump_all(300)
	_b.act({"t": "roll", "rid": rid[0]})
	await _pump_all(300)
	check(PV.requests.messages().any(func(e: Dictionary) -> bool: return str(e["text"]).contains("CANARY_READY")),
		"the DM got B's Ready trigger (so the frames below were tested against it)")
	check(PV.requests.waiting().any(func(e: Dictionary) -> bool: return str(e["text"]).contains("CANARY_LOBBY_DEV")),
		"the DM sees the lobby phone's device")
	var monster: CreatureState = null
	for c in enc.creatures:
		if not c.is_player and c.is_visible:
			monster = c
			break
	enc.damage(monster.id, 5)
	enc.set_condition(monster.id, "Poisoned", true)
	enc.damage(b_pc.id, 2)
	enc.log_event("info", "CANARY_LOG the DM's own note")
	_a.act({"t": "roll", "expr": "1d20", "label": "CANARY_OWN_ROLL", "vis": "dm"})
	_b.act({"t": "roll", "expr": "1d20", "label": "CANARY_B_ROLL", "vis": "dm"})
	_b.act({"t": "roll", "check": {"kind": "skill", "key": "stealth"}, "vis": "public"})
	_a.act({"t": "move", "id": a_pc.id, "cell": [2, 13]})
	await _pump_all(600)
	await _b_casts()
	enc.update_creature(a_pc.id, {"name": "CANARY_HIDDEN_PC"})
	enc.set_visible(a_pc.id, false)
	await _pump_all(600)
	enc.set_visible(a_pc.id, true)
	enc.update_creature(a_pc.id, {"name": "Artificer"})
	enc.end_combat()
	await _pump_all(2300)   # a classic keepalive and a tick
	section("no secret in any frame")
	var who := {"player A": _a.texts, "player B": _b.texts, "TV": _tv.texts, "classic page": _classic_seen, "lobby phone": _lobby.texts}
	for k: String in who:
		check((who[k] as PackedStringArray).size() >= 3, "%s received %d frames" % [k, (who[k] as PackedStringArray).size()])
	var tokens := PackedStringArray()
	for r in _rows:
		tokens.append(str(PV.seats.get_seat(str(r["id"]))["token"]))
	for k: String in who:
		var all := "\n".join(who[k] as PackedStringArray)
		for s: String in SECRETS:
			check(not all.contains(s), "%s never sees %s" % [k, s])
		check(not all.contains(base), "%s sees no file path" % k)
		var leaked := 0
		for t in tokens:
			leaked += 1 if all.contains(t) else 0
		check(leaked == 0, "%s sees no seat key (%d leaked)" % [k, leaked])
	var mine := "\n".join(_a.texts)
	for s: String in OWN:
		check(mine.contains(s), "player A gets its own %s (the canary would see a leak)" % s)
	for k: String in ["player B", "TV", "classic page", "lobby phone"]:
		var all := "\n".join(who[k] as PackedStringArray)
		for s: String in OWN:
			check(not all.contains(s), "%s never sees A's %s" % [k, s])
	var b_all := "\n".join(_b.texts)
	for s: String in OWN_B:
		check(b_all.contains(s), "player B gets its own %s" % s)
	for k: String in ["player A", "TV", "classic page", "lobby phone"]:
		var all := "\n".join(who[k] as PackedStringArray)
		for s: String in OWN_B:
			check(not all.contains(s), "%s never sees B's %s" % [k, s])
	for k: String in ["player A", "TV", "classic page", "lobby phone"]:
		var all := "\n".join(who[k] as PackedStringArray)
		check(not all.contains("\"area\":{") and not all.contains("\"kind\":\"cast\"") and not all.contains("\"kind\":\"levelup\"")
			and not all.contains("casts Fireball"), "%s never sees B's aimed Fireball or level-up" % k)
	check(b_all.contains("\"area\":{") and b_all.contains("\"kind\":\"cast\"") and b_all.contains("\"kind\":\"levelup\""),
		"player B sees its own waiting Fireball and level-up")
	var blind: Array = _b.of_type("event").filter(func(e: Dictionary) -> bool: return e.get("kind") == "roll" and e.get("rid") == rid[0])
	check(blind.size() == 1 and blind[0].get("blind") == true and not blind[0].has("total") and not blind[0].has("detail"),
		"B's blind roll: B hears it was rolled, never the total")
	var req: Array = _b.of_type("event").filter(func(e: Dictionary) -> bool: return e.get("kind") == "roll_request")
	check(req.size() == 1 and not req[0].has("dc") and not _b.of_type("me").any(func(m: Dictionary) -> bool:
		return (m.get("requests", []) as Array).any(func(q: Dictionary) -> bool: return q.has("dc"))), "a hidden DC never reaches B")
	check(not _lobby.of_type("lobby").is_empty() and _lobby.of_type("state").is_empty(), "the lobby phone got its list, never the table")
	check("\n".join(_b.texts).contains("CANARY_B_ROLL"), "player B gets its own roll for the DM")
	for k: String in ["player A", "TV", "classic page"]:
		check(not "\n".join(who[k] as PackedStringArray).contains("CANARY_B_ROLL"), "%s never sees B's roll for the DM" % k)
	check("\n".join(_b.texts).contains("\"label\":\"Stealth\"") and "\n".join(_tv.texts).contains("\"label\":\"Stealth\""),
		"B's public roll reached everyone (the frames above were really collected)")
	_a.close()
	_b.close()
	_tv.close()
	_classic.close()
	_lobby.close()
