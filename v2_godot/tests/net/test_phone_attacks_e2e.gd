extends "res://tests/lib/assertions.gd"

## Attacks on the phone in a real headless Chromium at 390x844: the sheet's Attacks card, ⚔ Attack in the turn bar during
## a fight, the attack sheet (attacks, targets nearest first with their distance, out of reach dimmed), an attack sent
## and its toast, the damage waiting for the DM; no JavaScript error or CSP violation. Screenshots go to the sandbox, or
## to $DND_SHOTS. Skipped (with a note) without chromium or python websockets.
## Run: godot --headless --path . -s res://tests/net/test_phone_attacks_e2e.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const Driver := preload("res://tests/net/browser_driver.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18977

var S: Node
var PV: Node
var base := ""
var shots := ""
var b: RefCounted
var cid := ""
var pc: CreatureState
var goblin: CreatureState


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	if not Driver.available():
		skip("chromium or python3 websockets not available on this machine")
		check(true, "nothing to run without a browser")
		finish()
		return
	_setup()
	b = Driver.new(self)
	if check(b.start(), "the browser probe starts"):
		await _test_attack()
		await _test_scrolling()
		await _test_console()
	await b.stop()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	print("  screenshots in ", shots)
	finish()


func _setup() -> void:
	base = Fixture.build(self, "attacks_e2e", false)
	var lib := base.path_join("map_library")
	shots = OS.get_environment("DND_SHOTS") if OS.get_environment("DND_SHOTS") != "" else base.path_join("shots")
	DirAccess.make_dir_recursive_absolute(shots)
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	var db := RulesDB.load_ruleset("srd-5.2.1")
	var brak := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Brak", "player": "Ana", "sprite": "Elf_Cleric2.png",
		"species": "human", "background": "soldier", "class": "fighter", "level": 3,
		"scores": {"STR": 16, "DEX": 14, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, db)
	brak["equipment"] = "Chain mail, longsword, shield, longbow and 20 arrows"
	brak["state"]["updated"] = CharacterStore.now_iso()
	cid = str(CharacterStore.create(brak).get("id", ""))
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.resolve_character_edits(false)
	S.set_map_pixel_size(Vector2(795, 555))
	S.encounter.end_combat()
	pc = S.characters.creature_for(cid)
	check(PV.start(PORT) == OK and pc != null, "the player view runs; Brak is on the map")
	for c in S.encounter.creatures.duplicate():
		if c != pc:
			S.encounter.remove_creature(c.id)
	pc.position = Vector2i(4, 4)
	goblin = CreatureState.from_dict(MonsterFields.creature_fields(db.monster("goblin-warrior"), "srd-5.2.1"))
	goblin.position = Vector2i(5, 4)
	goblin.hp = 40
	goblin.hp_max = 40
	S.encounter.add_creature(goblin)
	var far := CreatureState.from_dict(MonsterFields.creature_fields(db.monster("goblin-warrior"), "srd-5.2.1"))
	far.name = "Goblin Warrior 2"
	far.position = Vector2i(14, 4)
	S.encounter.add_creature(far)


func _link() -> String:
	return PV.join_link(str(PV.seats.seat_for_character(cid).get("id", "")), "http://127.0.0.1:%d/" % PV.get_port())


func _shot(name: String) -> void:
	var p := shots.path_join(name + ".png")
	var r: Dictionary = await b.command("shot", {"path": p})
	check(r.get("ok", false) and FileAccess.file_exists(p), "screenshot %s.png" % name)


func _click(selector: String, text: String = "") -> bool:
	return await b.eval(("(function(){var l=document.querySelectorAll(%s);for(var i=0;i<l.length;i++){if(%s===''||l[i].textContent.indexOf(%s)>=0){"
		+ "if(l[i].disabled)return false;l[i].click();return true;}}return false;})()") % [JSON.stringify(selector), JSON.stringify(text), JSON.stringify(text)]) == true


## The page coordinates of a creature's token center on the phone's canvas.
func _token_xy(id: String) -> Array:
	var v: Variant = await b.eval(("(function(){var b=__board,g=b.grid(),c=b.find(%s);if(!c)return null;var fp=Math.max(1,Math.round(c.footprint||1));"
		+ "var r=b.canvas.getBoundingClientRect();return [r.left+b.cam.x+(g.ox+(c.position[0]+fp/2)*g.cell)*b.cam.z,"
		+ "r.top+b.cam.y+(g.oy+(c.position[1]+fp/2)*g.cell)*b.cam.z];})()") % JSON.stringify(id))
	return v if v is Array else []


func _text(selector: String) -> String:
	return str(await b.eval("(function(){var e=document.querySelector(%s);return e?e.textContent:'';})()" % JSON.stringify(selector)))


func _test_attack() -> void:
	section("⚔ Attack on the phone (390x844)")
	var r: Dictionary = await b.command("open", {"url": _link(), "width": 390, "height": 844, "profile_dir": base.path_join("chrome")}, 40000)
	check(r.get("ok", false) and await b.wait("window.__app && __app.me && __board.mapLoaded", 15.0), "the phone joined")
	check(await b.wait("document.getElementById('sheet').textContent.indexOf('Attacks') >= 0", 5.0)
		and (await _text("#sheet")).contains("Longsword"), "the sheet's Attacks card lists the longsword")
	check(await b.wait("document.getElementById('turnbar').classList.contains('hidden')", 3.0), "no fight: no attack button")
	S.encounter.start_combat()
	for i in S.encounter.initiative.combatants.size():
		if S.encounter.initiative.get_active() == pc:
			break
		S.encounter.next_turn()
	check(await b.wait("document.getElementById('turnbar').textContent.indexOf('Attack') >= 0", 5.0), "a fight: ⚔ Attack in the turn bar")
	check(await _click("#turnbar button", "Attack") and await b.wait("!!__board.target && !document.getElementById('aimbar').classList.contains('hidden')", 3.0),
		"⚔ Attack asks for a tap on the target")
	check((await _text("#aimbar")).contains("Tap who you attack"), "the bar says so")
	check(await b.eval("(function(){var s=__board.target.status(__board.find(%s));return s.ok && s.label === '5 ft';})()"
		% JSON.stringify(goblin.id)) == true, "the goblin's ring: in reach, 5 ft")
	await _shot("phone_attack_target_390x844")
	var xy := await _token_xy(goblin.id)
	await b.command("drag", {"from": xy, "to": xy, "steps": 1, "touch": true})
	check(await b.wait("document.getElementById('rollsheet').dataset.kind === 'attack' && !__board.target", 3.0),
		"a tap on the goblin opens the attack sheet")
	var txt := await _text("#rollsheet")
	check(txt.contains("Longsword") and txt.contains("Longbow") and txt.contains("Unarmed Strike"), "attacks listed")
	check(txt.find(goblin.name) >= 0 and txt.find("5 ft") >= 0 and txt.contains("out of reach"), "targets with distance; the far one out of reach")
	check(await b.eval("Array.prototype.some.call(document.querySelectorAll('#rollsheet .spellrow.on'),function(x){return x.textContent.indexOf(%s)>=0;})" % JSON.stringify(goblin.name)) == true,
		"the nearest foe is picked")
	await _shot("phone_attack_sheet_390x844")
	var hp := goblin.hp
	check(await _click("#rollsheet button", "Attack!"), "⚔ Attack! sent")
	check(await b.wait("document.getElementById('toasts').textContent.indexOf('Longsword at') >= 0", 5.0), "the toast tells the result: %s" % await _text("#toasts"))
	check((await _text("#toasts")).contains("the DM confirms it") and goblin.hp == hp and PV.requests.waiting().size() == 1, "it waits for the DM")
	PV.requests.approve(str(PV.requests.waiting()[0]["id"]))
	check(await b.wait("/miss|hit/i.test(document.getElementById('toasts').textContent)", 5.0), "confirmed: the phone tells the result")
	await _shot("phone_attack_result_390x844")
	await _test_advantage()


## Advantage or Disadvantage is preselected from the conditions, with the reason; the player may still change it.
func _test_advantage() -> void:
	section("Advantage and Disadvantage preselected")
	S.encounter.set_condition(goblin.id, "Prone", true)
	await b.eval("App.closeSheet && App.closeSheet()")
	check(await _click("#turnbar button", "Attack"), "⚔ Attack again")
	var xy := await _token_xy(goblin.id)
	await b.command("drag", {"from": xy, "to": xy, "steps": 1, "touch": true})
	check(await b.wait("document.getElementById('rollsheet').dataset.kind === 'attack'", 3.0), "the attack sheet")
	check(await b.wait("(function(){var o=document.querySelector('#rollsheet .seg button.on');return !!o && o.dataset.v==='adv';})()", 3.0),
		"the goblin is Prone next to Brak: ▲ Advantage preselected")
	check((await _text("#rollsheet")).contains("is Prone"), "and the sheet says why")
	S.encounter.set_condition(goblin.id, "Prone", false)
	await b.eval("App.closeSheet && App.closeSheet()")
	S.encounter.set_condition(pc.id, "Poisoned", true)
	check(await b.wait("(App.character()||{}).conditions && App.character().conditions.indexOf('Poisoned')>=0", 5.0), "Brak is Poisoned on the phone")
	await b.eval("App.openRoll('Athletics', {kind: 'skill', key: 'athletics'}, 5, {})")
	check(await b.wait("(function(){var o=document.querySelector('#rollsheet .seg button.on');return !!o && o.dataset.v==='dis';})()", 3.0),
		"a Poisoned check: ▼ Disadvantage preselected")
	check((await _text("#rollsheet")).contains("you are Poisoned"), "with the reason")
	await _shot("phone_check_poisoned_390x844")
	check(await _click("#rollsheet .seg button", "Normal")
		and await b.eval("document.querySelector('#rollsheet .seg button.on').dataset.v") == "", "the player can still pick Normal")
	await b.eval("App.closeSheet && App.closeSheet()")
	await b.eval("App.openRoll('Dexterity save', {kind: 'save', key: 'DEX'}, 2, {})")
	check(await b.eval("document.querySelector('#rollsheet .seg button.on').dataset.v") == "", "a Poisoned DEX save: no Disadvantage")
	await b.eval("App.closeSheet && App.closeSheet()")
	S.encounter.set_condition(pc.id, "Poisoned", false)


## A long sheet scrolls inside the screen, and the table's updates do not take a swipe away.
func _test_scrolling() -> void:
	section("scrolling")
	var crowd: Array[CreatureState] = []
	for i in 14:
		var c := CreatureState.create("Rat %d" % i, 3)
		c.position = Vector2i(3 + i % 3, 6 + floori(i / 3.0))
		S.encounter.add_creature(c)
		crowd.append(c)
	await b.eval("App.closeSheet()")
	await b.wait("__board.snap.creatures.length > 14", 5.0)
	check(await _click("#turnbar button", "Attack") and await b.wait("!!__board.target", 3.0)
		and await _click("#aimbar button", "Pick from a list"), "a long list of targets")
	var panel := "document.querySelector('#rollsheet .panel')"
	check(await b.eval("(function(){var p=%s,r=p.getBoundingClientRect();return r.top>=0 && r.bottom<=innerHeight+1 && p.scrollHeight>p.clientHeight+50;})()" % panel) == true,
		"the sheet stays inside the screen, the rest scrolls")
	await b.command("drag", {"from": [195, 700], "to": [195, 250], "steps": 12, "touch": true})
	check(await b.wait(panel + ".scrollTop > 100", 3.0), "a finger scrolls it")
	check(await b.eval("(function(){var h=document.querySelector('#rollsheet h2').getBoundingClientRect(),p=%s.getBoundingClientRect();return Math.abs(h.top-p.top)<3;})()" % panel) == true,
		"the title with its ✕ stays in sight")
	await _shot("phone_attack_scrolled_390x844")
	var top := float(await b.eval(panel + ".scrollTop"))
	await b.eval("(function(){var l=document.querySelectorAll('#rollsheet .spellrow');l[l.length-1].click();})()")
	check(absf(float(await b.eval(panel + ".scrollTop")) - top) < 3.0, "picking a target keeps the place")
	await b.eval("App.closeSheet(); App.showTab('sheet')")
	await b.eval("window.__card=document.querySelector('#sheet .card'); window.__finger=function(n,t){document.body.dispatchEvent(new TouchEvent(n,{bubbles:true,touches:t?[new Touch({identifier:1,target:document.body})]:[]}));}; __finger('touchstart', true)")
	S.encounter.set_temp_hp(pc.id, 9)
	check(await b.wait("App.character().hp_temp === 9", 5.0) and await b.eval("document.contains(__card)") == true,
		"an update while a finger is down leaves the page alone")
	await b.eval("__finger('touchend', false)")
	check(await b.wait("!document.contains(__card)", 3.0), "and is drawn once it is lifted")
	for c in crowd:
		S.encounter.remove_creature(c.id)


func _test_console() -> void:
	section("the browser console")
	var errors := []
	for l in await b.logs():
		var s := str(l)
		if s.begins_with("exception") or s.begins_with("console.error") or s.contains("Content Security Policy") or s.contains("Refused to"):
			errors.append(s)
	check(errors.is_empty(), "no JavaScript errors and no CSP violations (%s)" % str(errors))
