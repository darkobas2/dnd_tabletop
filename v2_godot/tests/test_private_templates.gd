extends "res://tests/lib/assertions.gd"

## The DM's own campaign templates in BASE/_campaign_templates: listed with the shipped ones, read from there, marked
## private; the tests' own folder (dir_override) leaves them out.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	var base := sandbox_abs("private_templates")
	ConfigManager.base_dir_override = base
	CampaignTemplate.dir_override = ""
	var own := base.path_join(CampaignTemplate.PRIVATE_FOLDER).path_join("karthaut-lighthouse")
	DirAccess.make_dir_recursive_absolute(own)
	var f := FileAccess.open(own.path_join(CampaignTemplate.FILE), FileAccess.WRITE)
	f.store_string(JSON.stringify({"format": CampaignTemplate.FORMAT_PREFIX + "1", "id": "karthaut-lighthouse", "kind": "one-shot",
		"title": "Karthaut Lighthouse", "chapters": []}))
	f.close()
	DirAccess.make_dir_recursive_absolute(base.path_join(CampaignTemplate.PRIVATE_FOLDER).path_join("_draft"))
	var ids := CampaignTemplate.ids()
	check("karthaut-lighthouse" in ids and "witchwood-road" in ids and not "_draft" in ids, "the DM's template is listed with the shipped ones")
	check(CampaignTemplate.is_private("karthaut-lighthouse") and not CampaignTemplate.is_private("witchwood-road"), "and marked private")
	check_eq(CampaignTemplate.template_dir("karthaut-lighthouse"), own, "read from BASE/_campaign_templates")
	var r := CampaignTemplate.load_template("karthaut-lighthouse")
	check(r["ok"] and r["data"]["title"] == "Karthaut Lighthouse", "it loads")
	var titles := CampaignTemplate.list().map(func(t: Dictionary) -> String: return t["title"])
	check("Karthaut Lighthouse" in titles, "the launcher's list has it")
	check_eq(CampaignTemplate.languages("karthaut-lighthouse"), PackedStringArray(["en"]), "English only without a translation")
	_write_translated(own)
	check_eq(CampaignTemplate.languages("karthaut-lighthouse"), PackedStringArray(["en", "sl"]), "template.sl.json adds Slovenian")
	var sl: Dictionary = CampaignTemplate.load_template("karthaut-lighthouse", "sl")["data"]
	check_eq(sl["title"], "Svetilnik Karthaut", "the translated title")
	check_eq(sl["quests"][1]["title"], "Najdi posadko", "quests match by id")
	check_eq(sl["quests"][1]["reward"], "500 gp", "untranslated fields stay")
	var enc: Dictionary = sl["chapters"][0]["encounters"][0]
	check_eq(enc["read_aloud"][0]["text"], "Valovi bučijo.", "read-aloud texts match by place")
	check(enc["monsters"][0]["srd"] == "merrow" and enc["monsters"][0]["count"] == 4, "the numbers stay the template's")
	check_eq(CampaignTemplate.load_template("karthaut-lighthouse")["data"]["title"], "Karthaut Lighthouse", "English without a language")
	CampaignTemplate.dir_override = "res://tests/data/none"
	check(not "karthaut-lighthouse" in CampaignTemplate.ids(), "a test folder leaves the DM's templates out")
	CampaignTemplate.dir_override = ""
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


func _write_translated(own: String) -> void:
	var f := FileAccess.open(own.path_join(CampaignTemplate.FILE), FileAccess.WRITE)
	f.store_string(JSON.stringify({"format": CampaignTemplate.FORMAT_PREFIX + "1", "id": "karthaut-lighthouse",
		"kind": "one-shot", "title": "Karthaut Lighthouse",
		"quests": [{"id": "q-turtle", "title": "The turtle"}, {"id": "q-crew", "title": "Find the crew", "reward": "500 gp"}],
		"chapters": [{"title": "Landing", "encounters": [{"title": "The Landing",
			"monsters": [{"srd": "merrow", "count": 4}], "read_aloud": [{"title": "Shore", "text": "Waves crash."}]}]}]}))
	f.close()
	f = FileAccess.open(own.path_join("template.sl.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"title": "Svetilnik Karthaut",
		"quests": [{"id": "q-crew", "title": "Najdi posadko"}],
		"chapters": [{"encounters": [{"read_aloud": [{"text": "Valovi bučijo."}]}]}]}))
	f.close()
