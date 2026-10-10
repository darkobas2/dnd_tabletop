extends RefCounted

## The shared table tablet, run by tests/net/test_table_tablet.gd through run_suite().

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18987

var t # the test script (assertions.gd)
var S: Node
var PV: Node


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	PV = t.root.get_node("PlayerView")
	var base: String = Fixture.build(t, "table_tablet", false)
	var lib := base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	PV.start(PORT)
	await _test_tablet()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""


func _pcs() -> Array:
	return S.encounter.creatures.filter(func(c: CreatureState) -> bool: return c.is_player and S.characters.character_of(c.id) != "")


func _test_tablet() -> void:
	t.section("the table's tablet")
	var link: String = PV.table_link("http://10.0.0.5:%d/" % PORT)
	t.check(link.begins_with("http://10.0.0.5:%d/play#t=" % PORT) and link == PV.table_link("http://10.0.0.5:%d/" % PORT),
		"one table link, kept: " + link)
	var token := link.get_slice("#t=", 1)
	if S.encounter.initiative.in_combat:
		S.encounter.end_combat()
	var pcs := _pcs()
	if not t.check(pcs.size() >= 2, "the fixture has a party (%d)" % pcs.size()):
		return
	var bad = V2.new(t)
	await bad.open(PV.get_port())
	bad.hello({"mode": "table", "k": SeatRegistry.new_token()})
	t.check(await bad.wait_closed() == PlayerHub.CLOSE_REVOKED, "a wrong table link is refused")
	var tab = V2.new(t)
	await tab.open(PV.get_port())
	tab.hello({"mode": "table", "k": token})
	var w: Dictionary = await tab.wait_type("welcome")
	var tb: Dictionary = await tab.wait_type("table")
	var names: Array = (tb.get("offer", []) as Array).map(func(e: Dictionary) -> String: return e["name"])
	t.check(w.get("role") == "player" and names.size() == pcs.size() and names.has(pcs[0].name),
		"it joins and lists the party: %s" % str(names))
	var first: String = tb["current"]
	t.check(first != "" and tb["seat"]["id"] == first and not tb["follow"], "it plays the first character outside a fight (%s)" % str(tb))
	var me: Dictionary = await tab.wait_type("me")
	t.check(me.get("character", {}).get("name") == tb["seat"]["name"], "with that character's sheet")
	# tap another character
	var other: Dictionary = (tb["offer"] as Array)[1]
	var mark: int = tab.got.size()
	var n: int = tab.act({"t": "table_pick", "seat": other["id"]})
	var ack: Dictionary = await tab.wait_ack(n, mark)
	var tb2: Dictionary = await tab.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "table" and m.get("current") == other["id"], mark)
	var is_other := func(m: Dictionary) -> bool: return m.get("t") == "me" and m.get("character", {}).get("name") == other["name"]
	var me2: Dictionary = await tab.wait_for(is_other, mark)
	t.check(ack.get("ok") == true and not tb2.is_empty() and not me2.is_empty(), "a tap switches to %s and sends its sheet" % other["name"])
	# it acts as the character it shows
	mark = tab.got.size()
	n = tab.act({"t": "whisper", "text": "From the tablet"})
	await tab.wait_ack(n, mark)
	var last: Dictionary = PV.get_dm_messages().back() if not PV.get_dm_messages().is_empty() else {}
	t.check(str(last.get("text", "")).contains(other["name"]), "its whisper comes from %s: %s" % [other["name"], last.get("text", "")])
	# a fight: it follows the turn
	var enc: EncounterState = S.encounter
	for c in enc.creatures:
		enc.set_initiative(c.id, 1)
	enc.set_initiative(pcs[0].id, 20)
	enc.set_initiative(pcs[1].id, 19)
	for c in enc.creatures:
		if not c.is_player and not c.is_summon():
			enc.set_initiative(c.id, 18)
			break
	mark = tab.got.size()
	enc.start_combat()
	var pc0_seat: String = PV.seats.seat_for_character(S.characters.character_of(pcs[0].id))["id"]
	var tb3: Dictionary = await tab.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "table" and m.get("current") == pc0_seat, mark)
	t.check(not tb3.is_empty() and tb3["follow"], "in a fight it plays whoever's turn it is (%s)" % pcs[0].name)
	mark = tab.got.size()
	n = tab.act({"t": "table_pick", "seat": other["id"]})
	ack = await tab.wait_ack(n, mark)
	t.check(ack.get("ok") == false and ack.get("code") == "follows_turn", "no tapping away during a fight")
	mark = tab.got.size()
	enc.next_turn()
	var pc1_seat: String = PV.seats.seat_for_character(S.characters.character_of(pcs[1].id))["id"]
	var tb4: Dictionary = await tab.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "table" and m.get("current") == pc1_seat, mark)
	t.check(not tb4.is_empty(), "the next turn moves it to %s" % pcs[1].name)
	mark = tab.got.size()
	enc.next_turn() # a monster's turn
	await tab.pump(400)
	var moved := tab.of_type("table", mark).filter(func(m: Dictionary) -> bool: return m.get("current") != pc1_seat)
	var act_c := enc.initiative.get_active()
	t.check(moved.is_empty() and act_c != null and not act_c.is_player,
		"a monster's turn keeps the last character (%s, %s)" % [act_c.name if act_c != null else "-", str(moved)])
	enc.end_combat()
	# a new link closes the tablet
	PV.revoke_table_link()
	t.check(await tab.wait_closed() == PlayerHub.CLOSE_REVOKED, "a new table link closes the tablet on the old one")
	t.check(PV.table_link("http://x/").get_slice("#t=", 1) != token, "...and the link changed")
	tab.close()
	bad.close()
