extends RefCounted

## Ready-made campaigns for the tests of own maps, template tokens, ready-made characters and Install all, made from
## shipped ones into a sandbox: PACK (The Amber Warrens' encounter on its own map beside a library map, a token of its
## own, a layout feature and five ready-made characters), LODGE (an encounter on its own map only: its library map is
## missing) and PLAIN (a library map only).

const PACK := "pack-warrens"
const LODGE := "pack-lodge"
const PLAIN := "pack-plain"
const OWN_CELL := 40
const PACK_MAP := "Cave/Fixture Warren - 22x15.jpg"
const PLAIN_MAP := "Desert/Fixture Track - 44x31.jpg"
const TOKEN := "tokens/brood-mother.png"
const SPRITES: PackedStringArray = ["Human_Fighter.png", "Elf_Wizard.png", "Dwarf_Cleric.png", "Halfling_Rogue.png",
	"Human_Barbarian.png"]


## Writes the three templates into [param templates_dir] and their library maps and sprites into [param base]:
## {ids, own (PACK's own map path), own_lodge, token, library (PACK's library map path)}.
static func build(templates_dir: String, base: String) -> Dictionary:
	var out := {"ids": [PACK, LODGE, PLAIN]}
	var amber: Dictionary = _shipped("the-amber-warrens")
	var enc: Dictionary = (amber["chapters"][0]["encounters"][0] as Dictionary).duplicate(true)
	enc.erase("own_map")
	enc.erase("features")
	enc["map"] = {"category": PACK_MAP.get_slice("/", 0), "file": PACK_MAP.get_slice("/", 1)}
	enc["own_map"] = {"file": "maps/1.1 The Brood Chambers - 23x15.jpg", "cols": 23, "rows": 15}
	enc["features"] = [{"kind": "water", "rects": [[2, 10, 4, 12]], "note": "the freezing pool"},
		{"kind": "rubble", "cells": [[13, 6], [14, 6]]}]
	(enc["monsters"][0] as Dictionary)["token"] = TOKEN
	for i in range(1, (enc["monsters"] as Array).size()):
		(enc["monsters"][i] as Dictionary).erase("token")
	var pack := amber.duplicate(true)
	pack["id"] = PACK
	pack["title"] = "Fixture Warrens"
	pack["code"] = "FXW"
	pack["map_style"] = "warm amber glow in dark rock"
	pack["chapters"][0]["encounters"] = [enc]
	var dir := templates_dir.path_join(PACK)
	_write_json(dir.path_join(CampaignTemplate.FILE), pack)
	out["own"] = write_own_map(dir.path_join(enc["own_map"]["file"]), 23, 15, true)
	out["token"] = dir.path_join(TOKEN)
	_write_token(out["token"])
	_write_json(dir.path_join(TemplatePregens.FILE), pregens())
	out["library"] = base.path_join("map_library").path_join(PACK_MAP)
	_write_map(out["library"], 795, 555)

	var road: Dictionary = _shipped("witchwood-road")
	var lodge_enc: Dictionary = (road["chapters"][0]["encounters"][0] as Dictionary).duplicate(true)
	lodge_enc.erase("features")
	lodge_enc["map"] = {"category": "Tavern", "file": "Missing Lodge - 22x16.jpg"}
	lodge_enc["own_map"] = {"file": "maps/1.1 Wolves at the Lantern Lodge - 23x15.jpg", "cols": 23, "rows": 15}
	for g: Variant in lodge_enc["monsters"]:
		(g as Dictionary).erase("token")
	var lodge := road.duplicate(true)
	lodge["id"] = LODGE
	lodge["kind"] = "one-shot"
	lodge["title"] = "Fixture Lodge"
	lodge["code"] = "FXL"
	lodge["levels"] = [1, 1]
	lodge["chapters"] = [{"title": road["chapters"][0]["title"], "summary": road["chapters"][0].get("summary", ""),
		"encounters": [lodge_enc]}]
	_keep_refs(lodge, [lodge_enc])
	dir = templates_dir.path_join(LODGE)
	_write_json(dir.path_join(CampaignTemplate.FILE), lodge)
	out["own_lodge"] = write_own_map(dir.path_join(lodge_enc["own_map"]["file"]), 23, 15, false)

	var mesa: Dictionary = _shipped("the-red-mesa-run")
	var plain_enc: Dictionary = (mesa["chapters"][0]["encounters"][0] as Dictionary).duplicate(true)
	plain_enc.erase("own_map")
	plain_enc["map"] = {"category": PLAIN_MAP.get_slice("/", 0), "file": PLAIN_MAP.get_slice("/", 1)}
	for g: Variant in plain_enc["monsters"]:
		(g as Dictionary).erase("token")
	var plain := mesa.duplicate(true)
	plain["id"] = PLAIN
	plain["title"] = "Fixture Track"
	plain["code"] = "FXT"
	plain["chapters"] = [{"title": mesa["chapters"][0]["title"], "summary": mesa["chapters"][0].get("summary", ""),
		"encounters": [plain_enc]}]
	_keep_refs(plain, [plain_enc])
	_write_json(templates_dir.path_join(PLAIN).path_join(CampaignTemplate.FILE), plain)
	_write_map(base.path_join("map_library").path_join(PLAIN_MAP), 795, 555)
	for f in SPRITES:
		_write_sprite(base.path_join("player_sprites").path_join(f))
	return out


## A painted-looking own map of exactly cols × rows cells of OWN_CELL px, its sidecar beside it, and the folder's
## .gdignore. Its path.
static func write_own_map(path: String, cols: int, rows: int, with_sidecar: bool) -> String:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	FileAccess.open(path.get_base_dir().path_join(CampaignTemplate.IGNORE_FILE), FileAccess.WRITE).close()
	var img := Image.create(cols * OWN_CELL, rows * OWN_CELL, false, Image.FORMAT_RGB8)
	for y in rows:
		for x in cols:
			var v := 0.35 + 0.25 * float((x * 7 + y * 13) % 5) / 5.0
			img.fill_rect(Rect2i(x * OWN_CELL, y * OWN_CELL, OWN_CELL, OWN_CELL), Color(v * 1.1, v * 0.85, v * 0.5))
	img.save_jpg(path, 0.88)
	if with_sidecar:
		_write_json(path.get_basename() + ".json", {"cols": cols, "rows": rows, "model": "gemini-3.1-flash-image", "size": "2K",
			"prompt": "fixture", "cost_usd": 0.0})
	return path


## Five level 3 characters with a build for each ruleset: armor and shields, the Defense style, a wizard's and a
## cleric's spells, a rogue's expertise, a barbarian's unarmored defense.
static func pregens() -> Dictionary:
	var std := {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}
	return {"format": "v2-pregens/1", "characters": [
		{"id": "brannoc-hale", "name": "Brannoc Hale", "sprite": SPRITES[0], "backstory": "A caravan guard who still sleeps in his boots.",
			"builds": {
				"srd-5.2.1": {"species": "human", "background": "soldier", "background_increases": {"STR": 2, "CON": 1},
					"class": "fighter", "subclass": "champion", "level": 3, "method": "standard", "scores": std,
					"picks": {"1": {"skills": ["perception", "survival"], "weapon_mastery": ["longsword", "javelin", "greatsword"],
						"fighting_style": "defense"}},
					"armor": "chain-mail", "shield": true, "hp": 28, "ac": 19, "equipment": "Chain mail, shield, longsword, 4 javelins"},
				"srd-5.1": {"species": "human", "background": "acolyte", "class": "fighter", "subclass": "champion", "level": 3,
					"method": "standard", "scores": std, "picks": {"1": {"skills": ["athletics", "perception"], "fighting_style": "defense"}},
					"armor": "chain-mail", "shield": true, "hp": 28, "ac": 19, "equipment": "Chain mail, shield, longsword"}}},
		{"id": "ilsa-marrow", "name": "Ilsa Marrow", "sprite": SPRITES[1], "builds": {
			"srd-5.2.1": {"species": "elf", "lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1},
				"class": "wizard", "subclass": "evoker", "level": 3, "method": "standard",
				"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10},
				"picks": {"1": {"skills": ["investigation", "medicine"]}, "2": {"wizard-scholar": ["arcana"]}},
				"spells": {"wizard": {"cantrips": ["fire-bolt", "light", "mage-hand"], "spellbook": ["alarm", "burning-hands",
					"charm-person", "detect-magic", "disguise-self", "feather-fall", "find-familiar", "fog-cloud", "blur", "darkness"],
					"prepared": ["burning-hands", "detect-magic", "feather-fall", "fog-cloud", "blur", "darkness"]},
					"magic-initiate": {"list": "wizard", "ability": "INT", "cantrips": ["minor-illusion", "prestidigitation"],
						"prepared": ["false-life"]}},
				"hp": 20, "ac": 12, "equipment": "Quarterstaff, spellbook, scholar's pack"},
			"srd-5.1": {"species": "elf", "lineage": "high-elf", "background": "acolyte", "class": "wizard",
				"subclass": "school-of-evocation", "level": 3, "method": "point_buy",
				"scores": {"STR": 8, "DEX": 14, "CON": 14, "INT": 15, "WIS": 12, "CHA": 8},
				"picks": {"1": {"skills": ["arcana", "investigation"]}},
				"spells": {"wizard": {"cantrips": ["fire-bolt", "light", "mage-hand"], "spellbook": ["alarm", "burning-hands",
					"charm-person", "detect-magic", "disguise-self", "feather-fall", "grease", "acid-arrow", "blur", "darkness"],
					"prepared": ["burning-hands", "detect-magic", "feather-fall", "grease", "blur", "darkness"]}},
				"hp": 20, "ac": 13, "equipment": "Quarterstaff, spellbook"}}},
		{"id": "mara-stonebrow", "name": "Mara Stonebrow", "sprite": SPRITES[2], "builds": {
			"srd-5.2.1": {"species": "dwarf", "background": "acolyte", "background_increases": {"WIS": 2, "CHA": 1},
				"class": "cleric", "subclass": "life-domain", "level": 3, "method": "standard",
				"scores": {"STR": 14, "DEX": 8, "CON": 13, "INT": 10, "WIS": 15, "CHA": 12},
				"picks": {"1": {"skills": ["history", "medicine"], "cleric-divine-order": "protector"}},
				"spells": {"cleric": {"cantrips": ["guidance", "sacred-flame", "spare-the-dying"], "prepared": ["bless", "cure-wounds",
					"guiding-bolt", "healing-word", "aid", "lesser-restoration"]},
					"magic-initiate": {"list": "cleric", "ability": "WIS", "cantrips": ["light", "thaumaturgy"], "prepared": ["sanctuary"]}},
				"armor": "chain-mail", "shield": true, "hp": 24, "ac": 18, "equipment": "Chain mail, shield, mace, holy symbol"},
			"srd-5.1": {"species": "dwarf", "lineage": "hill-dwarf", "background": "acolyte", "class": "cleric",
				"subclass": "life-domain", "level": 3, "method": "standard",
				"scores": {"STR": 14, "DEX": 8, "CON": 13, "INT": 10, "WIS": 15, "CHA": 12},
				"picks": {"1": {"skills": ["history", "medicine"]}},
				"spells": {"cleric": {"cantrips": ["guidance", "sacred-flame", "spare-the-dying"], "prepared": ["bless", "cure-wounds",
					"guiding-bolt", "healing-word", "aid", "lesser-restoration"]}},
				"armor": "chain-mail", "shield": true, "hp": 27, "ac": 18, "equipment": "Chain mail, shield, mace"}}},
		{"id": "tam-reedwhistle", "name": "Tam Reedwhistle", "sprite": SPRITES[3], "builds": {
			"srd-5.2.1": {"species": "halfling", "background": "criminal", "background_increases": {"DEX": 2, "CON": 1},
				"class": "rogue", "subclass": "thief", "level": 3, "method": "standard",
				"scores": {"STR": 8, "DEX": 15, "CON": 13, "INT": 12, "WIS": 10, "CHA": 14},
				"picks": {"1": {"skills": ["acrobatics", "perception", "persuasion", "investigation"], "expertise": ["stealth", "perception"],
					"weapon_mastery": ["dagger", "shortbow"], "rogue-thieves-cant": ["halfling"]}},
				"armor": "leather", "hp": 24, "ac": 14, "equipment": "Leather armor, two daggers, shortbow"},
			"srd-5.1": {"species": "halfling", "lineage": "lightfoot-halfling", "background": "acolyte", "class": "rogue",
				"subclass": "thief", "level": 3, "method": "standard",
				"scores": {"STR": 8, "DEX": 15, "CON": 13, "INT": 12, "WIS": 10, "CHA": 14},
				"picks": {"1": {"skills": ["acrobatics", "perception", "stealth", "investigation"], "expertise": ["stealth", "perception"]}},
				"armor": "leather", "hp": 21, "ac": 14, "equipment": "Leather armor, two daggers, shortbow"}}},
		{"id": "oskar-vell", "name": "Oskar Vell", "sprite": SPRITES[4], "builds": {
			"srd-5.2.1": {"species": "human", "background": "soldier", "background_increases": {"STR": 2, "CON": 1},
				"class": "barbarian", "subclass": "path-of-the-berserker", "level": 3, "method": "standard",
				"scores": {"STR": 15, "DEX": 14, "CON": 13, "INT": 8, "WIS": 12, "CHA": 10},
				"picks": {"1": {"skills": ["perception", "survival"], "weapon_mastery": ["greataxe", "handaxe"]},
					"3": {"barbarian-primal-knowledge": ["animal-handling"]}},
				"shield": true, "hp": 32, "ac": 16, "equipment": "Shield, handaxes"},
			"srd-5.1": {"species": "human", "background": "acolyte", "class": "barbarian", "subclass": "path-of-the-berserker",
				"level": 3, "method": "standard", "scores": {"STR": 15, "DEX": 14, "CON": 13, "INT": 8, "WIS": 12, "CHA": 10},
				"picks": {"1": {"skills": ["athletics", "perception"]}}, "shield": true, "hp": 32, "ac": 16,
				"equipment": "Shield, handaxes"}}},
	]}


static func _shipped(id: String) -> Dictionary:
	var parsed := JsonCodec.parse(FileAccess.get_file_as_string(CampaignTemplate.DIR.path_join(id).path_join(CampaignTemplate.FILE)))
	return (parsed["data"] as Dictionary).duplicate(true) if parsed["ok"] else {}


## Only the handouts and quests the kept encounters name.
static func _keep_refs(t: Dictionary, encs: Array) -> void:
	for key in ["handouts", "quests"]:
		var used := {}
		for e: Dictionary in encs:
			for id: Variant in e.get(key, []):
				used[str(id)] = true
		t[key] = (t.get(key, []) as Array).filter(func(x: Variant) -> bool: return used.has(str((x as Dictionary).get("id", ""))))


static func _write_json(path: String, data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(data, "  "))
	f.close()


static func _write_map(path: String, w: int, h: int) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color(0.45, 0.4, 0.3))
	img.save_jpg(path, 0.9)


static func _write_token(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	FileAccess.open(path.get_base_dir().path_join(CampaignTemplate.IGNORE_FILE), FileAccess.WRITE).close()
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	img.fill_rect(Rect2i(12, 12, 40, 40), Color(0.8, 0.6, 0.1))
	img.save_png(path)


static func _write_sprite(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var img := Image.create(24, 24, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.3, 0.5, 0.8))
	img.save_png(path)
