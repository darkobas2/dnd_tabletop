extends "res://tests/lib/campaign_checks.gd"

## A ready-made campaign through a whole night with phones (tests/suites/template_night_suite.gd), and every template
## installed once under each ruleset. The DM's library is only read: the sandbox links to its maps, and every library
## map behind a link keeps its MD5.
## Run: godot --headless --path . -s res://tests/test_template_night.gd

const SUITE := "res://tests/suites/template_night_suite.gd"

var library := ""
var base := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	library = asset_file("map_library")
	if not DirAccess.dir_exists_absolute(library.path_join("Forest")):
		skip("the DM's map_library is not next to the project: the ready-made campaign was not played")
		finish()
		return
	base = sandbox_abs("template_night")
	_token_fixtures(base)
	ConfigManager.base_dir_override = base
	if not _link_maps(base, library):
		skip("symbolic links cannot be made here: the ready-made campaign was not installed")
		ConfigManager.base_dir_override = ""
		finish()
		return
	var md5s := _library_md5s()
	await run_suite(SUITE)
	_test_every_template()
	check(_library_md5s() == md5s, "every map and token behind a link keeps its MD5 (%d files)" % md5s.size())
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	finish()


## File -> MD5 for every map a template names (its own and the library's) and every token of its own.
func _library_md5s() -> Dictionary:
	var out := {}
	for id in CampaignTemplate.ids():
		var t: Dictionary = CampaignTemplate.load_template(id)["data"]
		for e in CampaignTemplate.encounters(t):
			var paths := [CampaignTemplate.map_path(e["data"], library), str(CampaignTemplate.own_map(t, e["data"]).get("path", ""))]
			for g: Variant in e["data"].get("monsters", []):
				paths.append(TemplateInstaller.template_token(t, Coerce.to_str((g as Dictionary).get("token"), "")))
			for p: String in paths:
				if p != "":
					out[p] = FileAccess.get_md5(p)
	return out


func _test_every_template() -> void:
	section("every template installed once under each ruleset")
	for ruleset in ["srd-5.2.1", "srd-5.1"]:
		for id in CampaignTemplate.ids():
			var r := TemplateInstaller.install(id, {"ruleset": ruleset, "title": "%s (%s)" % [id, ruleset]})
			var encs := CampaignScanner.map_encounters(CampaignScanner.scan(str(r["dir"]))) if r["ok"] else []
			var t: Dictionary = CampaignTemplate.load_template(id)["data"]
			check(r["ok"] and (r["warnings"] as PackedStringArray).is_empty() and encs.size() == CampaignTemplate.encounters(t).size()
				and encs.all(func(e: Dictionary) -> bool: return e["status"] == "ready" and SafeFiles.is_link(str(e["map_path"])))
				and CampaignHandouts.list(str(r["dir"])).size() == (t.get("handouts", []) as Array).size()
				and CampaignLoot.entries(CampaignTracker.progress(str(r["dir"])).get("quests")).size() == (t.get("quests", []) as Array).size(),
				"%s under %s: %d encounters ready on linked maps, its handouts and quests (%s)" % [id, ruleset, encs.size(),
				str(r["error"]) if not r["ok"] else "; ".join(r["warnings"])])
