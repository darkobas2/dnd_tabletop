extends SceneTree

## Adds its template's prelude scene to every campaign of BASE installed before templates had one
## (TemplateInstaller.add_prelude: the scene before the first map, in the language the campaign was installed in;
## nothing else changes, campaigns that have one or come from no template are skipped). --dry-run only lists them.
##   godot --headless --path . -s res://tools/campaign_templates/add_preludes.gd [-- --dry-run]


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	var dry := "--dry-run" in OS.get_cmdline_user_args()
	var added := 0
	for c: Dictionary in CampaignScanner.campaigns():
		var dir := str(c["dir"])
		var id := CampaignLanguage.template_id(dir)
		if id == "":
			print("skip (no template): %s" % c["title"])
			continue
		if dry:
			var has := false
			for e in CampaignScanner.encounters(CampaignScanner.scan(dir)):
				var b: Variant = (e["data"] as Dictionary).get(TemplateInstaller.KEY)
				has = has or (b is Dictionary and bool((b as Dictionary).get("prelude", false)))
			var pre: Variant = CampaignTemplate.load_template(id)["data"].get("prelude")
			print("%s: %s (%s, %s)" % [c["title"], "has one" if has else ("would add" if pre is Dictionary else "no prelude in " + id),
				id, CampaignLanguage.installed(dir)])
			continue
		var r := TemplateInstaller.add_prelude(dir)
		if not r["ok"]:
			printerr("%s: %s" % [c["title"], r["error"]])
		elif r["added"]:
			added += 1
			print("added: %s -> %s" % [c["title"], str(r["path"]).get_file()])
		else:
			print("unchanged: %s" % c["title"])
	print("%d prelude(s) added" % added)
	quit(0)
