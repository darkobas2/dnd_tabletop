extends "res://tests/lib/assertions.gd"

## Seats and their pieces without a server: SeatRegistry (one seat per character, 128-bit base64url tokens, lookups,
## re-pair, removal, labels, device limits, the file kept at 0600 and read back, a corrupt or hand-edited file, a file
## that cannot be written), the token buckets of the rate limits, the printable join cards (escaped text, QR codes, a
## private file), the phone's refusals and rolls (PlayerActions) and who may connect (LAN only, D30).
## Run: godot --headless --path . -s res://tests/net/test_seats.gd

const PRIVATE := 384 # 0600


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	_test_registry()
	_test_file()
	_test_buckets()
	_test_cards()
	_test_actions()
	_test_lan_peers()
	reset_sandbox()
	finish()


func _registry(name: String) -> SeatRegistry:
	var r := SeatRegistry.new()
	r.path = sandbox_abs(name)
	return r


func _test_registry() -> void:
	section("seats and tokens")
	var r := _registry("seats/a.json")
	var changed := [0]
	r.changed.connect(func() -> void: changed[0] += 1)
	check(r.list().is_empty() and r.size() == 0, "a missing file is an empty registry")
	var a := r.ensure("c_aaaaaaaa", "Mira")
	var b := r.ensure("c_bbbbbbbb", "Thorin")
	check(str(a["id"]).begins_with("s_") and str(a["id"]).length() == 8 and a["id"] != b["id"], "seat ids s_ + 6 hex (%s, %s)" % [a["id"], b["id"]])
	check(changed[0] == 2 and r.size() == 2, "each new seat is announced and saved")
	var again := r.ensure("c_aaaaaaaa", "Mira")
	check(again["id"] == a["id"] and again["token"] == a["token"] and r.size() == 2, "one seat per character: ensure() finds the existing one")
	check(r.ensure("c_aaaaaaaa", "Mira the Bold")["name"] == "Mira the Bold", "...and keeps its display name current")
	check(a["player_label"] == "" and r.ensure("c_aaaaaaaa", "Mira the Bold", "Ana")["player_label"] == "",
		"a seat without a player name keeps its label (the DM types it)")
	var sera := r.ensure("c_cccccccc", "Sera", " Bo\u0007 ")
	check(sera["player_label"] == "Bo" and r.size() == 3, "a new seat is labelled with the character's player")
	r.remove(str(sera["id"]))
	var t := str(a["token"])
	check(t.length() == 22 and SeatRegistry.is_token_shaped(t) and not t.contains("=") and not t.contains("+") and not t.contains("/"),
		"the token is 22 characters of base64url (128 bits): %s" % t)
	var many := {}
	for i in 200:
		many[SeatRegistry.new_token()] = true
	check(many.size() == 200, "200 new tokens are all different")
	check(r.find_by_token(t)["id"] == a["id"] and r.find_by_token(str(b["token"]))["id"] == b["id"], "a token finds its seat")
	for bad in ["", "x", t.substr(0, 21), t.substr(0, 21) + ("A" if not t.ends_with("A") else "B"), t + "A", t.to_upper() if t.to_upper() != t else t.to_lower(), "../../../../etc/passwd/xx", "aaaaaaaaaaaaaaaaaaaaa\n"]:
		check(r.find_by_token(bad).is_empty(), "a wrong token finds nothing (%s)" % bad.c_escape())
	check(not SeatRegistry.is_token_shaped("abcdefghijklmnopqrstu=") and not SeatRegistry.is_token_shaped("abcdefghijklmnopqrstué"),
		"padding and other characters are not token-shaped")
	check(not r.list()[0].is_empty() and r.list()[0] is Dictionary, "list() hands out copies")
	var copy := r.get_seat(str(a["id"]))
	copy["token"] = "changed"
	check(r.get_seat(str(a["id"]))["token"] == t, "changing a copy changes nothing")
	r.note_joined(str(a["id"]))
	var joined := r.get_seat(str(a["id"]))
	check(joined["paired"] == true and str(joined["last_seen"]).ends_with("Z"), "a joined device marks the seat paired, last seen now (UTC)")
	var new_token := r.rotate(str(a["id"]))
	check(new_token != t and SeatRegistry.is_token_shaped(new_token), "re-pair makes a new token")
	check(r.find_by_token(t).is_empty() and r.find_by_token(new_token)["id"] == a["id"], "...the old one stops working, the new one finds the seat")
	check(r.get_seat(str(a["id"]))["paired"] == false, "...and the seat waits for a phone again")
	check(r.rotate("s_nope00") == "", "re-pairing an unknown seat does nothing")
	r.set_label(str(a["id"]), "  Ana\u0007 <b>the\nplayer</b> who has a very long name indeed, really  ")
	var label := str(r.get_seat(str(a["id"]))["player_label"])
	check(label.length() <= SeatRegistry.MAX_LABEL and not label.contains("\n") and not label.contains("\u0007") and label.begins_with("Ana <b>the"),
		"labels lose control characters and are cut to %d characters: %s" % [SeatRegistry.MAX_LABEL, label])
	r.set_max_devices(str(a["id"]), 7)
	check(r.get_seat(str(a["id"]))["max_devices"] == 2, "at most two devices")
	r.set_max_devices(str(a["id"]), 0)
	check(r.get_seat(str(a["id"]))["max_devices"] == 1, "at least one")
	r.set_locked(str(b["id"]), true)
	check(r.get_seat(str(b["id"]))["locked"] == true, "a seat can be paused")
	check(r.seat_for_character("c_bbbbbbbb")["id"] == b["id"] and r.seat_for_character("c_none").is_empty(), "seat_for_character")
	check(r.remove(str(b["id"])) and r.find_by_token(str(b["token"])).is_empty() and r.size() == 1, "removing a seat revokes its token")
	check(not r.remove(str(b["id"])), "...once")
	check(r.ensure("", "x").is_empty(), "no seat without a character")


func _test_file() -> void:
	section("the seats file")
	var path := sandbox_abs("seats/b.json")
	var r := _registry("seats/b.json")
	var a := r.ensure("c_11111111", "Mira")
	r.ensure("c_22222222", "Thorin")
	r.set_label(str(a["id"]), "Ana")
	check(FileAccess.file_exists(path), "written at once")
	check(FileAccess.get_unix_permissions(path) & 511 == PRIVATE, "only its owner may read it (0600, mode %o)" % (FileAccess.get_unix_permissions(path) & 511))
	var data: Variant = JSON.parse_string(read_text(path))
	check(data is Dictionary and data["format"] == SeatRegistry.FORMAT and (data["seats"] as Array).size() == 2, "format %s with both seats" % SeatRegistry.FORMAT)
	var tmp_left := false
	for f in DirAccess.get_files_at(path.get_base_dir()):
		tmp_left = tmp_left or f.ends_with(".tmp")
	check(not tmp_left, "no temporary file left behind")
	var r2 := _registry("seats/b.json")
	check(r2.size() == 2 and r2.find_by_token(str(a["token"]))["player_label"] == "Ana", "read back: the same seats and tokens")
	FileAccess.set_unix_permissions(path, 420)
	r2.load_file()
	check(FileAccess.get_unix_permissions(path) & 511 == PRIVATE, "a file someone made readable is made private again on load")
	# a hand-edited file: a duplicate character, a seat without a valid token, a broken entry
	var seats: Array = data["seats"]
	var dup: Dictionary = (seats[0] as Dictionary).duplicate()
	dup["id"] = "s_dddddd"
	dup["token"] = SeatRegistry.new_token()
	var bad: Dictionary = (seats[1] as Dictionary).duplicate()
	bad["id"] = "s_eeeeee"
	bad["character_id"] = "c_33333333"
	bad["token"] = "short"
	seats.append_array([dup, bad, "junk", {"id": "x"}])
	write_text(path, JSON.stringify(data))
	var r3 := _registry("seats/b.json")
	check(r3.size() == 2 and r3.get_seat("s_dddddd").is_empty() and r3.get_seat("s_eeeeee").is_empty(),
		"a hand-edited file: duplicates, bad tokens and junk are skipped (%d seats)" % r3.size())
	write_text(path, "{ not json")
	var r4 := SeatRegistry.new()
	r4.path = path
	var failures: Array = []
	r4.failed.connect(func(m: String) -> void: failures.append(m))
	check(r4.load_file() == ERR_FILE_CORRUPT and r4.size() == 0 and r4.last_error.contains("corrupt"), "a corrupt file: an error and an empty registry")
	check(failures.size() == 1 and str(failures[0]).contains("every phone needs a new link"), "...announced for the DM: %s" % str(failures))
	var kept := ""
	for f in DirAccess.get_files_at(path.get_base_dir()):
		if f.begins_with("b.json.corrupt-"):
			kept = path.get_base_dir().path_join(f)
	check(kept != "" and read_text(kept) == "{ not json" and FileAccess.get_unix_permissions(kept) & 511 == PRIVATE,
		"...the corrupt file is kept aside, private (%s)" % kept.get_file())
	r4.ensure("c_44444444", "New")
	check(_registry("seats/b.json").size() == 1, "...and a new file starts")
	var blocked := sandbox_abs("seats/not_a_dir")
	write_text(blocked, "a file where the folder should be")
	var r5 := SeatRegistry.new()
	r5.path = blocked.path_join("seats.json")
	var save_failures: Array = []
	r5.failed.connect(func(m: String) -> void: save_failures.append(m))
	r5.ensure("c_55555555", "Lost")
	check(save_failures.size() == 1 and str(save_failures[0]).contains("could not be saved"), "a file that cannot be written is announced: %s" % str(save_failures))


func _test_buckets() -> void:
	section("token buckets")
	var b := TokenBucket.new(2.0, 6.0)
	var n := 0
	for i in 10:
		if b.take(1000):
			n += 1
	check(n == 6, "a burst of 6 at once")
	check(not b.take(1100) and b.take(1500), "then 2 per second: none after 0.1 s, one after 0.5 s")
	check(b.available(100000) == 6.0, "never more than the burst")
	var c := TokenBucket.new(10.0, 30.0)
	n = 0
	for i in 100:
		if c.take(5000 + i * 10):
			n += 1
	check(n >= 38 and n <= 41, "10/s with a burst of 30: about 39 of 100 messages in one second pass (%d)" % n)


func _test_cards() -> void:
	section("join cards")
	var cards: Array[Dictionary] = [{"name": "<script>alert(1)</script> & Mira", "player": "Ana \"the\" <b>", "url": "http://192.168.1.20:8080/play#k=abcdefghijklmnopqrstuv"},
		{"name": "Thorin", "player": "", "url": "http://192.168.1.20:8080/play#k=ABCDEFGHIJKLMNOPQRSTUV"}]
	var html := JoinCards.html(cards)
	check(not html.contains("<script>alert") and html.contains("&lt;script&gt;alert(1)&lt;/script&gt; &amp; Mira"), "names are escaped")
	check(html.contains("Player: Ana &quot;the&quot; &lt;b&gt;") and not html.contains("<b>"), "...and so are player labels")
	check(html.count("<section class=\"card\">") == 2 and html.count("<svg") == 2, "one card with a QR code per seat")
	check(html.contains("play#k=abcdefghijklmnopqrstuv") and html.contains("2 cards"), "the link is printed as text too")
	check(not html.contains("Player: </p>"), "no empty player line")
	var svg := JoinCards.qr_svg("http://192.168.1.20:8080/play#k=abcdefghijklmnopqrstuv")
	var q := QrCode.encode("http://192.168.1.20:8080/play#k=abcdefghijklmnopqrstuv")
	check(int(q["version"]) == 4 and svg.contains("viewBox=\"0 0 41 41\""), "a join link is a version-4 QR code (33 modules + quiet zone)")
	var dark := 0
	for m in (q["modules"] as PackedByteArray):
		dark += m
	var area := 0
	var rx := RegEx.create_from_string("h(\\d+)v1")
	for mm in rx.search_all(svg):
		area += int(mm.get_string(1))
	check(area == dark, "the SVG paths cover exactly the dark modules (%d)" % dark)
	var art := sandbox_abs("art.png")
	var big := Image.create(300, 200, false, Image.FORMAT_RGBA8)
	big.fill(Color.ORANGE)
	big.save_png(art)
	var data := JoinCards.image_data(art)
	var back := Image.new()
	back.load_png_from_buffer(Marshalls.base64_to_raw(data.trim_prefix("data:image/png;base64,")))
	check(data.begins_with("data:image/png;base64,") and back.get_width() == JoinCards.IMAGE_PX and back.get_height() == 64,
		"the token art goes on the card as a small PNG (%dx%d)" % [back.get_width(), back.get_height()])
	check(JoinCards.image_data(sandbox_abs("none.png")) == "" and JoinCards.image_data("") == "", "...nothing when there is no art")
	var with_art: Array[Dictionary] = [{"name": "A", "player": "", "url": "http://x/play#k=1", "image": data},
		{"name": "B", "player": "", "url": "http://x/play#k=2", "image": "javascript:alert(1)"}]
	var html2 := JoinCards.html(with_art)
	check(html2.count("<img class=\"art\"") == 1 and not html2.contains("javascript:"), "only PNG data URIs become images")
	var path := JoinCards.write(cards, sandbox_abs("join_cards.html"))
	check(path != "" and read_text(path) == html and FileAccess.get_unix_permissions(path) & 511 == PRIVATE, "written for its owner only (0600)")


func _test_actions() -> void:
	section("phone actions without a table")
	var no_enc := PlayerActions.move(null, "x", {"id": "x", "cell": [1, 1]}, false, false)
	check(not no_enc["ok"] and no_enc["code"] == "no_map", "a move without a map is refused")
	check(PlayerActions.move(null, "x", {"id": "x", "cell": [1, 1]}, false, true)["code"] == "locked", "a paused seat is refused first")
	var rec := CharacterRecord.create("c_12345678", {"name": "Mira", "classes": [{"id": "wizard", "subclass": "", "level": 3}]})
	rec["abilities"] = {"base": {"STR": 8, "DEX": 14, "CON": 12, "INT": 16, "WIS": 13, "CHA": 10}, "increases": []}
	rec["proficiencies"] = {"skills": ["arcana", "perception"], "expertise": [], "saves": ["INT", "WIS"]}
	var m := CharacterModel.new(rec)
	var r := PlayerActions.roll({"check": {"kind": "skill", "key": "perception"}, "vis": "public"}, rec, null, false)
	check(r["ok"] and r["label"] == "Perception" and r["expr"] == "1d20+%d" % m.skill_bonus("perception"), "a skill check uses the sheet's bonus: %s" % r["expr"])
	r = PlayerActions.roll({"check": {"kind": "save", "key": "INT"}, "adv": "adv", "vis": "dm"}, rec, null, false)
	check(r["ok"] and r["expr"] == "2d20kh1+%d" % m.save_bonus("INT") and r["vis"] == "dm", "a save with Advantage: %s" % r["expr"])
	r = PlayerActions.roll({"check": {"kind": "ability", "key": "STR"}, "adv": "dis"}, rec, null, false)
	check(r["ok"] and r["expr"] == "2d20kl1-1" and r["label"] == "Strength check", "an ability check with Disadvantage: %s" % r["expr"])
	r = PlayerActions.roll({"check": {"kind": "attack", "key": "wizard"}}, rec, null, false)
	check(r["ok"] and r["expr"] == "1d20+%d" % m.spell_attack_bonus("wizard"), "a spell attack: %s" % r["expr"])
	r = PlayerActions.roll({"check": {"kind": "save", "key": "WIS"}, "manual": {"d20": 14}}, rec, null, false)
	check(r["ok"] and r["total"] == 14 + m.save_bonus("WIS") and r["manual"] and r["detail"] == "real d20: 14", "a real d20 gets the sheet's bonus: %d" % r["total"])
	r = PlayerActions.roll({"check": {"kind": "skill", "key": "arcana"}, "manual": {"d20": 20}}, rec, null, false)
	check(r["crit"] and not r["fumble"], "a real natural 20 is a critical")
	r = PlayerActions.roll({"expr": "2d6+1", "manual": {"total": 9}}, rec, null, false)
	check(r["ok"] and r["total"] == 9 and r["expr"] == "2d6+1" and r["detail"] == "real dice", "real dice: the total as typed")
	check(PlayerActions.roll({"expr": "2d6+1", "manual": {"total": 3}}, rec, null, false)["ok"] and PlayerActions.roll({"expr": "2d6+1", "manual": {"total": 13}}, rec, null, false)["ok"],
		"...anything those dice can roll (2d6+1: 3 to 13)")
	check(PlayerActions.roll({"expr": "", "manual": {"total": 42}}, rec, null, false)["ok"], "...any total when no dice are named")
	r = PlayerActions.roll({"expr": "4d6kh3"}, {}, null, false)
	check(r["ok"] and r["total"] >= 3 and r["total"] <= 18 and r["expr"] == "4d6kh3", "a free expression needs no sheet")
	var refused := {
		"bad_vis": [{"expr": "1d20", "vis": "self"}, {"expr": "1d20", "vis": "blind"}],
		"bad_expr": [{"expr": "1d20;drop"}, {"expr": ""}, {"expr": "1d20+" + "1".repeat(80)}, {"expr": "1000d6"}],
		"bad_check": [{"check": {"kind": "skill", "key": "lockpicking"}}, {"check": {"kind": "save", "key": "LUCK"}}, {"check": {"kind": "fly"}}],
		"not_available": [{"check": {"kind": "death"}}, {"check": {"kind": "hit_die", "key": "d6"}}],
		"bad_request": [{"check": "perception"}, {"check": {"kind": "skill", "key": "arcana"}, "manual": {"d20": 21}},
			{"check": {"kind": "skill", "key": "arcana"}, "manual": {"d20": 2.5}}, {"expr": "1d6", "manual": {"total": 99999}}, {"expr": "1d6", "manual": 5}],
		"bad_total": [{"expr": "1d6", "manual": {"total": 999}}, {"expr": "2d6+1", "manual": {"total": 2}}, {"expr": "2d6+1", "manual": {"total": 14}},
			{"expr": "4d6kh3", "manual": {"total": 19}}, {"check": {"kind": "skill", "key": "arcana"}, "manual": {"total": 60}}],
	}
	for code: String in refused:
		for msg: Dictionary in refused[code]:
			var res := PlayerActions.roll(msg, rec, null, false)
			check(not res["ok"] and res["code"] == code and str(res["msg"]) != "", "%s -> %s" % [JSON.stringify(msg).left(70), code])
	check(PlayerActions.roll({"check": {"kind": "skill", "key": "arcana"}}, {}, null, false)["code"] == "no_sheet", "a check needs the sheet")
	check(PlayerActions.roll({"expr": "1d20"}, rec, null, true)["code"] == "locked", "a paused seat cannot roll")
	# 2014 Exhaustion: Disadvantage on checks from level 1, on saves from level 3; 2024: -2 per level
	var old := CharacterRecord.create("c_87654321", {"name": "Old", "ruleset": "srd-5.1", "classes": [{"id": "fighter", "subclass": "", "level": 2}]})
	old["state"]["exhaustion"] = 1
	check(PlayerActions.roll({"check": {"kind": "skill", "key": "athletics"}}, old, null, false)["expr"].begins_with("2d20kl1"), "2014 Exhaustion 1: checks at Disadvantage")
	check(PlayerActions.roll({"check": {"kind": "save", "key": "STR"}}, old, null, false)["expr"].begins_with("1d20"), "...saves not yet")
	check(PlayerActions.roll({"check": {"kind": "skill", "key": "athletics"}, "adv": "adv"}, old, null, false)["expr"].begins_with("1d20"), "Advantage and Disadvantage cancel out")
	rec["state"]["exhaustion"] = 2
	var m2 := CharacterModel.new(rec)
	check(PlayerActions.roll({"check": {"kind": "skill", "key": "perception"}}, rec, null, false)["expr"] == "1d20%+d" % (m2.skill_bonus("perception") - 4) if m2.skill_bonus("perception") != 4 else "1d20",
		"2024 Exhaustion 2: -4 to D20 Tests")
	check(PlayerActions.log_text("Mira", {"label": "Perception", "expr": "1d20+5", "total": 19, "vis": "dm", "manual": true, "detail": "real d20: 14"})
		== "Mira: Perception 1d20+5 = 19 (real d20: 14) — DM only", "the DM's log line names the roll, the real die and the visibility")


func _test_lan_peers() -> void:
	section("LAN only (D30)")
	for ip in ["127.0.0.1", "127.8.9.10", "10.0.0.7", "192.168.1.40", "172.16.0.1", "172.31.255.254", "169.254.3.4",
			"100.64.0.1", "100.127.255.1", "::1", "::ffff:192.168.1.40", "fd12:3456::1", "fc00::5", "fe80::1%wlan0", "FE80::abcd"]:
		check(PlayerViewGuard.is_lan_peer(ip), "%s may connect" % ip)
	for ip in ["8.8.8.8", "172.15.0.1", "172.32.0.1", "192.169.1.1", "100.63.0.1", "100.128.0.1", "1.2.3.4", "2001:db8::1",
			"::ffff:8.8.8.8", "", "not an ip", "11.0.0.1"]:
		check(not PlayerViewGuard.is_lan_peer(ip), "%s is refused" % (ip if ip != "" else "(empty)"))
	var g := PlayerViewGuard.new()
	g.address_source = func() -> Array: return ["192.168.1.5", "2a02:8388:1:2::10", "fe80::1", "::1"]
	for ip in ["2a02:8388:1:2::5", "2A02:8388:0001:0002:aaaa:bbbb:cccc:dddd", "192.168.1.40", "fd00::7"]:
		check(g.allows_peer(ip), "%s may connect: this network (the same /64 as this computer's IPv6 address)" % ip)
	for ip in ["2a02:8388:1:3::5", "2001:db8::1", "8.8.8.8", "::ffff:8.8.8.8", ""]:
		check(not g.allows_peer(ip), "%s is refused by this computer's guard" % (ip if ip != "" else "(empty)"))
	check(PlayerViewGuard.v6_prefix("2a02:8388:1:2::5") == "2a02:8388:1:2" and PlayerViewGuard.v6_prefix("fe80::1") == ""
		and PlayerViewGuard.v6_prefix("10.0.0.1") == "", "the /64 of global IPv6 addresses only")
