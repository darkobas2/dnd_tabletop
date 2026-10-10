class_name SessionFile
extends RefCounted

## sessions/NNN <date>.md: a session as Markdown, rewritten from progress.json; Notes and Recap edited by hand are kept.

const NOTES := "## Notes"
const RECAP := "## Recap"
const TIMELINE := "## Timeline"
const HEADER_NOTE := "<!-- Written by the app from progress.json. Your edits to Notes and Recap are kept; the rest is rewritten. -->"


static func path_of(campaign_dir: String, session: Dictionary) -> String:
	var rel := Coerce.to_str(session.get("notes"), "")
	if rel == "" or rel.is_absolute_path() or rel.contains(".."):
		rel = CampaignSessions.FOLDER.path_join(CampaignSessions.file_name(Coerce.to_int(session.get("n"), 0),
			Coerce.to_str(session.get("date"), "")))
	return campaign_dir.path_join(rel)


## The file's text; [param names]: character id -> "Mira (Ana)"; times shown as the computer's clock showed them.
static func render(session: Dictionary, campaign_title: String, names: Dictionary, encounter_titles: Dictionary = {}) -> String:
	var out := PackedStringArray()
	var n := Coerce.to_int(session.get("n"), 0)
	out.append("# Session %d — %s" % [n, Coerce.to_str(session.get("date"), "")])
	out.append(HEADER_NOTE)
	out.append("")
	out.append("**Campaign:** %s  " % campaign_title)
	var started := Coerce.to_float(session.get("started"), 0.0)
	var ended := Coerce.to_float(session.get("ended"), 0.0)
	var from := clock(started, true, session.get("started_tz"))
	var until := " (running)"
	if ended > 0.0:
		var to := clock(ended, true, session.get("ended_tz"))
		until = " – " + (to.substr(11) if to.left(10) == from.left(10) else to)
	out.append("**Played:** %s%s  " % [from if started > 0.0 else "?", until])
	var ig: Dictionary = session["in_game"] if typeof(session.get("in_game")) == TYPE_DICTIONARY else {}
	var ig_from := Coerce.to_str(ig.get("start"), "")
	var ig_to := Coerce.to_str(ig.get("end"), "")
	if ig_from != "":
		out.append("**In game:** %s%s  " % [ig_from, " → %s" % ig_to if ig_to != "" and ig_to != ig_from else ""])
	out.append("**Present:** %s  " % CampaignSessions.present_text(session, names))
	var absent := PackedStringArray()
	for id: String in names:
		if not CampaignSessions.present_of(session).has(id):
			absent.append(str(names[id]))
	if not absent.is_empty():
		out.append("**Absent:** %s  " % ", ".join(absent))
	var encs := PackedStringArray()
	for id: Variant in (session["encounters"] if typeof(session.get("encounters")) == TYPE_ARRAY else []):
		encs.append(str(encounter_titles.get(id, id)))
	if not encs.is_empty():
		out.append("**Encounters:** %s  " % ", ".join(encs))
	out.append("")
	out.append(RECAP)
	out.append("")
	out.append(_body(Coerce.to_str(session.get("recap"), "")))
	out.append("")
	out.append(NOTES)
	out.append("")
	out.append(_body(Coerce.to_str(session.get("notes_text"), "")))
	out.append("")
	out.append(TIMELINE)
	out.append("")
	var tl := CampaignSessions.timeline(session)
	if tl.is_empty():
		out.append("- (nothing yet)")
	for e: Dictionary in tl:
		var kind := Coerce.to_str(e.get("kind"), "note")
		out.append("- %s %s %s" % [clock(Coerce.to_float(e.get("t"), 0.0), false, e.get("tz")), CampaignSessions.ICONS.get(kind, "·"),
			Coerce.to_str(e.get("text"), "").replace("\n", " ")])
	out.append("")
	return "\n".join(out)


## The bodies of the Notes and Recap sections of a session file ({} for a file without them).
static func sections(text: String) -> Dictionary:
	var out := {}
	var current := ""
	var lines := PackedStringArray()
	for line in (text.replace("\r\n", "\n") + "\n## ").split("\n"):
		if line.begins_with("## ") or line == "##":
			if current != "":
				out[current] = _unbody("\n".join(lines))
			current = {NOTES: "notes_text", RECAP: "recap"}.get(line.strip_edges(), "")
			lines.clear()
		elif current != "":
			lines.append(line)
	return out


## Notes and Recap ({notes_text, recap}) the DM changed in the session's file since the app last wrote it; {} when
## the file is as written (or missing).
static func peek(campaign_dir: String, session: Dictionary) -> Dictionary:
	if session.is_empty():
		return {}
	var path := path_of(campaign_dir, session)
	var known := Coerce.to_str(session.get("file_md5"), "")
	if known == "" or not FileAccess.file_exists(path) or FileAccess.get_md5(path) == known:
		return {}
	var s := sections(FileAccess.get_file_as_string(path))
	var out := {}
	for k: String in ["notes_text", "recap"]:
		if s.has(k) and str(s[k]) != Coerce.to_str(session.get(k), ""):
			out[k] = s[k]
	return out


## peek(), and a backup of a hand-edited file before the app rewrites it (none where nothing may be written).
static func hand_edits(campaign_dir: String, session: Dictionary) -> Dictionary:
	var path := path_of(campaign_dir, session) if not session.is_empty() else ""
	var known := Coerce.to_str(session.get("file_md5"), "")
	if path == "" or known == "" or not FileAccess.file_exists(path) or FileAccess.get_md5(path) == known:
		return {}
	if CampaignStore.writable_error() == "" and link_error(path) == "":
		ConfigManager.write_backup(path)
	return peek(campaign_dir, session)


## Writes the file of [param session] as [param text]; a file of that name the app has not written yet (no file_md5) is
## backed up first.
static func write_session(campaign_dir: String, session: Dictionary, text: String) -> Error:
	var path := path_of(campaign_dir, session)
	var err := _may_write(path)
	if err != OK:
		return err
	var unknown := Coerce.to_str(session.get("file_md5"), "") == "" and FileAccess.file_exists(path)
	if unknown and FileAccess.get_md5(path) != text.md5_text():
		ConfigManager.write_backup(path)
	return write_text(path, text)


## Why nothing may be written at [param path]: a linked folder between campaigns/ and it (the campaign's, sessions/,
## .handouts/, a chapter's or an encounter's) would carry the write elsewhere. "" = none.
static func link_error(path: String) -> String:
	return SafeFiles.refusal(path, CampaignStore.root_dir())


static func write_text(path: String, text: String) -> Error:
	return write_bytes(path, text.to_utf8_buffer())


## Atomic: a temp file renamed over the target (never while the campaign store may not write, nor through a linked
## folder: link_error()).
static func write_bytes(path: String, bytes: PackedByteArray) -> Error:
	var err := _may_write(path)
	if err != OK:
		return err
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var tmp := "%s.%d.%08x.tmp" % [path, OS.get_process_id(), randi() & 0xffffffff]
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		ConfigManager.last_error = "Cannot write %s: %s" % [tmp, error_string(FileAccess.get_open_error())]
		return ERR_FILE_CANT_WRITE
	var stored := f.store_buffer(bytes)
	f.close()
	if not stored:
		DirAccess.remove_absolute(tmp)
		ConfigManager.last_error = "Writing %s failed" % tmp
		return ERR_FILE_CANT_WRITE
	err = DirAccess.rename_absolute(tmp, path)
	if err != OK:
		DirAccess.remove_absolute(tmp)
		ConfigManager.last_error = "Cannot replace %s: %s" % [path, error_string(err)]
	return err


## OK, or why nothing may be written at [param path] (ConfigManager.last_error): the store is off or a folder is a link.
static func _may_write(path: String) -> Error:
	var why := CampaignStore.writable_error()
	if why != "":
		ConfigManager.last_error = why
		return ERR_UNAUTHORIZED
	why = link_error(path)
	if why != "":
		ConfigManager.last_error = why
		return ERR_FILE_NO_PERMISSION
	return OK


## "2026-10-03 19:02" (or "19:02") at [param tz] minutes from UTC, the offset kept with the time stamp; without one, the
## computer's offset now.
static func clock(unix: float, with_date: bool = true, tz: Variant = null) -> String:
	var bias := Coerce.to_int(tz, CampaignSessions.tz_now())
	if absi(bias) > 18 * 60:
		bias = CampaignSessions.tz_now()
	var local := int(unix) + bias * 60
	var s := Time.get_datetime_string_from_unix_time(local, true)
	return s.left(16) if with_date else s.substr(11, 5)


## When [param session] started, on the clock of that day.
static func started_at(session: Dictionary, with_date: bool = true) -> String:
	return clock(Coerce.to_float(session.get("started"), 0.0), with_date, session.get("started_tz"))


## A heading typed into the notes would end the section: lines starting with "#" are escaped as Markdown does.
static func _body(text: String) -> String:
	var t := text.strip_edges()
	if t == "":
		return "_(none)_"
	var lines := t.split("\n")
	for i in lines.size():
		if lines[i].begins_with("#"):
			lines[i] = "\\" + lines[i]
	return "\n".join(lines)


static func _unbody(text: String) -> String:
	var t := text.strip_edges()
	if t == "_(none)_":
		return ""
	var lines := t.split("\n")
	for i in lines.size():
		if lines[i].begins_with("\\#"):
			lines[i] = lines[i].substr(1)
	return "\n".join(lines)
