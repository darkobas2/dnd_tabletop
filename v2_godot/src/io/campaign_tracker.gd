class_name CampaignTracker
extends RefCounted

## Writes a campaign's progress.json; a running session gets a timeline line and its Markdown file follows.

static var last_error := ""


## [param op] gets a copy of progress.json's data and returns the new one; [param line] (with [param kind], and an
## [param encounter] id the session then lists) goes into the running session's timeline; [param session_n] names a
## session whose file must follow too. Errors as CampaignStore.modify_progress.
static func change(dir: String, op: Callable, line: String = "", kind: String = "note", session_n: int = 0,
		encounter: String = "") -> Error:
	last_error = ""
	var r := CampaignStore.load_progress(dir)
	if not r["ok"]:
		last_error = str(r["error"])
		return ERR_BUSY if r["transient"] else ERR_FILE_CORRUPT
	var pulled := _hand_edits(dir, r["data"], _targets(r["data"], line != "", session_n))
	var now := Time.get_unix_time_from_system()
	var err := CampaignStore.modify_progress(dir, func(p: Dictionary) -> Dictionary:
		var q := _with_pulled(p, pulled)
		var res: Variant = op.call(q)
		if typeof(res) == TYPE_DICTIONARY:
			q = res
		if line != "":
			q = CampaignSessions.add_line(q, kind, line, now, encounter)
		return q)
	if err != OK:
		last_error = CampaignStore.last_error
		return err
	return _after_write(dir, line != "", session_n)


## Starts a session with the characters [param present] (ids) on the real [param date]; ERR_ALREADY_EXISTS while one runs.
static func start_session(dir: String, present: PackedStringArray, date: String) -> Error:
	last_error = ""
	var names := party_names(dir)
	var made := [0, ""]
	var err := CampaignStore.modify_progress(dir, func(p: Dictionary) -> Dictionary:
		var now := Time.get_unix_time_from_system()
		var cal: Variant = p.get("calendar")
		var res := CampaignSessions.start(p, present, now, date,
			CampaignCalendar.format(cal) if CampaignCalendar.is_set(cal) else "")
		if not res["ok"]:
			made[1] = res["error"]
			return p
		made[0] = res["n"]
		var who := PackedStringArray()
		for id in present:
			who.append(str(names.get(id, id)))
		return CampaignSessions.add_line(res["progress"], "start", "Session %d starts; present: %s" % [res["n"],
			", ".join(who) if not who.is_empty() else "nobody ticked"], now))
	if err != OK:
		last_error = CampaignStore.last_error
		return err
	if int(made[0]) == 0:
		last_error = str(made[1])
		return ERR_ALREADY_EXISTS
	return write_files(dir, PackedInt32Array([int(made[0])]))


## Ends the running session with its recap and notes; ERR_DOES_NOT_EXIST when none runs.
static func end_session(dir: String, recap: String, notes_text: String) -> Error:
	last_error = ""
	var r := CampaignStore.load_progress(dir)
	if not r["ok"]:
		last_error = str(r["error"])
		return ERR_FILE_CORRUPT
	var s := CampaignSessions.running(r["data"])
	if s.is_empty():
		last_error = "No session is running"
		return ERR_DOES_NOT_EXIST
	var n := int(s["n"])
	SessionFile.hand_edits(dir, s) # a hand-edited file is backed up; the dialog's texts win
	var err := CampaignStore.modify_progress(dir, func(p: Dictionary) -> Dictionary:
		var now := Time.get_unix_time_from_system()
		var q := CampaignSessions.add_line(p, "end", "Session %d ends" % n, now)
		var cal: Variant = q.get("calendar")
		var res := CampaignSessions.end(q, recap, notes_text, now, CampaignCalendar.format(cal) if CampaignCalendar.is_set(cal) else "")
		return res["progress"])
	if err != OK:
		last_error = CampaignStore.last_error
		return err
	return write_files(dir, PackedInt32Array([n]))


## A timeline line for the running session (OK and nothing written when none runs).
static func note(dir: String, kind: String, text: String, encounter: String = "") -> Error:
	if dir == "" or running(dir).is_empty():
		return OK
	return change(dir, func(p: Dictionary) -> Dictionary: return p, text, kind, 0, encounter)


## Fields of session [param n] (notes_text, recap, present, date …); its file follows.
static func set_session(dir: String, n: int, fields: Dictionary) -> Error:
	return change(dir, func(p: Dictionary) -> Dictionary: return CampaignSessions.with_session(p, n, fields), "", "note", n)


## The running session of the campaign; {} when none runs or progress.json cannot be read.
static func running(dir: String) -> Dictionary:
	var r := CampaignStore.load_progress(dir)
	return CampaignSessions.running(r["data"]) if r["ok"] else {}


## progress.json's data, each session with the Notes and Recap the DM edited in its file (they reach progress.json with
## the session's next change).
static func progress(dir: String) -> Dictionary:
	var r := CampaignStore.load_progress(dir)
	if not r["ok"]:
		return CampaignStore.new_progress()
	var p: Dictionary = r["data"]
	for s: Variant in (p["sessions"] if typeof(p.get("sessions")) == TYPE_ARRAY else []):
		if typeof(s) == TYPE_DICTIONARY:
			(s as Dictionary).merge(SessionFile.peek(dir, s), true)
	return p


## Session [param n] (0 = the running one) with the Notes and Recap the DM edited in its file; {} when there is none.
static func session(dir: String, n: int = 0) -> Dictionary:
	var p := progress(dir)
	return CampaignSessions.running(p) if n <= 0 else CampaignSessions.by_number(p, n)


## The campaign's party: character id -> "Mira (Ana)" (the player when the record names one).
static func party_names(dir: String) -> Dictionary:
	var out := {}
	var m := CampaignStore.load_campaign(dir)
	for id: Variant in ((m["data"] as Dictionary).get("party", []) if m["ok"] else []):
		if typeof(id) != TYPE_STRING:
			continue
		var rec: Dictionary = CharacterStore.load_record(id).get("data", {}) if CharacterRecord.is_valid_id(id) else {}
		var label := Coerce.to_str(rec.get("name"), id)
		var player := Coerce.to_str(rec.get("player"), "")
		out[id] = "%s (%s)" % [label, player] if player != "" else label
	return out


## The character names alone (id -> "Mira") of the party.
static func character_names(dir: String) -> Dictionary:
	var out := {}
	for id: String in party_names(dir):
		var rec: Dictionary = CharacterStore.load_record(id).get("data", {}) if CharacterRecord.is_valid_id(id) else {}
		out[id] = Coerce.to_str(rec.get("name"), id)
	return out


## Where loot or a quest came from: {session (running), encounter (id), title, t}.
static func stamp(dir: String, encounter_id: String = "", encounter_title: String = "") -> Dictionary:
	var out := {"t": floorf(Time.get_unix_time_from_system())}
	var s := running(dir)
	if not s.is_empty():
		out["session"] = int(s["n"])
	if encounter_id != "":
		out["encounter"] = encounter_id
		out["title"] = encounter_title
	return out


## Renders the files of sessions [param ns] and remembers what was written (so later hand edits are noticed).
static func write_files(dir: String, ns: PackedInt32Array) -> Error:
	if ns.is_empty():
		return OK
	var r := CampaignStore.load_progress(dir)
	if not r["ok"]:
		return OK
	var p: Dictionary = r["data"]
	var m := CampaignStore.load_campaign(dir)
	var title := Coerce.to_str((m["data"] as Dictionary).get("title"), dir.get_file()) if m["ok"] else dir.get_file()
	var names := party_names(dir)
	var md5s := {}
	for n in ns:
		var s := CampaignSessions.by_number(p, n)
		if s.is_empty():
			continue
		var path := SessionFile.path_of(dir, s)
		var err := SessionFile.write_session(dir, s, SessionFile.render(s, title, names, _encounter_titles(dir, s)))
		if err != OK:
			last_error = ConfigManager.last_error
			return err
		var md5 := FileAccess.get_md5(path)
		if md5 != Coerce.to_str(s.get("file_md5"), ""):
			md5s[n] = md5
	if md5s.is_empty():
		return OK
	return CampaignStore.modify_progress(dir, func(q: Dictionary) -> Dictionary:
		var out := q
		for n: int in md5s:
			out = CampaignSessions.with_session(out, n, {"file_md5": md5s[n]})
		return out)


static func _after_write(dir: String, has_line: bool, session_n: int) -> Error:
	var r := CampaignStore.load_progress(dir)
	if not r["ok"]:
		return OK
	return write_files(dir, _targets(r["data"], has_line, session_n))


static func _targets(p: Dictionary, has_line: bool, session_n: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if has_line:
		var s := CampaignSessions.running(p)
		if not s.is_empty():
			out.append(int(s["n"]))
	if session_n > 0 and not out.has(session_n):
		out.append(session_n)
	return out


static func _hand_edits(dir: String, p: Dictionary, ns: PackedInt32Array) -> Dictionary:
	var out := {}
	for n in ns:
		var edits := SessionFile.hand_edits(dir, CampaignSessions.by_number(p, n))
		if not edits.is_empty():
			out[n] = edits
	return out


static func _with_pulled(p: Dictionary, pulled: Dictionary) -> Dictionary:
	var q := p
	for n: int in pulled:
		q = CampaignSessions.with_session(q, n, pulled[n])
	return q


## id -> title of the encounters a session lists.
static func _encounter_titles(dir: String, s: Dictionary) -> Dictionary:
	var out := {}
	for id: Variant in (s["encounters"] if typeof(s.get("encounters")) == TYPE_ARRAY else []):
		if typeof(id) != TYPE_STRING or (id as String).contains(".."):
			continue
		var e := CampaignStore.load_encounter(dir.path_join(id))
		out[id] = Coerce.to_str((e["data"] as Dictionary).get("title"), id) if e["ok"] else id
	return out
