extends "res://tests/lib/assertions.gd"

## Spells and level-ups on the phone in a real headless Chromium at 390x844 against the PlayerView server: the Spells tab
## (save DC and attack, slots, the prepared count, spells by level, the SRD attribution), a spell's text and slot, a
## cast waiting for the DM and the slot spent on approval, Hideous Laughter's target picked from a list (the save rolled
## at once and told on the phone), Fireball aimed with a finger and kept dashed for the caster
## until the DM accepts it, the range shown while aiming, a cone turned on the caster and rejected, the concentration
## banner ending a spell, prepared spells changed, and level-ups filled in step by step (a Wizard's spells; a Fighter's
## Ability Score Improvement and Weapon Mastery), sent and approved; a waiting cast counted in the slots, a Cleric's long
## prepared list keeping its place and a change waiting for the DM shown as such, toasts at the top over the level-up; no
## JavaScript error or CSP violation. Screenshots go to the sandbox, or to $DND_SHOTS.
## Skipped (with a note) without chromium or python websockets.
## Run: godot --headless --path . -s res://tests/net/test_phone_spells_e2e.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const Driver := preload("res://tests/net/browser_driver.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18975

var S: Node
var PV: Node
var base := ""
var shots := ""
var b: RefCounted
var cid := ""
var bren := ""
var tova := ""
var pc: CreatureState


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
		await _test_tab()
		await _test_template_rule()
		await _test_spell_and_cast()
		await _test_targets()
		await _test_aim()
		await _test_cone_and_range()
		await _test_concentration_and_prepared()
		await _test_level_up()
		await _test_level_up_feat()
		await _test_cleric_prepared()
		await _test_another_link()
		await _test_console()
	await b.stop()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	print("  screenshots in ", shots)
	finish()


func _setup() -> void:
	base = Fixture.build(self, "spells_e2e", false)
	var lib := base.path_join("map_library")
	shots = OS.get_environment("DND_SHOTS") if OS.get_environment("DND_SHOTS") != "" else base.path_join("shots")
	DirAccess.make_dir_recursive_absolute(shots)
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	var mira := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "player": "Ana", "sprite": "Elf_Cleric2.png",
		"species": "elf", "lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1},
		"class": "wizard", "subclass": "evoker", "level": 5,
		"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, RulesDB.load_ruleset("srd-5.2.1"))
	mira["spells"] = {"wizard": {"cantrips": ["fire-bolt", "light", "mage-hand"], "spellbook": ["magic-missile", "shield",
		"burning-hands", "web", "fireball", "detect-magic", "sleep", "misty-step"],
		"prepared": ["magic-missile", "shield", "burning-hands", "web", "fireball"]}}
	mira["state"]["updated"] = CharacterStore.now_iso()
	cid = str(CharacterStore.create(mira).get("id", ""))
	var fighter := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Bren", "player": "Cas", "sprite": "Aasimar_Cleric.png",
		"species": "human", "background": "soldier", "class": "fighter", "subclass": "champion", "level": 3,
		"scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, RulesDB.load_ruleset("srd-5.2.1"))
	fighter["advancement"] = {"mode": "milestone", "milestone_level": 4}
	fighter["state"]["updated"] = CharacterStore.now_iso()
	bren = str(CharacterStore.create(fighter).get("id", ""))
	var cleric := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Tova", "player": "Bo", "sprite": "", "species": "human",
		"background": "acolyte", "class": "cleric", "subclass": "life-domain", "level": 5,
		"scores": {"STR": 10, "DEX": 12, "CON": 14, "INT": 10, "WIS": 15, "CHA": 13}}, RulesDB.load_ruleset("srd-5.2.1"))
	cleric["spells"] = {"cleric": {"cantrips": ["sacred-flame", "guidance", "light"], "prepared": ["spirit-guardians", "guiding-bolt", "healing-word"]}}
	cleric["state"]["updated"] = CharacterStore.now_iso()
	tova = str(CharacterStore.create(cleric).get("id", ""))
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.resolve_character_edits(false)
	S.set_map_pixel_size(Vector2(795, 555))
	S.encounter.end_combat()
	for e in S.encounter.effects.duplicate():
		S.encounter.remove_effect(e.id)
	pc = S.characters.creature_for(cid)
	check(PV.start(PORT) == OK and pc != null, "the player view runs; Mira the Wizard is on the map")
	PV.seats.ensure(tova, "Tova", "")


func _seat() -> String:
	return str(PV.seats.seat_for_character(cid).get("id", ""))


func _token_of(character_id: String) -> String:
	return str(PV.seats.get_seat(str(PV.seats.seat_for_character(character_id).get("id", ""))).get("token", ""))


func _link() -> String:
	return PV.join_link(_seat(), "http://127.0.0.1:%d/" % PV.get_port())


func _shot(name: String) -> void:
	var p := shots.path_join(name + ".png")
	var r: Dictionary = await b.command("shot", {"path": p})
	check(r.get("ok", false) and FileAccess.file_exists(p), "screenshot %s.png" % name)


func _js(expr: String) -> Variant:
	return await b.eval(expr)


func _click(selector: String, text: String = "") -> bool:
	return await b.eval(("(function(){var l=document.querySelectorAll(%s);for(var i=0;i<l.length;i++){if(%s===''||l[i].textContent.indexOf(%s)>=0){"
		+ "if(l[i].disabled)return false;l[i].click();return true;}}return false;})()") % [JSON.stringify(selector), JSON.stringify(text), JSON.stringify(text)]) == true


func _text(selector: String) -> String:
	return str(await b.eval("(function(){var e=document.querySelector(%s);return e?e.textContent:'';})()" % JSON.stringify(selector)))


func _toast_has(text: String, timeout: float = 5.0) -> bool:
	return await b.wait("document.getElementById('toasts').textContent.indexOf(%s) >= 0" % JSON.stringify(text), timeout)


func _sheet_open(kind: String = "") -> bool:
	return await b.wait("!document.getElementById('rollsheet').classList.contains('hidden')" + (" && document.getElementById('rollsheet').dataset.kind === %s" % JSON.stringify(kind) if kind != "" else ""), 3.0)


func _used(level: int) -> int:
	return int(CharacterEdits.nine(S.characters.live_record(cid).get("state", {}).get("slots_used"))[level - 1])


## Screen coordinates (CSS px) of a point in cells on the phone's board.
func _screen(cells: Vector2) -> Array:
	var at: Variant = await _js(("(function(){var b=__board,g=b.grid(),r=b.canvas.getBoundingClientRect();"
		+ "return [r.left+b.cam.x+(g.ox+%f*g.cell)*b.cam.z, r.top+b.cam.y+(g.oy+%f*g.cell)*b.cam.z];})()") % [cells.x, cells.y])
	return at if at is Array else [0, 0]


func _wait_frames_until(cond: Callable, ms: int = 5000) -> bool:
	var t0 := Time.get_ticks_msec()
	while not cond.call() and Time.get_ticks_msec() - t0 < ms:
		await process_frame
	return cond.call()


func _test_tab() -> void:
	section("the Spells tab (390x844)")
	var r: Dictionary = await b.command("open", {"url": _link(), "width": 390, "height": 844, "profile_dir": base.path_join("chrome")}, 40000)
	check(r.get("ok", false) and await b.wait("window.__app && __app.me && __board.mapLoaded", 15.0), "the phone joined")
	check(await b.wait("!document.getElementById('tab-spells').classList.contains('hidden')", 5.0), "a caster gets the ✨ Spells tab")
	check(await _click("#tabs button[data-tab=spells]") and await b.wait("document.getElementById('pane-spells').classList.contains('active')", 3.0),
		"it opens")
	check(await b.wait("__spells.catalog !== null && document.querySelectorAll('#spells .spellrow').length === 11", 10.0),
		"the catalog loads; eleven spells listed")
	var txt := await _text("#spells")
	check(txt.contains("Save DC 14") and txt.contains("+6") and txt.contains("1st level") and txt.contains("4 of 4 slots left")
		and txt.contains("Wizard: 5 of 9 prepared"), "DC 14, attack +6, slots, the prepared count")
	check(txt.contains("Creative Commons Attribution 4.0") and txt.contains("reformatted into JSON"), "the SRD attribution under the spells")
	check(await b.eval("Array.prototype.some.call(document.querySelectorAll('#spells .spellrow.dim'),function(x){return x.textContent.indexOf('Sleep')>=0;})") == true,
		"a spellbook spell that is not prepared is dimmed")
	await _shot("phone_spells_tab_390x844")
	await _click("#tabs button[data-tab=sheet]")
	check(await b.wait("!!document.getElementById('to-spells')", 3.0) and await _click("#to-spells")
		and await b.wait("__app.tab === 'spells'", 3.0), "the Character tab sends to the Spells tab")


## The phone's template rule (aim.js Board.contains) and snapping match the table's (MapEffect) square for square.
func _test_template_rule() -> void:
	section("the phone's template rule is the table's")
	var shapes: Array = [
		{"shape": "circle", "center": [14, 6], "radius": 4, "width": 1, "rotation": 0, "footprint": 1},
		{"shape": "cube", "center": [9.5, 1.5], "radius": 3, "width": 1, "rotation": 0, "footprint": 1},
		{"shape": "cube", "center": [9, 3], "radius": 4, "width": 1, "rotation": 0, "footprint": 1},
		{"shape": "cone", "center": [7.5, 0.5], "radius": 3, "width": 1, "rotation": 90, "footprint": 1},
		{"shape": "cone", "center": [10, 7], "radius": 6, "width": 1, "rotation": 37, "footprint": 1},
		{"shape": "line", "center": [5, 5], "radius": 8, "width": 2, "rotation": 30, "footprint": 1},
		{"shape": "line", "center": [3.5, 9.5], "radius": 12, "width": 1, "rotation": 0, "footprint": 1},
		{"shape": "emanation", "center": [6, 6], "radius": 3, "width": 1, "rotation": 0, "footprint": 2},
	]
	var phone: Variant = await _js(("(function(){var l=%s;return l.map(function(a){var out=[];for(var y=0;y<14;y++)for(var x=0;x<20;x++)"
		+ "if(Board.contains(a,x+0.5,y+0.5))out.push(x+','+y);return out.join(' ');});})()") % JSON.stringify(shapes))
	for i in shapes.size():
		var e := PlayerSpells.effect_of(shapes[i], "x")
		var cells := PackedStringArray()
		for cell in e.affected_cells(20, 14):
			cells.append("%d,%d" % [cell.x, cell.y])
		check(phone is Array and str(phone[i]) == " ".join(cells), "%s: the same %d squares" % [shapes[i]["shape"], cells.size()])
	var snaps: Variant = await _js("[Board.snap('circle',4,13.6,6.2),Board.snap('cube',3,9.0,1.0),Board.snap('cube',4,9.4,3.3),Board.snap('cone',3,2.2,2.7)]")
	check(snaps is Array and snaps[0] == [14.0, 6.0] and snaps[1] == [9.5, 1.5] and snaps[2] == [9.0, 3.0] and snaps[3] == [2.0, 3.0],
		"...and it snaps like MapEffect.snapped_center: %s" % str(snaps))


func _test_spell_and_cast() -> void:
	section("a spell's text and a cast the DM accepts")
	check(await _click("#spells .spellrow", "Fireball") and await _sheet_open("spell"), "Fireball opens")
	var t := await _text("#rollsheet")
	check(t.contains("bright streak") and t.contains("DEX save, half on a success") and t.contains("20-ft sphere")
		and t.contains("3rd-level evocation · Action · 150 feet") and t.contains("Cast with3rd (2 left)") and t.contains("Aim on the map"),
		"its text, save, area, the slot to cast it with: %s" % t.left(300))
	await _shot("phone_spell_text_390x844")
	await b.eval("document.querySelector('#rollsheet .close').click(); true")
	check(await _click("#spells .spellrow", "Magic Missile") and await _sheet_open("spell"), "Magic Missile opens")
	check(await _click("#rollsheet button.primary", "Cast Magic Missile"), "✨ Cast")
	check(await b.wait("Array.prototype.some.call(document.querySelectorAll('#spells .waitchip'),function(x){return x.textContent.indexOf('Magic Missile')>=0;})", 5.0)
		and _used(1) == 0, "it waits for the DM: nothing spent yet")
	check(await _wait_frames_until(func() -> bool: return PV.requests.waiting().size() == 1), "the DM has it")
	PV.requests.approve(str(PV.requests.waiting()[0]["id"]))
	check(_used(1) == 1 and await _toast_has("The DM approved: casts Magic Missile (1st level)."), "approved: the slot is spent, the phone told")
	check(await b.wait("document.getElementById('spells').textContent.indexOf('3 of 4 slots left') >= 0 && !document.querySelector('#spells .waitchip')", 5.0),
		"the tab shows the slot gone")


func _test_targets() -> void:
	section("a spell aimed at a creature: the target picked on the phone")
	var cu: CreatureState = S.encounter.creatures.filter(func(x: CreatureState) -> bool: return x.name == "Cultist")[0]
	var was := cu.position
	var learn := func(on: bool) -> void:
		S.characters.edit(cid, func(x: Dictionary) -> Dictionary:
			for k: String in ["spellbook", "prepared"]:
				var l: Array = x["spells"]["wizard"][k]
				if on:
					l.append("hideous-laughter")
				else:
					l.erase("hideous-laughter")
			return x)
	learn.call(true)
	check(await b.wait("Array.prototype.some.call(document.querySelectorAll('#spells .spellrow'),function(x){return x.textContent.indexOf('Hideous Laughter')>=0;})", 9.0),
		"Mira prepares Hideous Laughter")
	S.encounter.move_creature(cu.id, pc.position + Vector2i(2, 0))
	check(await b.wait("(__app.state.creatures||[]).some(function(c){return c.name==='Cultist'&&c.position[0]===%d;})" % (pc.position.x + 2), 5.0),
		"the Cultist stands 10 ft from Mira")
	check(await _click("#spells .spellrow", "Hideous Laughter") and await _sheet_open("spell"), "Hideous Laughter opens")
	var t := await _text("#rollsheet")
	check(t.contains("Who must save — 30 ft") and t.contains("Cultist") and t.contains("10 ft")
		and await _js("document.querySelector('#rollsheet button.primary.wide').disabled") == true,
		"its targets, nearest first; Cast waits for a pick")
	check(await _click("#rollsheet [data-target]", "Cultist") and await b.wait(
		"!document.querySelector('#rollsheet button.primary.wide').disabled && document.querySelector('#rollsheet [data-target].on').textContent.indexOf('Cultist')>=0", 3.0),
		"the Cultist picked: Cast is enabled")
	await _shot("phone_spell_target_390x844")
	check(await _click("#rollsheet button.primary.wide", "Cast Hideous Laughter"), "✨ Cast")
	check(await _toast_has("Sent to the DM: Hideous Laughter: Cultist") and await _toast_has("Wisdom save"),
		"the phone hears the save at once")
	check(await _wait_frames_until(func() -> bool: return PV.requests.waiting().size() == 1)
		and str(PV.requests.waiting()[0]["text"]).contains("Cultist") and str(PV.requests.waiting()[0]["text"]).contains("DC 14"),
		"the DM has it with the save: %s" % (PV.requests.waiting()[0]["text"] if not PV.requests.waiting().is_empty() else ""))
	PV.requests.deny(str(PV.requests.waiting()[0]["id"]))
	S.encounter.move_creature(cu.id, was)
	learn.call(false)
	check(await b.wait("!document.querySelector('#spells .waitchip') && !Array.prototype.some.call(document.querySelectorAll('#spells .spellrow'),"
		+ "function(x){return x.textContent.indexOf('Hideous Laughter')>=0;})", 9.0), "declined; Hideous Laughter unprepared again")


func _test_aim() -> void:
	section("Fireball aimed with a finger; the DM accepts it")
	await b.eval("document.getElementById('toasts').textContent=''; true")
	await _click("#spells .spellrow", "Fireball")
	await _sheet_open("spell")
	check(await _click("#rollsheet button.primary", "Aim on the map") and await b.wait("__app.tab === 'map' && !!__board.aim && !document.getElementById('aimbar').classList.contains('hidden')", 5.0),
		"Aim: the map with the template and the bar")
	await b.eval("__board.centerOnCell([12, 5]); true")
	var start: Variant = await _js("__board.aim.center")
	var from := await _screen(Vector2(float(start[0]), float(start[1])))
	var to := await _screen(Vector2(14, 6))
	await b.command("drag", {"from": from, "to": to, "steps": 10, "touch": true})
	var c: Variant = await _js("__board.aim.center")
	check(c is Array and c == [14.0, 6.0], "a finger drags it onto the Beholder, snapped to the grid: %s" % str(c))
	var bar := await _text("#aimbar")
	check(bar.contains("creature") and bar.contains("ft away") and await b.eval("document.querySelector('#aimbar button.primary').disabled") == false,
		"the bar counts the creatures inside and the distance: %s" % bar)
	var sides: Variant = await _js("(function(){var s=__board.snap.creatures,n=s.length;s.push({id:'ally_x',name:'Teo',is_player:false,"
		+ "ally:true,position:[14,6],footprint:1,conditions:[],summoned_by:''});__board.onAim(__board.aim);"
		+ "var t=document.getElementById('aimbar').textContent;s.length=n;__board.onAim(__board.aim);"
		+ "return [t, Board.friendly({ally:true}), Board.friendly({is_player:true}), Board.friendly({summoned_by:'x'}),"
		+ "Board.friendly({is_player:false,summoned_by:''})];})()")
	check(sides is Array and str(sides[0]).contains("on your side") and sides.slice(1) == [true, true, true, false],
		"an ally in the area is counted on the player's side, never as a foe: %s" % str(sides[0] if sides is Array else sides))
	await _shot("phone_aiming_390x844")
	check(await _click("#aimbar button.primary", "Send to the DM"), "Send to the DM")
	check(await b.wait("!__board.aim && __board.ghosts.length === 1 && document.getElementById('aimbar').classList.contains('hidden')", 5.0),
		"sent: the template stays dashed on the caster's map while it waits")
	check(await _wait_frames_until(func() -> bool: return PV.requests.ghosts().size() == 1), "the DM's tables get the ghost")
	var g: Dictionary = PV.requests.ghosts()[0]
	check((g["effect"] as MapEffect).get_center() == Vector2(14, 6) and g["label"] == "Mira – Fireball (3rd)", "...where the phone put it")
	await _shot("phone_aim_waiting_390x844")
	await _click("#tabs button[data-tab=spells]")
	check(await b.wait("document.getElementById('spells').textContent.indexOf('1 of 2 slots left · 1 waiting') >= 0"
		+ " && document.querySelectorAll('#spells .pip.wait').length === 1", 5.0), "the Spells tab counts the waiting Fireball: a dashed 3rd-level pip, 1 of 2 left")
	await b.eval("(function(){var e=document.querySelector('#spells .pip.wait');if(e)e.scrollIntoView({block:'center'});return true;})()")
	await _shot("phone_spells_waiting_390x844")
	await _click("#spells .spellrow", "Magic Missile")
	await _sheet_open("spell")
	check(str(await _text("#rollsheet")).contains("3rd (1 left · 1 waiting)"), "...and Cast with says so: %s" % (await _text("#rollsheet")).right(160))
	await _shot("phone_cast_with_waiting_390x844")
	await b.eval("document.querySelector('#rollsheet .close').click(); true")
	await _click("#tabs button[data-tab=map]")
	PV.requests.approve(str(g["pid"]))
	check(await b.wait("__board.ghosts.length === 0 && (__app.state.effects || []).some(function(e){return e.name === 'Fireball';})", 5.0),
		"accepted: the real Fireball on everyone's map, no ghost")
	check(_used(3) == 1, "a 3rd-level slot spent")
	for e in S.encounter.effects.duplicate():
		S.encounter.remove_effect(e.id)


func _test_cone_and_range() -> void:
	section("the range while aiming; a cone turned on the caster, rejected")
	await _click("#tabs button[data-tab=spells]")
	await _click("#spells .spellrow", "Web")
	await _sheet_open("spell")
	await _click("#rollsheet button.primary", "Aim on the map")
	await b.wait("!!__board.aim", 3.0)
	await b.eval("__board.centerOnCell([17, 9]); true")
	var far := await _screen(Vector2(19, 9))
	await b.command("tap", {"at": far, "touch": true})
	check(await b.wait("document.getElementById('aimbar').textContent.indexOf('Out of range: 75 ft; the range is 60 ft.') >= 0", 3.0)
		and await b.eval("document.querySelector('#aimbar button.primary').disabled") == true, "a tap far away: out of range, Send is off")
	await _shot("phone_aim_out_of_range_390x844")
	await _click("#aimbar button", "Cancel")
	check(await b.wait("!__board.aim && document.getElementById('aimbar').classList.contains('hidden')", 3.0), "Cancel")
	await _click("#tabs button[data-tab=spells]")
	await _click("#spells .spellrow", "Burning Hands")
	await _sheet_open("spell")
	await _click("#rollsheet button.primary", "Aim on the map")
	check(await b.wait("__board.aim && __board.aim.turns === true", 3.0) and str(await _text("#aimbar")).contains("turn it"), "a cone from the caster turns")
	await b.eval("__board.centerOnCell([7.5, 3]); true")
	await b.command("tap", {"at": await _screen(Vector2(7.5, 4)), "touch": true})
	check(await _js("__board.aim.rotation") == 90.0, "tapped below Mira: it points south")
	await _click("#aimbar button.primary", "Send to the DM")
	check(await _wait_frames_until(func() -> bool: return PV.requests.ghosts().size() == 1), "the DM has it")
	PV.requests.deny(str(PV.requests.ghosts()[0]["pid"]))
	check(await _toast_has("The DM declined: casts Burning Hands (1st level).") and await b.wait("__board.ghosts.length === 0", 3.0) and _used(1) == 1,
		"rejected: the phone is told, the ghost goes, nothing spent")


func _test_concentration_and_prepared() -> void:
	section("the concentration banner, prepared spells")
	S.spells.cast({"character_id": cid, "spell": "web", "option": {"kind": "slot", "level": 2}})
	await _click("#tabs button[data-tab=spells]")
	check(await b.wait("!!document.querySelector('#spells .concbar') && document.querySelector('#spells .concbar').textContent.indexOf('Concentrating on Web') >= 0", 5.0),
		"concentrating on Web: the banner")
	await _shot("phone_spells_concentration_390x844")
	check(await _click("#spells .concbar button", "End"), "End")
	check(await _wait_frames_until(func() -> bool: return not pc.has_condition("Concentrating")) and await b.wait("!document.querySelector('#spells .concbar')", 5.0),
		"the concentration ends on the table and the banner goes")
	check(await _click("#spells .prepcard button", "Change") and await _sheet_open("prepared"), "📖 Change opens the prepared spells")
	check(await b.eval("document.querySelectorAll('#rollsheet .prepbtn').length") == 8.0 and await b.eval("document.querySelectorAll('#rollsheet .prepbtn.on').length") == 5.0,
		"the spellbook's eight, five prepared")
	await _click("#rollsheet .prepbtn", "Sleep")
	check(await _wait_frames_until(func() -> bool: return (S.characters.live_record(cid)["spells"]["wizard"]["prepared"] as Array).has("sleep"))
		and await b.wait("document.querySelectorAll('#rollsheet .prepbtn.on').length === 6 && document.getElementById('prep-count').textContent.indexOf('6 of 9') === 0", 5.0),
		"Sleep prepared; the list follows")
	await _shot("phone_prepared_390x844")
	await b.eval("document.querySelector('#rollsheet .close').click(); true")


func _test_level_up() -> void:
	section("a level-up step by step, sent and approved")
	S.characters.edit(cid, func(r: Dictionary) -> Dictionary: return Advancement.grant_milestone(r, CharacterModel.new(r, RulesDB.load_ruleset("srd-5.2.1"))))
	await _click("#tabs button[data-tab=sheet]")
	check(await b.wait("!!document.getElementById('levelup-open')", 5.0) and str(await _text("#levelup-open")).contains("Level up to 6"),
		"a milestone: ▲ Level up to 6…")
	await _click("#levelup-open")
	check(await b.wait("!document.getElementById('levelup').classList.contains('hidden') && __levelup.plan && document.querySelectorAll('#levelup .optrow.on').length === 1", 8.0),
		"the class step: Wizard picked")
	await b.eval("App.toast('A toast over the level-up'); true")
	var at: Variant = await _js("(function(){var b=document.getElementById('toasts').getBoundingClientRect(),t=document.querySelector('#toasts .toast:last-child').getBoundingClientRect();"
		+ "var n=document.querySelector('#levelup .lvnav').getBoundingClientRect();return [b.top,t.bottom,n.top];})()")
	check(at is Array and float(at[0]) < 30.0 and float(at[1]) < float(at[2]) - 400.0, "toasts show at the top over the level-up, not over its choices (%s)" % str(at))
	await _shot("phone_levelup_toast_390x844")
	await b.eval("document.getElementById('toasts').textContent=''; true")
	check(str(await _text("#levelup")).contains("Mira · level 5 → 6 (Wizard 6)"), "Mira, level 5 → 6")
	await _shot("phone_levelup_class_390x844")
	await _click("#levelup-next")
	check(await b.wait("__levelup.step === 'hp' && !!document.getElementById('levelup-hp-roll')", 3.0), "hit points: fixed or rolled")
	await _click("#levelup-hp-roll")
	check(await b.wait("__levelup.plan.hp.rolled >= 1 && document.getElementById('levelup').textContent.indexOf('The table rolled') >= 0", 5.0),
		"the table rolls the die once")
	var die := int(await _js("__levelup.plan.hp.rolled"))
	await _shot("phone_levelup_hp_390x844")
	await _click("#levelup-next")
	check(await b.wait("__levelup.step === 'features' && document.getElementById('levelup').textContent.indexOf('Sculpt Spells') >= 0", 3.0), "the features")
	await _click("#levelup-next")
	check(await b.wait("__levelup.step === 'spells' && document.querySelectorAll('#levelup .choice[data-key=spellbook] .spellpick').length > 10", 3.0),
		"spells: the spellbook's new spells")
	await _click("#levelup .choice[data-key=spellbook] .spellpick", "Haste")
	await _click("#levelup .choice[data-key=spellbook] .spellpick", "Fly")
	check(await b.wait("document.querySelectorAll('#levelup .choice[data-key=spellbook] .spellpick.on').length === 2"
		+ " && document.querySelector('#levelup .choice[data-key=spellbook] .chosen').textContent === 'Chosen: Haste, Fly'", 3.0), "Haste and Fly picked")
	check(await b.eval("Array.prototype.some.call(document.querySelectorAll('#levelup .choice[data-key=prepared] .spellpick'),function(x){return x.dataset.id==='haste';})") == true,
		"...and Haste may be prepared at once (from the new spellbook)")
	await _shot("phone_levelup_spells_390x844")
	await _click("#levelup-next")
	check(await b.wait("__levelup.step === 'review' && __levelup.plan.review && document.querySelectorAll('#levelup .lvrow').length > 5", 5.0), "the review")
	var rv := await _text("#levelup")
	check(rv.contains("6 (Wizard 6)") and rv.contains("Spellbook Haste, Fly") and not rv.contains("Prepared Magic Missile"),
		"level 6, the new spells (the prepared list left as it was is no choice)")
	await _shot("phone_levelup_review_390x844")
	await _click("#levelup-send")
	check(await b.wait("document.getElementById('levelup').classList.contains('hidden') && document.getElementById('sheet').textContent.indexOf('Level 6 — waiting for the DM') >= 0", 5.0),
		"sent: the Character tab shows it waiting")
	check(await _wait_frames_until(func() -> bool: return PV.requests.waiting().size() == 1), "the DM has it")
	var hp0 := CharacterModel.new(S.characters.live_record(cid), RulesDB.load_ruleset("srd-5.2.1")).hp_max()
	PV.requests.approve(str(PV.requests.waiting()[0]["id"]))
	var m := CharacterModel.new(S.characters.live_record(cid), RulesDB.load_ruleset("srd-5.2.1"))
	check(m.total_level() == 6 and m.hp_max() == hp0 + maxi(1, die + 2), "approved: level 6 with the rolled hit points")
	check(await b.wait("document.getElementById('sheet').textContent.indexOf('Level 6 — waiting') < 0 && __app.me.character.sheet.level === 6", 5.0)
		and await _toast_has("The DM approved"), "the phone shows level 6")


func _test_level_up_feat() -> void:
	section("a Fighter's level 4: the Ability Score Improvement and Weapon Mastery")
	var token := _token_of(bren)
	check(str(await _text("#toasts")).contains("Wizard 6"), "Mira's approval shows as a toast")
	await b.eval("location.hash = '#k=%s'; true" % token)
	check(await b.wait("document.getElementById('toasts').textContent.indexOf('Wizard 6') < 0", 1.0), "...and goes with her link")
	check(await b.wait("__app.me && __app.me.character.name === 'Bren' && !!document.getElementById('levelup-open')", 10.0),
		"another link in the tab: Bren, with a level to take")
	check(await b.eval("document.getElementById('tab-spells').classList.contains('hidden')") == true, "no Spells tab for a Fighter")
	await _click("#levelup-open")
	check(await b.wait("__levelup.plan && __levelup.plan['class'] === 'fighter'", 8.0), "Fighter 3 → 4")
	await _click("#levelup-next")
	await b.wait("__levelup.step === 'hp'", 3.0)
	await _click("#levelup-next")
	check(await b.wait("__levelup.step === 'features' && !!document.querySelector('#levelup .choice[data-key=feat]')", 3.0), "the feat choice")
	await _click("#levelup .choice[data-key=feat] .optrow", "Ability Score Improvement")
	check(await b.wait("document.querySelectorAll('#levelup .choice[data-key=feat] .abbtn').length === 6", 3.0), "the ASI: six scores")
	await _click("#levelup .choice[data-key=feat] .abbtn", "STR")
	check(await b.wait("__levelup.picks.asi && __levelup.picks.asi.STR === 2", 3.0) and str(await _text("#levelup .choice[data-key=feat]")).contains("15 → 17"),
		"+2 Strength: 15 → 17")
	await _click("#levelup .choice[data-key=weapon_mastery] .optrow", "Longsword")
	check(await b.wait("(__levelup.picks.weapon_mastery || []).indexOf('longsword') >= 0", 3.0), "a weapon mastery picked")
	await _shot("phone_levelup_feat_390x844")
	await _click("#levelup-next")
	check(await b.wait("__levelup.step === 'review' && __levelup.plan.review", 5.0) and str(await _text("#levelup")).contains("ASI STR +2"),
		"the review lists the increase")
	await _click("#levelup-send")
	check(await _wait_frames_until(func() -> bool: return PV.requests.waiting().size() == 1), "the DM has it")
	PV.requests.approve(str(PV.requests.waiting()[0]["id"]))
	var m := CharacterModel.new(S.characters.live_record(bren), RulesDB.load_ruleset("srd-5.2.1"))
	check(m.total_level() == 4 and m.ability_score("STR") == 17, "approved: Bren is level 4 with 17 Strength")


func _test_cleric_prepared() -> void:
	section("a Cleric's long prepared list keeps its place; a change waiting for the DM shows as such")
	var seat := str(PV.seats.seat_for_character(tova).get("id", ""))
	await b.eval("location.hash = '#k=%s'; true" % _token_of(tova))
	check(await b.wait("__app.me && __app.me.character.name === 'Tova' && !document.getElementById('tab-spells').classList.contains('hidden')", 10.0),
		"Tova's link (away from the map)")
	await _click("#tabs button[data-tab=spells]")
	await b.wait("__spells.catalog !== null && !!document.querySelector('#spells .prepcard button')", 10.0)
	check(await _click("#spells .prepcard button", "Change") and await _sheet_open("prepared")
		and await b.wait("document.querySelectorAll('#rollsheet .prepbtn').length > 20", 5.0), "📖 Change: the Cleric's long list")
	var before: Variant = await _js("(function(){var s=document.querySelector('#rollsheet .preplist');s.scrollTop=s.scrollHeight;return s.scrollTop;})()")
	var sp: Variant = await _js("(function(){var l=document.querySelectorAll('#rollsheet .prepbtn:not(.on)');var e=l[l.length-1];e.click();return e.dataset.spell;})()")
	check(await b.wait("document.querySelectorAll('#rollsheet .prepbtn.on').length === 4", 5.0), "a spell at the bottom of the list prepared: %s" % str(sp))
	var after: Variant = await _js("document.querySelector('#rollsheet .preplist').scrollTop")
	check(before != null and after != null and float(before) > 100.0 and absf(float(after) - float(before)) < 2.0,
		"...and the list stays where it was (%s → %s)" % [str(before), str(after)])
	PV.requests.set_seat_policy(seat, "prepared", "approve")
	check(await b.wait("document.getElementById('prep-count').textContent.indexOf('confirms') >= 0", 5.0), "\"Ask me first\"")
	var sp2: Variant = await _js("(function(){var e=document.querySelector('#rollsheet .prepbtn:not(.on)');e.click();return e.dataset.spell;})()")
	var sel := JSON.stringify("#rollsheet .prepbtn[data-spell=\"%s\"]" % str(sp2))
	check(await b.wait("(function(){var e=document.querySelector(%s);return !!e && e.disabled && e.textContent.indexOf('⏳') === 0;})()" % sel, 5.0)
		and str(await _text("#prep-count")).contains("1 waiting"), "the change waits for the DM: ⏳, not tappable, counted")
	await b.eval("(function(){var e=document.querySelector(%s);if(e)e.scrollIntoView({block:'center'});return true;})()" % sel)
	await _shot("phone_prepared_waiting_390x844")
	await b.eval("(function(){var e=document.querySelector(%s);if(e)e.click();return true;})()" % sel)
	await _wait_frames_until(func() -> bool: return false, 300)
	check(PV.requests.waiting().size() == 1, "a second tap queues nothing")
	if not PV.requests.waiting().is_empty():
		PV.requests.deny(str(PV.requests.waiting()[0]["id"]))
	check(await b.wait("(function(){var e=document.querySelector(%s);return !!e && !e.disabled && e.textContent.indexOf('⏳') < 0;})()" % sel, 5.0),
		"declined: the spell is back to normal")
	PV.requests.set_seat_policy(seat, "prepared", "")
	await b.eval("document.querySelector('#rollsheet .close').click(); true")


func _test_another_link() -> void:
	section("another link in the tab while aiming")
	await b.eval("location.hash = '#k=%s'; true" % _token_of(cid))
	check(await b.wait("__app.me && __app.me.character.name === 'Mira' && !document.getElementById('tab-spells').classList.contains('hidden')", 10.0),
		"Mira's link again")
	await _click("#tabs button[data-tab=spells]")
	await _click("#spells .spellrow", "Fireball")
	await _sheet_open("spell")
	check(await _click("#rollsheet button.primary", "Aim on the map") and await b.wait("!!__board.aim", 5.0), "she aims a Fireball")
	await b.eval("location.hash = '#k=%s'; true" % _token_of(bren))
	check(await b.wait("__app.me && __app.me.character.name === 'Bren'", 10.0) and await b.wait("!__board.aim && !__spells.aim"
		+ " && document.getElementById('aimbar').classList.contains('hidden') && !document.body.classList.contains('aim-on')", 3.0),
		"Bren's link ends it: no template, no bar")


func _test_console() -> void:
	section("the browser console")
	var errors := []
	for l in await b.logs():
		var s := str(l)
		if s.begins_with("exception") or s.begins_with("console.error") or s.contains("Content Security Policy") or s.contains("Refused to"):
			errors.append(s)
	check(errors.is_empty(), "no JavaScript errors and no CSP violations (%s)" % str(errors))
