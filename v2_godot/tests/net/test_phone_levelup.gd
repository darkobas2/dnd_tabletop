extends "res://tests/lib/assertions.gd"

## Level-ups from the phone over raw sockets (ROADMAP §4 A6, decision D20): the phone's wizard data, the hit die rolled
## once (also across an Undo and a restart), the submission and its refusals, approval and Undo, the DM's wizard (with
## a feat's +1 kept), a subclass, ability picks only where the level offers them, and a level-up that does not expire.
## Run: godot --headless --path . -s res://tests/net/test_phone_levelup.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18965

var S: Node
var PV: Node
var base := ""
## "mira" (2024 wizard 5), "bren" (2024 fighter 2), "zed" (fighter 20, on no map), "vex" (fighter 18, on no map)
## -> character id
var ids := {}
var _did := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	_setup()
	await _test_no_level_yet()
	await _test_plan()
	await _test_hp_roll_and_review()
	await _test_submit_and_approve()
	await _test_review_in_wizard()
	await _test_subclass()
	await _test_refusals()
	await _test_ability_picks()
	await _test_epic_boon()
	await _test_taken_after_cancel()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _setup() -> void:
	base = Fixture.build(self, "levelup", false)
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
		"prepared": ["magic-missile", "shield", "burning-hands", "web", "fireball"]}}
	ids["mira"] = _create(mira)
	ids["bren"] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": "Bren", "player": "Cas", "sprite": "Aasimar_Cleric.png",
		"species": "human", "background": "soldier", "class": "fighter", "level": 2,
		"scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, db))
	ids["zed"] = _create(CharacterBuilder.build(CharacterStore.new_id(), {"name": "Zed", "sprite": "", "species": "human",
		"background": "soldier", "class": "fighter", "level": 20, "scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, db))
	var vex := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Vex", "sprite": "", "species": "human", "background": "soldier",
		"class": "fighter", "subclass": "champion", "level": 18, "scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, db)
	vex["advancement"] = {"mode": "milestone", "milestone_level": 19}
	ids["vex"] = _create(vex)
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.resolve_character_edits(false)
	S.set_map_pixel_size(Vector2(795, 555))
	S.encounter.end_combat()
	check(PV.start(PORT) == OK, "the player view runs")
	PV.seats.ensure(ids["zed"], "Zed", "")
	PV.seats.ensure(ids["vex"], "Vex", "")
	check(_pc("mira") != null and _pc("bren") != null and _seat("zed") != "" and _seat("vex") != "", "Mira and Bren on the map, Zed and Vex with a seat")


func _create(rec: Dictionary) -> String:
	rec["state"]["updated"] = CharacterStore.now_iso()
	return str(CharacterStore.create(rec).get("id", ""))


func _pc(key: String) -> CreatureState:
	return S.characters.creature_for(ids[key])


func _seat(key: String) -> String:
	return str(PV.seats.seat_for_character(ids[key]).get("id", ""))


func _rec(key: String) -> Dictionary:
	return S.characters.live_record(ids[key])


func _model(key: String) -> CharacterModel:
	var r := _rec(key)
	return CharacterModel.new(r, RulesDB.load_ruleset(str(r.get("ruleset", "srd-5.2.1"))))


func _phone(key: String) -> RefCounted:
	_did += 1
	var c := V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": str(PV.seats.get_seat(_seat(key))["token"]), "inst": "%016x" % (0x9000 + _did),
		"did": "%016x" % (0xa000 + _did), "dev": "test phone"})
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


func _act(c: RefCounted, msg: Dictionary) -> Dictionary:
	var mark: int = c.got.size()
	var n: int = c.act(msg)
	return await c.wait_ack(n, mark)


func _sheet(c: RefCounted) -> Dictionary:
	return _me(c)["character"]["sheet"]


func _logs_with(text: String) -> Array:
	return S.encounter.log.get_entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(text))


func _milestone(key: String) -> void:
	S.characters.edit(ids[key], func(r: Dictionary) -> Dictionary: return Advancement.grant_milestone(r,
		CharacterModel.new(r, RulesDB.load_ruleset(str(r.get("ruleset", "srd-5.2.1"))))))


func _choice(plan: Dictionary, key: String) -> Dictionary:
	for c: Dictionary in plan.get("choices", []):
		if c["key"] == key:
			return c
	return {}


func _test_no_level_yet() -> void:
	section("no level available yet")
	var a := await _phone("mira")
	check(_sheet(a)["levels_available"] == 0.0 and _sheet(a)["level_up"] == "", "the sheet says no level is available")
	var ack := await _act(a, {"t": "levelup_plan"})
	check(ack.get("ok") == true and ack["plan"]["available"] == 0.0 and ack["plan"]["class"] == "wizard",
		"the phone may still look at the next level")
	var sub := await _act(a, {"t": "levelup", "base_rev": _sheet(a)["levelup_rev"], "plan": {"class": "wizard", "hp": "fixed", "picks": {}}})
	check(sub.get("code") == "no_level", "a submission without a level available: no_level")
	await _close_all([a])


func _test_plan() -> void:
	section("what the phone's wizard is told")
	_milestone("mira")
	var a := await _phone("mira")
	check(_sheet(a)["levels_available"] == 1.0 and _sheet(a)["level_up"] == "Level 6 available", "a milestone: level 6 available")
	var ack := await _act(a, {"t": "levelup_plan"})
	var plan: Dictionary = ack.get("plan", {})
	check(plan.get("class") == "wizard" and plan.get("class_level") == 6.0 and plan.get("total_level") == 6.0
		and plan.get("rev") == _sheet(a)["levelup_rev"], "the primary class's next level (6), with the revision it was planned on")
	var classes: Array = plan.get("classes", [])
	var barb: Array = classes.filter(func(c: Dictionary) -> bool: return c["id"] == "barbarian")
	check(classes[0]["id"] == "wizard" and classes[0]["own"] == true and classes.size() >= 12 and barb.size() == 1
		and str(barb[0]["warnings"]).contains("multiclass prerequisites"), "own class first; every other with its multiclass warning")
	var hp: Dictionary = plan.get("hp", {})
	check(hp.get("die") == 6.0 and hp.get("con_mod") == 2.0 and hp.get("gain_fixed") == 6.0 and hp.get("rolled") == null
		and hp.get("method") == "fixed" and hp.get("max_before") == float(_model("mira").hp_max()), "hit points: d6, fixed +6 (4 + CON 2)")
	check(not (plan.get("features", []) as Array).is_empty() and str(plan["features"][0]["name"]) != ""
		and str(plan["features"][0]["text"]) != "", "the level's features with their text: %s" % str((plan["features"] as Array).map(
		func(f: Dictionary) -> String: return f["name"])))
	var book := _choice(plan, "spellbook")
	check(book.get("kind") == "spells" and book.get("count") == 2.0 and (book["spells"] as Array).has("haste")
		and not (book["spells"] as Array).has("fireball") and not (book["spells"] as Array).has("cone-of-cold"),
		"two spellbook spells: Wizard spells up to 3rd level the book lacks")
	var prep := _choice(plan, "prepared")
	check(prep.get("kind") == "spells" and (prep["preset"] as Array).has("fireball") and str(prep["title"]).contains("Prepared"),
		"the prepared list, preset to today's")
	check(plan.get("subclass", {}).get("needed") == false, "no subclass at this level")
	await _close_all([a])


func _test_hp_roll_and_review() -> void:
	section("the table rolls the hit die once; the review")
	var a := await _phone("mira")
	var n_log: int = S.encounter.log.size()
	var r1 := await _act(a, {"t": "levelup_plan", "class": "wizard", "hp": "roll"})
	var die := int(r1["plan"]["hp"]["rolled"])
	check(die >= 1 and die <= 6 and r1["plan"]["hp"]["method"] == "roll" and _logs_with("Mira (level 6 hit points): 1d6 = %d" % die).size() == 1,
		"rolled at the table and logged: %d" % die)
	var r2 := await _act(a, {"t": "levelup_plan", "class": "wizard", "hp": "roll"})
	var r3 := await _act(a, {"t": "levelup_plan", "class": "wizard", "hp": "fixed"})
	check(int(r2["plan"]["hp"]["rolled"]) == die and r3["plan"]["hp"]["method"] == "roll" and _logs_with("level 6 hit points").size() == 1
		and S.encounter.log.size() == n_log + 1, "asked again (or for the fixed value): the same roll, never a second one")
	var rv := await _act(a, {"t": "levelup_plan", "class": "wizard", "hp": "roll", "review": true,
		"picks": {"spellbook": ["haste", "fly"]}})
	var review: Dictionary = rv["plan"].get("review", {})
	var level_row: Array = (review.get("rows", []) as Array).filter(func(r: Array) -> bool: return r[0] == "Level")
	check(level_row.size() == 1 and level_row[0][1] == "5 (Wizard 5)" and level_row[0][2] == "6 (Wizard 6)", "the review: level 5 → 6")
	check(str(review.get("summary")) == "Mira reaches level 6 (Wizard 6): %+d HP (rolled %d); Spellbook Haste, Fly" % [die + 2, die]
		and (review.get("picks", []) as Array).has("Spellbook Haste, Fly"), "the summary line: %s" % review.get("summary"))
	var bad := await _act(a, {"t": "levelup_plan", "class": "warlord"})
	check(bad.get("code") == "bad_request", "an unknown class: bad_request")
	await _close_all([a])


func _test_submit_and_approve() -> void:
	section("the submission waits for the DM; approved with one tap, then undone")
	var a := await _phone("mira")
	var rev: String = _sheet(a)["levelup_rev"]
	var die := int((await _act(a, {"t": "levelup_plan", "class": "wizard", "hp": "roll"}))["plan"]["hp"]["rolled"])
	var stale := await _act(a, {"t": "levelup", "base_rev": "0123456789abcdef", "plan": {"class": "wizard", "hp": "roll", "picks": {}}})
	check(stale.get("code") == "stale" and stale.get("current") == rev, "a plan made on another revision: stale, with the current one")
	var mark: int = a.got.size()
	var sub := await _act(a, {"t": "levelup", "base_rev": rev, "plan": {"class": "wizard", "hp": "roll",
		"picks": {"spellbook": ["haste", "fly"], "nonsense": ["x"]}}})
	check(sub.get("ok") == true and str(sub.get("pid", "")).begins_with("p_"), "submitted: it waits for the DM")
	var me: Dictionary = await a.wait_for(func(x: Dictionary) -> bool: return x.get("t") == "me" and not (x["pending"] as Array).is_empty(), mark)
	var p: Dictionary = me["pending"][0] if not me.is_empty() else {}
	check(p.get("kind") == "levelup" and p.get("level") == 6.0 and str(p.get("what")) == "level 6 (Wizard 6) · %+d HP (rolled %d); Spellbook Haste, Fly" % [die + 2, die],
		"me.pending: %s" % str(p))
	var w: Array = PV.requests.waiting()
	check(w.size() == 1 and w[0]["action"] == "levelup" and int(w[0]["level"]) == 6 and str(w[0]["summary"]).begins_with("Mira reaches level 6")
		and (w[0]["warnings"] as Array).is_empty(), "the DM sees the level-up with its summary")
	check((await _act(a, {"t": "levelup", "base_rev": rev, "plan": {"class": "wizard", "hp": "fixed", "picks": {}}})).get("code") == "levelup_waits",
		"a second one while the first waits: levelup_waits")
	var hp0 := _model("mira").hp_max()
	var r: Dictionary = PV.requests.approve(str(sub["pid"]))
	var m := _model("mira")
	var mine: Dictionary = _rec("mira")["spells"]["wizard"]
	check(r["ok"] and m.total_level() == 6 and m.hp_max() == hp0 + die + 2 and (mine["spellbook"] as Array).has("haste")
		and (mine["spellbook"] as Array).has("fly"), "approved: Mira is a level 6 Wizard with the rolled hit points and the new spells")
	check(_pc("mira").hp_max == m.effective_hp_max(), "her token follows")
	var line: Array = _logs_with("Mira reaches level 6 (Wizard 6)")
	check(line.size() == 1 and line[0]["data"].get("source") == "player:" + _seat("mira"), "logged once, from the phone")
	var ev: Dictionary = await a.wait_for(func(x: Dictionary) -> bool: return x.get("t") == "event" and x.get("kind") == "proposal", mark)
	check(ev.get("status") == "approved", "the phone hears it was approved")
	me = await a.wait_for(func(x: Dictionary) -> bool: return x.get("t") == "me" and x["character"]["sheet"]["level"] == 6.0, mark)
	check(not me.is_empty() and me["character"]["sheet"]["levels_available"] == 0.0, "its sheet: level 6, none available now")
	var ch: Array = PV.requests.changes(_seat("mira"))
	check(ch[0]["approved"] and str(ch[0]["what"]).begins_with("level 6 (Wizard 6) · "), "among the seat's changes")
	r = PV.requests.undo(str(ch[0]["uid"]))
	check(r["ok"] and _model("mira").total_level() == 5 and not (_rec("mira")["spells"]["wizard"]["spellbook"] as Array).has("haste")
		and _logs_with("Mira's level 6 is undone (Wizard)").size() == 1, "Undo: back to level 5")
	var again := await _act(a, {"t": "levelup_plan", "class": "wizard", "hp": "roll"})
	check(int(again["plan"]["hp"]["rolled"]) == die and _logs_with("level 6 hit points").size() == 1,
		"after the Undo level 6 keeps its roll: asking again rolls nothing (no fishing for a better die)")
	check(int((_rec("mira").get(PlayerLevelUp.ROLLS_KEY, {}) as Dictionary).get("6:wizard", 0)) == die, "the roll is kept in the character file")
	await _close_all([a])
	PV.stop()
	check(PV.start(PORT) == OK, "the player view restarts")
	a = await _phone("mira")
	var later := await _act(a, {"t": "levelup_plan", "class": "wizard", "hp": "roll"})
	check(int(later["plan"]["hp"]["rolled"]) == die and later["plan"]["hp"]["method"] == "roll" and _logs_with("level 6 hit points").size() == 1,
		"...and after a restart of the player view")
	await _close_all([a])


func _test_review_in_wizard() -> void:
	section("the DM reviews it in the level-up wizard")
	var a := await _phone("mira")
	var sub := await _act(a, {"t": "levelup", "base_rev": _sheet(a)["levelup_rev"], "plan": {"class": "wizard", "hp": "fixed",
		"picks": {"spellbook": ["counterspell", "haste"]}}})
	var d: Window = PV.requests.open_level_up(str(sub["pid"]))
	check(d != null, "Review… opens the wizard")
	if d == null:
		await _close_all([a])
		return
	root.add_child(d)
	await _frames(2)
	var die := int((_rec("mira").get(PlayerLevelUp.ROLLS_KEY, {}) as Dictionary).get("6:wizard", 0))
	check(d.get("step") == "review" and d.get("class_id") == "wizard" and (d.get("picks")["spellbook"] as Array) == ["counterspell", "haste"]
		and d.get("hp")["method"] == "roll" and int(d.get("hp")["die"]) == die and str(d.get("from_phone")).contains("sent this level-up from the phone"),
		"on its Review step with the phone's class and picks, and level 6's roll (the phone asked for the fixed value after it)")
	var mark: int = a.got.size()
	check(d.call("take") == OK and _model("mira").total_level() == 6 and PV.requests.waiting().is_empty(), "▲ Take level: taken, the request done")
	var ev: Dictionary = await a.wait_for(func(x: Dictionary) -> bool: return x.get("t") == "event" and x.get("kind") == "proposal", mark)
	check(ev.get("status") == "approved", "the phone hears it was approved")
	var ch: Array = PV.requests.changes(_seat("mira"))
	check(str(ch[0]["what"]).begins_with("level 6 (Wizard 6) · %+d HP (rolled %d); Spellbook Counterspell, Haste" % [die + 2, die])
		and PV.requests.undo(str(ch[0]["uid"]))["ok"] and _model("mira").total_level() == 5, "the seat's changes list it, and Undo works there too")
	check(PV.requests.open_level_up("p_9999") == null and PV.requests.last_error != "", "a request that is gone opens nothing")
	await _close_all([a])


func _test_subclass() -> void:
	section("a subclass picked at its level")
	_milestone("bren")
	var b := await _phone("bren")
	var plan: Dictionary = (await _act(b, {"t": "levelup_plan"}))["plan"]
	var sub: Dictionary = plan.get("subclass", {})
	check(sub.get("needed") == true and (sub.get("options", []) as Array).any(func(o: Dictionary) -> bool: return o["id"] == "champion")
		and str(sub["options"][0]["text"]) != "", "Fighter 3 picks a subclass: the options with their features")
	var picked: Dictionary = (await _act(b, {"t": "levelup_plan", "subclass": "champion", "review": true}))["plan"]
	check(picked["subclass"]["chosen"] == "champion" and str(picked["review"]["summary"]).contains("Champion"), "the review names it")
	var s := await _act(b, {"t": "levelup", "base_rev": _sheet(b)["levelup_rev"], "plan": {"class": "fighter", "subclass": "champion",
		"hp": "fixed", "picks": {}}})
	PV.requests.approve(str(s["pid"]))
	check(_model("bren").total_level() == 3 and _model("bren").subclass_of("fighter") == "champion", "approved: Bren is a Champion")
	_milestone("bren")
	plan = (await _act(b, {"t": "levelup_plan"}))["plan"]
	var feat := _choice(plan, "feat")
	var asi: Array = (feat.get("feats", []) as Array).filter(func(f: Dictionary) -> bool: return f["id"] == "ability-score-improvement")
	var grow: Array = (feat.get("feats", []) as Array).filter(func(f: Dictionary) -> bool: return f.has("increase"))
	check(feat.get("kind") == "feat" and asi.size() == 1 and (feat["abilities"] as Array).size() == 6 and not grow.is_empty(),
		"level 4: the Ability Score Improvement or another feat (with its own +1)")
	var wm := _choice(plan, "weapon_mastery")
	check(wm.get("kind") == "multi" and (wm["options"] as Array).size() > 20, "Weapon Mastery: pick from the SRD weapons")
	await _close_all([b])


func _test_refusals() -> void:
	section("refusals")
	var b := await _phone("bren")
	var rev: String = _sheet(b)["levelup_rev"]
	check((await _act(b, {"t": "levelup", "base_rev": rev, "plan": {"class": "fighter", "hp": "fixed", "picks": {"feat": [{"x": 1}]}}})).get("code")
		== "bad_request", "malformed picks: bad_request")
	check((await _act(b, {"t": "levelup", "base_rev": rev, "plan": {"class": "fighter", "hp": "fixed", "picks": "all of them"}})).get("code")
		== "bad_request", "picks that are no object: bad_request")
	check((await _act(b, {"t": "levelup", "base_rev": rev, "plan": "fighter"})).get("code") == "bad_request", "no plan: bad_request")
	check((await _act(b, {"t": "levelup", "base_rev": rev, "plan": {"class": "fighter", "subclass": "evoker", "hp": "fixed"}})).get("code")
		== "bad_request", "another class's subclass: bad_request")
	PV.requests.set_seat_policy(_seat("bren"), "levelup", "off")
	check((await _act(b, {"t": "levelup_plan"})).get("code") == "not_allowed"
		and (await _act(b, {"t": "levelup", "base_rev": rev, "plan": {"class": "fighter", "hp": "fixed", "picks": {}}})).get("code") == "not_allowed",
		"\"Not from the phone\": neither the plan nor the submission")
	PV.requests.set_seat_policy(_seat("bren"), "levelup", "")
	PV.set_paused(true)
	check((await _act(b, {"t": "levelup_plan"})).get("code") == "paused", "every phone paused: paused")
	PV.set_paused(false)
	var z := await _phone("zed")
	check((await _act(z, {"t": "levelup_plan"})).get("code") == "max_level"
		and (await _act(z, {"t": "levelup", "base_rev": _sheet(z)["levelup_rev"], "plan": {"class": "fighter", "hp": "fixed"}})).get("code") == "max_level",
		"level 20: max_level")
	check(_sheet(z)["at_max"] == true, "the sheet says so")
	var ok := await _act(b, {"t": "levelup", "base_rev": rev, "plan": {"class": "fighter", "hp": "fixed", "picks": {"feat": "alert"}}})
	check(ok.get("ok") == true and (await _act(b, {"t": "cancel", "pid": ok["pid"]})).get("ok") == true and PV.requests.waiting().is_empty(),
		"a waiting level-up can be taken back")
	await _close_all([b, z])


func _test_ability_picks() -> void:
	section("ability increases only where the level offers them, as the feat gives them")
	var a := await _phone("mira")
	var scores := _model("mira").ability_scores()
	var sub := await _act(a, {"t": "levelup", "base_rev": _sheet(a)["levelup_rev"], "plan": {"class": "wizard", "hp": "fixed", "picks": {
		"spellbook": ["haste", "fly"], "asi": {"INT": 2}, "feat": "alert",
		"feat_increase": {"STR": 30, "DEX": 30, "CON": 30, "INT": 30, "WIS": 30, "CHA": 30, "max": 30}}}})
	var w: Dictionary = PV.requests.waiting()[0] if not PV.requests.waiting().is_empty() else {}
	check(sub.get("ok") == true and str(w.get("summary", "")).ends_with("; Spellbook Haste, Fly") and (w.get("warnings", []) as Array).is_empty(),
		"Wizard 6 offers no ASI or feat: those picks are dropped, the DM's row shows what is taken (%s)" % w.get("text", ""))
	PV.requests.approve(str(sub.get("pid", "")))
	check(_model("mira").total_level() == 6 and _model("mira").ability_scores() == scores and not (_rec("mira").get("feats", []) as Array).has("alert"),
		"approved: level 6, no score and no feat changed")
	PV.requests.undo(str(PV.requests.changes(_seat("mira"))[0]["uid"]))
	await _close_all([a])
	var b := await _phone("bren")
	var rev: String = _sheet(b)["levelup_rev"]
	var wm := ["longsword", "dagger", "spear"]
	for bad: Dictionary in [{"feat": "alert", "feat_increase": {"CHA": 2, "WIS": 2, "max": 30}},
			{"feat": "grappler", "feat_increase": {"CHA": 1, "max": 20}}, {"feat": "grappler", "feat_increase": {"DEX": 1, "max": 30}},
			{"feat": "grappler", "feat_increase": {"STR": 1, "DEX": 1, "max": 20}}, {"feat": "ability-score-improvement", "asi": {"STR": 30, "max": 30}},
			{"feat": "ability-score-improvement", "asi": {"STR": 2, "DEX": 2}}, {"feat": "alert", "asi": {"STR": 2}},
			{"feat": "ability-score-improvement", "asi": {"STR": 2}, "feat_increase": {"STR": 1, "max": 20}}]:
		var r := await _act(b, {"t": "levelup", "base_rev": rev, "plan": {"class": "fighter", "hp": "fixed", "picks": bad}})
		check(r.get("code") == "bad_request", "refused: %s" % JSON.stringify(bad))
	check((await _act(b, {"t": "levelup_plan", "picks": {"feat": "alert", "feat_increase": {"CHA": 2, "max": 30}}})).get("code") == "bad_request",
		"...and in the wizard's plan")
	check(PV.requests.waiting().is_empty(), "nothing waits")
	var dex := _model("bren").ability_score("DEX")
	var g := await _act(b, {"t": "levelup", "base_rev": rev, "plan": {"class": "fighter", "hp": "fixed", "picks": {"feat": "grappler",
		"feat_increase": {"DEX": 1, "max": 20}, "weapon_mastery": wm}}})
	w = PV.requests.waiting()[0] if not PV.requests.waiting().is_empty() else {}
	check(g.get("ok") == true and str(w.get("text", "")).contains("Feat Grappler (DEX +1)") and (w.get("warnings", []) as Array).is_empty(),
		"Grappler with its +1 to Dexterity: the DM's row says so (%s)" % w.get("text", ""))
	var d: Window = PV.requests.open_level_up(str(g.get("pid", "")))
	check(d != null, "Review… opens it")
	if d == null:
		await _close_all([b])
		return
	root.add_child(d)
	await _frames(2)
	check(JSON.stringify((d.get("picks") as Dictionary).get("feat_increase")) == JSON.stringify({"DEX": 1, "max": 20}),
		"the DM's wizard keeps the phone's +1 to Dexterity: %s" % JSON.stringify(d.get("picks")))
	check((d.get("review_text") as RichTextLabel).get_parsed_text().contains("Feat Grappler (DEX +1)"), "...and its review shows it")
	check(d.call("take") == OK and _model("bren").total_level() == 4 and _model("bren").ability_score("DEX") == dex + 1
		and _model("bren").ability_score("STR") == 15, "▲ Take level: DEX %d → %d, STR unchanged" % [dex, dex + 1])
	check(_logs_with("Bren reaches level 4 (Fighter 4): +8 HP (fixed); Feat Grappler (DEX +1)").size() == 1, "the log line names the +1")
	await _close_all([b])


func _test_epic_boon() -> void:
	section("an Epic Boon's +1 to any ability through Review…")
	var v := await _phone("vex")
	var plan: Dictionary = (await _act(v, {"t": "levelup_plan"}))["plan"]
	var boon := _choice(plan, "feat")
	var fate: Array = (boon.get("feats", []) as Array).filter(func(f: Dictionary) -> bool: return f["id"] == "boon-of-fate")
	check(plan.get("total_level") == 19.0 and fate.size() == 1 and (fate[0]["increase"]["abilities"] as Array).size() == 6
		and fate[0]["increase"]["max"] == 30.0, "level 19: Boon of Fate raises any ability, up to 30")
	var cha := CharacterModel.new(CharacterStore.load_record(ids["vex"])["data"], RulesDB.load_ruleset("srd-5.2.1")).ability_score("CHA")
	var s := await _act(v, {"t": "levelup", "base_rev": _sheet(v)["levelup_rev"], "plan": {"class": "fighter", "hp": "fixed",
		"picks": {"feat": "boon-of-fate", "feat_increase": {"CHA": 1, "max": 30}}}})
	var d: Window = PV.requests.open_level_up(str(s.get("pid", "")))
	check(s.get("ok") == true and d != null, "sent; Review… opens it")
	if d == null:
		await _close_all([v])
		return
	root.add_child(d)
	await _frames(2)
	check(JSON.stringify((d.get("picks") as Dictionary).get("feat_increase")) == JSON.stringify({"CHA": 1, "max": 30}),
		"the wizard keeps +1 Charisma (max 30): %s" % JSON.stringify(d.get("picks")))
	d.call("take")
	var m := CharacterModel.new(CharacterStore.load_record(ids["vex"])["data"], RulesDB.load_ruleset("srd-5.2.1"))
	check(m.total_level() == 19 and m.ability_score("CHA") == cha + 1 and m.ability_score("STR") == 15, "taken: CHA %d → %d" % [cha, cha + 1])
	await _close_all([v])


func _test_taken_after_cancel() -> void:
	section("a level-up waits until the DM answers; taken after the phone took it back")
	var a := await _phone("mira")
	var sub := await _act(a, {"t": "levelup", "base_rev": _sheet(a)["levelup_rev"], "plan": {"class": "wizard", "hp": "fixed",
		"picks": {"spellbook": ["haste", "fly"]}}})
	PV.hub.desk.poll(Time.get_ticks_msec() + PlayerDesk.WAIT_MS + 60000)
	check(sub.get("ok") == true and PV.requests.waiting().size() == 1, "eleven minutes later it still waits (a level-up does not expire)")
	var d: Window = PV.requests.open_level_up(str(sub.get("pid", "")))
	if d == null:
		check(false, "Review… opens it")
		await _close_all([a])
		return
	root.add_child(d)
	await _frames(2)
	var mark: int = a.got.size()
	check((await _act(a, {"t": "cancel", "pid": sub["pid"]})).get("ok") == true and PV.requests.waiting().is_empty(),
		"the phone takes it back while the DM reviews it")
	check(d.call("take") == OK and _model("mira").total_level() == 6, "the DM takes the level anyway")
	var ev: Dictionary = await a.wait_for(func(x: Dictionary) -> bool: return (x.get("t") == "event" and x.get("kind") == "notice"
		and str(x.get("text", "")).begins_with("The DM applied your level-up: level 6 (Wizard 6)")), mark)
	check(not ev.is_empty(), "the phone is told: %s" % str(ev.get("text", "")))
	var ch: Array = PV.requests.changes(_seat("mira"))
	check(not ch.is_empty() and str(ch[0]["what"]).begins_with("level 6 (Wizard 6)") and PV.requests.undo(str(ch[0]["uid"]))["ok"]
		and _model("mira").total_level() == 5, "it is among the seat's changes, with Undo")
	await _close_all([a])
