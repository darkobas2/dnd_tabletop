class_name CampaignRun
extends RefCounted

## A campaign encounter's starting creatures (Prepare, Reset, Keep setup), the party's rows and progress.json while it
## is played and when it ends.

## The encounter being played in this process: {campaign_dir, id, folder, started, state: EncounterState}. The open
## table's EncounterState is kept after the table closes so End reads its whole in-memory log (the file keeps 200 lines).
static var current: Dictionary = {}

const TOKEN_DIRS: PackedStringArray = ["monster_tokens", "summon_tokens", "player_sprites"]
## progress.json encounter key: the ids of the loot entries record_loot() made (the encounter's loot is recorded once).
const LOOT_IDS := "loot_ids"


## Where a creature's token is: an absolute path, the encounter folder, then monster_tokens, summon_tokens and
## player_sprites; "" when not found.
static func token_path(token: String, enc_dir: String) -> String:
	if token == "":
		return ""
	if token.is_absolute_path():
		return token if FileAccess.file_exists(token) else ""
	var candidates := [enc_dir.path_join(token)]
	for d in TOKEN_DIRS:
		candidates.append(ConfigManager.get_base_dir().path_join(d).path_join(token))
	for p: String in candidates:
		if FileAccess.file_exists(p):
			return p.simplify_path()
	return ""


## Roster rows (RosterMerge) of encounter.json's creatures: {rows, missing (tokens not found), count}.
static func creature_rows(enc_dir: String, data: Dictionary) -> Dictionary:
	var rows: Array[Dictionary] = []
	var missing := PackedStringArray()
	var count := 0
	for e: Variant in (data["creatures"] if typeof(data.get("creatures")) == TYPE_ARRAY else []):
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = e
		var token := Coerce.to_str(d.get("token"), "")
		var path := token_path(token, enc_dir)
		var n := maxi(0, Coerce.to_int(d.get("count"), 1))
		if path == "":
			missing.append(token if token != "" else Coerce.to_str(d.get("name"), "?"))
			continue
		count += n
		var row := {"token_path": path, "count": n, "name": Coerce.to_str(d.get("name"), ""),
			"hp": maxi(1, Coerce.to_int(d.get("hp"), 10)), "ac": Coerce.to_int(d.get("ac"), 10)}
		for k in ["positions", "hidden", "size", "speed", "initiative_modifier", "size_category", MonsterFields.KEY]:
			if d.has(k) and d[k] != null:
				row[k] = Coerce.deep_copy(d[k])
		if Coerce.to_bool(d.get(CreatureState.ALLY_KEY), false):
			row[CreatureState.ALLY_KEY] = true
		rows.append(row)
	return {"rows": rows, "missing": missing, "count": count}


## Party rows of the campaign's characters for Session.start_encounter (CharacterSync completes them); [param starts]:
## encounter.json's party_start {character id: [gx, gy]} for creatures made new ("*": cells for the characters without
## their own, in party order). {rows, problems (lines), ids (placed)}.
static func party_rows(party: PackedStringArray, records: Array[Dictionary], starts: Dictionary = {}) -> Dictionary:
	var rows: Array[Dictionary] = []
	var problems := PackedStringArray()
	var ids := PackedStringArray()
	var by_id := {}
	for r in records:
		by_id[str(r["id"])] = r
	var spare: Array = (starts["*"] as Array).duplicate() if typeof(starts.get("*")) == TYPE_ARRAY else []
	for id in party:
		if not by_id.has(id):
			problems.append("Character %s is missing from %s" % [id, CharacterStore.root_dir()])
			continue
		var rec: Dictionary = by_id[id]
		var name := Coerce.to_str(rec.get("name"), id)
		var sprite := Coerce.to_str(rec.get("sprite"), "")
		var path := ConfigManager.get_base_dir().path_join("player_sprites").path_join(sprite)
		if sprite == "" or not FileAccess.file_exists(path):
			problems.append("%s has no sprite in player_sprites/: pick one in the Characters tab" % name if sprite == ""
				else "%s's sprite %s is missing" % [name, sprite])
			continue
		var model := CharacterModel.new(rec)
		var row := {"token_path": path, "enabled": true, "name": name, "hp": maxi(1, model.effective_hp_max()),
			"ac": model.effective_ac(), "level": maxi(1, model.total_level())}
		if typeof(starts.get(id)) == TYPE_ARRAY:
			row["positions"] = [starts[id]]
		elif not spare.is_empty():
			row["positions"] = [spare.pop_front()]
		rows.append(row)
		ids.append(id)
	return {"rows": rows, "problems": problems, "ids": ids}


## Registers the encounter's maps that campaigns/config.json does not list yet (V1 lists unregistered images without a
## "WxH" as tokens): the file name's grid, else 20 columns. Returns how many were added.
static func register_maps(enc: Dictionary) -> int:
	var n := 0
	var known: Variant = ConfigManager.load_adventure(CampaignStore.root_dir()).get("maps")
	for f: String in enc.get("maps", []):
		if typeof(known) == TYPE_DICTIONARY and (known as Dictionary).has(f):
			continue
		var px := Vector2(ImageHeader.read_size(str(enc["path"]).path_join(f)))
		if CampaignStore.register_map(f, GridGeometry.resolve_dims(f, {}, px)) == OK:
			n += 1
	return n


## Writes the starting creatures into the encounter's config.json (rows only add or reuse: preparing twice adds nothing)
## and registers its maps. {ok, error, added, registered, missing}.
static func prepare(enc: Dictionary) -> Dictionary:
	var out := {"ok": false, "error": "", "added": 0, "registered": 0, "missing": PackedStringArray()}
	var why := CampaignStore.writable_error()
	if why != "":
		out["error"] = why
		return out
	out["registered"] = register_maps(enc)
	var folder: String = enc["path"]
	var state := ConfigManager.load_encounter(folder, str(enc.get("map_file", "")))
	if state.load_error != "":
		out["error"] = state.load_error
		return out
	var cr := creature_rows(folder, enc.get("data", {}))
	out["missing"] = cr["missing"]
	var before := state.creatures.size()
	var merged := EncounterState.merge_roster(state.creatures, cr["rows"], [], true)
	if state.replace_creatures(merged):
		var err := ConfigManager.save_encounter(state)
		if err != OK:
			out["error"] = ConfigManager.last_error
			return out
	out["added"] = state.creatures.size() - before
	out["ok"] = true
	return out


## Back to the starting setup after a backup of config.json: the creatures become encounter.json's starting creatures
## (the party's creatures go too: the next run brings the characters back with their own state), effects, combat
## state and log are cleared; walls, maps and every other key stay. {ok, error, backup, removed, added}.
static func reset(enc: Dictionary) -> Dictionary:
	var out := {"ok": false, "error": "", "backup": "", "removed": 0, "added": 0}
	var why := CampaignStore.writable_error()
	if why != "":
		out["error"] = why
		return out
	var folder: String = enc["path"]
	var path := folder.path_join(ConfigManager.CONFIG_FILE)
	var r := ConfigManager.read_json(path)
	if not r["ok"]:
		out["error"] = str(r["error"])
		return out
	var cfg: Dictionary = r["data"]
	var shape := EncounterState.shape_error(cfg, str(enc.get("map_file", "")))
	if shape != "":
		out["error"] = "%s: %s" % [path, shape]
		return out
	if CampaignStore.backup(path) != OK:
		out["error"] = "Not reset: the backup failed (%s)" % CampaignStore.last_error
		return out
	out["backup"] = ConfigManager.last_backup
	register_maps(enc)
	var cr := creature_rows(folder, enc.get("data", {}))
	var fresh := EncounterState.merge_roster([] as Array[CreatureState], cr["rows"], [], true)
	var list := []
	for c in fresh:
		list.append(c.to_dict())
	out["removed"] = (cfg["creatures"] as Array).size() if typeof(cfg.get("creatures")) == TYPE_ARRAY else 0
	out["added"] = list.size()
	cfg["creatures"] = list
	cfg["effects"] = []
	cfg.erase("combat")
	cfg.erase("combat_log")
	var err := ConfigManager.write_json_atomic(path, cfg)
	if err != OK:
		out["error"] = ConfigManager.last_error
		return out
	out["ok"] = true
	return out


## The map's monsters as they stand now (neither player characters nor summons) become encounter.json's starting
## creatures; a row of the same token (and name) keeps its other keys (srd, notes, …) and gets the count, places, hidden,
## HP maximum, AC, size, speed and initiative modifier. The characters' places become party_start. {ok, error, count}.
static func capture_setup(enc: Dictionary) -> Dictionary:
	var out := {"ok": false, "error": "", "count": 0}
	var folder: String = enc["path"]
	var state := ConfigManager.load_encounter(folder, str(enc.get("map_file", "")))
	if state.load_error != "":
		out["error"] = state.load_error
		return out
	var groups := {} # key -> entry
	var order := []
	var starts := {}
	for c in state.creatures:
		if c.is_player and CharacterLink.sheet_id(c) != "":
			starts[CharacterLink.sheet_id(c)] = [c.position.x, c.position.y]
		if c.is_player or c.summoned_by != "":
			continue
		var base := _base_name(c.name)
		var key := "%s|%s|%d|%d|%s|%s|%s" % [c.token_path, base, c.hp_max, c.ac, c.is_visible, c.size_category, c.is_ally()]
		if not groups.has(key):
			var entry := {"token": _portable_token(c.token_path, folder), "name": base, "count": 0, "hp": c.hp_max,
				"ac": c.ac, "positions": [], "hidden": not c.is_visible, "speed": c.speed, "initiative_modifier": c.initiative_modifier}
			if c.is_ally():
				entry[CreatureState.ALLY_KEY] = true
			if not is_equal_approx(c.token_scale, 1.0):
				entry["size"] = roundi(c.token_scale * 100.0)
			if c.size_category != "Medium":
				entry["size_category"] = c.size_category
			groups[key] = entry
			order.append(key)
		var g: Dictionary = groups[key]
		g["count"] = int(g["count"]) + 1
		(g["positions"] as Array).append([c.position.x, c.position.y])
	for k: String in order:
		out["count"] = int(out["count"]) + int((groups[k] as Dictionary)["count"])
	var err := CampaignStore.modify_encounter(folder, func(e: Dictionary) -> Dictionary:
		var old: Array = e["creatures"] if typeof(e.get("creatures")) == TYPE_ARRAY else []
		var used := {}
		var list := []
		for k: String in order:
			list.append(_kept_row(old, groups[k], used))
		e["creatures"] = list
		if not starts.is_empty(): # without the party on the map its places stay as they were
			var prev: Variant = e.get("party_start")
			if typeof(prev) == TYPE_DICTIONARY and (prev as Dictionary).has("*"):
				starts["*"] = prev["*"]
			e["party_start"] = starts
		return e)
	if err != OK:
		out["error"] = CampaignStore.last_error
		return out
	out["ok"] = true
	return out


## [param g] written over the starting row it came from ([param old]: same token and name, else same token; one
## not [param used] first), so the row's other keys stay.
static func _kept_row(old: Array, g: Dictionary, used: Dictionary) -> Dictionary:
	var pick := -1
	for pass_: int in 3:
		for i in old.size():
			if pick >= 0 or typeof(old[i]) != TYPE_DICTIONARY or (pass_ < 2 and used.has(i)):
				continue
			var row: Dictionary = old[i]
			if Coerce.to_str(row.get("token"), "").get_file() == str(g["token"]).get_file() \
					and (pass_ == 1 or Coerce.to_str(row.get("name"), "") == str(g["name"])):
				pick = i
	var out: Dictionary = Coerce.deep_copy(old[pick]) if pick >= 0 else {}
	if pick >= 0:
		used[pick] = true
	for k: String in ["token", "name", "count", "hp", "ac", "positions", "hidden"]:
		out[k] = Coerce.deep_copy(g[k])
	for k: String in ["size", "size_category"]:
		if g.has(k):
			out[k] = g[k]
		else:
			out.erase(k)
	if g.has(CreatureState.ALLY_KEY):
		out[CreatureState.ALLY_KEY] = true
	if int(g["speed"]) != 30 or out.has("speed"): # CreatureState's default walking speed
		out["speed"] = g["speed"]
	if int(g["initiative_modifier"]) != 0 or out.has("initiative_modifier"):
		out["initiative_modifier"] = g["initiative_modifier"]
	return out


## The encounter is being played: progress.json status in_progress, current, the start time (an earlier run that was
## not ended keeps its own), a line in the running session's timeline. [param state] is the open table's encounter (kept
## for end()).
static func begin(campaign_dir: String, enc: Dictionary, map_file: String, state: EncounterState) -> Error:
	var id: String = enc["id"]
	var started := [0.0]
	var again := [false]
	var err := CampaignStore.modify_progress(campaign_dir, func(p: Dictionary) -> Dictionary:
		var all: Dictionary = p["encounters"] if typeof(p.get("encounters")) == TYPE_DICTIONARY else {}
		var e: Dictionary = all[id] if typeof(all.get(id)) == TYPE_DICTIONARY else {}
		again[0] = Coerce.to_str(e.get("status"), "") == "in_progress"
		if Coerce.to_str(e.get("status"), "") != "in_progress" or Coerce.to_float(e.get("started"), 0.0) <= 0.0:
			e["started"] = _now()
		e["status"] = "in_progress"
		e["map"] = map_file
		e.erase("ended")
		started[0] = Coerce.to_float(e["started"], 0.0)
		all[id] = e
		p["encounters"] = all
		p["current"] = id
		return p)
	current = {"campaign_dir": campaign_dir, "id": id, "folder": enc["path"], "started": started[0], "state": state}
	if err == OK:
		CampaignTracker.note(campaign_dir, "encounter", ("Back to %s" if again[0] else "%s begins") % enc.get("title", id), id)
	return err


## What happened since the run began: CampaignSummary.build() on the kept in-memory log of this process's run, else on
## the combat log config.json keeps; + {started, source: "memory" | "file"}.
static func summary(campaign_dir: String, enc: Dictionary) -> Dictionary:
	var since := Coerce.to_float(progress_entry(campaign_dir, str(enc["id"])).get("started"), 0.0)
	var entries: Array = []
	var creatures: Array = []
	var source := "file"
	var state: EncounterState = current.get("state") if is_current(campaign_dir, str(enc["id"])) else null
	if state != null:
		entries = state.log.get_entries()
		for c in state.creatures:
			creatures.append(CampaignSummary.creature_dict(c))
		source = "memory"
	else:
		var r := ConfigManager.read_json(str(enc["path"]).path_join(ConfigManager.CONFIG_FILE))
		var cfg: Dictionary = r["data"] if r["ok"] else {}
		entries = cfg["combat_log"] if typeof(cfg.get("combat_log")) == TYPE_ARRAY else []
		creatures = cfg["creatures"] if typeof(cfg.get("creatures")) == TYPE_ARRAY else []
	var s := CampaignSummary.build(entries, creatures, since)
	s["started"] = since
	s["source"] = source
	return s


## progress.json's entry of the encounter; {} when none.
static func progress_entry(campaign_dir: String, id: String) -> Dictionary:
	var pr := CampaignStore.load_progress(campaign_dir)
	if not pr["ok"]:
		return {}
	var all: Variant = (pr["data"] as Dictionary).get("encounters")
	if typeof(all) != TYPE_DICTIONARY or typeof((all as Dictionary).get(id)) != TYPE_DICTIONARY:
		return {}
	return (all as Dictionary)[id]


static func is_current(campaign_dir: String, id: String) -> bool:
	return not current.is_empty() and current.get("campaign_dir") == campaign_dir and current.get("id") == id


## Records the end in progress.json: {status: cleared | skipped, summary, rounds, defeated (foes only), pcs_downed,
## allies_down, xp}; the run's kept table state is released.
## The encounter that follows [param enc_id] in [param scan_result] (CampaignScanner.scan): the first of its
## encounter.json next that exists, else the one after it in the campaign's order (across chapters); {} at the end.
static func next_of(scan_result: Dictionary, enc_id: String) -> Dictionary:
	var all := CampaignScanner.encounters(scan_result)
	var at := -1
	for i in all.size():
		if str(all[i]["id"]) == enc_id:
			at = i
	if at < 0:
		return {}
	var nx: Variant = (all[at]["data"] as Dictionary).get("next")
	if typeof(nx) == TYPE_ARRAY:
		for id: Variant in nx:
			var e := CampaignScanner.find_encounter(scan_result, str(id))
			if not e.is_empty() and str(e["id"]) != enc_id:
				return e
	return all[at + 1] if at + 1 < all.size() else {}


static func end(campaign_dir: String, enc: Dictionary, result: Dictionary) -> Error:
	var id: String = enc["id"]
	var status := Coerce.to_str(result.get("status"), "cleared")
	var patch := {"status": status if status in ["cleared", "skipped"] else "cleared", "ended": _now()}
	for k in ["summary", "rounds", "defeated", "pcs_downed", "allies_down", "xp"]:
		if result.has(k):
			patch[k] = Coerce.deep_copy(result[k])
	var err := CampaignStore.modify_progress(campaign_dir, func(p: Dictionary) -> Dictionary:
		var all: Dictionary = p["encounters"] if typeof(p.get("encounters")) == TYPE_DICTIONARY else {}
		var e: Dictionary = all[id] if typeof(all.get(id)) == TYPE_DICTIONARY else {}
		for k: String in patch:
			e[k] = Coerce.deep_copy(patch[k])
		all[id] = e
		p["encounters"] = all
		if Coerce.to_str(p.get("current"), "") == id:
			p["current"] = ""
		return p)
	if err == OK and is_current(campaign_dir, id):
		current = {}
	if err == OK:
		var what := Coerce.to_str(result.get("summary"), "")
		CampaignTracker.note(campaign_dir, "encounter", "%s %s%s" % [enc.get("title", id), patch["status"],
			": " + what if what != "" else ""], id)
	return err


## The loot encounter.json says the encounter holds ([{name, qty, coins?}]) while it is not recorded as found yet.
static func loot_waiting(campaign_dir: String, enc: Dictionary) -> Array:
	var planned: Variant = (enc.get("data", {}) as Dictionary).get("loot")
	if typeof(planned) != TYPE_ARRAY or (planned as Array).is_empty():
		return []
	if progress_entry(campaign_dir, str(enc["id"])).has(LOOT_IDS):
		return []
	return (planned as Array).filter(func(x: Variant) -> bool: return typeof(x) == TYPE_DICTIONARY)


## The encounter's loot (loot_waiting()) as loot found here: progress.json "loot" entries nobody has yet, a line in the
## running session; once per encounter (its progress entry keeps their ids). The entries added.
static func record_loot(campaign_dir: String, enc: Dictionary) -> Array:
	var planned := loot_waiting(campaign_dir, enc)
	if planned.is_empty():
		return []
	var id := str(enc["id"])
	var title := str(enc.get("title", id))
	var found := CampaignTracker.stamp(campaign_dir, id, title)
	var entries := []
	var what := PackedStringArray()
	for x: Dictionary in planned:
		var coins := CampaignLoot.clean_coins(x.get("coins"))
		var entry := CampaignLoot.coin_entry(coins, found) if not coins.is_empty() \
			else CampaignLoot.item(Coerce.to_str(x.get("name"), "?"), Coerce.to_int(x.get("qty"), 1), found)
		entries.append(entry)
		what.append(CampaignLoot.describe(entry))
	var ids := entries.map(func(e: Dictionary) -> String: return str(e["id"]))
	var err := CampaignTracker.change(campaign_dir, func(p: Dictionary) -> Dictionary:
		var all: Array = (p["loot"] as Array).duplicate() if typeof(p.get("loot")) == TYPE_ARRAY else []
		all.append_array(entries)
		p["loot"] = all
		var encs: Dictionary = p["encounters"] if typeof(p.get("encounters")) == TYPE_DICTIONARY else {}
		var e: Dictionary = encs[id] if typeof(encs.get(id)) == TYPE_DICTIONARY else {}
		e[LOOT_IDS] = ids
		encs[id] = e
		p["encounters"] = encs
		return p, "Found in %s: %s" % [title, "; ".join(what)], "loot", 0, id)
	return entries if err == OK else []


## The encounter's quests (encounter.json "quests" [{id, ends}]) that progress.json still has open: [{id, title, ends}].
static func open_quests(campaign_dir: String, data: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var refs: Variant = data.get("quests")
	if typeof(refs) != TYPE_ARRAY or (refs as Array).is_empty():
		return out
	var all := CampaignLoot.entries(CampaignTracker.progress(campaign_dir).get("quests"))
	for r: Variant in refs:
		var qid := Coerce.to_str((r as Dictionary).get("id"), "") if typeof(r) == TYPE_DICTIONARY else Coerce.to_str(r, "")
		var i := CampaignLoot.index_of(all, qid)
		if i >= 0 and CampaignJournal.status_of(all[i]) == "open":
			out.append({"id": qid, "title": Coerce.to_str(all[i].get("title"), "?"),
				"ends": typeof(r) == TYPE_DICTIONARY and Coerce.to_bool((r as Dictionary).get("ends"), false)})
	return out


## The quests [param ids] get [param status] (done | failed): progress.json, a line each in the running session.
static func close_quests(campaign_dir: String, ids: PackedStringArray, status: String = "done", encounter_id: String = "") -> Error:
	if ids.is_empty():
		return OK
	var before := CampaignLoot.entries(CampaignTracker.progress(campaign_dir).get("quests"))
	var stamp := CampaignTracker.stamp(campaign_dir, encounter_id)
	var lines := PackedStringArray()
	for q: Dictionary in before:
		if str(q["id"]) in ids and CampaignJournal.status_of(q) != status:
			lines.append(CampaignJournal.quest_line(q, CampaignJournal.with_status(q, status, stamp)))
	return CampaignTracker.change(campaign_dir, func(p: Dictionary) -> Dictionary:
		var all: Array = (p["quests"] as Array).duplicate(true) if typeof(p.get("quests")) == TYPE_ARRAY else []
		for i in all.size():
			if typeof(all[i]) == TYPE_DICTIONARY and Coerce.to_str((all[i] as Dictionary).get("id"), "") in ids:
				all[i] = CampaignJournal.with_status(all[i], status, stamp)
		p["quests"] = all
		return p, "; ".join(lines), "quest", 0, encounter_id)


## The characters of [param party] whose creatures are on the encounter's map (they took part).
static func participants(enc: Dictionary, party: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	var state: EncounterState = current.get("state") if is_current(CampaignScanner.campaign_dir_of(enc["path"]), str(enc["id"])) else null
	var creatures: Array[CreatureState] = []
	if state != null:
		creatures = state.creatures
	else:
		creatures = ConfigManager.load_encounter(str(enc["path"])).creatures
	for c in creatures:
		var cid := CharacterLink.sheet_id(c)
		if cid != "" and party.has(cid) and not out.has(cid):
			out.append(cid)
	return out


## "Goblin 3" -> "Goblin" (the numbering RosterMerge gives several of one row).
static func _base_name(name: String) -> String:
	var parts := name.rsplit(" ", true, 1)
	if parts.size() == 2 and parts[1].is_valid_int():
		return parts[0]
	return name


## The file name when token_path() finds the same file by name, else the path.
static func _portable_token(path: String, enc_dir: String) -> String:
	var file := path.get_file()
	return file if token_path(file, enc_dir) == path.simplify_path() else path


static func _now() -> float:
	return floorf(Time.get_unix_time_from_system() * 1000.0 + 0.5) / 1000.0
