class_name RosterMerge
extends RefCounted

## Launcher roster + saved creatures -> encounter creatures (V1's algorithm with its data-loss bug fixed).


## Rows, then the enabled party rows, then their familiars: the i-th instance of a row reuses the i-th unused
## saved creature with the same token_path (only a picked size overrides token_scale), the rest are created.
## A party row of a character (character_id, CharacterSync.party_rows) reuses the saved creature it names (creature_id)
## whatever its token, else the one whose sheet names the character, else an unlinked player creature of its token;
## never another creature of its token, and without a match it gets a new creature.
## keep_unlisted keeps every saved creature in saved order; false drops the unlisted and surplus ones.
static func merge(saved: Array[CreatureState], rows: Array[Dictionary],
		party: Array[Dictionary], keep_unlisted: bool = true) -> Array[CreatureState]:
	var queues := {} # token_path -> saved creatures not yet reused
	var by_id := {}
	var so_far: Array[CreatureState] = [] # what a new familiar may be linked to
	for c in saved:
		if c == null:
			continue
		if not queues.has(c.token_path):
			queues[c.token_path] = []
		(queues[c.token_path] as Array).append(c)
		if not by_id.has(c.id):
			by_id[c.id] = c
		so_far.append(c)
	var all_rows: Array[Dictionary] = []
	for r in rows:
		all_rows.append(_normalize(r, false))
	var enabled_party: Array[Dictionary] = []
	for p in party:
		if p.has("enabled") and not Coerce.to_bool(p.get("enabled"), true):
			continue
		var row := _normalize(p, true)
		enabled_party.append(row)
		all_rows.append(row)
	for p in enabled_party:
		var fam_path: String = p["familiar"]
		if fam_path == "":
			continue
		var fam_name := fam_path.get_file().replace(".png", "").replace("_", " ")
		all_rows.append({
			"token_path": fam_path, "count": 1, "token_scale": 0.5, "has_scale": true,
			"name": "%s (%s)" % [fam_name, p["name"]], "hp": 1, "hp_max": 1, "ac": 11,
			"is_player": false, "familiar_of": p["name"], "familiar": "", "extra": {}, "character_id": "", "creature_id": "",
		})
	var used := {}
	var reserved := {} # creatures a character row names: other rows of their token never take them
	var later := {} # token_path -> instances the rows still to come reuse from its queue
	for row in all_rows:
		if row["character_id"] != "" and row["creature_id"] != "":
			reserved[row["creature_id"]] = true
		if row["character_id"] == "":
			later[row["token_path"]] = int(later.get(row["token_path"], 0)) + int(row["count"])
	var fresh: Array[CreatureState] = []
	var col_offset := 0
	for row in all_rows:
		var count: int = row["count"]
		var path: String = row["token_path"]
		var queue: Array = queues.get(path, [])
		if row["character_id"] == "":
			later[path] = int(later[path]) - count
		var inherit_scale := -1.0
		for i in count:
			var reuse: CreatureState = null
			if row["character_id"] != "":
				if i == 0:
					reuse = _character_creature(row, saved, by_id, used, reserved)
			else:
				while not queue.is_empty() and reuse == null:
					var next: CreatureState = queue.pop_front()
					if not used.has(next.get_instance_id()) and not reserved.has(next.id):
						reuse = next
			if reuse != null:
				if row["has_scale"]:
					reuse.token_scale = row["token_scale"]
				inherit_scale = reuse.token_scale
				used[reuse.get_instance_id()] = true
			else:
				var c := _new_creature(row, i, count, col_offset, so_far, inherit_scale)
				fresh.append(c)
				so_far.append(c)
		if row["has_scale"]:
			# The picked size applies to the surplus saved copies too, not to the ones a later row of the token reuses.
			var claimed := int(later.get(path, 0))
			for c: CreatureState in queue:
				if used.has(c.get_instance_id()) or reserved.has(c.id):
					continue
				if claimed > 0:
					claimed -= 1
				else:
					c.token_scale = row["token_scale"]
		col_offset += count
	var out: Array[CreatureState] = []
	for c in saved:
		if c == null:
			continue
		if keep_unlisted or used.has(c.get_instance_id()):
			out.append(c)
	out.append_array(fresh)
	return out


static func _character_creature(row: Dictionary, saved: Array[CreatureState], by_id: Dictionary, used: Dictionary,
		reserved: Dictionary) -> CreatureState:
	var named: CreatureState = by_id.get(row["creature_id"])
	if named != null and not used.has(named.get_instance_id()):
		return named
	var file := str(row["token_path"]).get_file()
	for by_sheet: bool in [true, false]:
		for c in saved:
			if c == null or used.has(c.get_instance_id()):
				continue
			var sid := CharacterLink.sheet_id(c)
			if by_sheet and sid == row["character_id"]:
				return c
			if not by_sheet and sid == "" and c.is_player and file != "" and c.token_path.get_file() == file \
					and not reserved.has(c.id):
				return c
	return null


static func _normalize(r: Dictionary, is_party: bool) -> Dictionary:
	var row := {}
	row["token_path"] = Coerce.to_str(r.get("token_path", r.get("path")), "")
	row["count"] = 1 if is_party else maxi(0, Coerce.to_int(r.get("count"), 1))
	var has_scale := false
	var scale := 1.0
	if r.has("token_scale") and Coerce.to_num(r.get("token_scale")) != null:
		scale = Coerce.to_float(r.get("token_scale"), 1.0)
		has_scale = true
	elif r.has("size") and Coerce.to_num(r.get("size")) != null:
		scale = Coerce.to_float(r.get("size"), 100.0) / 100.0
		has_scale = true
	row["token_scale"] = scale if scale > 0.0 else 1.0
	row["has_scale"] = has_scale
	row["name"] = Coerce.to_str(r.get("name"), "").strip_edges()
	row["hp"] = maxi(0, Coerce.to_int(r.get("hp"), 10))
	row["hp_max"] = maxi(1, Coerce.to_int(r.get("hp_max"), maxi(1, row["hp"])))
	row["ac"] = Coerce.to_int(r.get("ac"), 10)
	row["is_player"] = true if is_party else Coerce.to_bool(r.get("is_player"), false)
	row["familiar_of"] = Coerce.to_str(r.get("familiar_of"), "")
	row["familiar"] = Coerce.to_str(r.get("familiar"), "") if is_party else ""
	row["character_id"] = Coerce.to_str(r.get("character_id"), "") if is_party else ""
	row["creature_id"] = Coerce.to_str(r.get("creature_id"), "") if is_party else ""
	# Encounter rows (campaign encounter.json) place their creatures and may hide them from the players.
	var positions: Array[Vector2i] = []
	var raw_positions: Variant = r.get("positions")
	if typeof(raw_positions) == TYPE_ARRAY:
		for p: Variant in raw_positions:
			positions.append(Coerce.to_cell(p, Vector2i(-1, -1)))
	row["positions"] = positions
	row["hidden"] = Coerce.to_bool(r.get("hidden"), false)
	var extra := {}
	for k in ["speed", "initiative_modifier", "size_category", "character_sheet", MonsterFields.KEY, CreatureState.ALLY_KEY]:
		if r.has(k) and r[k] != null:
			extra[k] = r[k]
	row["extra"] = extra
	return row


static func _new_creature(row: Dictionary, i: int, count: int, col_offset: int,
		so_far: Array[CreatureState], inherit_scale: float) -> CreatureState:
	var path: String = row["token_path"]
	var base: String = row["name"]
	if base == "":
		base = NameUtils.extract_creature_name(path.get_file())
	var c := CreatureState.create(NameUtils.numbered(base, i, count), row["hp"], row["hp_max"])
	c.ac = row["ac"]
	c.is_player = row["is_player"]
	c.token_path = path
	if row["has_scale"]:
		c.token_scale = row["token_scale"]
	elif inherit_scale > 0.0:
		c.token_scale = inherit_scale
	c.position = Vector2i(col_offset + i, 0)
	var positions: Array[Vector2i] = row.get("positions", [] as Array[Vector2i])
	if i < positions.size() and positions[i].x >= 0 and positions[i].y >= 0:
		c.position = positions[i]
	if row.get("hidden", false):
		c.is_visible = false
	var extra: Dictionary = row["extra"]
	if not extra.is_empty():
		c.apply_fields(extra)
	var owner: String = row["familiar_of"]
	if owner != "":
		for other in so_far:
			if other.is_player and other.name == owner:
				c.summoned_by = other.id
				c.summon_color = CreatureState.FAMILIAR_COLOR
				break
	return c
