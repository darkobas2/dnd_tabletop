extends "res://tests/lib/assertions.gd"

## The phone app in a real headless Chromium at 390x844 (and the TV view at 1280x720), against the PlayerView server:
## pairing by the join link, the character's own sheet, rolls (digital, for the DM only, a real d20 typed in; typing
## survives the table's rolls), dragging the own token with a finger, another character's token refused, turns (the
## toasts clear the initiative strip), reconnecting after a dropped socket, a phone that slept and a server restart,
## kick and re-pair, another link in the same tab, the TV view (undistorted, a long fight's list on screen), a video map
## opening on the own token; no JavaScript error or CSP violation. Screenshots go to the sandbox, or to $DND_SHOTS.
## Skipped (with a note) without chromium or python websockets.
## Run: godot --headless --path . -s res://tests/net/test_phone_e2e.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const Driver := preload("res://tests/net/browser_driver.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const SWAMP_MP4 := "map_library/Swamp/veo3_test1_fhd.mp4"
const PORT := 18920

var S: Node
var PV: Node
var base := ""
var shots := ""
var b: RefCounted
var seat_a := ""
var seat_b := ""
var pc_a: CreatureState
var pc_b: CreatureState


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
		await _test_pair_and_map()
		await _test_sheet_and_check_roll()
		await _test_buffs()
		await _test_dice_tab()
		await _test_drag()
		await _test_refused_move()
		await _test_turns()
		await _test_reconnect()
		await _test_names_are_text()
		await _test_kick_and_repair()
		await _test_other_link()
		await _test_tv()
		await _test_video_map()
		await _test_console()
	await b.stop()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	print("  screenshots in ", shots)
	finish()


func _setup() -> void:
	base = Fixture.build(self, "phone", false)
	var lib := base.path_join("map_library")
	shots = OS.get_environment("DND_SHOTS") if OS.get_environment("DND_SHOTS") != "" else base.path_join("shots")
	DirAccess.make_dir_recursive_absolute(shots)
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	S.encounter.end_combat()
	check(PV.start(PORT) == OK, "the player view runs")
	var rows: Array[Dictionary] = []
	for r: Dictionary in PV.get_seat_rows():
		if not r.get("missing", false):
			rows.append(r)
	seat_a = str(rows[0]["id"])
	seat_b = str(rows[1]["id"])
	pc_a = S.characters.creature_for(str(rows[0]["character_id"]))
	pc_b = S.characters.creature_for(str(rows[1]["character_id"]))
	S.encounter.update_creature(pc_a.id, {"name": "Mira"})


func _link(seat_id: String) -> String:
	return PV.join_link(seat_id, "http://127.0.0.1:%d/" % PV.get_port())


func _shot(name: String) -> void:
	var p := shots.path_join(name + ".png")
	var r: Dictionary = await b.command("shot", {"path": p})
	check(r.get("ok", false) and FileAccess.file_exists(p), "screenshot %s.png" % name)


func _text(selector: String) -> String:
	return str(await b.eval("(function(){var e=document.querySelector(%s);return e?e.textContent:'';})()" % JSON.stringify(selector)))


func _click(selector: String) -> bool:
	return await b.eval("(function(){var e=document.querySelector(%s);if(!e)return false;e.click();return true;})()" % JSON.stringify(selector)) == true


## The page coordinates of a creature's token center on the phone's canvas.
func _token_xy(id: String) -> Array:
	var v: Variant = await b.eval(("(function(){var b=__board,g=b.grid(),c=b.find(%s);if(!c)return null;var fp=Math.max(1,Math.round(c.footprint||1));"
		+ "var r=b.canvas.getBoundingClientRect();return [r.left+b.cam.x+(g.ox+(c.position[0]+fp/2)*g.cell)*b.cam.z,"
		+ "r.top+b.cam.y+(g.oy+(c.position[1]+fp/2)*g.cell)*b.cam.z];})()") % JSON.stringify(id))
	return v if v is Array else []


## The own token's center lies well inside the phone's canvas.
func _on_screen(id: String) -> bool:
	var xy := await _token_xy(id)
	var view: Variant = await b.eval("(function(){var r=__board.canvas.getBoundingClientRect();return [r.left,r.top,r.right,r.bottom];})()")
	return xy.size() == 2 and view is Array and float(xy[0]) > float(view[0]) + 40.0 and float(xy[0]) < float(view[2]) - 40.0 \
		and float(xy[1]) > float(view[1]) + 40.0 and float(xy[1]) < float(view[3]) - 40.0


## The map fills the screen where it is bigger than it, else it is centered (no lopsided band).
func _map_fills() -> bool:
	return await b.eval(("(function(){var b=__board,g=b.grid(),mw=g.mapW*b.cam.z,mh=g.mapH*b.cam.z;"
		+ "function ok(c,m,w){return m>w?(c<=0.5&&c+m>=w-0.5):Math.abs(c-(w-m)/2)<0.5;}return ok(b.cam.x,mw,b.w)&&ok(b.cam.y,mh,b.h);})()")) == true


## The canvas' drawing buffer has its on-screen size (times the pixel ratio): nothing is stretched.
func _canvas_true() -> Variant:
	var px: Variant = await b.eval("(function(){var c=__board.canvas,d=__board.dpr||1;return [c.width,c.height,Math.round(c.clientWidth*d),Math.round(c.clientHeight*d)];})()")
	if not px is Array or (px as Array).size() != 4:
		return false
	return absf(float(px[0]) - float(px[2])) <= 1.0 and absf(float(px[1]) - float(px[3])) <= 1.0


func _cell_xy(cell: Vector2i) -> Array:
	var v: Variant = await b.eval(("(function(){var b=__board,g=b.grid(),r=b.canvas.getBoundingClientRect();"
		+ "return [r.left+b.cam.x+(g.ox+(%d+0.5)*g.cell)*b.cam.z, r.top+b.cam.y+(g.oy+(%d+0.5)*g.cell)*b.cam.z];})()") % [cell.x, cell.y])
	return v if v is Array else []


func _test_pair_and_map() -> void:
	section("pair by the join link (390x844)")
	var r: Dictionary = await b.command("open", {"url": _link(seat_a), "width": 390, "height": 844, "profile_dir": base.path_join("chrome")}, 40000)
	check(r.get("ok", false), "Chromium opened the join link")
	check(await b.wait("window.__app && __app.welcome && __app.me && __app.state && __board.mapLoaded", 15.0), "welcome, state and me arrived, the map image decoded")
	check(await _text("#who-name") == "Mira" and await _text("#hp-pill") == "♥ %d/%d" % [pc_a.hp, pc_a.hp_max], "the header shows the own character and HP")
	check(str(await b.eval("document.getElementById('conn').className")) == "dot on", "connected")
	check(await b.eval("localStorage.getItem('itp.k') === location.hash.slice(3) && /^[0-9a-f]{16}$/.test(localStorage.getItem('itp.did'))") == true,
		"the link's key is remembered, with a device id")
	var xy := await _token_xy(pc_a.id)
	var view: Variant = await b.eval("(function(){var r=__board.canvas.getBoundingClientRect();return [r.left,r.top,r.right,r.bottom];})()")
	check(xy.size() == 2 and view is Array and float(xy[0]) > float(view[0]) + 40.0 and float(xy[0]) < float(view[2]) - 40.0
		and float(xy[1]) > float(view[1]) + 40.0 and float(xy[1]) < float(view[3]) - 40.0, "the map opens on the own token, well inside the screen (%s)" % str(xy))
	var filled: Variant = await b.eval(("(function(){var b=__board,g=b.grid(),mw=g.mapW*b.cam.z,mh=g.mapH*b.cam.z;"
		+ "function ok(c,m,w){return m>w?(c<=0.5&&c+m>=w-0.5):Math.abs(c-(w-m)/2)<0.5;}return ok(b.cam.x,mw,b.w)&&ok(b.cam.y,mh,b.h);})()"))
	check(filled == true, "...the map fills the screen where it is bigger than it, else it is centered (no lopsided band)")
	var cell: Variant = await b.eval("__board.grid().cell * __board.cam.z")
	check(float(cell) >= 40.0 and float(cell) <= 52.0, "...at a finger-sized zoom (a square is %.0f px)" % float(cell))
	await create_timer(0.4).timeout
	await _shot("phone_map_390x844")


func _test_sheet_and_check_roll() -> void:
	section("the own sheet, read only, and a check from it")
	check(await _click("#tabs button[data-tab=sheet]"), "Character tab")
	check(await b.wait("document.querySelector('#pane-sheet').classList.contains('active') && document.querySelectorAll('#sheet .rowbtn').length >= 24", 5.0),
		"the sheet shows saves and the 18 skills")
	var sheet_text := await _text("#sheet")
	check(sheet_text.contains("Mira") and sheet_text.contains("Perception") and sheet_text.contains("Hit points"), "name, skills, HP")
	var ac: Variant = await b.eval("Array.prototype.find.call(document.querySelectorAll('#sheet .stat'), function(t){return t.textContent.indexOf('AC')>=0;}).querySelector('.v').textContent")
	check(str(ac) == str(pc_a.ac), "the AC tile matches the table (%s)" % str(ac))
	check(await b.eval("document.querySelectorAll('#sheet input, #sheet textarea, #sheet [contenteditable]').length") == 0.0, "nothing on the sheet can be edited")
	await _shot("phone_character_390x844")
	var opened: Variant = await b.eval("(function(){var r=Array.prototype.find.call(document.querySelectorAll('#sheet .rowbtn'),function(x){return x.querySelector('.lbl')&&x.querySelector('.lbl').textContent==='Perception';});if(!r)return false;r.click();return true;})()")
	check(opened == true and await b.wait("!document.getElementById('rollsheet').classList.contains('hidden')", 3.0), "tapping Perception opens the roll sheet")
	await _shot("phone_roll_sheet_390x844")
	var n_log: int = S.encounter.log.size()
	await b.eval("Array.prototype.find.call(document.querySelectorAll('#rollsheet button.primary'),function(){return true;}).click(); true")
	check(await b.wait("__app.lastRoll && __app.lastRoll.label === 'Perception'", 5.0), "the server rolled Perception for the phone")
	var entry: Dictionary = S.encounter.log.get_entries()[-1]
	var total: Variant = await b.eval("__app.lastRoll.total")
	check(S.encounter.log.size() == n_log + 1 and str(entry["text"]).begins_with("Mira: Perception 1d20") and str(entry["text"]).ends_with("= %d" % int(total)),
		"the DM's log has it: %s" % entry["text"])


func _test_buffs() -> void:
	section("buffs on the sheet")
	Buffs.add(S.encounter, pc_a, "shield-of-faith", {"by": pc_a.id, "concentration": true})
	Buffs.add(S.encounter, pc_a, "bless", {"by": pc_a.id, "rounds_left": 10})
	check(await b.wait("document.querySelectorAll('#sheet .cond.buff').length === 2", 5.0), "both chips arrive without a reload")
	check(await _text("#sheet .cond.buff") == "✨ Shield of Faith · while the caster concentrates", "name and time left")
	check(await _text("#sheet .stat.buffed .v") == str(pc_a.ac + 2), "the AC tile counts Shield of Faith")
	await _shot("phone_buffs_390x844")
	await _click("#sheet .cond.buff")
	check(await b.wait("document.body.textContent.indexOf('Shield of Faith: ') >= 0", 3.0), "tapping a chip says what it does")
	await _shot("phone_buff_text_390x844")
	Buffs.remove_where(S.encounter, pc_a, func(_b: Dictionary) -> bool: return true)
	check(await b.wait("document.querySelectorAll('#sheet .cond.buff, #sheet .stat.buffed').length === 0", 5.0), "taken off: the chips and the AC go back")


func _test_dice_tab() -> void:
	section("the Dice tab: digital, DM only, real dice")
	var other := V2.new(self)
	await other.open(PV.get_port())
	other.hello({"mode": "player", "k": PV.seats.get_seat(seat_b)["token"], "inst": "00000000000b0b0b", "did": "00000000000b0b0c"})
	await other.wait_type("me")
	check(await _click("#tabs button[data-tab=dice]"), "Dice tab")
	await b.eval("Array.prototype.find.call(document.querySelectorAll('#dice .dgrid button'),function(x){return x.textContent==='d6';}).click(); true")
	await b.eval("Array.prototype.find.call(document.querySelectorAll('#dice button.primary'),function(){return true;}).click(); true")
	check(await b.wait("__app.lastRoll && __app.lastRoll.expr === '1d6' && __app.lastRoll.vis === 'public'", 5.0), "a public d6")
	var heard: Dictionary = await other.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("expr") == "1d6")
	check(not heard.is_empty() and heard["by"]["name"] == "Mira", "...another player's phone sees it")
	var mark: int = other.got.size()
	await b.eval("Array.prototype.find.call(document.querySelectorAll('#dice .seg button'),function(x){return x.textContent.indexOf('DM only')>=0;}).click(); true")
	await b.eval("Array.prototype.find.call(document.querySelectorAll('#dice button.primary'),function(){return true;}).click(); true")
	check(await b.wait("__app.lastRoll && __app.lastRoll.vis === 'dm'", 5.0), "a roll for the DM only")
	await other.pump(600)
	check(other.of_type("event", mark).is_empty(), "...the other phone does not hear of it")
	check(str(S.encounter.log.get_entries()[-1]["text"]).ends_with("— DM only"), "...the DM's log marks it")
	await b.eval("Array.prototype.find.call(document.querySelectorAll('#dice .seg button'),function(x){return x.textContent.indexOf('Everyone')>=0;}).click(); true")
	await b.eval("(function(){var i=Array.prototype.find.call(document.querySelectorAll('#dice input[type=number]'),function(){return true;});i.value='5';return true;})()")
	await b.eval("Array.prototype.find.call(document.querySelectorAll('#dice .card'),function(c){return c.textContent.indexOf('Rolled real dice')>=0;}).querySelector('button.ghost').click(); true")
	check(await b.wait("__app.lastRoll && __app.lastRoll.manual === true && __app.lastRoll.total === 5", 5.0), "real dice typed in: 5 on a d6")
	check(await b.eval("__app.history.length") >= 4.0, "the history lists the rolls")
	await b.eval("(function(){var i=document.querySelector('#dice input[type=number]');i.value='99';return true;})()")
	await b.eval("Array.prototype.find.call(document.querySelectorAll('#dice .card'),function(c){return c.textContent.indexOf('Rolled real dice')>=0;}).querySelector('button.ghost').click(); true")
	check(await b.wait("document.getElementById('toasts').textContent.indexOf('1d6 cannot roll 99') >= 0", 5.0), "a total the dice cannot roll is refused, saying why")
	# what the player types stays while the table rolls and while dice are picked
	var focused: Variant = await b.eval("(function(){var i=document.querySelector('#dice input[type=text]');i.focus();i.value='2d6+3';return document.activeElement===i;})()")
	var seen: Variant = await b.eval("__app.history.length")
	other.act({"t": "roll", "expr": "1d20", "vis": "public"})
	check(focused == true and await b.wait("__app.history.length > %d" % int(seen), 5.0), "another player rolls while this one types")
	var typed: Variant = await b.eval("(function(){var i=document.querySelector('#dice input[type=text]');return {value:i.value,focused:document.activeElement===i};})()")
	check(typed is Dictionary and typed["value"] == "2d6+3" and typed["focused"] == true, "...the expression being typed stays, with the keyboard (%s)" % str(typed))
	await b.eval("(function(){var i=document.querySelector('#dice input[type=number]');i.value='12';return true;})()")
	await b.eval("Array.prototype.find.call(document.querySelectorAll('#dice .dgrid button'),function(x){return x.textContent==='d8';}).click(); true")
	var after: Variant = await b.eval("[document.querySelector('#dice input[type=number]').value, document.querySelector('#dice button.primary').textContent, document.querySelector('#dice input[type=text]').value]")
	check(after is Array and after[0] == "12" and str(after[1]).ends_with("Roll 1d8") and after[2] == "2d6+3", "picking a die keeps both fields and relabels the roll (%s)" % str(after))
	await _shot("phone_dice_390x844")
	other.close()


func _test_drag() -> void:
	section("drag the own token with a finger")
	check(await _click("#tabs button[data-tab=map]"), "Map tab")
	await create_timer(0.3).timeout
	var from := await _token_xy(pc_a.id)
	var target := pc_a.position + Vector2i(2, 1)
	if not S.encounter.geometry.in_bounds(target) or S.encounter.has_wall(target):
		target = pc_a.position + Vector2i(-2, 1)
	var to := await _cell_xy(target)
	var n_log: int = S.encounter.log.size()
	await b.command("drag", {"from": from, "to": to, "steps": 12, "touch": true})
	var t0 := Time.get_ticks_msec()
	while pc_a.position != target and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	check(pc_a.position == target, "the token moved on the table (%s)" % pc_a.position)
	check(S.encounter.log.size() > n_log and str(S.encounter.log.get_entries()[-1]["text"]).ends_with("(player view)"), "logged as a player move")
	check(await b.wait("(function(){var c=__board.find(%s);return c&&c.position[0]===%d&&c.position[1]===%d&&Object.keys(__board.pending).length===0;})()" % [JSON.stringify(pc_a.id), target.x, target.y], 5.0),
		"the phone's state agrees")
	await _shot("phone_after_drag_390x844")


func _test_refused_move() -> void:
	section("another character's token cannot be moved")
	await b.eval("__board.fit(); true")
	await create_timer(0.2).timeout
	var before := pc_b.position
	var from := await _token_xy(pc_b.id)
	var to := await _cell_xy(before + Vector2i(1, 1))
	var cam_before: Variant = await b.eval("[__board.cam.x, __board.cam.y]")
	await b.command("drag", {"from": from, "to": to, "steps": 8, "touch": true})
	await create_timer(0.5).timeout
	check(pc_b.position == before, "dragging another PC's token moves nothing on the table")
	check(await b.eval("[__board.cam.x, __board.cam.y]") != cam_before, "...the finger pans the map instead")
	await b.eval("document.getElementById('toasts').textContent = ''; true")
	await b.eval("__act({t: 'move', id: %s, cell: [1, 1]}); true" % JSON.stringify(pc_b.id))
	check(await b.wait("document.getElementById('toasts').textContent.indexOf('only move your own tokens') >= 0 && __app.pending.length === 0", 5.0),
		"a move sent for it anyway is refused by the server and the phone says why")
	check(pc_b.position == before, "...it stays where it was")


func _test_turns() -> void:
	section("turns")
	var enc: EncounterState = S.encounter
	enc.start_combat()
	for c in enc.initiative.combatants:
		enc.set_initiative(c.id, 10)
	enc.set_initiative(pc_b.id, 20)
	enc.set_initiative(pc_a.id, 15)
	check(enc.initiative.get_active() == pc_b, "a fight: another PC acts first")
	await b.eval(("window.__turns = 0; new MutationObserver(function (m) { m.forEach(function (r) { r.addedNodes.forEach(function (n) {"
		+ " if (n.textContent === 'Your turn!') window.__turns++; }); }); }).observe(document.getElementById('toasts'), {childList: true}); true"))
	check(await b.wait("document.getElementById('turn-banner').className === 'next' && document.getElementById('turn-banner').textContent.indexOf(\"You're next\") === 0", 5.0),
		"the phone says it is next")
	enc.next_turn()
	check(await b.wait("window.__turns === 1 && document.getElementById('turn-banner').className === 'mine'", 5.0), "its turn: \"Your turn!\" once, and the banner")
	var gap: Variant = await b.eval(("(function(){var s=document.getElementById('init-strip'),ts=document.querySelectorAll('#toasts .toast');"
		+ "if(s.classList.contains('hidden')||!ts.length)return null;var low=0;Array.prototype.forEach.call(ts,function(t){low=Math.max(low,t.getBoundingClientRect().bottom);});"
		+ "return s.getBoundingClientRect().top-low;})()"))
	check(gap != null and float(gap) >= 0.0, "the toasts sit above the initiative strip (%s px apart)" % str(gap))
	await _shot("phone_your_turn_390x844")
	var renders: Variant = await b.eval(("new Promise(function(done){var b=__board,n=0,r=b.render,every=b.animating();"
		+ "b.render=function(){n++;return r.apply(b,arguments);};setTimeout(function(){b.render=r;done([n,every]);},1000);})"))
	check(renders is Array and float(renders[1]) > 0.0 and float(renders[0]) <= 1000.0 / float(renders[1]) + 3.0 and float(renders[0]) < 45.0,
		"in a fight the phone redraws a few times a second for the pulse, not at 60 fps ([renders, ms between]: %s)" % str(renders))
	enc.next_turn()
	check(await b.wait("document.getElementById('turn-banner').className === ''", 5.0), "the next turn: the round and who acts")
	await create_timer(0.5).timeout
	check(await b.eval("window.__turns") == 1.0, "...and no second \"Your turn!\" when the turn moves on")
	enc.end_combat()
	check(await b.wait("document.getElementById('turn-banner').classList.contains('hidden')", 5.0), "out of the fight: no banner")


func _test_reconnect() -> void:
	section("reconnect")
	var id0: Variant = await b.eval("__app.wsId")
	for c in PV.hub.seat_conns(seat_a):
		PV.hub.server.disconnect_conn(c)
	check(await b.wait("__app.wsId > %d && __app.welcome !== null && document.getElementById('conn').className === 'dot on'" % int(id0), 8.0),
		"a dropped socket: the page reconnects by itself")
	# A phone back from sleep: its socket was quiet for longer than a tick, so the page replaces it at once.
	var id1: Variant = await b.eval("__app.wsId")
	await b.eval("__app.lastMsg = Date.now() - 8000; document.dispatchEvent(new Event('visibilitychange')); true")
	check(await b.wait("__app.wsId > %d && __app.welcome !== null" % int(id1), 3.0), "visibilitychange after sleeping: a new socket at once")
	await create_timer(0.3).timeout
	check(int((PV.hub.seat_status(seat_a) as Dictionary)["devices"]) == 1, "...still one device for the DM (the old socket was replaced)")
	var boot: Variant = await b.eval("__app.boot")
	PV.stop()
	await create_timer(0.8).timeout
	check(await b.eval("document.getElementById('conn').className") != "dot on", "server stopped: the page shows it is offline")
	PV.start(PORT)
	check(await b.wait("__app.welcome !== null && __app.boot !== %s && __app.me && __app.me.character.name === 'Mira'" % JSON.stringify(str(boot)), 12.0),
		"the server restarted: the page is back on its own (new boot, own character)")


## Players name their own characters: a name with markup must stay text on every phone (stored XSS).
func _test_names_are_text() -> void:
	section("names with markup stay text")
	var payload := "<img src=x onerror=\"window.__xss=1\"><b id=\"xss-b\">Mira</b>"
	var enc: EncounterState = S.encounter
	var name_b := pc_b.name
	enc.update_creature(pc_a.id, {"name": payload})
	enc.update_creature(pc_b.id, {"name": payload + "2"})
	enc.start_combat()
	check(await b.wait("document.getElementById('who-name').textContent === %s && document.querySelectorAll('#init-strip .chip').length > 3" % JSON.stringify(payload), 5.0),
		"the header and the initiative strip got the names")
	await _click("#tabs button[data-tab=sheet]")
	await create_timer(0.6).timeout
	var res: Variant = await b.eval("({b: document.getElementById('xss-b') !== null, imgs: document.querySelectorAll('#top img, #init-strip img, #toasts img, #sheet .nm img').length, ran: typeof window.__xss, sheet: document.querySelector('#sheet .nm').textContent})")
	check(res is Dictionary and res["b"] == false and int(res["imgs"]) == 0 and res["ran"] == "undefined", "no element was made from a name and no script ran (%s)" % str(res))
	check(res is Dictionary and res["sheet"] == payload, "the sheet shows the name literally")
	await _click("#tabs button[data-tab=map]")
	enc.end_combat()
	enc.update_creature(pc_a.id, {"name": "Mira"})
	enc.update_creature(pc_b.id, {"name": name_b})
	check(await b.wait("document.getElementById('who-name').textContent === 'Mira'", 5.0), "names back")


func _test_kick_and_repair() -> void:
	section("kick and re-pair")
	PV.kick_seat(seat_a)
	check(await b.wait("!document.getElementById('overlay').classList.contains('hidden') && document.getElementById('ov-title').textContent === 'Disconnected by the DM'", 5.0),
		"kicked: the page says so")
	await create_timer(2.5).timeout
	check(int((PV.hub.seat_status(seat_a) as Dictionary)["devices"]) == 0, "...and stays away")
	await _shot("phone_kicked_390x844")
	await _click("#ov-btn")
	check(await b.wait("__app.welcome !== null && document.getElementById('overlay').classList.contains('hidden')", 5.0), "Reconnect brings it back")
	var token: String = PV.repair_seat(seat_a)
	check(await b.wait("document.getElementById('ov-title').textContent === 'This link no longer works' && localStorage.getItem('itp.k') === null", 5.0),
		"re-paired: the old link says it no longer works and is forgotten")
	await b.command("open", {"url": _link(seat_a)})
	check(await b.wait("__app.welcome !== null && localStorage.getItem('itp.k') === %s" % JSON.stringify(token), 10.0), "the new link works")


## Another character's link opened in the same tab: that character's view and rolls, nothing of the previous one.
func _test_other_link() -> void:
	section("another join link in the same tab")
	await b.eval("__act({t: 'roll', expr: '1d4', vis: 'public'}); true")
	check(await b.wait("__app.lastRoll && __app.lastRoll.expr === '1d4' && __app.lastRoll.by.seat === __app.welcome.seat.id", 5.0), "the Dice tab shows this character's roll")
	var geo: GridGeometry = S.encounter.geometry
	var far := Vector2i(geo.cols - 2, geo.rows - 2) if pc_a.position.x < geo.cols / 2.0 else Vector2i(1, 1)
	check(S.encounter.move_creature(pc_b.id, far), "the DM moves the other character to %s" % far)
	await b.wait("(function(){var c=__board.find(%s);return c&&c.position[0]===%d&&c.position[1]===%d;})()" % [JSON.stringify(pc_b.id), far.x, far.y], 5.0)
	await b.eval("__board.centerOn(%s); true" % JSON.stringify(pc_a.id))
	check(not await _on_screen(pc_b.id), "the other character stands far away, off this phone's screen")
	await b.command("open", {"url": _link(seat_b)})
	check(await b.wait("__app.welcome && __app.welcome.seat.id === %s && __app.me && __app.me.creature_id === %s && __app.centered" % [
		JSON.stringify(seat_b), JSON.stringify(pc_b.id)], 10.0), "the other link opens the other character")
	check(await b.eval("__app.lastRoll === null || __app.lastRoll.by.seat === __app.welcome.seat.id") == true, "...without the previous character's last roll")
	check(await _on_screen(pc_b.id), "...and centered on its own token")


func _test_tv() -> void:
	section("the TV view (1280x720)")
	var enc: EncounterState = S.encounter
	var crowd: Array[String] = []
	for i in 14:
		var g := CreatureState.create("Goblin %s" % char(65 + i), 7)
		g.position = Vector2i(12 + i % 7, 3 + int(i / 7.0))
		enc.add_creature(g)
		crowd.append(g.id)
	enc.start_combat()
	for c in enc.initiative.combatants:
		enc.set_initiative(c.id, 30)
	for i in crowd.size():
		enc.set_initiative(crowd[i], 20 - i)
	await b.command("open", {"url": "http://127.0.0.1:%d/tv" % PV.get_port(), "width": 1280, "height": 720})
	check(await b.wait("document.body.classList.contains('tv') && __app.welcome && __app.welcome.role === 'tv' && __board.mapLoaded", 10.0), "the TV joins without a link")
	check(await b.eval("getComputedStyle(document.getElementById('tabs')).display === 'none' && getComputedStyle(document.getElementById('top')).display === 'none'") == true,
		"no tabs, no header: the map fills the screen")
	check(await b.wait("!document.getElementById('init-strip').classList.contains('hidden') && document.querySelectorAll('#init-strip .chip').length > 20", 5.0),
		"the initiative order is shown")
	check(await _canvas_true(), "the map is drawn at the canvas' true size (circles stay round)")
	var fits: Variant = await b.eval(("(function(){var s=document.getElementById('init-strip'),r=s.getBoundingClientRect(),c=s.querySelectorAll('.chip');"
		+ "return s.classList.contains('dense')&&r.bottom<=innerHeight&&c[c.length-1].getBoundingClientRect().bottom<=r.bottom+1;})()"))
	check(fits == true, "a fight of %d: smaller chips, the whole list on the screen" % enc.initiative.combatants.size())
	await b.command("resize", {"width": 1280, "height": 400})
	var last := enc.get_creature(crowd[-1])
	for i in 60:
		if enc.initiative.get_active() == last:
			break
		enc.next_turn()
	var list_fit: Variant = await b.wait(("(function(){var s=document.getElementById('init-strip'),r=s.getBoundingClientRect(),a=s.querySelector('.chip.active');"
		+ "if(!a||a.textContent.indexOf(%s)<0)return false;var q=a.getBoundingClientRect();return r.bottom<=innerHeight&&q.top>=r.top-1&&q.bottom<=r.bottom+1;})()") % JSON.stringify(last.name), 5.0)
	check(list_fit, "a smaller screen: the list scrolls, staying on the screen with the active one in view (the last)")
	check(await _canvas_true(), "...and the map is redrawn at the new size")
	await b.command("resize", {"width": 1280, "height": 720})
	var v := V2.new(self)
	await v.open(PV.get_port())
	v.hello({"mode": "player", "k": PV.seats.get_seat(seat_b)["token"]})
	await v.wait_type("me")
	v.act({"t": "roll", "check": {"kind": "skill", "key": "athletics"}, "vis": "public"})
	check(await b.wait("document.getElementById('toasts').textContent.indexOf('Athletics') >= 0", 5.0), "a public roll pops up on the TV")
	v.act({"t": "roll", "expr": "1d8", "manual": {"total": 7}, "vis": "public"})
	check(await b.wait("document.getElementById('toasts').textContent.indexOf('1d8 7 (real dice)') >= 0", 5.0), "...real dice are marked as such")
	var cam: Variant = await b.eval("[__board.cam.x, __board.cam.y, __board.cam.z]")
	await b.command("drag", {"from": [600, 360], "to": [700, 400], "touch": false})
	check(await b.eval("[__board.cam.x, __board.cam.y, __board.cam.z]") == cam, "the TV takes no input")
	await create_timer(0.3).timeout
	await _shot("tv_1280x720")
	v.close()
	S.encounter.end_combat()
	for id in crowd:
		enc.remove_creature(id)


## A video map's size comes with its metadata: the phone still opens on the own token, on a switch and on a load.
func _test_video_map() -> void:
	section("a video map")
	var src := asset_file(SWAMP_MP4)
	if not FileAccess.file_exists(src):
		skip("%s is not present: the video map is not checked" % SWAMP_MP4)
		check(true, "nothing to check without the video")
		return
	var video := base.path_join("map_library/Forest/Swamp clip (animated).mp4")
	copy_file(src, video)
	await b.command("open", {"url": _link(seat_a), "width": 390, "height": 844})
	check(await b.wait("__app.welcome && __app.me && __app.centered && __board.mapLoaded", 10.0), "the phone shows the still map")
	var cid := str(PV.seats.get_seat(seat_a)["character_id"])
	S.start_encounter(video, Vector2i(20, 11))
	S.set_map_pixel_size(Vector2(1920, 1080))
	var pc: CreatureState = S.characters.creature_for(cid)
	S.encounter.move_creature(pc.id, Vector2i(17, 9))
	var ready := "__app.state && __app.state.is_video_map && __board.mapLoaded && __board.naturalW() === 1920 && __app.centered && __board.recenter === null"
	check(await b.wait(ready, 25.0), "the DM opens a video map: it loads on the phone")
	await create_timer(0.3).timeout
	check(await _on_screen(pc.id) and await _map_fills(), "...which shows the own token (lower right of the map), the map filling the screen")
	await _shot("phone_video_map_390x844")
	await b.eval("location.reload(); true")
	await create_timer(0.5).timeout
	check(await b.wait(ready, 25.0), "a phone opening the page on the video map")
	await create_timer(0.3).timeout
	check(await _on_screen(pc.id) and await _map_fills(), "...opens on the own token too")


func _test_console() -> void:
	section("the browser console")
	var errors := []
	for l in await b.logs():
		var s := str(l)
		if s.begins_with("exception") or s.begins_with("console.error") or s.contains("Content Security Policy") or s.contains("Refused to"):
			errors.append(s)
	check(errors.is_empty(), "no JavaScript errors and no CSP violations (%s)" % str(errors))
