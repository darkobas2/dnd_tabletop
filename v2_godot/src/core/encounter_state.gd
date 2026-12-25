class_name EncounterState
extends RefCounted

## The single source of truth for one open encounter: every mutation validates, logs with V1's texts and emits
## [signal changed] exactly once (the Session autosaves on it); loading is silent.

signal creature_added(c: CreatureState)
signal creature_removed(c: CreatureState)
## [param what]: &"hp", &"conditions", &"position", &"visibility", &"initiative", &"stats".
signal creature_changed(c: CreatureState, what: StringName)
signal effect_added(e: MapEffect)
signal effect_removed(e: MapEffect)
signal effect_changed(e: MapEffect)
signal walls_changed()
## Cells covered from the players or uncovered (hidden areas; saved by HiddenAreas, not with the encounter).
signal hidden_changed()
## Order, turn, round, in-combat state or membership; at most once per mutation.
signal combat_changed()
signal log_added(entry: Dictionary)
## Autosave trigger; exactly once per public mutation.
signal changed()
signal geometry_changed(geo: GridGeometry)
## A concentrating creature took damage and kept its Concentrating condition: it makes a Constitution save.
signal concentration_check(c: CreatureState, dc: int, damage: int)

## Top-level config key with each map's own walls, {"<map file>": [[gx, gy], ...]}. V1's viewer keeps unknown keys and
## goes on using its folder-wide "walls" list, which V2 only reads: a map without an entry shows that list.
const WALLS_BY_MAP := "walls_by_map"
## Key in maps[file].scan_data holding a copy of the map's own walls (see mirror_walls).
const WALLS_COPY := "v2_walls"

static var _animated_rx: RegEx = null

## V1 keeps the encounter state per map directory.
var folder: String = ""
var map_path: String = ""
## Picks the walls (WALLS_BY_MAP); "" = V1's folder-wide list. Set before load_from_config().
var map_file: String = ""
## config.json is also the folder config V1's launcher rewrites (ConfigManager.launcher_rewrites): the map's own walls
## are also kept in maps[map_file].scan_data, which that rewrite passes through. Set before load_from_config().
var mirror_walls: bool = false
## Grid cols x rows (adventure maps[file] w/h).
var dims: Vector2i = Vector2i(GridGeometry.DEFAULT_COLS, GridGeometry.DEFAULT_COLS)
var geometry: GridGeometry = GridGeometry.new()
var creatures: Array[CreatureState] = []
var effects: Array[MapEffect] = []
## Vector2i -> true: the walls of [member map_file].
var walls: Dictionary = {}
## Vector2i -> true: cells the players do not see yet (the DM's cover; HiddenAreas loads and saves them).
var hidden: Dictionary = {}
var initiative: InitiativeTracker = InitiativeTracker.new()
@warning_ignore("shadowed_global_identifier")
var log: CombatLog = CombatLog.new()
## Optional (creature, damage) -> int: the Constitution save DC to keep concentrating under the creature's rules
## (2024 caps it at 30); unset: max(10, half the damage).
var concentration_dc_rule: Callable = Callable()
## Set while a player's change is applied: every log line it makes carries data.source (e.g. "player:s_7f3a1c").
var log_source: String = ""
## The file contents last loaded, saved or pulled.
var raw_config: Dictionary = {}
## Non-empty when config.json is unreadable or has a wrong-shaped V1 key: saving is refused.
var load_error: String = ""
## {size, mtime, md5} of config.json at the last load/save (ConfigManager maintains it).
var file_state: Dictionary = {}

var _by_id: Dictionary = {}
var _creature_cbs: Dictionary = {}
var _raw_bad_creatures: Array = []
var _raw_bad_effects: Array = []
var _mute: int = 0
# Change journal since the last load/save: a save writes only these to the file, so entities another
# program (V1) added or edited meanwhile survive.
var _j_c_added: Dictionary = {}
var _j_c_removed: Dictionary = {}
var _j_c_modified: Dictionary = {}
var _j_e_added: Dictionary = {}
var _j_e_removed: Dictionary = {}
var _j_e_modified: Dictionary = {}
## Effect ids whose file "radius" is a float (earlier V2 saves): written back as the int V1 expects.
var _retyped_effects: Dictionary = {}
var _j_w_added: Dictionary = {}
var _j_w_removed: Dictionary = {}
## The open map has its own walls in the file (its WALLS_BY_MAP entry or copy), else it shows an inherited list.
var _walls_own: bool = false
## The inherited list as last read (cells) and where it came from ("walls" = V1's list, "source", "" = none).
var _inherited: Dictionary = {}
var _inherited_from: String = ""
## The file lost data the encounter holds (a rewrite by V1's launcher): the next save writes it back.
var _j_restore: bool = false
var _j_combat: bool = false
var _j_log: bool = false
var _batch: int = 0
var _pending_changed: bool = false
var _pending_combat: bool = false
## While apply_external() runs: view signals fire, nothing is journaled or marked dirty.
var _external: bool = false
## While TableHistory puts a step back: the values are all given, so nothing reacts to them (no expiry, no reveal).
var restoring: bool = false


## Where each creature stood when the fight started (id -> cell), for reset_combat().
var combat_start_positions: Dictionary = {}


func _init() -> void:
	initiative.order_changed.connect(_on_order_changed)
	initiative.turn_changed.connect(_on_turn_changed)
	initiative.combat_state_changed.connect(_on_combat_state_changed)
	initiative.initiative_changed.connect(_on_initiative_changed)
	log.entry_added.connect(_on_log_entry)
	log.cleared.connect(_on_log_cleared)


## "" or a message naming the first V1 key that is not a list (or a WALLS_BY_MAP that is not an object, or
## [param file]'s entry in it that is not a list); such a file is never normalized.
static func shape_error(cfg: Dictionary, file: String = "") -> String:
	for k in ["creatures", "effects", "walls"]:
		if cfg.has(k) and typeof(cfg[k]) != TYPE_ARRAY:
			return "\"%s\" is not a list in config.json" % k
	if cfg.has(WALLS_BY_MAP):
		if typeof(cfg[WALLS_BY_MAP]) != TYPE_DICTIONARY:
			return "\"%s\" is not an object in config.json" % WALLS_BY_MAP
		var by_map: Dictionary = cfg[WALLS_BY_MAP]
		if file != "" and by_map.has(file) and typeof(by_map[file]) != TYPE_ARRAY:
			return "\"%s\" of %s is not a list in config.json" % [WALLS_BY_MAP, file]
	return ""


## Silent full replace. Non-dict entries are kept verbatim and written back; a wrong-shaped V1 key sets
## [member load_error] (read-only); duplicate or missing creature ids get a fresh uuid (journaled). The walls: see
## _walls_source().
func load_from_config(cfg: Dictionary) -> void:
	_mute += 1
	for c in creatures:
		_unwatch(c)
	creatures.clear()
	_by_id.clear()
	effects.clear()
	walls.clear()
	_raw_bad_creatures.clear()
	_raw_bad_effects.clear()
	raw_config = cfg
	var shape := shape_error(cfg, map_file)
	if shape != "":
		load_error = shape
	var renamed: Array[CreatureState] = []
	var raw_c: Variant = cfg.get("creatures")
	if typeof(raw_c) == TYPE_ARRAY:
		for item: Variant in raw_c:
			if typeof(item) == TYPE_DICTIONARY:
				var c := CreatureState.from_dict(item)
				if str((item as Dictionary).get("id", "")) == "" or _by_id.has(c.id):
					c.id = CreatureState.generate_uuid()
					renamed.append(c)
				creatures.append(c)
				_by_id[c.id] = c
				_watch(c)
			else:
				_raw_bad_creatures.append(Coerce.deep_copy(item))
	var raw_e: Variant = cfg.get("effects")
	var retyped: Array[MapEffect] = []
	if typeof(raw_e) == TYPE_ARRAY:
		for item: Variant in raw_e:
			if typeof(item) == TYPE_DICTIONARY:
				var e := MapEffect.from_dict(item)
				effects.append(e)
				if typeof((item as Dictionary).get("radius")) == TYPE_FLOAT:
					retyped.append(e)
			else:
				_raw_bad_effects.append(Coerce.deep_copy(item))
	_walls_own = false
	_inherited = {}
	_inherited_from = ""
	var wsrc := _walls_source(cfg)
	walls.merge(wsrc.get("cells", {}))
	_note_inherited(wsrc)
	var combat: Dictionary = {}
	if typeof(cfg.get("combat")) == TYPE_DICTIONARY:
		combat = cfg["combat"]
	var excluded := {}
	if typeof(combat.get("excluded_ids")) == TYPE_ARRAY:
		for x: Variant in combat["excluded_ids"]:
			excluded[str(x)] = true
	var members: Array[CreatureState] = []
	for c in creatures:
		if not excluded.has(c.id):
			members.append(c)
	initiative.set_combatants(members)
	initiative.from_dict(combat)
	var raw_log: Variant = cfg.get("combat_log")
	log.from_array(raw_log if typeof(raw_log) == TYPE_ARRAY else [])
	clear_journal()
	for c in renamed:
		_j_c_added[c.id] = true
		log.add("info", "%s had a duplicate or missing creature id and got a new one" % c.name, {"id": c.id})
	for e in retyped:
		_retyped_effects[e.id] = true
	_mute -= 1


## V1 wall entry [x, y] -> Vector2i (truncated toward zero like Python's int()), null for anything else.
static func wall_cell(entry: Variant) -> Variant:
	if typeof(entry) != TYPE_ARRAY or (entry as Array).size() != 2:
		return null
	var out := Vector2i.ZERO
	for i in 2:
		var v: Variant = entry[i]
		match typeof(v):
			TYPE_INT:
				out[i] = v
			TYPE_FLOAT:
				if not is_finite(v):
					return null
				out[i] = int(v)
			TYPE_STRING:
				var s := str(v).strip_edges()
				if not s.is_valid_int():
					return null
				out[i] = s.to_int()
			_:
				return null
	return out


## Full serialization into a copy of [param existing]: creatures/effects/combat/combat_log and the map's walls
## replaced, every other key kept in place; keys the file lacks are only added with content (an untouched V1 file
## round-trips byte-identically). Recovery copies use it; saves go through [method merge_into_config].
func to_config(existing: Dictionary) -> Dictionary:
	var out := existing.duplicate()
	var clist := _full_creature_list()
	if out.has("creatures") or not clist.is_empty():
		out["creatures"] = clist
	var elist := _full_effect_list()
	if out.has("effects") or not elist.is_empty():
		out["effects"] = elist
	if map_file == "":
		if out.has("walls") or not walls.is_empty():
			out["walls"] = _walls_list(walls)
	else:
		_restore_v1_walls(out, out)
		if _walls_own or _walls_source(out).get("cells", {}) != walls:
			_put_map_walls(out, walls)
	var combat := _combat_dict()
	if out.has("combat") or initiative.in_combat or combat.has("excluded_ids"):
		out["combat"] = combat
	if out.has("combat_log") or log.size() > 0:
		out["combat_log"] = log.to_array(CombatLog.PERSIST_LIMIT)
	return out


## A copy of the file's current content with only the journaled changes applied: modified entities replace
## the file's version, added ones are appended, removed ones dropped, everything else stays as the file has
## it. A key the file lacks as a list is written in full; combat / combat_log only when V2 touched them. Wall
## strokes go to the map's WALLS_BY_MAP entry (see _merge_map_walls).
func merge_into_config(base: Dictionary) -> Dictionary:
	var out := base.duplicate()
	if typeof(base.get("creatures")) == TYPE_ARRAY:
		var live: Array = []
		for c in creatures:
			live.append(c)
		out["creatures"] = _merge_entities(base["creatures"], live, _j_c_added, _j_c_removed, _j_c_modified)
	else:
		var clist := _full_creature_list()
		if base.has("creatures") or not clist.is_empty():
			out["creatures"] = clist
	if typeof(base.get("effects")) == TYPE_ARRAY:
		var live_e: Array = []
		for e in effects:
			live_e.append(e)
		out["effects"] = _merge_entities(base["effects"], live_e, _j_e_added, _j_e_removed, _j_e_modified)
		for item: Variant in out["effects"]:
			if typeof(item) == TYPE_DICTIONARY and _retyped_effects.has(str((item as Dictionary).get("id", ""))) \
					and typeof((item as Dictionary).get("radius")) == TYPE_FLOAT:
				(item as Dictionary)["radius"] = int((item as Dictionary)["radius"]) # V1's effect editor needs an int
	else:
		var elist := _full_effect_list()
		if base.has("effects") or not elist.is_empty():
			out["effects"] = elist
	if map_file != "":
		_merge_map_walls(base, out)
	elif typeof(base.get("walls")) == TYPE_ARRAY:
		out["walls"] = _walls_list(_journaled(_cells_of(base["walls"])))
	elif base.has("walls") or not walls.is_empty():
		out["walls"] = _walls_list(walls)
	var combat := _combat_dict()
	if _j_combat or not base.has("combat"):
		if base.has("combat") or initiative.in_combat or combat.has("excluded_ids"):
			out["combat"] = combat
	if _j_log or not base.has("combat_log"):
		if base.has("combat_log") or log.size() > 0:
			out["combat_log"] = log.to_array(CombatLog.PERSIST_LIMIT)
	return out


## Pulls another program's changes from the file's current content for every entity V2 did not touch: view
## signals fire, nothing is journaled and [signal changed] stays silent (the file already holds this state) unless
## the file lost data the encounter holds (a rewrite by V1's launcher): that is journaled as a restore and
## [signal changed] schedules the save that writes it back. Returns the counts per kind.
func apply_external(base: Dictionary) -> Dictionary:
	var n := {"creatures_added": 0, "creatures_changed": 0, "creatures_removed": 0,
		"effects_added": 0, "effects_changed": 0, "effects_removed": 0, "walls_changed": 0}
	var restore := _lost_keys(base)
	_external = true
	_begin()
	var excluded := {}
	if typeof(base.get("combat")) == TYPE_DICTIONARY and typeof((base["combat"] as Dictionary).get("excluded_ids")) == TYPE_ARRAY:
		for x: Variant in base["combat"]["excluded_ids"]:
			excluded[str(x)] = true
	if typeof(base.get("creatures")) == TYPE_ARRAY:
		var file_ids := {}
		for item: Variant in base["creatures"]:
			if typeof(item) != TYPE_DICTIONARY:
				continue
			var id := str((item as Dictionary).get("id", ""))
			if id == "":
				var adopted := CreatureState.from_dict(item)
				_add_live(adopted, not excluded.has(adopted.id))
				_j_c_added[adopted.id] = true
				n["creatures_added"] += 1
				continue
			if file_ids.has(id):
				continue
			file_ids[id] = true
			if _j_c_added.has(id) or _j_c_removed.has(id) or _j_c_modified.has(id):
				continue
			var live := get_creature(id)
			if live == null:
				var c := CreatureState.from_dict(item)
				_add_live(c, not excluded.has(id))
				n["creatures_added"] += 1
			elif live.to_dict() != item:
				live.apply_fields(item)
				n["creatures_changed"] += 1
		for c in creatures.duplicate():
			if file_ids.has(c.id) or _j_c_added.has(c.id) or _j_c_modified.has(c.id):
				continue
			_remove_live(c)
			n["creatures_removed"] += 1
	if typeof(base.get("effects")) == TYPE_ARRAY:
		var file_ids := {}
		for item: Variant in base["effects"]:
			if typeof(item) != TYPE_DICTIONARY:
				continue
			var id := str((item as Dictionary).get("id", ""))
			if id == "":
				var adopted := MapEffect.from_dict(item)
				effects.append(adopted)
				_j_e_added[adopted.id] = true
				effect_added.emit(adopted)
				n["effects_added"] += 1
				continue
			if file_ids.has(id):
				continue
			file_ids[id] = true
			if _j_e_added.has(id) or _j_e_removed.has(id) or _j_e_modified.has(id):
				continue
			var live := get_effect(id)
			if live == null:
				var e := MapEffect.from_dict(item)
				effects.append(e)
				effect_added.emit(e)
				n["effects_added"] += 1
			elif live.to_dict() != item:
				live.apply_fields(item)
				effect_changed.emit(live)
				n["effects_changed"] += 1
		for e in effects.duplicate():
			if file_ids.has(e.id) or _j_e_added.has(e.id) or _j_e_modified.has(e.id):
				continue
			effects.erase(e)
			effect_removed.emit(e)
			n["effects_removed"] += 1
	var wsrc := _walls_source(base)
	if wsrc.is_empty():
		restore = restore or _walls_own or not _inherited.is_empty() # the file lost the walls this map shows
	else:
		var file_cells: Dictionary = wsrc["cells"]
		if wsrc["own"]:
			_walls_own = true
		_note_inherited(wsrc)
		var wchanged := 0
		for cell: Variant in file_cells:
			if not walls.has(cell) and not _j_w_removed.has(cell):
				walls[cell] = true
				wchanged += 1
		for cell: Variant in walls.keys():
			if not file_cells.has(cell) and not _j_w_added.has(cell):
				walls.erase(cell)
				wchanged += 1
		if wchanged > 0:
			walls_changed.emit()
			n["walls_changed"] = wchanged
	if not _j_combat and typeof(base.get("combat")) == TYPE_DICTIONARY:
		var before := initiative.to_dict()
		initiative.from_dict(base["combat"])
		if initiative.to_dict() != before:
			_emit_combat()
	_end()
	_external = false
	if restore and not _j_restore:
		_j_restore = true
		_emit_changed()
	return n


## Info log line for an apply_external() result (not journaled).
func note_external_merge(counts: Dictionary) -> void:
	var parts := PackedStringArray()
	var c_total := int(counts.get("creatures_added", 0)) + int(counts.get("creatures_changed", 0)) + int(counts.get("creatures_removed", 0))
	if c_total > 0:
		parts.append("%d creature%s (+%d ~%d -%d)" % [c_total, "" if c_total == 1 else "s", counts.get("creatures_added", 0),
			counts.get("creatures_changed", 0), counts.get("creatures_removed", 0)])
	var e_total := int(counts.get("effects_added", 0)) + int(counts.get("effects_changed", 0)) + int(counts.get("effects_removed", 0))
	if e_total > 0:
		parts.append("%d effect%s" % [e_total, "" if e_total == 1 else "s"])
	if int(counts.get("walls_changed", 0)) > 0:
		parts.append("%d wall cell%s" % [counts["walls_changed"], "" if int(counts["walls_changed"]) == 1 else "s"])
	if parts.is_empty():
		return
	_external = true
	log.add("info", "config.json changed by another program — merged %s" % ", ".join(parts), counts.duplicate())
	_external = false


## After a successful load/save (memory == file, [member raw_config] holds the file).
func clear_journal() -> void:
	_j_c_added.clear()
	_j_c_removed.clear()
	_j_c_modified.clear()
	_j_e_added.clear()
	_j_e_removed.clear()
	_j_e_modified.clear()
	_retyped_effects.clear()
	_j_w_added.clear()
	_j_w_removed.clear()
	_walls_own = _entry_walls(raw_config, map_file) != null or _walls_copy(raw_config, map_file) != null
	_j_restore = false
	_j_combat = false
	_j_log = false


## Copy: {creatures: {added, removed, modified}, effects: {...}, walls: {added, removed}, combat, log, restore}.
func journal() -> Dictionary:
	return {
		"creatures": {"added": _j_c_added.keys(), "removed": _j_c_removed.keys(), "modified": _j_c_modified.keys()},
		"effects": {"added": _j_e_added.keys(), "removed": _j_e_removed.keys(), "modified": _j_e_modified.keys()},
		"walls": {"added": _j_w_added.keys(), "removed": _j_w_removed.keys()},
		"combat": _j_combat, "log": _j_log, "restore": _j_restore,
	}


func has_pending_changes() -> bool:
	return _j_restore or _j_combat or _j_log or not (_j_c_added.is_empty() and _j_c_removed.is_empty() and _j_c_modified.is_empty()
		and _j_e_added.is_empty() and _j_e_removed.is_empty() and _j_e_modified.is_empty()
		and _j_w_added.is_empty() and _j_w_removed.is_empty())


func can_save() -> bool:
	return load_error == ""


## See RosterMerge.merge.
static func merge_roster(saved: Array[CreatureState], rows: Array[Dictionary],
		party: Array[Dictionary], keep_unlisted: bool = true) -> Array[CreatureState]:
	return RosterMerge.merge(saved, rows, party, keep_unlisted)


## Silent replace after merge_roster; initiative membership is kept. Journals added/removed ids and changed
## token_scales and returns true when there were any (a pure re-ordering changes nothing: saves keep the
## file's order).
func replace_creatures(list: Array[CreatureState]) -> bool:
	var before := {}
	for c in creatures:
		before[c.id] = c.token_scale
	var excluded := {}
	for c in creatures:
		if not initiative.has_combatant(c):
			excluded[c.id] = true
	_mute += 1
	for c in creatures:
		_unwatch(c)
	creatures.clear()
	_by_id.clear()
	var members: Array[CreatureState] = []
	for c in list:
		if c == null:
			continue
		if _by_id.has(c.id):
			c.id = CreatureState.generate_uuid()
		creatures.append(c)
		_by_id[c.id] = c
		_watch(c)
		if not excluded.has(c.id):
			members.append(c)
	var combat := initiative.to_dict()
	initiative.set_combatants(members)
	initiative.from_dict(combat)
	_mute -= 1
	var differs := false
	for c in creatures:
		if not before.has(c.id):
			_journal_add(_j_c_added, _j_c_removed, _j_c_modified, c.id)
			differs = true
		elif before[c.id] != c.token_scale:
			_journal_modify(_j_c_added, _j_c_modified, c.id)
			differs = true
	for id: Variant in before:
		if not _by_id.has(id):
			_journal_remove(_j_c_added, _j_c_removed, _j_c_modified, id)
			differs = true
	if differs:
		_j_combat = true
	return differs


func set_geometry(geo: GridGeometry) -> void:
	geometry = geo
	geometry_changed.emit(geo)


func get_creature(id: String) -> CreatureState:
	return _by_id.get(id)


## A duplicate id gets a fresh one; the creature joins the initiative.
func add_creature(c: CreatureState, log_it: bool = true) -> bool:
	if c == null or creatures.has(c):
		return false
	_begin()
	if c.id == "" or _by_id.has(c.id):
		c.id = CreatureState.generate_uuid()
	_add_live(c, true)
	_journal_add(_j_c_added, _j_c_removed, _j_c_modified, c.id)
	_j_combat = true
	if log_it:
		var owner: CreatureState = null
		if c.summoned_by != "":
			owner = get_creature(c.summoned_by)
		if owner != null:
			log_event("summon", "%s summoned %s" % [owner.name, c.name], {"id": c.id, "summoner": owner.id})
		else:
			log_event("creature", "%s added" % c.name, {"id": c.id})
	_emit_combat()
	_emit_changed()
	_end()
	return true


## The turn passes on when it was the active combatant.
func remove_creature(id: String) -> bool:
	var c := get_creature(id)
	if c == null:
		return false
	_begin()
	log_event("creature", "%s removed" % c.name, _side(c, {"id": id}))
	_remove_live(c)
	_journal_remove(_j_c_added, _j_c_removed, _j_c_modified, id)
	_j_combat = true
	_emit_combat()
	_emit_changed()
	_end()
	return true


## Refused when the footprint would leave the grid; no wall or range check (callers use the pathfinder).
func move_creature(id: String, cell: Vector2i, source: StringName = &"dm") -> bool:
	var c := get_creature(id)
	if c == null or not geometry.in_bounds(cell, c.get_footprint()):
		return false
	var from := c.position
	_begin()
	if not c.move_to(cell):
		_end()
		return false
	var suffix := " (player view)" if source == &"player" else ""
	log_event("movement", "%s moves to (%d, %d)%s" % [c.name, cell.x, cell.y, suffix],
		{"id": id, "from": [from.x, from.y], "to": [cell.x, cell.y], "source": str(source)})
	_end()
	return true


## CreatureState.apply_damage() plus the V1 log lines; {} when invalid.
func damage(id: String, amount: int, is_crit: bool = false) -> Dictionary:
	var c := get_creature(id)
	if c == null or amount <= 0:
		return {}
	_begin()
	var r := c.apply_damage(amount, is_crit)
	var data := {"id": id, "amount": amount, "is_crit": is_crit, "absorbed": r["absorbed"]}
	log_event("damage", "%s takes %d damage (%d/%d HP)" % [c.name, amount, c.hp, c.hp_max], data)
	if int(r["death_save_failures"]) > 0 and not bool(r["died"]):
		log_event("death", "%s fails a death save (%d/3)" % [c.name, int(c.death_saves.get("failures", 0))],
			{"id": id, "from_damage": true})
	var cause := "0_hp"
	if int(r["death_save_failures"]) > 0:
		cause = "death_saves"
	elif bool(r["massive"]):
		cause = "massive_damage"
	_log_condition_changes(c, r["conditions_added"], r["conditions_removed"], cause)
	if int(r["concentration_dc"]) > 0:
		if concentration_dc_rule.is_valid():
			r["concentration_dc"] = maxi(1, int(concentration_dc_rule.call(c, amount)))
		log_event("info", "%s must make a DC %d Constitution save to keep concentrating" % [c.name, int(r["concentration_dc"])],
			{"id": id, "dc": r["concentration_dc"]})
		concentration_check.emit(c, int(r["concentration_dc"]), amount)
	_end()
	return r


## CreatureState.apply_healing() plus the V1 log lines; a Dead creature is refused with an info line.
func heal(id: String, amount: int) -> Dictionary:
	var c := get_creature(id)
	if c == null or amount <= 0:
		return {}
	_begin()
	var r := c.apply_healing(amount)
	if r["blocked"] == "dead":
		log_event("info", "%s is dead and cannot be healed" % c.name, {"id": id})
		_end()
		return r
	log_event("healing", "%s healed for %d (%d/%d HP)" % [c.name, amount, c.hp, c.hp_max],
		{"id": id, "amount": amount, "healed": r["healed"]})
	_log_condition_changes(c, [], r["conditions_removed"], "")
	_end()
	return r


func set_hp(id: String, value: int) -> Dictionary:
	var c := get_creature(id)
	if c == null:
		return {}
	_begin()
	var r := c.set_hp(value)
	if int(r["hp_before"]) != c.hp:
		log_event("hp", "%s HP set to %d/%d" % [c.name, c.hp, c.hp_max], {"id": id, "from": r["hp_before"]})
	_log_condition_changes(c, r["conditions_added"], r["conditions_removed"], "0_hp")
	_end()
	return r


func set_temp_hp(id: String, value: int) -> bool:
	var c := get_creature(id)
	if c == null:
		return false
	_begin()
	if not c.set_temp_hp(value):
		_end()
		return false
	log_event("temp_hp", "%s temp HP set to %d" % [c.name, c.hp_temp], {"id": id})
	_end()
	return true


## An incapacitating condition ends Concentrating.
func set_condition(id: String, cond: String, on: bool) -> bool:
	var c := get_creature(id)
	if c == null or cond == "":
		return false
	_begin()
	if not c.set_condition(cond, on):
		_end()
		return false
	log_event("condition", "%s %s %s" % [c.name, "gained" if on else "lost", cond],
		{"id": id, "condition": cond, "on": on})
	if on and cond in ConditionCatalog.INCAPACITATING and c.remove_condition("Concentrating"):
		_log_condition_changes(c, [], ["Concentrating"], "incapacitated")
	_end()
	return true


## Returns the new state.
func toggle_condition(id: String, cond: String) -> bool:
	var c := get_creature(id)
	if c == null:
		return false
	var on := not c.has_condition(cond)
	set_condition(id, cond, on)
	return c.has_condition(cond)


## The 3D figure's facing (CreatureState.set_facing); not logged.
func set_facing(id: String, degrees: float) -> bool:
	var c := get_creature(id)
	if c == null:
		return false
	_begin()
	var ok := c.set_facing(degrees)
	_end()
	return ok


func turn_creature(id: String, degrees: float) -> bool:
	var c := get_creature(id)
	return c != null and set_facing(id, c.facing() + degrees)


## Hidden from / shown to players.
func set_visible(id: String, on: bool) -> bool:
	var c := get_creature(id)
	if c == null:
		return false
	_begin()
	if not c.set_visible(on):
		_end()
		return false
	log_event("visibility", "%s %s" % [c.name, "shown to players" if on else "hidden from players"],
		{"id": id, "visible": on})
	_end()
	return true


## The creature editor's raw write (CreatureState.apply_fields; no HP rules, like V1). Returns the changed keys.
## [param source] &"character": the character record pushed its values (CharacterSync), logged as such;
## [param log_it] false when the caller logs its own line.
func update_creature(id: String, fields: Dictionary, source: StringName = &"dm", log_it: bool = true) -> PackedStringArray:
	var c := get_creature(id)
	if c == null:
		return PackedStringArray()
	_begin()
	var old_name := c.name
	var keys := c.apply_fields(fields)
	if not keys.is_empty():
		if log_it:
			var label := c.name if old_name == c.name else "%s (was %s)" % [c.name, old_name]
			var verb := "updated from the character" if source == &"character" else "edited"
			log_event("edit", "%s %s: %s" % [label, verb, ", ".join(keys)],
				{"id": id, "fields": Array(keys), "source": str(source)})
		var reorder := false
		for k in ["initiative", "initiative_modifier", "is_player", "name"]:
			if keys.has(k):
				reorder = true
		if reorder and initiative.has_combatant(c):
			initiative.sort_order()
	_end()
	return keys


## Death saves (PCs at 0 HP).
func death_save_success(id: String) -> String:
	var c := get_creature(id)
	if c == null:
		return "invalid"
	_begin()
	var res := c.death_save_success()
	if res == "success":
		log_event("death", "%s succeeds on a death save (%d/3)" % [c.name, int(c.death_saves.get("successes", 0))], {"id": id})
	elif res == "stable":
		log_event("info", "%s has stabilized." % c.name, {"id": id})
	_end()
	return res


func death_save_failure(id: String, n: int = 1) -> String:
	var c := get_creature(id)
	if c == null:
		return "invalid"
	_begin()
	var res := c.death_save_failure(n)
	if res == "failure":
		log_event("death", "%s fails a death save (%d/3)" % [c.name, int(c.death_saves.get("failures", 0))], {"id": id})
	elif res == "dead":
		log_event("death", "%s has died!" % c.name, _side(c, {"id": id, "cause": "death_saves"}))
	_end()
	return res


func stabilize(id: String) -> bool:
	var c := get_creature(id)
	if c == null:
		return false
	_begin()
	if not c.stabilize():
		_end()
		return false
	log_event("info", "%s has stabilized." % c.name, {"id": id})
	_end()
	return true


## {roll, result}; a natural 20 regains 1 HP. [param d20] 1-20: a die rolled at the table.
func roll_death_save(id: String, rng: RandomNumberGenerator = null, d20: int = 0) -> Dictionary:
	var c := get_creature(id)
	if c == null:
		return {"roll": 0, "result": "invalid"}
	_begin()
	var r := c.roll_death_save(d20, rng)
	match str(r["result"]):
		"revived":
			log_event("healing", "%s rolls a natural 20 on a death save and regains 1 HP" % c.name, {"id": id, "roll": r["roll"]})
		"success":
			log_event("death", "%s succeeds on a death save (%d/3, rolled %d)" % [c.name, int(c.death_saves.get("successes", 0)), int(r["roll"])], {"id": id})
		"stable":
			log_event("info", "%s has stabilized." % c.name, {"id": id, "roll": r["roll"]})
		"failure":
			log_event("death", "%s fails a death save (%d/3, rolled %d)" % [c.name, int(c.death_saves.get("failures", 0)), int(r["roll"])], {"id": id})
		"dead":
			log_event("death", "%s has died!" % c.name, _side(c, {"id": id, "cause": "death_saves", "roll": r["roll"]}))
	_end()
	return r


## {cell: creature_id} of living creatures' footprints (the pathfinder's no_stop cells).
func occupied_cells(except_id: String = "") -> Dictionary:
	var out := {}
	for c in creatures:
		if c.id == except_id or c.is_dead():
			continue
		for cell in c.footprint_cells():
			out[cell] = c.id
	return out


## Any footprint cell inside the template counts; an emanation leaves out the creature it surrounds.
func creatures_in_effect(effect_id: String) -> Array[CreatureState]:
	var out: Array[CreatureState] = []
	var e := get_effect(effect_id)
	if e == null:
		return out
	for c in creatures:
		if e.shape == MapEffect.EMANATION and c.id == e.anchor_id:
			continue
		for cell in c.footprint_cells():
			if e.contains_cell(cell):
				out.append(c)
				break
	return out


func out_of_bounds_creatures() -> Array[CreatureState]:
	var out: Array[CreatureState] = []
	for c in creatures:
		if not geometry.in_bounds(c.position, c.get_footprint()):
			out.append(c)
	return out


## Grid, walls, footprint and the other creatures as no-stop cells set; call compute() on it.
func make_pathfinder(id: String, rule: TabletopPathfinder.DiagonalRule = TabletopPathfinder.DiagonalRule.FIVE_TEN_FIVE) -> TabletopPathfinder:
	var pf := TabletopPathfinder.new(geometry.cols, geometry.rows, walls, rule)
	var c := get_creature(id)
	if c != null:
		pf.footprint = c.get_footprint()
	pf.no_stop = occupied_cells(id)
	return pf


## TableHistory's writes come between these: one batch, nothing reacts.
func begin_restore() -> void:
	restoring = true
	_begin()


func end_restore() -> void:
	_end()
	restoring = false


## [param fields] null takes the creature off the map; one that is not there is made from them; else they are written.
func restore_creature(id: String, fields: Variant) -> void:
	var c := get_creature(id)
	if fields == null:
		if c != null:
			_remove_live(c)
			_journal_remove(_j_c_added, _j_c_removed, _j_c_modified, id)
			_j_combat = true
			_emit_combat()
			_emit_changed()
	elif c != null:
		c.apply_fields(fields)
	else:
		_add_live(CreatureState.from_dict(fields), true)
		_journal_add(_j_c_added, _j_c_removed, _j_c_modified, id)
		_j_combat = true
		_emit_combat()
		_emit_changed()


## Like restore_creature().
func restore_effect(id: String, fields: Variant) -> void:
	var e := get_effect(id)
	if fields == null:
		if e != null:
			effects.erase(e)
			_journal_remove(_j_e_added, _j_e_removed, _j_e_modified, id)
			effect_removed.emit(e)
	elif e != null:
		if e.apply_fields(fields).is_empty():
			return
		_journal_modify(_j_e_added, _j_e_modified, id)
		effect_changed.emit(e)
	else:
		e = MapEffect.from_dict(fields)
		effects.append(e)
		_journal_add(_j_e_added, _j_e_removed, _j_e_modified, id)
		effect_added.emit(e)
	_emit_changed()


## Cells -> on or off, for the walls and the cover.
func restore_cells(wall_cells: Dictionary, hidden_cells: Dictionary) -> void:
	for cell: Vector2i in wall_cells:
		if bool(wall_cells[cell]) != walls.has(cell):
			_set_wall_cell(cell, wall_cells[cell])
	if not wall_cells.is_empty():
		walls_changed.emit()
		_emit_changed()
	for cell: Vector2i in hidden_cells:
		if hidden_cells[cell]:
			hidden[cell] = true
		else:
			hidden.erase(cell)
	if not hidden_cells.is_empty():
		hidden_changed.emit()


## The fight for TableHistory (restore_combat() takes it back).
func combat_state() -> Dictionary:
	var d := initiative.to_dict()
	d["turn_taken"] = initiative.is_turn_taken()
	d["starts"] = combat_start_positions.duplicate()
	return d


## [param out]: ids of the creatures that are not in the initiative.
func restore_combat(state: Dictionary, out: Dictionary) -> void:
	combat_start_positions = (state.get("starts", {}) as Dictionary).duplicate()
	var members: Array[CreatureState] = []
	for c in creatures:
		if not out.has(c.id):
			members.append(c)
	if initiative.restore(members, state):
		_j_combat = true
		_emit_combat()
		_emit_changed()


func get_effect(id: String) -> MapEffect:
	for e in effects:
		if e.id == id:
			return e
	return null


func add_effect(e: MapEffect, log_it: bool = true) -> bool:
	if e == null or effects.has(e):
		return false
	_begin()
	if e.id == "" or get_effect(e.id) != null:
		e.id = CreatureState.generate_uuid()
	effects.append(e)
	_journal_add(_j_e_added, _j_e_removed, _j_e_modified, e.id)
	if log_it:
		log_event("effect", "%s (%d sq) placed at (%s, %s)" % [e.name, e.radius, _num(e.position.x), _num(e.position.y)], {"id": e.id})
	effect_added.emit(e)
	_emit_changed()
	_end()
	return true


func remove_effect(id: String) -> bool:
	var e := get_effect(id)
	if e == null:
		return false
	_begin()
	effects.erase(e)
	_journal_remove(_j_e_added, _j_e_removed, _j_e_modified, id)
	log_event("effect", "%s removed" % e.name, {"id": id})
	effect_removed.emit(e)
	_emit_changed()
	_end()
	return true


## [param fields] use V1 keys (position may be [gx, gy] or a Vector2). A cube whose radius changes keeps its
## snapping (odd sides on cell centers, even on intersections) unless a position is passed too. [param log_it] false:
## no log line (an emanation following its creature, a spell's bookkeeping).
func update_effect(id: String, fields: Dictionary, log_it: bool = true) -> PackedStringArray:
	var e := get_effect(id)
	if e == null:
		return PackedStringArray()
	var f := fields.duplicate()
	if typeof(f.get("position")) == TYPE_VECTOR2:
		var p: Vector2 = f["position"]
		f["position"] = [p.x, p.y]
	if e.shape == "cube" and f.has("radius") and not f.has("position"):
		var new_radius := maxi(1, Coerce.to_int(f["radius"], e.radius))
		var snapped_c := MapEffect.snapped_center("cube", new_radius, e.get_center())
		if snapped_c != e.get_center():
			f["position"] = [snapped_c.x - 0.5, snapped_c.y - 0.5]
	_begin()
	var keys := e.apply_fields(f)
	if keys.is_empty():
		_end()
		return keys
	_journal_modify(_j_e_added, _j_e_modified, id)
	var parts := PackedStringArray()
	for k in keys:
		match k:
			"position": parts.append("moved to (%s, %s)" % [_num(e.position.x), _num(e.position.y)])
			"radius": parts.append("resized to %d sq" % e.radius)
			"rotation": parts.append("rotated to %s°" % _num(e.rotation))
			"visible": parts.append("shown to players" if e.visible else "hidden from players")
			_: parts.append("%s changed" % k)
	if log_it:
		log_event("effect", "%s %s" % [e.name, ", ".join(parts)], {"id": id, "fields": Array(keys)})
	effect_changed.emit(e)
	_emit_changed()
	_end()
	return keys


## Creatures standing on a wall (new ones land on the top row, which a generated level keeps as rock) move to open
## ground: the party to [param party_cells], the rest to [param monster_cells] (a generated level's starts), else the
## nearest free open cell. True when any moved.
func settle_off_walls(party_cells: Array = [], monster_cells: Array = []) -> bool:
	var taken := {}
	for c in creatures:
		if not has_wall(c.position):
			taken[c.position] = true
	var moved := false
	var starts := {true: party_cells.duplicate(), false: monster_cells.duplicate()}
	for c in creatures:
		if not has_wall(c.position):
			continue
		var cell := Vector2i(-1, -1)
		var pool: Array = starts[c.is_player or c.is_ally() or c.is_summon()]
		while not pool.is_empty() and cell.x < 0:
			var p: Vector2i = pool.pop_front()
			if not has_wall(p) and not taken.has(p) and _in_dims(p):
				cell = p
		if cell.x < 0:
			cell = _nearest_open(c.position, taken)
		if cell.x < 0:
			continue
		c.position = cell
		taken[cell] = true
		moved = true
	return moved


func _in_dims(p: Vector2i) -> bool:
	return p.x >= 0 and p.y >= 0 and (dims.x <= 0 or p.x < dims.x) and (dims.y <= 0 or p.y < dims.y)


## The free open cell closest to [param from] (breadth first through everything), or (-1, -1).
func _nearest_open(from: Vector2i, taken: Dictionary) -> Vector2i:
	var seen := {from: true}
	var todo: Array[Vector2i] = [from]
	var i := 0
	while i < todo.size() and i < 20000:
		var c := todo[i]
		i += 1
		if not has_wall(c) and not taken.has(c):
			return c
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n := c + d
			if _in_dims(n) and not seen.has(n):
				seen[n] = true
				todo.append(n)
	return Vector2i(-1, -1)


func has_wall(cell: Vector2i) -> bool:
	return walls.has(cell)


## Sorted by x, then y (V1 order).
func get_walls() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for k: Variant in walls:
		out.append(k)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.x < b.x or (a.x == b.x and a.y < b.y))
	return out


## No log entry.
func set_wall(cell: Vector2i, on: bool) -> bool:
	if on == walls.has(cell):
		return false
	_begin()
	_set_wall_cell(cell, on)
	walls_changed.emit()
	_emit_changed()
	_end()
	return true


## One stroke: one walls_changed and one log entry. Returns the number of changed cells.
func paint_walls(cells: Array, on: bool) -> int:
	var n := 0
	_begin()
	for item: Variant in cells:
		if typeof(item) != TYPE_VECTOR2I:
			continue
		var cell: Vector2i = item
		if on != walls.has(cell):
			_set_wall_cell(cell, on)
			n += 1
	if n > 0:
		log_event("walls", "%s %d wall cell%s" % ["Painted" if on else "Erased", n, "" if n == 1 else "s"], {"count": n, "on": on})
		walls_changed.emit()
		_emit_changed()
	_end()
	return n


func set_walls(cells: Array) -> void:
	var new_walls := {}
	for item: Variant in cells:
		if typeof(item) == TYPE_VECTOR2I:
			new_walls[item] = true
	if new_walls == walls:
		return
	_begin()
	for cell: Variant in walls.keys():
		if not new_walls.has(cell):
			_set_wall_cell(cell, false)
	for cell: Variant in new_walls:
		if not walls.has(cell):
			_set_wall_cell(cell, true)
	log_event("walls", "Walls replaced (%d cells)" % walls.size(), {"count": walls.size()})
	walls_changed.emit()
	_emit_changed()
	_end()


func clear_walls() -> int:
	var n := walls.size()
	if n == 0:
		return 0
	_begin()
	for cell: Variant in walls.keys():
		_set_wall_cell(cell, false)
	log_event("walls", "Cleared %d wall cell%s" % [n, "" if n == 1 else "s"], {"count": n})
	walls_changed.emit()
	_emit_changed()
	_end()
	return n


func is_hidden(cell: Vector2i) -> bool:
	return hidden.has(cell)


## Hidden from the players by the cover: every cell under [param c] is covered.
func is_covered(c: CreatureState) -> bool:
	if hidden.is_empty() or c == null:
		return false
	for cell in c.footprint_cells():
		if not hidden.has(cell):
			return false
	return true


## Sorted by y, then x.
func get_hidden() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for k: Variant in hidden:
		out.append(k)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
	return out


## One stroke of cover ([param on]) or reveal: one hidden_changed. Returns the number of changed cells.
func paint_hidden(cells: Array, on: bool) -> int:
	var n := 0
	for item: Variant in cells:
		if typeof(item) != TYPE_VECTOR2I or not _on_grid(item):
			continue
		if on != hidden.has(item):
			if on:
				hidden[item] = true
			else:
				hidden.erase(item)
			n += 1
	if n > 0:
		hidden_changed.emit()
	return n


## Replaces the cover (loading, Cover all / Reveal all); not clipped to the grid, which may still be provisional.
func set_hidden(cells: Array) -> void:
	var next := {}
	for item: Variant in cells:
		if typeof(item) == TYPE_VECTOR2I:
			next[item] = true
	if next == hidden:
		return
	hidden.clear()
	hidden.merge(next) # the same dictionary: views keep their reference
	hidden_changed.emit()


## Every cell of the grid.
func all_cells() -> Array:
	var size := geometry.size_cells() if geometry != null and geometry.cols > 0 else dims
	var out := []
	for y in size.y:
		for x in size.x:
			out.append(Vector2i(x, y))
	return out


func _on_grid(cell: Vector2i) -> bool:
	return geometry.in_bounds(cell) if geometry != null and geometry.cols > 0 else _in_dims(cell)


## Uncovers what can be seen from [param from] within [param radius] cells: covered cells whose straight line from
## [param from] crosses no wall (the wall cell itself is uncovered, so rooms show their walls). Returns the count.
func reveal_around(from: Vector2i, radius: float) -> int:
	if hidden.is_empty():
		return 0
	var r := ceili(radius)
	var cells := []
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var cell := from + Vector2i(dx, dy)
			if hidden.has(cell) and Vector2(dx, dy).length() <= radius + 0.5 and _sees(from, cell):
				cells.append(cell)
	return paint_hidden(cells, false)


## No wall strictly between [param a] and [param b] on the straight line.
func _sees(a: Vector2i, b: Vector2i) -> bool:
	var d := b - a
	var n := maxi(absi(d.x), absi(d.y))
	for i in range(1, n):
		var f := float(i) / float(n)
		if walls.has(Vector2i(roundi(a.x + d.x * f), roundi(a.y + d.y * f))):
			return false
	return true


## Who fights is seen: a hidden creature in the initiative is shown to the players. The DM can hide it again.
func _show_fighter(c: CreatureState) -> void:
	if not c.is_visible and not c.is_dead():
		set_visible(c.id, true)


## Returns the PCs still waiting for a roll. Hidden creatures in the initiative are shown.
func start_combat() -> Array[CreatureState]:
	_begin()
	if not initiative.in_combat:
		combat_start_positions.clear()
		for c in creatures:
			combat_start_positions[c.id] = c.position
	var pending := initiative.start_combat()
	_end()
	return pending


func end_combat() -> void:
	_begin()
	initiative.end_combat()
	_end()


## Ends the fight, puts every creature back where it stood when the fight started and clears the initiative rolls;
## the number moved back.
func reset_combat() -> int:
	_begin()
	initiative.end_combat()
	var moved := 0
	for c in creatures:
		var cell: Variant = combat_start_positions.get(c.id)
		if cell is Vector2i and cell != c.position and c.move_to(cell):
			moved += 1
	initiative.clear_initiatives()
	combat_start_positions.clear()
	log_event("initiative", "Combat reset: %d moved back to their starting places, initiative cleared" % moved, {})
	_end()
	return moved


func next_turn() -> CreatureState:
	_begin()
	var c := initiative.next_turn()
	_end()
	return c


func prev_turn() -> CreatureState:
	_begin()
	var c := initiative.prev_turn()
	_end()
	return c


## null clears.
func set_initiative(id: String, value: Variant) -> void:
	var c := get_creature(id)
	if c != null:
		_begin()
		initiative.set_initiative(c, value)
		_end()


func roll_initiative(id: String) -> DiceRoller.RollResult:
	var c := get_creature(id)
	if c == null:
		return null
	_begin()
	var res := initiative.roll_for(c)
	_end()
	return res


func roll_npc_initiative(only_missing: bool = false) -> void:
	_begin()
	initiative.roll_npcs(only_missing)
	_end()


func is_in_initiative(id: String) -> bool:
	var c := get_creature(id)
	return c != null and initiative.has_combatant(c)


## The creature stays on the map.
func set_in_initiative(id: String, on: bool) -> bool:
	var c := get_creature(id)
	if c == null:
		return false
	_begin()
	var ok := false
	if on:
		ok = initiative.add_combatant(c)
		if ok:
			log_event("initiative", "%s joins the initiative" % c.name, {"id": id})
			if initiative.in_combat:
				_show_fighter(c)
	else:
		ok = initiative.remove_combatant(c)
		if ok:
			log_event("initiative", "%s leaves the initiative" % c.name, {"id": id})
	if ok:
		_j_combat = true
	_end()
	return ok


func log_event(type: String, text: String, data: Dictionary = {}) -> Dictionary:
	_begin()
	var d := data
	if log_source != "" and not data.has("source"):
		d = data.duplicate()
		d["source"] = log_source
	var e := log.add(type, text, d)
	_end()
	return e


## Invalid expressions come back with .error set and are not logged.
func roll_dice(expr: String, roller: String = "DM", rng: RandomNumberGenerator = null) -> DiceRoller.RollResult:
	var res := DiceRoller.roll(expr, rng, roller)
	if res.ok():
		var prefix := "%s: " % roller if roller != "" else ""
		log_event("dice", "%s%s = %d" % [prefix, res.expression, res.total], {
			"details": res.details, "breakdown": res.breakdown, "expression": res.expression,
			"total": res.total, "is_crit": res.is_crit, "is_fumble": res.is_fumble, "roller": roller})
	return res


func _begin() -> void:
	_batch += 1


func _end() -> void:
	_batch -= 1
	if _batch > 0:
		return
	if _pending_combat:
		_pending_combat = false
		combat_changed.emit()
	if _pending_changed:
		_pending_changed = false
		changed.emit()


## Once per batch; nothing while muted or applying external changes.
func _emit_changed() -> void:
	if _mute > 0 or _external:
		return
	if _batch > 0:
		_pending_changed = true
	else:
		changed.emit()


func _emit_combat() -> void:
	if _mute > 0:
		return
	if _batch > 0:
		_pending_combat = true
	else:
		combat_changed.emit()


func _add_live(c: CreatureState, join_initiative: bool) -> void:
	creatures.append(c)
	_by_id[c.id] = c
	_watch(c)
	if join_initiative:
		initiative.add_combatant(c)
	creature_added.emit(c)


func _remove_live(c: CreatureState) -> void:
	creatures.erase(c)
	_by_id.erase(c.id)
	_unwatch(c)
	initiative.remove_combatant(c)
	creature_removed.emit(c)


func _set_wall_cell(cell: Vector2i, on: bool) -> void:
	if on:
		walls[cell] = true
		if _j_w_removed.has(cell):
			_j_w_removed.erase(cell)
		else:
			_j_w_added[cell] = true
	else:
		walls.erase(cell)
		if _j_w_added.has(cell):
			_j_w_added.erase(cell)
		else:
			_j_w_removed[cell] = true


static func _journal_add(added: Dictionary, removed: Dictionary, modified: Dictionary, id: String) -> void:
	if removed.has(id):
		removed.erase(id)
		modified[id] = true
	else:
		added[id] = true


static func _journal_remove(added: Dictionary, removed: Dictionary, modified: Dictionary, id: String) -> void:
	modified.erase(id)
	if added.has(id):
		added.erase(id)
	else:
		removed[id] = true


static func _journal_modify(added: Dictionary, modified: Dictionary, id: String) -> void:
	if not added.has(id):
		modified[id] = true


## The file's list with the journaled changes applied (see merge_into_config).
static func _merge_entities(file_list: Array, live: Array, added: Dictionary, removed: Dictionary,
		modified: Dictionary) -> Array:
	var out := []
	var seen := {}
	var live_by_id := {}
	for o: Variant in live:
		live_by_id[o.id] = o
	for item: Variant in file_list:
		if typeof(item) != TYPE_DICTIONARY:
			out.append(Coerce.deep_copy(item)) # junk is kept verbatim
			continue
		var id := str((item as Dictionary).get("id", ""))
		if id == "" or seen.has(id):
			continue # id-less / duplicate entries were adopted with a fresh id and journaled as added
		if removed.has(id):
			continue
		seen[id] = true
		if (added.has(id) or modified.has(id)) and live_by_id.has(id):
			out.append(live_by_id[id].to_dict())
		else:
			out.append(Coerce.deep_copy(item))
	for o: Variant in live:
		if seen.has(o.id):
			continue
		if added.has(o.id) or modified.has(o.id):
			out.append(o.to_dict())
	return out


func _full_creature_list() -> Array:
	var clist := []
	for c in creatures:
		clist.append(c.to_dict())
	for raw: Variant in _raw_bad_creatures:
		clist.append(Coerce.deep_copy(raw))
	return clist


func _full_effect_list() -> Array:
	var elist := []
	for e in effects:
		elist.append(e.to_dict())
	for raw: Variant in _raw_bad_effects:
		elist.append(Coerce.deep_copy(raw))
	return elist


func _combat_dict() -> Dictionary:
	var combat := initiative.to_dict()
	var excluded := PackedStringArray()
	for c in creatures:
		if not initiative.has_combatant(c):
			excluded.append(c.id)
	if not excluded.is_empty():
		combat["excluded_ids"] = Array(excluded)
	return combat


static func _walls_list(cells: Dictionary) -> Array:
	var sorted: Array[Vector2i] = []
	for k: Variant in cells:
		sorted.append(k)
	sorted.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.x < b.x or (a.x == b.x and a.y < b.y))
	var out := []
	for w in sorted:
		out.append([w.x, w.y])
	return out


static func _cells_of(list: Array) -> Dictionary:
	var cells := {}
	for entry: Variant in list:
		var cell: Variant = wall_cell(entry)
		if cell != null:
			cells[cell] = true
	return cells


## [param cells] with the journaled strokes applied (in place).
func _journaled(cells: Dictionary) -> Dictionary:
	for cell: Variant in _j_w_removed:
		cells.erase(cell)
	for cell: Variant in _j_w_added:
		cells[cell] = true
	return cells


## [param file]'s WALLS_BY_MAP list in [param cfg], or null.
static func _entry_walls(cfg: Dictionary, file: String) -> Variant:
	if file == "" or typeof(cfg.get(WALLS_BY_MAP)) != TYPE_DICTIONARY:
		return null
	var entry: Variant = (cfg[WALLS_BY_MAP] as Dictionary).get(file)
	return entry if typeof(entry) == TYPE_ARRAY else null


## [param file]'s copy in maps[file].scan_data (a list) with [member mirror_walls], else null.
func _walls_copy(cfg: Dictionary, file: String) -> Variant:
	if not mirror_walls or file == "" or typeof(cfg.get("maps")) != TYPE_DICTIONARY:
		return null
	var entry: Variant = (cfg["maps"] as Dictionary).get(file)
	if typeof(entry) != TYPE_DICTIONARY or typeof((entry as Dictionary).get("scan_data")) != TYPE_DICTIONARY:
		return null
	var copy: Variant = (entry["scan_data"] as Dictionary).get(WALLS_COPY)
	return copy if typeof(copy) == TYPE_ARRAY else null


## "<stem>" of a map named "<stem> (animated).<ext>" or "<stem> (animated N).<ext>" (VeoPipeline.unique_target), else "".
static func animated_stem(file: String) -> String:
	if _animated_rx == null:
		_animated_rx = RegEx.create_from_string("^(.+) \\(animated(?: \\d+)?\\)$")
	var m := _animated_rx.search(file.get_basename())
	return m.get_string(1) if m != null else ""


## The walls of the image this map is the animated version of ("<stem>.<ext>" in the same folder): its entry or copy;
## null when it has none.
func _source_walls(cfg: Dictionary) -> Variant:
	var stem := animated_stem(map_file)
	if stem == "":
		return null
	var names: Array = []
	for key: String in [WALLS_BY_MAP, "maps"]:
		if typeof(cfg.get(key)) == TYPE_DICTIONARY:
			names.append_array((cfg[key] as Dictionary).keys())
	names.sort()
	for n: Variant in names:
		var file := str(n)
		if file == map_file or file.get_basename() != stem:
			continue
		var list: Variant = _entry_walls(cfg, file)
		if list == null:
			list = _walls_copy(cfg, file)
		if list != null:
			return list
	return null


## The open map's walls in [param cfg]: {cells, own, from} from its WALLS_BY_MAP entry, else its copy (mirror_walls),
## else (inherited) the entry of the image it animates, else V1's folder-wide list. {} when the file holds none of
## them, or lost the map's own walls (V1's launcher drops unknown keys): the live walls are kept and written back.
func _walls_source(cfg: Dictionary) -> Dictionary:
	var own: Variant = _entry_walls(cfg, map_file)
	if own != null:
		return {"cells": _cells_of(own), "own": true, "from": "entry"}
	if _walls_own:
		return {}
	own = _walls_copy(cfg, map_file)
	if own != null:
		return {"cells": _cells_of(own), "own": true, "from": "copy"}
	var source: Variant = _source_walls(cfg)
	if source != null:
		return {"cells": _cells_of(source), "own": false, "from": "source"}
	if typeof(cfg.get("walls")) != TYPE_ARRAY:
		return {}
	return {"cells": _cells_of(cfg["walls"]), "own": false, "from": "walls"}


func _note_inherited(src: Dictionary) -> void:
	if not src.is_empty() and not src["own"]:
		_inherited = (src["cells"] as Dictionary).duplicate()
		_inherited_from = src["from"]


## V1's list this map inherits is gone from [param base] (V1's launcher drops it): [param out] gets it back, as earlier
## V2 saves did.
func _restore_v1_walls(base: Dictionary, out: Dictionary) -> void:
	if not _walls_own and _inherited_from == "walls" and not _inherited.is_empty() and _walls_source(base).is_empty():
		out["walls"] = _walls_list(_inherited)


## The map's entry = the file's walls for it with the strokes applied; a map showing an inherited list gets its own
## entry, seeded from that list as the file holds it now, with its first stroke. What the file lost is written back:
## the map's own walls, or V1's list it inherits.
func _merge_map_walls(base: Dictionary, out: Dictionary) -> void:
	_restore_v1_walls(base, out)
	var src := _walls_source(out)
	var stroked := not (_j_w_added.is_empty() and _j_w_removed.is_empty())
	if src.is_empty():
		if _walls_own or stroked or not walls.is_empty():
			_put_map_walls(out, walls) # nothing in the file for this map: keep what is shown
	elif stroked or src["own"]:
		_put_map_walls(out, _journaled(src["cells"]), stroked or src["from"] != "entry")


## [param cells] as the map's WALLS_BY_MAP entry (when [param entry]) and, with mirror_walls, as its copy when that
## differs.
func _put_map_walls(out: Dictionary, cells: Dictionary, entry: bool = true) -> void:
	if entry:
		out[WALLS_BY_MAP] = _with_map_walls(out.get(WALLS_BY_MAP), cells)
	if mirror_walls:
		_put_walls_copy(out, cells)


## A copy of the WALLS_BY_MAP object with this map's entry set to [param cells]; other maps' entries stay verbatim.
func _with_map_walls(by_map: Variant, cells: Dictionary) -> Dictionary:
	var out: Dictionary = (by_map as Dictionary).duplicate() if typeof(by_map) == TYPE_DICTIONARY else {}
	out[map_file] = _walls_list(cells)
	return out


## maps[map_file].scan_data[WALLS_COPY] = [param cells], copied along the path; nothing when the map has no entry or
## a value on the way is not an object (never normalized).
func _put_walls_copy(out: Dictionary, cells: Dictionary) -> void:
	var maps: Variant = out.get("maps")
	if typeof(maps) != TYPE_DICTIONARY or typeof((maps as Dictionary).get(map_file)) != TYPE_DICTIONARY:
		return
	var entry: Dictionary = (maps as Dictionary)[map_file]
	var scan: Variant = entry.get("scan_data", {})
	if typeof(scan) != TYPE_DICTIONARY:
		return
	var list := _walls_list(cells)
	if (scan as Dictionary).get(WALLS_COPY) == list:
		return
	var new_scan: Dictionary = (scan as Dictionary).duplicate()
	new_scan[WALLS_COPY] = list
	var new_entry := entry.duplicate()
	new_entry["scan_data"] = new_scan
	var new_maps: Dictionary = (maps as Dictionary).duplicate()
	new_maps[map_file] = new_entry
	out["maps"] = new_maps


## The file lost a top-level key this encounter has content for (V1's launcher rewrites a folder config with only
## maps, tokens, player_sprites and creatures).
func _lost_keys(base: Dictionary) -> bool:
	for k: String in ["creatures", "effects", "combat", "combat_log"]:
		if not raw_config.has(k) or base.has(k):
			continue
		match k:
			"creatures":
				if not (creatures.is_empty() and _raw_bad_creatures.is_empty()):
					return true
			"effects":
				if not (effects.is_empty() and _raw_bad_effects.is_empty()):
					return true
			"combat":
				if initiative.in_combat or _combat_dict().has("excluded_ids"):
					return true
			"combat_log":
				if log.size() > 0:
					return true
	return false


func _watch(c: CreatureState) -> void:
	var cb := _on_creature_changed.bind(c.id)
	_creature_cbs[c.get_instance_id()] = cb
	c.changed.connect(cb)


func _unwatch(c: CreatureState) -> void:
	var key := c.get_instance_id()
	if _creature_cbs.has(key):
		var cb: Callable = _creature_cbs[key]
		if c.changed.is_connected(cb):
			c.changed.disconnect(cb)
		_creature_cbs.erase(key)


func _log_condition_changes(c: CreatureState, added: Array, removed: Array, cause: String) -> void:
	for cond: Variant in added:
		if cond == "Dead":
			log_event("death", "%s has died!" % c.name, _side(c, {"id": c.id, "cause": cause}))
		else:
			log_event("condition", "%s gained %s" % [c.name, cond], {"id": c.id, "condition": cond, "on": true, "auto": true})
	for cond: Variant in removed:
		log_event("condition", "%s lost %s" % [c.name, cond], {"id": c.id, "condition": cond, "on": false, "auto": true})


## [param data] with "ally": true for a creature on the party's side: a run's summary tells allies from foes by it, also
## once the creature is gone.
static func _side(c: CreatureState, data: Dictionary) -> Dictionary:
	if c.is_ally():
		data[CreatureState.ALLY_KEY] = true
	return data


static func _num(f: float) -> String:
	if f == floorf(f):
		return str(int(f))
	return str(snappedf(f, 0.01))


func _on_creature_changed(what: StringName, id: String) -> void:
	if _mute > 0:
		return
	var c := get_creature(id)
	if c == null:
		return
	creature_changed.emit(c, what)
	if what == &"initiative":
		_emit_combat()
	if not _external:
		_journal_modify(_j_c_added, _j_c_modified, id)
	_emit_changed()


func _on_order_changed() -> void:
	if _mute > 0:
		return
	_emit_combat()
	if not _external:
		_j_combat = true
	_emit_changed()


func _on_turn_changed(c: CreatureState, round_num: int) -> void:
	if _mute > 0 or restoring:
		return
	if c != null:
		log_event("turn", "%s's turn (Round %d)" % [c.name, round_num], {"id": c.id, "round": round_num})
	_j_combat = true # the tracker moved the turn, also when an external removal caused it
	_emit_combat()
	_emit_changed()


func _on_combat_state_changed(on: bool) -> void:
	if _mute > 0 or restoring:
		return
	_j_combat = true
	log_event("combat", "Combat started!" if on else "Combat ended.", {})
	if on:
		for c in initiative.combatants.duplicate():
			_show_fighter(c)


func _on_initiative_changed(c: CreatureState, how: StringName, details: String) -> void:
	if _mute > 0 or c == null:
		return
	match how:
		&"roll":
			log_event("initiative", "%s rolled %.0f initiative" % [c.name, c.initiative], {"id": c.id, "details": details})
		&"manual":
			log_event("initiative", "%s initiative set to %s" % [c.name, _num(c.initiative)], {"id": c.id})
		&"clear":
			log_event("initiative", "%s initiative cleared" % c.name, {"id": c.id})


func _on_log_entry(entry: Dictionary) -> void:
	log_added.emit(entry)
	if _mute == 0 and not _external:
		_j_log = true
		_emit_changed()


func _on_log_cleared() -> void:
	if _mute == 0 and not _external:
		_j_log = true
		_emit_changed()
