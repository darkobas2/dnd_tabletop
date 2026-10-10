class_name CampaignImport
extends RefCounted

## A folder of map images (a map pack, photos or scans of the DM's books) sorted into chapters, encounters and variants
## by folder and file names, then copied under unique names into a campaign.

const IMAGE_EXTENSIONS: PackedStringArray = ["jpg", "jpeg", "png", "webp"]
## Smaller images are icons or thumbnails, not maps.
const MIN_SIDE := 256
## Larger images are slow to load at the table (GPU textures stop at 16384 px).
const LARGE_SIDE := 8192
const MAX_FILES := 500
const MAX_DEPTH := 3
const ROLE_MAIN := "main"
const ROLE_GRIDDED := "gridded"
const ROLE_PLAYER := "player"
const ROLE_VARIANT := "variant"
## What the images are: encounter.json rights and map_source.kind.
const KINDS := {
	"map-pack": {"label": "A map pack I bought", "rights": "third-party-private"},
	"scan": {"label": "Photos or scans of my own books", "rights": "third-party-private"},
	"own": {"label": "Maps I made or may share", "rights": "own"},
}

const _GRIDLESS := "gridless|ungridded|no ?grid|without (?:a )?grid|grid off"
const _GRIDDED := "gridded|with (?:a )?grid|grid on|grid"
const _PLAYER := "players?['’]?(?: version| map| copy)?|no labels|unlabell?ed|unkeyed"
const _DM := "(?:dm|gm|dungeon master['’]?s?|game master['’]?s?)(?: version| map| copy)?|keyed|labell?ed|with labels"
const _LABEL_WORDS := "day|night|dusk|dawn|morning|evening|winter|summer|autumn|spring|rain|snow|storm|fog|foggy|dark|lit|flooded|burning|ruined|alt|alternate|variant|v\\d+"
## Folders of variants may add these: "Gridded Maps", "JPG".
const _FILLER := "maps?|images?|jpe?gs?|pngs?|webp|files|versions?"
const _SEPS := " -–—,&/+"

static var _rx: Dictionary = {}


## {title, chapter, number, code, dims, grid ("gridded" | "gridless" | ""), audience ("player" | "dm" | ""), label}.
## -1 for a number the name does not give. A variant word counts in brackets, as a dash-separated part, or (grid and
## audience words) at the end; a bare label word at the end stays in the title unless scan_folder finds its siblings.
static func parse_name(file_name: String) -> Dictionary:
	var out := _parse(file_name.get_basename())
	out["dims"] = GridGeometry.filename_dims(file_name)
	if str(out["title"]) == "":
		out["title"] = out["clean"] if str(out["clean"]) != "" else file_name.get_basename()
	out.erase("clean")
	return out


## parse_name() of a name without extension; "title" is "" when the name gives none, "clean" the name without its
## variant words.
static func _parse(text: String) -> Dictionary:
	var out := {"title": "", "clean": "", "chapter": -1, "number": -1, "code": "", "dims": GridGeometry.filename_dims(text),
		"grid": "", "audience": "", "label": ""}
	var s := text.replace("_", " ").replace("+", " ")
	var dm := _re("(\\d+)\\s*x\\s*(\\d+)").search(s)
	if dm != null and out["dims"] != Vector2i.ZERO:
		s = s.substr(0, dm.get_start()) + " " + s.substr(dm.get_end())
	s = _take_brackets(s, out)
	s = _take_dash_parts(s, out)
	s = _take_trailing(s, out)
	s = _re("[\\(\\[\\{]\\s*[\\)\\]\\}]").sub(s, " ", true) # brackets left empty
	s = " ".join(s.split(" ", false))
	out["clean"] = _strip_seps(s)
	var code := _re("^([A-Z]{2,6})\\s+(?=\\d{1,3}\\b)").search(s)
	if code != null:
		out["code"] = code.get_string(1)
		s = s.substr(code.get_end())
	var ch := _re("(?i)^(chapter|ch|part|act)\\.?\\s*(\\d{1,3})\\b").search(s)
	if ch != null:
		out["chapter"] = ch.get_string(2).to_int()
		s = s.substr(ch.get_end())
		s = _strip_seps(s)
	var two := _re("(?i)^(?:map|encounter|area|scene)?\\s*(\\d{1,3})\\s*[.\\-]\\s*(\\d{1,3})[a-z]?\\b").search(s)
	if two != null:
		if int(out["chapter"]) < 0:
			out["chapter"] = two.get_string(1).to_int()
			out["number"] = two.get_string(2).to_int()
		else:
			out["number"] = two.get_string(1).to_int()
		s = s.substr(two.get_end())
	else:
		var one := _re("(?i)^(?:map|encounter|area|scene|e)?\\s*(\\d{1,3})[a-z]?\\b").search(s)
		if one != null:
			out["number"] = one.get_string(1).to_int()
			s = s.substr(one.get_end())
	out["title"] = _strip_seps(s)
	return out


## Bracketed groups made only of variant words: "(Gridded)", "[Player Version]", "(Night)".
static func _take_brackets(s: String, out: Dictionary) -> String:
	var found := _re("[\\(\\[\\{]([^\\(\\)\\[\\]\\{\\}]*)[\\)\\]\\}]").search_all(s)
	for i in range(found.size() - 1, -1, -1):
		var m: RegExMatch = found[i]
		var words := {}
		if _is_blank(_strip_variants(m.get_string(1), words, true)) and not words.is_empty():
			_merge(out, words)
			s = s.substr(0, m.get_start()) + " " + s.substr(m.get_end())
	return s


## Dash-separated parts made only of variant words, at the end or the start: "X - Night - Gridded", "Gridded - X".
static func _take_dash_parts(s: String, out: Dictionary) -> String:
	var parts := Array(_re("\\s+[-–—]+\\s+|\\s*[–—]\\s*").sub(s, "\u0001", true).split("\u0001"))
	var count := parts.size()
	for from_end: bool in [true, false]:
		while parts.size() > 1:
			var words := {}
			if not _is_blank(_strip_variants(str(parts[-1] if from_end else parts[0]), words, true)) or words.is_empty():
				break
			_merge(out, words)
			if from_end:
				parts.pop_back()
			else:
				parts.pop_front()
	return " - ".join(parts) if parts.size() < count else s


## Grid and audience words at the end ("WWR 02 The Fallen Oak Gridless", "Puffcap Hollow DM"). A bare label word
## there stays in the title ("Silent Night") without hiding a grid or audience word before it.
static func _take_trailing(s: String, out: Dictionary) -> String:
	var held := PackedStringArray()
	while true:
		s = _trim_end(_strip_variants(s, out, false))
		var m := _tail(s, _LABEL_WORDS)
		if m == null:
			break
		held.insert(0, m.get_string(1))
		s = s.substr(0, m.get_start())
	return (s + " " + " ".join(held)).strip_edges()


## Takes variant words off the end of [param text] into [param words] ({grid, audience, label}; a key already set
## keeps its value); [param labels]: label words count too, [param fillers]: "Maps", "Version" … are dropped. The rest.
static func _strip_variants(text: String, words: Dictionary, labels: bool, fillers: bool = false) -> String:
	var s := _trim_end(text)
	while s != "":
		var m := _tail(s, _GRIDLESS)
		if m != null:
			_set_once(words, "grid", "gridless")
		else:
			m = _tail(s, _GRIDDED)
			if m != null:
				_set_once(words, "grid", "gridded")
			else:
				m = _tail(s, _PLAYER)
				if m != null:
					_set_once(words, "audience", "player")
				else:
					m = _tail(s, _DM)
					if m != null:
						_set_once(words, "audience", "dm")
					elif labels:
						m = _tail(s, _LABEL_WORDS)
						if m != null:
							var l := m.get_string(1).to_lower()
							words["label"] = l + (" " + str(words["label"]) if str(words.get("label", "")) != "" else "")
		if m == null and fillers:
			m = _tail(s, _FILLER)
		if m == null:
			break
		s = _trim_end(s.substr(0, m.get_start()))
	return s


## The last word(s) of [param s] when they are one of [param alternatives] (case-insensitive).
static func _tail(s: String, alternatives: String) -> RegExMatch:
	return _re("(?i)(?:^|(?<=[\\s\\-–—,&/+(\\[{]))(" + alternatives + ")\\s*$").search(s)


static func _trim_end(s: String) -> String:
	var out := s
	while out != "" and _SEPS.contains(out[out.length() - 1]):
		out = out.left(out.length() - 1)
	return out


static func _is_blank(s: String) -> bool:
	return _strip_seps(s) == ""


static func _set_once(d: Dictionary, key: String, value: String) -> void:
	if str(d.get(key, "")) == "":
		d[key] = value


static func _merge(into: Dictionary, words: Dictionary) -> void:
	for k: String in ["grid", "audience", "label"]:
		if str(words.get(k, "")) != "":
			_set_once(into, k, str(words[k]))


## Images under [param src_dir] (subfolders up to MAX_DEPTH deep: the first named one names the chapter; a folder named
## by variant words only, "Gridded" or "Night", sets that variant for the files below it) grouped into encounters.
## {chapters: [{key, number, title, groups}], groups: [...], skipped: [{file, why}], error}. A group:
## {key, chapter_key, chapter_number, chapter_title, number, title, code, dims, main, gridded, player, variants:
## [{path, label}], files: [path], px (main's size), large}.
static func scan_folder(src_dir: String) -> Dictionary:
	var out := {"chapters": [], "groups": [], "skipped": [], "error": ""}
	var dir := ConfigManager.absolute_path(src_dir)
	if not DirAccess.dir_exists_absolute(dir):
		out["error"] = "%s is not a folder" % dir
		return out
	if CampaignStore.is_campaign_path(dir.path_join("x")):
		out["error"] = "Pick a folder outside campaigns/"
		return out
	var files: Array = []
	_collect(dir, "", files, 0, {"grid": "", "audience": "", "label": "", "names": []})
	if files.size() > MAX_FILES:
		out["error"] = "%d images: import at most %d at once (pick a chapter's folder)" % [files.size(), MAX_FILES]
		return out
	var parsed: Array = []
	var titles := {} # chapter key -> {title (lower): true}
	var stems := {} # chapter key -> {stem (lower): {label: true}} of titles ending with a bare label word
	var label_rx := _re("(?i)^(.*\\S)\\s+(" + _LABEL_WORDS + ")$")
	for f: Dictionary in files:
		var path: String = f["path"]
		var px := ImageHeader.read_size(path)
		if px == Vector2i.ZERO:
			(out["skipped"] as Array).append({"file": f["rel"], "why": "not a readable image"})
			continue
		if mini(px.x, px.y) < MIN_SIDE:
			(out["skipped"] as Array).append({"file": f["rel"], "why": "too small for a map (%d × %d px)" % [px.x, px.y]})
			continue
		var p := _file_info(path.get_file(), f["ctx"])
		var folder_chapter: Dictionary = p["folder_chapter"]
		var ch_number: int = folder_chapter.get("number", p["chapter"])
		var ch_title := str(folder_chapter.get("title", ""))
		if folder_chapter.is_empty() and int(p["chapter"]) >= 0:
			ch_title = "Chapter %d" % int(p["chapter"])
		var ch_key := ch_title.to_lower() if ch_title != "" else ("#%d" % ch_number if ch_number >= 0 else "")
		parsed.append({"path": path, "px": px, "p": p, "ch_key": ch_key, "ch_number": ch_number, "ch_title": ch_title})
		if not titles.has(ch_key):
			titles[ch_key] = {}
			stems[ch_key] = {}
		(titles[ch_key] as Dictionary)[str(p["title"]).to_lower()] = true
		var lm := label_rx.search(str(p["title"])) if str(p["label"]) == "" else null
		if lm != null:
			var by_stem: Dictionary = stems[ch_key]
			var stem := lm.get_string(1).to_lower()
			if not by_stem.has(stem):
				by_stem[stem] = {}
			(by_stem[stem] as Dictionary)[lm.get_string(2).to_lower()] = true
	var groups := {} # key -> group
	var order: Array = []
	for e: Dictionary in parsed:
		var p: Dictionary = e["p"]
		# "Tavern Night" is a variant next to "Tavern" or "Tavern Day"; "Silent Night" alone stays a title.
		var m := label_rx.search(str(p["title"])) if str(p["label"]) == "" else null
		if m != null:
			var stem := m.get_string(1).to_lower()
			if (titles[e["ch_key"]] as Dictionary).has(stem) or ((stems[e["ch_key"]] as Dictionary).get(stem, {}) as Dictionary).size() > 1:
				p["title"] = m.get_string(1)
				p["label"] = m.get_string(2).to_lower()
		var key := "%s|%s" % [e["ch_key"], str(p["title"]).to_lower()]
		if not groups.has(key):
			groups[key] = {"key": key, "chapter_key": e["ch_key"], "chapter_number": e["ch_number"],
				"chapter_title": e["ch_title"], "number": p["number"], "title": p["title"], "code": p["code"],
				"dims": Vector2i.ZERO, "candidates": []}
			order.append(key)
		var g: Dictionary = groups[key]
		if int(g["number"]) < 0 and int(p["number"]) >= 0:
			g["number"] = p["number"]
		if g["dims"] == Vector2i.ZERO and p["dims"] != Vector2i.ZERO:
			g["dims"] = p["dims"]
		(g["candidates"] as Array).append({"path": e["path"], "px": e["px"], "grid": p["grid"], "audience": p["audience"],
			"label": p["label"]})
	for key: String in order:
		var g: Dictionary = groups[key]
		_pick_roles(g)
		(out["groups"] as Array).append(g)
	(out["groups"] as Array).sort_custom(_group_less)
	var chapters := {}
	for g: Dictionary in out["groups"]:
		var ck: String = g["chapter_key"]
		if not chapters.has(ck):
			chapters[ck] = {"key": ck, "number": g["chapter_number"], "title": g["chapter_title"], "groups": []}
			(out["chapters"] as Array).append(chapters[ck])
		(chapters[ck]["groups"] as Array).append(g)
	return out


## The image a grid detection should read for [param g] and the size to scale its result to: the gridded variant
## when it has the main map's proportions, else the main map. {image, px}.
static func detection_source(g: Dictionary) -> Dictionary:
	var main_px := Vector2(g["px"])
	var gridded := str(g.get("gridded", ""))
	if gridded != "":
		var gpx := Vector2(ImageHeader.read_size(gridded))
		if gpx.x > 0.0 and main_px.x > 0.0 and absf(gpx.y / gpx.x - main_px.y / main_px.x) < 0.01:
			return {"image": gridded, "px": main_px}
	return {"image": str(g["main"]), "px": main_px}


## The detector's hint for a group: the file names' "WxH", and the DM's cols × rows when entered.
static func hint_for(g: Dictionary, override := Vector2i.ZERO) -> Dictionary:
	var dims: Vector2i = g.get("dims", Vector2i.ZERO)
	var h := {"file_name": "%dx%d" % [dims.x, dims.y] if dims != Vector2i.ZERO else str(g["main"]).get_file()}
	if override.x > 0 and override.y > 0:
		h["override_cols"] = override.x
		h["override_rows"] = override.y
	return h


## Copies the groups into [param campaign_dir]. Each group carries chapter_folder (an existing chapter) or chapter_title
## (a new one, made once per title), title, and optionally cal (its main map's calibration). [param options]: kind
## (a KINDS key), code. {ok, error, encounters: [paths], maps (files copied), chapters_added}.
static func run(campaign_dir: String, groups: Array, options: Dictionary = {}) -> Dictionary:
	var out := {"ok": false, "error": "", "encounters": [], "maps": 0, "chapters_added": 0}
	var why := CampaignStore.writable_error()
	if why != "":
		out["error"] = why
		return out
	var kind := str(options.get("kind", "map-pack"))
	var rights: String = (KINDS.get(kind, KINDS["map-pack"]) as Dictionary)["rights"]
	var code := CampaignStore.safe_name(str(options.get("code", "")))
	var new_chapters := existing_chapters(campaign_dir) # title (lower) -> folder
	var taken := CampaignStore.map_names_in_use()
	for g: Dictionary in groups:
		var chapter := str(g.get("chapter_folder", ""))
		if chapter == "":
			var t := str(g.get("chapter_title", "")).strip_edges()
			if t == "":
				t = "Chapter 1"
			if not new_chapters.has(t.to_lower()):
				var made := CampaignStore.add_chapter(campaign_dir, t, int(g.get("chapter_number", -1)))
				if made == "":
					out["error"] = CampaignStore.last_error
					return out
				new_chapters[t.to_lower()] = made
				out["chapters_added"] = int(out["chapters_added"]) + 1
			chapter = new_chapters[t.to_lower()]
		var title := str(g.get("title", "")).strip_edges()
		var enc_dir := CampaignStore.add_encounter(campaign_dir, chapter, title,
			{"rights": rights, "map_source": {"kind": kind, "file": str(g["main"]).get_file()}}, int(g.get("number", -1)))
		if enc_dir == "":
			out["error"] = CampaignStore.last_error
			return out
		var copied := _copy_group(g, enc_dir, chapter, code, taken)
		if copied.has("error"):
			out["error"] = copied["error"]
			return out
		var err := CampaignStore.update_encounter(enc_dir, {"map": copied["main"], "player_map": copied["player"],
			"variants": copied["variants"]})
		if err != OK:
			out["error"] = CampaignStore.last_error
			return out
		err = _register(g, enc_dir, copied)
		if err != OK:
			out["error"] = CampaignStore.last_error
			return out
		(out["encounters"] as Array).append(enc_dir)
		out["maps"] = int(out["maps"]) + int(copied["count"])
	out["ok"] = true
	return out


## One map image into an encounter folder: the encounter's map when it has none, else a variant. [param library_entry]:
## the map_library maps{} entry of a stand-in (its grid comes along); [param source] noted in map_source.
## {ok, error, file}.
static func add_map(enc: Dictionary, src: String, code: String, label: String = "",
		library_entry: Dictionary = {}, source: Dictionary = {}) -> Dictionary:
	var out := {"ok": false, "error": "", "file": ""}
	var why := CampaignStore.writable_error()
	if why != "":
		out["error"] = why
		return out
	if not FileAccess.file_exists(src) or not src.get_extension().to_lower() in IMAGE_EXTENSIONS + AssetScanner.VIDEO_EXTENSIONS:
		out["error"] = "%s is not a map image" % src.get_file()
		return out
	var enc_dir := str(enc["path"])
	var data: Dictionary = enc.get("data", {})
	var main := Coerce.to_str(data.get("map"), "")
	var has_main := main != "" and FileAccess.file_exists(enc_dir.path_join(main))
	var base := base_name(code, str(enc["chapter"]), enc_dir.get_file(), str(enc.get("title", "")))
	if has_main or not (enc.get("maps", PackedStringArray()) as PackedStringArray).is_empty():
		base += " (%s)" % (CampaignStore.safe_name(label) if label != "" else "variant")
	var name := _unique(base + "." + src.get_extension().to_lower(), CampaignStore.map_names_in_use())
	if _copy(src, enc_dir.path_join(name)) != OK:
		out["error"] = "Cannot copy %s into %s" % [src, enc_dir]
		return out
	var poster := MediaFiles.find_poster_sidecar(src) if AssetScanner.is_video_path(src) else ""
	if poster != "":
		_copy(poster, enc_dir.path_join(AssetScanner.poster_path_for(name)))
	var err: Error
	if not library_entry.is_empty() and library_entry.has("w") and library_entry.has("h"):
		var v1_keys := {} # V1's launcher rewrites campaigns/config.json: the library's other keys stay behind
		for k: String in ["w", "h", "scale", "scan_data"]:
			if library_entry.has(k):
				v1_keys[k] = library_entry[k]
		err = ConfigManager.set_map_entry(CampaignStore.root_dir(), name, v1_keys, {"scale": 1.0, "scan_data": {}})
	else:
		err = CampaignStore.register_map(name, GridGeometry.resolve_dims(src.get_file(), {}, Vector2(ImageHeader.read_size(src))))
	if err != OK:
		out["error"] = ConfigManager.last_error if ConfigManager.last_error != "" else CampaignStore.last_error
		return out
	var patch := {}
	if not has_main and (enc.get("maps", PackedStringArray()) as PackedStringArray).is_empty():
		patch["map"] = name
		patch["map_source"] = source
	else:
		var variants: Array = (data["variants"] as Array).duplicate() if typeof(data.get("variants")) == TYPE_ARRAY else []
		variants.append({"file": name, "label": label})
		patch["variants"] = variants
	if CampaignStore.update_encounter(enc_dir, patch) != OK:
		out["error"] = CampaignStore.last_error
		return out
	out["ok"] = true
	out["file"] = name
	return out


## The campaign's chapters by title (lower case) -> folder: an imported chapter of the same title joins it.
static func existing_chapters(campaign_dir: String) -> Dictionary:
	var out := {}
	for ch: Dictionary in CampaignScanner.scan(campaign_dir)["chapters"]:
		out[str(ch["title"]).to_lower()] = ch["folder"]
	return out


## "WWR 1.2 The Fallen Oak" (code, chapter.encounter numbers of the folders, title).
static func base_name(code: String, chapter_folder: String, enc_folder: String, title: String) -> String:
	var parts := PackedStringArray()
	if code != "":
		parts.append(code)
	var cn := CampaignStore.folder_number(chapter_folder)
	var en := CampaignStore.folder_number(enc_folder)
	if cn >= 0 and en >= 0:
		parts.append("%d.%d" % [cn, en])
	var t := CampaignStore.safe_name(title)
	if t != "":
		parts.append(t)
	return " ".join(parts) if not parts.is_empty() else "Map"


static func _copy_group(g: Dictionary, enc_dir: String, chapter: String, code: String, taken: Dictionary) -> Dictionary:
	var base := base_name(code, chapter, enc_dir.get_file(), str(g.get("title", "")))
	var dims: Vector2i = g.get("dims", Vector2i.ZERO)
	var suffix := " - %dx%d" % [dims.x, dims.y] if dims != Vector2i.ZERO else "" # keeps V1's file-name grid rule working
	var out := {"main": "", "player": "", "variants": [], "count": 0, "files": {}}
	var main_src := str(g["main"])
	var main := _unique(base + suffix + "." + main_src.get_extension().to_lower(), taken)
	taken[main.to_lower()] = true
	if _copy(main_src, enc_dir.path_join(main)) != OK:
		return {"error": "Cannot copy %s into %s" % [main_src, enc_dir]}
	out["main"] = main
	out["count"] = 1
	(out["files"] as Dictionary)[main] = main_src
	var player_src := str(g.get("player", ""))
	if player_src != "":
		var player := "%s.player.%s" % [main.get_basename(), player_src.get_extension().to_lower()]
		if _copy(player_src, enc_dir.path_join(player)) == OK:
			out["player"] = player
			out["count"] = int(out["count"]) + 1
			(out["files"] as Dictionary)[player] = player_src # registered too: V1 then lists it as a map, not a token
	for v: Dictionary in g.get("variants", []):
		var src := str(v["path"])
		var label := CampaignStore.safe_name(str(v["label"]))
		var name := _unique("%s (%s)%s.%s" % [base, label if label != "" else "variant", suffix,
			src.get_extension().to_lower()], taken)
		taken[name.to_lower()] = true
		if _copy(src, enc_dir.path_join(name)) != OK:
			continue
		(out["variants"] as Array).append({"file": name, "label": label})
		(out["files"] as Dictionary)[name] = src
		out["count"] = int(out["count"]) + 1
	return out


## maps{} entries: the main map with its calibration (when the group has one), variants of the same size with the same
## grid, others with the file name's grid or 20 columns.
static func _register(g: Dictionary, enc_dir: String, copied: Dictionary) -> Error:
	var cal: Dictionary = g.get("cal", {})
	var main_px := Vector2(ImageHeader.read_size(enc_dir.path_join(copied["main"])))
	for file: String in copied["files"]:
		var px := Vector2(ImageHeader.read_size(enc_dir.path_join(file)))
		var this_cal := {}
		if not cal.is_empty() and main_px.x > 0.0 and px.x > 0.0 and absf(px.y / px.x - main_px.y / main_px.x) < 0.01:
			this_cal = MapCalibration.from_saved({"w": cal["cols"], "h": cal["rows"],
				"scan_data": {MapCalibration.KEY: MapCalibration.to_saved(cal)}}, px)
		var err := CampaignStore.register_map(file, GridGeometry.resolve_dims(file, {}, px), this_cal)
		if err != OK:
			return err
	return OK


## [param wanted], else "<stem> (2).<ext>", …, not in [param used] (lower-case names).
static func _unique(wanted: String, used: Dictionary) -> String:
	var name := wanted
	var n := 2
	while used.has(name.to_lower()):
		name = "%s (%d).%s" % [wanted.get_basename(), n, wanted.get_extension()]
		n += 1
	return name


## Never over a file there; a dangling link there is replaced, not written through.
static func _copy(src: String, dst: String) -> Error:
	if FileAccess.file_exists(dst):
		return ERR_ALREADY_EXISTS
	return SafeFiles.copy_file(src, dst)


## Main map: not for the players, the unlabelled one, a plain one before the DM's, gridless before plain before gridded;
## the gridded twin is kept for the grid detection, the player version apart, the rest are variants labelled by what
## sets them apart from the main map.
static func _pick_roles(g: Dictionary) -> void:
	var cands: Array = g["candidates"]
	cands.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ka := _main_rank(a)
		var kb := _main_rank(b)
		return ka < kb if ka != kb else str(a["path"]).naturalnocasecmp_to(str(b["path"])) < 0)
	var main: Dictionary = cands[0]
	g["main"] = main["path"]
	g["px"] = main["px"]
	g["large"] = maxi(int(main["px"].x), int(main["px"].y)) > LARGE_SIDE
	g["gridded"] = ""
	g["player"] = ""
	g["variants"] = []
	var files := [main["path"]]
	for c: Dictionary in cands.slice(1):
		files.append(c["path"])
		if c["audience"] == "player" and g["player"] == "" and c["label"] == main["label"] \
				and (c["grid"] == main["grid"] or c["grid"] != "gridded"):
			g["player"] = c["path"]
			continue
		if c["grid"] == "gridded" and c["audience"] != "player" and g["gridded"] == "" and c["label"] == main["label"]:
			g["gridded"] = c["path"]
		var label := PackedStringArray()
		for k: String in ["audience", "label", "grid"]:
			if str(c[k]) != "" and c[k] != main[k]:
				label.append(c[k])
		(g["variants"] as Array).append({"path": c["path"], "label": " ".join(label)})
	g["files"] = files
	g.erase("candidates")


static func _main_rank(c: Dictionary) -> int:
	var r := 0
	if c["audience"] == "player":
		r += 100
	if c["label"] != "":
		r += 10
	if c["audience"] == "dm":
		r += 5
	match str(c["grid"]):
		"gridless":
			r += 0
		"":
			r += 1
		_:
			r += 2
	return r


static func _group_less(a: Dictionary, b: Dictionary) -> bool:
	var ca := int(a["chapter_number"])
	var cb := int(b["chapter_number"])
	if str(a["chapter_key"]) != str(b["chapter_key"]):
		if ca != cb:
			return (ca if ca >= 0 else 1 << 20) < (cb if cb >= 0 else 1 << 20)
		return str(a["chapter_title"]).naturalnocasecmp_to(str(b["chapter_title"])) < 0
	var na := int(a["number"])
	var nb := int(b["number"])
	if na != nb:
		return (na if na >= 0 else 1 << 20) < (nb if nb >= 0 else 1 << 20)
	return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0


static func _collect(dir: String, rel: String, out: Array, depth: int, ctx: Dictionary) -> void:
	if depth > MAX_DEPTH or out.size() > MAX_FILES:
		return
	var files := Array(DirAccess.get_files_at(dir))
	files.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	for f: String in files:
		if f.begins_with(".") or not f.get_extension().to_lower() in IMAGE_EXTENSIONS or f.to_lower().ends_with(".poster.jpg"):
			continue
		out.append({"path": dir.path_join(f), "rel": rel.path_join(f) if rel != "" else f, "ctx": ctx})
	var dirs := Array(SafeFiles.subfolders(dir)) # a linked folder is not entered (nor a loop of links)
	dirs.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	for d: String in dirs:
		if not d.begins_with(".") and not d.begins_with("_"):
			_collect(dir.path_join(d), rel.path_join(d) if rel != "" else d, out, depth + 1, _folder_ctx(ctx, d))


## What a folder adds for the files below it ([param ctx]: the folders above): variant words ("Gridded", "Night",
## "Player Maps") or a name ("Chapter 1 - The Ridge Road"; "Chapter 1 (Gridless)" gives both). {grid, audience, label,
## names: [{title, number}] outermost first}.
static func _folder_ctx(ctx: Dictionary, name: String) -> Dictionary:
	var out := ctx.duplicate(true)
	var words := {}
	if not _is_blank(_strip_variants(name.replace("_", " "), words, true, true)):
		words = _parse(name)
		var title := str(words["title"]) if str(words["title"]) != "" else str(words["clean"])
		(out["names"] as Array).append({"title": title if title != "" else name,
			"number": int(words["chapter"]) if int(words["chapter"]) >= 0 else int(words["number"])})
	for k: String in ["grid", "audience"]:
		if str(words.get(k, "")) != "":
			out[k] = words[k]
	if str(words.get("label", "")) != "":
		out["label"] = (str(out["label"]) + " " + str(words["label"])).strip_edges()
	return out


## parse_name() of an image below folders ([param ctx]: _folder_ctx()): the folders' variant words fill in what the name
## does not say, and a name of variant words only ("DM.jpg") takes the nearest named folder's title. + folder_chapter
## ({title, number} of the folder naming the chapter, {} for none).
static func _file_info(file: String, ctx: Dictionary) -> Dictionary:
	var p := _parse(file.get_basename())
	p["dims"] = GridGeometry.filename_dims(file)
	for k: String in ["grid", "audience", "label"]:
		_set_once(p, k, str(ctx.get(k, "")))
	var names: Array = ctx.get("names", [])
	p["folder_chapter"] = names[0] if not names.is_empty() else {}
	if str(p["clean"]) == "" and not names.is_empty():
		var named: Dictionary = names[-1]
		p["title"] = named["title"]
		if int(p["number"]) < 0:
			p["number"] = named["number"]
		if names.size() == 1:
			p["folder_chapter"] = {}
	if str(p["title"]) == "":
		p["title"] = p["clean"] if str(p["clean"]) != "" else file.get_basename()
	p.erase("clean")
	return p


static func _strip_seps(s: String) -> String:
	var out := s.strip_edges()
	var seps := " -–—:.,#~"
	while out != "" and seps.contains(out[0]):
		out = out.substr(1)
	while out != "" and seps.contains(out[out.length() - 1]):
		out = out.left(out.length() - 1)
	return " ".join(out.split(" ", false))


static func _re(pattern: String) -> RegEx:
	if not _rx.has(pattern):
		_rx[pattern] = RegEx.create_from_string(pattern)
	return _rx[pattern]
