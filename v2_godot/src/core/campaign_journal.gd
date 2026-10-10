class_name CampaignJournal
extends RefCounted

## Quests, NPCs (with the 5e attitudes) and story flags of a campaign (progress.json).

const QUEST_STATUSES: PackedStringArray = ["open", "done", "failed"]
const QUEST_LABELS := {"open": "Open", "done": "Done", "failed": "Failed"}
const QUEST_ICONS := {"open": "◯", "done": "✔", "failed": "✗"}
const ATTITUDES: PackedStringArray = ["friendly", "indifferent", "hostile"]
const ATTITUDE_LABELS := {"friendly": "Friendly", "indifferent": "Indifferent", "hostile": "Hostile"}
const ATTITUDE_ICONS := {"friendly": "🙂", "indifferent": "😐", "hostile": "😠"}
const MAX_TITLE := 120
const MAX_FLAGS := 200


static func new_quest(title: String, notes: String = "", stamp: Dictionary = {}) -> Dictionary:
	return {"id": CampaignLoot.new_id("q_"), "title": title.strip_edges().left(MAX_TITLE), "status": "open", "notes": notes,
		"added": stamp.duplicate(true)}


static func new_npc(npc_name: String, attitude: String = "indifferent", notes: String = "", stamp: Dictionary = {}) -> Dictionary:
	return {"id": CampaignLoot.new_id("n_"), "name": npc_name.strip_edges().left(MAX_TITLE),
		"attitude": attitude if attitude in ATTITUDES else "indifferent", "where": "", "notes": notes, "met": stamp.duplicate(true)}


static func status_of(quest: Dictionary) -> String:
	var s := Coerce.to_str(quest.get("status"), "open")
	return s if s in QUEST_STATUSES else "open"


static func attitude_of(npc: Dictionary) -> String:
	var a := Coerce.to_str(npc.get("attitude"), "indifferent")
	return a if a in ATTITUDES else "indifferent"


## The quest with a new status; leaving "open" stamps when ([param stamp]), going back to "open" drops it.
static func with_status(quest: Dictionary, status: String, stamp: Dictionary = {}) -> Dictionary:
	var q := quest.duplicate(true)
	q["status"] = status if status in QUEST_STATUSES else "open"
	if q["status"] == "open":
		q.erase("closed")
	elif status_of(quest) == "open":
		q["closed"] = stamp.duplicate(true)
	return q


## The timeline's line for a quest change ("" when nothing a session log needs changed).
static func quest_line(before: Dictionary, after: Dictionary) -> String:
	var title := Coerce.to_str(after.get("title"), "?")
	if before.is_empty():
		return "New quest: %s" % title
	if status_of(before) != status_of(after):
		match status_of(after):
			"done":
				return "Quest done: %s" % title
			"failed":
				return "Quest failed: %s" % title
		return "Quest open again: %s" % title
	return ""


static func npc_line(before: Dictionary, after: Dictionary) -> String:
	var who := Coerce.to_str(after.get("name"), "?")
	if before.is_empty():
		return "Met %s (%s)" % [who, attitude_of(after)]
	if attitude_of(before) != attitude_of(after):
		return "%s is now %s (was %s)" % [who, attitude_of(after), attitude_of(before)]
	return ""


## name -> bool; other values in the file are left out.
static func flags(v: Variant) -> Dictionary:
	var out := {}
	if typeof(v) != TYPE_DICTIONARY:
		return out
	for k: Variant in v:
		if typeof(v[k]) == TYPE_BOOL and str(k).strip_edges() != "":
			out[str(k)] = v[k]
	return out


## [param all] (progress.json "flags", other keys kept) with [param flag_name] set; null removes it.
static func with_flag(all: Variant, flag_name: String, on: Variant) -> Dictionary:
	var out: Dictionary = (all as Dictionary).duplicate(true) if typeof(all) == TYPE_DICTIONARY else {}
	var key := flag_name.strip_edges().left(MAX_TITLE)
	if key == "":
		return out
	if on == null:
		out.erase(key)
	elif out.has(key) or out.size() < MAX_FLAGS:
		out[key] = bool(on)
	return out
