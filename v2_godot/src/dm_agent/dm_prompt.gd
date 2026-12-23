class_name DmPrompt
extends RefCounted

## The AI DM's system prompt, rebuilt every turn: the instructions (BASE/_dm_agent/instructions.md when the DM wrote
## their own, else data/dm_agent/instructions.md), the table's language, the campaign's current encounter (title,
## read-aloud texts, notes, its milestone) and the table now (DmTools.snapshot).

const DEFAULT_FILE := "res://data/dm_agent/instructions.md"
const RULES_FILE := "res://data/dm_agent/core_rules.md"
const RULESETS := {"srd-5.2.1": "the 2024 rules (SRD 5.2.1)", "srd-5.1": "the 2014 rules (SRD 5.1)"}
const OWN_FOLDER := "_dm_agent"
const OWN_FILE := "instructions.md"
const LANGUAGES := {"en": "English", "sl": "Slovenian (slovenščina)"}


## The DM's own instructions file (may not exist yet).
static func own_path() -> String:
	return ConfigManager.get_base_dir().path_join(OWN_FOLDER).path_join(OWN_FILE)


static func instructions() -> String:
	for p in [own_path(), DEFAULT_FILE]:
		if FileAccess.file_exists(p):
			var t := FileAccess.get_file_as_string(p).strip_edges()
			if t != "":
				return t
	return ""


static func core_rules() -> String:
	return FileAccess.get_file_as_string(RULES_FILE).strip_edges() if FileAccess.file_exists(RULES_FILE) else ""


## [param campaign]: {title, ruleset, encounter (encounter.json data), chapter} or {}; [param table]: DmTools.snapshot().
static func build(language: String, campaign: Dictionary, table: Dictionary) -> String:
	var out := PackedStringArray([instructions()])
	out.append("# The table's language\nSpeak %s." % LANGUAGES.get(language, language))
	var rs := str(campaign.get("ruleset", RulesDB.DEFAULT_RULESET))
	out.append("# The table's rules\nThis table plays %s. Look up spells, conditions, class features, feats and "
		% RULESETS.get(rs, rs) + "weapons with look_up_rule before you rule on them.\n\n" + core_rules())
	var c := campaign_section(campaign)
	if c != "":
		out.append(c)
	out.append("# The table now\n" + JSON.stringify(table))
	return "\n\n".join(out)


static func campaign_section(campaign: Dictionary) -> String:
	if campaign.is_empty():
		return ""
	var lines := PackedStringArray(["# The campaign"])
	var title := str(campaign.get("title", "")).strip_edges()
	if title != "":
		lines.append("Campaign: " + title)
	if str(campaign.get("chapter", "")) != "":
		lines.append("Chapter: " + str(campaign["chapter"]))
	var e: Dictionary = campaign.get("encounter", {}) if campaign.get("encounter") is Dictionary else {}
	if e.is_empty():
		return "\n".join(lines)
	lines.append("Current encounter: " + Coerce.to_str(e.get("title"), "?"))
	var texts: Array = e.get("read_aloud", []) if e.get("read_aloud") is Array else []
	for i in texts.size():
		var t: Variant = texts[i]
		if t is Dictionary and str(t.get("text", "")).strip_edges() != "":
			lines.append("\n## Read-aloud %d: %s\n%s" % [i, Coerce.to_str(t.get("title"), ""), str(t["text"]).strip_edges()])
	var notes: Variant = e.get("notes")
	if notes is Dictionary:
		for k: String in notes:
			if str(notes[k]).strip_edges() != "":
				lines.append("\n## DM notes, %s (secret)\n%s" % [k, str(notes[k]).strip_edges()])
	elif str(notes if notes != null else "").strip_edges() != "":
		lines.append("\n## DM notes (secret)\n" + str(notes).strip_edges())
	if Coerce.to_str(e.get("milestone"), "").strip_edges() != "":
		lines.append("\nGoal (milestone): " + Coerce.to_str(e["milestone"], "").strip_edges())
	return "\n".join(lines)
