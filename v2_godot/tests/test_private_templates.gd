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
	CampaignTemplate.dir_override = "res://tests/data/none"
	check(not "karthaut-lighthouse" in CampaignTemplate.ids(), "a test folder leaves the DM's templates out")
	CampaignTemplate.dir_override = ""
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()
