extends SceneTree

## Checks templates and draws each encounter on the map it opens on (its own, else the library's): grid with cell numbers,
## walls (red), party (blue), monsters (allies green; the cells a bigger party adds as rings) and prints the math per
## party size. --characters prints each ready-made character's builds: every level's choices with their options, the
## spell lists, HP, AC and problems. Exits 1 on errors.
##   godot --headless --path . -s res://tools/campaign_templates/template_preview.gd -- [id ...] [--ruleset=srd-5.1]
##     [--out=<dir>] [--scale=2] [--only=<chapter.encounter>] [--characters]

const GROUP_COLORS: Array[Color] = [Color("#e8463a"), Color("#f2a33a"), Color("#d84ad8"), Color("#3ad8c8"),
	Color("#b8e83a"), Color("#ffffff")]
const ALLY_COLOR := Color("#3ad873")


func _initialize() -> void:
	var ids := PackedStringArray()
	var ruleset := "srd-5.2.1"
	var out_dir := "user://template_preview"
	var scale := 2
	var only := ""
	var characters := false
	for arg in OS.get_cmdline_user_args():
		if arg == "--characters":
			characters = true
		elif arg.begins_with("--ruleset="):
			ruleset = arg.trim_prefix("--ruleset=")
		elif arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
		elif arg.begins_with("--scale="):
			scale = clampi(arg.trim_prefix("--scale=").to_int(), 1, 4)
		elif arg.begins_with("--only="):
			only = arg.trim_prefix("--only=")
		else:
			ids.append(arg)
	if ids.is_empty():
		ids = CampaignTemplate.ids()
	out_dir = ConfigManager.absolute_path(out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var failed := false
	for id in ids:
		var r := CampaignTemplate.load_template(id)
		if not r["ok"]:
			print("ERROR ", r["error"])
			failed = true
			continue
		var t: Dictionary = r["data"]
		var res := TemplateCheck.check(t)
		for e: String in res["errors"]:
			print("ERROR ", e)
		failed = failed or not (res["errors"] as PackedStringArray).is_empty()
		var encs := CampaignTemplate.encounters(t)
		for i in encs.size():
			var key := "%d.%d" % [int(encs[i]["chapter"]) + 1, int(encs[i]["number"])]
			if only != "" and key != only:
				continue
			var info: Dictionary = res["encounters"][i]
			var cal: Dictionary = info["cal"]
			print("%s %s %s: %s%s · %d walls" % [id, key, info["title"], "its own map · " if info.get("own", false) else "",
				MapCalibration.describe(cal) if not cal.is_empty() else "no grid", (info["walls"] as Array).size()])
			for rs: String in (info["balance"] as Dictionary):
				print("   ", info["balance"][rs]["text"])
				var db := RulesDB.load_ruleset(rs, "-")
				var line := CampaignTemplate.party_size_line(t, encs[i]["data"], rs, db)
				if line != "":
					print("      ", line)
			if cal.is_empty():
				continue
			var img := _draw(info, ruleset, CampaignTemplate.party_cells(encs[i]["data"]), scale)
			var file := out_dir.path_join("%s_%s.png" % [id, key.replace(".", "_")])
			img.save_png(file)
			print("   -> ", file)
		if characters:
			_print_characters(id, t)
	quit(1 if failed else 0)


func _print_characters(id: String, t: Dictionary) -> void:
	var r := TemplatePregens.load_for(id)
	if not r["exists"] or not r["ok"]:
		print("%s: %s" % [id, r["error"] if not r["ok"] else "no ready-made characters"])
		return
	for c in TemplatePregens.characters(r["data"]):
		for rs in CampaignTemplate.rulesets(t):
			var db := RulesDB.load_ruleset(rs, "-")
			print("%s ready-made %s (%s)" % [id, TemplatePregens.label(c, rs, db), rs])
			for line in TemplatePregens.outline(c, rs, db):
				print("   ", line)


func _draw(info: Dictionary, ruleset: String, party: Array[Vector2i], scale: int) -> Image:
	var cal: Dictionary = info["cal"]
	var px: Vector2 = info["px"]
	var img: Image
	var loaded := MediaFiles.load_image_file(_still_of(str(info["map_path"])))
	if loaded["ok"]:
		img = loaded["image"]
		img.convert(Image.FORMAT_RGBA8)
	else:
		img = Image.create(int(px.x), int(px.y), false, Image.FORMAT_RGBA8)
		img.fill(Color(0.2, 0.22, 0.25))
	img.resize(int(px.x) * scale, int(px.y) * scale, Image.INTERPOLATE_BILINEAR)
	var cell := float(cal["cell_px"]) * scale
	var origin: Vector2 = cal["origin"] * scale
	var cols := int(cal["cols"])
	var rows := int(cal["rows"])
	var rect := func(c: Vector2i, n: int = 1) -> Rect2i:
		return Rect2i(Vector2i((origin + Vector2(c) * cell).round()), Vector2i(Vector2(cell * n, cell * n).round()))
	for c: Vector2i in info["walls"]:
		GenericToken.blend_rect(img, rect.call(c), Color(0.9, 0.1, 0.1, 0.4))
	for c in party:
		GenericToken.blend_rect(img, rect.call(c), Color(0.2, 0.45, 1.0, 0.55))
		_label(img, "P", rect.call(c), Color.WHITE)
	var gi := 0
	for g: Dictionary in (info["groups"] as Dictionary).get(ruleset, []):
		var col := ALLY_COLOR if g["ally"] else GROUP_COLORS[gi % GROUP_COLORS.size()]
		gi += 1
		var n := MonsterFields.footprint(g["monster"])
		var k := 0
		for p: Vector2i in g["cells"]:
			k += 1
			var r: Rect2i = rect.call(p, n)
			GenericToken.blend_rect(img, r.grow(-1), Color(col, 0.55))
			_label(img, "%s%d" % [GenericToken.initials(str(g["name"])), k], r, Color.BLACK)
		for p: Vector2i in g["spare"]:
			k += 1
			var r: Rect2i = rect.call(p, n)
			for edge in [Rect2i(r.position, Vector2i(r.size.x, 2)), Rect2i(r.position + Vector2i(0, r.size.y - 2), Vector2i(r.size.x, 2)),
					Rect2i(r.position, Vector2i(2, r.size.y)), Rect2i(r.position + Vector2i(r.size.x - 2, 0), Vector2i(2, r.size.y))]:
				GenericToken.blend_rect(img, edge, Color(col, 0.9))
			_label(img, "%s%d" % [GenericToken.initials(str(g["name"])), k], r, col)
	var line := Color(1, 1, 1, 0.35)
	for x in cols + 1:
		var xi := roundi(origin.x + x * cell)
		GenericToken.blend_rect(img, Rect2i(xi, 0, 1, img.get_height()), line)
	for y in rows + 1:
		var yi := roundi(origin.y + y * cell)
		GenericToken.blend_rect(img, Rect2i(0, yi, img.get_width(), 1), line)
	var dot := maxi(1, int(cell / 14.0))
	for x in cols:
		var r: Rect2i = rect.call(Vector2i(x, 0))
		_tag(img, str(x), Vector2i(r.position.x + 2, maxi(1, r.position.y + 2)), dot)
	for y in range(1, rows):
		var r: Rect2i = rect.call(Vector2i(0, y))
		_tag(img, str(y), Vector2i(maxi(1, r.position.x + 2), r.position.y + 2), dot)
	return img


## A GIF or video map's first frame (ffmpeg, into user://), else the map itself.
func _still_of(path: String) -> String:
	if MediaFiles.sniff(path)["kind"] == MediaFiles.KIND_IMAGE:
		return path
	var still := ProjectSettings.globalize_path("user://template_preview_frames").path_join(path.get_file().get_basename() + ".png")
	DirAccess.make_dir_recursive_absolute(still.get_base_dir())
	if not FileAccess.file_exists(still):
		OS.execute("ffmpeg", ["-v", "quiet", "-y", "-i", path, "-frames:v", "1", still])
	return still if FileAccess.file_exists(still) else path


func _label(img: Image, text: String, r: Rect2i, color: Color) -> void:
	var dot := maxi(1, int(r.size.x / 16.0))
	var w := GenericToken.text_width(text, dot)
	GenericToken.draw_text(img, text, r.get_center() - Vector2i(int(w / 2.0), 4 * dot), dot, color)


func _tag(img: Image, text: String, at: Vector2i, dot: int) -> void:
	var w := GenericToken.text_width(text, dot)
	GenericToken.blend_rect(img, Rect2i(at - Vector2i(1, 1), Vector2i(w + 2, 7 * dot + 2)), Color(0, 0, 0, 0.6))
	GenericToken.draw_text(img, text, at, dot, Color(1, 1, 0.6))
