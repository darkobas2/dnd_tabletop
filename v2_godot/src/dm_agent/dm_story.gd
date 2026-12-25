class_name DmStory
extends RefCounted

## What the AI DM knows beyond the open table: the whole adventure, the story so far, who the characters are, and its
## own notebook (<campaign>/dm_notebook.md, one "- line" each; the DM may edit or delete it).

const NOTEBOOK := "dm_notebook.md"
const NOTEBOOK_LINES := 120
const NOTES_MAX := 2000
const ADVENTURE_MAX := 24000
const BACKSTORY_MAX := 1400
const GEAR_MAX := 500
const SESSIONS := 3
const TIMELINE := 20


static func remember(dir: String, line: String) -> bool:
	line = line.strip_edges()
	if dir == "" or line == "" or CampaignStore.writable_error() != "":
		return false
	var path := dir.path_join(NOTEBOOK)
	var old := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else "# The AI DM's notebook\n"
	if old.split("\n").has("- " + line):
		return true
	if not old.ends_with("\n"):
		old += "\n"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	return f.store_string(old + "- " + line + "\n")


## The notebook's last lines.
static func notebook(dir: String) -> PackedStringArray:
	var path := dir.path_join(NOTEBOOK)
	var out := PackedStringArray()
	if dir == "" or not FileAccess.file_exists(path):
		return out
	for l in FileAccess.get_file_as_string(path).split("\n"):
		if l.strip_edges() != "" and not l.begins_with("#"):
			out.append(l.strip_edges().trim_prefix("- "))
	return out.slice(maxi(0, out.size() - NOTEBOOK_LINES))


## Every encounter in order with its status and DM notes (the open one's are in the campaign section), and the open quests.
static func adventure(scan: Dictionary, current_id: String, progress: Dictionary) -> String:
	var all := CampaignScanner.encounters(scan)
	if all.is_empty():
		return ""
	var out := PackedStringArray(["# The adventure (secret)\nThe whole story, for you alone: to foreshadow, to play its people "
		+ "truly and to follow the party if it leaves the path. Never tell the players what lies ahead."])
	var room := ADVENTURE_MAX
	for e in all:
		var id := str(e["id"])
		var status := Coerce.to_str(_entry(progress, id).get("status"), "")
		var head := "## %s (%s)" % [e.get("title", id), "the party is here now" if id == current_id
			else {"cleared": "done", "skipped": "skipped", "in_progress": "begun"}.get(status, "not played yet")]
		var notes := "" if id == current_id else _notes(e["data"]).left(mini(NOTES_MAX, room))
		room -= notes.length()
		out.append(head + ("\n" + notes if notes != "" else ""))
	for q: Variant in _array(progress.get("quests")):
		if q is Dictionary and Coerce.to_str(q.get("status"), "open") == "open":
			out.append("## Open quest: %s\n%s" % [Coerce.to_str(q.get("title"), "?"), Coerce.to_str(q.get("notes"), "")])
	return "\n\n".join(out)


## Where the story is heading, for every decision: this encounter's own goal, its open quests (else all of them), where the
## story goes next, the next milestone and the last encounter.
static func goal(scan: Dictionary, current_id: String, next_title: String, progress: Dictionary) -> String:
	var all := CampaignScanner.encounters(scan)
	var at := -1
	for i in all.size():
		if str(all[i]["id"]) == current_id:
			at = i
	if at < 0:
		return ""
	var data: Dictionary = all[at]["data"]
	var lines := PackedStringArray()
	var own := Coerce.to_str(data.get("milestone"), "").strip_edges()
	if own != "":
		lines.append("- Here: " + own)
	if next_title != "":
		lines.append("- Next: the party finds its own reason and way to \"%s\"." % next_title)
	else:
		lines.append("- This is the last encounter: bring the story to its end.")
	var open := _array(progress.get("quests")).filter(func(q: Variant) -> bool:
		return q is Dictionary and Coerce.to_str(q.get("status"), "open") == "open")
	var here := _array(data.get("quests")).map(func(r: Variant) -> String:
		return Coerce.to_str(r.get("id"), "") if r is Dictionary else Coerce.to_str(r, ""))
	var mine := open.filter(func(q: Dictionary) -> bool: return Coerce.to_str(q.get("id"), "-") in here)
	for q: Dictionary in (mine if not mine.is_empty() else open):
		lines.append("- Quest: %s. %s" % [Coerce.to_str(q.get("title"), "?"), Coerce.to_str(q.get("notes"), "").get_slice("\n", 0)])
	if own == "":
		for i in range(at + 1, all.size()):
			var m := Coerce.to_str((all[i]["data"] as Dictionary).get("milestone"), "").strip_edges()
			if m != "":
				lines.append("- Milestone ahead, at \"%s\": %s" % [all[i].get("title", "?"), m])
				break
	if at < all.size() - 1:
		lines.append("- The end of the road: \"%s\"." % all[-1].get("title", "?"))
	return "# The goal now\nWhere the story is heading. Weigh every decision against it; never read it out.\n" + "\n".join(lines)


## What has happened: ended encounters, the last sessions' recaps, the notes of the last session, the notebook.
static func so_far(scan: Dictionary, progress: Dictionary, notes: PackedStringArray) -> String:
	var lines := PackedStringArray()
	for e in CampaignScanner.encounters(scan):
		var what := Coerce.to_str(_entry(progress, str(e["id"])).get("summary"), "").strip_edges()
		if what != "":
			lines.append("- %s: %s" % [e.get("title", "?"), what])
	var sessions := _array(progress.get("sessions")).filter(func(s: Variant) -> bool: return s is Dictionary)
	for s: Dictionary in sessions.slice(maxi(0, sessions.size() - SESSIONS)):
		var recap := Coerce.to_str(s.get("recap"), "").strip_edges()
		if recap != "":
			lines.append("- Session %s: %s" % [str(Coerce.to_int(s.get("n"), 0)), recap])
	if not sessions.is_empty():
		var told := _array((sessions.back() as Dictionary).get("timeline")).filter(func(t: Variant) -> bool:
			return t is Dictionary and Coerce.to_str(t.get("kind"), "") == "note")
		for t: Dictionary in told.slice(maxi(0, told.size() - TIMELINE)):
			lines.append("- " + Coerce.to_str(t.get("text"), ""))
	if not notes.is_empty():
		lines.append("\nYour notebook (written with remember):")
		for n in notes:
			lines.append("- " + n)
	return "# The story so far\n" + "\n".join(lines) if not lines.is_empty() else ""


## A character record as the prompt tells it; {} without one.
static func character(rec: Dictionary) -> Dictionary:
	if rec.is_empty():
		return {}
	var m := CharacterModel.new(rec)
	var classes := PackedStringArray()
	for cid in m.class_ids():
		var sub := m.subclass_of(cid)
		classes.append("%s %d%s" % [cid.capitalize(), m.class_level(cid), " (%s)" % sub.capitalize() if sub != "" else ""])
	var species: Dictionary = rec["species"] if rec.get("species") is Dictionary else {}
	var kind := Coerce.to_str(species.get("lineage"), "")
	if kind == "" or not kind.contains(Coerce.to_str(species.get("id"), "")):
		kind = (kind + " " + Coerce.to_str(species.get("id"), "")).strip_edges()
	var back: Dictionary = rec["background"] if rec.get("background") is Dictionary else {}
	var who := ("%s %s" % [kind.capitalize(), ", ".join(classes)]).strip_edges()
	if Coerce.to_str(back.get("id"), "") != "":
		who += ", background %s" % str(back["id"]).capitalize()
	var skills := PackedStringArray()
	for sid in m.db.skill_ids():
		if m.skill_rank(sid) > 0:
			skills.append("%s %+d" % [str(sid).capitalize(), m.skill_bonus(sid)])
	var prof: Dictionary = rec["proficiencies"] if rec.get("proficiencies") is Dictionary else {}
	var story := Coerce.to_str(rec.get("backstory"), "").strip_edges()
	var gear := Coerce.to_str(rec.get("equipment"), "").strip_edges()
	return {"spells": _spells(m), "slots": _slots(m), "gear": gear.left(GEAR_MAX),
		"name": Coerce.to_str(rec.get("name"), "?"), "who": who, "player": Coerce.to_str(rec.get("player"), "").strip_edges(),
		"skills": ", ".join(skills), "languages": ", ".join(_array(prof.get("languages")).map(func(l: Variant) -> String: return str(l).capitalize())),
		"backstory": story if story.length() <= BACKSTORY_MAX else story.left(BACKSTORY_MAX) + "…"}


## Every spell the record lists, and those the class always has prepared.
static func _spells(m: CharacterModel) -> String:
	var out := PackedStringArray()
	var by: Dictionary = m.data["spells"] if m.data.get("spells") is Dictionary else {}
	for src: String in by:
		var lists: Dictionary = by[src] if by[src] is Dictionary else {}
		for k: String in lists:
			if k == "spellbook" and lists.has("prepared"):
				continue
			for s: Variant in _array(lists[k]):
				if s is String and not (s as String).capitalize() in out:
					out.append((s as String).capitalize())
	for cid in m.class_ids():
		for s in m.always_prepared(cid):
			if not s.capitalize() in out:
				out.append(s.capitalize())
	return ", ".join(out)


## "level 1: 3 of 4" for each level the character has slots of; pact slots by themselves.
static func _slots(m: CharacterModel) -> String:
	var out := PackedStringArray()
	var st: Dictionary = m.data["state"] if m.data.get("state") is Dictionary else {}
	var used := _array(st.get("slots_used"))
	var slots := m.spell_slots()
	for i in slots.size():
		if slots[i] > 0:
			out.append("level %d: %d of %d" % [i + 1, maxi(0, slots[i] - (Coerce.to_int(used[i], 0) if i < used.size() else 0)), slots[i]])
	var pact := m.pact_slots()
	var n := Coerce.to_int(pact.get("count"), 0)
	if n > 0:
		out.append("pact, level %d: %d of %d" % [Coerce.to_int(pact.get("level"), 1), maxi(0, n - Coerce.to_int(st.get("pact_used"), 0)), n])
	return ", ".join(out)


static func _notes(data: Dictionary) -> String:
	var n: Variant = data.get("notes")
	if n is Dictionary:
		var parts := PackedStringArray()
		for k: String in n:
			if str(n[k]).strip_edges() != "":
				parts.append("%s: %s" % [k, str(n[k]).strip_edges()])
		return "\n".join(parts)
	return Coerce.to_str(n, "").strip_edges()


static func _entry(progress: Dictionary, id: String) -> Dictionary:
	var all: Variant = progress.get("encounters")
	return all[id] if all is Dictionary and all.get(id) is Dictionary else {}


static func _array(v: Variant) -> Array:
	return v if v is Array else []
