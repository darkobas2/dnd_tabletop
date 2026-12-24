class_name CampaignScanner
extends RefCounted

## Reads campaigns/: the campaigns, their chapters and encounters (the manifest's order, then other folders), maps, status.


## Every campaign folder of campaigns/ (with or without campaign.json), by title: [{dir, folder, title, code, error}].
static func campaigns() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var root := CampaignStore.root_dir()
	if not CampaignStore.is_enabled() or not DirAccess.dir_exists_absolute(root):
		return out
	for d in SafeFiles.subfolders(root):
		if d.begins_with("_"):
			continue
		var dir := root.path_join(d)
		var r := CampaignStore.load_campaign(dir)
		var data: Dictionary = r["data"]
		var title := Coerce.to_str(data.get("title"), "").strip_edges()
		out.append({"dir": dir, "folder": d, "title": title if title != "" else d,
			"code": Coerce.to_str(data.get("code"), ""), "error": str(r["error"])})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	return out


## {dir, folder, title, code, ruleset, advancement, party, data, managed (campaign.json exists), read_only, error,
## progress, chapters: [{folder, path, title, listed, encounters: [scan_encounter()]}]}.
static func scan(dir: String) -> Dictionary:
	var r := CampaignStore.load_campaign(dir)
	var m: Dictionary = r["data"] if r["ok"] else CampaignStore.new_manifest({"title": dir.get_file()})
	var pr := CampaignStore.load_progress(dir)
	var progress: Dictionary = pr["data"] if pr["ok"] else CampaignStore.new_progress()
	var title := Coerce.to_str(m.get("title"), "").strip_edges()
	var party := PackedStringArray()
	for id: Variant in (m["party"] if typeof(m.get("party")) == TYPE_ARRAY else []):
		if typeof(id) == TYPE_STRING and not party.has(id):
			party.append(id)
	var out := {"dir": dir, "folder": dir.get_file(), "title": title if title != "" else dir.get_file(),
		"code": Coerce.to_str(m.get("code"), ""), "ruleset": Coerce.to_str(m.get("ruleset"), RulesDB.DEFAULT_RULESET),
		"advancement": Coerce.to_str(m.get("advancement"), "milestone"), "party": party, "data": m,
		"managed": r["exists"] and r["ok"], "read_only": r["read_only"], "error": str(r["error"]),
		"progress_error": str(pr["error"]), "progress": progress, "chapters": []}
	var listed := {}
	for c: Variant in (m["chapters"] if typeof(m.get("chapters")) == TYPE_ARRAY else []):
		if typeof(c) == TYPE_DICTIONARY:
			listed[Coerce.to_str((c as Dictionary).get("folder"), "")] = c
	var folders := _ordered(_subfolders(dir, true), listed.keys())
	for f in folders:
		var entry: Dictionary = listed.get(f, {})
		var ch_title := Coerce.to_str(entry.get("title"), "").strip_edges()
		var ch := {"folder": f, "path": dir.path_join(f), "title": ch_title if ch_title != "" else CampaignStore.folder_title(f),
			"listed": not entry.is_empty(), "encounters": []}
		var enc_list: Array = entry["encounters"] if typeof(entry.get("encounters")) == TYPE_ARRAY else []
		for ef in _ordered(_subfolders(dir.path_join(f), false), enc_list):
			(ch["encounters"] as Array).append(scan_encounter(dir, f, ef, progress))
		(out["chapters"] as Array).append(ch)
	return out


## {id, folder, chapter, path, title, data, managed, read_only, error, maps (main first), map_file, map_path,
## player_map (path or ""), status}.
static func scan_encounter(dir: String, chapter_folder: String, folder: String, progress: Dictionary) -> Dictionary:
	var path := dir.path_join(chapter_folder).path_join(folder)
	var r := CampaignStore.load_encounter(path)
	var data: Dictionary = r["data"] if r["ok"] else CampaignStore.new_encounter({"title": CampaignStore.folder_title(folder)})
	var maps := map_files(path)
	var main := Coerce.to_str(data.get("map"), "")
	if not maps.has(main):
		main = maps[0] if not maps.is_empty() else ""
	elif maps[0] != main:
		maps.remove_at(maps.find(main))
		maps.insert(0, main)
	var player := Coerce.to_str(data.get("player_map"), "")
	if player == "" and main != "":
		var found := PlayerViewMedia.player_files(path.path_join(main))
		player = found[0].get_file() if not found.is_empty() else ""
	var id := CampaignStore.encounter_id(chapter_folder, folder)
	var title := Coerce.to_str(data.get("title"), "").strip_edges()
	return {"id": id, "folder": folder, "chapter": chapter_folder, "path": path,
		"title": title if title != "" else CampaignStore.folder_title(folder), "data": data,
		"managed": r["exists"] and r["ok"], "read_only": r["read_only"], "error": str(r["error"]), "maps": maps,
		"map_file": main, "map_path": path.path_join(main) if main != "" else "",
		"player_map": path.path_join(player) if player != "" and FileAccess.file_exists(path.path_join(player)) else "",
		"status": CampaignStore.status_of(progress, id)}


## Map files of an encounter folder: images and videos, not posters, not "<stem>.player.<ext>" player versions.
static func map_files(enc_dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not DirAccess.dir_exists_absolute(enc_dir):
		return out
	var files := Array(DirAccess.get_files_at(enc_dir)).filter(func(f: String) -> bool:
		return not f.begins_with(".") and AssetScanner.is_map_file(f) and not is_player_version(f))
	files.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	var video_stems := {}
	for f: String in files:
		if AssetScanner.is_video_path(f):
			video_stems[f.get_basename()] = true
	for f: String in files:
		if not AssetScanner.is_video_path(f) and video_stems.has(f.get_basename()):
			continue # a video's sibling poster (V1 rule)
		out.append(f)
	return out


static func is_player_version(file: String) -> bool:
	return file.get_basename().to_lower().ends_with(".player")


## The encounter of [param scan_result] with this id; {} when none.
static func find_encounter(scan_result: Dictionary, id: String) -> Dictionary:
	for ch: Dictionary in scan_result.get("chapters", []):
		for e: Dictionary in ch["encounters"]:
			if e["id"] == id:
				return e
	return {}


## Every encounter of the scan, in order.
static func encounters(scan_result: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for ch: Dictionary in scan_result.get("chapters", []):
		for e: Dictionary in ch["encounters"]:
			out.append(e)
	return out


## The encounters on battle maps, in play order (scenes left out).
static func map_encounters(scan_result: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in encounters(scan_result):
		if not CampaignStore.is_scene(e["data"]):
			out.append(e)
	return out


## The campaign folder that holds [param path] ("" outside campaigns/).
static func campaign_dir_of(path: String) -> String:
	if not CampaignStore.is_campaign_path(path):
		return ""
	var rel := ConfigManager.absolute_path(path).substr(CampaignStore.root_dir().length() + 1)
	return CampaignStore.root_dir().path_join(rel.get_slice("/", 0))


## {dir, id} of the encounter whose folder holds the map at [param map_path]; {} for any other map.
static func encounter_of(map_path: String) -> Dictionary:
	var dir := campaign_dir_of(map_path) if map_path != "" else ""
	if dir == "":
		return {}
	var rel := ConfigManager.absolute_path(map_path).get_base_dir().substr(dir.length() + 1)
	return {"dir": dir, "id": rel} if rel.count("/") == 1 else {}


static func _subfolders(dir: String, chapters: bool) -> PackedStringArray:
	var out := PackedStringArray()
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for d in SafeFiles.subfolders(dir):
		if d.begins_with("_") or (chapters and d == CampaignStore.SESSIONS_FOLDER):
			continue
		out.append(d)
	return out


## [param listed] names that exist (in their order), then the others in natural order.
static func _ordered(on_disk: PackedStringArray, listed: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for f: Variant in listed:
		if typeof(f) == TYPE_STRING and on_disk.has(f) and not out.has(f):
			out.append(f)
	var rest := Array(on_disk).filter(func(f: String) -> bool: return not out.has(f))
	rest.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	out.append_array(PackedStringArray(rest))
	return out
