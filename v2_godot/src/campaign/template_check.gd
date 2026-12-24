class_name TemplateCheck
extends RefCounted

## Checks a campaign template against the SRD data and the DM's map library: its encounters, their own maps and tokens,
## and its ready-made characters (TemplatePregens).

## SRD magic items by name (both SRD 5.1 and SRD 5.2.1); "(…)" after a name adds a detail ("Spell Scroll (Shield)").
const SRD_ITEMS: PackedStringArray = [
	"Adamantine Armor", "Amulet of Health", "Ammunition, +1", "Armor, +1", "Bag of Holding", "Bag of Tricks",
	"Bead of Force", "Boots of Elvenkind", "Boots of Striding and Springing", "Boots of the Winterlands",
	"Bracers of Archery", "Brooch of Shielding", "Cape of the Mountebank", "Chime of Opening", "Cloak of Displacement",
	"Cloak of Elvenkind", "Cloak of Protection", "Cloak of the Manta Ray", "Dagger of Venom", "Decanter of Endless Water",
	"Dimensional Shackles", "Dust of Disappearance", "Dust of Dryness", "Elemental Gem", "Eversmoking Bottle",
	"Eyes of the Eagle", "Feather Token", "Figurine of Wondrous Power", "Flame Tongue", "Gauntlets of Ogre Power",
	"Gem of Seeing", "Gloves of Swimming and Climbing", "Goggles of Night", "Hat of Disguise", "Headband of Intellect",
	"Helm of Comprehending Languages", "Helm of Telepathy", "Horseshoes of Speed", "Immovable Rod", "Ioun Stone",
	"Javelin of Lightning", "Lantern of Revealing", "Medallion of Thoughts", "Mithral Armor", "Necklace of Adaptation",
	"Necklace of Fireballs", "Oil of Slipperiness", "Pearl of Power", "Periapt of Wound Closure", "Pipes of Haunting",
	"Potion of Animal Friendship", "Potion of Climbing", "Potion of Diminution", "Potion of Gaseous Form",
	"Potion of Healing", "Potion of Heroism", "Potion of Invisibility", "Potion of Mind Reading", "Potion of Poison",
	"Potion of Resistance", "Potion of Speed", "Potion of Water Breathing", "Ring of Feather Falling",
	"Ring of Free Action", "Ring of Jumping", "Ring of Mind Shielding", "Ring of Protection", "Ring of Swimming",
	"Ring of Warmth", "Ring of Water Walking", "Robe of Useful Items", "Rope of Climbing", "Shield, +1",
	"Shield of Missile Attraction", "Sovereign Glue", "Spell Scroll", "Staff of the Python", "Stone of Good Luck",
	"Sword of Wounding", "Trident of Fish Command", "Universal Solvent", "Vicious Weapon", "Wand of Lightning Bolts",
	"Wand of Magic Missiles", "Wand of Paralysis", "Wand of Secrets", "Wand of the War Mage, +1", "Wand of the War Mage, +2",
	"Wand of the War Mage, +3", "Wand of Web", "Weapon, +1", "Wind Fan", "Winged Boots",
]
const READ_ALOUD_SENTENCES := Vector2i(2, 5)
## A number before a creature's name in the texts ("the two Empty Squires") must be how many stand on the map.
const NUMBER_WORDS := {"one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
	"ten": 10, "both": 2}
const ID_PATTERN := "^[a-z0-9]+(-[a-z0-9]+)*$"
const MAP_STYLE_MAX := 300
## An own map's cells are square to this many pixels.
const SQUARE_TOL_PX := 1.0


## {errors, encounters: [{title, map_path, px, cal, walls (the map the encounter opens on: its own, else the library's),
## own (it has its own map), library ({path, px, cal, walls} of the library map beside an own map; {} when none),
## groups: {ruleset: [{srd, monster, count, name, cells}]}, balance: {ruleset: evaluate()}}]}. [param options]: library,
## cache_dir, dbs ({ruleset: RulesDB}), sprites (the player_sprites folder; BASE's by default).
static func check(t: Dictionary, options: Dictionary = {}) -> Dictionary:
	var errors := PackedStringArray()
	var out := {"errors": errors, "encounters": []}
	var id := Coerce.to_str(t.get("id"), "")
	if not RegEx.create_from_string(ID_PATTERN).search(id):
		errors.append("id %s: lower-case words joined by '-'" % JSON.stringify(id))
	for k in ["title", "pitch", "code"]:
		if Coerce.to_str(t.get(k), "").strip_edges() == "":
			errors.append("%s: no %s" % [id, k])
	var pre: Variant = t.get("prelude")
	if pre != null:
		if not pre is Dictionary or Coerce.to_str((pre as Dictionary).get("title"), "").strip_edges() == "":
			errors.append("%s: the prelude needs a title" % id)
		else:
			_check_texts(pre, "%s prelude" % id, errors)
	if not Coerce.to_str(t.get("kind"), "") in CampaignTemplate.KINDS:
		errors.append("%s: kind must be one of %s" % [id, ", ".join(CampaignTemplate.KINDS)])
	if not Coerce.to_str(t.get("advancement"), "milestone") in CampaignStore.ADVANCEMENTS:
		errors.append("%s: advancement must be milestone or xp" % id)
	var levels := CampaignTemplate.level_range(t)
	if levels.x < 1 or levels.y > 20 or levels.x > levels.y:
		errors.append("%s: levels %s" % [id, str(t.get("levels"))])
	var sets := CampaignTemplate.rulesets(t)
	var dbs: Dictionary = options.get("dbs", {})
	for r in sets:
		if not r in CampaignStore.RULESETS:
			errors.append("%s: unknown ruleset %s" % [id, r])
		elif not dbs.has(r):
			dbs[r] = RulesDB.load_ruleset(r, "-")
	_check_entries(t, "handouts", ["title", "text"], errors)
	_check_entries(t, "quests", ["title", "text"], errors)
	if CampaignTemplate.chapters(t).is_empty():
		errors.append("%s: no chapters" % id)
	for ch: Variant in CampaignTemplate.chapters(t):
		if typeof(ch) != TYPE_DICTIONARY or Coerce.to_str((ch as Dictionary).get("title"), "") == "":
			errors.append("%s: a chapter without a title" % id)
			continue
		var titles := {}
		for e: Variant in (ch as Dictionary).get("encounters", []):
			var et := CampaignStore.safe_name(Coerce.to_str((e as Dictionary).get("title"), "") if typeof(e) == TYPE_DICTIONARY else "")
			if titles.has(et.to_lower()):
				errors.append("%s: two encounters of %s are called %s" % [id, (ch as Dictionary)["title"], et])
			titles[et.to_lower()] = true
	var style: Variant = t.get("map_style")
	if style != null and (typeof(style) != TYPE_STRING or str(style).length() > MAP_STYLE_MAX):
		errors.append("%s: map_style is one line of at most %d characters" % [id, MAP_STYLE_MAX])
	_check_folders(id, errors)
	var party := CampaignTemplate.balance_party(t)
	for e: Dictionary in CampaignTemplate.encounters(t):
		var info := _check_encounter(t, e, levels, sets, dbs, party, options, errors)
		(out["encounters"] as Array).append(info)
	TemplatePregens.check(t, dbs, str(options.get("sprites", PortraitFiles.sprites_dir())), errors)
	return out


## The template's maps/ and tokens/ hold pictures Godot must not import: each needs its .gdignore.
static func _check_folders(id: String, errors: PackedStringArray) -> void:
	if id == "":
		return
	for folder in [CampaignTemplate.MAPS_FOLDER, CampaignTemplate.TOKENS_FOLDER]:
		var dir := CampaignTemplate.template_dir(id).path_join(folder)
		if DirAccess.dir_exists_absolute(dir) and not FileAccess.file_exists(dir.path_join(CampaignTemplate.IGNORE_FILE)):
			errors.append("%s: %s/ has no %s (Godot would import its pictures)" % [id, folder, CampaignTemplate.IGNORE_FILE])


static func _check_encounter(t: Dictionary, e: Dictionary, levels: Vector2i, sets: PackedStringArray, dbs: Dictionary,
		party: int, options: Dictionary, errors: PackedStringArray) -> Dictionary:
	var enc: Dictionary = e["data"]
	var where := "%s %d.%d %s" % [Coerce.to_str(t.get("id"), "?"), int(e["chapter"]) + 1, int(e["number"]),
		Coerce.to_str(enc.get("title"), "(untitled)")]
	var info := {"title": Coerce.to_str(enc.get("title"), ""), "map_path": "", "px": Vector2.ZERO, "cal": {},
		"walls": [] as Array[Vector2i], "groups": {}, "balance": {}, "sizes": {}}
	if Coerce.to_str(enc.get("title"), "").strip_edges() == "":
		errors.append("%s: no title" % where)
	var level := Coerce.to_int(enc.get("level"), 0)
	if level < levels.x or level > levels.y:
		errors.append("%s: level %d outside the template's %d-%d" % [where, level, levels.x, levels.y])
	var target := Coerce.to_str(enc.get("difficulty"), "")
	if not target in TemplateBalance.BANDS:
		errors.append("%s: difficulty must be low, moderate or high" % where)
	_check_texts(enc, where, errors)
	_check_loot(enc.get("loot"), where, errors)
	for key in ["handouts", "quests"]:
		for ref: Variant in (enc[key] if typeof(enc.get(key)) == TYPE_ARRAY else []):
			if CampaignTemplate.find_entry(t, key, str(ref)).is_empty():
				errors.append("%s: %s %s is not in the template" % [where, key.trim_suffix("s"), str(ref)])
	_check_tokens(t, enc, where, errors)
	var lib_path := CampaignTemplate.map_path(enc, str(options.get("library", "")))
	var own := CampaignTemplate.own_map(t, enc)
	if enc.has("own_map") and own.is_empty():
		errors.append("%s: own_map needs its file (\"maps/<name>\"), cols and rows" % where)
	var maps: Array[Dictionary] = []
	if not own.is_empty():
		var o := _own_map(enc, own, where, errors)
		if not o.is_empty():
			maps.append(o)
	if lib_path == "" and own.is_empty():
		errors.append("%s: no map" % where)
	elif lib_path != "" and FileAccess.file_exists(lib_path):
		var px := Vector2(ImageHeader.read_size(lib_path))
		var cal := CampaignTemplate.calibration(enc, lib_path, px, str(options.get("cache_dir", "")))
		if cal.is_empty():
			errors.append("%s: no grid for %s" % [where, lib_path.get_file()])
		else:
			var w := CampaignTemplate.wall_cells(enc, lib_path, cal)
			if str(w["error"]) != "":
				errors.append("%s: walls: %s" % [where, w["error"]])
			maps.append({"label": "", "path": lib_path, "px": px, "cal": cal, "walls": w["cells"]})
	elif own.is_empty():
		errors.append("%s: map %s is not in the library" % [where, lib_path])
	info["map_path"] = str(own.get("path", lib_path)) if not own.is_empty() else lib_path
	info["own"] = not own.is_empty()
	info["library"] = {}
	if maps.is_empty():
		return info
	for m in maps:
		m["wall_set"] = _set_of(m["walls"])
	var main: Dictionary = maps[0]
	info["px"] = main["px"]
	info["cal"] = main["cal"]
	info["walls"] = main["walls"]
	if not own.is_empty() and maps.size() > 1:
		info["library"] = maps[1]
	var main_geo := MapCalibration.to_geometry(main["cal"], main["px"])
	_check_features(enc, main_geo, where, errors)
	var cells := CampaignTemplate.party_cells(enc)
	for m in maps:
		var geo := MapCalibration.to_geometry(m["cal"], m["px"])
		var walls: Dictionary = m["wall_set"]
		for c in cells:
			if not geo.in_bounds(c) or walls.has(c):
				errors.append("%s: party cell %s is %s%s" % [where, str(c), "a wall" if walls.has(c) else "outside the grid", m["label"]])
	var sizes := CampaignTemplate.party_range(t)
	if cells.size() < sizes.y:
		errors.append("%s: %d party cells for up to %d characters" % [where, cells.size(), sizes.y])
	var written := {}
	for r in sets:
		if not dbs.has(r):
			continue
		var db: RulesDB = dbs[r]
		var res := CampaignTemplate.groups_for_party(enc, r, db, party, party)
		var occupied := {}
		for c in cells:
			occupied[c] = "the party"
		var groups: Array = []
		for g: Dictionary in res["groups"]:
			var m: Dictionary = g["monster"]
			if m.is_empty():
				errors.append("%s: %s is no monster id in %s" % [where, g["srd"], r])
				continue
			var count: int = g["count"]
			var flex: Vector2i = g["flex"]
			if flex.x < 0 or flex.x > count or flex.y < count:
				errors.append("%s: %s flex [%d, %d] leaves out its count %d (%s)" % [where, g["label"], flex.x, flex.y, count, r])
			var most := maxi(count, flex.y)
			var spots: Array[Vector2i] = []
			spots.append_array(g["positions"])
			spots.append_array(g["spare"])
			if spots.size() < most:
				errors.append("%s: up to %d × %s but %d positions (%s)" % [where, most, g["srd"], spots.size(), r])
			var names: PackedStringArray = g["names"]
			if not names.is_empty() and names.size() < most:
				errors.append("%s: up to %d × %s but %d names" % [where, most, g["srd"], names.size()])
			var n := MonsterFields.footprint(m)
			for p in spots.slice(0, most):
				for map in maps:
					_check_spot(map, g["label"], p, n, where, errors)
				for cell in _footprint(p, n):
					if occupied.has(cell) and not maps.any(func(map: Dictionary) -> bool: return (map["wall_set"] as Dictionary).has(cell)):
						errors.append("%s: %s at %s shares %s with %s (%s)" % [where, g["label"], str(p), str(cell), occupied[cell], r])
					occupied[cell] = g["label"]
			groups.append({"srd": g["srd"], "monster": m, "count": count, "name": g["label"], "cells": g["cells"],
				"spare": spots.slice(count, most), "ally": g["ally"]})
		written[r] = res["groups"]
		(info["groups"] as Dictionary)[r] = groups
		(info["balance"] as Dictionary)[r] = res["balance"]
		if target in TemplateBalance.BANDS and not res["exact"]:
			errors.append("%s: not %s: %s" % [where, target, res["balance"]["text"]])
		var by_size := {}
		for size in range(sizes.x, sizes.y + 1):
			if size == party or not target in TemplateBalance.BANDS:
				continue
			var other := CampaignTemplate.groups_for_party(enc, r, db, size, party)
			by_size[size] = other
			written["%s for %d characters" % [r, size]] = other["groups"]
			if TemplateBalance.steps_off(other["balance"], target) > 1:
				errors.append("%s: for %d characters (%s) %s, not %s" % [where, size, r,
					TemplateBalance.band_label(other["balance"]), target])
		(info["sizes"] as Dictionary)[r] = by_size
	check_mentions(CampaignTemplate.encounter_texts(t, enc), written, where, errors)
	return info


## A creature of [param n] × [param n] squares at [param p] on one of the encounter's maps ({label, cal, px, walls}).
static func _check_spot(map: Dictionary, label: String, p: Vector2i, n: int, where: String, errors: PackedStringArray) -> void:
	var geo := MapCalibration.to_geometry(map["cal"], map["px"])
	if not geo.in_bounds(p, n):
		errors.append("%s: %s at %s is outside the %d × %d grid%s" % [where, label, str(p), geo.cols, geo.rows, map["label"]])
		return
	var walls: Dictionary = map["wall_set"]
	for cell in _footprint(p, n):
		if walls.has(cell):
			errors.append("%s: %s at %s stands on a wall cell %s%s" % [where, label, str(p), str(cell), map["label"]])


## The encounter's own map: a picture in the template's maps/ whose cols × rows square cells fill it exactly (as its
## sidecar says, when it has one). {label, path, px, cal, walls}; {} when it cannot be used.
static func _own_map(enc: Dictionary, own: Dictionary, where: String, errors: PackedStringArray) -> Dictionary:
	var path := str(own["path"])
	var file := str(own["file"])
	if path == "":
		errors.append("%s: own map %s: a file of the template's maps/" % [where, file])
		return {}
	if not FileAccess.file_exists(path):
		errors.append("%s: own map %s is not in the template" % [where, file])
		return {}
	if MediaFiles.sniff(path)["kind"] != MediaFiles.KIND_IMAGE:
		errors.append("%s: own map %s is no picture" % [where, file])
		return {}
	var px := Vector2(ImageHeader.read_size(path))
	var cols := int(own["cols"])
	var rows := int(own["rows"])
	if cols < StandInGrid.MIN_SQUARES or rows < StandInGrid.MIN_SQUARES or cols > StandInGrid.MAX_SQUARES or rows > StandInGrid.MAX_SQUARES:
		errors.append("%s: own map %s: cols and rows from %d to %d" % [where, file, StandInGrid.MIN_SQUARES, StandInGrid.MAX_SQUARES])
		return {}
	if px.x <= 0.0 or absf(px.x / cols - px.y / rows) > SQUARE_TOL_PX:
		errors.append("%s: own map %s: %d × %d squares do not fit its %d × %d pixels" % [where, file, cols, rows, int(px.x), int(px.y)])
		return {}
	var side := sidecar(path)
	if not side.is_empty() and (Coerce.to_int(side.get("cols"), cols) != cols or Coerce.to_int(side.get("rows"), rows) != rows):
		errors.append("%s: own map %s is %s × %s squares by its sidecar, not %d × %d" % [where, file, str(side.get("cols")),
			str(side.get("rows")), cols, rows])
	var spec: Variant = enc.get("own_map", {})
	if bool(CampaignTemplate.walls_spec(enc).get("suggest", false)) and not (spec as Dictionary).has("walls"):
		errors.append(("%s: own map %s: the walls are suggested from the library map; give the own map walls of its own "
			+ "(generate_map prints them)") % [where, file])
	var cal := CampaignTemplate.own_calibration(own, px)
	var w := CampaignTemplate.spec_wall_cells(CampaignTemplate.own_walls_spec(enc), path, cal)
	if str(w["error"]) != "":
		errors.append("%s: walls of its own map: %s" % [where, w["error"]])
	return {"label": " (its own map)", "path": path, "px": px, "cal": cal, "walls": w["cells"]}


## The sidecar of a template picture (<name>.json beside it: prompt, model, cost, grid); {} when none.
static func sidecar(path: String) -> Dictionary:
	var p := path.get_basename() + ".json"
	if not FileAccess.file_exists(p):
		return {}
	var parsed := JsonCodec.parse(FileAccess.get_file_as_string(p))
	return parsed["data"] if parsed["ok"] and typeof(parsed["data"]) == TYPE_DICTIONARY else {}


## A group's token from the template ("tokens/<file>.png") must be a PNG there; any other token is a bare file name of
## the DM's token folders.
static func _check_tokens(t: Dictionary, enc: Dictionary, where: String, errors: PackedStringArray) -> void:
	for g: Variant in (enc["monsters"] if typeof(enc.get("monsters")) == TYPE_ARRAY else []):
		var tok := Coerce.to_str((g as Dictionary).get("token"), "") if typeof(g) == TYPE_DICTIONARY else ""
		if tok == "":
			continue
		if not CampaignTemplate.is_template_token(tok):
			if tok.contains("/") or tok.contains("\\"):
				errors.append("%s: token %s: a file of the DM's token folders, or tokens/<file> of the template" % [where, tok])
			continue
		var path := CampaignTemplate.template_file(Coerce.to_str(t.get("id"), ""), tok, CampaignTemplate.TOKENS_FOLDER)
		if path == "" or not FileAccess.file_exists(path):
			errors.append("%s: token %s is not in the template" % [where, tok])
		elif MediaFiles.sniff(path).get("format", "") != "png":
			errors.append("%s: token %s is no PNG" % [where, tok])


## Layout features (the map sketch draws them): a known kind, on cells of the grid; a known setting.
static func _check_features(enc: Dictionary, geo: GridGeometry, where: String, errors: PackedStringArray) -> void:
	if enc.has("setting") and not str(enc["setting"]) in CampaignTemplate.SETTINGS:
		errors.append("%s: setting %s: one of %s" % [where, JSON.stringify(enc["setting"]), ", ".join(CampaignTemplate.SETTINGS)])
	for f in CampaignTemplate.features(enc):
		var kind := str(f["kind"])
		if not kind in CampaignTemplate.FEATURE_KINDS:
			errors.append("%s: feature %s: one of %s" % [where, JSON.stringify(kind), ", ".join(CampaignTemplate.FEATURE_KINDS)])
		var cells: Array[Vector2i] = f["cells"]
		if cells.is_empty():
			errors.append("%s: feature %s has no cells" % [where, kind])
		for c in cells:
			if not geo.in_bounds(c):
				errors.append("%s: feature %s at %s is outside the %d × %d grid" % [where, kind, str(c), geo.cols, geo.rows])
				break


static func _set_of(cells: Array) -> Dictionary:
	var out := {}
	for c: Variant in cells:
		out[c] = true
	return out


## The texts against the creatures placed in every case ([param written]: {"srd-5.1 for 3 characters": groups_for_party()
## groups}): a creature they name is on the map unless its group is optional, and a number before its name is its count.
## One error per mention.
static func check_mentions(texts: PackedStringArray, written: Dictionary, where: String, errors: PackedStringArray) -> void:
	var text := "\n".join(texts)
	var numbers := "|".join(PackedStringArray(NUMBER_WORDS.keys())) + "|\\d+"
	var seen := {}
	for r: String in written:
		var counts := {}
		var optional := {}
		for g: Dictionary in written[r]:
			var n: int = g["count"]
			for term in _terms(g):
				counts[term] = int(counts.get(term, 0)) + n
				optional[term] = bool(optional.get(term, true)) and bool(g.get("optional", false))
			var names: PackedStringArray = g["names"]
			for i in names.size():
				var key := names[i].to_lower()
				counts[key] = int(counts.get(key, 0)) + (1 if i < n else 0)
		for term: String in counts:
			var re := RegEx.create_from_string("(?i)\\b(?:(%s)\\s+(?:[\\w'-]+\\s+)?)?%s\\b" % [numbers, _escape(term)])
			for m in re.search_all(text):
				var said := m.get_string(1).to_lower()
				var placed := int(counts[term])
				var key := "%d:%s" % [m.get_start(), term]
				if seen.has(key):
					continue
				if placed == 0 and not optional.get(term, false):
					errors.append("%s: the texts name “%s”, but %s places none" % [where, m.get_string(), r])
					seen[key] = true
				elif said != "" and int(NUMBER_WORDS.get(said, said.to_int())) != placed:
					errors.append("%s: the texts say “%s”, but %s places %d" % [where, m.get_string(), r, placed])
					seen[key] = true


## Lower-case names a group goes by: its label and its stat block's name, each also in the plural.
static func _terms(g: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for name in [str(g.get("label", "")), str((g.get("monster", {}) as Dictionary).get("name", ""))]:
		if name != "" and not out.has(name.to_lower()):
			out.append(name.to_lower())
			out.append(plural(name).to_lower())
	return out


## "Watchman" -> "Watchmen", "Wolf" -> "Wolves", "Mummy" -> "Mummies", "Swarm of Insects" -> "Swarms of Insects".
static func plural(word: String) -> String:
	var of := word.find(" of ")
	if of > 0:
		return plural(word.left(of)) + word.substr(of)
	var low := word.to_lower()
	if low.ends_with("man") and low.length() > 3 and not "aeiou".contains(low[low.length() - 4]):
		return word.left(word.length() - 2) + "en"
	if low.ends_with("lf"):
		return word.left(word.length() - 1) + "ves"
	if low.length() > 1 and low.ends_with("y") and not "aeiou".contains(low[low.length() - 2]):
		return word.left(word.length() - 1) + "ies"
	for end in ["s", "x", "z", "ch", "sh"]:
		if low.ends_with(end):
			return word + "es"
	return word + "s"


static func _escape(text: String) -> String:
	var out := ""
	for ch in text:
		out += ("\\" + ch) if "\\^$.|?*+()[]{}".contains(ch) else ch
	return out


static func _check_texts(enc: Dictionary, where: String, errors: PackedStringArray) -> void:
	var ra: Variant = enc.get("read_aloud")
	if typeof(ra) != TYPE_ARRAY or (ra as Array).is_empty():
		errors.append("%s: no read-aloud text" % where)
	else:
		for r: Variant in ra:
			var text := Coerce.to_str((r as Dictionary).get("text"), "") if typeof(r) == TYPE_DICTIONARY else ""
			var n := sentences(text)
			if n < READ_ALOUD_SENTENCES.x or n > READ_ALOUD_SENTENCES.y:
				errors.append("%s: read-aloud of %d sentences (2-5)" % [where, n])
	if CampaignTemplate.note_lines(enc).is_empty():
		errors.append("%s: no DM notes" % where)


static func _check_loot(loot: Variant, where: String, errors: PackedStringArray) -> void:
	if loot == null:
		return
	if typeof(loot) != TYPE_DICTIONARY:
		errors.append("%s: loot must be an object" % where)
		return
	var coins: Variant = (loot as Dictionary).get("coins", {})
	if typeof(coins) != TYPE_DICTIONARY:
		errors.append("%s: loot coins must be an object" % where)
	else:
		for k: Variant in coins:
			if not str(k) in CampaignTemplate.COINS or Coerce.to_int(coins[k], -1) < 0:
				errors.append("%s: coins %s" % [where, str(k)])
	for it: Variant in (loot as Dictionary).get("items", []):
		if not is_srd_item(str(it)):
			errors.append("%s: %s is no SRD magic item" % [where, str(it)])


static func _check_entries(t: Dictionary, key: String, fields: Array, errors: PackedStringArray) -> void:
	var seen := {}
	for e: Variant in (t[key] if typeof(t.get(key)) == TYPE_ARRAY else []):
		var d: Dictionary = e if typeof(e) == TYPE_DICTIONARY else {}
		var id := Coerce.to_str(d.get("id"), "")
		if id == "" or seen.has(id):
			errors.append("%s: %s needs a unique id (%s)" % [Coerce.to_str(t.get("id"), "?"), key, id])
		seen[id] = true
		for f: String in fields:
			if Coerce.to_str(d.get(f), "").strip_edges() == "":
				errors.append("%s: %s %s has no %s" % [Coerce.to_str(t.get("id"), "?"), key, id, f])


## "Spell Scroll (Shield)" counts as "Spell Scroll".
static func is_srd_item(name: String) -> bool:
	var base := name.strip_edges()
	var paren := base.find(" (")
	if paren > 0 and base.ends_with(")"):
		base = base.left(paren)
	return base in SRD_ITEMS


## Sentences in [param text]: runs of ".", "!", "?" or "…" (closing quotes may follow) before a space or the end.
static func sentences(text: String) -> int:
	var t := text.strip_edges()
	var n := 0
	var i := 0
	while i < t.length():
		if not ".!?…".contains(t[i]):
			i += 1
			continue
		var k := i + 1
		while k < t.length() and ".!?…\"”’'".contains(t[k]):
			k += 1
		if k >= t.length() or t[k] == " " or t[k] == "\n":
			n += 1
		i = k
	return n


static func _footprint(anchor: Vector2i, n: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for dy in n:
		for dx in n:
			out.append(anchor + Vector2i(dx, dy))
	return out
