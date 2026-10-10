class_name StandInMaps
extends RefCounted
## An AI stand-in map into its campaign encounter: "<CODE c.e Title> - <cols>x<rows>.jpg" (unique across campaigns/; the
## WxH keeps V1's file-name grid exact), registered in campaigns/config.json with its grid as scan_data.v2_grid, and
## named in encounter.json: its map when it had none (rights "ai") or when it replaces the map (which stays as a variant),
## else a variant marked as AI-made, plus stand_in (the request that made it).

const JPEG_QUALITY := 0.92
const VARIANT_LABEL := "AI"

static var last_error := ""


## The map file's bytes (any thread).
static func encode(image: Image) -> PackedByteArray:
	return image.save_jpg_to_buffer(JPEG_QUALITY) if image != null and not image.is_empty() else PackedByteArray()


## [param enc]: CampaignScanner.scan_encounter(). [param jpeg]: encode() of the map. [param cal]: its grid (MapCalibration
## keys, image_px = the map's size). [param meta]: prompt, model, size, aspect, layout, cost_usd. [param replace]: it
## becomes the encounter's map and the map it had a variant (a library link stays a link: nothing is written through
## it). {ok, error, file, path, main, replaced (the earlier map's file)}.
static func save(enc: Dictionary, jpeg: PackedByteArray, cal: Dictionary, meta: Dictionary, code: String,
		replace: bool = false) -> Dictionary:
	var out := {"ok": false, "error": "", "file": "", "path": "", "main": false, "replaced": ""}
	var why := CampaignStore.writable_error()
	if why != "":
		out["error"] = why
		return out
	if jpeg.is_empty() or cal.is_empty():
		out["error"] = "No map to save"
		return out
	var enc_dir := str(enc["path"])
	var data: Dictionary = enc.get("data", {})
	var maps: PackedStringArray = enc.get("maps", PackedStringArray())
	var main := Coerce.to_str(data.get("map"), "")
	var has_main := (main != "" and FileAccess.file_exists(enc_dir.path_join(main))) or not maps.is_empty()
	var replacing := replace and has_main
	var cols := int(cal["cols"])
	var rows := int(cal["rows"])
	var base := CampaignImport.base_name(code, str(enc.get("chapter", "")), enc_dir.get_file(), str(enc.get("title", "")))
	if has_main and not replacing:
		base += " (%s)" % VARIANT_LABEL
	var name := CampaignStore.unique_map_name("%s - %dx%d.jpg" % [base, cols, rows])
	var path := enc_dir.path_join(name)
	var err := _write_atomic(path, jpeg)
	if err != OK:
		out["error"] = last_error
		return out
	err = CampaignStore.register_map(name, Vector2i(cols, rows), cal)
	if err != OK:
		DirAccess.remove_absolute(path)
		out["error"] = CampaignStore.last_error if CampaignStore.last_error != "" else error_string(err)
		return out
	var source := {"kind": "ai", "model": str(meta.get("model", "")), "size": str(meta.get("size", "")),
		"created": CampaignStore.now_iso()}
	var stand_in := {"file": name, "prompt": str(meta.get("prompt", "")), "model": source["model"], "size": source["size"],
		"aspect": str(meta.get("aspect", "")), "cols": cols, "rows": rows, "layout": str(meta.get("layout", "")),
		"cost_usd": snappedf(float(meta.get("cost_usd", 0.0)), 0.0001), "created": source["created"]}
	err = CampaignStore.modify_encounter(enc_dir, func(e: Dictionary) -> Dictionary:
		var variants: Array = (e["variants"] as Array).duplicate() if typeof(e.get("variants")) == TYPE_ARRAY else []
		var before := Coerce.to_str(e.get("map"), "")
		if replacing:
			if before != "":
				var old := {"file": before, "label": _earlier_label(e)}
				if typeof(e.get("map_source")) == TYPE_DICTIONARY:
					old["source"] = e["map_source"]
				variants.insert(0, old)
				e["variants"] = variants
			e["map"] = name
			e["map_source"] = source
			e.erase("player_map") # the earlier map's player version stays with it
		elif has_main:
			variants.append({"file": name, "label": VARIANT_LABEL, "source": source})
			e["variants"] = variants
		else:
			e["map"] = name
			e["map_source"] = source
			if Coerce.to_str(e.get("rights"), CampaignStore.PRIVATE_RIGHTS) == CampaignStore.PRIVATE_RIGHTS:
				e["rights"] = "ai" # the default of an encounter without maps; a stated "own" or "cc-by" stays
		e["stand_in"] = stand_in
		return e)
	if err != OK:
		out["error"] = "%s is in the folder and registered, but encounter.json was not updated: %s" % [name, CampaignStore.last_error]
		out["file"] = name
		out["path"] = path
		return out
	out["ok"] = true
	out["file"] = name
	out["path"] = path
	out["main"] = replacing or not has_main
	out["replaced"] = main if replacing else ""
	return out


## The variant label of the map an AI map replaces.
static func _earlier_label(e: Dictionary) -> String:
	var src: Variant = e.get("map_source")
	var kind := Coerce.to_str((src as Dictionary).get("kind"), "") if typeof(src) == TYPE_DICTIONARY else ""
	return "Library map" if kind == "library" else "Earlier map"


static func _write_atomic(path: String, bytes: PackedByteArray) -> Error:
	if bytes.is_empty():
		last_error = "The map could not be encoded"
		return ERR_INVALID_DATA
	if FileAccess.file_exists(path):
		last_error = "%s exists already" % path.get_file()
		return ERR_ALREADY_EXISTS
	var err := SafeFiles.write_bytes(path, bytes)
	if err != OK:
		last_error = SafeFiles.last_error
	return err
