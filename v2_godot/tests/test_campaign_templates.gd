extends "res://tests/lib/campaign_checks.gd"

## Ready-made campaigns: the templates against the SRD data and the DM's library, the encounter math, installing into a
## sandbox BASE, and the installed encounters at the table (template_suite.gd).

const SUITE := "res://tests/suites/template_suite.gd"

var library := ""
## Template id -> TemplateCheck.check() result.
var checked := {}
## Template id -> its TemplateInstaller.install() result.
var installed_dirs := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	library = asset_file("map_library")
	_test_balance()
	_test_party_math()
	_test_generic_token()
	_test_format()
	_test_mentions()
	if _have_library():
		_test_templates()
		var base := _test_install()
		_test_prelude_and_language()
		if base != "":
			await run_suite(SUITE)
		_test_store_off()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


## Preludes added to a campaign installed without one, and the table reading a campaign in another language.
func _test_prelude_and_language() -> void:
	section("preludes and the campaign's language")
	var t: Dictionary = CampaignTemplate.load_template("bones-of-xibalba")["data"]
	var sl: Dictionary = CampaignTemplate.load_template("bones-of-xibalba", "sl")["data"]
	check(t["prelude"]["title"] == "Greenstep" and sl["prelude"]["read_aloud"][0]["text"].begins_with("Greenstep stoji"),
		"the prelude and its translation")
	for id in CampaignTemplate.ids():
		if CampaignTemplate.is_private(id):
			continue
		var tt: Dictionary = CampaignTemplate.load_template(id)["data"]
		var st: Dictionary = CampaignTemplate.load_template(id, "sl")["data"]
		check(tt.get("prelude") is Dictionary and (st["prelude"]["read_aloud"] as Array).size() == (tt["prelude"]["read_aloud"] as Array).size()
			and st["prelude"]["read_aloud"][0]["text"] != tt["prelude"]["read_aloud"][0]["text"], "%s has a prelude in both languages" % id)

	# an old install: the template without its prelude, in Slovenian, no language recorded
	var old_t: Dictionary = sl.duplicate(true)
	old_t.erase("prelude")
	var old := TemplateInstaller.install(old_t, {"title": "Old Bones"})
	var dir := str(old["dir"])
	var block: Dictionary = CampaignStore.load_campaign(dir)["data"]["template"]
	block.erase("language")
	CampaignStore.update_campaign(dir, {"template": block})
	check(old["ok"] and str(old["prelude"]) == "" and CampaignLanguage.installed(dir) == "sl",
		"an old install without a prelude; its language found by its encounters' titles")
	var first := CampaignScanner.encounters(CampaignScanner.scan(dir))[0]
	var r := TemplateInstaller.add_prelude(dir)
	var all := CampaignScanner.encounters(CampaignScanner.scan(dir))
	check(r["ok"] and r["added"] and all.size() == CampaignTemplate.encounters(t).size() + 1 and CampaignStore.is_scene(all[0]["data"])
		and all[0]["title"] == "Greenstep" and all[0]["data"]["read_aloud"] == sl["prelude"]["read_aloud"]
		and all[0]["data"]["next"] == [first["id"]] and all[1]["id"] == first["id"],
		"add_prelude: the Slovenian prelude before the first map, leading on to it (%s)" % [r])
	check(str(all[1]["data"]["notes"]) == str(first["data"]["notes"]) and CampaignLanguage.installed(dir) == "sl"
		and CampaignStore.load_campaign(dir)["data"]["template"]["language"] == "sl", "the rest is untouched; the language is recorded")
	var again := TemplateInstaller.add_prelude(dir)
	check(again["ok"] and not again["added"] and CampaignScanner.encounters(CampaignScanner.scan(dir)).size() == all.size(),
		"a second time adds nothing")

	# the table reads it in English: unchanged texts come from the template, the DM's own stay
	check(CampaignLanguage.languages(dir) == PackedStringArray(["en", "sl"]) and CampaignLanguage.current(dir) == "sl", "en and sl; read in sl")
	var stair: Dictionary = all[1]
	var mine: Array = (stair["data"]["read_aloud"] as Array).duplicate(true)
	mine.append({"title": "Moje", "text": "Svoje besedilo."})
	CampaignStore.update_encounter(str(stair["path"]), {"read_aloud": mine})
	check(CampaignLanguage.set_language(dir, "en") == OK and CampaignLanguage.current(dir) == "en", "switched to English")
	var data: Dictionary = CampaignStore.load_encounter(str(stair["path"]))["data"]
	var en_texts := CampaignLanguage.read_aloud(dir, data)
	check(en_texts[0]["text"] == t["chapters"][0]["encounters"][0]["read_aloud"][0]["text"] and en_texts[1]["text"] == "Svoje besedilo.",
		"the template's text in English, the DM's own one as written (%s)" % [en_texts])
	var pre_texts := CampaignLanguage.read_aloud(dir, CampaignStore.load_encounter(str(all[0]["path"]))["data"])
	check(pre_texts[1]["text"] == t["prelude"]["read_aloud"][1]["text"], "the prelude too")
	CampaignLanguage.set_language(dir, "sl")
	check(CampaignLanguage.read_aloud(dir, data)[0]["text"] == sl["chapters"][0]["encounters"][0]["read_aloud"][0]["text"], "and back")
	var panel := StoryPanel.new()
	root.add_child(panel)
	var picked := []
	panel.language_changed = func(l: String) -> void: picked.append(l)
	panel.show_context({"dir": dir, "title": "Old Bones", "enc_dir": str(stair["path"]), "enc_id": str(stair["id"]),
		"enc_title": str(stair["title"]), "from": "map"}, "")
	panel.refresh()
	check(panel.language_pick.visible and panel.language_pick.item_count == 2
		and str(panel.language_pick.get_item_metadata(panel.language_pick.selected)) == "sl", "📖 Story: the language picker, on Slovenščina")
	var labels := func() -> PackedStringArray:
		var out := PackedStringArray()
		for l: Label in panel.read_box.find_children("", "Label", true, false):
			out.append(l.text)
		return out
	check(sl["chapters"][0]["encounters"][0]["read_aloud"][0]["text"] in labels.call(), "its texts in Slovenian")
	panel.language_pick.select(0)
	panel.language_pick.item_selected.emit(0)
	check(picked == ["en"] and CampaignLanguage.current(dir) == "en"
		and t["chapters"][0]["encounters"][0]["read_aloud"][0]["text"] in labels.call() and "Svoje besedilo." in labels.call(),
		"picking English: saved, the AI DM told, the texts in English with the DM's own kept")
	panel.queue_free()
	CampaignLanguage.set_language(dir, "sl")
	var fresh := TemplateInstaller.install("the-amber-warrens", {"title": "Fresh Warrens", "language": "sl"})
	check(fresh["ok"] and CampaignStore.load_campaign(str(fresh["dir"]))["data"]["template"]["language"] == "sl"
		and CampaignLanguage.installed(str(fresh["dir"])) == "sl" and str(fresh["prelude"]) != "", "a new install records its language and has its prelude")
	check(CampaignLanguage.languages(sandbox_abs("nowhere")).is_empty()
		and CampaignLanguage.read_aloud("", {"read_aloud": [{"text": "x"}]})[0]["text"] == "x", "no template: no languages, the texts as they are")


func _have_library() -> bool:
	if DirAccess.dir_exists_absolute(library.path_join("Forest")):
		return true
	skip("the DM's map_library is not next to the project: the templates' maps were not checked or installed")
	return false


func _test_balance() -> void:
	section("encounter math: the 2024 XP budget and the 2014 thresholds")
	check_eq(TemplateBalance.BUDGET_2024[1], [50, 75, 100], "2024 budget, level 1: Low 50, Moderate 75, High 100 per character")
	check_eq(TemplateBalance.BUDGET_2024[5], [500, 750, 1100], "…level 5: 500 / 750 / 1,100")
	check_eq(TemplateBalance.BUDGET_2024[20], [6400, 13200, 22000], "…level 20: 6,400 / 13,200 / 22,000")
	var ex1 := TemplateBalance.evaluate([{"name": "Bugbear Warrior", "xp": 200, "count": 1}], 1, 4, "2024")
	check(ex1["xp"] == 200 and ex1["band"] == "low" and ex1["limits"] == [200, 300, 400],
		"the SRD's example: one Bugbear Warrior is a low-difficulty fight for four level 1 characters (%s)" % ex1["text"])
	var ex2 := TemplateBalance.evaluate([{"name": "Druid", "xp": 450, "count": 2}, {"name": "Stirge", "xp": 25, "count": 9}], 3, 5, "2024")
	check(ex2["xp"] == 1125 and ex2["band"] == "moderate", "…two Druids and nine Stirges: moderate for five level 3 characters")
	check(TemplateBalance.evaluate([{"name": "X", "xp": 2000, "count": 1}], 1, 4, "2024")["band"] == "beyond high",
		"more than the High budget is named as such")
	for row: Array in [[1, 4, 1.0], [2, 4, 1.5], [3, 4, 2.0], [6, 4, 2.0], [7, 4, 2.5], [11, 4, 3.0], [15, 4, 4.0],
			[1, 2, 1.5], [4, 2, 2.5], [2, 6, 1.0], [1, 6, 0.5], [20, 1, 5.0]]:
		check(is_equal_approx(TemplateBalance.multiplier_2014(row[0], row[1]), row[2]),
			"2014 multiplier: %d monsters, party of %d → ×%s" % [row[0], row[1], str(row[2])])
	var r14 := TemplateBalance.evaluate([{"name": "Goblin", "xp": 50, "count": 4}], 1, 4, "2014")
	check(r14["adjusted"] == 400 and r14["band"] == "deadly" and r14["limits"] == [100, 200, 300, 400]
		and str(r14["text"]).contains("× 2 for 4 monsters"), "2014: four goblins against four level 1 characters: 200 XP × 2 = 400, deadly")
	check(TemplateBalance.matches(TemplateBalance.evaluate([{"name": "W", "xp": 50, "count": 5}], 1, 4, "2024"), "moderate")
		and not TemplateBalance.matches(TemplateBalance.evaluate([{"name": "W", "xp": 50, "count": 1}], 1, 4, "2024"), "low"),
		"a target band is met only by a fight that spends it (one wolf is no 'low' fight for four)")
	var hard := TemplateBalance.evaluate([{"name": "W", "xp": 700, "count": 1}, {"name": "M", "xp": 25, "count": 2}], 3, 4, "2014")
	var deadly := TemplateBalance.evaluate([{"name": "H", "xp": 700, "count": 1}, {"name": "T", "xp": 450, "count": 1}], 3, 4, "2014")
	var too_much := TemplateBalance.evaluate([{"name": "O", "xp": 1800, "count": 2}], 3, 4, "2014")
	check(TemplateBalance.matches(hard, "moderate") and TemplateBalance.matches(deadly, "high") and not TemplateBalance.matches(too_much, "high"),
		"2014: moderate is the Hard band, high the Deadly band up to half again its threshold (%d, %d, %d adjusted XP)" % [
		hard["adjusted"], deadly["adjusted"], too_much["adjusted"]])
	check(TemplateBalance.format_number(1234567) == "1,234,567" and TemplateBalance.share(250, 4) == 62, "numbers: 1,234,567; 250 XP shared by 4 = 62")


func _test_party_math() -> void:
	section("encounter math: other party sizes")
	check(TemplateBalance.band_range(3, 4, "2024", "moderate") == Vector2i(601, 900)
		and TemplateBalance.band_range(3, 4, "2024", "low") == Vector2i(301, 600)
		and TemplateBalance.band_range(3, 4, "2014", "high") == Vector2i(1600, 2400)
		and TemplateBalance.band_range(3, 4, "2014", "moderate") == Vector2i(900, 1599),
		"each band as a range of (adjusted) XP")
	var snake := {"name": "Snake", "xp": 450, "count": 1, "min": 1, "max": 1}
	var cats := {"name": "Panther", "xp": 50, "count": 4, "min": 2, "max": 7}
	var three := TemplateBalance.fit([snake, cats], 3, 3, 4, "2024", "moderate")
	var five := TemplateBalance.fit([snake, cats], 3, 5, 4, "2024", "moderate")
	var four := TemplateBalance.fit([snake, cats], 3, 4, 4, "2024", "moderate")
	check(Array(three["counts"]) == [1, 2] and Array(five["counts"]) == [1, 7] and Array(four["counts"]) == [1, 4]
		and three["exact"] and five["exact"], "a snake and four panthers: two panthers for 3 characters, seven for 5, as written for 4")
	var pack := [{"name": "Greymuzzle", "xp": 50, "count": 1, "min": 1, "max": 1}, {"name": "Wolf", "xp": 50, "count": 2, "min": 1, "max": 4}]
	var wolves := TemplateBalance.fit(pack, 1, 3, 4, "2014", "moderate")
	check(not wolves["exact"] and TemplateBalance.steps_off(wolves["result"], "moderate") == 1
		and TemplateBalance.band_label(wolves["result"]) == "Deadly",
		"2014 at level 1: no wolf pack is Hard for three, the nearest one is taken and named (%s)" % wolves["result"]["text"])
	var big := TemplateBalance.evaluate([{"name": "O", "xp": 1800, "count": 2}], 3, 4, "2014")
	check(TemplateBalance.band_label(big) == "beyond Deadly" and TemplateBalance.steps_off(big, "high") == 1
		and TemplateBalance.band_label(TemplateBalance.evaluate([{"name": "W", "xp": 50, "count": 1}], 1, 4, "2024")) == "Trivial",
		"past half again the Deadly threshold, or under half the Low budget, is a step off")
	var jaguar: Dictionary = CampaignTemplate.encounters(CampaignTemplate.load_template("bones-of-xibalba")["data"])[0]["data"]
	var db := RulesDB.load_ruleset("srd-5.2.1", "-")
	var by_size := {}
	for n in [3, 4, 5]:
		var r := CampaignTemplate.groups_for_party(jaguar, "srd-5.2.1", db, n, 4)
		by_size[n] = r
	var cells5: Array = by_size[5]["groups"][1]["cells"]
	check(int(by_size[3]["groups"][1]["count"]) == 2 and int(by_size[5]["groups"][1]["count"]) == 7 and cells5.size() == 7
		and cells5.slice(0, 4) == (jaguar["monsters"][1]["positions"] as Array).slice(0, 4).map(func(p: Array) -> Vector2i: return Vector2i(p[0], p[1]))
		and by_size[3]["exact"] and by_size[5]["exact"], "the Jaguar Stair for 3 and 5 characters: 2 and 7 jaguars, the extra ones on the spare cells")
	var t: Dictionary = CampaignTemplate.load_template("bones-of-xibalba")["data"]
	check(CampaignTemplate.party_size_line(t, jaguar, "srd-5.2.1", db) == "Party size — 3: Jaguar ×2 · 4: as written · 5: Jaguar ×7.",
		"the notes' line for other party sizes")
	check(CampaignTemplate.party_range(t) == Vector2i(3, 5) and CampaignTemplate.party_range({}) == Vector2i(4, 4),
		"party sizes: the template's range, else the written party")


func _test_mentions() -> void:
	section("the texts match the creatures placed in every ruleset")
	check(TemplateCheck.plural("Watchman") == "Watchmen" and TemplateCheck.plural("Wolf") == "Wolves"
		and TemplateCheck.plural("Mummy") == "Mummies" and TemplateCheck.plural("Swarm of Insects") == "Swarms of Insects"
		and TemplateCheck.plural("Human") == "Humans" and TemplateCheck.plural("Merrow") == "Merrows", "plurals of creature names")
	var squire := {"label": "Empty Squire", "monster": {"name": "Animated Armor"}, "count": 2, "names": PackedStringArray()}
	var dog := {"label": "Mastiff", "monster": {"name": "Mastiff"}, "count": 1, "names": PackedStringArray(["Pike", "Ash"])}
	var singer := {"label": "Choir Singer", "monster": {"name": "Cultist"}, "count": 0, "names": PackedStringArray()}
	var errors := PackedStringArray()
	TemplateCheck.check_mentions(PackedStringArray(["The knight calls the two Empty Squires.", "The dogs are Pike and Ash."]),
		{"srd-5.2.1": [squire, dog], "srd-5.1": [squire.merged({"count": 1}, true), dog]}, "x", errors)
	check(errors.size() == 2 and str(errors).contains("two Empty Squires") and str(errors).contains("places 1") and str(errors).contains("Ash"),
		"a number that is not the count in one ruleset, and a named creature that is not placed, are errors, once each (%s)" % "; ".join(errors))
	errors = PackedStringArray()
	TemplateCheck.check_mentions(PackedStringArray(["The Choir singers keep singing; a wolf howls."]), {"srd-5.1": [singer]}, "x", errors)
	check(errors.size() == 1 and errors[0].contains("Choir singers"), "texts that need a group the ruleset leaves out are refused")
	errors = PackedStringArray()
	TemplateCheck.check_mentions(PackedStringArray(["The Choir singers keep singing."]), {"srd-5.1 for 3 characters":
		[singer.merged({"optional": true}, true)]}, "x", errors)
	check(errors.is_empty(), "…unless the group is marked optional (the encounter works without it)")
	errors = PackedStringArray()
	TemplateCheck.check_mentions(PackedStringArray(["Four jaguars stalk; the jaguars break off when two of them fall."]),
		{"srd-5.2.1": [{"label": "Jaguar", "monster": {"name": "Panther"}, "count": 4, "names": PackedStringArray()}]}, "x", errors)
	check(errors.is_empty(), "matching numbers and plain mentions pass")


func _test_generic_token() -> void:
	section("a plain token for monsters without art")
	var img := GenericToken.image("Mother Hollin", "fey", 128)
	check(img.get_width() == 128 and img.get_format() == Image.FORMAT_RGBA8 and img.get_pixel(0, 0).a == 0.0
		and img.get_pixel(64, 30).a == 1.0, "a round 128 px token: transparent corners, opaque disc")
	check(GenericToken.initials("Mother Hollin") == "MH" and GenericToken.initials("Goblin 2") == "G"
		and GenericToken.initials("") == "?", "initials as the table draws them (\"MH\", \"G\", \"?\")")
	check(GenericToken.initials("The Quiet Man") == "QM" and GenericToken.initials("Keeper of Skulls") == "KS"
		and GenericToken.initials("The Prophet") == "P" and GenericToken.initials("The") == "T",
		"small words are left out of the initials (\"QM\", \"KS\", \"P\"), unless the name has nothing else")
	var white := 0
	for x in range(40, 90):
		if img.get_pixel(x, 64).is_equal_approx(Color.WHITE):
			white += 1
	check(white > 4, "the initials are drawn in white across the middle")
	check(GenericToken.color_for("undead") != GenericToken.color_for("beast") and GenericToken.color_for("?") == GenericToken.DEFAULT_COLOR,
		"tinted by creature type")
	check(TemplateInstaller.generic_token_file("Mother Hollin", 1) == ".token Mother Hollin.png"
		and TemplateInstaller.generic_token_file("Storm Ambusher", 2) == ".token 2.png"
		and TemplateInstaller.generic_token_file("Gnoll 3x4", 3) == ".token 3.png",
		"a generated token's name never makes V1 list it as a map (\"ambush\", \"room\", \"3x4\" …)")
	var path := sandbox_abs("tokens/.token Wight.png")
	check(GenericToken.write(path, "Wight", "undead") == OK and Image.load_from_file(path).get_width() == GenericToken.SIZE,
		"written as a %d px PNG" % GenericToken.SIZE)


func _test_format() -> void:
	section("format: every template loads, with an id matching its folder")
	var ids := CampaignTemplate.ids()
	check(ids.size() >= 9, "%d templates ship (%s)" % [ids.size(), ", ".join(ids)])
	var kinds := {}
	for id in ids:
		var r := CampaignTemplate.load_template(id)
		check(r["ok"] and str(r["data"].get("id")) == id, "%s loads and names itself" % id)
		kinds[str(r["data"].get("kind"))] = int(kinds.get(str(r["data"].get("kind")), 0)) + 1
	check(int(kinds.get("campaign", 0)) >= 3 and int(kinds.get("one-shot", 0)) >= 5, "campaigns and one-shots (%s)" % JSON.stringify(kinds))
	check(FileAccess.file_exists(CampaignTemplate.DIR.path_join("ATTRIBUTION.md")), "the folder carries the SRD attribution")
	var list := CampaignTemplate.list()
	check(list.size() == ids.size() and list[0]["kind"] == "campaign" and list[-1]["kind"] == "one-shot",
		"list(): campaigns first, then one-shots")
	check_eq(TemplateInstaller.planned_loot({"coins": {"gp": 35, "sp": 12}, "items": ["Potion of Healing", "Potion of Healing",
		"Wand of Web"], "other": "a silver bell"}), [{"name": "Coins", "qty": 1, "coins": {"gp": 35, "sp": 12}},
		{"name": "Potion of Healing", "qty": 2}, {"name": "Wand of Web", "qty": 1}, {"name": "a silver bell", "qty": 1}],
		"an encounter's loot as the loot it holds: coins, items counted, the other things")
	check(TemplateCheck.is_srd_item("Spell Scroll (Shield)") and not TemplateCheck.is_srd_item("Vorpal Banana"),
		"magic items must be the SRD's (a detail in brackets allowed)")
	check(TemplateCheck.is_srd_item("Wand of the War Mage, +1") and not TemplateCheck.is_srd_item("Wand of the War Mage"),
		"an item that comes as +1, +2 or +3 names its bonus")
	check(TemplateCheck.sentences("One. Two! Three? \"Four.\" Five…") == 5 and TemplateCheck.sentences("A 1.5 m wall.") == 1,
		"read-aloud sentences are counted (2-5 allowed)")
	var bad := {"format": "v2-campaign-template/1", "id": "Bad Id", "kind": "saga", "title": "", "levels": [3, 1],
		"rulesets": ["srd-9"], "chapters": []}
	var errs: PackedStringArray = TemplateCheck.check(bad, {"library": library})["errors"]
	check(errs.size() >= 5, "a broken template is refused with reasons (%d)" % errs.size())


func _test_templates() -> void:
	section("every template against the SRD data and the DM's library")
	var dbs := {"srd-5.2.1": RulesDB.load_ruleset("srd-5.2.1", "-"), "srd-5.1": RulesDB.load_ruleset("srd-5.1", "-")}
	for id in CampaignTemplate.ids():
		var t: Dictionary = CampaignTemplate.load_template(id)["data"]
		var res := TemplateCheck.check(t, {"library": library, "dbs": dbs, "cache_dir": sandbox_abs("grid_cache"),
			"sprites": asset_file("player_sprites")})
		checked[id] = res
		var errors: PackedStringArray = res["errors"]
		check(errors.is_empty(), "%s: no problems%s" % [id, (": " + "; ".join(errors.slice(0, 4))) if not errors.is_empty() else ""])
		check(CampaignTemplate.rulesets(t) == PackedStringArray(["srd-5.2.1", "srd-5.1"]), "%s: written for both rulesets" % id)
		var maps := 0
		var own := 0
		var placed := 0
		for info: Dictionary in res["encounters"]:
			var path := str(info["map_path"])
			if FileAccess.file_exists(path) and (path.begins_with(library) or info.get("own", false)):
				maps += 1
				own += 1 if info.get("own", false) else 0
			for r: String in info["groups"]:
				for g: Dictionary in info["groups"][r]:
					placed += (g["cells"] as Array).size()
		var n := CampaignTemplate.encounters(t).size()
		check(maps == n and placed > 0, "%s: %d encounter maps found (%d of them its own, the others in map_library), %d creatures placed over both rulesets" % [
			id, n, own, placed])
	var campaigns := ["witchwood-road", "bones-of-xibalba", "salt-and-storm"]
	for id: String in campaigns:
		var t: Dictionary = CampaignTemplate.load_template(id)["data"]
		var n := CampaignTemplate.encounters(t).size()
		check(n >= 4 and n <= 6, "%s: %d encounters" % [id, n])
	var wr: Dictionary = CampaignTemplate.load_template("witchwood-road")["data"]
	check(CampaignTemplate.level_range(wr) == Vector2i(1, 3), "The Witchwood Road: levels 1-3")


## The sandbox BASE has token stand-ins and file links to the library maps: never a folder link (the sandbox is deleted).
func _test_install() -> String:
	section("install: a private campaign per template, maps linked from the library")
	var base := sandbox_abs("templates_base")
	_token_fixtures(base)
	ConfigManager.base_dir_override = base
	if not _link_maps(base, library):
		skip("symbolic links cannot be made here: the templates were not installed")
		return ""
	var lib_cfg := _md5s(library)
	var t0 := Time.get_ticks_msec()
	var installed := {}
	installed_dirs = installed
	for id in CampaignTemplate.ids():
		var r := TemplateInstaller.install(id, {"ruleset": "srd-5.1" if id == "salt-and-storm" else "srd-5.2.1"})
		installed[id] = r
		check(r["ok"] and (r["warnings"] as PackedStringArray).is_empty(), "%s installed (%s)" % [id,
			str(r["error"]) if not r["ok"] else "; ".join(r["warnings"])])
	print("  installed %d templates in %d ms" % [installed.size(), Time.get_ticks_msec() - t0])
	check(_md5s(library) == lib_cfg, "the library is untouched (every config.json and map the same)")
	_check_installed(installed)
	_check_descriptions()
	_test_install_sizes()
	var again := TemplateInstaller.install("the-ashen-tourney")
	var first: Dictionary = installed["the-ashen-tourney"]
	var file_a := str(CampaignScanner.map_encounters(CampaignScanner.scan(str(first["dir"])))[0]["map_file"])
	var file_b := str(CampaignScanner.map_encounters(CampaignScanner.scan(str(again["dir"])))[0]["map_file"])
	check(again["ok"] and str(again["dir"]).get_file() == "The Ashen Tourney (2)" and file_a != file_b,
		"installing twice makes a second campaign with its own map names (%s, %s)" % [file_a, file_b])
	_check_party_start(CampaignScanner.map_encounters(CampaignScanner.scan(str(again["dir"])))[0])
	check(TemplateInstaller.relative_path("/b/campaigns/c/ch/e", "/b/map_library/M/x.jpg") == "/b/map_library/M/x.jpg",
		"a path outside BASE stays absolute")
	check(not _links_to_folders(sandbox_abs()), "the sandbox holds no link to a folder (deleting it never reaches the DM's files)")
	return base


## The AI map dialog's first description of every installed encounter: its scene, never its story or secrets.
func _check_descriptions() -> void:
	var bad := PackedStringArray()
	var n := 0
	for c in CampaignScanner.campaigns():
		for e in CampaignScanner.map_encounters(CampaignScanner.scan(str(c["dir"]))):
			var data: Dictionary = e["data"]
			var d := StandInPrompts.description_from(str(e["title"]), data)
			var first := str((data["read_aloud"] as Array)[0]["text"]) if not (data.get("read_aloud", []) as Array).is_empty() else ""
			n += 1
			for leak in ["The campaign:", "Hooks:", "Tactics:", "Secrets:", "People:", "Afterwards:", "Party size"]:
				if d.contains(leak):
					bad.append("%s: %s" % [e["title"], leak])
			if first != "" and not d.contains(first.left(60).strip_edges()):
				bad.append("%s: no read-aloud text" % e["title"])
	check(n >= 24 and bad.is_empty(), "the AI map dialog describes all %d installed encounters by their read-aloud text and terrain%s" % [n,
		(": " + "; ".join(bad.slice(0, 4))) if not bad.is_empty() else ""])


## Whether a folder link exists under [param dir] (a recursive delete would follow it).
func _links_to_folders(dir: String) -> bool:
	var da := DirAccess.open(dir)
	if da == null:
		return false
	da.include_hidden = true
	for d in da.get_directories():
		if da.is_link(dir.path_join(d)) or _links_to_folders(dir.path_join(d)):
			return true
	return false


func _check_installed(installed: Dictionary) -> void:
	var wr: Dictionary = installed["witchwood-road"]
	var dir := str(wr["dir"])
	var m := _json(dir.path_join("campaign.json"))
	check(dir.get_file() == "The Witchwood Road" and m["code"] == "WWR" and m["private"] == true and m["ruleset"] == "srd-5.2.1"
		and (m["chapters"] as Array).size() == 3 and str(m["template"]["id"]) == "witchwood-road"
		and not (m["template"] as Dictionary).has("quests") and not (m["template"] as Dictionary).has("handouts")
		and not (m["template"] as Dictionary).has("pitch"), "campaign.json: title, code, rules, three chapters, the template it came from")
	var scan := CampaignScanner.scan(dir)
	var encs := CampaignScanner.map_encounters(scan)
	check(encs.size() == 6 and encs.all(func(e: Dictionary) -> bool: return e["status"] == "ready"), "six encounters, all ready")
	_check_story(dir, encs)
	check(Array(DirAccess.get_files_at(dir)).filter(func(f: String) -> bool: return f.contains(".bak-")).is_empty(),
		"no install-time backups left behind")
	var t: Dictionary = CampaignTemplate.load_template("witchwood-road")["data"]
	var tencs := CampaignTemplate.encounters(t)
	var adv := ConfigManager.load_adventure(CampaignStore.root_dir())
	for i in encs.size():
		var e: Dictionary = encs[i]
		var te: Dictionary = tencs[i]["data"]
		var info: Dictionary = checked["witchwood-road"]["encounters"][i]
		var map_path := str(e["map_path"])
		var da := DirAccess.open(map_path.get_base_dir())
		var link := da.read_link(map_path) if da.is_link(map_path) else ""
		var lib_file := CampaignTemplate.library_dir().path_join(te["map"]["category"]).path_join(te["map"]["file"])
		var own := CampaignTemplate.own_map(t, te)
		var lib_link := link
		if not own.is_empty():
			var variant := map_path.get_base_dir().path_join(str((e["data"]["variants"] as Array)[0]["file"])) if not (e["data"].get("variants", []) as Array).is_empty() else ""
			check(link == str(own["path"]) and FileAccess.get_md5(map_path) == FileAccess.get_md5(str(own["path"])) and variant != "",
				"%s: the map is a link to its own map %s, the library map beside it" % [e["title"], own["file"]])
			lib_link = da.read_link(variant) if variant != "" and da.is_link(variant) else ""
		check(lib_link.begins_with("../../../../map_library/") and map_path.get_base_dir().path_join(lib_link).simplify_path() == lib_file
			and (not own.is_empty() or FileAccess.get_size(map_path) == FileAccess.get_size(str(info["map_path"]))),
			"%s: the library map is a relative link to map_library/%s/%s, not a copy" % [e["title"], te["map"]["category"], te["map"]["file"]])
		var cal := MapCalibration.from_saved(adv["maps"][e["map_file"]], Vector2(ImageHeader.read_size(map_path)))
		var want: Dictionary = info["cal"]
		check(not cal.is_empty() and int(cal["cols"]) == int(want["cols"]) and int(cal["rows"]) == int(want["rows"])
			and absf(float(cal["cell_px"]) - float(want["cell_px"])) < 0.01, "%s: its grid is saved (%d × %d)" % [e["title"], cal.get("cols", 0), cal.get("rows", 0)])
		var state := ConfigManager.load_encounter(str(e["path"]), str(e["map_file"]))
		check(state.get_walls() == (info["walls"] as Array) and state.log.get_entries().is_empty(),
			"%s: %d wall cells, those of the template, and an empty log" % [e["title"], state.get_walls().size()])
		var groups: Array = info["groups"]["srd-5.2.1"]
		var expected := 0
		var cells := {} # monster id -> cells of its groups
		for g: Dictionary in groups:
			expected += int(g["count"])
			var mid := str(g["monster"]["id"])
			cells[mid] = (cells.get(mid, []) as Array) + (g["cells"] as Array)
		var ok := state.creatures.size() == expected
		for g: Dictionary in groups:
			var mon: Dictionary = g["monster"]
			for c in state.creatures:
				if c.extra.get("monster", {}).get("id") == mon["id"]:
					ok = ok and c.hp_max == int(mon["hp"]) and c.ac == int(mon["ac"]) and (cells[mon["id"]] as Array).has(c.position)
		check(ok, "%s: %d creatures with their SRD hit points and AC on the template's cells" % [e["title"], expected])
		var data: Dictionary = e["data"]
		var notes := str(data["notes"])
		check(notes.contains("Tactics:") and not notes.contains("Read aloud")
			and not notes.contains("Loot:") and not notes.contains("Handout") and not notes.contains("Quest") and not notes.contains("XP:")
			and not notes.contains(str(te["read_aloud"][0]["text"]).left(40))
			and data["read_aloud"] == te["read_aloud"] and int(data["xp"]) > 0 and data["loot"] == TemplateInstaller.planned_loot(te.get("loot"))
			and (data["map_source"] == {"kind": "library", "category": te["map"]["category"], "file": te["map"]["file"]} if own.is_empty()
				else data["map_source"]["kind"] == "ai" and data["map_source"]["file"] == own["file"])
			and data["rights"] == "third-party-private",
			"%s: its read-aloud texts and loot in their own keys, the DM's notes without them, XP, the map's source" % e["title"])
	var first: Dictionary = encs[0]
	check(first["data"]["next"] == [encs[1]["id"]] and (encs[-1]["data"]["next"] as Array).is_empty(), "encounters point to the next one")
	var lodge := ConfigManager.load_encounter(str(first["path"]), str(first["map_file"]))
	var own_token := (tencs[0]["data"]["monsters"] as Array).any(func(g: Dictionary) -> bool:
		return CampaignTemplate.is_template_token(Coerce.to_str(g.get("token"), "")))
	var dressed := lodge.creatures.all(func(c: CreatureState) -> bool:
		return (FileAccess.file_exists(c.token_path)
			and (c.token_path.get_file().begins_with(TemplateInstaller.TOKEN_PREFIX) if own_token else c.token_path.ends_with("Wolf.png"))))
	check(dressed, "the wolves wear %s" % ("the template's own token" if own_token else "the DM's wolf token"))
	var oak := encs[1]
	var od := DirAccess.open(str(oak["path"]))
	od.include_hidden = true
	var generic := Array(od.get_files()).filter(func(f: String) -> bool: return f.begins_with(TemplateInstaller.TOKEN_PREFIX))
	# The library now has art for most SRD monsters (the Tough among them); a generated token only stands in without one.
	var tok := str(oak["data"]["creatures"][0]["token"])
	var from_library := FileAccess.file_exists(library.get_base_dir().path_join("monster_tokens").path_join(tok.get_file()))
	check(from_library or (not generic.is_empty() and tok.begins_with(TemplateInstaller.TOKEN_PREFIX)),
		"a monster wears the library's art, else a generated token in its encounter folder (%s)" % tok)
	var ready := CampaignReadiness.check(scan, encs[1], [])
	check(ready["ready"] and ready["todo"] == 0, "the checklist: ready to run (%s)" % JSON.stringify(ready["items"].map(
		func(it: Dictionary) -> String: return "%s %s" % [it["key"], it["state"]])))
	var sas: Dictionary = installed["salt-and-storm"]
	var beach := CampaignScanner.map_encounters(CampaignScanner.scan(str(sas["dir"])))[0]
	var names := (beach["data"]["creatures"] as Array).map(func(r: Dictionary) -> String: return "%s:%s" % [r["srd"], r["count"]])
	check(_json(str(sas["dir"]).path_join("campaign.json"))["ruleset"] == "srd-5.1" and names == ["thug:5", "giant-crab:4"],
		"a 2014 install uses the 2014 alternatives (%s)" % ", ".join(names))
	var beach_maps := Array(beach["maps"]).filter(func(f: String) -> bool:
		return MediaFiles.sniff(str(beach["path"]).path_join(f))["kind"] == MediaFiles.KIND_GIF)
	check(beach_maps.size() == 1, "the animated Ship Graveyard is linked as it is (a GIF)")


## The template's story where the campaign keeps it: pitch and hooks in the first encounter's notes, chapter summaries in
## each chapter's first, handouts in campaign.json, open quests in progress.json, milestones on the chapters' last
## encounters.
func _check_story(dir: String, encs: Array) -> void:
	var t: Dictionary = CampaignTemplate.load_template("witchwood-road")["data"]
	var first: Dictionary = encs[0]["data"]
	var all := CampaignScanner.encounters(CampaignScanner.scan(dir))
	var pre: Dictionary = all[0]["data"]
	check(CampaignStore.is_scene(pre) and pre["title"] == t["prelude"]["title"] and pre["template"].get("prelude") == true
		and pre["read_aloud"] == t["prelude"]["read_aloud"] and pre["next"] == [encs[0]["id"]] and all[0]["status"] == "ready",
		"the prelude is a ready scene before the first map, with its texts, leading on to it")
	check(str(pre["notes"]).begins_with("The campaign: " + str(t["pitch"])) and str(pre["notes"]).contains("Hooks:\n• " + str(t["hooks"][0]))
		and str(pre["notes"]).contains(str(t["prelude"]["notes"]["npcs"]).left(40))
		and not str(first["notes"]).contains("The campaign:") and str(first["notes"]).contains("The Ridge Road: " + str(t["chapters"][0]["summary"]))
		and not str(encs[1]["data"]["notes"]).contains("The campaign:") and str(encs[2]["data"]["notes"]).contains("The Deep Wood: "),
		"the pitch, hooks and people lead the prelude's notes, each chapter's summary its first encounter's")
	var handouts := CampaignHandouts.list(dir)
	var by_template := {}
	for h: Dictionary in handouts:
		by_template[str(h.get(TemplateInstaller.KEY, ""))] = h
	check(handouts.size() == 3 and by_template.has("h-letter") and by_template["h-letter"]["kind"] == "text"
		and by_template["h-letter"]["text"] == t["handouts"][0]["text"] and by_template["h-letter"]["encounter"] == encs[1]["id"]
		and by_template["h-pell-map"]["encounter"] == encs[2]["id"] and str(by_template["h-letter"]["id"]).begins_with("h_"),
		"three text handouts in campaign.json, each with the encounter that hands it out")
	var p := CampaignTracker.progress(dir)
	var quests := CampaignLoot.entries(p.get("quests"))
	var road: Dictionary = quests[0] if not quests.is_empty() else {}
	check(quests.size() == 3 and quests.all(func(q: Dictionary) -> bool: return CampaignJournal.status_of(q) == "open")
		and road.get("title") == "Clear the Witchwood Road" and str(road.get("notes", "")).contains("Reward: 150 gp")
		and road.get("added", {}).get("encounter") == encs[0]["id"], "three open quests in progress.json, their text and reward as notes")
	var refs: Array = first["quests"]
	var last_refs: Array = encs[5]["data"]["quests"]
	check(refs.size() == 1 and refs[0]["id"] == road.get("id") and not refs[0].has("ends")
		and last_refs.any(func(r: Dictionary) -> bool: return r["id"] == road.get("id") and r.get("ends", false)),
		"encounters name their quests; the last one to name a quest resolves it")
	check(str(encs[1]["data"].get("milestone", "")) == str(t["chapters"][0]["milestone"]) and not first.has("milestone")
		and str(encs[5]["data"].get("milestone", "")) == str(t["chapters"][2]["milestone"]),
		"each chapter's milestone sits on its last encounter")
	check(first["loot"] == [{"name": "Coins", "qty": 1, "coins": {"sp": 30}}, {"name": "Potion of Healing", "qty": 1},
		{"name": "a braided red-thread collar", "qty": 1}], "the loot an encounter holds: coins, items, the other things")


## Installs for 3 and 5 characters count their encounters for that party; a party of character ids sets the size.
func _test_install_sizes() -> void:
	var db := RulesDB.load_ruleset("srd-5.2.1", "-")
	var t: Dictionary = CampaignTemplate.load_template("the-amber-warrens")["data"]
	var te: Dictionary = CampaignTemplate.encounters(t)[0]["data"]
	for n in [3, 5]:
		var r := TemplateInstaller.install("the-amber-warrens", {"party_size": n, "title": "Warrens for %d" % n})
		if not check(r["ok"] and int(r["party_size"]) == n, "installed for %d characters" % n):
			continue
		var enc: Dictionary = CampaignScanner.map_encounters(CampaignScanner.scan(str(r["dir"])))[0]
		var want := CampaignTemplate.groups_for_party(te, "srd-5.2.1", db, n, 4)
		var rows: Array = enc["data"]["creatures"]
		var centipedes := 0
		for row: Dictionary in rows:
			if row["srd"] == "giant-centipede":
				centipedes += int(row["count"])
		var state := ConfigManager.load_encounter(str(enc["path"]), str(enc["map_file"]))
		var balance := EncounterBalance.item({"party": PackedStringArray(), "ruleset": "srd-5.2.1"}, enc["data"], [])
		check(centipedes == int(want["groups"][1]["count"]) and state.creatures.size() == 2 + centipedes
			and str(balance.get("text", "")).contains("%d characters of level 3" % n) and str(enc["data"]["notes"]).contains("Party size — 3:")
			and int(enc["data"]["template"]["balanced_for"]) == n and int(_json(str(r["dir"]).path_join("campaign.json"))["template"]["balanced_for"]) == n,
			"%d characters: %d centipedes on the map, the balance counted for %d, the notes list the other sizes" % [n, centipedes, n])
	var party := TemplateInstaller.install("the-amber-warrens", {"party": ["c_a", "c_b", "c_c"], "title": "Warrens for three"})
	check(party["ok"] and int(party["party_size"]) == 3, "a party of three characters installs for three")
	var bones: Dictionary = installed_dirs.get("bones-of-xibalba", {})
	if bones.is_empty():
		return
	var oss: Dictionary = CampaignScanner.map_encounters(CampaignScanner.scan(str(bones["dir"])))[2]
	var teo: Array = (oss["data"]["creatures"] as Array).filter(func(row: Dictionary) -> bool: return row["name"] == "Teo Vey")
	var monsters_xp := 0
	for row: Dictionary in oss["data"]["creatures"]:
		if not row.get("ally", false):
			monsters_xp += int(row["monster"]["xp"]) * int(row["count"])
	check(teo.size() == 1 and teo[0]["ally"] == true and teo[0]["positions"] == [[20, 4]] and int(oss["data"]["xp"]) == monsters_xp,
		"an ally stands in the encounter, marked, and earns no XP (%d XP)" % monsters_xp)
	var camp := {"party": PackedStringArray(["c_a", "c_b", "c_c"]), "ruleset": "srd-5.2.1"}
	var recs: Array[Dictionary] = []
	for id in ["c_a", "c_b", "c_c"]:
		recs.append({"id": id, "name": id, "classes": [{"id": "fighter", "level": 4}]})
	var item := EncounterBalance.item(camp, oss["data"], recs)
	var alone := EncounterBalance.item({"party": PackedStringArray(), "ruleset": "srd-5.1"}, oss["data"], [])
	check(item.get("key") == "balance" and str(item.get("text", "")).contains("3 characters of level 4")
		and str(alone.get("text", "")).contains("4 characters of level 4") and str(alone.get("text", "")).contains("adjusted XP"),
		"the Campaign tab shows the balance for the campaign's party (%s; without one: %s)" % [item.get("text"), alone.get("text")])


## The template's party cells (party_start "*") place characters that have no place of their own; Keep setup keeps them.
func _check_party_start(enc: Dictionary) -> void:
	var starts: Dictionary = enc["data"]["party_start"]
	check(starts.get(TemplateInstaller.ANY_CHARACTER) == [[15, 21], [16, 21], [18, 21], [19, 21], [17, 21]],
		"party_start offers the template's party cells to any character, one for each of up to five")
	var sprite := ""
	for f in DirAccess.get_files_at(ConfigManager.get_base_dir().path_join("player_sprites")):
		if f.get_extension().to_lower() == "png":
			sprite = f
			break
	if sprite == "":
		skip("no player sprite to make party rows with")
		return
	var recs: Array[Dictionary] = [{"id": "c_a", "name": "A", "sprite": sprite}, {"id": "c_b", "name": "B", "sprite": sprite},
		{"id": "c_c", "name": "C", "sprite": sprite}]
	var pr := CampaignRun.party_rows(PackedStringArray(["c_a", "c_b", "c_c"]), recs, {"*": [[1, 2], [3, 4]], "c_b": [9, 9]})
	var rows: Array = pr["rows"]
	check(rows.size() == 3 and rows[0]["positions"] == [[1, 2]] and rows[1]["positions"] == [[9, 9]] and rows[2]["positions"] == [[3, 4]],
		"characters without a place of their own take the template's cells in party order; one with its own keeps it")
	var state := ConfigManager.load_encounter(str(enc["path"]), str(enc["map_file"]))
	var pc := CreatureState.create("Mira", 20)
	pc.is_player = true
	pc.position = Vector2i(10, 12)
	pc.character_sheet = {"character_id": "c_a"}
	state.add_creature(pc)
	ConfigManager.save_encounter(state)
	CampaignRun.capture_setup(enc)
	var kept: Dictionary = _json(str(enc["path"]).path_join("encounter.json"))["party_start"]
	check(kept.get("c_a") == [10, 12] and kept.get("*") == starts["*"], "Keep setup records the character's place and keeps the template's cells")


func _test_store_off() -> void:
	section("store off: a test run never installs into the DM's real campaigns")
	ConfigManager.base_dir_override = ""
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV):
		var r := TemplateInstaller.install("the-ashen-tourney")
		check(not r["ok"] and str(r["dir"]) == "" and str(r["error"]).contains("off"), "TemplateInstaller refuses while the store is off")
	else:
		skip("DND_ASSETS_READONLY is not set (run through tests/run_tests.sh): the store-off check did not run")


## path (relative) -> MD5 of every config.json and image header-sized prefix under [param dir].
func _md5s(dir: String) -> Dictionary:
	var out := {}
	_collect_md5(dir, "", out, 0)
	return out


func _collect_md5(dir: String, rel: String, out: Dictionary, depth: int) -> void:
	if depth > 2:
		return
	for f in DirAccess.get_files_at(dir):
		var p := dir.path_join(f)
		out[rel.path_join(f)] = FileAccess.get_md5(p) if f.ends_with(".json") else "%d:%d" % [FileAccess.get_size(p), FileAccess.get_modified_time(p)]
	for d in SafeFiles.subfolders(dir):
		_collect_md5(dir.path_join(d), rel.path_join(d), out, depth + 1)
