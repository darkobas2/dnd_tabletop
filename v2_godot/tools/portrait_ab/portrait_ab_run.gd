extends RefCounted

## The work of tools/portrait_ab/portrait_ab.gd: returns 0 when every model answered, 1 when one failed, 2 when nothing was
## sent (a missing confirmation, attestation, key or photo). Writes <out>/<model>.raw.<ext>, <model>.token.png,
## contact_sheet.png and summary.json; the photo itself is never written.

const SIZE := "1K"
const TILE := 256

var lines := PackedStringArray()


func run(tree: SceneTree, args: Dictionary) -> int:
	var models: Array[String] = []
	for id in String(args.get("models", ",".join(PortraitCatalog.MODEL_ORDER))).split(",", false):
		if PortraitCatalog.is_known(id.strip_edges()):
			models.append(id.strip_edges())
	var total := 0.0
	for id in models:
		total += PortraitCatalog.estimate_cost_usd(id, SIZE)
	_say("A/B test: %s at %s — about %s in all." % [", ".join(models.map(func(id: String) -> String: return PortraitCatalog.label(id))),
		SIZE, PortraitCatalog.format_usd(total)])
	if not args.has("adult"):
		return _stop("Refused: add --adult (the photo shows an adult who agreed to send it to Google).")
	if float(args.get("confirm-usd", "-1")) + 0.005 < total:
		return _stop("Nothing sent: confirm the cost with --confirm-usd=%.2f." % total)
	if not GeminiHttp.has_api_key():
		return _stop(GeminiHttp.NO_KEY_MESSAGE)
	var photo := PhotoCapture.load_photo_file(String(args.get("photo", "")))
	if not photo["ok"]:
		return _stop(String(photo["error"]))
	var jpeg := PhotoCapture.encode_jpeg(PhotoCapture.normalize(photo["image"]))
	var out := ConfigManager.absolute_path(String(args.get("out", "user://portrait_ab")))
	DirAccess.make_dir_recursive_absolute(out)
	var client := GeminiImageClient.new()
	tree.root.add_child(client)
	var listed: Dictionary = await client.list_models()
	if not listed["ok"]:
		client.queue_free()
		return _stop(String(listed["error"]))
	var choices := {"species": String(args.get("species", "human")), "class": String(args.get("class", "fighter")),
		"style": String(args.get("style", PortraitPrompts.DEFAULT_STYLE))}
	var prompt := PortraitPrompts.build(choices)
	var rows: Array[Dictionary] = []
	var failed := false
	for id in models:
		var v := GeminiImageClient.validate_model(id, listed["models"])
		if not v.ok:
			_say("%s: skipped — %s" % [PortraitCatalog.label(id), v.error])
			continue
		var t0 := Time.get_ticks_msec()
		var r: Dictionary = await client.generate(id, prompt, [{"mime": "image/jpeg", "data": jpeg}], SIZE)
		var row := {"model": id, "seconds": (Time.get_ticks_msec() - t0) / 1000.0, "ok": r.get("ok", false),
			"cost_usd": PortraitCatalog.actual_cost_usd(id, r.get("usage", {})), "estimate_usd": PortraitCatalog.estimate_cost_usd(id, SIZE),
			"billed": r.get("billed", ""), "finish_reason": r.get("finish_reason", ""), "error": r.get("error", ""), "mime": r.get("mime", "")}
		if r.get("ok", false):
			_judge(row, r, out)
		else:
			failed = true
		rows.append(row)
		_say("%s: %s in %.1f s, %s%s" % [PortraitCatalog.label(id), "image" if row["ok"] else "no image", row["seconds"],
			PortraitCatalog.format_usd(row["cost_usd"]), "" if row["ok"] else " — " + String(row["error"])])
	client.queue_free()
	_contact_sheet(rows, out)
	var f := FileAccess.open(out.path_join("summary.json"), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"prompt": prompt, "size": SIZE, "rows": rows}, "\t"))
		f.close()
	_say("Results in %s (contact_sheet.png, summary.json)." % out)
	return 1 if failed else 0


## The keyer's verdict and the token as the table draws it.
func _judge(row: Dictionary, r: Dictionary, out: String) -> void:
	var bytes: PackedByteArray = r["image"]
	var ext := "png" if r["mime"] == "image/png" else "jpg"
	var raw_path := out.path_join("%s.raw.%s" % [row["model"], ext])
	var f := FileAccess.open(raw_path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
	var img := Image.new()
	if (img.load_png_from_buffer(bytes) if ext == "png" else img.load_jpg_from_buffer(bytes)) != OK:
		row["keyed"] = false
		return
	row["pixels"] = [img.get_width(), img.get_height()]
	var k := PortraitKeyer.key_out(img)
	row["keyed"] = k.get("ok", false)
	row["background_flat"] = snappedf(float(k.get("uniform", 0.0)), 0.001)
	row["key_warning"] = String(k.get("warning", k.get("error", "")))
	if k.get("ok", false):
		var tok := TokenArt.process_image(k["image"], TokenArt.OUTLINE_THIN)
		row["rim_px"] = int(tok["rim"])
		(tok["image"] as Image).save_png(out.path_join("%s.token.png" % row["model"]))


## One row per model: the model's image and the token on a checkerboard.
func _contact_sheet(rows: Array[Dictionary], out: String) -> void:
	if rows.is_empty():
		return
	var sheet := Image.create(TILE * 2, TILE * rows.size(), false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.1, 0.1, 0.12))
	for i in rows.size():
		var id := String(rows[i]["model"])
		for j in 2:
			var path := out.path_join("%s.token.png" % id) if j == 1 else ""
			if j == 0:
				for ext in ["png", "jpg"]:
					if FileAccess.file_exists(out.path_join("%s.raw.%s" % [id, ext])):
						path = out.path_join("%s.raw.%s" % [id, ext])
			if path == "" or not FileAccess.file_exists(path):
				continue
			var img := Image.load_from_file(path)
			img.convert(Image.FORMAT_RGBA8)
			var k := float(TILE) / maxf(img.get_width(), img.get_height())
			img.resize(maxi(1, roundi(img.get_width() * k)), maxi(1, roundi(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
			var at := Vector2i(j * TILE + ((TILE - img.get_width()) >> 1), i * TILE + ((TILE - img.get_height()) >> 1))
			sheet.blend_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), at)
	sheet.save_png(out.path_join("contact_sheet.png"))


func _stop(text: String) -> int:
	_say(text)
	return 2


func _say(text: String) -> void:
	lines.append(text)
	print("portrait_ab: ", text)
