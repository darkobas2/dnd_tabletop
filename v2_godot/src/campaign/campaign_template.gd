class_name CampaignTemplate
extends RefCounted

## Ready-made campaigns (data/campaign_templates/<id>/template.json): original adventures on the DM's library maps,
## with an encounter's own map in maps/, creature tokens in tokens/ and ready-made characters in pregens.json.

const DIR := "res://data/campaign_templates"
const FILE := "template.json"
## A translation beside template.json: template.<language>.json holds the texts in that language, shaped like the
## template (lists match by place, quests and handouts by id); everything else stays the template's.
const LANGUAGE_NAMES := {"en": "English", "sl": "Slovenščina", "de": "Deutsch", "hr": "Hrvatski", "fr": "Français",
	"es": "Español", "it": "Italiano"}
const MAPS_FOLDER := "maps"
const TOKENS_FOLDER := "tokens"
## Godot imports nothing in a folder holding this file.
const IGNORE_FILE := ".gdignore"
## What a layout feature is ("features": [{kind, cells, rects, note}]); the layout sketch draws each kind its own way.
const FEATURE_KINDS: PackedStringArray = ["water", "pit", "door", "pillar", "tree", "rubble", "stairs", "fire", "furniture",
	"bridge"]
## What the encounter's place is ("setting"), for the 3D table's look: stone walls and torches, rough rock, or open
## ground (no walls of its own). Unset = "dungeon".
const SETTINGS: PackedStringArray = ["dungeon", "cave", "outdoor"]
const FORMAT_PREFIX := "v2-campaign-template/"
const VERSION := 1
const KINDS: PackedStringArray = ["campaign", "one-shot"]
const LIBRARY_FOLDER := "map_library"
const COINS: PackedStringArray = ["cp", "sp", "ep", "gp", "pp"]
## Order of the DM-note sections.
const NOTE_KEYS: PackedStringArray = ["tactics", "terrain", "secrets", "npcs", "development"]
const NOTE_LABELS := {"tactics": "Tactics", "terrain": "Terrain", "secrets": "Secrets", "npcs": "People",
	"development": "Afterwards"}

## The DM's own templates (adventures from their books): BASE/_campaign_templates/<id>/, never in the app's repo.
const PRIVATE_FOLDER := "_campaign_templates"

## Tests point it at a folder of their own templates (the private folder is then not read).
static var dir_override := ""


## The folder of the shipped templates (res:// or the tests' folder).
static func templates_dir() -> String:
	return dir_override if dir_override != "" else DIR


## BASE/_campaign_templates ("" while the tests use their own folder).
static func private_dir() -> String:
	return "" if dir_override != "" else ConfigManager.get_base_dir().path_join(PRIVATE_FOLDER)


## The folder holding template [param id]: the DM's own first, then the shipped ones.
static func _folder_of(id: String) -> String:
	var own := private_dir()
	if own != "" and FileAccess.file_exists(own.path_join(id).path_join(FILE)):
		return own
	return templates_dir()


## The template's folder as an absolute path.
static func template_dir(id: String) -> String:
	return ConfigManager.absolute_path(_folder_of(id).path_join(id))


## True for a template from BASE/_campaign_templates (private: its campaigns are the DM's).
static func is_private(id: String) -> bool:
	return _folder_of(id) != templates_dir()


static func ids() -> PackedStringArray:
	var out := PackedStringArray()
	for root in [templates_dir(), private_dir()]:
		if root == "":
			continue
		var dir := DirAccess.open(root)
		if dir == null:
			continue
		for d in dir.get_directories():
			if not d.begins_with(".") and not d.begins_with("_") and FileAccess.file_exists(root.path_join(d).path_join(FILE)) \
					and not d in out:
				out.append(d)
	out.sort()
	return out


## {ok, data, error}; [param language]: its texts from template.<language>.json when there is one.
static func load_template(id: String, language: String = "") -> Dictionary:
	var path := _folder_of(id).path_join(id).path_join(FILE)
	if not FileAccess.file_exists(path):
		return {"ok": false, "data": {}, "error": "No template %s" % id}
	var parsed := JsonCodec.parse(FileAccess.get_file_as_string(path))
	if not parsed["ok"] or typeof(parsed["data"]) != TYPE_DICTIONARY:
		return {"ok": false, "data": {}, "error": "%s: %s" % [path, str(parsed.get("error", "not a JSON object"))]}
	var data: Dictionary = parsed["data"]
	if not Coerce.to_str(data.get("format"), "").begins_with(FORMAT_PREFIX):
		return {"ok": false, "data": data, "error": "%s is not a campaign template" % path}
	if language != "" and FileAccess.file_exists(_language_path(id, language)):
		var tr := JsonCodec.parse(FileAccess.get_file_as_string(_language_path(id, language)))
		if not tr["ok"] or typeof(tr["data"]) != TYPE_DICTIONARY:
			return {"ok": false, "data": data, "error": "%s: %s" % [_language_path(id, language),
				str(tr.get("error", "not a JSON object"))]}
		data = translated(data, tr["data"])
		data["language"] = language
	return {"ok": true, "data": data, "error": ""}


static func _language_path(id: String, language: String) -> String:
	return _folder_of(id).path_join(id).path_join("template.%s.json" % language)


## The template's languages: "en" first, then those with a template.<language>.json.
static func languages(id: String) -> PackedStringArray:
	var out := PackedStringArray(["en"])
	for f in DirAccess.get_files_at(_folder_of(id).path_join(id)):
		var parts := f.split(".")
		if parts.size() == 3 and parts[0] == "template" and parts[2] == "json" and not parts[1] in out:
			out.append(parts[1])
	return out


static func language_name(language: String) -> String:
	return str(LANGUAGE_NAMES.get(language, language))


## [param base] with the texts of [param over]: dictionaries merge, lists of dictionaries match by id (else by place),
## any other value replaces the template's.
static func translated(base: Variant, over: Variant) -> Variant:
	if typeof(base) == TYPE_DICTIONARY and typeof(over) == TYPE_DICTIONARY:
		var out: Dictionary = (base as Dictionary).duplicate(true)
		for k: Variant in over:
			out[k] = translated(out.get(k), over[k]) if out.has(k) else Coerce.deep_copy(over[k])
		return out
	if typeof(base) == TYPE_ARRAY and typeof(over) == TYPE_ARRAY:
		var b: Array = base
		var o: Array = over
		if b.is_empty() or b.any(func(x: Variant) -> bool: return typeof(x) != TYPE_DICTIONARY):
			return Coerce.deep_copy(o)
		var out: Array = b.duplicate(true)
		var by_id := {}
		for i in out.size():
			var bid := str((out[i] as Dictionary).get("id", ""))
			if bid != "":
				by_id[bid] = i
		for i in o.size():
			if typeof(o[i]) != TYPE_DICTIONARY:
				continue
			var oid := str((o[i] as Dictionary).get("id", ""))
			var at: int = by_id.get(oid, -1) if oid != "" else (i if i < out.size() else -1)
			if at >= 0:
				out[at] = translated(out[at], o[i])
		return out
	return Coerce.deep_copy(over)


## Campaigns first, then one-shots, by title: [{id, title, kind, pitch, levels, party_size, rulesets, chapters,
## encounters, error}].
static func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in ids():
		var r := load_template(id)
		var t: Dictionary = r["data"]
		out.append({"id": id, "title": Coerce.to_str(t.get("title"), id), "kind": Coerce.to_str(t.get("kind"), "campaign"),
			"pitch": Coerce.to_str(t.get("pitch"), ""), "levels": level_range(t), "party_size": t.get("party_size", [3, 5]),
			"rulesets": rulesets(t), "chapters": chapters(t).size(), "encounters": encounters(t).size(),
			"error": str(r["error"])})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["kind"] != b["kind"]:
			return a["kind"] == "campaign"
		return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	return out


static func chapters(t: Dictionary) -> Array:
	return t["chapters"] if typeof(t.get("chapters")) == TYPE_ARRAY else []


## The encounters in play order: [{chapter (index), number (in its chapter, from 1), data}].
static func encounters(t: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var ci := 0
	for ch: Variant in chapters(t):
		if typeof(ch) == TYPE_DICTIONARY:
			var n := 0
			for e: Variant in ((ch as Dictionary)["encounters"] if typeof((ch as Dictionary).get("encounters")) == TYPE_ARRAY else []):
				if typeof(e) == TYPE_DICTIONARY:
					n += 1
					out.append({"chapter": ci, "number": n, "data": e})
		ci += 1
	return out


static func rulesets(t: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for r: Variant in (t["rulesets"] if typeof(t.get("rulesets")) == TYPE_ARRAY else CampaignStore.RULESETS):
		out.append(str(r))
	return out


## [low, high] levels of the template.
static func level_range(t: Dictionary) -> Vector2i:
	var l: Variant = t.get("levels")
	if typeof(l) == TYPE_ARRAY and (l as Array).size() == 2:
		return Vector2i(Coerce.to_int(l[0], 1), Coerce.to_int(l[1], 1))
	return Vector2i(1, 1)


## The party size the encounter math assumes.
static func balance_party(t: Dictionary) -> int:
	return maxi(1, Coerce.to_int(t.get("balance_party"), 4))


## [smallest, largest] party the template is balanced for ("party_size"; the written size without one).
static func party_range(t: Dictionary) -> Vector2i:
	var p: Variant = t.get("party_size")
	var n := balance_party(t)
	if typeof(p) == TYPE_ARRAY and (p as Array).size() == 2:
		var lo := clampi(Coerce.to_int(p[0], n), 1, 20)
		return Vector2i(lo, clampi(Coerce.to_int(p[1], n), lo, 20))
	return Vector2i(n, n)


## BASE/map_library.
static func library_dir() -> String:
	return ConfigManager.get_base_dir().path_join(LIBRARY_FOLDER)


## The library map an encounter uses ("" when it names none).
static func map_path(enc: Dictionary, library: String = "") -> String:
	var m: Variant = enc.get("map")
	if typeof(m) != TYPE_DICTIONARY:
		return ""
	var file := Coerce.to_str((m as Dictionary).get("file"), "")
	if file == "":
		return ""
	var lib := library if library != "" else library_dir()
	return lib.path_join(Coerce.to_str((m as Dictionary).get("category"), "")).path_join(file).simplify_path()


## The monster groups under [param ruleset] ("by_ruleset" overrides srd, count, flex, name, positions): {srd, count,
## flex (the counts a party of another size may get: [min, max]; allies never change), name, names, positions (the
## first count), spare (the positions after them), hidden, token, ally, optional (the encounter works without it)}. A
## group of none that cannot grow is left out.
static func monster_groups(enc: Dictionary, ruleset: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for g: Variant in (enc["monsters"] if typeof(enc.get("monsters")) == TYPE_ARRAY else []):
		if typeof(g) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = g
		var over: Dictionary = {}
		if typeof(d.get("by_ruleset")) == TYPE_DICTIONARY and typeof((d["by_ruleset"] as Dictionary).get(ruleset)) == TYPE_DICTIONARY:
			over = d["by_ruleset"][ruleset]
		var count := maxi(0, Coerce.to_int(over.get("count", d.get("count")), 1))
		var ally := Coerce.to_bool(d.get("ally"), false)
		var flex := Vector2i(count, count)
		var raw_flex: Variant = over.get("flex", d.get("flex"))
		if not ally and typeof(raw_flex) == TYPE_ARRAY and (raw_flex as Array).size() == 2:
			flex = Vector2i(Coerce.to_int(raw_flex[0], count), Coerce.to_int(raw_flex[1], count))
		if count == 0 and flex.y <= 0:
			continue
		var positions: Array[Vector2i] = []
		var raw: Variant = over.get("positions", d.get("positions"))
		for p: Variant in (raw if typeof(raw) == TYPE_ARRAY else []):
			positions.append(Coerce.to_cell(p, Vector2i(-1, -1)))
		var names := PackedStringArray()
		for n: Variant in (d["names"] if typeof(d.get("names")) == TYPE_ARRAY else []):
			names.append(str(n))
		out.append({"srd": Coerce.to_str(over.get("srd", d.get("srd")), ""), "count": count, "flex": flex,
			"name": Coerce.to_str(over.get("name", d.get("name")), ""), "names": names,
			"positions": positions.slice(0, count), "spare": positions.slice(count), "hidden": Coerce.to_bool(d.get("hidden"), false),
			"token": Coerce.to_str(d.get("token"), ""), "ally": ally, "optional": Coerce.to_bool(d.get("optional"), false)})
	return out


## The monster groups for [param party] characters: the flexible ones re-counted by TemplateBalance.fit() so the encounter
## keeps its difficulty. Each group gains "monster" (its stat block, {} when [param db] has none), "label" and "cells"
## (its first count positions). {groups, balance (evaluate() of the monsters, allies left out), exact (in its band)}.
static func groups_for_party(enc: Dictionary, ruleset: String, db: RulesDB, party: int, base_party: int) -> Dictionary:
	var groups := monster_groups(enc, ruleset)
	var edition := db.edition if db != null else "2024"
	var level := Coerce.to_int(enc.get("level"), 1)
	var target := Coerce.to_str(enc.get("difficulty"), "")
	var fitted := []
	var index := []
	for i in groups.size():
		var g := groups[i]
		var m := db.monster(str(g["srd"])) if db != null else {}
		if not m.is_empty() and str(m.get("id")) != str(g["srd"]):
			m = {}
		g["monster"] = m
		g["label"] = str(g["name"]) if str(g["name"]) != "" else str(m.get("name", g["srd"]))
		if not g["ally"] and not m.is_empty():
			var f: Vector2i = g["flex"]
			fitted.append({"name": str(m["name"]), "xp": Coerce.to_int(m.get("xp"), 0), "count": g["count"], "min": f.x, "max": f.y})
			index.append(i)
	if party != base_party and target in TemplateBalance.BANDS and not fitted.is_empty():
		var counts: PackedInt32Array = TemplateBalance.fit(fitted, level, party, base_party, edition, target)["counts"]
		for k in index.size():
			groups[index[k]]["count"] = counts[k]
			(fitted[k] as Dictionary)["count"] = counts[k]
	for g in groups:
		var all: Array[Vector2i] = []
		all.append_array(g["positions"])
		all.append_array(g["spare"])
		g["cells"] = all.slice(0, g["count"])
	var balance := TemplateBalance.evaluate(fitted, level, party, edition)
	return {"groups": groups, "balance": balance, "exact": TemplateBalance.matches(balance, target)}


## "Party size — 3: Jaguar ×2 · 4: as written · 5: Jaguar ×7" for the template's party sizes, a size whose encounter
## lands outside its band naming the band it gets; "" when every size plays as written.
static func party_size_line(t: Dictionary, enc: Dictionary, ruleset: String, db: RulesDB) -> String:
	var sizes := party_range(t)
	var base := balance_party(t)
	var written := groups_for_party(enc, ruleset, db, base, base)["groups"] as Array
	var parts := PackedStringArray()
	var changed := false
	for n in range(sizes.x, sizes.y + 1):
		var r := groups_for_party(enc, ruleset, db, n, base)
		var diff := PackedStringArray()
		for i in (r["groups"] as Array).size():
			var g: Dictionary = r["groups"][i]
			if int(g["count"]) != int(written[i]["count"]):
				diff.append("no %s" % g["label"] if int(g["count"]) == 0 else "%s ×%d" % [g["label"], int(g["count"])])
		changed = changed or not diff.is_empty() or not r["exact"]
		var text := ", ".join(diff) if not diff.is_empty() else "as written"
		if not r["exact"]:
			text += " (%s)" % TemplateBalance.band_label(r["balance"])
		parts.append("%d: %s" % [n, text])
	return ("Party size — " + " · ".join(parts) + ".") if changed else ""


## Every srd id the encounter may use, per ruleset: {ruleset: [ids]}.
static func monster_ids(enc: Dictionary, sets: PackedStringArray) -> Dictionary:
	var out := {}
	for r in sets:
		var found := PackedStringArray()
		for g in monster_groups(enc, r):
			found.append(str(g["srd"]))
		out[r] = found
	return out


## The grid the positions refer to (a MapCalibration dict): the template's "grid" (scaled from its image_px), else the
## detector's on the library map. {} without an image.
static func calibration(enc: Dictionary, path: String, px: Vector2, cache_dir: String = "") -> Dictionary:
	if px.x <= 0.0 or px.y <= 0.0:
		return {}
	var g: Variant = enc.get("grid")
	if typeof(g) == TYPE_DICTIONARY:
		var gd: Dictionary = g
		var k := 1.0
		var img: Variant = gd.get("image_px")
		if typeof(img) == TYPE_ARRAY and (img as Array).size() == 2 and Coerce.to_float(img[0], 0.0) > 0.0:
			k = px.x / Coerce.to_float(img[0], px.x)
		var cell := Coerce.to_float(gd.get("cell_px"), 0.0) * k
		var o: Variant = gd.get("origin")
		var origin := Vector2.ZERO
		if typeof(o) == TYPE_ARRAY and (o as Array).size() == 2:
			origin = Vector2(Coerce.to_float(o[0], 0.0), Coerce.to_float(o[1], 0.0)) * k
		if gd.has("cols") and gd.has("rows"):
			return MapCalibration.from_fields({"cell_px": cell, "origin": origin, "cols": gd["cols"], "rows": gd["rows"],
				"notes": "ready-made campaign"}, px)
		return MapCalibration.lattice(cell, origin, px, "dm", 1.0, "ready-made campaign")
	var file := path.get_file()
	var dims := GridGeometry.resolve_dims(file, {}, px)
	if MediaFiles.sniff(path)["kind"] != MediaFiles.KIND_IMAGE:
		return MapCalibration.provisional(file, {}, dims, px)
	var det := MapCalibration.detect_job(path, px, {"file_name": file}, cache_dir if cache_dir != "" else MapCalibration.cache_dir())
	if det.has("error"):
		return MapCalibration.provisional(file, {}, dims, px)
	return det


## {cells (sorted), suggested, error}: "walls": "suggest" or {suggest, map_type, sensitivity, add, add_rects, remove,
## remove_rects} (a rect is [x0, y0, x1, y1], corners included).
static func wall_cells(enc: Dictionary, path: String, cal: Dictionary) -> Dictionary:
	return spec_wall_cells(walls_spec(enc), path, cal)


## wall_cells() of a walls spec on the map at [param path] with its grid [param cal].
static func spec_wall_cells(spec: Dictionary, path: String, cal: Dictionary) -> Dictionary:
	var out := {"cells": [] as Array[Vector2i], "suggested": 0, "error": ""}
	if spec.is_empty() or cal.is_empty():
		return out
	var walls := {}
	if bool(spec.get("suggest", false)):
		var params := {"map_type": str(spec.get("map_type", "auto"))}
		if spec.has("sensitivity"):
			params["threshold"] = WallSuggestJob.threshold_for(Coerce.to_float(spec["sensitivity"], 0.625))
		var px: Vector2 = cal.get("image_px", Vector2.ZERO)
		var r := WallSuggestJob.run(path, float(cal["cell_px"]), cal["origin"], int(cal["cols"]), int(cal["rows"]), px, params)
		if not r["ok"]:
			out["error"] = str(r["error"])
		else:
			for c: Vector2i in r["cells"]:
				walls[c] = true
			out["suggested"] = walls.size()
	for c in _spec_cells(spec, "add"):
		if c.x >= 0 and c.y >= 0 and c.x < int(cal["cols"]) and c.y < int(cal["rows"]):
			walls[c] = true
	for c in _spec_cells(spec, "remove"):
		walls.erase(c)
	var cells: Array[Vector2i] = []
	for c: Vector2i in walls:
		cells.append(c)
	cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.x < b.x or (a.x == b.x and a.y < b.y))
	out["cells"] = cells
	return out


## The cells of [param key] and [param key]_rects in a walls spec.
static func _spec_cells(spec: Dictionary, key: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for p: Variant in (spec[key] if typeof(spec.get(key)) == TYPE_ARRAY else []):
		out.append(Coerce.to_cell(p, Vector2i(-1, -1)))
	for r: Variant in (spec[key + "_rects"] if typeof(spec.get(key + "_rects")) == TYPE_ARRAY else []):
		if typeof(r) != TYPE_ARRAY or (r as Array).size() != 4:
			continue
		var a := Vector2i(mini(Coerce.to_int(r[0], 0), Coerce.to_int(r[2], 0)), mini(Coerce.to_int(r[1], 0), Coerce.to_int(r[3], 0)))
		var b := Vector2i(maxi(Coerce.to_int(r[0], 0), Coerce.to_int(r[2], 0)), maxi(Coerce.to_int(r[1], 0), Coerce.to_int(r[3], 0)))
		for y in range(a.y, b.y + 1):
			for x in range(a.x, b.x + 1):
				out.append(Vector2i(x, y))
	return out


## {} without walls; "suggest" = {suggest: true}.
static func walls_spec(enc: Dictionary) -> Dictionary:
	return _walls_of(enc.get("walls"))


static func _walls_of(w: Variant) -> Dictionary:
	if typeof(w) == TYPE_STRING and w == "suggest":
		return {"suggest": true}
	return w if typeof(w) == TYPE_DICTIONARY else {}


## The encounter's own map ("own_map": {file: "maps/<name>", cols, rows, walls?}): {file, path (absolute; "" when the
## name leaves maps/), cols, rows}; {} without one.
static func own_map(t: Dictionary, enc: Dictionary) -> Dictionary:
	var m: Variant = enc.get("own_map")
	if typeof(m) != TYPE_DICTIONARY:
		return {}
	var file := Coerce.to_str((m as Dictionary).get("file"), "")
	if file == "":
		return {}
	return {"file": file, "path": template_file(Coerce.to_str(t.get("id"), ""), file, MAPS_FOLDER),
		"cols": Coerce.to_int((m as Dictionary).get("cols"), 0), "rows": Coerce.to_int((m as Dictionary).get("rows"), 0)}


## The walls of the encounter's own map: its own "walls" when it has them, else the encounter's.
static func own_walls_spec(enc: Dictionary) -> Dictionary:
	var m: Variant = enc.get("own_map")
	if typeof(m) == TYPE_DICTIONARY and (m as Dictionary).has("walls"):
		return _walls_of((m as Dictionary)["walls"])
	return walls_spec(enc)


## The exact grid of an own map of [param px]: cols × rows square cells from its corner. {} when it has none.
static func own_calibration(own: Dictionary, px: Vector2) -> Dictionary:
	if own.is_empty() or px.x <= 0.0 or px.y <= 0.0 or int(own["cols"]) < 1 or int(own["rows"]) < 1:
		return {}
	return MapCalibration.from_fields({"cell_px": px.x / int(own["cols"]), "origin": Vector2.ZERO, "cols": own["cols"],
		"rows": own["rows"], "notes": "ready-made campaign"}, px)


## [param rel] ("maps/x.jpg", "tokens/x.png") as a file of the template's [param folder]; "" for any other path.
static func template_file(id: String, rel: String, folder: String) -> String:
	var parts := rel.split("/")
	if id == "" or parts.size() != 2 or parts[0] != folder or parts[1] == "" or parts[1].begins_with(".") or rel.contains("\\"):
		return ""
	return template_dir(id).path_join(rel)


## A group's token from the template's own tokens/ folder ("tokens/<name>.png"), not one of the DM's folders.
static func is_template_token(token: String) -> bool:
	return token.begins_with(TOKENS_FOLDER + "/")


## The layout features of an encounter: [{kind, cells: Array[Vector2i], note}].
static func features(enc: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for f: Variant in (enc["features"] if typeof(enc.get("features")) == TYPE_ARRAY else []):
		if typeof(f) != TYPE_DICTIONARY:
			continue
		var cells := _spec_cells({"cells": (f as Dictionary).get("cells", []), "cells_rects": (f as Dictionary).get("rects", [])}, "cells")
		out.append({"kind": Coerce.to_str((f as Dictionary).get("kind"), ""), "cells": cells,
			"note": Coerce.to_str((f as Dictionary).get("note"), "")})
	return out


## The layout features of the template encounter whose own map an installed campaign encounter opened at
## [param map_path] (its folder's encounter.json names the template and the map's source); [] for any other map.
static func map_features(map_path: String) -> Array[Dictionary]:
	var e := _installed_template_encounter(map_path)
	if e.is_empty():
		var none: Array[Dictionary] = []
		return none
	return features(e)


## That template encounter's setting (SETTINGS); "" for any other map.
static func map_setting(map_path: String) -> String:
	var e := _installed_template_encounter(map_path)
	if e.is_empty():
		return ""
	var s := Coerce.to_str(e.get("setting"), "dungeon")
	return s if s in SETTINGS else "dungeon"


static func _installed_template_encounter(map_path: String) -> Dictionary:
	var enc_file := map_path.get_base_dir().path_join("encounter.json")
	if not FileAccess.file_exists(enc_file):
		return {}
	var parsed := JsonCodec.parse(FileAccess.get_file_as_string(enc_file))
	if not parsed["ok"] or typeof(parsed["data"]) != TYPE_DICTIONARY:
		return {}
	var installed: Dictionary = parsed["data"]
	var block: Variant = installed.get("template")
	var source: Variant = installed.get("map_source")
	if typeof(block) != TYPE_DICTIONARY or typeof(source) != TYPE_DICTIONARY \
			or Coerce.to_str(installed.get("map"), "") != map_path.get_file():
		return {}
	var id := Coerce.to_str((block as Dictionary).get("id"), "")
	var file := Coerce.to_str((source as Dictionary).get("file"), "")
	var r := load_template(id)
	if id == "" or file == "" or not r["ok"]:
		return {}
	var title := Coerce.to_str(installed.get("title"), "")
	var langs := languages(id)
	var found: Dictionary = {}
	var all := encounters(r["data"])
	for i in all.size():
		var e: Dictionary = all[i]["data"]
		if Coerce.to_str(own_map(r["data"], e).get("file"), "") != file:
			continue
		if found.is_empty():
			found = e
		var titles := [Coerce.to_str(e.get("title"), "")]
		for lang in langs:
			var tr := load_template(id, lang)
			if tr["ok"] and i < encounters(tr["data"]).size():
				titles.append(Coerce.to_str((encounters(tr["data"])[i]["data"] as Dictionary).get("title"), ""))
		if titles.has(title):
			found = e
			break
	return found


## The party's suggested start cells.
static func party_cells(enc: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for p: Variant in (enc["party_cells"] if typeof(enc.get("party_cells")) == TYPE_ARRAY else []):
		out.append(Coerce.to_cell(p, Vector2i(-1, -1)))
	return out


## The DM-note sections as lines ("Tactics: …").
static func note_lines(enc: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var n: Variant = enc.get("notes")
	if typeof(n) == TYPE_STRING and str(n) != "":
		out.append(str(n))
	elif typeof(n) == TYPE_DICTIONARY:
		for k in NOTE_KEYS:
			var text := Coerce.to_str((n as Dictionary).get(k), "")
			if text != "":
				out.append("%s: %s" % [NOTE_LABELS[k], text])
	return out


## What the DM reads out or looks up for an encounter: its read-aloud, its notes and its handouts.
static func encounter_texts(t: Dictionary, enc: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for ra: Variant in (enc["read_aloud"] if typeof(enc.get("read_aloud")) == TYPE_ARRAY else []):
		if typeof(ra) == TYPE_DICTIONARY:
			out.append(Coerce.to_str((ra as Dictionary).get("text"), ""))
	out.append_array(note_lines(enc))
	for id: Variant in (enc["handouts"] if typeof(enc.get("handouts")) == TYPE_ARRAY else []):
		out.append(Coerce.to_str(find_entry(t, "handouts", str(id)).get("text"), ""))
	return out


## The template's handout or quest ([param key]) with this id; {} when none.
static func find_entry(t: Dictionary, key: String, id: String) -> Dictionary:
	for e: Variant in (t[key] if typeof(t.get(key)) == TYPE_ARRAY else []):
		if typeof(e) == TYPE_DICTIONARY and Coerce.to_str((e as Dictionary).get("id"), "") == id:
			return e
	return {}
