extends "res://tests/lib/campaign_checks.gd"

## Map import into campaigns: file names (chapter, number, title, variant words), a folder of images into chapters and
## encounters (variants, the gridded twin's detected grid, unique names across campaigns, V1-only keys in
## campaigns/config.json), map-pack folder layouts, and a map image or a library stand-in added to an encounter.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	_test_names()
	_test_import()
	_test_import_layouts()
	_test_add_map()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _test_names() -> void:
	section("import: file names → chapter, number, title, variant")
	var cases := {
		"Map 1.1 - Goblin Ambush (Gridded).jpg": {"chapter": 1, "number": 1, "title": "Goblin Ambush", "grid": "gridded"},
		"WWR_02_Crowfoot_Hideout_Gridless_30x20.png": {"code": "WWR", "number": 2, "title": "Crowfoot Hideout", "grid": "gridless", "dims": Vector2i(30, 20)},
		"Chapter 3 - Redthorn Hideout - Player.jpg": {"chapter": 3, "title": "Redthorn Hideout", "audience": "player"},
		"Pebbleford (Night).jpg": {"title": "Pebbleford", "label": "night"},
		"Pebbleford - Night.jpg": {"title": "Pebbleford", "label": "night"},
		"Silent Night.jpg": {"title": "Silent Night", "label": ""},
		"2-3 Wave Hollow Cave DM.jpg": {"chapter": 2, "number": 3, "title": "Wave Hollow Cave", "audience": "dm"},
		"IMG_20260101_1234.jpg": {"title": "IMG 20260101 1234"},
		"Crowfoot Hideout - Player Version.jpg": {"title": "Crowfoot Hideout", "audience": "player"},
		"Crowfoot Hideout (Player Version).jpg": {"title": "Crowfoot Hideout", "audience": "player"},
		"Crowfoot Hideout - DM Version.jpg": {"title": "Crowfoot Hideout", "audience": "dm"},
		"Crowfoot Hideout DM Map.jpg": {"title": "Crowfoot Hideout", "audience": "dm"},
		"Lair - Dungeon Master's Version.jpg": {"title": "Lair", "audience": "dm"},
		"The Grid Room.jpg": {"title": "The Grid Room", "grid": ""},
		"Dungeon Master's Lair.jpg": {"title": "Dungeon Master's Lair", "audience": ""},
		"Tavern_Day_NoGrid_30x20.jpg": {"title": "Tavern Day", "grid": "gridless", "dims": Vector2i(30, 20)},
		"Crowfoot Hideout Gridded Night.jpg": {"title": "Crowfoot Hideout Night", "grid": "gridded", "label": ""},
		"Gridded - Crowfoot Hideout.jpg": {"title": "Crowfoot Hideout", "grid": "gridded"},
		"[No Grid] Crowfoot Hideout.jpg": {"title": "Crowfoot Hideout", "grid": "gridless"},
		"Goblin–Ambush (Dawn).jpg": {"title": "Goblin–Ambush", "label": "dawn"},
	}
	for f: String in cases:
		var p := CampaignImport.parse_name(f)
		var want: Dictionary = cases[f]
		var ok := true
		for k: String in want:
			if str(p[k]) != str(want[k]):
				ok = false
		check(ok, "%s → %s" % [f, JSON.stringify(want)] if ok else "%s → %s (got %s)" % [f, JSON.stringify(want), JSON.stringify(p)])


func _test_import() -> void:
	section("import: a folder of images into chapters and encounters")
	var base := _use_base("import")
	var src := sandbox_abs("import_src")
	var ch1 := src.path_join("Chapter 1 - Goblin Trails")
	_map_png(ch1.path_join("Map 1.1 - Goblin Ambush (Gridded).jpg"), 640, 448, 32.0)
	_map_png(ch1.path_join("Map 1.1 - Goblin Ambush (Gridless).jpg"), 640, 448, 0.0)
	_map_png(ch1.path_join("Map 1.1 - Goblin Ambush (Player).jpg"), 640, 448, 0.0, 3, Color(0.8, 0.9, 1.0))
	_map_png(ch1.path_join("Map 1.2 - Crowfoot Hideout - 30x20.png"), 600, 400, 0.0, 5)
	_map_png(src.path_join("Pebbleford.jpg"), 512, 384, 0.0, 7)
	_map_png(src.path_join("Pebbleford Night.jpg"), 512, 384, 0.0, 8, Color(0.5, 0.5, 0.8))
	_map_png(src.path_join("Silent Night.jpg"), 300, 300, 0.0, 9)
	Fixture.write_png(src.path_join("icon.png"), 64, Color.RED)
	write_text(src.path_join("readme.txt"), "not a map")
	var scan := CampaignImport.scan_folder(src)
	var groups: Array = scan["groups"]
	check(scan["error"] == "" and groups.size() == 4, "4 encounters from 7 images (%d)" % groups.size())
	check((scan["skipped"] as Array).size() == 1 and str(scan["skipped"][0]["why"]).contains("too small"), "the icon is skipped as too small")
	var g1: Dictionary = groups[0]
	check(g1["chapter_title"] == "Goblin Trails" and g1["chapter_number"] == 1 and g1["number"] == 1 and g1["title"] == "Goblin Ambush",
		"the subfolder names the chapter, the file name the number and title")
	check(str(g1["main"]).ends_with("(Gridless).jpg") and str(g1["gridded"]).ends_with("(Gridded).jpg")
		and str(g1["player"]).ends_with("(Player).jpg") and (g1["variants"] as Array).size() == 1,
		"gridless is the map, the gridded twin a variant used for the grid, the player version apart")
	var g2: Dictionary = groups[1]
	check(g2["title"] == "Crowfoot Hideout" and g2["dims"] == Vector2i(30, 20) and g2["number"] == 2, "\"30x20\" is the grid hint (V1's rule)")
	var g3: Dictionary = groups[2]
	var g4: Dictionary = groups[3]
	check(g3["title"] == "Pebbleford" and (g3["variants"] as Array).size() == 1 and g3["variants"][0]["label"] == "night"
		and g4["title"] == "Silent Night" and g3["chapter_key"] == "", "a bare \"Night\" is a variant next to its plain twin only")
	check((scan["chapters"] as Array).size() == 2, "two chapters: the folder's and the loose files'")
	# grid detection on the gridded twin, scaled to the gridless map
	var source := CampaignImport.detection_source(g1)
	check(str(source["image"]) == g1["gridded"], "the detection reads the gridded twin")
	var cal := MapCalibration.detect_job(source["image"], source["px"], CampaignImport.hint_for(g1), sandbox_abs("grid_cache"))
	check(cal.get("source") == "detected" and int(cal["cols"]) == 20 and int(cal["rows"]) == 14 and absf(float(cal["cell_px"]) - 32.0) < 0.5,
		"GridDetector finds the 32 px grid: 20 × 14 (%s)" % MapCalibration.describe(cal))
	var dir := CampaignStore.create_campaign({"title": "Witchwood Road", "code": "WWR"})
	g1["chapter_title"] = "Goblin Trails"
	g1["cal"] = cal
	g2["chapter_title"] = "Goblin Trails"
	g3["chapter_title"] = "Pebbleford"
	var res := CampaignImport.run(dir, [g1, g2, g3], {"kind": "map-pack", "code": "WWR"})
	check(res["ok"] and (res["encounters"] as Array).size() == 3 and res["chapters_added"] == 2 and res["maps"] == 6,
		"3 encounters in 2 new chapters, 6 images copied (%s)" % JSON.stringify(res))
	var e1: String = res["encounters"][0]
	check(e1 == dir.path_join("01 Goblin Trails/01 Goblin Ambush"), "folders \"01 Goblin Trails/01 Goblin Ambush\"")
	var ej := _json(e1.path_join("encounter.json"))
	check(ej["map"] == "WWR 1.1 Goblin Ambush.jpg" and ej["player_map"] == "WWR 1.1 Goblin Ambush.player.jpg"
		and ej["variants"] == [{"file": "WWR 1.1 Goblin Ambush (gridded).jpg", "label": "gridded"}],
		"unique names \"CODE c.e Title\", the player version as <stem>.player.<ext>, the variant labelled")
	check(ej["rights"] == "third-party-private" and ej["map_source"] == {"kind": "map-pack", "file": "Map 1.1 - Goblin Ambush (Gridless).jpg"},
		"a bought map pack is private (rights) and its source is noted")
	for f in ["WWR 1.1 Goblin Ambush.jpg", "WWR 1.1 Goblin Ambush.player.jpg", "WWR 1.1 Goblin Ambush (gridded).jpg"]:
		check(FileAccess.file_exists(e1.path_join(f)), "copied: " + f)
	check(FileAccess.file_exists(ch1.path_join("Map 1.1 - Goblin Ambush (Gridless).jpg")), "the source files stay where they were")
	var adv := _json(base.path_join("campaigns/config.json"))
	check_eq(adv.keys(), ["maps"], "campaigns/config.json holds V1 keys only")
	var main_entry: Dictionary = adv["maps"]["WWR 1.1 Goblin Ambush.jpg"]
	check(main_entry["w"] == 20 and main_entry["h"] == 14 and main_entry["scale"] == 1.0
		and main_entry["scan_data"]["v2_grid"]["source"] == "detected" and main_entry.keys() == ["w", "h", "scale", "scan_data"],
		"the main map is registered with the detected grid as scan_data.v2_grid, in V1's key order")
	check(adv["maps"]["WWR 1.1 Goblin Ambush (gridded).jpg"]["w"] == 20 and adv["maps"]["WWR 1.1 Goblin Ambush.player.jpg"]["w"] == 20,
		"the same-size variant and the player version share the grid (registered, so V1 lists them as maps)")
	var e2: String = res["encounters"][1]
	check(FileAccess.file_exists(e2.path_join("WWR 1.2 Crowfoot Hideout - 30x20.png")) and adv["maps"]["WWR 1.2 Crowfoot Hideout - 30x20.png"]["w"] == 30
		and not adv["maps"]["WWR 1.2 Crowfoot Hideout - 30x20.png"]["scan_data"].has("v2_grid"),
		"no detection: the file name's 30 × 20 is kept in the name and the entry, nothing claims to be checked")
	var m := _json(dir.path_join("campaign.json"))
	check((m["chapters"] as Array).size() == 2 and m["chapters"][0]["encounters"] == ["01 Goblin Ambush", "02 Crowfoot Hideout"],
		"campaign.json lists the new chapters and encounters")
	var again := CampaignImport.run(dir, [g1], {"kind": "own", "code": "WWR"})
	var e_again := _json(str(again["encounters"][0]).path_join("encounter.json"))
	check(again["ok"] and e_again["map"] == "WWR 1.3 Goblin Ambush.jpg" and e_again["rights"] == "own",
		"importing again adds encounter 1.3; own maps are not private (rights own)")
	var other := CampaignStore.create_campaign({"title": "Other", "code": "WWR"})
	var third := CampaignImport.run(other, [g1], {"kind": "map-pack", "code": "WWR"})
	check(third["ok"] and _json(str(third["encounters"][0]).path_join("encounter.json"))["map"] == "WWR 1.1 Goblin Ambush (2).jpg",
		"a name another campaign uses gets \" (2)\": maps{} is keyed by file name across campaigns/")
	var lone := g2.duplicate()
	lone["chapter_title"] = "Wave Hollow Cave"
	lone["chapter_number"] = 3
	var later := CampaignStore.create_campaign({"title": "Third"})
	var res3 := CampaignImport.run(later, [lone], {"code": "WWR"})
	check(res3["ok"] and str(res3["encounters"][0]).ends_with("/03 Wave Hollow Cave/02 Crowfoot Hideout")
		and _json(str(res3["encounters"][0]).path_join("encounter.json"))["map"] == "WWR 3.2 Crowfoot Hideout - 30x20.png",
		"the book's numbers name the folders when they are free: chapter 3, map 2 (%s)" % str(res3["encounters"][0]).get_file())
	check(CampaignImport.scan_folder(dir)["error"] != "", "a folder inside campaigns/ is refused as a source")


## [file: what] of [param g]'s files relative to [param src].
func _roles(g: Dictionary, src: String) -> Dictionary:
	var rel := func(p: String) -> String: return p.replace(src + "/", "")
	return {"main": rel.call(str(g["main"])), "gridded": rel.call(str(g["gridded"])), "player": rel.call(str(g["player"])),
		"variants": (g["variants"] as Array).map(func(v: Dictionary) -> String: return "%s (%s)" % [rel.call(str(v["path"])), v["label"]])}


func _layout(name: String, files: Array) -> Dictionary:
	var src := sandbox_abs("layouts").path_join(name)
	for f: String in files:
		_map_png(src.path_join(f), 320, 256, 0.0)
	var scan := CampaignImport.scan_folder(src)
	scan["src"] = src
	return scan


func _test_import_layouts() -> void:
	section("import: map-pack folder layouts (variant folders, day / night, player and DM versions)")
	var s := _layout("grid_folders", ["Gridded/Crowfoot Hideout.jpg", "Gridless/Crowfoot Hideout.jpg", "Gridded/Pebbleford.jpg",
		"Gridless/Pebbleford.jpg"])
	var gs: Array = s["groups"]
	check(gs.size() == 2 and (s["chapters"] as Array).size() == 1 and gs[0]["title"] == "Crowfoot Hideout" and gs[0]["chapter_title"] == ""
		and gs[1]["title"] == "Pebbleford", "Gridded/ and Gridless/ folders: 2 encounters, no chapter named \"Gridded\" (%d)" % gs.size())
	check_eq(_roles(gs[0], s["src"]), {"main": "Gridless/Crowfoot Hideout.jpg", "gridded": "Gridded/Crowfoot Hideout.jpg", "player": "",
		"variants": ["Gridded/Crowfoot Hideout.jpg (gridded)"]}, "…the gridless file is the map, the gridded one its twin")
	check(str(CampaignImport.detection_source(gs[0])["image"]).ends_with("Gridded/Crowfoot Hideout.jpg"),
		"…and the grid detection reads the gridded twin")
	s = _layout("chapter_grid", ["Chapter 1/Gridded/Crowfoot Hideout.jpg", "Chapter 1/Gridless/Crowfoot Hideout.jpg",
		"Chapter 2 (Gridded)/Wave Hollow Cave.jpg", "Chapter 2 (Gridless)/Wave Hollow Cave.jpg"])
	gs = s["groups"]
	check(gs.size() == 2 and gs[0]["chapter_title"] == "Chapter 1" and gs[0]["chapter_number"] == 1 and str(gs[0]["gridded"]).contains("/Gridded/")
		and gs[1]["chapter_title"] == "Chapter 2" and str(gs[1]["main"]).contains("(Gridless)"),
		"\"Chapter 1/Gridded/\" and \"Chapter 2 (Gridless)/\": one encounter per map in its chapter")
	s = _layout("day_night", ["Tavern_Day_Grid_30x20.jpg", "Tavern_Day_NoGrid_30x20.jpg", "Tavern_Night_Grid_30x20.jpg",
		"Tavern_Night_NoGrid_30x20.jpg", "Silent Night.jpg"])
	gs = s["groups"]
	check(gs.size() == 2 and gs[1]["title"] == "Tavern" and gs[1]["dims"] == Vector2i(30, 20), "day and night without a plain twin: one Tavern (%d)" % gs.size())
	check_eq(_roles(gs[1], s["src"]), {"main": "Tavern_Day_NoGrid_30x20.jpg", "gridded": "Tavern_Day_Grid_30x20.jpg", "player": "",
		"variants": ["Tavern_Night_NoGrid_30x20.jpg (night)", "Tavern_Day_Grid_30x20.jpg (gridded)", "Tavern_Night_Grid_30x20.jpg (night gridded)"]},
		"…variants named by what differs from the map")
	check(gs[0]["title"] == "Silent Night" and (gs[0]["variants"] as Array).is_empty(), "\"Silent Night\" alone stays a title")
	s = _layout("versions", ["Crowfoot Hideout - DM Version.jpg", "Crowfoot Hideout - Player Version.jpg", "Castle.jpg",
		"Castle DM.jpg", "Castle - Players.jpg"])
	gs = s["groups"]
	check(gs.size() == 2, "\"X - DM Version\" and \"X - Player Version\" are one encounter (%d)" % gs.size())
	check_eq(_roles(gs[1], s["src"]), {"main": "Crowfoot Hideout - DM Version.jpg", "gridded": "", "player": "Crowfoot Hideout - Player Version.jpg",
		"variants": []}, "…the DM's version is the map, the player version apart")
	check_eq(_roles(gs[0], s["src"]), {"main": "Castle.jpg", "gridded": "", "player": "Castle - Players.jpg", "variants": ["Castle DM.jpg (dm)"]},
		"a plain map comes before the DM's keyed one")
	s = _layout("audience_folders", ["DM/Keep.jpg", "Player/Keep.jpg", "Day/Inn.jpg", "Night/Inn.jpg", "Maps/Gridded Maps/Mill.jpg",
		"Maps/Gridless Maps/Mill.jpg"])
	gs = s["groups"]
	check(gs.size() == 3 and (s["chapters"] as Array).size() == 1, "DM/, Player/, Day/, Night/, Maps/Gridded Maps/ folders name no chapter (%d)" % gs.size())
	var by_title := {}
	for g: Dictionary in gs:
		by_title[g["title"]] = _roles(g, s["src"])
	check(by_title.get("Keep", {}).get("player") == "Player/Keep.jpg" and by_title.get("Inn", {}).get("variants") == ["Night/Inn.jpg (night)"]
		and by_title.get("Mill", {}).get("gridded") == "Maps/Gridded Maps/Mill.jpg", "…they set the player version, the night variant, the gridded twin")
	s = _layout("encounter_folders", ["Crowfoot Hideout/DM.jpg", "Crowfoot Hideout/Player.jpg", "Chapter 2/03 Redthorn Hideout/Gridded.jpg",
		"Chapter 2/03 Redthorn Hideout/Gridless.jpg"])
	gs = s["groups"]
	check(gs.size() == 2 and gs[0]["title"] == "Redthorn Hideout" and gs[0]["chapter_title"] == "Chapter 2" and gs[0]["number"] == 3
		and gs[1]["title"] == "Crowfoot Hideout" and gs[1]["chapter_title"] == "" and str(gs[1]["player"]).ends_with("Player.jpg"),
		"files named by variant words only take their folder's title (and number)")
	_use_base("layouts_run")
	var dir := CampaignStore.create_campaign({"title": "Layouts", "code": "LY"})
	var res := CampaignImport.run(dir, _layout("grid_folders", [])["groups"], {"code": "LY"})
	var e1 := _json(str(res["encounters"][0]).path_join("encounter.json"))
	check(res["ok"] and (res["encounters"] as Array).size() == 2 and res["chapters_added"] == 1 and res["maps"] == 4
		and e1["map"] == "LY 1.1 Crowfoot Hideout.jpg" and e1["variants"] == [{"file": "LY 1.1 Crowfoot Hideout (gridded).jpg", "label": "gridded"}],
		"imported: 2 encounters in one chapter, each with its gridded variant (%s)" % JSON.stringify(res))


func _test_add_map() -> void:
	section("a map image or a library stand-in added to an encounter")
	var base := _use_base("addmap")
	var dir := CampaignStore.create_campaign({"title": "A", "code": "A"})
	var ch := CampaignStore.add_chapter(dir, "One")
	var enc_dir := CampaignStore.add_encounter(dir, ch, "Bridge")
	var photo := sandbox_abs("addmap_src/IMG_0042.jpg")
	_map_png(photo, 512, 384, 0.0)
	var res := CampaignImport.add_map(_enc(dir, ch, enc_dir.get_file()), photo, "A", "added", {}, {"file": "IMG_0042.jpg"})
	var e := _json(enc_dir.path_join("encounter.json"))
	check(res["ok"] and res["file"] == "A 1.1 Bridge.jpg" and e["map"] == "A 1.1 Bridge.jpg" and e["map_source"] == {"file": "IMG_0042.jpg"}
		and FileAccess.file_exists(enc_dir.path_join("A 1.1 Bridge.jpg")), "the first image becomes the encounter's map (%s)" % res["file"])
	var adv := _json(base.path_join("campaigns/config.json"))
	check(adv["maps"]["A 1.1 Bridge.jpg"] == {"w": 20, "h": 15, "scale": 1.0, "scan_data": {}}, "registered with V1's 20 columns")
	# a stand-in from the library keeps the library's grid
	var lib := base.path_join("map_library/Forest")
	_map_png(lib.path_join("Mana Tree.jpg"), 400, 400, 0.0)
	var cal := MapCalibration.lattice(25.0, Vector2.ZERO, Vector2(400, 400))
	var entry := {"w": 16, "h": 16, "scale": 1.0, "scan_data": {"v2_grid": MapCalibration.to_saved(cal)}, "living": {"preset": "forest"}}
	res = CampaignImport.add_map(_enc(dir, ch, enc_dir.get_file()), lib.path_join("Mana Tree.jpg"), "A", "stand-in", entry,
		{"kind": "library", "file": "Forest/Mana Tree.jpg"})
	e = _json(enc_dir.path_join("encounter.json"))
	adv = _json(base.path_join("campaigns/config.json"))
	check(res["ok"] and res["file"] == "A 1.1 Bridge (stand-in).jpg" and e["map"] == "A 1.1 Bridge.jpg"
		and e["variants"] == [{"file": "A 1.1 Bridge (stand-in).jpg", "label": "stand-in"}], "a second map is a variant")
	check(adv["maps"]["A 1.1 Bridge (stand-in).jpg"]["w"] == 16 and adv["maps"]["A 1.1 Bridge (stand-in).jpg"]["scan_data"]["v2_grid"]["cell_px"] == 25.0
		and FileAccess.file_exists(lib.path_join("Mana Tree.jpg")), "the library's grid comes along; the library map stays")
	check_eq(adv["maps"]["A 1.1 Bridge (stand-in).jpg"].keys(), ["w", "h", "scale", "scan_data"],
		"…with V1's keys only: the library entry's \"living\" stays behind (V1's launcher rewrites campaigns/config.json)")
	Fixture.write_bytes(lib.path_join("Loop.mp4"), Fixture.fake_mp4())
	_map_png(lib.path_join("Loop.poster.jpg"), 320, 256, 0.0)
	res = CampaignImport.add_map(_enc(dir, ch, enc_dir.get_file()), lib.path_join("Loop.mp4"), "A", "animated")
	check(res["ok"] and FileAccess.file_exists(enc_dir.path_join("A 1.1 Bridge (animated).mp4"))
		and FileAccess.file_exists(enc_dir.path_join("A 1.1 Bridge (animated).poster.jpg")), "an animated map comes with its poster")
	write_text(sandbox_abs("addmap_src/notes.txt"), "x")
	check(not CampaignImport.add_map(_enc(dir, ch, enc_dir.get_file()), sandbox_abs("addmap_src/notes.txt"), "A")["ok"], "a text file is refused")
