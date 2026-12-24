class_name CampaignReadiness
extends RefCounted

## The Campaign tab's checklist per encounter; a "todo" item must be done before the encounter is ready.

const OK := "ok"
const WARN := "warn"
const TODO := "todo"
const INFO := "info"
const KEYS: PackedStringArray = ["recovery", "map", "grid", "walls", "creatures", "party", "read_aloud", "loot", "milestone",
	"player_map"]


## [param campaign]: CampaignScanner.scan(); [param enc]: one of its encounters; [param records]: the characters.
## {items, ready (no todo item), todo, warn (counts), placed, walls, map_px, creatures (as config.json holds them)}.
static func check(campaign: Dictionary, enc: Dictionary, records: Array[Dictionary]) -> Dictionary:
	var items: Array[Dictionary] = []
	if not RecoveryStore.list_unsaved(str(enc["path"])).is_empty():
		items.append(_item("recovery", WARN, "Unsaved", "A save failed at the table: Restore unsaved changes… below"))
	if str(enc.get("error", "")) != "":
		items.append(_item("encounter", TODO, "encounter.json", "Cannot be read (%s): nothing is written to it" % enc["error"]))
	var data: Dictionary = enc.get("data", {})
	var map_path := str(enc.get("map_path", ""))
	var file := str(enc.get("map_file", ""))
	var px := map_size(map_path)
	var scene := CampaignStore.is_scene(data)
	if scene:
		var pic := "%d × %d px" % [int(px.x), int(px.y)] if px.x > 0.0 else file
		items.append(_item("map", OK if map_path != "" and FileAccess.file_exists(map_path) else TODO, "Picture",
			("%s: what the TV shows (another picture: ＋ Map ▾)" % pic) if map_path != "" and FileAccess.file_exists(map_path)
			else "No picture: add one with ＋ Map ▾"))
		items.append(_item("scene", INFO, "Scene", "No battle map: talk, travel and roleplay on the 2D table, then on to %s"
			% Coerce.to_str(CampaignRun.next_of(campaign, str(enc.get("id", ""))).get("title"), "the next encounter")))
	elif map_path == "":
		items.append(_item("map", TODO, "Map", "No map yet: import one, use a library map or make an AI map (＋ Map ▾)"))
	elif not FileAccess.file_exists(map_path):
		items.append(_item("map", TODO, "Map", "%s is missing" % file))
	else:
		var extra := (enc["maps"] as PackedStringArray).size() - 1 if typeof(enc.get("maps")) == TYPE_PACKED_STRING_ARRAY else 0
		var parts := PackedStringArray(["%d × %d px" % [int(px.x), int(px.y)] if px.x > 0.0 else file])
		if extra > 0:
			parts.append("%d variant%s" % [extra, "" if extra == 1 else "s"])
		items.append(_item("map", OK, "Map", " · ".join(parts)))
	if not scene:
		items.append(_grid_item(file, px))
	var state := ConfigManager.load_encounter(str(enc["path"]), file)
	var walls := state.get_walls().size()
	var placed := 0
	for c in state.creatures:
		if not c.is_player and c.summoned_by == "":
			placed += 1
	if scene:
		pass
	elif state.load_error != "":
		items.append(_item("walls", TODO, "Walls", "config.json cannot be read: the table opens read-only (%s)" % state.load_error))
	elif walls > 0:
		items.append(_item("walls", OK, "Walls", "%d wall cell%s" % [walls, "" if walls == 1 else "s"]))
	else:
		items.append(_item("walls", WARN, "Walls", "None painted (fine outdoors): W at the table"))
	if not scene:
		items.append(_creatures_item(enc, data, placed))
	items.append(_party_item(campaign, records))
	var texts: Array = data["read_aloud"] if typeof(data.get("read_aloud")) == TYPE_ARRAY else []
	items.append(_item("read_aloud", OK if not texts.is_empty() else INFO, "Read-aloud",
		"%d text%s" % [texts.size(), "" if texts.size() == 1 else "s"] if not texts.is_empty() else "None"))
	var loot: Array = data["loot"] if typeof(data.get("loot")) == TYPE_ARRAY else []
	if not loot.is_empty():
		var found := CampaignStore.progress_entry_of(campaign.get("progress", {}), str(enc.get("id", ""))).has(CampaignRun.LOOT_IDS)
		var what := PackedStringArray()
		for x: Variant in loot:
			if typeof(x) == TYPE_DICTIONARY:
				var coins := CampaignLoot.clean_coins((x as Dictionary).get("coins"))
				what.append(CampaignLoot.coins_text(coins) if not coins.is_empty() else CampaignLoot.describe(x))
		items.append(_item("loot", INFO, "Loot", ("Found: " if found else "") + " · ".join(what)))
	var milestone := Coerce.to_str(data.get("milestone"), "").strip_edges()
	if milestone != "":
		items.append(_item("milestone", INFO, "Milestone", milestone))
	items.append(_player_item(map_path))
	var todo := items.filter(func(i: Dictionary) -> bool: return i["state"] == TODO).size()
	var warn := items.filter(func(i: Dictionary) -> bool: return i["state"] == WARN).size()
	return {"items": items, "ready": todo == 0, "todo": todo, "warn": warn, "placed": placed, "walls": walls, "map_px": px,
		"creatures": state.creatures}


## Pixel size of a map (an animated map: its poster when the header does not say); ZERO when unknown.
static func map_size(map_path: String) -> Vector2:
	if map_path == "" or not FileAccess.file_exists(map_path):
		return Vector2.ZERO
	var px := AssetScanner.read_native_size(map_path, MediaFiles.sniff(map_path))
	if px == Vector2.ZERO:
		var poster := MediaFiles.find_poster_sidecar(map_path)
		if poster != "":
			px = Vector2(ImageHeader.read_size(poster))
	return px


## The saved calibration (scan_data.v2_grid) is "ok", a grid from the file name or set elsewhere a warning, the
## 20-column default and a map campaigns/config.json does not list are to do.
static func _grid_item(file: String, px: Vector2) -> Dictionary:
	if file == "":
		return _item("grid", TODO, "Grid", "No map")
	var entry := ConfigManager.get_map_entry(CampaignStore.root_dir(), file)
	if entry.is_empty():
		return _item("grid", TODO, "Grid", "Not registered yet: 📐 Grid…, Prepare or Run registers it")
	var saved := MapCalibration.from_saved(entry, px)
	if not saved.is_empty():
		var conf := " %d%%" % roundi(float(saved.get("confidence", 0.0)) * 100.0) if saved.get("source") == "detected" else ""
		return _item("grid", OK, "Grid", "%d × %d squares · %s%s (saved)" % [int(saved["cols"]), int(saved["rows"]),
			MapCalibration.kind_label(saved), conf])
	var dims := GridGeometry.resolve_dims(file, {file: entry}, px)
	var flagged := MapCalibration.override_warning(entry, file, px)
	if flagged != "":
		return _item("grid", WARN, "Grid", flagged)
	if GridGeometry.filename_dims(file) == dims:
		return _item("grid", WARN, "Grid", "%d × %d from the file name, not checked: 📐 Grid…" % [dims.x, dims.y])
	if dims == Vector2i(GridGeometry.DEFAULT_COLS, GridGeometry.rows_for(GridGeometry.DEFAULT_COLS, px)):
		return _item("grid", TODO, "Grid", "%d × %d by default: check it with 📐 Grid…" % [dims.x, dims.y])
	return _item("grid", WARN, "Grid", "%d × %d, not checked: 📐 Grid…" % [dims.x, dims.y])


static func _creatures_item(enc: Dictionary, data: Dictionary, placed: int) -> Dictionary:
	var cr := CampaignRun.creature_rows(str(enc["path"]), data)
	var listed: int = cr["count"]
	var missing: PackedStringArray = cr["missing"]
	var miss := " · not found: " + ", ".join(missing) if not missing.is_empty() else ""
	var status := str(enc.get("status", "unvisited"))
	if status == "in_progress" and placed == 0 and listed > 0:
		return _item("creatures", WARN, "Creatures", ("None on the map, %d in the starting setup: the classic app removes them "
			+ "when it opens the encounter; ↺ Reset puts them back%s") % [listed, miss])
	if status in ["in_progress", "cleared", "skipped"]:
		return _item("creatures", WARN if miss != "" else INFO, "Creatures", "%d on the map%s" % [placed, miss])
	if listed == 0 and placed == 0:
		return _item("creatures", WARN, "Creatures", "None yet: place them at the table, then 📌 Keep setup%s" % miss)
	if listed == 0:
		return _item("creatures", WARN, "Creatures", "%d on the map, not kept as the starting setup%s" % [placed, miss])
	if placed < listed:
		return _item("creatures", TODO, "Creatures", "%d of %d placed: Prepare places them%s" % [placed, listed, miss])
	return _item("creatures", WARN if miss != "" else OK, "Creatures", "%d placed (starting setup)%s" % [placed, miss])


static func _party_item(campaign: Dictionary, records: Array[Dictionary]) -> Dictionary:
	var party: PackedStringArray = campaign.get("party", PackedStringArray())
	if party.is_empty():
		return _item("party", WARN, "Party", "No characters yet: add them under Party")
	var rows := CampaignRun.party_rows(party, records)
	var problems: PackedStringArray = rows["problems"]
	var names := PackedStringArray()
	var ruleset := str(campaign.get("ruleset", RulesDB.DEFAULT_RULESET))
	for r in records:
		if party.has(str(r["id"])):
			names.append(Coerce.to_str(r.get("name"), str(r["id"])))
			if Coerce.to_str(r.get("ruleset"), RulesDB.DEFAULT_RULESET) != ruleset:
				problems.append("%s plays by other rules than the campaign" % Coerce.to_str(r.get("name"), str(r["id"])))
	if not problems.is_empty():
		return _item("party", WARN, "Party", "; ".join(problems))
	return _item("party", OK, "Party", "%d: %s" % [names.size(), ", ".join(names)])


## What the phones, the TV and the shared page show for the map (decision D35).
static func _player_item(map_path: String) -> Dictionary:
	var found := PlayerViewMedia.player_candidate(map_path)
	if found == "":
		return _item("player_map", INFO, "Player version", "None: players see this map")
	if PlayerViewMedia.player_version(map_path) == "":
		return _item("player_map", WARN, "Player version", "%s has other proportions than the map: players see the map itself" % found.get_file())
	return _item("player_map", OK, "Player version", "Players see %s" % found.get_file())


static func _item(key: String, state: String, label: String, text: String) -> Dictionary:
	return {"key": key, "state": state, "label": label, "text": text}
