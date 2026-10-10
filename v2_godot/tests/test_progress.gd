extends "res://tests/lib/campaign_checks.gd"

## Progress and sessions (ROADMAP §8 progress.json, decisions D35, D36, D39): the in-game calendar, loot and coin splits, quests / NPCs / flags, game sessions
## with their timeline and sessions/NNN <date>.md (Notes and Recap edited by hand are kept), the encounter runs' lines,
## handouts (pictures re-encoded without metadata, in a folder the classic app skips), player versions of maps, the
## store's guards, and V1's own scanner on the result. The phones' side: tests/net/test_handouts.gd; the windows:
## tests/ui/test_progress_ui.gd.

const Fx := preload("res://tests/media/portrait_fixtures.gd")
const PROBE := "res://tests/io/v1_campaign_probe.py"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	_test_calendar()
	_test_loot()
	_test_journal()
	_test_sessions_core()
	_test_clock_offsets()
	_test_tracker_and_file()
	_test_hand_edits()
	_test_run_lines()
	_test_handouts_store()
	_test_player_versions()
	_test_guards()
	_test_v1()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _test_calendar() -> void:
	section("calendar: the DM's months, dates, time passing")
	check(not CampaignCalendar.is_set({}) and CampaignCalendar.format({}) == "No date set", "a campaign starts without a date")
	var greg := {"months": CampaignCalendar.preset_months("gregorian"), "era": "DR"}
	var c := CampaignCalendar.with_date(greg, 1491, 2, 14, 8 * 60)
	check_eq(CampaignCalendar.format(c), "14 March 1491 DR · 08:00 (morning)", "a date in the third month")
	check(int(c["day"]) == 31 + 28 + 14, "stored as the day of the year (%d)" % int(c["day"]))
	var jan31 := CampaignCalendar.with_date(greg, 1491, 0, 31, 23 * 60 + 30)
	check_eq(CampaignCalendar.format(CampaignCalendar.advance(jan31, 60)), "1 February 1491 DR · 00:30 (night)", "an hour later: the next month")
	var dec31 := CampaignCalendar.with_date(greg, 1491, 11, 31, 22 * 60)
	check_eq(CampaignCalendar.format(CampaignCalendar.advance(dec31, 480)), "1 January 1492 DR · 06:00 (morning)", "a long rest into the next year")
	var jan1 := CampaignCalendar.with_date(greg, 1491, 0, 1, 60)
	check_eq(CampaignCalendar.format(CampaignCalendar.advance(jan1, -120)), "31 December 1490 DR · 23:00 (night)", "time going back across a year")
	check_eq(CampaignCalendar.format(CampaignCalendar.advance(jan1, 400 * 1440)), "5 February 1492 DR · 01:00 (night)", "over a year at once")
	var months := CampaignCalendar.parse_months("Hammer 30\nMidwinter: 1\nAlturiak 30")
	check_eq(months, [{"name": "Hammer", "days": 30}, {"name": "Midwinter", "days": 1}, {"name": "Alturiak", "days": 30}],
		"months typed one per line (\"Name days\", \"Name: days\")")
	check_eq(CampaignCalendar.parse_months("Alpha, Beta 28; Gamma"), [{"name": "Alpha", "days": 30}, {"name": "Beta", "days": 28},
		{"name": "Gamma", "days": 30}], "…or by comma; 30 days when a month says none")
	var fr := CampaignCalendar.with_date({"months": months, "year": 1491, "era": "DR"}, 1491, 1, 1, 12 * 60)
	check_eq(CampaignCalendar.format(fr), "Midwinter 1491 DR · 12:00 (afternoon)", "a one-day month is a festival day, named alone")
	var moved := CampaignCalendar.with_months(c, CampaignCalendar.preset_months("thirty"))
	check_eq(CampaignCalendar.format(moved), "14 Month 3 1491 DR · 08:00 (morning)", "new months keep the month and day")
	var junk := CampaignCalendar.normalized({"months": "x", "year": "abc", "day": 9999, "minute": -5, "extra": 1})
	check(junk["year"] == 1 and junk["day"] == 360 and junk["minute"] == 0 and (junk["months"] as Array).size() == 12
		and junk["extra"] == 1, "junk becomes the defaults; other keys stay")
	check(CampaignCalendar.span_text(480) == "+8 hours" and CampaignCalendar.span_text(-60) == "−1 hour"
		and CampaignCalendar.span_text(1440 + 120) == "+1 day 2 hours" and CampaignCalendar.span_text(10080) == "+7 days",
		"spans read as people say them")


func _test_loot() -> void:
	section("loot: items, coins, who has what, an even split")
	check_eq(CampaignLoot.parse_coins("25 gp, 10 sp"), {"gp": 25, "sp": 10}, "\"25 gp, 10 sp\" are coins")
	check_eq(CampaignLoot.parse_coins("3pp and 4 CP"), {"pp": 3, "cp": 4}, "\"3pp and 4 CP\" too")
	check(CampaignLoot.parse_coins("Potion of Healing").is_empty() and CampaignLoot.parse_coins("25 gp sword").is_empty(),
		"anything else is an item")
	check_eq(CampaignLoot.parse_coins("5 gp, 15 gp"), {"gp": 20}, "\"5 gp, 15 gp\": both amounts, though one's digits end the other")
	check(CampaignLoot.is_coins(CampaignLoot.from_text("5 gp, 15 gp", 1, {})) and CampaignLoot.parse_coins("5 gp, 15 gp, 1").is_empty(),
		"…found as coins that can be split; a stray number is still no coin")
	var found := {"encounter": "01 A/01 B", "title": "Goblin Ambush", "session": 1, "t": 1.0}
	var potion := CampaignLoot.from_text("Potion of Healing", 2, found)
	var coins := CampaignLoot.from_text("25 gp", 1, found)
	check(potion["qty"] == 2 and not CampaignLoot.is_coins(potion) and CampaignLoot.describe(potion) == "Potion of Healing ×2"
		and potion["holder"] == "", "an item: its quantity, unassigned")
	check(CampaignLoot.is_coins(coins) and CampaignLoot.describe(coins) == "25 gp" and str(coins["id"]).begins_with("l_"), "coins")
	var s := CampaignLoot.share({"gp": 25}, 3)
	check_eq(s, {"each": {"gp": 8, "sp": 3, "cp": 3}, "remainder": {"cp": 1}}, "25 gp among 3: 8 gp 3 sp 3 cp each, 1 cp over")
	var list := [potion, coins, "junk"]
	check(CampaignLoot.entries(list).size() == 2, "entries() leaves junk out")
	var split := CampaignLoot.split(CampaignLoot.entries(list), coins["id"], PackedStringArray(["c_1", "c_2", "c_3"]))
	check(split.size() == 5 and split[1]["holder"] == "c_1" and split[1]["coins"] == {"gp": 8, "sp": 3, "cp": 3}
		and split[4]["holder"] == CampaignLoot.PARTY and split[4]["coins"] == {"cp": 1} and split[2]["found"] == found,
		"the split: one entry each where the coins were, the rest to the party stash, where it was found kept")
	var given := CampaignLoot.with_entry(split, potion["id"], {"holder": "c_2"})
	var by := CampaignLoot.by_holder(given)
	check(by["c_2"]["items"] == ["Potion of Healing ×2"] and by["c_2"]["coins"] == {"gp": 8, "sp": 3, "cp": 3}
		and by[CampaignLoot.PARTY]["coins"] == {"cp": 1}, "who has what")
	check(CampaignLoot.holder_name("", {}) == "Unassigned" and CampaignLoot.holder_name("party", {}) == "Party stash"
		and CampaignLoot.holder_name("c_2", {"c_2": "Bran"}) == "Bran", "holders by name")
	check(CampaignLoot.without(given, potion["id"]).size() == 4, "remove")


func _test_journal() -> void:
	section("quests, NPCs, flags")
	var q := CampaignJournal.new_quest("  Find Gunnar  ", "", {"session": 1})
	check(q["title"] == "Find Gunnar" and q["status"] == "open" and str(q["id"]).begins_with("q_"), "a new quest is open")
	var done := CampaignJournal.with_status(q, "done", {"session": 2})
	check(done["status"] == "done" and done["closed"] == {"session": 2} and not CampaignJournal.with_status(done, "open").has("closed"),
		"done stamps when; open again drops it")
	check(CampaignJournal.quest_line({}, q) == "New quest: Find Gunnar" and CampaignJournal.quest_line(q, done) == "Quest done: Find Gunnar"
		and CampaignJournal.quest_line(q, q) == "", "timeline lines for quests")
	var n := CampaignJournal.new_npc("Silas", "grumpy")
	check(n["attitude"] == "indifferent", "an unknown attitude is indifferent (5e: friendly, indifferent, hostile)")
	var n2 := n.duplicate()
	n2["attitude"] = "friendly"
	check(CampaignJournal.npc_line({}, n) == "Met Silas (indifferent)" and CampaignJournal.npc_line(n, n2) == "Silas is now friendly (was indifferent)",
		"timeline lines for NPCs")
	var f := CampaignJournal.with_flag({"x": "text", "Old": false}, "Bridge down", true)
	check(CampaignJournal.flags(f) == {"Old": false, "Bridge down": true} and f["x"] == "text", "flags: yes / no; other values kept in the file")
	check(not CampaignJournal.with_flag(f, "Bridge down", null).has("Bridge down"), "null removes a flag")


func _test_sessions_core() -> void:
	section("sessions: start, timeline, end (the rules)")
	var p := CampaignStore.new_progress()
	check(CampaignSessions.open_index(p) == -1 and CampaignSessions.add_line(p, "loot", "x", 1.0) == p, "no session: nothing runs")
	var r := CampaignSessions.start(p, PackedStringArray(["c_1"]), 100.0, "2026-10-03", "1 Hammer 1491 DR")
	check(r["ok"] and r["n"] == 1, "session 1 starts")
	p = r["progress"]
	var s := CampaignSessions.running(p)
	check(s["notes"] == "sessions/001 2026-10-03.md" and s["present"] == ["c_1"] and s["in_game"]["start"] == "1 Hammer 1491 DR",
		"its file name, who is there, the in-game date")
	check(not CampaignSessions.start(p, PackedStringArray(), 101.0, "x")["ok"], "a second one cannot start while it runs")
	var joined := CampaignSessions.with_present(p, "c_2")
	check(CampaignSessions.present_of(CampaignSessions.running(joined)) == PackedStringArray(["c_1", "c_2"])
		and CampaignSessions.with_present(joined, "c_2") == joined and CampaignSessions.with_present(CampaignStore.new_progress(), "c_2")
		== CampaignStore.new_progress(), "with_present: a late player joins the running session once; without a session nothing")
	p = CampaignSessions.add_line(p, "encounter", "Goblin Ambush begins", 110.0, "01 A/01 B")
	p = CampaignSessions.add_line(p, "encounter", "Goblin Ambush cleared", 120.0, "01 A/01 B")
	p = CampaignSessions.add_line(p, "loot", "Found: 25 gp", 130.0)
	p = CampaignSessions.add_line(p, "calendar", "2 Hammer 1491 DR", 131.0)
	p = CampaignSessions.add_line(p, "bogus", "a note", 132.0)
	s = CampaignSessions.running(p)
	check(CampaignSessions.timeline(s).size() == 5 and s["encounters"] == ["01 A/01 B"] and CampaignSessions.timeline(s)[4]["kind"] == "note",
		"lines go to the running session; an encounter is listed once; an unknown kind is a note")
	var draft := CampaignSessions.recap_draft(s, {"c_1": "Mira (Ana)"})
	check(draft.contains("Present: Mira (Ana).") and draft.contains("- Goblin Ambush cleared") and draft.contains("- Found: 25 gp")
		and not draft.contains("2 Hammer"), "the recap draft: who was there and what happened (not the clock)")
	p = CampaignSessions.add_line(p, "npc", "Harlan West is now hostile (was friendly)", 133.0)
	p = CampaignSessions.add_line(p, "flag", "Harlan is the Redthorn spy: yes", 134.0)
	p = CampaignSessions.add_line(p, "quest", "New quest: Find Crowfoot Castle", 135.0)
	draft = CampaignSessions.recap_draft(CampaignSessions.running(p), {"c_1": "Mira (Ana)"})
	check(not draft.contains("hostile") and not draft.contains("Redthorn spy") and draft.contains("- New quest: Find Crowfoot Castle"),
		"NPC attitudes and story flags (the DM's own knowledge) stay out of the draft that becomes \"Previously…\"")
	var e := CampaignSessions.end(p, "Recap", "Notes", 200.0, "2 Hammer 1491 DR")
	p = e["progress"]
	check(e["ok"] and CampaignSessions.running(p).is_empty() and CampaignSessions.last(p)["ended"] == 200.0
		and CampaignSessions.last(p)["in_game"]["end"] == "2 Hammer 1491 DR", "end: no session runs, the end is stamped")
	check(CampaignSessions.add_line(p, "loot", "late", 300.0) == p and not CampaignSessions.end(p, "", "", 1.0, "")["ok"],
		"after the end no line is added and nothing ends twice")
	check(CampaignSessions.next_number(p) == 2 and CampaignSessions.file_name(2, "2026/10/10") == "002 2026-10-10.md", "the next one is 2")
	check(CampaignSessions.last_recap(p)["n"] == 1 and CampaignSessions.last_recap(CampaignStore.new_progress()).is_empty(),
		"the last recap: session 1's")
	p["sessions"].append("junk")
	check(CampaignSessions.list(p).size() == 1 and CampaignSessions.open_index(p) == -1, "junk in the list is skipped")


func _test_clock_offsets() -> void:
	section("times as the clock showed them that day (summer and winter time)")
	var jan := 1767261600.0 # 2026-01-01 10:00 UTC
	var jul := 1783072800.0 # 2026-07-03 10:00 UTC
	check(SessionFile.clock(jan, true, 60) == "2026-01-01 11:00" and SessionFile.clock(jul, true, 120) == "2026-07-03 12:00"
		and SessionFile.clock(jan, false, 60) == "11:00", "with the stamp's own offset: 11:00 in winter, 12:00 in summer (Ljubljana)")
	check(SessionFile.clock(jan) == SessionFile.clock(jan, true, CampaignSessions.tz_now()), "a stamp without one: the offset now")
	var p: Dictionary = CampaignSessions.start(CampaignStore.new_progress(), PackedStringArray(), jan, "2026-01-01")["progress"]
	p = CampaignSessions.add_line(p, "loot", "Found: 5 gp", jan + 3600.0)
	var s := CampaignSessions.running(p)
	check(s["started_tz"] == CampaignSessions.tz_now() and CampaignSessions.timeline(s)[0]["tz"] == CampaignSessions.tz_now(),
		"a session and its lines keep the offset of the moment they are written")
	s["started_tz"] = 60
	s["ended"] = jan + 3 * 3600.0
	s["ended_tz"] = 60
	s["timeline"][0]["tz"] = 60
	var text := SessionFile.render(s, "Witchwood Road", {})
	check(text.contains("**Played:** 2026-01-01 11:00 – 14:00") and text.contains("- 12:00 💰 Found: 5 gp"),
		"a winter session's file keeps the winter clock when it is written again in summer")


## A campaign with a party of two (Mira played by Ana, Bran by Luka) and one encounter with a map.
func _campaign(name: String) -> Dictionary:
	var base := _use_base(name)
	var mira := CharacterStore.create({"name": "Mira", "player": "Ana", "sprite": "Elf_Cleric2.png"})
	var bran := CharacterStore.create({"name": "Bran", "player": "Luka", "sprite": "Human_Fighter.png"})
	var dir := CampaignStore.create_campaign({"title": "Witchwood Road", "code": "WWR", "party": [mira["id"], bran["id"]]})
	var ch := CampaignStore.add_chapter(dir, "Goblin Trails")
	var enc_dir := CampaignStore.add_encounter(dir, ch, "Goblin Ambush")
	_map_png(enc_dir.path_join("Ambush.jpg"), 640, 448, 0.0)
	CampaignStore.update_encounter(enc_dir, {"map": "Ambush.jpg"})
	return {"base": base, "dir": dir, "mira": str(mira["id"]), "bran": str(bran["id"]), "enc_dir": enc_dir,
		"enc_id": CampaignStore.encounter_id(ch, enc_dir.get_file())}


func _test_tracker_and_file() -> void:
	section("tracker: progress.json, the timeline and sessions/NNN <date>.md")
	var c := _campaign("tracker")
	var dir: String = c["dir"]
	var before := FileAccess.get_md5(dir.path_join("progress.json"))
	check(CampaignTracker.note(dir, "loot", "nothing runs") == OK and FileAccess.get_md5(dir.path_join("progress.json")) == before,
		"a line without a running session writes nothing")
	var raw := _json(dir.path_join("progress.json"))
	raw["dm_secret"] = {"keep": true}
	ConfigManager.write_json_atomic(dir.path_join("progress.json"), raw)
	check(CampaignTracker.start_session(dir, PackedStringArray([c["mira"]]), "2026-10-03") == OK, "session 1 starts")
	var p := _json(dir.path_join("progress.json"))
	var s: Dictionary = p["sessions"][0]
	check(s["n"] == 1 and s["present"] == [c["mira"]] and s["timeline"][0]["kind"] == "start"
		and str(s["timeline"][0]["text"]).contains("Mira (Ana)") and p["dm_secret"] == {"keep": true},
		"progress.json: the session, its first line naming who plays; other keys kept")
	check(read_text(dir.path_join("progress.json")).begins_with("{\n    \"format\": \"v2-progress/1\","), "Python-style JSON (indent 4)")
	var path := dir.path_join("sessions/001 2026-10-03.md")
	var text := read_text(path)
	check(text.begins_with("# Session 1 — 2026-10-03\n") and text.contains("**Campaign:** Witchwood Road") and text.contains("**Present:** Mira (Ana)")
		and text.contains("**Absent:** Bran (Luka)") and text.contains("## Timeline") and text.contains("▶ Session 1 starts"),
		"the session's file: who was there and who was not, the timeline")
	check(s["file_md5"] == FileAccess.get_md5(path), "progress.json remembers what was written")
	check(CampaignTracker.start_session(dir, PackedStringArray(), "x") == ERR_ALREADY_EXISTS and CampaignTracker.last_error.contains("running"),
		"a second session cannot start")
	var item := CampaignLoot.from_text("Potion of Healing", 1, CampaignTracker.stamp(dir, c["enc_id"], "Goblin Ambush"))
	check(item["found"]["session"] == 1 and item["found"]["encounter"] == c["enc_id"], "loot found now: the session and the encounter")
	check(CampaignTracker.change(dir, func(q: Dictionary) -> Dictionary:
		q["loot"] = [item]
		return q, "Found in Goblin Ambush: Potion of Healing", "loot") == OK, "a change with a line")
	check(CampaignTracker.change(dir, func(q: Dictionary) -> Dictionary:
		q["calendar"] = CampaignCalendar.advance(q.get("calendar"), 480)
		return q, "1 Month 1 1 · 16:00 (afternoon) (+8 hours)", "calendar") == OK, "time passes")
	check(CampaignTracker.set_session(dir, 1, {"notes_text": "Silas owes them one.\n## not a heading"}) == OK, "notes typed in the app")
	p = _json(dir.path_join("progress.json"))
	text = read_text(path)
	check((p["loot"] as Array).size() == 1 and text.contains("💰 Found in Goblin Ambush: Potion of Healing") and text.contains("📅 1 Month 1")
		and text.contains("## Notes\n\nSilas owes them one.\n\\## not a heading"), "the file follows every change (a heading in the notes is escaped)")
	check(SessionFile.sections(text).get("notes_text") == "Silas owes them one.\n## not a heading", "…and reads back as typed")
	check(CampaignTracker.end_session(dir, "They beat the goblins.", "Prepare Crowfoot.") == OK, "session 1 ends")
	text = read_text(path)
	p = _json(dir.path_join("progress.json"))
	check(text.contains("## Recap\n\nThey beat the goblins.") and text.contains("## Notes\n\nPrepare Crowfoot.") and text.contains("■ Session 1 ends")
		and not text.contains("(running)") and p["sessions"][0].has("ended"), "the end: recap, notes, the last line")
	check(RegEx.create_from_string("\\*\\*Played:\\*\\* \\d{4}-\\d\\d-\\d\\d \\d\\d:\\d\\d – \\d\\d:\\d\\d  \\n").search(text) != null,
		"played from … to …, the date once on the same day")
	check(CampaignTracker.end_session(dir, "", "") == ERR_DOES_NOT_EXIST, "nothing to end")
	check(CampaignTracker.start_session(dir, PackedStringArray([c["mira"], c["bran"]]), "2026-10-10") == OK
		and FileAccess.file_exists(dir.path_join("sessions/002 2026-10-10.md")), "session 2 gets its own file")
	var scan := CampaignScanner.scan(dir)
	check((scan["chapters"] as Array).size() == 1, "sessions/ is no chapter")


func _test_hand_edits() -> void:
	section("sessions/NNN.md edited by hand: Notes and Recap are kept")
	var c := _campaign("hand")
	var dir: String = c["dir"]
	CampaignTracker.start_session(dir, PackedStringArray([c["mira"]]), "2026-10-03")
	var path := dir.path_join("sessions/001 2026-10-03.md")
	var text := read_text(path)
	text = text.replace("## Notes\n\n_(none)_", "## Notes\n\nWritten in my editor.").replace("## Recap\n\n_(none)_", "## Recap\n\nMy recap.")
	write_text(path, text)
	var peek := CampaignTracker.session(dir)
	check(peek["notes_text"] == "Written in my editor." and peek["recap"] == "My recap.", "the app shows the file's Notes and Recap")
	check(CampaignTracker.note(dir, "quest", "New quest: Find Gunnar") == OK, "the next change")
	var p := _json(dir.path_join("progress.json"))
	text = read_text(path)
	check(p["sessions"][0]["notes_text"] == "Written in my editor." and p["sessions"][0]["recap"] == "My recap.",
		"the hand-written Notes and Recap went into progress.json")
	check(text.contains("Written in my editor.") and text.contains("📜 New quest: Find Gunnar"), "the rewritten file keeps them, with the new line")
	check(ConfigManager.list_backups(path).size() == 1, "the hand-edited file was backed up first")
	CampaignTracker.note(dir, "npc", "Met Silas")
	check(ConfigManager.list_backups(path).size() == 1, "a file the app wrote itself is not backed up again")
	CampaignTracker.end_session(dir, "They met Silas.", "")
	write_text(path, read_text(path).replace("## Recap\n\nThey met Silas.", "## Recap\n\nThey met Silas (told by hand)."))
	var prev := CampaignSessions.last_recap(CampaignTracker.progress(dir))
	check(prev.get("recap") == "They met Silas (told by hand)." and _json(dir.path_join("progress.json"))["sessions"][0]["recap"] == "They met Silas.",
		"an ended session's recap edited in its file is the one read (\"Previously…\"), nothing written for it")


func _test_run_lines() -> void:
	section("encounters in the session's timeline")
	var c := _campaign("runs")
	var dir: String = c["dir"]
	var enc := CampaignScanner.find_encounter(CampaignScanner.scan(dir), c["enc_id"])
	var st := ConfigManager.load_encounter(c["enc_dir"], "Ambush.jpg")
	CampaignRun.begin(dir, enc, "Ambush.jpg", st)
	check(CampaignSessions.list(_json(dir.path_join("progress.json"))).is_empty(), "no session: the run writes no timeline")
	CampaignRun.end(dir, enc, {"status": "skipped"})
	CampaignTracker.start_session(dir, PackedStringArray([c["mira"], c["bran"]]), "2026-10-03")
	CampaignRun.begin(dir, enc, "Ambush.jpg", st)
	CampaignRun.begin(dir, enc, "Ambush.jpg", st)
	CampaignRun.end(dir, enc, {"status": "cleared", "summary": "2 rounds · defeated: Goblin 1"})
	var s := CampaignSessions.running(_json(dir.path_join("progress.json")))
	var lines := CampaignSessions.timeline(s).map(func(e: Dictionary) -> String: return str(e["text"]))
	check(lines.has("Goblin Ambush begins") and lines.has("Back to Goblin Ambush") and lines.has("Goblin Ambush cleared: 2 rounds · defeated: Goblin 1")
		and s["encounters"] == [c["enc_id"]], "begin, back to it, cleared with its summary; the session lists the encounter %s" % str(lines))
	var text := read_text(dir.path_join("sessions/001 2026-10-03.md"))
	check(text.contains("**Encounters:** Goblin Ambush") and text.contains("⚔ Goblin Ambush cleared"), "the file names the encounter")


func _test_handouts_store() -> void:
	section("handouts: texts and pictures in .handouts (re-encoded, no metadata)")
	var c := _campaign("handouts")
	var dir: String = c["dir"]
	var t := CampaignHandouts.add_text(dir, "Letter from Gunnar", "Meet me in Pebbleford.", c["enc_id"])
	check(t["kind"] == "text" and str(t["id"]).begins_with("h_") and t["encounter"] == c["enc_id"], "a text handout")
	var src := sandbox_abs("handout_src/photo.jpg")
	var img := Image.create(3000, 1000, false, Image.FORMAT_RGB8)
	img.fill(Color(0.6, 0.5, 0.3))
	img.fill_rect(Rect2i(100, 100, 800, 600), Color(0.2, 0.1, 0.05))
	DirAccess.make_dir_recursive_absolute(src.get_base_dir())
	var f := FileAccess.open(src, FileAccess.WRITE)
	f.store_buffer(Fx.jpeg_with_exif(img, "GPSFAKE"))
	f.close()
	var h := CampaignHandouts.add_image(dir, src, "Map of the region")
	var path := CampaignHandouts.image_path(dir, h)
	check(not h.is_empty() and h["kind"] == "image" and str(h["file"]).begins_with(".handouts/") and path.ends_with(".jpg"),
		"a picture: kept in <Campaign>/.handouts/ (%s)" % h.get("file", ""))
	var bytes := FileAccess.get_file_as_bytes(path)
	check(Fx.find_bytes(FileAccess.get_file_as_bytes(src), "GPSFAKE".to_ascii_buffer()) >= 0
		and Fx.find_bytes(bytes, "GPSFAKE".to_ascii_buffer()) < 0, "re-encoded: the source's EXIF (GPS) is gone")
	check(Vector2(ImageHeader.read_size(path)) == Vector2(2048, 683), "at most %d px on the long side" % CampaignHandouts.MAX_PX)
	var png := sandbox_abs("handout_src/seal.png")
	var a := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	a.fill(Color(1, 0, 0, 0.5))
	a.save_png(png)
	var sealed := CampaignHandouts.add_image(dir, png, "")
	check(sealed["title"] == "seal" and CampaignHandouts.image_path(dir, sealed).ends_with(".png"), "transparency stays a PNG; the title from the file")
	check(CampaignHandouts.add_image(dir, sandbox_abs("handout_src/none.jpg"), "x").is_empty() and CampaignHandouts.last_error != "",
		"a missing picture is refused")
	check(CampaignHandouts.update(dir, t["id"], {"title": "Gunnar's letter", "text": "Meet me."}) == OK
		and CampaignHandouts.find(dir, t["id"])["title"] == "Gunnar's letter", "edited")
	check(CampaignHandouts.list(dir).size() == 3 and _json(dir.path_join("campaign.json"))["handouts"].size() == 3, "campaign.json lists them")
	check(CampaignHandouts.remove(dir, h["id"]) == OK and not FileAccess.file_exists(path) and CampaignHandouts.list(dir).size() == 2,
		"removed with its picture")
	check(CampaignHandouts.is_showable(dir, t) and not CampaignHandouts.is_showable(dir, CampaignHandouts.add_text(dir, "Draft", "")),
		"an empty text has nothing to show yet")
	check((CampaignScanner.scan(dir)["chapters"] as Array).size() == 1, ".handouts is no chapter")
	var up := Image.create(200, 400, false, Image.FORMAT_RGB8)
	up.fill(Color(0.8, 0.7, 0.5))
	up.fill_rect(Rect2i(0, 0, 200, 40), Color(0.1, 0.2, 0.9))
	var photo := sandbox_abs("handout_src/prop_letter.jpg")
	f = FileAccess.open(photo, FileAccess.WRITE)
	f.store_buffer(Fx.jpeg_with_orientation(Fx.stored_for_orientation(up, 6), 6, false))
	f.close()
	var turned := Image.load_from_file(CampaignHandouts.image_path(dir, CampaignHandouts.add_image(dir, photo, "Prop letter")))
	check(turned != null and turned.get_size() == Vector2i(200, 400) and turned.get_pixel(100, 10).b > 0.6 and turned.get_pixel(100, 390).b < 0.6,
		"a phone photo stored sideways (EXIF orientation 6) is kept upright")


func _test_player_versions() -> void:
	section("player versions of maps (D35)")
	var c := _campaign("player")
	var enc_dir: String = c["enc_dir"]
	var map := enc_dir.path_join("Ambush.jpg")
	check(PlayerViewMedia.player_version(map) == "" and PlayerViewMedia.served_map(map) == map, "no player version: players see the map")
	_map_png(enc_dir.path_join("Ambush.player.jpg"), 640, 448, 0.0, 9)
	check(PlayerViewMedia.player_version(map) == enc_dir.path_join("Ambush.player.jpg"), "<stem>.player.<ext> is the player version")
	_map_png(enc_dir.path_join("Players.png"), 320, 224, 0.0, 9)
	CampaignStore.update_encounter(enc_dir, {"player_map": "Players.png"})
	check(PlayerViewMedia.player_version(map) == enc_dir.path_join("Players.png"), "encounter.json's player_map (half the size, same shape) wins")
	_map_png(enc_dir.path_join("Players.png"), 640, 300, 0.0, 9)
	check(PlayerViewMedia.player_candidate(map) == enc_dir.path_join("Players.png") and PlayerViewMedia.player_version(map) == "",
		"other proportions: not used (the grid would not line up)")
	var r := CampaignReadiness.check(CampaignScanner.scan(c["dir"]), CampaignScanner.find_encounter(CampaignScanner.scan(c["dir"]), c["enc_id"]), [])
	check(_state(r, "player_map") == "warn" and _text(r, "player_map").contains("other proportions"), "…and the checklist warns")
	CampaignStore.update_encounter(enc_dir, {"player_map": ""})
	DirAccess.remove_absolute(enc_dir.path_join("Players.png"))
	DirAccess.remove_absolute(enc_dir.path_join("Ambush.player.jpg"))
	var wrong := sandbox_abs("pv_src/wide.jpg")
	_map_png(wrong, 800, 300, 0.0)
	var res := PlayerMaps.add(enc_dir, "Ambush.jpg", wrong)
	check(not res["ok"] and str(res["error"]).contains("proportions"), "adding one of other proportions is refused: %s" % res["error"])
	var good := sandbox_abs("pv_src/clean.jpg")
	_map_png(good, 1280, 896, 0.0, 11)
	res = PlayerMaps.add(enc_dir, "Ambush.jpg", good)
	var adv := _json(CampaignStore.root_dir().path_join("config.json"))
	check(res["ok"] and res["file"] == "Ambush.player.jpg" and FileAccess.file_exists(enc_dir.path_join("Ambush.player.jpg"))
		and _json(enc_dir.path_join("encounter.json"))["player_map"] == "Ambush.player.jpg"
		and adv["maps"].has("Ambush.player.jpg"), "added: copied next to the map, named in encounter.json, registered for V1")
	check(PlayerMaps.add(enc_dir, "Ambush.jpg", good)["ok"] and ConfigManager.list_backups(enc_dir.path_join("Ambush.player.jpg")).size() == 1,
		"a new one replaces it after a backup")
	check(PlayerMaps.remove(enc_dir, "Ambush.jpg") == OK and PlayerViewMedia.player_version(map) == ""
		and _json(enc_dir.path_join("encounter.json"))["player_map"] == "", "removed: players see the map again")
	var up := Image.create(1280, 896, false, Image.FORMAT_RGB8)
	up.fill(Color(0.5, 0.45, 0.3))
	up.fill_rect(Rect2i(0, 0, 1280, 60), Color(0.1, 0.2, 0.9))
	var sideways := sandbox_abs("pv_src/redraw.jpg")
	var fo := FileAccess.open(sideways, FileAccess.WRITE)
	fo.store_buffer(Fx.jpeg_with_orientation(Fx.stored_for_orientation(up, 8), 8, true))
	fo.close()
	res = PlayerMaps.add(enc_dir, "Ambush.jpg", sideways)
	var turned := Image.load_from_file(enc_dir.path_join(str(res["file"]))) if res["ok"] else null
	check(turned != null and turned.get_size() == Vector2i(1280, 896) and turned.get_pixel(640, 20).b > 0.6,
		"a phone photo held sideways (EXIF orientation 8) has the map's proportions once upright: accepted, stored upright")
	var gps := sandbox_abs("pv_src/gps.jpg")
	fo = FileAccess.open(gps, FileAccess.WRITE)
	fo.store_buffer(Fx.jpeg_with_exif(up, "GPSFAKE_PLAYERMAP"))
	fo.close()
	res = PlayerMaps.add(enc_dir, "Ambush.jpg", gps)
	check(res["ok"] and Fx.find_bytes(FileAccess.get_file_as_bytes(enc_dir.path_join(str(res["file"]))), "GPSFAKE_PLAYERMAP".to_ascii_buffer()) < 0,
		"re-encoded: the photo's EXIF (GPS) never reaches the phones")
	check(Array(DirAccess.get_files_at(enc_dir)).filter(func(n: String) -> bool: return n.ends_with(".tmp")).is_empty(),
		"written through a temp file, none left behind")
	PlayerMaps.remove(enc_dir, "Ambush.jpg")
	_map_png(enc_dir.path_join("Ambush.player.JPG"), 640, 448, 0.0, 13)
	r = CampaignReadiness.check(CampaignScanner.scan(c["dir"]), CampaignScanner.find_encounter(CampaignScanner.scan(c["dir"]), c["enc_id"]), [])
	check(PlayerViewMedia.player_version(map) == enc_dir.path_join("Ambush.player.JPG") and _text(r, "player_map") == "Players see Ambush.player.JPG",
		"\"Ambush.player.JPG\" in capitals: served to the players, as the checklist says")
	check(PlayerMaps.remove(enc_dir, "Ambush.jpg") == OK and not FileAccess.file_exists(enc_dir.path_join("Ambush.player.JPG")),
		"…and removed like any other")
	var lib: String = str(c["base"]).path_join("map_library/Cave")
	_map_png(lib.path_join("Den - 20x14.jpg"), 640, 448, 0.0)
	_map_png(lib.path_join("Den - 20x14.player.jpg"), 640, 448, 0.0, 5)
	var scanner := AssetScanner.new(c["base"])
	scanner.scan_all()
	var names := scanner.maps_in("Cave").map(func(m: AssetScanner.MapInfo) -> String: return m.filename)
	check(names == ["Den - 20x14.jpg"], "the library lists a map's player version as no map of its own %s" % str(names))
	check(PlayerViewMedia.player_version(lib.path_join("Den - 20x14.jpg")) == lib.path_join("Den - 20x14.player.jpg"),
		"library maps have player versions too")


func _test_guards() -> void:
	section("guards: the store off during test runs, the .gitignore rule")
	ConfigManager.base_dir_override = ""
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV):
		check(CampaignTracker.start_session(CampaignStore.root_dir().path_join("X"), PackedStringArray(), "x") != OK
			and SessionFile.write_text(CampaignStore.root_dir().path_join("X/sessions/001.md"), "x") == ERR_UNAUTHORIZED
			and CampaignHandouts.add_image(CampaignStore.root_dir().path_join("X"), "x.jpg", "x").is_empty(),
			"the DM's real campaigns are never written by a test run")
	else:
		skip("DND_ASSETS_READONLY is not set (run through tests/run_tests.sh): the store-off check did not run")
	var c := _campaign("privacy")
	DirAccess.make_dir_recursive_absolute(c["base"].path_join(".git"))
	write_text(c["base"].path_join(".gitignore"), "__pycache__/\n")
	check(CampaignTracker.start_session(c["dir"], PackedStringArray(), "2026-10-03") == ERR_UNAUTHORIZED
		and not DirAccess.dir_exists_absolute(c["dir"].path_join("sessions")) and CampaignHandouts.add_text(c["dir"], "x", "y").is_empty(),
		"a public checkout that does not ignore campaigns/: no session, no handout is written")


func _test_v1() -> void:
	section("V1's own scanner on a campaign with sessions, handouts and a player version")
	var v1 := _v1_root()
	if v1 == "":
		skip("V1's code is not next to the project (set DND_V1_ROOT): its scanner did not run")
		return
	var c := _campaign("v1")
	var dir: String = c["dir"]
	CampaignStore.register_map("Ambush.jpg", Vector2i(20, 14))
	CampaignTracker.start_session(dir, PackedStringArray([c["mira"]]), "2026-10-03")
	var src := sandbox_abs("v1_src/Treasure map.png")
	_map_png(src, 300, 200, 0.0)
	CampaignHandouts.add_image(dir, src, "Treasure map")
	var good := sandbox_abs("v1_src/clean.jpg")
	_map_png(good, 640, 448, 0.0, 12)
	PlayerMaps.add(c["enc_dir"], "Ambush.jpg", good)
	var out := _python(PROBE, [v1, c["base"]])
	if not check(not out.is_empty() and (out["folders"] as Dictionary).has("campaigns"), "V1's scanner ran on the sandbox"):
		return
	var folder: Dictionary = out["folders"]["campaigns"]
	var maps: Array = folder["maps"].map(func(m: Dictionary) -> String: return str(m["name"]))
	check(maps.has("Ambush.jpg") and maps.has("Ambush.player.jpg") and (folder["tokens"] as Array).is_empty(),
		"V1 sees the map and its player version as maps, no handout picture as a token or map %s / %s" % [str(maps), str(folder["tokens"])])


func _v1_root() -> String:
	var v1_dir := OS.get_environment("DND_V1_ROOT")
	if v1_dir == "":
		v1_dir = ProjectSettings.globalize_path("res://").rstrip("/").get_base_dir()
	for f in ["main.py", "scanner.py", "core/game_state.py"]:
		if not FileAccess.file_exists(v1_dir.path_join(f)):
			return ""
	return v1_dir


func _python(script: String, args: Array) -> Dictionary:
	var argv := PackedStringArray(["-B", ProjectSettings.globalize_path(script)])
	for a: Variant in args:
		argv.append(str(a))
	var out := []
	OS.execute("python3", argv, out, true)
	var lines := str(out[0] if out.size() > 0 else "").strip_edges().split("\n")
	var v: Variant = JSON.parse_string(lines[lines.size() - 1]) if not lines.is_empty() else null
	return v if typeof(v) == TYPE_DICTIONARY else {}
