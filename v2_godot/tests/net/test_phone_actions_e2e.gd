extends "res://tests/lib/assertions.gd"

## The phone's actions in a real headless Chromium at 390x844 against the PlayerView server: damage sent to the DM and
## approved with one tap, temp HP applied and undone by the DM, conditions (ending one the DM set waits for the DM), a
## spell slot, notes (and notes edited meanwhile, a text too long to edit), End turn / Ready, initiative and the death
## save on the own turn from the turn bar (no Ready or Delay while down, the strip above the bar), the DM's blind roll
## request answered, several requests folded into one row, messages both ways (a long one cut to three lines), a ping
## by a long press, the lobby claim of a phone without a link, and the AI token from a photo (consent, camera file,
## crop, upload — checked as a ≤1024 px JPEG without EXIF —, the DM's card against the mock, the draft, accept, then
## withdrawn); no JavaScript error or CSP violation. Screenshots go to the sandbox, or to $DND_SHOTS.
## Skipped (with a note) without chromium or python websockets.
## Run: godot --headless --path . -s res://tests/net/test_phone_actions_e2e.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const Driver := preload("res://tests/net/browser_driver.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const Fx := preload("res://tests/media/portrait_fixtures.gd")
const Mock := preload("res://tests/media/gemini_mock.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18970
const JOBS := "user://test_sandbox/phone_e2e/jobs"

var S: Node
var PV: Node
var base := ""
var shots := ""
var b: RefCounted
var rows: Array[Dictionary] = []
var pc: CreatureState
var cid := ""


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
		await _test_open()
		await _test_hp()
		await _test_conditions_and_slots()
		await _test_notes()
		await _test_turns()
		await _test_roll_request()
		await _test_messages_and_ping()
		await _test_too_big()
		await _test_photo()
		await _test_lobby()
		await _test_console()
	await b.stop()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	PortraitJobs.dir_override = ""
	print("  screenshots in ", shots)
	finish()


func _setup() -> void:
	base = Fixture.build(self, "phone_actions", false)
	var lib := base.path_join("map_library")
	shots = OS.get_environment("DND_SHOTS") if OS.get_environment("DND_SHOTS") != "" else base.path_join("shots")
	DirAccess.make_dir_recursive_absolute(shots)
	ConfigManager.base_dir_override = base
	PortraitJobs.dir_override = JOBS
	PortraitBudget.reset()
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	S.encounter.end_combat()
	check(PV.start(PORT) == OK, "the player view runs")
	for r: Dictionary in PV.get_seat_rows():
		if not r.get("missing", false):
			rows.append(r)
	# A caster first: its spell slots are tapped below.
	rows.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		return _slots(x) > _slots(y))
	cid = str(rows[0]["character_id"])
	pc = S.characters.creature_for(cid)
	S.encounter.update_creature(pc.id, {"name": "Mira"})


func _slots(row: Dictionary) -> int:
	return CharacterModel.new(S.characters.record(str(row["character_id"]))).spell_slots()[0]


func _link(i: int) -> String:
	return PV.join_link(str(rows[i]["id"]), "http://127.0.0.1:%d/" % PV.get_port())


func _shot(name: String) -> void:
	var p := shots.path_join(name + ".png")
	var r: Dictionary = await b.command("shot", {"path": p})
	check(r.get("ok", false) and FileAccess.file_exists(p), "screenshot %s.png" % name)


func _js(expr: String) -> Variant:
	return await b.eval(expr)


## Clicks the first element matching [param selector] whose text contains [param text] ("" = any).
func _click(selector: String, text: String = "") -> bool:
	return await b.eval(("(function(){var l=document.querySelectorAll(%s);for(var i=0;i<l.length;i++){if(%s===''||l[i].textContent.indexOf(%s)>=0){"
		+ "if(l[i].disabled)return false;l[i].click();return true;}}return false;})()") % [JSON.stringify(selector), JSON.stringify(text), JSON.stringify(text)]) == true


func _text(selector: String) -> String:
	return str(await b.eval("(function(){var e=document.querySelector(%s);return e?e.textContent:'';})()" % JSON.stringify(selector)))


func _toast_has(text: String, timeout: float = 5.0) -> bool:
	return await b.wait("document.getElementById('toasts').textContent.indexOf(%s) >= 0" % JSON.stringify(text), timeout)


func _sheet_open() -> bool:
	return await b.wait("!document.getElementById('rollsheet').classList.contains('hidden')", 3.0)


func _type(selector: String, value: String) -> void:
	await b.eval("(function(){var e=document.querySelector(%s);e.value=%s;e.dispatchEvent(new Event('input'));e.dispatchEvent(new Event('change'));return true;})()" % [
		JSON.stringify(selector), JSON.stringify(value)])


func _test_open() -> void:
	section("the phone opens (390x844)")
	var r: Dictionary = await b.command("open", {"url": _link(0), "width": 390, "height": 844, "profile_dir": base.path_join("chrome")}, 40000)
	check(r.get("ok", false), "Chromium opened the join link")
	check(await b.wait("window.__app && __app.welcome && __app.me && __app.me.policy && __board.mapLoaded", 15.0), "welcome, me with the policy, the map")
	check(await _text("#who-name") == "Mira" and await b.eval("!document.getElementById('btn-msg').classList.contains('hidden')") == true,
		"the header shows the character and the ✉ button")
	check(await _click("#tabs button[data-tab=sheet]"), "Character tab")
	check(await b.wait("document.querySelectorAll('#sheet .acts .act').length === 3", 5.0), "the HP card offers Damage, Heal and Temp HP")
	check(await b.eval("document.querySelectorAll('#sheet input, #sheet textarea, #sheet [contenteditable]').length") == 0.0,
		"the sheet itself has no input field (edits open in the bottom sheet)")


func _test_hp() -> void:
	section("damage waits for the DM's tap; temp HP applies and the DM undoes it")
	var hp0 := pc.hp
	check(await _click("#sheet .acts .act", "Damage") and await _sheet_open(), "− Damage opens the number sheet")
	check(str(await _text("#rollsheet")).contains("The DM confirms it"), "...which says the DM confirms it")
	await _type("#rollsheet input[type=number]", "7")
	check(await _click("#rollsheet button.primary", "Ask the DM"), "Ask the DM")
	check(await b.wait("document.querySelector('#sheet .waitchip') && document.querySelector('#sheet .waitchip').textContent.indexOf('7 damage') >= 0", 5.0),
		"the sheet shows the request waiting")
	check(pc.hp == hp0 and PV.requests.waiting().size() == 1, "nothing applied yet; the DM has it waiting")
	await _shot("phone_damage_waiting_390x844")
	var r: Dictionary = PV.requests.approve(str(PV.requests.waiting()[0]["id"]))
	check(r["ok"] and pc.hp == hp0 - 7, "the DM's one tap applies it")
	check(await b.wait("document.getElementById('hp-pill').textContent === '♥ %d/%d' && !document.querySelector('#sheet .waitchip')" % [pc.hp, pc.hp_max], 5.0),
		"the phone's HP follows and the waiting chip goes")
	check(await _toast_has("The DM approved: 7 damage."), "...with a toast")
	check(await _click("#sheet .acts .act", "Temp HP") and await _sheet_open(), "Temp HP")
	await _type("#rollsheet input[type=number]", "5")
	await _click("#rollsheet button.primary", "Set temporary HP")
	var t0 := Time.get_ticks_msec()
	while pc.hp_temp != 5 and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	check(pc.hp_temp == 5 and await b.wait("document.getElementById('hp-pill').textContent.indexOf('+5') > 0", 5.0), "applied at once: the pill shows +5")
	var ch: Array = PV.requests.changes(str(rows[0]["id"]))
	PV.requests.undo(str(ch[0]["uid"]))
	check(pc.hp_temp == 0 and await _toast_has("The DM undid: temporary HP 5."), "the DM undoes it; the phone is told")
	S.encounter.heal(pc.id, 7)


func _test_conditions_and_slots() -> void:
	section("conditions and a spell slot")
	await b.eval("document.getElementById('toasts').textContent=''; true")
	check(await _click("#sheet .cond.edit") and await _sheet_open(), "＋ Condition opens the list")
	check(await b.wait("document.querySelectorAll('#rollsheet .condbtn').length === 18", 3.0), "all 18 conditions, the DM's ones dimmed")
	await _shot("phone_conditions_390x844")
	await _click("#rollsheet .condbtn", "Prone")
	var t0 := Time.get_ticks_msec()
	while not pc.has_condition("Prone") and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	check(pc.has_condition("Prone"), "Prone from the phone")
	check(await b.wait("Array.prototype.some.call(document.querySelectorAll('#rollsheet .condbtn.on'), function(b){return b.textContent.indexOf('Prone')>=0;})", 5.0),
		"the open list shows it on")
	await _click("#rollsheet .condbtn", "Dead")
	check(await _toast_has("The DM sets Dead."), "a DM-only condition explains itself")
	await b.eval("document.querySelector('#rollsheet .close').click(); true")
	S.encounter.set_condition(pc.id, "Prone", false)
	S.encounter.set_condition(pc.id, "Restrained", true)
	await b.wait("document.getElementById('sheet').textContent.indexOf('Restrained') >= 0", 5.0)
	check(await _click("#sheet .cond.edit") and await _sheet_open() and str(await _text("#rollsheet")).contains("Ending a condition the DM set waits for the DM"),
		"the list says that ending a condition the DM set waits for the DM")
	await _click("#rollsheet .condbtn", "Restrained")
	check(await _toast_has("Sent to the DM") and await b.wait("document.querySelector('#sheet .waitchip') && document.querySelector('#sheet .waitchip').textContent.indexOf('no longer Restrained') >= 0", 5.0)
		and pc.has_condition("Restrained") and PV.requests.waiting().size() == 1, "the DM's Restrained: the phone's tap goes to the DM, the condition stays")
	PV.requests.approve(str(PV.requests.waiting()[0]["id"]))
	check(not pc.has_condition("Restrained") and await b.wait("!document.querySelector('#sheet .waitchip')", 5.0), "the DM's tap ends it")
	await b.eval("document.querySelector('#rollsheet .close').click(); true")
	check(await _click("#sheet button.kv.use", "1st-level spell slots") and await _sheet_open(), "tapping the slot pips opens Use / Get back")
	await _click("#rollsheet button.primary", "Use one")
	t0 = Time.get_ticks_msec()
	while int(S.characters.record(cid).get("state", {}).get("slots_used", [0])[0]) != 1 and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	check(int(S.characters.record(cid)["state"]["slots_used"][0]) == 1, "a slot is spent in the character")
	check(await b.wait("(function(){var r=Array.prototype.find.call(document.querySelectorAll('#sheet button.kv.use'),function(x){return x.textContent.indexOf('1st-level')>=0;});return r&&r.querySelectorAll('.pip.full').length===1;})()", 5.0),
		"the pips show one left")


func _test_notes() -> void:
	section("notes, and notes edited meanwhile")
	await b.eval("(function(){var b=Array.prototype.find.call(document.querySelectorAll('#sheet .card'),function(c){return c.querySelector('h3')&&c.querySelector('h3').textContent==='Your notes';});b.querySelector('button.edit').click();return true;})()")
	check(await _sheet_open() and await b.wait("!!document.querySelector('#rollsheet textarea')", 3.0), "the notes editor opens")
	await _type("#rollsheet textarea", "Owe Bram 5 gp")
	await _click("#rollsheet button.primary", "Save")
	check(await b.wait("document.getElementById('rollsheet').classList.contains('hidden')", 5.0) and S.characters.record(cid).get("player_notes") == "Owe Bram 5 gp",
		"saved into the character")
	check(await b.wait("document.getElementById('sheet').textContent.indexOf('Owe Bram 5 gp') >= 0", 5.0), "the sheet shows them")
	await b.eval("(function(){var b=Array.prototype.find.call(document.querySelectorAll('#sheet .card'),function(c){return c.querySelector('h3')&&c.querySelector('h3').textContent==='Your notes';});b.querySelector('button.edit').click();return true;})()")
	await _sheet_open()
	S.characters.edit(cid, func(r: Dictionary) -> Dictionary:
		r["player_notes"] = "The DM wrote this"
		return r)
	await _type("#rollsheet textarea", "Owe Bram 6 gp")
	await _click("#rollsheet button.primary", "Save")
	check(await b.wait("document.querySelector('#rollsheet .stale') && document.querySelector('#rollsheet .stale').textContent.indexOf('The DM wrote this') >= 0", 5.0),
		"edited meanwhile: the other text is shown, the typed one kept")
	check(await b.eval("document.querySelector('#rollsheet textarea').value") == "Owe Bram 6 gp", "...the player's text stays in the box")
	await _shot("phone_notes_stale_390x844")
	await _click("#rollsheet button.primary", "Save mine over it")
	check(await b.wait("document.getElementById('rollsheet').classList.contains('hidden')", 5.0) and S.characters.record(cid).get("player_notes") == "Owe Bram 6 gp",
		"saved over it on purpose")
	var long := ""
	for i in 120:
		long += "Item %03d: a fine thing worth keeping\n" % i
	var eq0 := str(S.characters.record(cid).get("equipment", ""))
	S.characters.edit(cid, func(r: Dictionary) -> Dictionary:
		r["equipment"] = long
		return r)
	var card := "(function(){var c=Array.prototype.find.call(document.querySelectorAll('#sheet .card'),function(c){return c.querySelector('h3')&&c.querySelector('h3').textContent==='Equipment';});return c?c.textContent:'';})()"
	check(await b.wait(card + ".indexOf('Item 119') >= 0", 5.0) and str(await b.eval(card)).contains("Longer than the phone can edit")
		and not str(await b.eval(card)).contains("✎ Edit"), "the DM's long equipment list: all of it, and no Edit (the phone never cuts it)")
	S.characters.edit(cid, func(r: Dictionary) -> Dictionary:
		r["equipment"] = eq0
		return r)


func _test_turns() -> void:
	section("the turn bar: initiative, End turn, Ready, death saves")
	var enc: EncounterState = S.encounter
	check(await _click("#tabs button[data-tab=map]"), "Map tab")
	enc.set_initiative(pc.id, null)
	enc.start_combat()
	check(await b.wait("!document.getElementById('turnbar').classList.contains('hidden') && document.getElementById('turnbar').textContent.indexOf('Roll initiative') >= 0", 5.0),
		"a fight starts: \"Roll initiative\" in the turn bar")
	await _click("#turnbar button", "Roll initiative")
	await _sheet_open()
	await _type("#rollsheet input[type=number]", "11")
	await _click("#rollsheet button.ghost", "Send")
	var t0 := Time.get_ticks_msec()
	while not pc.initiative_rolled and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	check(pc.initiative_rolled and int(pc.initiative) == 11 + pc.initiative_modifier, "a real d20 of 11 goes into the order")
	for c in enc.initiative.combatants:
		if c != pc:
			enc.set_initiative(c.id, 1)
	enc.set_initiative(pc.id, 30)
	while enc.initiative.get_active() != pc:
		enc.next_turn()
	check(await b.wait("document.getElementById('turnbar').textContent.indexOf('End turn') >= 0 && document.getElementById('turn-banner').className === 'mine'", 5.0),
		"my turn: End turn, Ready…, Delay")
	var gap: Variant = await _js("(function(){var s=document.getElementById('init-strip'),t=document.getElementById('turnbar');return t.getBoundingClientRect().top-s.getBoundingClientRect().bottom;})()")
	check(gap != null and float(gap) >= 0.0, "the strip sits above the turn bar (%s px)" % str(gap))
	await _shot("phone_turn_bar_390x844")
	await _click("#turnbar button", "Ready")
	await _sheet_open()
	await _type("#rollsheet input[type=text]", "When the goblin opens the door, I shoot it")
	await _click("#rollsheet button.primary", "Ready it")
	t0 = Time.get_ticks_msec()
	while enc.initiative.get_active() == pc and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	check(enc.initiative.get_active() != pc and str(PV.requests.messages()[-1]["text"]).contains("When the goblin opens the door"), "Ready: the turn passes, the DM reads the trigger")
	check(await b.wait("document.getElementById('turnbar').classList.contains('hidden')", 5.0), "the turn bar goes")
	while enc.initiative.get_active() != pc:
		enc.next_turn()
	await b.wait("document.getElementById('turnbar').textContent.indexOf('End turn') >= 0", 5.0)
	await _click("#turnbar button", "End turn")
	t0 = Time.get_ticks_msec()
	while enc.initiative.get_active() == pc and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	check(enc.initiative.get_active() != pc, "End turn")
	enc.damage(pc.id, pc.hp + pc.hp_temp)
	await b.wait("__app.me && __app.me.character.hp === 0", 5.0)
	check(str(await _text("#turnbar")).find("Death save") < 0, "at 0 HP on another creature's turn: no death save yet")
	while enc.initiative.get_active() != pc:
		enc.next_turn()
	check(await b.wait("document.getElementById('turnbar').textContent.indexOf('Death save') >= 0", 5.0), "its own turn at 0 HP: Death save in the turn bar")
	var labels: Variant = await _js("Array.prototype.map.call(document.querySelectorAll('#turnbar button'), function(x){return x.textContent;})")
	check(labels is Array and labels == ["💀 Death save", "End turn"], "...and End turn: no Ready or Delay while down (%s)" % str(labels))
	var strip_gap: Variant = await _js("(function(){var s=document.getElementById('init-strip'),t=document.getElementById('turnbar');return t.getBoundingClientRect().top-s.getBoundingClientRect().bottom;})()")
	check(strip_gap != null and float(strip_gap) >= 0.0, "the initiative strip sits above the turn bar (%s px)" % str(strip_gap))
	await _shot("phone_dying_turn_390x844")
	await _click("#turnbar button", "Death save")
	await _sheet_open()
	check(await b.eval("document.querySelectorAll('#rollsheet .seg button').length") == 2.0, "...no Advantage there, only who sees it")
	await _type("#rollsheet input[type=number]", "14")
	await _click("#rollsheet button.ghost", "Send")
	t0 = Time.get_ticks_msec()
	while int(pc.death_saves.get("successes", 0)) != 1 and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	check(int(pc.death_saves["successes"]) == 1, "a real 14: one success")
	check(await b.wait("document.getElementById('turnbar').textContent.indexOf('Death save') < 0", 5.0), "rolled: one a turn, the button goes")
	enc.heal(pc.id, pc.hp_max)
	enc.end_combat()


func _test_roll_request() -> void:
	section("the DM asks for a blind Perception check")
	var mark: int = S.encounter.log.size()
	PV.requests.request_roll(PackedStringArray([str(rows[0]["id"])]), {"kind": "skill", "key": "perception", "dc": 15, "vis": "blind", "note": "the bushes rustle"})
	check(await b.wait("!document.getElementById('reqbar').classList.contains('hidden') && document.getElementById('reqbar').textContent.indexOf('Perception') >= 0", 5.0),
		"the request bar shows under the header")
	check(await b.wait("document.querySelector('#reqbar .req.new') !== null", 3.0) and not str(await _text("#toasts")).contains("The DM asks"),
		"...flashing there, with no toast over the map")
	check(not str(await _text("#reqbar")).contains("15"), "the DC stays hidden")
	await _shot("phone_roll_request_390x844")
	await _click("#reqbar button", "Roll")
	await _sheet_open()
	check(await b.eval("document.querySelectorAll('#rollsheet input[type=number]').length") == 0.0 and str(await _text("#rollsheet")).contains("blind"),
		"a blind roll: no real-dice box, it says so")
	await _click("#rollsheet button.primary", "Roll")
	check(await b.wait("document.getElementById('reqbar').classList.contains('hidden') && __app.lastRoll && __app.lastRoll.blind === true", 5.0),
		"answered: the bar goes, the phone knows it was blind")
	var entry: Dictionary = S.encounter.log.get_entries()[mark] if S.encounter.log.size() > mark else {}
	check(str(entry.get("text", "")).contains("Perception") and str(entry["text"]).contains("vs DC 15") and str(entry["text"]).ends_with("— blind"),
		"the DM's log has the total: %s" % entry.get("text", ""))
	check(not str(await b.eval("JSON.stringify(__app.lastRoll)")).contains("\"total\""), "no total ever reached the phone")
	await _click("#tabs button[data-tab=dice]")
	check(await b.wait("document.querySelector('#dice .result').textContent.indexOf('blind') >= 0", 3.0), "the Dice tab says only the DM sees it")
	await _click("#tabs button[data-tab=map]")
	for spec: Array in [["skill", "perception", "the bushes rustle"], ["save", "DEX", "the floor gives way"], ["skill", "insight", "is the merchant lying?"],
			["ability", "STR", "hold the door"]]:
		PV.requests.request_roll(PackedStringArray([str(rows[0]["id"])]), {"kind": spec[0], "key": spec[1], "vis": "public", "note": spec[2]})
	check(await b.wait("document.querySelectorAll('#reqbar .req').length === 1 && document.querySelector('#reqbar button.more').textContent.indexOf('3 more') >= 0", 5.0),
		"four requests: the newest and \"＋3 more\"")
	var h: Variant = await _js("document.getElementById('reqbar').getBoundingClientRect().height")
	check(float(h) < 844 * 0.15 and str(await _text("#reqbar")).contains("Strength check"), "...in one row of %d px, the newest first" % roundi(float(h)))
	await _shot("phone_four_requests_390x844")
	await _click("#reqbar button.more")
	check(await b.wait("document.querySelectorAll('#reqbar .req').length === 4", 3.0), "＋3 more unfolds them")
	await _click("#reqbar button.more")
	check(await b.wait("document.querySelectorAll('#reqbar .req').length === 1", 3.0), "...and folds them again")
	for q: Dictionary in PV.requests.roll_requests():
		PV.requests.cancel_roll(str(q["rid"]))
	await b.wait("document.getElementById('reqbar').classList.contains('hidden')", 5.0)


func _test_messages_and_ping() -> void:
	section("messages with the DM and a ping")
	await _click("#btn-msg")
	await _sheet_open()
	await _type("#rollsheet textarea", "I pocket the ring.")
	await _click("#rollsheet button.primary", "Send to the DM")
	check(await b.wait("document.querySelectorAll('#rollsheet .msg.mine').length === 1", 5.0), "sent: the phone shows it")
	check(str(PV.requests.messages()[-1].get("body", "")) == "I pocket the ring.", "the DM has it")
	await b.eval("document.querySelector('#rollsheet .close').click(); true")
	PV.requests.whisper(str(rows[0]["id"]), "Roll Sleight of Hand.")
	check(await _toast_has("✉ DM: Roll Sleight of Hand.") and await b.wait("document.getElementById('btn-msg').textContent === '✉ 1'", 5.0),
		"the DM's answer: a toast and an unread count")
	await _click("#btn-msg")
	check(await b.wait("document.querySelectorAll('#rollsheet .msg').length === 2 && document.getElementById('btn-msg').textContent === '✉'", 5.0),
		"the conversation; read")
	await b.eval("(function(){var t=document.querySelector('#rollsheet textarea');t.focus();t.value='Can I also';return true;})()")
	PV.requests.whisper(str(rows[0]["id"]), "And the ring is cursed.")
	check(await b.wait("document.querySelectorAll('#rollsheet .msg').length === 3", 5.0)
		and await b.eval("document.querySelector('#rollsheet textarea').value") == "Can I also", "a message arriving while the player types keeps the draft")
	check(not str(await _text("#toasts")).contains("ring is cursed") and await b.eval("document.getElementById('btn-msg').textContent") == "✉",
		"...without a toast or an unread count: the list shows it")
	await _shot("phone_messages_390x844")
	await b.eval("document.querySelector('#rollsheet .close').click(); true")
	await b.eval("document.getElementById('toasts').textContent=''; true")
	var story := "The ring glows when you touch it. ".repeat(15).left(500)
	PV.requests.whisper(str(rows[0]["id"]), story)
	check(await _toast_has("The ring glows"), "a long message from the DM: a toast")
	var box: Variant = await _js("(function(){var l=document.querySelectorAll('#toasts .toast');var e=l[l.length-1];var r=e.getBoundingClientRect();return {h:r.height,tap:e.classList.contains('tap')};})()")
	check(box is Dictionary and float(box["h"]) < 90.0 and box["tap"] == true, "...three lines at most, and a tap shows the rest (%s)" % str(box))
	await _shot("phone_long_message_390x844")
	await _click("#toasts .toast.tap")
	check(await b.wait("document.getElementById('rollsheet').dataset.kind === 'messages' && document.getElementById('rollsheet').textContent.indexOf(%s) >= 0" % JSON.stringify(story.right(40)), 5.0),
		"tapped: the messages with the whole text")
	await b.eval("document.querySelector('#rollsheet .close').click(); true")
	var other := V2.new(self)
	await other.open(PV.get_port())
	other.hello({"mode": "player", "k": str(PV.seats.get_seat(str(rows[1]["id"]))["token"])})
	await other.wait_type("me")
	var pings: Array = []
	PV.ping.connect(func(cell: Vector2i, n: String) -> void: pings.append([cell, n]))
	var at: Variant = await _js(("(function(){var b=__board,g=b.grid(),r=b.canvas.getBoundingClientRect();"
		+ "return [r.left+b.cam.x+(g.ox+(%d+0.5)*g.cell)*b.cam.z, r.top+b.cam.y+(g.oy+(%d+0.5)*g.cell)*b.cam.z];})()") % [pc.position.x + 1, pc.position.y + 1])
	await b.command("press", {"at": at, "ms": 800, "touch": true})
	var ev: Dictionary = await other.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == "ping", 0, 5000)
	check(not ev.is_empty() and ev["cell"] == [float(pc.position.x + 1), float(pc.position.y + 1)] and ev["by"]["name"] == "Mira",
		"a long press pings that cell for everyone: %s" % str(ev.get("cell")))
	check(pings.size() == 1, "the DM's table shows it")
	check(await b.wait("__board.pings.length === 1", 3.0), "...and the phone draws it")
	await _shot("phone_ping_390x844")
	other.close()


func _test_too_big() -> void:
	section("an action too big for the table")
	await b.eval("document.getElementById('toasts').textContent=''; true")
	var before: int = PV.requests.messages().size()
	var wsid: Variant = await _js("__app.wsId")
	await _js("(function(){__act({t: 'whisper', text: 'x'.repeat(20000)}); return true;})()")
	check(await _toast_has("too much to send at once") and await b.eval("__app.pending.length") == 0.0 and await b.eval("__app.wsId") == wsid,
		"refused on the phone before it is sent: the socket stays, nothing is sent again")
	# Were it sent anyway, the table closes the socket (1009): the phone takes that as a no, not as a reason to resend.
	await b.eval("document.getElementById('toasts').textContent=''; true")
	await _js("(function(){var m={t:'whisper', text:'y', n: ++__app.n, at: Date.now()}; __app.pending.push(m); __app.lastSent = m.n;"
		+ " __app.ws.send(JSON.stringify({t:'whisper', n:m.n, text:'z'.repeat(20000)})); return true;})()")
	check(await _toast_has("too much to send at once", 6.0) and await b.wait("__app.welcome && __app.pending.length === 0 && __app.wsId !== %s" % str(wsid), 10.0),
		"a frame the table refuses (1009): reconnected, the action dropped")
	check(PV.requests.messages().size() == before, "...and the DM got nothing twice")


func _test_photo() -> void:
	section("an AI token from the phone's photo")
	var mock: RefCounted = Mock.new()
	if not await mock.call("start", self, sandbox_abs("phone_e2e/mock")):
		check(false, "the Gemini mock starts")
		return
	PV.set_portraits_enabled(true)
	await _click("#tabs button[data-tab=sheet]")
	check(await b.wait("Array.prototype.some.call(document.querySelectorAll('#sheet button'),function(x){return x.textContent.indexOf('AI token from a photo')>=0;})", 5.0),
		"switched on: the sheet offers it")
	await _click("#sheet button", "AI token from a photo")
	check(await b.wait("!document.getElementById('photo').classList.contains('hidden') && document.querySelectorAll('#photo .consent').length === 2", 5.0),
		"the consent screen, English and Slovenian")
	check(str(await _text("#photo")).contains("55 days") and str(await _text("#photo")).contains("55 dni"), "...with Google's 55 days in both")
	check(await b.eval("document.getElementById('photo-agree').disabled") == true, "I agree waits for the 18+ box")
	PV.requests.whisper(str(rows[0]["id"]), "Take your time.")
	check(await _toast_has("Take your time."), "a message while the photo screen is open")
	var tp: Variant = await _js("(function(){var l=document.querySelectorAll('#toasts .toast');return l[l.length-1].getBoundingClientRect().top;})()")
	check(tp != null and float(tp) > 844 * 0.6, "...shows at the bottom, off the title and the language picker (top %s px)" % str(tp))
	await _shot("phone_photo_consent_390x844")
	await b.eval("document.getElementById('photo-adult').click(); true")
	check(await b.eval("document.getElementById('photo-agree').disabled") == false, "ticked: I agree")
	await b.eval("document.getElementById('photo-agree').click(); true")
	check(await b.wait("!!document.getElementById('photo-camera') && document.getElementById('photo-camera').getAttribute('capture') === 'user' && document.getElementById('photo-camera').accept === 'image/*'", 3.0),
		"the camera input: accept=image/*, capture=user")
	var photo_file := sandbox_abs("phone_e2e/phone_photo.jpg")
	DirAccess.make_dir_recursive_absolute(photo_file.get_base_dir())
	var f := FileAccess.open(photo_file, FileAccess.WRITE)
	f.store_buffer(_camera_jpeg())
	f.close()
	await b.eval("window.__sent=[];var s=WebSocket.prototype.send;WebSocket.prototype.send=function(d){try{var m=JSON.parse(d);if(m.t==='upload')window.__sent.push(m.data);}catch(e){}return s.call(this,d);};true")
	# Chromium refuses a path with ".." in it (the runner's user folder can have one).
	var r: Dictionary = await b.command("files", {"selector": "#photo-camera", "files": [photo_file.simplify_path()]})
	check(r.get("ok", false) and await b.wait("!!document.getElementById('photo-crop')", 8.0), "a camera photo (1200×1600, stored sideways): the crop square")
	await _shot("phone_photo_crop_390x844")
	await b.eval("document.getElementById('photo-use').click(); true")
	await b.wait("!!document.getElementById('photo-send')", 3.0)
	await b.eval("document.getElementById('photo-send').click(); true")
	check(await b.wait("__app.me && __app.me.portrait && __app.me.portrait.state === 'waiting'", 15.0), "uploaded: the DM has it")
	var b64 := str(await b.eval("window.__sent.join('')"))
	var sent := Marshalls.base64_to_raw(b64)
	var img := Image.new()
	check(sent.size() > 1000 and sent[0] == 0xFF and sent[1] == 0xD8 and img.load_jpg_from_buffer(sent) == OK, "what arrived is a JPEG (%d KB)" % roundi(sent.size() / 1024.0))
	check(img.get_width() <= 1024 and img.get_height() <= 1024 and img.get_width() == img.get_height(), "...square and at most 1024 px (%s)" % str(img.get_size()))
	check(Fx.find_bytes(sent, "Exif".to_ascii_buffer()) < 0 and Fx.find_bytes(sent, "GPSLatitude".to_ascii_buffer()) < 0
		and PhotoCapture.exif_orientation(sent) == 1, "...without EXIF or location (the browser turned it upright)")
	await _shot("phone_photo_waiting_390x844")
	var dlg: Variant = PV.requests.approve("portrait:" + str(rows[0]["id"]))
	dlg = PV.hub.portraits.job_of(str(rows[0]["id"])).get("dialog")
	var t0 := Time.get_ticks_msec()
	while dlg.panel.blocker() != "" and Time.get_ticks_msec() - t0 < 8000:
		await process_frame
	dlg.panel.attest_check.button_pressed = true
	await mock.call("scenario", "png", _png_file())
	dlg.panel.approve(true)
	check(dlg.panel.generate() == OK, "the DM confirms 18+, approves the price and generates (mock)")
	check(await b.wait("__app.me.portrait && __app.me.portrait.state === 'ready'", 20.0), "the phone follows: the DM looks at it")
	dlg.panel.use_token()
	PV.hub.portraits.send_draft(str(rows[0]["id"]))
	check(await b.wait("!!document.getElementById('photo-draft') && document.getElementById('photo-draft').naturalWidth > 0", 10.0), "the draft reaches the phone")
	await _shot("phone_photo_review_390x844")
	await b.eval("document.getElementById('photo-accept').click(); true")
	check(await b.wait("document.querySelector('#photo .pbody').textContent.indexOf('Your new token is on the table.') >= 0", 10.0)
		and not str(await _text("#toasts")).contains("Your new token"), "accepted on the phone: the photo screen says so (no toast over it)")
	var rec := CharacterStore.load_record(cid)["data"] as Dictionary
	check(Coerce.to_str(rec.get("sprite"), "").begins_with("pc_") and pc.token_path.get_file() == rec["sprite"], "the character and its token have the new art")
	check(await b.wait("!!document.querySelector('#sheet img.portrait') && document.querySelector('#sheet img.portrait').src.indexOf('/portrait/') >= 0", 8.0),
		"the sheet shows the accepted portrait")
	await _shot("phone_photo_done_390x844")
	await b.eval("(function(){var c=document.querySelector('#photo .pbody button');if(c)c.click();return true;})()")
	check(await b.wait("document.getElementById('photo').classList.contains('hidden')", 3.0), "Close: back to the sheet")
	check(await b.wait("!!document.getElementById('photo-remove')", 5.0), "the sheet offers \"Remove my AI token\"")
	await _click("#photo-remove")
	check(await _sheet_open() and str(await _text("#rollsheet")).contains("55 days"), "...which says what happens")
	await _click("#photo-remove-go")
	var t1 := Time.get_ticks_msec()
	while PV.requests.waiting().is_empty() and Time.get_ticks_msec() - t1 < 5000:
		await process_frame
	var wr: Array = PV.requests.waiting()
	check(wr.size() == 1 and wr[0]["kind"] == "portrait_removal" and await b.wait("document.getElementById('sheet').textContent.indexOf('withdrew your consent') >= 0", 5.0),
		"withdrawn: the DM is asked to delete the token, the phone says so")
	PV.requests.deny(str(wr[0]["id"]))
	mock.call("stop")


func _test_lobby() -> void:
	section("a phone without a link picks a character")
	PV.repair_seat(str(rows[2]["id"]))   # its link is new and unused
	await b.command("restart")
	var r: Dictionary = await b.command("open", {"url": "http://127.0.0.1:%d/play" % PV.get_port(), "width": 390, "height": 844,
		"profile_dir": base.path_join("chrome2")}, 40000)
	check(r.get("ok", false) and await b.wait("!document.getElementById('lobby').classList.contains('hidden') && document.querySelectorAll('#lobby button').length >= 1", 10.0),
		"the lobby lists the free characters")
	var name := str(S.characters.creature_for(str(rows[2]["character_id"])).name)
	await _shot("phone_lobby_390x844")
	check(await b.wait("document.querySelectorAll('#lobby button.pick img:not(.hidden)').length >= 1", 5.0), "each choice shows its token (names repeat)")
	await b.eval("(function(){var l=document.querySelectorAll('#lobby button.pick');for(var i=0;i<l.length;i++){if(l[i].querySelector('.nm').textContent===%s){l[i].click();return true;}}return false;})()" % JSON.stringify(name))
	check(await b.wait("document.getElementById('lobby').textContent.indexOf('Waiting for the DM') >= 0", 5.0), "picked: waiting for the DM")
	var t0 := Time.get_ticks_msec()
	while PV.requests.waiting().is_empty() and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	PV.requests.deny(str(PV.requests.waiting()[0]["id"]))
	check(await b.wait("document.getElementById('lobby').textContent.indexOf('said no') >= 0 && document.querySelectorAll('#lobby button.pick').length >= 1", 5.0),
		"denied: the phone says so and lists the characters again")
	await b.eval("location.reload(); true")
	check(await b.wait("document.querySelectorAll('#lobby button.pick').length >= 1", 10.0), "a fresh page may ask again")
	await b.eval("(function(){var l=document.querySelectorAll('#lobby button.pick');for(var i=0;i<l.length;i++){if(l[i].querySelector('.nm').textContent===%s){l[i].click();return true;}}return false;})()" % JSON.stringify(name))
	t0 = Time.get_ticks_msec()
	while PV.requests.waiting().is_empty() and Time.get_ticks_msec() - t0 < 5000:
		await process_frame
	var w: Array = PV.requests.waiting()
	check(w.size() == 1 and w[0]["kind"] == "claim" and str(w[0]["text"]).contains("(127.0.0.1) wants to play " + name), "the DM sees the phone asking: %s" % str(w))
	PV.requests.approve(str(w[0]["id"]))
	check(await b.wait("__app.welcome && __app.welcome.role === 'player' && document.getElementById('lobby').classList.contains('hidden')", 10.0),
		"allowed: the phone plays the character")
	check(await b.eval("location.hash === '#k=' + localStorage.getItem('itp.k')") == true and str(await b.eval("localStorage.getItem('itp.k')")) == str(PV.seats.get_seat(str(rows[2]["id"]))["token"]),
		"the address now holds the key (a bookmark keeps it)")


func _test_console() -> void:
	section("the browser console")
	var errors := []
	for l in await b.logs():
		var s := str(l)
		if s.begins_with("exception") or s.begins_with("console.error") or s.contains("Content Security Policy") or s.contains("Refused to"):
			errors.append(s)
	check(errors.is_empty(), "no JavaScript errors and no CSP violations (%s)" % str(errors))


## What a phone's camera stores: 1200×1600 upright, kept sideways with EXIF orientation 6 and a GPS-like segment.
func _camera_jpeg() -> PackedByteArray:
	var up: Image = Fx.sticker(900, Color(0.45, 0.55, 0.62), false)["image"]
	up.resize(1200, 1600)
	var jpg: PackedByteArray = Fx.jpeg_with_orientation(Fx.stored_for_orientation(up, 6), 6, false)
	var gps := "GPSLatitude 46.05N GPSLongitude 14.50E".to_ascii_buffer()
	var seg := PackedByteArray([0xFF, 0xE2, (gps.size() + 2) >> 8, (gps.size() + 2) & 0xFF])
	seg.append_array(gps)
	var first := 4 + (jpg[4] << 8 | jpg[5])
	var out := jpg.slice(0, first)
	out.append_array(seg)
	out.append_array(jpg.slice(first))
	return out


func _png_file() -> String:
	var p := sandbox_abs("phone_e2e/model_output.png")
	if not FileAccess.file_exists(p):
		DirAccess.make_dir_recursive_absolute(p.get_base_dir())
		(Fx.sticker(256, PortraitPrompts.KEY_GREEN, false)["image"] as Image).save_png(p)
	return p
