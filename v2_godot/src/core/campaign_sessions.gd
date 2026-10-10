class_name CampaignSessions
extends RefCounted

## Game sessions in progress.json: attendance, the timeline of what happened, notes and the recap.

const FOLDER := "sessions"
const MAX_LINE := 300
const MAX_TIMELINE := 500
const ICONS := {"start": "▶", "end": "■", "attendance": "👥", "encounter": "⚔", "loot": "💰", "quest": "📜", "npc": "🗣",
	"calendar": "📅", "xp": "🏆", "handout": "📨", "read_aloud": "📖", "flag": "🚩", "note": "✎"}
## Timeline kinds a recap draft is made of; NPC attitudes and story flags are the DM's own knowledge.
const RECAP_KINDS: PackedStringArray = ["encounter", "loot", "quest", "xp"]


static func list(progress: Dictionary) -> Array:
	var out := []
	for s: Variant in (progress["sessions"] if typeof(progress.get("sessions")) == TYPE_ARRAY else []):
		if typeof(s) == TYPE_DICTIONARY and Coerce.to_int((s as Dictionary).get("n"), 0) > 0:
			out.append(s)
	return out


static func is_running(session: Dictionary) -> bool:
	return not session.is_empty() and Coerce.to_float(session.get("ended"), 0.0) <= 0.0


## Index in progress.sessions of the running session (the last one not ended), -1 when none runs.
static func open_index(progress: Dictionary) -> int:
	var all: Array = progress["sessions"] if typeof(progress.get("sessions")) == TYPE_ARRAY else []
	for i in range(all.size() - 1, -1, -1):
		if typeof(all[i]) == TYPE_DICTIONARY and Coerce.to_int((all[i] as Dictionary).get("n"), 0) > 0:
			return i if is_running(all[i]) else -1
	return -1


static func running(progress: Dictionary) -> Dictionary:
	var i := open_index(progress)
	return (progress["sessions"][i] as Dictionary).duplicate(true) if i >= 0 else {}


static func by_number(progress: Dictionary, n: int) -> Dictionary:
	for s: Dictionary in list(progress):
		if Coerce.to_int(s.get("n"), 0) == n:
			return s.duplicate(true)
	return {}


static func last(progress: Dictionary) -> Dictionary:
	var all := list(progress)
	return (all.back() as Dictionary).duplicate(true) if not all.is_empty() else {}


## The last session that ended with a recap ({} when none): what "Previously…" tells the players.
static func last_recap(progress: Dictionary) -> Dictionary:
	var all := list(progress)
	for i in range(all.size() - 1, -1, -1):
		var s: Dictionary = all[i]
		if not is_running(s) and Coerce.to_str(s.get("recap"), "").strip_edges() != "":
			return s.duplicate(true)
	return {}


## The computer's offset from UTC in minutes right now, kept with every time stamp (sessions span summer and winter time).
static func tz_now() -> int:
	return int(Time.get_time_zone_from_system().get("bias", 0))


static func next_number(progress: Dictionary) -> int:
	var top := 0
	for s: Dictionary in list(progress):
		top = maxi(top, Coerce.to_int(s.get("n"), 0))
	return top + 1


## "003 2026-10-03.md".
static func file_name(n: int, date: String) -> String:
	var d := date.strip_edges().replace("/", "-").replace(":", "-").left(20)
	return "%03d %s.md" % [n, d] if d != "" else "%03d.md" % n


## A new running session: {ok, error, progress, n}; refused while another one runs.
static func start(progress: Dictionary, present: PackedStringArray, now: float, date: String, in_game: String = "") -> Dictionary:
	if open_index(progress) >= 0:
		return {"ok": false, "error": "Session %d is still running: end it first" % int(running(progress)["n"]),
			"progress": progress, "n": 0}
	var p := progress.duplicate(true)
	var n := next_number(p)
	var s := {"n": n, "date": date, "started": now, "started_tz": tz_now(), "present": Array(present), "encounters": [],
		"notes": FOLDER.path_join(file_name(n, date)), "notes_text": "", "recap": "", "timeline": [],
		"in_game": {"start": in_game, "end": ""}, "file_md5": ""}
	var all: Array = p["sessions"] if typeof(p.get("sessions")) == TYPE_ARRAY else []
	all.append(s)
	p["sessions"] = all
	return {"ok": true, "error": "", "progress": p, "n": n}


## Ends the running session with its recap and notes: {ok, error, progress, n}.
static func end(progress: Dictionary, recap: String, notes_text: String, now: float, in_game: String = "") -> Dictionary:
	var i := open_index(progress)
	if i < 0:
		return {"ok": false, "error": "No session is running", "progress": progress, "n": 0}
	var p := progress.duplicate(true)
	var s: Dictionary = p["sessions"][i]
	s["ended"] = now
	s["ended_tz"] = tz_now()
	s["recap"] = recap
	s["notes_text"] = notes_text
	var ig: Dictionary = s["in_game"] if typeof(s.get("in_game")) == TYPE_DICTIONARY else {}
	ig["end"] = in_game
	s["in_game"] = ig
	return {"ok": true, "error": "", "progress": p, "n": int(s["n"])}


## A line in the running session's timeline ([param encounter]: an encounter id the session lists from then on); the
## progress unchanged when none runs.
static func add_line(progress: Dictionary, kind: String, text: String, now: float, encounter: String = "") -> Dictionary:
	var i := open_index(progress)
	if i < 0 or text.strip_edges() == "":
		return progress
	var p := progress.duplicate(true)
	var s: Dictionary = p["sessions"][i]
	var tl: Array = s["timeline"] if typeof(s.get("timeline")) == TYPE_ARRAY else []
	tl.append({"t": now, "tz": tz_now(), "kind": kind if ICONS.has(kind) else "note", "text": text.strip_edges().left(MAX_LINE)})
	if tl.size() > MAX_TIMELINE:
		tl = tl.slice(tl.size() - MAX_TIMELINE)
	s["timeline"] = tl
	if encounter != "":
		var encs: Array = s["encounters"] if typeof(s.get("encounters")) == TYPE_ARRAY else []
		if not encs.has(encounter):
			encs.append(encounter)
		s["encounters"] = encs
	return p


## The session [param n] with [param fields] merged (null removes a key).
static func with_session(progress: Dictionary, n: int, fields: Dictionary) -> Dictionary:
	var p := progress.duplicate(true)
	for s: Variant in (p["sessions"] if typeof(p.get("sessions")) == TYPE_ARRAY else []):
		if typeof(s) == TYPE_DICTIONARY and Coerce.to_int((s as Dictionary).get("n"), 0) == n:
			for k: Variant in fields:
				if fields[k] == null:
					(s as Dictionary).erase(k)
				else:
					s[k] = Coerce.deep_copy(fields[k])
	return p


## The running session with character [param id] present; the progress unchanged when none runs or it is there.
static func with_present(progress: Dictionary, id: String) -> Dictionary:
	var i := open_index(progress)
	if i < 0 or present_of(progress["sessions"][i]).has(id):
		return progress
	var p := progress.duplicate(true)
	var s: Dictionary = p["sessions"][i]
	var ids := present_of(s)
	ids.append(id)
	s["present"] = Array(ids)
	return p


static func present_of(session: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for id: Variant in (session["present"] if typeof(session.get("present")) == TYPE_ARRAY else []):
		if typeof(id) == TYPE_STRING and not out.has(id):
			out.append(id)
	return out


static func timeline(session: Dictionary) -> Array:
	var out := []
	for e: Variant in (session["timeline"] if typeof(session.get("timeline")) == TYPE_ARRAY else []):
		if typeof(e) == TYPE_DICTIONARY:
			out.append(e)
	return out


## "Mira (Ana), Bran (Luka)" from [param names] (character id -> label).
static func present_text(session: Dictionary, names: Dictionary) -> String:
	var bits := PackedStringArray()
	for id in present_of(session):
		bits.append(str(names.get(id, id)))
	return ", ".join(bits) if not bits.is_empty() else "nobody ticked"


## A starting point for the recap: the in-game days, who was there and the session's notable timeline lines.
static func recap_draft(session: Dictionary, names: Dictionary) -> String:
	var lines := PackedStringArray()
	var ig: Dictionary = session["in_game"] if typeof(session.get("in_game")) == TYPE_DICTIONARY else {}
	var from := Coerce.to_str(ig.get("start"), "")
	var to := Coerce.to_str(ig.get("end"), "")
	var head := "Session %d" % Coerce.to_int(session.get("n"), 0)
	if from != "":
		head += ", in game %s" % from + (" to %s" % to if to != "" and to != from else "")
	lines.append(head + ".")
	lines.append("Present: %s." % present_text(session, names))
	for e: Dictionary in timeline(session):
		if Coerce.to_str(e.get("kind"), "") in RECAP_KINDS:
			lines.append("- " + Coerce.to_str(e.get("text"), ""))
	return "\n".join(lines)
