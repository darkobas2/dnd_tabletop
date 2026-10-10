class_name PlayerMaps
extends RefCounted

## Player versions of maps (decision D35): "<map stem>.player.<ext>", what the players' views show instead of the map.

const JPEG_QUALITY := 0.92


## [param src] as the player version of the map [param map_file] of encounter folder [param enc_dir]: upright, at its
## size, re-encoded without its metadata (a phone photo's GPS never reaches the phones) and written atomically; an earlier
## one is backed up and replaced. Registered in campaigns/config.json (the classic app then lists it as a map) and named in
## encounter.json for the encounter's main map. {ok, error, file}.
static func add(enc_dir: String, map_file: String, src: String) -> Dictionary:
	var out := {"ok": false, "error": "", "file": ""}
	var map_path := enc_dir.path_join(map_file)
	var why := CampaignStore.writable_error()
	if why == "":
		why = SessionFile.link_error(map_path)
	if why != "":
		out["error"] = why
		return out
	if not FileAccess.file_exists(map_path):
		out["error"] = "%s is missing" % map_file
		return out
	var ext := src.get_extension().to_lower()
	if not FileAccess.file_exists(src) or not ext in AssetScanner.IMAGE_EXTENSIONS:
		out["error"] = "%s is not a picture (jpg, png, webp)" % src.get_file()
		return out
	var r := CampaignHandouts.load_upright(src)
	if not r["ok"]:
		out["error"] = str(r["error"])
		return out
	var img: Image = r["image"]
	var a := CampaignReadiness.map_size(map_path)
	var b := Vector2(img.get_width(), img.get_height())
	if not PlayerViewMedia.same_proportions(a, b):
		out["error"] = "%s is %d × %d px, the map %d × %d: a player version needs the map's proportions" % [src.get_file(),
			int(b.x), int(b.y), int(a.x), int(a.y)]
		return out
	var enc := CampaignHandouts.encode(img, 0, JPEG_QUALITY)
	var name := "%s.player.%s" % [map_file.get_basename(), enc["ext"]]
	for p in PlayerViewMedia.player_files(map_path):
		if ConfigManager.write_backup(p) != OK:
			out["error"] = ConfigManager.last_error
			return out
		if p.get_file() != name:
			DirAccess.remove_absolute(p)
	if SessionFile.write_bytes(enc_dir.path_join(name), enc["bytes"]) != OK:
		out["error"] = ConfigManager.last_error
		return out
	var entry := ConfigManager.get_map_entry(CampaignStore.root_dir(), map_file)
	var dims := GridGeometry.resolve_dims(map_file, {map_file: entry} if not entry.is_empty() else {}, CampaignReadiness.map_size(map_path))
	if CampaignStore.is_campaign_path(map_path):
		CampaignStore.register_map(name, dims)
	if _is_main(enc_dir, map_file):
		CampaignStore.update_encounter(enc_dir, {"player_map": name})
	out["ok"] = true
	out["file"] = name
	return out


## Players see the map itself again: its player version is backed up and removed.
static func remove(enc_dir: String, map_file: String) -> Error:
	var why := CampaignStore.writable_error()
	if why == "":
		why = SessionFile.link_error(enc_dir.path_join(map_file))
	if why != "":
		ConfigManager.last_error = why
		return ERR_UNAUTHORIZED
	var removed := _set_aside(enc_dir, map_file)
	if _is_main(enc_dir, map_file):
		CampaignStore.update_encounter(enc_dir, {"player_map": ""})
	return OK if removed > 0 else ERR_DOES_NOT_EXIST


## Backs up and removes every "<stem>.player.<ext>" of the map; how many there were.
static func _set_aside(enc_dir: String, map_file: String) -> int:
	var n := 0
	for p in PlayerViewMedia.player_files(enc_dir.path_join(map_file)):
		if ConfigManager.write_backup(p) == OK:
			DirAccess.remove_absolute(p)
			n += 1
	return n


static func _is_main(enc_dir: String, map_file: String) -> bool:
	var r := CampaignStore.load_encounter(enc_dir)
	return r["ok"] and Coerce.to_str((r["data"] as Dictionary).get("map"), "") == map_file
