class_name TableHistory
extends RefCounted

## The table's undo and redo (owned by the Session): after every change the table is compared with how it was before,
## and what differs is one step. One DM action is one step, because everything a click does happens in one frame. A step
## covers creatures, areas, walls, cover, initiative and turns, what a turn has spent and the characters' files (slots,
## resources, Concentration). An undo puts back only what the step changed and the table still shows.

signal changed()
## The phones' and the AI DM's lists of changes follow (step id).
signal step_undone(id: int)
signal step_redone(id: int)

const MAX_STEPS := 100
const LABEL_MAX := 90
## Marks the log lines of an undone step (summaries and the AI DM skip them).
const UNDONE := "undone"
## Bookkeeping of a character file, never undone.
const RECORD_SKIP: PackedStringArray = ["format", "rev", "id", "links"]
const STATE_SKIP: PackedStringArray = ["updated", "from"]
## State a character on the table takes from its creature (not Exhaustion: its file lowers the numbers by it).
const LIVE_STATE: PackedStringArray = ["hp", "hp_temp", "conditions", "death_saves"]
const STATE_PREFIX := "state/"
## Log types that only name a step when it has no better line.
const WEAK_TYPES: PackedStringArray = ["dice", "info", "edit"]

var encounter: EncounterState = null

var _sync: CharacterSync = null
var _spells: SpellTracker = null
var _turns: TurnEconomy = null
## The table as of the last step: section -> id -> key -> value ("walls", "hidden", "combat", "links" and "out" have the
## one id "").
var _image: Dictionary = {}
## Steps, oldest first: {id, label, entries (log lines), tag, diff: section -> id -> key -> [had, before, has, after]}.
var _undo: Array[Dictionary] = []
var _redo: Array[Dictionary] = []
var _next_id := 1
var _entries: Array[Dictionary] = []
var _tag := ""
var _tag_closes := false
var _pending := false
var _applying := false
var _flat_records: Dictionary = {} # character id -> {src, flat}
var _cells_dirty := true


func attach(enc: EncounterState, sync: CharacterSync = null, spells: SpellTracker = null, turns: TurnEconomy = null) -> void:
	detach()
	if enc == null or enc.load_error != "":
		return
	encounter = enc
	_sync = sync
	_spells = spells
	_turns = turns
	for pair: Array in _links():
		(pair[0] as Signal).connect(pair[1])
	rebase()


func detach() -> void:
	if encounter == null:
		return
	for pair: Array in _links():
		if (pair[0] as Signal).is_connected(pair[1]):
			(pair[0] as Signal).disconnect(pair[1])
	encounter = null
	_sync = null
	_spells = null
	_turns = null
	_image = {}
	_flat_records.clear()
	clear()


func clear() -> void:
	_undo.clear()
	_redo.clear()
	_drop_pending()
	changed.emit()


## The table as it is now is the start of the next step (another program's changes, a map just opened).
func rebase() -> void:
	_drop_pending()
	_cells_dirty = true
	if encounter != null:
		_image = _capture()


## Closes the step being made now instead of at the end of the frame. Returns its id, 0 when nothing changed.
func settle() -> int:
	if not _pending or encounter == null or _applying:
		return 0
	_pending = false
	var now := _capture()
	var diff := _diff(_image, now)
	_image = now
	var lines := _entries
	var tag := _tag if _tag != "" else _cast_tag(diff)
	var closes := _tag_closes
	_entries = []
	_tag = ""
	_tag_closes = false
	if diff.is_empty():
		return 0
	_redo.clear()
	var last: Dictionary = _undo.back() if not _undo.is_empty() else {}
	if tag != "" and str(last.get("tag", "")) == tag:
		_merge(last["diff"], diff)
		(last["entries"] as Array).append_array(lines)
		if closes:
			last["tag"] = ""
		changed.emit()
		return int(last["id"])
	var step := {"id": _next_id, "label": _label(lines, diff), "entries": lines, "tag": "" if closes else tag, "diff": diff}
	_next_id += 1
	_undo.append(step)
	if _undo.size() > MAX_STEPS:
		_undo.pop_front()
	changed.emit()
	return int(step["id"])


## Changes that only follow from the last step (a character's file written, its numbers refreshed) belong to it.
func absorb() -> void:
	if encounter == null or _applying:
		return
	var now := _capture()
	var diff := _diff(_image, now)
	_image = now
	_drop_pending()
	if not diff.is_empty() and _redo.is_empty() and not _undo.is_empty():
		_merge(_undo.back()["diff"], diff)


## Steps with the same [param tag] right after each other are one (a spell cast, placed and resolved); [param closes]:
## this one is the last of them.
func tag(p_tag: String, closes: bool = false) -> void:
	if _pending:
		_tag = p_tag
		_tag_closes = closes


## What changes next belongs to the last step (the DM placed an area a phone asked for, now it is cast).
func join_last() -> void:
	if not _pending and not _undo.is_empty():
		_undo.back()["tag"] = "+"
		_tag = "+"
		_tag_closes = true


func can_undo() -> bool:
	return _pending or not _undo.is_empty()


func can_redo() -> bool:
	return not _pending and not _redo.is_empty()


func undo_label() -> String:
	return str(_undo.back()["label"]) if not _undo.is_empty() else ""


func redo_label() -> String:
	return str(_redo.back()["label"]) if not _redo.is_empty() else ""


## The newest step's id (0 = none).
func last_id() -> int:
	return int(_undo.back()["id"]) if not _undo.is_empty() else 0


## The last [param count] steps, newest first: [{id, label}].
func steps(count: int = 10) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(_undo.size() - 1, maxi(-1, _undo.size() - 1 - count), -1):
		out.append({"id": _undo[i]["id"], "label": _undo[i]["label"]})
	return out


## Takes the last step back: {ok, label, missed (names of what changed since and stays)}.
func undo() -> Dictionary:
	settle()
	return _step(_undo, _redo, false)


func redo() -> Dictionary:
	settle()
	return _step(_redo, _undo, true)


## Undoes every step back to and with [param id]; the number undone.
func undo_to(id: int) -> int:
	settle()
	if not _undo.any(func(s: Dictionary) -> bool: return s["id"] == id):
		return 0
	var n := 0
	while not _undo.is_empty():
		var last := last_id()
		undo()
		n += 1
		if last == id:
			break
	return n


func _step(from: Array[Dictionary], to: Array[Dictionary], forward: bool) -> Dictionary:
	if encounter == null or from.is_empty():
		return {"ok": false, "label": "", "missed": PackedStringArray()}
	var step: Dictionary = from.pop_back()
	_applying = true
	encounter.begin_restore()
	var missed := _apply(step["diff"], forward)
	for e: Dictionary in step["entries"]:
		if forward:
			(e["data"] as Dictionary).erase(UNDONE)
		else:
			(e["data"] as Dictionary)[UNDONE] = true
	encounter.log_event("edit", "%s: %s%s" % ["Redone" if forward else "Undone", step["label"],
		" (changed since and left: %s)" % ", ".join(missed) if not missed.is_empty() else ""], {})
	encounter.end_restore()
	_applying = false
	to.append(step)
	rebase()
	if forward:
		step_redone.emit(int(step["id"]))
	else:
		step_undone.emit(int(step["id"]))
	changed.emit()
	return {"ok": true, "label": step["label"], "missed": missed}


func _links() -> Array:
	var out := [[encounter.changed, _on_changed], [encounter.hidden_changed, _on_cells], [encounter.walls_changed, _on_cells],
		[encounter.log_added, _on_log]]
	if _sync != null:
		out.append([_sync.edited, _on_id_changed])
	if _turns != null:
		out.append([_turns.changed, _on_id_changed])
	return out


func _on_changed() -> void:
	if _applying or _pending:
		return
	_pending = true
	settle.call_deferred()


func _on_id_changed(_id: String) -> void:
	_on_changed()


func _on_cells() -> void:
	_cells_dirty = true
	_on_changed()


func _on_log(entry: Dictionary) -> void:
	if not _applying:
		_entries.append(entry)
		_on_changed()


func _drop_pending() -> void:
	_pending = false
	_entries = []
	_tag = ""
	_tag_closes = false


# ---- the table's image

func _capture() -> Dictionary:
	var img := {"creatures": {}, "effects": {}, "records": {}, "turns": {}, "casts": {}}
	var out := {}
	for c in encounter.creatures:
		img["creatures"][c.id] = c.to_dict()
		if not encounter.initiative.has_combatant(c):
			out[c.id] = true
	for e in encounter.effects:
		img["effects"][e.id] = e.to_dict()
	img["out"] = {"": out}
	if _cells_dirty or not _image.has("walls"):
		_cells_dirty = false
		img["walls"] = {"": encounter.walls.duplicate()}
		img["hidden"] = {"": encounter.hidden.duplicate()}
	else:
		img["walls"] = _image["walls"]
		img["hidden"] = _image["hidden"]
	var combat := encounter.combat_state()
	if _spells != null:
		combat["last_round"] = _spells.last_round()
		img["casts"] = _spells.turn_casts()
	img["combat"] = {"": combat}
	if _turns != null:
		img["turns"] = _turns.spent_state()
	if _sync != null:
		img["links"] = {"": _sync.links.duplicate()}
		for cid in _sync.record_ids():
			img["records"][cid] = _flat_record(cid)
	else:
		img["links"] = {"": {}}
	return img


## A character file's keys, the state's one level deeper; as the table shows it while its creature is unwritten.
func _flat_record(cid: String) -> Dictionary:
	var rec := _sync.record(cid)
	var live := _sync.is_dirty(cid)
	var kept: Dictionary = _flat_records.get(cid, {})
	if not live and not kept.is_empty() and is_same(kept["src"], rec):
		return kept["flat"]
	var src := _sync.live_record(cid) if live else rec
	var flat := {}
	for k: String in src:
		if k == "state" and typeof(src[k]) == TYPE_DICTIONARY:
			for s: String in src[k]:
				if not s in STATE_SKIP:
					flat[STATE_PREFIX + s] = src[k][s]
		elif not k in RECORD_SKIP:
			flat[k] = src[k]
	if live:
		_flat_records.erase(cid)
	else:
		_flat_records[cid] = {"src": rec, "flat": flat}
	return flat


func _diff(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := {}
	for section: String in b:
		var was: Dictionary = a.get(section, {})
		var now: Dictionary = b[section]
		if is_same(was, now) or was == now:
			continue
		var ids := {}
		for id: String in _keys(was, now):
			var d := _diff_keys(was.get(id, {}), now.get(id, {}))
			if section == "records" and _on_table(a, b, id):
				for k in LIVE_STATE:
					d.erase(STATE_PREFIX + k)
			if not d.is_empty():
				ids[id] = d
		if not ids.is_empty():
			out[section] = ids
	return out


static func _diff_keys(was: Dictionary, now: Dictionary) -> Dictionary:
	var out := {}
	if is_same(was, now):
		return out
	for k: Variant in _keys(was, now):
		if was.has(k) != now.has(k) or not _same(was.get(k), now.get(k)):
			out[k] = [was.has(k), was.get(k), now.has(k), now.get(k)]
	return out


static func _keys(a: Dictionary, b: Dictionary) -> Array:
	var out := a.keys()
	for k: Variant in b:
		if not a.has(k):
			out.append(k)
	return out


static func _same(a: Variant, b: Variant) -> bool:
	var ta := typeof(a)
	var tb := typeof(b)
	if ta == tb:
		return a == b
	return ta in [TYPE_INT, TYPE_FLOAT] and tb in [TYPE_INT, TYPE_FLOAT] and a == b


## [param cid] was a creature on the table before or after: its HP and conditions are the creature's.
static func _on_table(a: Dictionary, b: Dictionary, cid: String) -> bool:
	for img: Dictionary in [a, b]:
		if ((img.get("links", {}) as Dictionary).get("", {}) as Dictionary).values().has(cid):
			return true
	return false


## [param more] happened after [param diff]: both as one change, in place.
static func _merge(diff: Dictionary, more: Dictionary) -> void:
	for section: String in more:
		var ids: Dictionary = diff.get_or_add(section, {})
		for id: String in more[section]:
			var keys: Dictionary = ids.get_or_add(id, {})
			for k: Variant in more[section][id]:
				var e: Array = more[section][id][k]
				if keys.has(k):
					e = [keys[k][0], keys[k][1], e[2], e[3]]
				if e[0] == e[2] and _same(e[1], e[3]):
					keys.erase(k)
				else:
					keys[k] = e
			if keys.is_empty():
				ids.erase(id)
		if ids.is_empty():
			diff.erase(section)


# ---- putting a step back

## Returns the names of what changed since and was left alone.
func _apply(diff: Dictionary, forward: bool) -> PackedStringArray:
	var missed := {}
	var want := {}
	for section: String in diff:
		want[section] = {}
		for id: String in diff[section]:
			var now: Dictionary = (_image.get(section, {}) as Dictionary).get(id, {})
			var keys: Dictionary = diff[section][id]
			var name := _name_of(section, id, keys)
			var whole := section in ["creatures", "effects"]
			var creates := whole and keys.has("id") and bool(keys["id"][2 if forward else 0])
			if whole and ((now.is_empty() and not creates) or (creates and not now.is_empty())):
				missed[name] = true
				continue
			var patch := {}
			for k: Variant in keys:
				var e: Array = keys[k]
				var from := [e[0], e[1]] if forward else [e[2], e[3]]
				var to := [e[2], e[3]] if forward else [e[0], e[1]]
				if now.has(k) == from[0] and _same(now.get(k), from[1]):
					patch[k] = to
				elif now.has(k) != to[0] or not _same(now.get(k), to[1]):
					missed[name] = true
			if not patch.is_empty():
				want[section][id] = patch
	_restore_existence(want)
	for cid: String in want.get("records", {}):
		if _sync.edit(cid, _with_keys.bind(want["records"][cid]), "", "edit", true) != OK:
			missed[_name_of("records", cid, {})] = true
	for id: String in want.get("creatures", {}):
		encounter.restore_creature(id, _fields(want["creatures"][id]))
	for id: String in want.get("effects", {}):
		encounter.restore_effect(id, _fields(want["effects"][id]))
	if want.has("walls") or want.has("hidden"):
		encounter.restore_cells(_cells(want, "walls"), _cells(want, "hidden"))
	_restore_combat(want)
	return PackedStringArray(missed.keys())


## Creatures and areas that come or go, and the characters they are.
func _restore_existence(want: Dictionary) -> void:
	for section: String in ["creatures", "effects"]:
		var ids: Dictionary = want.get(section, {})
		for id: String in ids.keys():
			if not ids[id].has("id"):
				continue
			var fields: Variant = _fields(ids[id]) if bool(ids[id]["id"][0]) else null
			if section == "creatures":
				encounter.restore_creature(id, fields)
			else:
				encounter.restore_effect(id, fields)
			ids.erase(id)
	if _sync != null:
		var links: Dictionary = (want.get("links", {}) as Dictionary).get("", {})
		for id: String in links:
			if bool(links[id][0]):
				_sync.relink(id, str(links[id][1]))


func _restore_combat(want: Dictionary) -> void:
	var combat: Dictionary = (_image["combat"][""] as Dictionary).duplicate()
	var out: Dictionary = (_image["out"][""] as Dictionary).duplicate()
	for pair: Array in [["combat", combat], ["out", out]]:
		var patch: Dictionary = (want.get(pair[0], {}) as Dictionary).get("", {})
		for k: Variant in patch:
			if patch[k][0]:
				pair[1][k] = patch[k][1]
			else:
				pair[1].erase(k)
	encounter.restore_combat(combat, out)
	if _spells != null:
		_spells.restore(_patched("casts", want), int(combat.get("last_round", 0)))
	if _turns != null:
		_turns.restore(_patched("turns", want))


## The image's [param section] with the wanted keys set.
func _patched(section: String, want: Dictionary) -> Dictionary:
	var out: Dictionary = (_image.get(section, {}) as Dictionary).duplicate(true)
	for id: String in want.get(section, {}):
		var mine: Dictionary = out.get_or_add(id, {})
		for k: String in want[section][id]:
			var to: Array = want[section][id][k]
			if to[0]:
				mine[k] = Coerce.deep_copy(to[1])
			else:
				mine.erase(k)
		if mine.is_empty():
			out.erase(id)
	return out


## Keys to write; null removes one.
static func _fields(patch: Dictionary) -> Dictionary:
	var out := {}
	for k: String in patch:
		out[k] = Coerce.deep_copy(patch[k][1]) if patch[k][0] else null
	return out


static func _cells(want: Dictionary, section: String) -> Dictionary:
	var out := {}
	var patch: Dictionary = (want.get(section, {}) as Dictionary).get("", {})
	for cell: Vector2i in patch:
		out[cell] = bool(patch[cell][0])
	return out


static func _with_keys(rec: Dictionary, patch: Dictionary) -> Dictionary:
	for k: String in patch:
		var at: Dictionary = rec
		var key := k
		if k.begins_with(STATE_PREFIX):
			at = rec.get_or_add("state", {})
			key = k.trim_prefix(STATE_PREFIX)
		if patch[k][0]:
			at[key] = Coerce.deep_copy(patch[k][1])
		else:
			at.erase(key)
	return rec


# ---- names

func _name_of(section: String, id: String, keys: Dictionary) -> String:
	match section:
		"creatures", "effects":
			var now: Dictionary = (_image.get(section, {}) as Dictionary).get(id, {})
			if now.has("name"):
				return str(now["name"])
			if keys.has("name"):
				return str(keys["name"][3] if keys["name"][2] else keys["name"][1])
			return "a creature" if section == "creatures" else "an area"
		"records":
			return Coerce.to_str(_sync.record(id).get("name"), "a character")
		"turns", "casts":
			var c := encounter.get_creature(id)
			return c.name if c != null else "a turn"
		"walls", "hidden":
			return "walls" if section == "walls" else "cover"
	return "the initiative"


func _label(lines: Array[Dictionary], diff: Dictionary) -> String:
	var weak := ""
	for e in lines:
		var text := str(e["text"])
		if not str(e["type"]) in WEAK_TYPES:
			return _short(text)
		if weak == "" and str(e["type"]) != "dice":
			weak = text
	if weak != "":
		return _short(weak)
	for section: String in ["creatures", "effects", "records", "turns", "casts", "hidden", "walls"]:
		if not diff.has(section):
			continue
		var id: String = (diff[section] as Dictionary).keys()[0]
		var keys: Dictionary = diff[section][id]
		var n := keys.size()
		match section:
			"walls":
				return "%d wall cell%s" % [n, "" if n == 1 else "s"]
			"hidden":
				return "Cover: %d square%s" % [n, "" if n == 1 else "s"]
			"creatures":
				return "%s %s" % [_name_of(section, id, keys), "turned" if keys.keys() == [CreatureState.FACING_KEY] else "changed"]
			"turns", "casts":
				return "%s's actions" % _name_of(section, id, keys)
		return "%s changed" % _name_of(section, id, keys)
	return "Initiative"


static func _short(text: String) -> String:
	return text if text.length() <= LABEL_MAX else text.left(LABEL_MAX - 1) + "…"


## "cast:<id>" when the step put a cast spell's area on the map: it joins the cast before it.
static func _cast_tag(diff: Dictionary) -> String:
	for id: String in diff.get("effects", {}):
		var keys: Dictionary = diff["effects"][id]
		if not keys.has("id") or not keys["id"][2] or not keys.has(MapEffect.SPELL_KEY):
			continue
		var cast := cast_tag(keys[MapEffect.SPELL_KEY][3])
		if cast != "":
			return cast
	return ""


## The tag() of the cast with these spell details ("" when unknown).
static func cast_tag(info: Variant) -> String:
	var id := str((info as Dictionary).get("cast_id", "")) if typeof(info) == TYPE_DICTIONARY else ""
	return "cast:" + id if id != "" else ""
