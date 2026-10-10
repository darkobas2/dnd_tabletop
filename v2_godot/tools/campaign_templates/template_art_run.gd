extends RefCounted

## The work of generate_map.gd and generate_token.gd. run_map() and run_token() return 0 when the picture was written (or
## a dry run printed what would be sent), 1 when the paid call failed, 2 when nothing was sent: an argument, the output
## file, the API key, the model list or the spend ledger said no. Every paid call is reserved in the ledger first
## (reserve <usd> <label> → "RESERVED <id>"), committed with its real cost afterwards and followed by the ledger's
## total. A picture is made at most twice (once, then one --again). Never prints, logs or writes the key.

const MAX_CALLS := 2

var lines := PackedStringArray()


func run_map(tree: SceneTree, args: Dictionary) -> int:
	var t := _template(args)
	if t.is_empty():
		return 2
	var e := TemplateArt.find_encounter(t, str(args.get("encounter", "")))
	if e.is_empty():
		return _stop("No encounter %s in %s: one of %s." % [JSON.stringify(str(args.get("encounter", ""))), t["id"],
			", ".join(PackedStringArray(CampaignTemplate.encounters(t).map(func(x: Dictionary) -> String:
				return "%s %s" % [TemplateArt.encounter_key(x), x["data"].get("title", "")])))])
	var enc: Dictionary = e["data"]
	var model := str(args.get("model", TemplateArt.MAP_MODEL))
	var size := str(args.get("size", TemplateArt.MAP_SIZE))
	var bad := StandInCatalog.validate(model, size)
	if bad != "":
		return _stop(bad)
	var library := CampaignTemplate.library_dir()
	var grid := TemplateArt.grid_size(t, enc, library)
	if grid.x < 1 or grid.y < 1:
		return _stop("%s has no grid to plan the map on (its template grid or library map)." % enc.get("title", ""))
	var plan := StandInGrid.plan(grid.x, grid.y)
	var images: Array = []
	var sketch: Image = null
	var legend := PackedStringArray()
	var walls := _walls(t, enc, library, plan)
	if args.has("sketch"):
		var made := TemplateArt.layout_sketch(enc, plan, walls)
		sketch = made["image"]
		legend = made["legend"]
		if sketch == null:
			_say("No walls or features to sketch: the map goes without a layout picture.")
		else:
			images.append({"mime": "image/png", "data": sketch.save_png_to_buffer()})
	var prompt := TemplateArt.map_prompt(t, enc, plan, sketch != null, legend)
	var file := TemplateArt.map_file(e, int(plan["cols"]), int(plan["rows"]))
	var path := CampaignTemplate.template_dir(str(t["id"])).path_join(CampaignTemplate.MAPS_FOLDER).path_join(file)
	var estimate := StandInCatalog.estimate_cost_usd(model, size, images.size())
	_say("%s %s %s: %d × %d squares (%s, asked %d × %d), %s %s, about %s%s → %s" % [t["id"], TemplateArt.encounter_key(e),
		enc.get("title", ""), int(plan["cols"]), int(plan["rows"]), plan["aspect"], grid.x, grid.y, PortraitCatalog.label(model),
		size, PortraitCatalog.format_usd(estimate), " with a layout sketch" if sketch != null else "", path])
	var entry := TemplateArt.own_map_entry(enc, file, plan, walls)
	if args.has("dry-run"):
		var code := _dry_run(args, prompt, sketch, file)
		_say("Its entry in template.json: \"own_map\": %s" % JSON.stringify(entry, "", false))
		return code
	var label := "%s/%s %s map" % [t["id"], TemplateArt.encounter_key(e), enc.get("title", "")]
	var r: Dictionary = await _paid_call(tree, args, path, model, size, prompt, images, str(plan["aspect"]), estimate, label)
	if not r["ok"]:
		return int(r["code"])
	var img: Image = r["image"]
	var det := GridDetector.detect(img, {"cols": int(plan["cols"]), "rows": int(plan["rows"])})
	var chk := StandInGrid.check(det, int(plan["cols"]), int(plan["rows"]), img.get_size())
	if str(chk["kind"]) != StandInGrid.KIND_NONE:
		_say("⚠ The picture has grid lines of its own (%s): look at it before using it." % chk["kind"])
	var made_map := StandInGrid.make_map(img, chk, int(plan["cols"]), int(plan["rows"]), StandInGrid.USE_PLAN)
	var out: Image = made_map["image"]
	var cal: Dictionary = made_map["cal"]
	var meta := {"file": "%s/%s" % [CampaignTemplate.MAPS_FOLDER, file], "template": t["id"], "encounter": TemplateArt.encounter_key(e),
		"title": enc.get("title", ""), "cols": int(plan["cols"]), "rows": int(plan["rows"]), "aspect": plan["aspect"],
		"cell_px": snappedf(float(cal["cell_px"]), 0.001), "image_px": [out.get_width(), out.get_height()],
		"grid_lines": chk["kind"], "sketch": sketch != null, "own_map": entry}
	if not _write(path, out.save_jpg_to_buffer(TemplateArt.MAP_JPEG_QUALITY), meta, r):
		return 1
	_say("Add to the encounter in template.json: \"own_map\": %s" % JSON.stringify(entry, "", false))
	return 0


func run_token(tree: SceneTree, args: Dictionary) -> int:
	var t := _template(args)
	if t.is_empty():
		return 2
	var e := TemplateArt.find_encounter(t, str(args.get("encounter", "")))
	if e.is_empty():
		return _stop("No encounter %s in %s." % [JSON.stringify(str(args.get("encounter", ""))), t["id"]])
	var enc: Dictionary = e["data"]
	var rs := CampaignTemplate.rulesets(t)
	var db := RulesDB.load_ruleset(rs[0] if not rs.is_empty() else RulesDB.DEFAULT_RULESET)
	var party := CampaignTemplate.balance_party(t)
	var groups := CampaignTemplate.groups_for_party(enc, db.id, db, party, party)["groups"] as Array
	var which := str(args.get("creature", ""))
	var group: Dictionary = {}
	for i in groups.size():
		var g: Dictionary = groups[i]
		if which == str(i + 1) or which.to_lower() == str(g["label"]).to_lower() or Array(g["names"]).any(func(n: String) -> bool:
				return n.to_lower() == which.to_lower()):
			group = g
	if group.is_empty():
		return _stop("No creature %s in %s: one of %s." % [JSON.stringify(which), enc.get("title", ""), ", ".join(PackedStringArray(
			groups.map(func(g: Dictionary) -> String: return str(g["label"]))))])
	var model := str(args.get("model", TemplateArt.TOKEN_MODEL))
	var size := str(args.get("size", TemplateArt.TOKEN_SIZE))
	var bad := StandInCatalog.validate(model, size)
	if bad != "":
		return _stop(bad)
	var prompt := TemplateArt.token_prompt(enc, group, group["monster"])
	var file := TemplateArt.token_file(str(group["label"]))
	var path := CampaignTemplate.template_dir(str(t["id"])).path_join(CampaignTemplate.TOKENS_FOLDER).path_join(file)
	var estimate := StandInCatalog.estimate_cost_usd(model, size, 0)
	_say("%s %s %s: token of %s, %s %s, about %s → %s" % [t["id"], TemplateArt.encounter_key(e), enc.get("title", ""), group["label"],
		PortraitCatalog.label(model), size, PortraitCatalog.format_usd(estimate), path])
	if args.has("dry-run"):
		return _dry_run(args, prompt, null, file)
	var label := "%s/%s %s token" % [t["id"], TemplateArt.encounter_key(e), group["label"]]
	var r: Dictionary = await _paid_call(tree, args, path, model, size, prompt, [], "1:1", estimate, label)
	if not r["ok"]:
		return int(r["code"])
	var token := TemplateArt.round_token(r["image"])
	var meta := {"file": "%s/%s" % [CampaignTemplate.TOKENS_FOLDER, file], "template": t["id"],
		"encounter": TemplateArt.encounter_key(e), "creature": group["label"],
		"monster": str((group["monster"] as Dictionary).get("id", "")), "image_px": [token.get_width(), token.get_height()]}
	if not _write(path, token.save_png_to_buffer(), meta, r):
		return 1
	_say("Set the group's token in template.json: \"token\": \"%s\"" % meta["file"])
	return 0


func _template(args: Dictionary) -> Dictionary:
	var r := CampaignTemplate.load_template(str(args.get("template", "")))
	if not r["ok"]:
		_say("%s (templates: %s)" % [r["error"], ", ".join(CampaignTemplate.ids())])
		return {}
	return r["data"]


## The encounter's wall cells on the planned grid: its explicit cells, and the suggester's on the library map when the
## walls are suggested and the map is there.
func _walls(t: Dictionary, enc: Dictionary, library: String, plan: Dictionary) -> Array:
	var spec := CampaignTemplate.own_walls_spec(enc) if not CampaignTemplate.own_map(t, enc).is_empty() else CampaignTemplate.walls_spec(enc)
	var path := CampaignTemplate.map_path(enc, library)
	var px := Vector2(ImageHeader.read_size(path)) if path != "" and FileAccess.file_exists(path) else Vector2.ZERO
	var cal := CampaignTemplate.calibration(enc, path, px) if px.x > 0.0 and bool(spec.get("suggest", false)) else {}
	if cal.is_empty():
		spec = spec.duplicate()
		spec.erase("suggest")
		cal = {"cols": int(plan["cols"]), "rows": int(plan["rows"])}
	return CampaignTemplate.spec_wall_cells(spec, path, cal)["cells"]


## Writes the prompt (and the sketch) into --out, sends nothing.
func _dry_run(args: Dictionary, prompt: String, sketch: Image, file: String) -> int:
	var out := ConfigManager.absolute_path(str(args.get("out", "user://template_art")))
	DirAccess.make_dir_recursive_absolute(out)
	var stem := file.get_basename()
	SafeFiles.write_text(out.path_join(stem + ".prompt.txt"), prompt + "\n")
	if sketch != null:
		SafeFiles.save_png(sketch, out.path_join(stem + ".layout.png"))
	_say("Dry run: nothing sent. %s in %s.\n%s" % ["The prompt and the layout sketch are" if sketch != null else "The prompt is", out, prompt])
	return 0


## The checks, the reservation, the call and the ledger. {ok, code (when not ok), image, result, cost_usd, calls}.
func _paid_call(tree: SceneTree, args: Dictionary, path: String, model: String, size: String, prompt: String, images: Array,
		aspect: String, estimate: float, label: String) -> Dictionary:
	var no := {"ok": false, "code": 2}
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV) and CampaignTemplate.dir_override == "":
		_say("Refused: while %s is set (test runs) nothing is written into the shipped templates." % ConfigManager.ASSETS_READONLY_ENV)
		return no
	var side := TemplateCheck.sidecar(path)
	var calls: Array = (side["calls"] as Array).duplicate(true) if typeof(side.get("calls")) == TYPE_ARRAY else []
	if calls.size() >= MAX_CALLS:
		_say("Refused: %s was requested %d times already (the first picture and one more)." % [path.get_file(), calls.size()])
		return no
	if FileAccess.file_exists(path) and not args.has("again"):
		_say("Refused: %s exists. Make it once more with --again (at most once)." % path.get_file())
		return no
	if not GeminiHttp.has_api_key():
		_say(GeminiHttp.NO_KEY_MESSAGE)
		return no
	var ledger := str(args.get("ledger", ""))
	if ledger == "" or not FileAccess.file_exists(ledger):
		_say("Refused: no spend ledger (--ledger=<program>): every paid call is reserved there first.")
		return no
	var client := GeminiImageClient.new()
	client.images_required = false
	tree.root.add_child(client)
	var listed: Dictionary = await client.list_models()
	var v := GeminiImageClient.validate_model(model, listed.get("models", [])) if listed["ok"] else {"ok": false, "error": listed["error"]}
	if not v["ok"]:
		client.queue_free()
		_say(str(v["error"]))
		return no
	var reserved := _ledger(ledger, PackedStringArray(["reserve", "%.2f" % maxf(0.01, estimate), label]))
	if int(reserved["code"]) != 0 or not str(reserved["out"]).begins_with("RESERVED "):
		client.queue_free()
		_say("Refused by the spend ledger: %s" % reserved["out"])
		return no
	var entry := str(reserved["out"]).get_slice(" ", 1)
	_say("Reserved %s in the spend ledger (%s)." % [PortraitCatalog.format_usd(estimate), entry])
	var r: Dictionary = await client.generate(model, prompt, images, size, aspect)
	client.queue_free()
	var cost := 0.0
	if str(r.get("billed", "maybe")) != "no":
		cost = StandInCatalog.actual_cost_usd(model, r.get("usage", {}))
		if cost < 0.0:
			cost = estimate
	var committed := _ledger(ledger, PackedStringArray(["commit", entry, "%.4f" % cost]))
	if int(committed["code"]) != 0:
		_say("⚠ The spend ledger did not take the cost: %s" % committed["out"])
	_say("Cost %s (billed: %s). Spend ledger: %s" % [PortraitCatalog.format_usd(cost), r.get("billed", "maybe"), _total(ledger)])
	var attempt := {"at": CampaignStore.now_iso(), "model": model, "size": size, "aspect": aspect, "estimate_usd": estimate,
		"cost_usd": snappedf(cost, 0.0001), "billed": str(r.get("billed", "maybe")), "ok": bool(r.get("ok", false)),
		"finish_reason": str(r.get("finish_reason", "")), "error": str(r.get("error", ""))}
	if str(attempt["billed"]) != "no":
		calls.append(attempt)
	var out := {"ok": false, "code": 1, "image": null, "result": r, "cost_usd": cost, "calls": calls, "prompt": prompt,
		"model": model, "size": size}
	if not r.get("ok", false):
		_say("No picture: %s" % r.get("error", ""))
		if str(attempt["billed"]) != "no":
			_write_sidecar(path, side.merged({"calls": calls}, true))
		return out
	var img := Image.new()
	var bytes: PackedByteArray = r["image"]
	if (img.load_png_from_buffer(bytes) if str(r.get("mime", "")) == "image/png" else img.load_jpg_from_buffer(bytes)) != OK:
		_say("The picture could not be decoded.")
		_write_sidecar(path, side.merged({"calls": calls}, true))
		return out
	out["ok"] = true
	out["image"] = img
	return out


## The picture and its sidecar (<name>.json: prompt, model, size, cost, grid, every paid call) into the template's folder,
## which gets its .gdignore.
func _write(path: String, bytes: PackedByteArray, meta: Dictionary, r: Dictionary) -> bool:
	var dir := path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	if not FileAccess.file_exists(dir.path_join(CampaignTemplate.IGNORE_FILE)):
		SafeFiles.write_text(dir.path_join(CampaignTemplate.IGNORE_FILE), "")
	if SafeFiles.write_bytes(path, bytes) != OK:
		_say("Not written: %s" % SafeFiles.last_error)
		return false
	var calls: Array = r["calls"]
	var total := 0.0
	for c: Dictionary in calls:
		total += float(c.get("cost_usd", 0.0))
	var side := meta.duplicate()
	side.merge({"prompt": r["prompt"], "model": r["model"], "size": r["size"], "cost_usd": snappedf(float(r["cost_usd"]), 0.0001),
		"total_cost_usd": snappedf(total, 0.0001), "created": CampaignStore.now_iso(), "calls": calls})
	_write_sidecar(path, side)
	_say("Written: %s (%d KB) and its sidecar." % [path, int(bytes.size() / 1024.0)])
	return true


func _write_sidecar(path: String, data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	SafeFiles.write_text(path.get_basename() + ".json", JSON.stringify(data, "  ") + "\n")


## Runs the ledger program ("<file>.py" through python3): {code, out}.
func _ledger(ledger: String, argv: PackedStringArray) -> Dictionary:
	var exe := ledger
	var full := argv
	if ledger.get_extension().to_lower() == "py":
		exe = "python3"
		full = PackedStringArray([ledger]) + argv
	var out := []
	var code := OS.execute(exe, full, out, true)
	return {"code": code, "out": str(out[0]).strip_edges() if not out.is_empty() else ""}


## "$0.21 spent, $0.00 reserved, cap $10.00" from the ledger's total ("<spent> <reserved> <cap>").
func _total(ledger: String) -> String:
	var r := _ledger(ledger, PackedStringArray(["total"]))
	var parts := str(r["out"]).split(" ", false)
	if int(r["code"]) != 0 or parts.size() < 3:
		return "unknown (%s)" % r["out"]
	return "$%.2f spent, $%.2f reserved, cap $%.2f" % [parts[0].to_float(), parts[1].to_float(), parts[2].to_float()]


func _stop(text: String) -> int:
	_say(text)
	return 2


func _say(text: String) -> void:
	lines.append(text)
	print("template art: ", text)
