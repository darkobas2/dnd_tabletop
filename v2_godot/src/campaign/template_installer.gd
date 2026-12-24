class_name TemplateInstaller
extends RefCounted

## Installs a template as a private campaign: maps linked (never copied) — an encounter's own map with the library map
## beside it as a variant, else the library map —, grids, walls, SRD monsters with their tokens, the ready-made
## characters as the party, and the texts where the campaign's own features keep them: read-aloud texts, handouts,
## tracked quests, the loot each encounter holds, milestones, and the DM's notes.

## Generated tokens are hidden files in the encounter folder: neither app lists them as tokens or maps.
const TOKEN_PREFIX := ".token "
## V1 lists an image whose name holds one of these (or "WxH") as a map, even a hidden one.
const V1_MAP_WORDS: PackedStringArray = ["map", "ambush", "treetops", "floor", "room"]
## encounter.json / campaign.json key naming the template and keeping its numbers (level, difficulty, monsters, party
## cells, the party size it is counted for).
const KEY := "template"
## encounter.json party_start key of the template's party cells, for characters without a place of their own.
const ANY_CHARACTER := "*"
## The variant label of the library map beside an encounter's own map.
const LIBRARY_LABEL := "Library map"


## [param options]: ruleset, title, party (character ids), party_size (else the party's, else the written one),
## characters (true: the template's ready-made characters fill the party up to its size), library, language (its
## texts from that translation, CampaignTemplate.languages()). {ok, error, dir,
## encounters (the maps, in play order), prelude (the opening scene's folder, "" = none), warnings, linked, own_maps, generic_tokens, party_size, characters (the ready-made ones created)}.
static func install(template: Variant, options: Dictionary = {}) -> Dictionary:
	var out := {"ok": false, "error": "", "dir": "", "encounters": [], "prelude": "", "warnings": PackedStringArray(), "linked": 0,
		"own_maps": 0, "generic_tokens": 0, "party_size": 0, "characters": PackedStringArray()}
	var t: Dictionary = {}
	if typeof(template) == TYPE_DICTIONARY:
		t = template
	else:
		var r := CampaignTemplate.load_template(str(template), str(options.get("language", "")))
		if not r["ok"]:
			out["error"] = r["error"]
			return out
		t = r["data"]
	var why := CampaignStore.writable_error()
	if why != "":
		out["error"] = why
		return out
	var sets := CampaignTemplate.rulesets(t)
	var ruleset := str(options.get("ruleset", sets[0] if not sets.is_empty() else RulesDB.DEFAULT_RULESET))
	if not ruleset in sets:
		out["error"] = "%s is not written for %s" % [t.get("title", "?"), ruleset]
		return out
	var party := PackedStringArray(options.get("party", []))
	var size := Coerce.to_int(options.get("party_size"), 0)
	if size < 1:
		size = party.size() if not party.is_empty() else CampaignTemplate.balance_party(t)
	size = clampi(size, 1, 20)
	out["party_size"] = size
	var ctx := {"t": t, "ruleset": ruleset, "db": RulesDB.load_ruleset(ruleset),
		"library": str(options.get("library", CampaignTemplate.library_dir())),
		"party": party, "party_size": size, "warnings": [], "generic_tokens": 0}
	var block := campaign_block(t)
	block["balanced_for"] = size
	block[CampaignLanguage.KEY] = Coerce.to_str(t.get("language"), "en")
	ctx["quest_ids"] = _new_ids(t, "quests", "q_")
	var dir := CampaignStore.create_campaign({"title": str(options.get("title", t.get("title", "Campaign"))),
		"code": str(t.get("code", "")), "ruleset": ruleset, "advancement": str(t.get("advancement", "milestone")),
		"party": Array(party), "source": {"kind": "homebrew", "product": str(t.get("title", ""))}, KEY: block})
	if dir == "":
		out["error"] = CampaignStore.last_error
		return out
	out["dir"] = dir
	ctx["dir"] = dir
	if Coerce.to_bool(options.get("characters"), false):
		var made := TemplatePregens.install(t, ruleset, size - party.size(), ctx["warnings"])
		if not made.is_empty():
			party.append_array(made)
			ctx["party"] = party
			out["characters"] = made
			if CampaignStore.update_campaign(dir, {"party": Array(party)}) != OK:
				(ctx["warnings"] as Array).append("The ready-made characters are not in the party: %s" % CampaignStore.last_error)
	var plan := _plan(t)
	for i in plan.size():
		var p: Dictionary = plan[i]
		if int(p["number"]) == 1:
			var made := CampaignStore.add_chapter(dir, str(p["chapter"]["title"]), int(p["chapter_index"]) + 1)
			if made == "":
				out["error"] = CampaignStore.last_error
				return _finish(out, ctx)
			p["chapter_folder"] = made
		else:
			p["chapter_folder"] = plan[i - 1]["chapter_folder"]
		p["folder"] = CampaignStore.numbered_folder(int(p["number"]), str(p["enc"].get("title", "")))
	for i in plan.size():
		var p: Dictionary = plan[i]
		var next_id := ""
		if i + 1 < plan.size():
			var q: Dictionary = plan[i + 1]
			next_id = CampaignStore.encounter_id(str(q.get("chapter_folder", "")), str(q["folder"]))
		p["first"] = i == 0 and not t.get("prelude") is Dictionary
		p["last_of_chapter"] = i + 1 == plan.size() or int(plan[i + 1]["chapter_index"]) != int(p["chapter_index"])
		p["quest_ends"] = _quests_ending(plan, i)
		var res := _install_encounter(ctx, p, next_id)
		if str(res["error"]) != "":
			out["error"] = res["error"]
			return _finish(out, ctx)
		out["linked"] = int(out["linked"]) + (1 if res["linked"] else 0)
		out["own_maps"] = int(out["own_maps"]) + (1 if res["own"] else 0)
		(out["encounters"] as Array).append(res["path"])
		p["id"] = CampaignStore.encounter_id(str(p["chapter_folder"]), str(res["path"]).get_file())
		p["title"] = str(p["enc"].get("title", ""))
	var err := _write_story(ctx, plan)
	if err != "":
		out["error"] = err
		return _finish(out, ctx)
	if not plan.is_empty() and t.get("prelude") is Dictionary:
		var pre := _install_prelude(dir, t, str(plan[0]["chapter_folder"]), str(out["encounters"][0]).get_file())
		if str(pre["error"]) != "":
			(ctx["warnings"] as Array).append("The prelude scene: " + str(pre["error"]))
		else:
			out["prelude"] = pre["path"]
	out["ok"] = true
	return _finish(out, ctx)


## The template's opening scene ("prelude": {title, read_aloud, notes}) before [param first_folder], the first
## encounter in [param chapter_folder]: its texts, the campaign's pitch and hooks and its own notes for the DM, and the
## template block {id, prelude: true}. {path, error}.
static func _install_prelude(dir: String, t: Dictionary, chapter_folder: String, first_folder: String) -> Dictionary:
	var pre: Dictionary = t["prelude"]
	var title := Coerce.to_str(pre.get("title"), "Prelude")
	var enc_dir := CampaignStore.add_scene(dir, chapter_folder, title, first_folder)
	if enc_dir == "":
		return {"path": "", "error": CampaignStore.last_error}
	var fields := {"read_aloud": (pre.get("read_aloud", []) as Array).duplicate(true) if pre.get("read_aloud") is Array else [],
		"notes": notes_text(t, {}, pre, true), KEY: {"id": str(t.get("id", "")), "version": CampaignTemplate.VERSION,
			"prelude": true}}
	if CampaignStore.update_encounter(enc_dir, fields) != OK:
		return {"path": enc_dir, "error": CampaignStore.last_error}
	var enc := CampaignScanner.scan_encounter(dir, chapter_folder, enc_dir.get_file(), CampaignStore.new_progress())
	if CampaignRun.prepare(enc)["ok"]:
		CampaignStore.update_encounter_progress(dir, str(enc["id"]), {"status": "ready"})
	return {"path": enc_dir, "error": ""}


## Adds the template's prelude scene to campaign [param dir] installed before templates had one, in the language its
## texts were installed in; the rest of the campaign stays as it is (its first encounter keeps the pitch in its notes).
## {ok, error, added (false: no template, no prelude, or it has one already), path}.
static func add_prelude(dir: String) -> Dictionary:
	var out := {"ok": false, "error": "", "added": false, "path": ""}
	var id := CampaignLanguage.template_id(dir)
	if id == "":
		out["ok"] = true
		return out
	var scan := CampaignScanner.scan(dir)
	var first := {}
	for ch: Dictionary in scan["chapters"]:
		for e: Dictionary in ch["encounters"]:
			var b: Variant = (e["data"] as Dictionary).get(KEY)
			if b is Dictionary and bool((b as Dictionary).get("prelude", false)):
				out["ok"] = true
				return out
			if first.is_empty():
				first = e
	var lang := CampaignLanguage.installed(dir)
	var r := CampaignTemplate.load_template(id, "" if lang == "en" else lang)
	if not r["ok"]:
		out["error"] = r["error"]
		return out
	if not (r["data"] as Dictionary).get("prelude") is Dictionary or first.is_empty():
		out["ok"] = true
		return out
	var pre := _install_prelude(dir, r["data"], str(first["chapter"]), str(first["folder"]))
	out["path"] = pre["path"]
	out["error"] = pre["error"]
	out["ok"] = str(pre["error"]) == ""
	out["added"] = out["ok"]
	if out["ok"]:
		var c := CampaignStore.load_campaign(dir)
		var block: Dictionary = ((c["data"] as Dictionary).get(KEY, {}) as Dictionary).duplicate() if c["ok"] else {}
		if not block.has(CampaignLanguage.KEY):
			block[CampaignLanguage.KEY] = lang
			CampaignStore.update_campaign(dir, {KEY: block})
	return out


## The template's encounters in play order: [{chapter, chapter_index, number, enc}].
static func plan_of(t: Dictionary) -> Array:
	return _plan(t)


## Fresh ids ([param prefix] + random) for the template's quests or handouts ([param key]): template id -> id.
static func _new_ids(t: Dictionary, key: String, prefix: String) -> Dictionary:
	var out := {}
	for e: Variant in (t[key] if typeof(t.get(key)) == TYPE_ARRAY else []):
		if typeof(e) == TYPE_DICTIONARY and str((e as Dictionary).get("id", "")) != "":
			out[str(e["id"])] = CampaignLoot.new_id(prefix)
	return out


## The template quests encounter [param i] names that no later encounter names: the ones it resolves.
static func _quests_ending(plan: Array, i: int) -> PackedStringArray:
	var out := PackedStringArray()
	for q: Variant in (plan[i]["enc"].get("quests", []) as Array):
		var later := false
		for j in range(i + 1, plan.size()):
			later = later or (plan[j]["enc"].get("quests", []) as Array).has(q)
		if not later:
			out.append(str(q))
	return out


## The template's handouts into campaign.json (each with the first encounter that hands it out) and its quests into
## progress.json as open quests (where they start, their text and reward as notes). "" or the error.
static func _write_story(ctx: Dictionary, plan: Array) -> String:
	var t: Dictionary = ctx["t"]
	var dir: String = ctx["dir"]
	var first_of := func(key: String, id: String) -> Dictionary:
		for p: Dictionary in plan:
			if (p["enc"].get(key, []) as Array).has(id):
				return p
		return {}
	var handouts := []
	for h: Variant in (t["handouts"] if typeof(t.get("handouts")) == TYPE_ARRAY else []):
		if typeof(h) != TYPE_DICTIONARY or str((h as Dictionary).get("id", "")) == "":
			continue
		var at: Dictionary = first_of.call("handouts", str(h["id"]))
		handouts.append({"id": CampaignLoot.new_id("h_"), "title": str(h.get("title", "Handout")).left(CampaignHandouts.MAX_TITLE),
			"kind": "text", "text": str(h.get("text", "")).left(CampaignHandouts.MAX_TEXT), "file": "",
			"encounter": str(at.get("id", "")), "created": CampaignStore.now_iso(), KEY: str(h["id"])})
	if not handouts.is_empty() and CampaignStore.modify_campaign(dir, func(m: Dictionary) -> Dictionary:
			m["handouts"] = handouts
			return m) != OK:
		return CampaignStore.last_error
	var quests := []
	var ids: Dictionary = ctx["quest_ids"]
	for q: Variant in (t["quests"] if typeof(t.get("quests")) == TYPE_ARRAY else []):
		if typeof(q) != TYPE_DICTIONARY or not ids.has(str((q as Dictionary).get("id", ""))):
			continue
		var at: Dictionary = first_of.call("quests", str(q["id"]))
		var reward := str(q.get("reward", "")).strip_edges()
		var entry := CampaignJournal.new_quest(str(q.get("title", "Quest")), str(q.get("text", "")) +
			("\n\nReward: %s" % reward if reward != "" else ""), {"encounter": str(at.get("id", "")), "title": str(at.get("title", ""))}
			if not at.is_empty() else {})
		entry["id"] = ids[str(q["id"])]
		entry[KEY] = str(q["id"])
		quests.append(entry)
	if not quests.is_empty() and CampaignStore.modify_progress(dir, func(p: Dictionary) -> Dictionary:
			p["quests"] = quests
			return p) != OK:
		return CampaignStore.last_error
	return ""


## The encounters in play order with their chapters: [{chapter, chapter_index, number, enc}].
static func _plan(t: Dictionary) -> Array:
	var out := []
	var ci := 0
	for ch: Variant in CampaignTemplate.chapters(t):
		var n := 0
		for e: Variant in ((ch as Dictionary).get("encounters", []) if typeof(ch) == TYPE_DICTIONARY else []):
			if typeof(e) == TYPE_DICTIONARY:
				n += 1
				out.append({"chapter": ch, "chapter_index": ci, "number": n, "enc": e})
		ci += 1
	return out


## The campaign folder is brand new: the rolling backups its own first edits made are dropped.
static func _finish(out: Dictionary, ctx: Dictionary) -> Dictionary:
	out["warnings"] = PackedStringArray(ctx["warnings"])
	out["generic_tokens"] = ctx["generic_tokens"]
	if str(out["dir"]) != "":
		_drop_backups(str(out["dir"]), 0)
	return out


static func _install_encounter(ctx: Dictionary, p: Dictionary, next_id: String) -> Dictionary:
	var out := {"error": "", "path": "", "linked": false, "own": false}
	var t: Dictionary = ctx["t"]
	var e: Dictionary = p["enc"]
	var warnings: Array = ctx["warnings"]
	var db: RulesDB = ctx["db"]
	var title := str(e.get("title", "Encounter %d" % int(p["number"])))
	var own := CampaignTemplate.own_map(t, e)
	var own_path := str(own.get("path", ""))
	var own_px := Vector2(ImageHeader.read_size(own_path)) if own_path != "" and FileAccess.file_exists(own_path) else Vector2.ZERO
	var own_cal := CampaignTemplate.own_calibration(own, own_px)
	if not own.is_empty() and own_cal.is_empty():
		warnings.append("%s: its own map %s is missing: the library map is used" % [title, own.get("file", "")])
	var src := CampaignTemplate.map_path(e, str(ctx["library"]))
	var px := Vector2(ImageHeader.read_size(src)) if src != "" and FileAccess.file_exists(src) else Vector2.ZERO
	var cal := CampaignTemplate.calibration(e, src, px) if px.x > 0.0 else {}
	if own_cal.is_empty():
		if px.x <= 0.0:
			warnings.append("%s: map %s is not in the library: add one in the Campaign tab" % [title, src])
		elif cal.is_empty():
			warnings.append("%s: no grid for %s" % [title, src.get_file()])
	var base := CampaignImport.base_name(CampaignStore.safe_name(str(t.get("code", ""))), str(p["chapter_folder"]),
		str(p["folder"]), title)
	var taken := {}
	var map_name := ""
	var lib_name := ""
	if not own_cal.is_empty():
		map_name = CampaignStore.unique_map_name("%s - %dx%d.%s" % [base, int(own_cal["cols"]), int(own_cal["rows"]),
			own_path.get_extension().to_lower()])
		taken[map_name.to_lower()] = true
	if not cal.is_empty():
		lib_name = CampaignStore.unique_map_name("%s%s - %dx%d.%s" % [base, " (library)" if map_name != "" else "",
			int(cal["cols"]), int(cal["rows"]), src.get_extension().to_lower()], taken)
		if map_name == "":
			map_name = lib_name
			lib_name = ""
	var rows := []
	var standing := {} # cells under the starting creatures and the party: never walls
	for c in CampaignTemplate.party_cells(e):
		standing[c] = true
	var tokens := {} # generic token file -> [label, creature type]
	var links := {} # hidden token file -> the template's token it links to
	var groups := []
	var xp := 0
	var size := int(ctx["party_size"])
	var fitted := CampaignTemplate.groups_for_party(e, str(ctx["ruleset"]), db, size, CampaignTemplate.balance_party(t))
	for g: Dictionary in fitted["groups"]:
		var mon: Dictionary = g["monster"]
		if mon.is_empty():
			warnings.append("%s: no monster %s in %s" % [title, g["srd"], ctx["ruleset"]])
			continue
		if int(g["count"]) == 0:
			continue
		var label := str(g["label"])
		var token := ""
		var own_token := template_token(t, str(g.get("token", "")))
		if own_token != "":
			token = generic_token_file(label, tokens.size() + links.size() + 1)
			if (tokens.has(token) or links.has(token)) and links.get(token, "") != own_token:
				token = generic_token_file("", tokens.size() + links.size() + 1)
			links[token] = own_token
		else:
			token = _token_for(g, mon, label)
		if token == "":
			token = generic_token_file(label, tokens.size() + links.size() + 1)
			if links.has(token):
				token = generic_token_file("", tokens.size() + links.size() + 1)
			tokens[token] = [label, str(mon.get("type", ""))]
		rows.append_array(_rows(g, mon, str(ctx["ruleset"]), token, label))
		var n := MonsterFields.footprint(mon)
		for p0: Vector2i in g["cells"]:
			for dy in n:
				for dx in n:
					standing[p0 + Vector2i(dx, dy)] = true
		var group := {"srd": g["srd"], "count": g["count"], "name": label}
		if g["ally"]:
			group["ally"] = true
		else:
			xp += Coerce.to_int(mon.get("xp"), 0) * int(g["count"])
		groups.append(group)
	var m: Dictionary = e.get("map", {})
	var library_source := {"kind": "library", "category": str(m.get("category", "")), "file": str(m.get("file", ""))}
	var main_source := library_source
	if not own_cal.is_empty():
		var side := TemplateCheck.sidecar(own_path)
		main_source = {"kind": "ai", "model": Coerce.to_str(side.get("model"), ""), "size": Coerce.to_str(side.get("size"), ""),
			"template": str(t.get("id", "")), "file": str(own["file"])}
	var quest_ids: Dictionary = ctx["quest_ids"]
	var quests := []
	for q: Variant in (e.get("quests", []) as Array):
		if quest_ids.has(str(q)):
			var ref := {"id": quest_ids[str(q)]}
			if (p["quest_ends"] as PackedStringArray).has(str(q)):
				ref["ends"] = true
			quests.append(ref)
	var fields := {"map": map_name, "rights": CampaignStore.PRIVATE_RIGHTS, "map_source": main_source, "creatures": rows,
		"read_aloud": (e.get("read_aloud", []) as Array).duplicate(true), "xp": xp,
		"notes": notes_text(t, p["chapter"], e, p.get("first", false), int(p["number"]) == 1,
			CampaignTemplate.party_size_line(t, e, str(ctx["ruleset"]), db)),
		"loot": planned_loot(e.get("loot")), "quests": quests,
		"next": [next_id] if next_id != "" else [], "party_start": _party_start(e, ctx["party"]),
		KEY: encounter_block(t, e, groups, size)}
	if lib_name != "":
		fields["variants"] = [{"file": lib_name, "label": LIBRARY_LABEL, "source": library_source}]
	var milestone := milestone_of(p["chapter"], e, p.get("last_of_chapter", false))
	if milestone != "":
		fields["milestone"] = milestone
	var enc_dir := CampaignStore.add_encounter(str(ctx["dir"]), str(p["chapter_folder"]), title, fields, int(p["number"]))
	if enc_dir == "":
		out["error"] = CampaignStore.last_error
		return out
	out["path"] = enc_dir
	for file: String in tokens:
		if GenericToken.write(enc_dir.path_join(file), str(tokens[file][0]), str(tokens[file][1])) == OK:
			ctx["generic_tokens"] = int(ctx["generic_tokens"]) + 1
		else:
			warnings.append("%s: token %s not written" % [title, file])
	for file: String in links:
		if not _link(str(links[file]), enc_dir.path_join(file)) and SafeFiles.copy_file(str(links[file]), enc_dir.path_join(file)) != OK:
			warnings.append("%s: token %s not linked or copied" % [title, str(links[file]).get_file()])
	if map_name == "":
		return out
	var main_src := own_path if not own_cal.is_empty() else src
	var main_cal := own_cal if not own_cal.is_empty() else cal
	var main_spec := CampaignTemplate.own_walls_spec(e) if not own_cal.is_empty() else CampaignTemplate.walls_spec(e)
	if not _link(main_src, enc_dir.path_join(map_name)):
		warnings.append("%s: %s could not be linked (no symbolic links here): add the map in the Campaign tab" % [
			title, main_src.get_file()])
		CampaignStore.update_encounter(enc_dir, {"map": "", "variants": []})
		return out
	out["linked"] = true
	out["own"] = not own_cal.is_empty()
	_set_up_map(enc_dir, map_name, main_src, main_cal, main_spec, standing, title, warnings)
	if lib_name != "":
		if _link(src, enc_dir.path_join(lib_name)):
			_set_up_map(enc_dir, lib_name, src, cal, CampaignTemplate.walls_spec(e), standing, title, warnings)
		else:
			warnings.append("%s: the library map %s could not be linked" % [title, src.get_file()])
			CampaignStore.update_encounter(enc_dir, {"variants": []})
	var enc := CampaignScanner.scan_encounter(str(ctx["dir"]), str(p["chapter_folder"]), enc_dir.get_file(),
		CampaignStore.new_progress())
	var prep := CampaignRun.prepare(enc)
	if not prep["ok"]:
		warnings.append("%s: not prepared (%s)" % [title, prep["error"]])
	else:
		CampaignStore.update_encounter_progress(str(ctx["dir"]), str(enc["id"]), {"status": "ready"})
	return out


## A linked map's grid (campaigns/config.json) and its walls (config.json walls_by_map), never on [param standing].
static func _set_up_map(enc_dir: String, map_name: String, src: String, cal: Dictionary, spec: Dictionary, standing: Dictionary,
		title: String, warnings: Array) -> void:
	if MapCalibration.save(CampaignStore.root_dir(), map_name, cal) != OK:
		warnings.append("%s: grid not saved (%s)" % [title, ConfigManager.last_error])
	var w := CampaignTemplate.spec_wall_cells(spec, src, cal)
	if str(w["error"]) != "":
		warnings.append("%s: walls not suggested (%s)" % [title, w["error"]])
	var walls: Array[Vector2i] = []
	for c: Vector2i in w["cells"]:
		if not standing.has(c):
			walls.append(c)
	if walls.is_empty():
		return
	var state := ConfigManager.load_encounter(enc_dir, map_name)
	for c in walls:
		state.set_wall(c, true) # one cell at a time: no "Painted N wall cells" line in the new log
	if ConfigManager.save_encounter(state) != OK:
		warnings.append("%s: walls not saved (%s)" % [title, ConfigManager.last_error])


## The template's own token file of a group's [param token] ("tokens/<file>"), "" when it names none or the file is
## missing (the DM's folders, MonsterTokens or a generic token then serve).
static func template_token(t: Dictionary, token: String) -> String:
	if not CampaignTemplate.is_template_token(token):
		return ""
	var path := CampaignTemplate.template_file(str(t.get("id", "")), token, CampaignTemplate.TOKENS_FOLDER)
	return path if path != "" and FileAccess.file_exists(path) else ""


## Template id -> the campaign folders installed from it (campaign.json's template block): [dirs].
static func installed() -> Dictionary:
	var out := {}
	for c in CampaignScanner.campaigns():
		var r := CampaignStore.load_campaign(str(c["dir"]))
		var block: Variant = (r["data"] as Dictionary).get(KEY) if r["ok"] else null
		var id := Coerce.to_str((block as Dictionary).get("id"), "") if typeof(block) == TYPE_DICTIONARY else ""
		if id != "":
			var dirs: Array = out.get(id, [])
			dirs.append(str(c["dir"]))
			out[id] = dirs
	return out


## ".token <label>.png", or ".token <n>.png" when the label would make V1 take the file for a map.
static func generic_token_file(label: String, n: int) -> String:
	var name := CampaignStore.safe_name(label)
	var lower := name.to_lower()
	var v1_map := GridGeometry.filename_dims(name) != Vector2i.ZERO or name == ""
	for w in V1_MAP_WORDS:
		v1_map = v1_map or lower.contains(w)
	return TOKEN_PREFIX + (str(n) if v1_map else name) + ".png"


## encounter.json rows of one monster group (its "cells"): one row per named creature, else one row for the group;
## allies are marked so the encounter's XP and balance leave them out.
static func _rows(g: Dictionary, mon: Dictionary, ruleset: String, token: String, label: String) -> Array:
	var out := []
	var positions: Array[Vector2i] = g["cells"]
	var names: PackedStringArray = g["names"]
	var count: int = g["count"]
	var per_creature := not names.is_empty()
	for i in (count if per_creature else 1):
		var row := MonsterFields.encounter_row(mon, ruleset, token, 1 if per_creature else count)
		row["name"] = names[i] if per_creature and i < names.size() else label
		var cells := []
		for c: Vector2i in (positions.slice(i, i + 1) if per_creature else positions):
			cells.append([c.x, c.y])
		row["positions"] = cells
		if g["hidden"]:
			row["hidden"] = true
		if g["ally"]:
			row["ally"] = true
		out.append(row)
	return out


## The template's token when the DM has it, else MonsterTokens on the stat block's, then the group's name; "" for none.
static func _token_for(g: Dictionary, mon: Dictionary, label: String) -> String:
	var wanted := str(g.get("token", ""))
	if wanted != "" and not CampaignTemplate.is_template_token(wanted) and CampaignRun.token_path(wanted, "") != "":
		return wanted
	var path := MonsterTokens.find(str(mon.get("name", "")))
	if path == "":
		path = MonsterTokens.find(label)
	return path.get_file()


## {character id: [x, y]} for the given party, and the template's cells under ANY_CHARACTER for the others.
static func _party_start(e: Dictionary, party: PackedStringArray) -> Dictionary:
	var cells := CampaignTemplate.party_cells(e)
	var out := {}
	var any := []
	for c in cells:
		any.append([c.x, c.y])
	if not any.is_empty():
		out[ANY_CHARACTER] = any
	for i in mini(party.size(), cells.size()):
		out[party[i]] = [cells[i].x, cells[i].y]
	return out


## Relative when both lie under BASE, so the campaigns move with it.
static func _link(src: String, target: String) -> bool:
	var da := DirAccess.open(target.get_base_dir())
	if da == null or da.create_link(relative_path(target.get_base_dir(), src), target) != OK:
		return false
	if FileAccess.file_exists(target):
		return true
	DirAccess.remove_absolute(target)
	return false


## [param path] relative to the folder [param from] when both lie under BASE, else [param path] itself.
static func relative_path(from: String, path: String) -> String:
	var base := ConfigManager.get_base_dir() + "/"
	var a := ConfigManager.absolute_path(from)
	var b := ConfigManager.absolute_path(path)
	if not a.begins_with(base) or not b.begins_with(base):
		return b
	var fa := a.split("/", false)
	var fb := b.split("/", false)
	var i := 0
	while i < fa.size() and i < fb.size() - 1 and fa[i] == fb[i]:
		i += 1
	var parts := PackedStringArray()
	for j in range(i, fa.size()):
		parts.append("..")
	parts.append_array(fb.slice(i))
	return "/".join(parts)


static func _drop_backups(dir: String, depth: int) -> void:
	if depth > 3:
		return
	for f in DirAccess.get_files_at(dir):
		if f.contains(".json.bak-"):
			DirAccess.remove_absolute(dir.path_join(f))
	for d in SafeFiles.subfolders(dir):
		_drop_backups(dir.path_join(d), depth + 1)


## The DM's notes of an encounter: the campaign's pitch and hooks ([param first]: its first encounter), the chapter's
## summary ([param chapter_first]: the chapter's first encounter), the note sections (tactics, terrain, secrets, people,
## afterwards) and [param size_line] (CampaignTemplate.party_size_line()). Read-aloud texts, handouts, quests, loot, XP
## and milestones have their own places (encounter.json, campaign.json, progress.json).
static func notes_text(t: Dictionary, ch: Dictionary, e: Dictionary, first: bool = false, chapter_first: bool = false,
		size_line: String = "") -> String:
	var parts := PackedStringArray()
	if first:
		var pitch := str(t.get("pitch", "")).strip_edges()
		if pitch != "":
			parts.append("The campaign: %s" % pitch)
		var hooks := PackedStringArray()
		for h: Variant in (t["hooks"] if typeof(t.get("hooks")) == TYPE_ARRAY else []):
			if str(h).strip_edges() != "":
				hooks.append("• " + str(h).strip_edges())
		if not hooks.is_empty():
			parts.append("Hooks:\n" + "\n".join(hooks))
	var summary := str(ch.get("summary", "")).strip_edges()
	if chapter_first and summary != "":
		parts.append("%s: %s" % [str(ch.get("title", "Chapter")), summary])
	parts.append_array(CampaignTemplate.note_lines(e))
	if size_line != "":
		parts.append(size_line)
	return "\n\n".join(parts)


## The milestone reached when encounter [param e] ends: its own, else its chapter's when it is the chapter's last
## ([param last_of_chapter]); "" for none.
static func milestone_of(ch: Dictionary, e: Dictionary, last_of_chapter: bool) -> String:
	var own := str(e.get("milestone", "")).strip_edges()
	if own != "" or not last_of_chapter:
		return own
	return str(ch.get("milestone", "")).strip_edges()


## The template loot {coins, items, other} as encounter.json "loot": [{name, qty, coins?}] (coins first, then the items
## counted, then the other things), what CampaignRun.record_loot() makes found loot of.
static func planned_loot(loot: Variant) -> Array:
	var out := []
	if typeof(loot) != TYPE_DICTIONARY:
		return out
	var l: Dictionary = loot
	var coins := CampaignLoot.clean_coins(l.get("coins"))
	if not coins.is_empty():
		out.append({"name": CampaignLoot.COIN_NAME, "qty": 1, "coins": coins})
	var counts := {}
	var order := PackedStringArray()
	for it: Variant in (l["items"] if typeof(l.get("items")) == TYPE_ARRAY else []):
		var name := str(it).strip_edges()
		if name == "":
			continue
		if not counts.has(name):
			order.append(name)
		counts[name] = int(counts.get(name, 0)) + 1
	for name in order:
		out.append({"name": name, "qty": counts[name]})
	var other := Coerce.to_str(l.get("other"), "").strip_edges()
	if other != "":
		out.append({"name": other, "qty": 1})
	return out


## campaign.json's template block: where the campaign came from (its pitch and hooks are the first encounter's notes,
## its handouts and quests the campaign's own).
static func campaign_block(t: Dictionary) -> Dictionary:
	return {"id": str(t.get("id", "")), "version": CampaignTemplate.VERSION, "kind": str(t.get("kind", "campaign")),
		"levels": t.get("levels", []), "party_size": t.get("party_size", [])}


## encounter.json's template block: level, difficulty, monster groups, party cells and the party size they are counted
## for (EncounterBalance reads it).
static func encounter_block(t: Dictionary, e: Dictionary, groups: Array, party: int = 0) -> Dictionary:
	return {"id": str(t.get("id", "")), "version": CampaignTemplate.VERSION, "level": Coerce.to_int(e.get("level"), 1),
		"difficulty": str(e.get("difficulty", "")), "monsters": groups, "party_cells": e.get("party_cells", []),
		"balanced_for": party if party > 0 else CampaignTemplate.balance_party(t)}
