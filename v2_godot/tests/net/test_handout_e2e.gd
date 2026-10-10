extends "res://tests/lib/assertions.gd"

## Handouts in a real headless Chromium: a picture shown to everyone opens on the phone (390x844) at once, a letter for
## one player opens on that phone, both stay in the Handouts tab until the DM stops them, several shown within one second
## are listed newest first; the TV (1280x720) shows the one for everyone and never the letter, a long read-aloud text
## fits the screen and a longer one scrolls by itself; no JavaScript error or CSP violation. Screenshots go to the
## sandbox, or to $DND_SHOTS. Skipped (with a note) without chromium or python websockets.
## Run: godot --headless --path . -s res://tests/net/test_handout_e2e.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const Driver := preload("res://tests/net/browser_driver.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18980
const LETTER := "Mira,\n\nThe goblins took the north road. Meet us at the inn by the old mill before the next moon.\n\n— G."

var S: Node
var PV: Node
var base := ""
var shots := ""
var b: RefCounted
var seat_a := ""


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
		await _test_phone()
		await _test_tv()
		await _test_tv_long()
		await _test_console()
	await b.stop()
	PV.handouts.stop_all()
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	print("  screenshots in ", shots)
	finish()


func _setup() -> void:
	base = Fixture.build(self, "handout_e2e", false)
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
	check(PV.start(PORT) == OK, "the player view runs")
	for r: Dictionary in PV.get_seat_rows():
		if not r.get("missing", false):
			seat_a = str(r["id"])
			S.encounter.update_creature(str(r["creature_id"]), {"name": "Mira"})
			break


## A picture handout: a region map with a dark frame (a copy of the library map, scaled).
func _picture() -> String:
	var img := Image.create(1000, 698, false, Image.FORMAT_RGB8)
	img.fill(Color(0.18, 0.12, 0.06))
	img.fill_rect(Rect2i(10, 10, 980, 678), Color(0.85, 0.7, 0.4))
	var map := Image.load_from_file(base.path_join("map_library").path_join(MAP))
	map.convert(Image.FORMAT_RGB8)
	map.resize(972, 670)
	img.blit_rect(map, Rect2i(0, 0, 972, 670), Vector2i(14, 14))
	var path := base.path_join("region.jpg")
	img.save_jpg(path, 0.9)
	return path


func _shot(name: String) -> void:
	var p := shots.path_join(name + ".png")
	var r: Dictionary = await b.command("shot", {"path": p})
	check(r.get("ok", false) and FileAccess.file_exists(p), "screenshot %s.png" % name)


func _test_phone() -> void:
	section("the phone (390x844)")
	var link: String = PV.join_link(seat_a, "http://127.0.0.1:%d/" % PV.get_port())
	var r: Dictionary = await b.command("open", {"url": link, "width": 390, "height": 844, "profile_dir": base.path_join("chrome")}, 40000)
	check(r.get("ok", false) and await b.wait("window.__app && __app.welcome && __app.me && __board.mapLoaded", 15.0), "the phone joined")
	check(await b.eval("document.getElementById('tab-handouts').classList.contains('hidden')") == true, "no handout yet: no Handouts tab")
	PV.handouts.show({"id": "h_region", "title": "Map of the region", "text": ""}, _picture(), PackedStringArray(), "camp")
	check(await b.wait(("(function(){var h=document.getElementById('handout'),i=h.querySelector('img');return !h.classList.contains('hidden')"
		+ "&&i&&i.complete&&i.naturalWidth===1000;})()"), 10.0), "a picture for everyone opens at once, loaded from its address")
	check(str(await b.eval("document.querySelector('#handout h2').textContent")) == "Map of the region", "its title")
	await create_timer(0.3).timeout
	await _shot("phone_handout_picture_390x844")
	await b.eval("document.querySelector('#handout .close').click(); true")
	check(await b.wait("document.getElementById('handout').classList.contains('hidden') && !document.getElementById('tab-handouts').classList.contains('hidden')"
		+ " && document.getElementById('ho-badge').classList.contains('hidden')", 5.0), "closed: it waits in the Handouts tab (seen, no badge)")
	PV.handouts.show({"id": "h_letter", "title": "A letter, sealed", "text": LETTER}, "", PackedStringArray([seat_a]), "camp")
	check(await b.wait("!document.getElementById('handout').classList.contains('hidden') && !!document.querySelector('#handout .htext')", 10.0),
		"a letter for this player opens")
	check(str(await b.eval("document.querySelector('#handout .htext').textContent")) == LETTER, "…with its text as written (line breaks kept)")
	await create_timer(0.3).timeout
	await _shot("phone_handout_letter_390x844")
	await b.eval("document.querySelector('#handout .close').click(); true")
	await b.eval("document.querySelector('#tabs button[data-tab=handouts]').click(); true")
	check(await b.wait("document.getElementById('pane-handouts').classList.contains('active') && document.querySelectorAll('#handouts .hcard').length === 2", 5.0),
		"the Handouts tab lists both, newest first")
	check(str(await b.eval("document.querySelector('#handouts .hcard .t').textContent")) == "A letter, sealed", "the letter on top")
	await _shot("phone_handouts_tab_390x844")
	PV.handouts.stop_handout("h_letter", "camp")
	check(await b.wait("document.querySelectorAll('#handouts .hcard').length === 1", 5.0), "the DM stops the letter: it leaves the phone")
	for i in range(1, 4):
		PV.handouts.show({"id": "h_clue%d" % i, "title": "Clue %d" % i, "text": "clue"}, "", PackedStringArray(), "camp")
	check(await b.wait("document.querySelectorAll('#handouts .hcard').length === 4", 5.0), "three clues within one second")
	var order: Variant = await b.eval("Array.prototype.map.call(document.querySelectorAll('#handouts .hcard .t'), function (e) { return e.textContent; }).join(',')")
	check(str(order) == "Clue 3,Clue 2,Clue 1,Map of the region", "…listed newest first (%s)" % str(order))
	for i in range(1, 4):
		PV.handouts.stop_handout("h_clue%d" % i, "camp")
	await b.wait("document.querySelectorAll('#handouts .hcard').length === 1", 5.0)
	await b.eval("document.querySelector('#handout .close') && document.querySelector('#handout .close').click(); true")


func _test_tv() -> void:
	section("the TV (1280x720)")
	await b.command("open", {"url": "http://127.0.0.1:%d/tv" % PV.get_port(), "width": 1280, "height": 720})
	check(await b.wait(("(function(){var h=document.getElementById('handout'),i=h.querySelector('img');return document.body.classList.contains('tv')"
		+ "&&!h.classList.contains('hidden')&&i&&i.complete&&i.naturalWidth===1000;})()"), 10.0), "the TV shows the picture for everyone")
	PV.handouts.show({"id": "h_letter2", "title": "For Mira only", "text": "secret"}, "", PackedStringArray([seat_a]), "camp")
	await create_timer(0.8).timeout
	check(await b.eval("__app.handouts.length === 1 && document.body.textContent.indexOf('For Mira only') < 0") == true, "a letter for one player never reaches the TV")
	var fits: Variant = await b.eval("(function(){var i=document.querySelector('#handout img').getBoundingClientRect();return i.bottom<=innerHeight&&i.right<=innerWidth;})()")
	check(fits == true, "the picture fits the screen")
	await _shot("tv_handout_1280x720")
	PV.handouts.stop_all()
	check(await b.wait("document.getElementById('handout').classList.contains('hidden')", 5.0), "stopped: the TV shows the table again")


## A text of [param n] characters in paragraphs.
static func _prose(n: int) -> String:
	var words := "The road north climbs past the old watchtower where the ravens nest and the wind never stops howling".split(" ")
	var out := ""
	var i := 0
	while out.length() < n:
		out += words[i % words.size()] + (" " if i % 23 != 22 else ".\n\n")
		i += 1
	return out.left(n)


func _test_tv_long() -> void:
	section("the TV (1280x720): long read-aloud texts")
	var fit := "(function(){var b=document.querySelector('#handout .hbody'),t=document.querySelector('#handout .htext');" \
		+ "return b&&t?JSON.stringify({over:b.scrollHeight-b.clientHeight,font:parseFloat(t.style.fontSize||getComputedStyle(t).fontSize)," \
		+ "bottom:t.getBoundingClientRect().bottom,top:b.scrollTop,vh:innerHeight}):'';})()"
	PV.handouts.show({"id": "ra:01 A/01 B:0", "title": "Arriving at Pebbleford", "text": _prose(1200)}, "", PackedStringArray(), "camp")
	check(await b.wait("!document.getElementById('handout').classList.contains('hidden') && !!document.querySelector('#handout .htext')", 10.0),
		"the TV shows a read-aloud text of 1200 characters")
	await create_timer(0.4).timeout
	var m: Variant = JSON.parse_string(str(await b.eval(fit)))
	var d: Dictionary = m if typeof(m) == TYPE_DICTIONARY else {}
	check(not d.is_empty() and float(d["over"]) <= 1.0 and float(d["font"]) >= 16.0 and float(d["bottom"]) <= float(d["vh"]),
		"it fits the screen in a smaller type, nothing cut off (%s)" % str(d))
	await _shot("tv_long_read_aloud_1280x720")
	PV.handouts.show({"id": "ra:01 A/01 B:1", "title": "The whole chapter", "text": _prose(4000)}, "", PackedStringArray(), "camp")
	check(await b.wait("(function(){var t=document.querySelector('#handout h2');return !!t&&t.textContent==='The whole chapter';})()", 10.0),
		"4000 characters: the newest text for everyone")
	check(await b.wait("document.querySelector('#handout .hbody').scrollTop > 20", 10.0), "too long even then: it scrolls by itself")
	m = JSON.parse_string(str(await b.eval(fit)))
	d = m if typeof(m) == TYPE_DICTIONARY else {}
	check(not d.is_empty() and float(d["font"]) == 16.0, "…at the smallest type that is still read across a table (%s)" % str(d))
	PV.handouts.stop_all()
	check(await b.wait("document.getElementById('handout').classList.contains('hidden') && !__app.tvScroll", 5.0), "stopped: the scrolling ends")


func _test_console() -> void:
	section("the browser console")
	var errors := []
	for l in await b.logs():
		var s := str(l)
		if s.begins_with("exception") or s.begins_with("console.error") or s.contains("Content Security Policy") or s.contains("Refused to"):
			errors.append(s)
	check(errors.is_empty(), "no JavaScript errors and no CSP violations (%s)" % str(errors))
