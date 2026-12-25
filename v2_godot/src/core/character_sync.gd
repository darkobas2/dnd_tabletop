class_name CharacterSync
extends RefCounted

## The open encounter's creatures linked to their characters (owned by the Session): pushed in at launch, written
## back during play; V1's edits on the map are taken over or wait in [member pending] for the DM.

## A write to the store failed (once per failure streak; the next flush retries).
signal failed(error: String)
## edit() or an answer to V1's edits wrote the character.
signal edited(character_id: String)

var encounter: EncounterState = null
## creature id -> character id
var links: Dictionary = {}
## V1's edits waiting for the DM: [{character_id, creature_id, name, sprite, changes: CharacterLink.changes() entries}].
var pending: Array[Dictionary] = []
var last_error: String = ""

var _folder := ""
var _records: Dictionary = {}   # character id -> record as last read or written
var _read_only: Dictionary = {} # character id -> true: written by a newer version, never written here
var _dirty: Dictionary = {}     # creature id -> true
var _pushed_token: Dictionary = {} # creature id -> the token_path the character gave it
var _pushing := false
var _failing := false


static func load_records() -> Array[Dictionary]:
	return CharacterStore.list()


## Party rows completed from their characters (by sprite file): character_id, name, level, HP, AC, speed, initiative,
## the saved creature to reuse (creature_id) and a sheet naming the character for a new one. Duplicates are dropped.
static func party_rows(rows: Array[Dictionary], saved: Array[CreatureState], records: Array[Dictionary]) -> Array[Dictionary]:
	if records.is_empty():
		return rows
	var pairs := CharacterLink.match(saved, records)
	var reuse := {} # character id -> creature id
	for cid: String in pairs:
		reuse[pairs[cid]] = cid
	var out: Array[Dictionary] = []
	var seen := {}
	for row in rows:
		var rec := CharacterStore.find_by_sprite(Coerce.to_str(row.get("token_path", row.get("path")), "").get_file(), records)
		if rec.is_empty():
			out.append(row)
			continue
		var id := str(rec["id"])
		if seen.has(id):
			continue
		seen[id] = true
		var model := CharacterModel.new(rec)
		var r := row.duplicate(true)
		r["character_id"] = id
		r["creature_id"] = str(reuse.get(id, ""))
		var name := Coerce.to_str(rec.get("name"), "").strip_edges()
		if name != "":
			r["name"] = name
		r["level"] = maxi(1, model.total_level())
		r["hp"] = model.effective_hp_max()
		r["hp_max"] = model.effective_hp_max()
		r["ac"] = model.effective_ac()
		r["speed"] = model.effective_speed()
		r["initiative_modifier"] = model.effective_initiative()
		r["character_sheet"] = {CharacterLink.ID_KEY: id}
		out.append(r)
	return out


## Links the creatures of [param enc] that are characters and pushes the characters into them (update_creature:
## logged, saved). Returns {linked, seeded, imported, pending}.
func attach(enc: EncounterState, records: Array[Dictionary]) -> Dictionary:
	detach()
	var summary := {"linked": 0, "seeded": 0, "imported": 0, "pending": 0}
	if enc == null or enc.load_error != "" or records.is_empty():
		return summary
	encounter = enc
	_folder = CharacterLink.folder_key(enc.folder)
	for r in records:
		_records[str(r["id"])] = r
	var pairs := CharacterLink.match(enc.creatures, records)
	for c in enc.creatures.duplicate():
		if pairs.has(c.id):
			_link(c, _records[pairs[c.id]], summary)
	enc.creature_changed.connect(_on_creature_changed)
	enc.creature_removed.connect(_on_creature_removed)
	return summary


## Flush first. Unwritten changes are dropped here; the next launch finds the map differs from what links[map]
## remembers and takes them.
func detach() -> void:
	if encounter != null:
		if encounter.creature_changed.is_connected(_on_creature_changed):
			encounter.creature_changed.disconnect(_on_creature_changed)
		if encounter.creature_removed.is_connected(_on_creature_removed):
			encounter.creature_removed.disconnect(_on_creature_removed)
	encounter = null
	links.clear()
	pending.clear()
	_records.clear()
	_read_only.clear()
	_dirty.clear()
	_pushed_token.clear()
	_folder = ""
	_failing = false


func character_of(creature_id: String) -> String:
	return str(links.get(creature_id, ""))


func creature_of(character_id: String) -> String:
	for cid: String in links:
		if links[cid] == character_id:
			return cid
	return ""


## The character as last read or written ({} when not linked).
func record(character_id: String) -> Dictionary:
	return _records.get(character_id, {})


func record_ids() -> Array:
	return _records.keys()


## The linked character has table state its file does not hold yet.
func is_dirty(character_id: String) -> bool:
	for cid: String in _dirty:
		if links.get(cid) == character_id:
			return true
	return false


## A creature that came back to the map (TableHistory) is its character again; its state goes into the file.
func relink(creature_id: String, character_id: String) -> bool:
	var c := encounter.get_creature(creature_id) if encounter != null else null
	if c == null or not _records.has(character_id) or creature_of(character_id) != "":
		return false
	links[creature_id] = character_id
	_pushed_token[creature_id] = c.token_path
	_dirty[creature_id] = true
	return true


func has_pending_writes() -> bool:
	return not _dirty.is_empty()


## The creature linked to [param character_id] on the open table, else null.
func creature_for(character_id: String) -> CreatureState:
	var cid := creature_of(character_id)
	return encounter.get_creature(cid) if encounter != null and cid != "" else null


func is_read_only(character_id: String) -> bool:
	return _read_only.has(character_id)


## The record as the next flush would write it: with its creature's live state and the DM's edits at the table; the
## stored record when the character is not on the open table. {} when it cannot be read.
func live_record(character_id: String) -> Dictionary:
	var rec := record(character_id)
	if rec.is_empty():
		var r := CharacterStore.load_record(character_id)
		if not r["ok"]:
			last_error = str(r["error"])
			return {}
		rec = r["data"]
	var c := creature_for(character_id)
	if c == null or not _dirty.has(c.id):
		return rec.duplicate(true)
	return _written_back(rec.duplicate(true), c, _pending_keys(character_id))


## Writes a change to a character (the sheet, a rest, an XP award). [param change] gets a copy of the record — as the
## table shows it when the character is on the open map (its unwritten state is written first) — and returns the new
## one. The creature then shows the new numbers, V1 mirror and travelling state; [param log_text] is logged (type
## [param log_type]) instead of the generic "updated from the character" line. Away from a table only the store is
## written, the travelling state stamped with no table: a map the classic app changed meanwhile asks before it
## overrides the character. [param quiet]: no log line at all (bookkeeping such as a spell's rounds).
func edit(character_id: String, change: Callable, log_text: String = "", log_type: String = "edit", quiet: bool = false) -> Error:
	if _read_only.has(character_id):
		last_error = "%s was written by a newer version of the app; it is only read" % CharacterStore.path_for(character_id)
		return ERR_UNAVAILABLE
	var c := creature_for(character_id)
	if c == null:
		var stored := CharacterStore.modify(character_id, func(r: Dictionary) -> Dictionary:
			return CharacterEdits.stamped(r, _as_record(change.call(r.duplicate(true)), r), "", false))
		if stored != OK:
			last_error = CharacterStore.last_error
		elif _records.has(character_id):
			_records[character_id] = CharacterStore.last_record
			edited.emit(character_id)
		return stored
	if _dirty.has(c.id):
		flush()
		if _dirty.has(c.id):
			return ERR_FILE_CANT_WRITE
	var skip := _pending_keys(character_id)
	var holder := {"changed": false, "push": {}}
	var err := CharacterStore.modify(character_id, func(r: Dictionary) -> Dictionary:
		var x := _as_record(change.call(r.duplicate(true)), r)
		holder["changed"] = JSON.stringify(x) != JSON.stringify(r)
		x = CharacterEdits.stamped(r, x, _folder, true)
		var push := _push_for(c, x, CharacterModel.new(x, _db(x)), skip)
		holder["push"] = push
		var shown := c.duplicate_state()
		shown.apply_fields(push)
		var previous := _dict(_dict(x.get("links")).get(_folder))
		_set_link(x, _base_entry(shown, previous, skip, _dict(previous.get("state"))))
		return x)
	if err != OK:
		last_error = "%s: %s" % [c.name, CharacterStore.last_error]
		return err
	_records[character_id] = CharacterStore.last_record
	_push(c, holder["push"], log_text == "" and not quiet)
	if log_text != "" and holder["changed"] and not quiet:
		encounter.log_event(log_type, log_text, {"id": c.id, "character_id": character_id})
	edited.emit(character_id)
	return OK


## Writes the live state, and the DM's edits of the character's fields, of every changed linked creature.
func flush() -> Error:
	if encounter == null or _dirty.is_empty():
		return OK
	var result := OK
	for cid: String in _dirty.keys():
		var c := encounter.get_creature(cid)
		var rid := character_of(cid)
		if c == null or rid == "" or _read_only.has(rid):
			_dirty.erase(cid)
			continue
		var skip := _pending_keys(rid)
		var err := CharacterStore.modify(rid, func(r: Dictionary) -> Dictionary: return _written_back(r, c, skip))
		if err == OK:
			_dirty.erase(cid)
			_records[rid] = CharacterStore.last_record
			_refresh_numbers(c, _records[rid], skip)
		else:
			result = err
			last_error = "%s: %s" % [c.name, CharacterStore.last_error]
	if result == OK:
		_failing = false
	elif not _failing:
		_failing = true
		push_warning("CharacterSync: " + last_error)
		failed.emit(last_error)
	return result


## The DM's answer to V1's edits ([param character_id] "" = all): [param apply] takes the map's values into the
## characters, otherwise the characters' values replace them on the map.
func resolve(character_id: String, apply: bool) -> Error:
	var take := {}
	for p in pending:
		if character_id == "" or p["character_id"] == character_id:
			var answers: Dictionary = take.get(p["character_id"], {})
			for ch: Dictionary in p["changes"]:
				answers[ch["key"]] = apply
			take[p["character_id"]] = answers
	return resolve_keys(take)


## The DM's answers line by line: [param take] = {character id: {key: true (the map's value goes into the character) |
## false (the character's value replaces it on the map)}}; unanswered lines stay pending. The map's config.json is backed
## up before a character's values replace V1's, and a character file before the map's values change it.
func resolve_keys(take: Dictionary) -> Error:
	var result := OK
	var keep: Array[Dictionary] = []
	var config_saved := false
	for p in pending:
		var answers := _dict(take.get(p["character_id"]))
		var c := encounter.get_creature(str(p["creature_id"])) if encounter != null else null
		if c == null:
			continue
		var taken: Array[Dictionary] = []
		var kept: Array[Dictionary] = []
		var rest: Array[Dictionary] = []
		for ch: Dictionary in p["changes"]:
			if not answers.has(ch["key"]):
				rest.append(ch)
			else:
				(taken if Coerce.to_bool(answers[ch["key"]], false) else kept).append(ch)
		if taken.is_empty() and kept.is_empty():
			keep.append(p)
			continue
		var rid := str(p["character_id"])
		var err := OK
		if not kept.is_empty() and not config_saved:
			err = ConfigManager.write_backup(encounter.folder.path_join(ConfigManager.CONFIG_FILE))
			config_saved = err == OK
			last_error = "%s: no backup of config.json: %s" % [c.name, ConfigManager.last_error] if err != OK else last_error
		if err == OK and not taken.is_empty() and not _read_only.has(rid):
			err = CharacterStore.backup(rid)
			last_error = "%s: no backup of the character: %s" % [c.name, CharacterStore.last_error] if err != OK else last_error
		var skip := _skip_of(rest)
		var holder := {}
		var change := func(r: Dictionary) -> Dictionary:
			var db := _db(r)
			var x := CharacterLink.apply_changes(r, taken, db) if not taken.is_empty() else r
			if taken.any(func(ch: Dictionary) -> bool: return ch["group"] == "state"):
				x = _with_state(x, {}, true)
			var push := _push_for(c, x, CharacterModel.new(x, db), skip)
			holder["push"] = push
			var shown := c.duplicate_state()
			shown.apply_fields(push)
			var previous := _dict(_dict(x.get("links")).get(_folder))
			_set_link(x, _base_entry(shown, previous, skip, _dict(previous.get("state"))))
			return x
		if err == OK:
			if _read_only.has(rid):
				change.call(record(rid).duplicate(true))
			else:
				err = CharacterStore.modify(rid, change)
				if err != OK:
					last_error = "%s: %s" % [c.name, CharacterStore.last_error]
		if err != OK:
			result = err
			keep.append(p)
			continue
		if not _read_only.has(rid):
			_records[rid] = CharacterStore.last_record
		_push(c, holder["push"])
		edited.emit(rid)
		if not rest.is_empty():
			var left := p.duplicate()
			left["changes"] = rest
			keep.append(left)
	pending = keep
	return result


func _link(c: CreatureState, rec: Dictionary, summary: Dictionary) -> void:
	var rid := str(rec["id"])
	var db := _db(rec)
	var all := _dict(rec.get("links"))
	var own := all.has(_folder)
	var base := _dict(all.get(_folder, all.get(CharacterLink.ANY_TABLE, {})))
	var model := CharacterModel.new(rec, db)
	var found := CharacterLink.changes(c, CharacterLink.fields_for(rec, model, c),
		CharacterLink.mirror(rec, model, c.character_sheet), base)
	var st := _dict(rec.get("state"))
	# The first table a character is played on after it was created (or adopted) gives its live state.
	var first_sync := Coerce.to_str(st.get("updated"), "") == ""
	# links[map].state is what this very creature showed when V2 last wrote or read it (a new creature is untouched).
	var same := own and Coerce.to_str(base.get("creature"), "") == c.id
	var known_state := _dict(base.get("state")) if same else {}
	var was_state := known_state if not known_state.is_empty() else CharacterLink.untouched_state(c)
	if not first_sync:
		# HP and lasting conditions changed here since then (the classic app, or a character write that failed): the
		# map is newer when the character's state last came from it.
		var take := same and Coerce.to_str(st.get("from"), "") == _folder
		found.append_array(CharacterLink.state_changes(c, _push_for(c, rec, model, _skip_of(found)), known_state, take))
	var auto: Array[Dictionary] = []
	var ask: Array[Dictionary] = []
	for ch in found:
		(auto if ch["kind"] == "auto" else ask).append(ch)
	var took_state := auto.any(func(ch: Dictionary) -> bool: return ch["group"] == "state")
	var updated := rec
	if not auto.is_empty():
		updated = CharacterLink.apply_changes(updated, auto, db)
	if first_sync or took_state:
		updated = _with_state(updated, CharacterLink.state_of(c, updated) if first_sync else {}, true)
	var skip := _skip_of(ask)
	var push := _push_for(c, updated, CharacterModel.new(updated, db), skip)
	_push(c, push)
	links[c.id] = rid
	if not auto.is_empty():
		var lines := PackedStringArray()
		for ch in auto:
			lines.append(CharacterLink.describe(ch))
		encounter.log_event("edit", "%s: this map's values go into the character (%s)" % [c.name, "; ".join(lines)],
			{"id": c.id, "character_id": rid, "fields": auto.map(func(ch: Dictionary) -> String: return ch["key"])})
	var entry := _base_entry(c, base, skip, was_state)
	if CharacterRecord.version_of(rec) > CharacterRecord.VERSION:
		_read_only[rid] = true
	else:
		var err := CharacterStore.modify(rid, func(r: Dictionary) -> Dictionary:
			var x := CharacterLink.apply_changes(r, auto, db) if not auto.is_empty() else r
			if first_sync or took_state:
				x = _with_state(x, CharacterLink.state_of(c, x) if first_sync else {}, true)
			_set_link(x, entry)
			return x)
		if err == OK:
			_records[rid] = CharacterStore.last_record
		else:
			last_error = "%s: %s" % [c.name, CharacterStore.last_error]
			push_warning("CharacterSync: " + last_error)
			failed.emit(last_error)
	summary["linked"] = int(summary["linked"]) + 1
	summary["seeded"] = int(summary["seeded"]) + (1 if first_sync else 0)
	summary["imported"] = int(summary["imported"]) + auto.size()
	if not ask.is_empty():
		pending.append({"character_id": rid, "creature_id": c.id, "name": c.name,
			"sprite": Coerce.to_str(rec.get("sprite"), ""), "changes": ask})
		summary["pending"] = int(summary["pending"]) + 1


## Fields, sheet mirror and carried state for the creature; [param skip]: keys that keep the map's value while the DM
## has not decided ("character_sheet" keeps V1's sheet).
func _push_for(c: CreatureState, rec: Dictionary, model: CharacterModel, skip: Array) -> Dictionary:
	var push := {}
	var fields := CharacterLink.fields_for(rec, model, c)
	for k: String in fields:
		if not k in skip:
			push[k] = fields[k]
	if not "character_sheet" in skip:
		push["character_sheet"] = CharacterLink.mirror(rec, model, c.character_sheet)
	var carried := CharacterLink.carry(rec, model, c)
	for k: String in carried:
		if not k in skip:
			push[k] = carried[k]
	if push.has("hp"):
		push["hp"] = mini(int(push["hp"]), int(push.get("hp_max", c.hp_max)))
	return push


## The numbers Exhaustion changes, once the table changed the Exhaustion condition (the creature shows the new speed,
## initiative and max HP; a later write-back must not take the old ones for the DM's edits).
func _refresh_numbers(c: CreatureState, rec: Dictionary, skip: Array) -> void:
	var fields := CharacterLink.fields_for(rec, CharacterModel.new(rec, _db(rec)), c)
	var push := {}
	for k: String in ["hp_max", "speed", "initiative_modifier"]:
		if not k in skip and Coerce.to_int(c.get(k), 0) != int(fields[k]):
			push[k] = fields[k]
	if push.has("hp_max") and c.hp > int(push["hp_max"]):
		push["hp"] = int(push["hp_max"])
	if not push.is_empty():
		_push(c, push, false)


func _push(c: CreatureState, push: Dictionary, log_it: bool = true) -> void:
	_pushing = true
	encounter.update_creature(c.id, push, &"character", log_it)
	_pushing = false
	_pushed_token[c.id] = c.token_path


## What the map shows now (the base CharacterLink.changes compares with): creature fields, V1's sheet keys and the
## travelling state of [param shown]; undecided keys ([param skip]) keep [param previous]'s values (the state ones
## [param was_state]'s), so they are asked again.
func _base_entry(shown: CreatureState, previous: Dictionary, skip: Array, was_state: Dictionary) -> Dictionary:
	var fields := _dict(previous.get("fields")).duplicate()
	for k in CharacterLink.CREATURE_KEYS:
		if not k in skip:
			fields[k] = shown.get(k)
	var entry := {"creature": shown.id, "fields": fields}
	if not "character_sheet" in skip and typeof(shown.character_sheet) == TYPE_DICTIONARY:
		var sheet := {}
		for k in CharacterLink.V1_SHEET_KEYS:
			sheet[k] = Coerce.deep_copy((shown.character_sheet as Dictionary).get(k))
		entry["sheet"] = sheet
	elif previous.has("sheet"):
		entry["sheet"] = Coerce.deep_copy(previous["sheet"])
	var now := CharacterLink.table_state(shown)
	var state := {}
	for k in CharacterLink.STATE_KEYS:
		state[k] = Coerce.deep_copy(was_state.get(k) if k in skip else now[k])
	entry["state"] = state
	return entry


func _written_back(r: Dictionary, c: CreatureState, skip: Array) -> Dictionary:
	var db := _db(r)
	var edits := CharacterLink.creature_edits(c, CharacterLink.fields_for(r, CharacterModel.new(r, db), c), skip)
	var out := CharacterLink.apply_changes(r, edits, db) if not edits.is_empty() else r
	var sprite := _new_sprite(c, out)
	if sprite != "":
		out = CharacterRecord.with_basics(out, {"sprite": sprite})
	var st := CharacterLink.state_of(c, out)
	for k: Variant in skip:
		st.erase(k)
	if "conditions" in skip:
		st.erase("exhaustion")
	out = _with_state(out, st)
	var previous := _dict(_dict(out.get("links")).get(_folder))
	# The sheet base stays what V2 last pushed: a sheet V1 saved meanwhile is still found at the next launch.
	_set_link(out, _base_entry(c, previous, skip + ["character_sheet"], _dict(previous.get("state"))))
	return out


## The creature's token file when the DM gave it another player sprite that no other character uses, else "".
func _new_sprite(c: CreatureState, rec: Dictionary) -> String:
	var file := c.token_path.get_file()
	if file == "" or file == Coerce.to_str(rec.get("sprite"), "") or c.token_path == str(_pushed_token.get(c.id, "")):
		return ""
	var sprites := ConfigManager.get_base_dir().path_join("player_sprites")
	if ConfigManager.absolute_path(c.token_path).get_base_dir() != sprites \
			or not FileAccess.file_exists(sprites.path_join(file)):
		return ""
	for id: String in _records:
		if id != str(rec.get("id", "")) and Coerce.to_str((_records[id] as Dictionary).get("sprite"), "") == file:
			return ""
	return file


## [param patch] merged into the state; updated / from are stamped when that changed it (or [param stamp]).
func _with_state(rec: Dictionary, patch: Dictionary, stamp: bool = false) -> Dictionary:
	var out := rec.duplicate(true)
	var st := _dict(out.get("state")).duplicate(true)
	var before := JSON.stringify(st)
	st.merge(patch, true)
	if stamp or JSON.stringify(st) != before:
		st["updated"] = CharacterStore.now_iso()
		st["from"] = _folder
	out["state"] = st
	return out


func _set_link(rec: Dictionary, entry: Dictionary) -> void:
	var all := _dict(rec.get("links")).duplicate(true)
	all[_folder] = entry
	rec["links"] = all


## Keys whose V1 edit is still undecided (the write-back leaves them alone).
func _pending_keys(character_id: String) -> Array:
	var out := []
	for p in pending:
		if p["character_id"] == character_id:
			out.append_array(_skip_of(p["changes"]))
	return out


## The keys CharacterLink.changes() entries hold back: creature fields and travelling state by key, sheet keys as
## "character_sheet" (V1's whole sheet stays).
static func _skip_of(changes: Array) -> Array:
	var out := []
	for ch: Dictionary in changes:
		var k := "character_sheet" if ch["group"] == "sheet" else str(ch["key"])
		if not k in out:
			out.append(k)
	return out


## Moves, visibility and initiative stay on the map.
func _on_creature_changed(c: CreatureState, what: StringName) -> void:
	if not _pushing and links.has(c.id) and what in [&"hp", &"conditions", &"stats"]:
		_dirty[c.id] = true


func _on_creature_removed(c: CreatureState) -> void:
	links.erase(c.id)
	_dirty.erase(c.id)
	pending.assign(pending.filter(func(p: Dictionary) -> bool: return p["creature_id"] != c.id))


static func _db(rec: Dictionary) -> RulesDB:
	return RulesDB.load_ruleset(Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET))


## A change's result, or [param fallback] when it returned no record.
static func _as_record(v: Variant, fallback: Dictionary) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else fallback


static func _dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}
