extends "res://tests/media/veo_test_base.gd"
## Veo pipeline tests: catalog and prompts (V1's template byte for byte), the adventure config helper, first-frame
## geometry, the drift gate, VeoClient against the local mock and VeoPipeline end to end (setup and the mock live in
## veo_test_base.gd).


func suite_sandbox() -> String:
	return "user://test_veo"


func run_tests() -> void:
	test_catalog_and_prompts()
	test_encode_args()
	test_config_patch()
	test_frame()
	test_drift()
	await test_client()
	await test_pipeline_success()
	await test_pipeline_failures()
	await test_pipeline_resume_paths()
	await test_pipeline_import_video()


func _find_ascii(hay: PackedByteArray, s: String) -> int:
	return find_bytes(hay, s.to_ascii_buffer())


func test_catalog_and_prompts() -> void:
	print("\n== catalog and prompts")
	check(is_equal_approx(VeoCatalog.estimate_cost_usd("veo-3.1-lite-generate-preview", "720p", 8), 0.40)
		and is_equal_approx(VeoCatalog.estimate_cost_usd("veo-3.1-fast-generate-preview", "1080p", 8), 0.96)
		and is_equal_approx(VeoCatalog.estimate_cost_usd("veo-3.1-generate-preview", "720p", 4), 1.60),
		"cost estimates (lite 720p $0.40, fast 1080p $0.96, standard 720p 4 s $1.60)")
	check(VeoCatalog.estimate_cost_usd("veo-9", "720p", 8) < 0.0 and VeoCatalog.format_usd(-1.0) == "an unknown amount",
		"unknown model has no price")
	check(VeoCatalog.validate_request("veo-3.1-lite-generate-preview", "1080p", 4) != ""
		and VeoCatalog.validate_request("veo-3.1-lite-generate-preview", "1080p", 8) == ""
		and VeoCatalog.validate_request("veo-3.1-lite-generate-preview", "4k", 8) != "",
		"1080p requires 8 s; 4k is not offered")
	check(VeoCatalog.DEFAULT_MODEL == "veo-3.1-lite-generate-preview" and VeoCatalog.DEFAULT_RESOLUTION == "720p",
		"default is Lite 720p 8 s (about $0.40)")
	# auto prompt: every combination of layers stays within the token budget
	var worst := 0
	for mask in 16:
		var cov := {"water": 0.2 if mask & 1 else 0.0, "fire": 0.05 if mask & 2 else 0.0,
			"foliage": 0.3 if mask & 4 else 0.0, "glow": 0.01 if mask & 8 else 0.0}
		worst = maxi(worst, VeoPrompts.estimate_tokens(VeoPrompts.build_auto_prompt(cov, true)))
	check(worst <= VeoPrompts.MAX_AUTO_TOKENS, "auto prompt <= %d tokens for every layer combination" % VeoPrompts.MAX_AUTO_TOKENS, "worst %d" % worst)
	var witch := VeoPrompts.build_auto_prompt({"water": 0.02, "fire": 0.001, "foliage": 0.30, "glow": 0.0}, false)
	check(witch.contains("leaves and grass") and not witch.contains("water") and not witch.contains("flames"),
		"auto prompt animates only what the analysis found (Witchs Herbgarden: foliage)")
	check(not VeoPrompts.build_auto_prompt({"fire": 0.005}, false).contains("flames")
		and VeoPrompts.build_auto_prompt({"fire": 0.001}, true).contains("flames"),
		"weak fire colour without a real fire source is ignored; a real source is always animated")
	check(VeoPrompts.build_auto_prompt({}).contains(VeoPrompts.AUTO_FALLBACK), "empty analysis -> subtle dust fallback")
	var v1 := FileAccess.get_file_as_string("res://tests/media/fixtures/v1_prompt_example.txt")
	var classic := VeoPrompts.build_classic_prompt({"scene": "Swamp", "time": "Night", "weather": "Light fog",
		"style": "Painterly fantasy", "elements": ["Fireflies", "Rippling water surface", "Drifting fog"],
		"aspect": "16:9", "grid_w": 30, "grid_h": 20, "extra": ""})
	check(classic == v1, "classic template reproduces V1's prompt byte for byte", "%d vs %d chars" % [classic.length(), v1.length()])
	check(VeoPrompts.estimate_tokens(v1) > VeoCatalog.FALLBACK_TOKEN_LIMIT, "V1's full prompt is over the 480-token limit",
		str(VeoPrompts.estimate_tokens(v1)))
	var opts := VeoPrompts.default_classic_options({"water": 0.1, "foliage": 0.2}, false, 30, 20, "16:9")
	var compact := VeoPrompts.build_classic_compact(opts)
	check(VeoPrompts.estimate_tokens(compact) <= VeoCatalog.FALLBACK_TOKEN_LIMIT and compact.contains("[EXCLUSIONS]")
		and compact.contains("swaying gently") and compact.contains("rippling gently"),
		"compact classic prompt keeps V1's sections, fits the limit and pre-selects detected elements",
		str(VeoPrompts.estimate_tokens(compact)))
	check(not compact.contains("[SCENE]") and not compact.contains("[STYLE]") and compact.contains("lighting of the input image")
		and VeoPrompts.build_classic_prompt(opts).contains("[SCENE] the scene shown in the input image."),
		"classic defaults to 'As in the map image': no invented scene, light or style for image-to-video")
	opts.scene = "Swamp"
	check(VeoPrompts.build_classic_compact(opts).contains("[SCENE] a murky swamp"), "a chosen V1 scene preset is used")


func test_encode_args() -> void:
	print("\n== ffmpeg commands")
	var rect := Rect2i(124, 0, 1032, 720)
	var plan := VeoEncode.loop_args("/r.mp4", rect, Vector2i(1548, 1080), 8.0, {"fps": 24, "loop": true, "fade_s": 1.0,
		"h264": "libx264", "crf": 18, "base_png": "/b.png", "mask_png": "/m.png"}, "/o.mp4.part")
	var a := " ".join(plan.args)
	check(a.contains("crop=1032:720:124:0,scale=1548:1080:flags=lanczos") and a.contains("maskedmerge")
		and a.contains("-loop 1 -framerate 24 -t 8.000 -i file:/b.png") and a.contains("xfade=transition=fade:duration=1.000:offset=6.000")
		and a.contains("-movflags +faststart") and a.contains("-an") and a.contains("-c:v libx264 -preset medium -crf 18")
		and is_equal_approx(float(plan.out_seconds), 7.0), "loop: crop, fit, hybrid merge, crossfade at D-2F, faststart, no audio", a)
	var plain := VeoEncode.loop_args("/r.mp4", rect, Vector2i(1548, 1080), 8.0, {"loop": false, "h264": "libopenh264"}, "/o")
	var b := " ".join(plain.args)
	check(not b.contains("xfade") and not b.contains("maskedmerge") and b.contains("libopenh264") and is_equal_approx(float(plain.out_seconds), 8.0),
		"no loop, no hybrid, openh264 fallback")
	var short := VeoEncode.loop_args("/r.mp4", rect, Vector2i(1548, 1080), 1.2, {"loop": true}, "/o")
	check(not bool(short.loop) and is_equal_approx(float(short.out_seconds), 1.2), "clips under 1.5 s are not looped")
	var caps := VeoEncode.parse_capabilities(" V....D libx264  x\n V....D libtheora  t\n", " ... xfade  x\n")
	check(not caps.ok and String(caps.error).contains("maskedmerge") and not String(caps.error).contains("libtheora"),
		"missing ffmpeg features are named", String(caps.error))


func test_config_patch() -> void:
	print("\n== adventure config helper")
	var path := slib.path_join("config.json")
	var orig := FileAccess.get_file_as_string(path)
	var r := AdventureConfigPatch.read(path)
	check(r.ok and AdventureConfigPatch.stringify(r.data, 4, r.lexemes) == orig,
		"V1 config round-trips byte for byte (ints stay ints, indent 4, key order)")
	check(typeof(r.data.maps["Witchs Herbgarden - 32x22.jpg"].w) == TYPE_INT, "integers are parsed as int")
	var res := AdventureConfigPatch.set_map_entry(slib, "New (animated).mp4", {"w": 32, "h": 22})
	var after := FileAccess.get_file_as_string(path)
	var r2 := AdventureConfigPatch.read(path)
	check(res.ok and r2.ok and r2.data.maps["New (animated).mp4"] == {"w": 32, "h": 22}, "maps entry added", str(res))
	var d2: Dictionary = r2.data
	d2.maps.erase("New (animated).mp4")
	check(AdventureConfigPatch.stringify(d2, 4, r2.lexemes) == orig, "every other byte of the config is unchanged")
	check(after.contains("\"New (animated).mp4\": {\n            \"w\": 32,\n            \"h\": 22\n        }"),
		"entry written with V1 formatting")
	check(not FileAccess.file_exists(path + ".tmp"), "atomic write leaves no .tmp")
	# merge into an existing entry keeps its other keys
	AdventureConfigPatch.set_map_entry(slib, "New (animated).mp4", {"living": {"weather": "rain"}})
	var e := AdventureConfigPatch.get_map_entry(slib, "New (animated).mp4")
	check(e.get("w") == 32 and e.get("living", {}).get("weather") == "rain", "merge keeps existing keys", str(e))
	# restore the original for the pipeline tests
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(orig)
	f.close()
	# corrupt config: never overwritten, backed up, error returned
	var cdir := sandbox.path_join("corrupt")
	DirAccess.make_dir_recursive_absolute(cdir)
	var cf := FileAccess.open(cdir.path_join("config.json"), FileAccess.WRITE)
	cf.store_string("{\"maps\": {\"a.jpg\": {\"w\": 2,, }")
	cf.close()
	var cr := AdventureConfigPatch.set_map_entry(cdir, "b.mp4", {"w": 1, "h": 1})
	var backups := Array(files_in(cdir)).filter(func(n: String) -> bool: return n.begins_with("config.json.corrupt-"))
	check(not cr.ok and FileAccess.get_file_as_string(cdir.path_join("config.json")).ends_with(",, }") and backups.size() == 1,
		"unparsable config is left untouched, backed up and reported", str(cr))
	# missing config is created
	var ndir := sandbox.path_join("newadv")
	DirAccess.make_dir_recursive_absolute(ndir)
	var nr := AdventureConfigPatch.set_map_entry(ndir, "x.mp4", {"w": 5, "h": 4})
	check(nr.ok and FileAccess.get_file_as_string(ndir.path_join("config.json")) == "{\n    \"maps\": {\n        \"x.mp4\": {\n            \"w\": 5,\n            \"h\": 4\n        }\n    }\n}",
		"missing config is created in V1 format")
	check(AdventureConfigPatch.adventure_dir_for(slib.path_join("Forest/x.jpg"), sandbox) == slib
		and AdventureConfigPatch.adventure_dir_for(sandbox.path_join("Bandit_Ambush_5/m.jpg"), sandbox) == sandbox.path_join("Bandit_Ambush_5")
		and AdventureConfigPatch.adventure_dir_for("/elsewhere/map_library/Cave/c.jpg", sandbox) == "/elsewhere/map_library",
		"adventure dir: map_library for category maps, the encounter folder for classic ones")
	var tricky := "{\"s\": \"Gr\\u00fc\\u00dfe \\\"q\\\" \\ud83d\\ude00\", \"f\": 1.6041666666666679, \"n\": null, \"l\": [], \"e\": 1e-07}"
	var parsed := AdventureConfigPatch.parse(tricky)
	check(parsed.ok and String(parsed.data.s).length() == 11
		and AdventureConfigPatch.parse(AdventureConfigPatch.stringify(parsed.data, 4, parsed.lexemes)).data == parsed.data
		and AdventureConfigPatch.stringify(parsed.data, 4, parsed.lexemes).contains("1.6041666666666679"),
		"escapes, astral characters and 17-digit floats survive")
	# grid resolution, as the launcher does it (entry -> file name -> 20 x aspect)
	var entry := AdventureConfigPatch.get_map_entry(slib, MAP_FILE)
	check(AdventureConfigPatch.resolve_grid(slib, MAP_FILE) == Vector2i(int(entry.w), int(entry.h))
		and AdventureConfigPatch.resolve_grid(slib, "Nowhere - 44x16.jpg") == Vector2i(44, 16)
		and AdventureConfigPatch.resolve_grid(slib, "Mana Tree.jpg") == Vector2i(20, 0)
		and AdventureConfigPatch.grid_from_name("Endless River - 44 x 16.jpg") == Vector2i(44, 16)
		and AdventureConfigPatch.grid_from_name("Mana Tree.jpg") == Vector2i.ZERO,
		"grid: adventure entry, then the file name, then 20 columns", str(AdventureConfigPatch.resolve_grid(slib, MAP_FILE)))
	check(AdventureConfigPatch.rows_for(20, Vector2i(795, 555)) == 14 and AdventureConfigPatch.rows_for(32, Vector2i(795, 555)) == 22
		and AdventureConfigPatch.rows_for(20, Vector2i.ZERO) == 20, "rows from the aspect with V1 square cells")
	check(AdventureConfigPatch.new_map_entry(32, 22) == {"w": 32, "h": 22, "scale": 1.0, "scan_data": {}}
		and AdventureConfigPatch.stringify(AdventureConfigPatch.new_map_entry(32, 22)).contains("\"scale\": 1.0"),
		"new entries have V1's full MapEntry shape (scale 1.0 written as a float)")


func test_frame() -> void:
	print("\n== first frame")
	var lay := VeoFrame.layout(Vector2i(795, 555), "720p")
	var rect: Rect2i = lay.rect
	check(lay.canvas == Vector2i(1280, 720) and lay.aspect == "16:9" and rect.size.y == 720
		and rect.position.x % 2 == 0 and rect.size.x % 2 == 0 and rect.end.x <= 1280, "landscape map: 16:9 frame, even rect", str(lay))
	var tall := VeoFrame.layout(Vector2i(600, 1200), "1080p")
	check(tall.canvas == Vector2i(1080, 1920) and tall.aspect == "9:16" and tall.rect.size.y == 1920,
		"portrait map: 9:16 frame", str(tall))
	var wide := VeoFrame.layout(Vector2i(4000, 800), "720p")
	check(wide.rect.size.x == 1280 and wide.rect.position.y % 2 == 0 and wide.rect.size.y % 2 == 0, "very wide map fits", str(wide))
	var dir := sandbox.path_join("frame")
	var prep := VeoFrame.prepare(map_path(), "720p", dir)
	var img := Image.load_from_file(String(prep.get("jpg", "")))
	check(prep.ok and MediaFiles.sniff(prep.jpg).format == "jpeg" and img != null and img.get_size() == Vector2i(1280, 720),
		"first frame is a 1280x720 JPEG", str(prep.get("error", "")))
	var meta: Dictionary = prep.get("meta", {})
	check(meta.get("rect", []) == [rect.position.x, rect.position.y, rect.size.x, rect.size.y] and meta.get("canvas") == [1280, 720],
		"meta stores the canvas and the even rect")
	if img:
		# bars are darker than the map area (blurred, darkened copy)
		var bar := img.get_pixel(int(rect.position.x * 0.5), 360)
		var inside := img.get_region(rect)
		inside.resize(1, 1, Image.INTERPOLATE_BILINEAR)
		check(bar.get_luminance() < inside.get_pixel(0, 0).get_luminance(), "bars hold a darkened copy of the map")
	var scaled := VeoFrame.scale_rect(meta, Vector2i(1920, 1080))
	check(scaled.size.x % 2 == 0 and scaled.position.x % 2 == 0 and absi(scaled.size.x - roundi(rect.size.x * 1.5)) <= 2,
		"rect scales to the returned video size (1080p answer to a 720p frame)", str(scaled))
	check(VeoFrame.output_size(Vector2i(1032, 720)) == Vector2i(1548, 1080) and VeoFrame.output_size(Vector2i(406, 720)) == Vector2i(1080, 1914)
		and VeoFrame.output_size(Vector2i(720, 1280)) == Vector2i(1080, 1920) and VeoFrame.output_size(Vector2i(1920, 1080)) == Vector2i(1920, 1080),
		"loop size fits inside FHD (portrait: 1080x1920)", "%s %s %s" % [VeoFrame.output_size(Vector2i(1032, 720)), VeoFrame.output_size(Vector2i(406, 720)), VeoFrame.output_size(Vector2i(720, 1280))])


func test_drift() -> void:
	print("\n== drift gate")
	var lay := VeoFrame.layout(Vector2i(795, 555), "720p")
	var rect: Rect2i = lay.rect
	var asize := VeoDrift.analysis_size(rect.size)
	var results := {}
	for s in [["ok", sample_ok], ["pan", sample_pan]]:
		var gray := sandbox.path_join("samples/%s.gray" % s[0])
		ffmpeg(["-i", "file:" + String(s[1]), "-vf", "fps=3,crop=%d:%d:%d:%d,scale=%d:%d:flags=area,format=gray" % [
			rect.size.x, rect.size.y, rect.position.x, rect.position.y, asize.x, asize.y], "-f", "rawvideo", "-pix_fmt", "gray", "file:" + gray])
		results[s[0]] = VeoDrift.measure_file(gray, asize, COLS)
	var ok: Dictionary = results.ok
	var pan: Dictionary = results.pan
	check(ok.ok and float(ok.drift_cells) < 0.02 and VeoDrift.verdict(ok).ok, "static clip passes", str(ok))
	# the pan moves 15 px/s at 1280 px for ~2.67 s = 40 px = 1.0 cell at 32 columns of a 1032 px map rect
	check(pan.ok and float(pan.drift_cells) > 0.5 and not VeoDrift.verdict(pan).ok, "panning clip is rejected", str(pan))
	var v := VeoDrift.verdict(pan)
	check(String(v.advice).contains("Regenerate") and String(v.message).contains("grid"), "rejection explains and advises")


func test_client() -> void:
	print("\n== VeoClient against the mock")
	var c := make_client()
	root.add_child(c)
	var lm := await c.list_models()
	var veo: Array = lm.get("models", []).filter(func(m: Dictionary) -> bool: return String(m.id).begins_with("veo-"))
	check(lm.ok and lm.models.size() == 61 and veo.size() == 3, "model list (4 pages of 20) has 61 models, 3 Veo",
		"%s %d" % [lm.error, lm.get("models", []).size()])
	check(VeoClient.validate_model("veo-3.1-lite-generate-preview", lm.models).ok
		and int(VeoClient.validate_model("veo-3.1-fast-generate-preview", lm.models).input_token_limit) == 480,
		"known Veo model validates (with its 480-token limit)")
	check(not VeoClient.validate_model("veo-9-imaginary", lm.models).ok
		and String(VeoClient.validate_model("gemini-2.5-flash", lm.models).error).contains("cannot generate videos")
		and not VeoClient.validate_model("../../x", lm.models).ok,
		"unknown, non-video and malformed model ids are rejected")
	# no key: nothing is sent
	var n0 := (await mock_requests()).size()
	OS.set_environment("GEMINI_API_KEY", "")
	var nk := await c.submit("veo-3.1-lite-generate-preview", "x", FileAccess.get_file_as_bytes(first_jpg), "image/jpeg", {})
	var nl := await c.list_models()
	OS.set_environment("GEMINI_API_KEY", "BAD-KEY")
	var bad := await c.list_models()
	OS.set_environment("GEMINI_API_KEY", key)
	check(not nk.ok and nk.get("no_key", false) and not nl.ok and (await mock_requests()).size() == n0,
		"missing GEMINI_API_KEY: clear error, no request sent", nk.error)
	check(not bad.ok and String(bad.error).contains("rejected the Gemini API key"), "invalid key -> 'rejected the Gemini API key'", bad.error)
	# network: nothing listening
	var dead := VeoClient.new()
	dead.base_url = "http://127.0.0.1:9/v1beta"
	root.add_child(dead)
	var nr := await dead.list_models()
	check(not nr.ok and String(nr.error).contains("Could not connect") and nr.get("retryable", false),
		"connection refused -> 'Could not connect' (retryable)", nr.error)
	dead.queue_free()
	# happy path
	await scenario("ok")
	var img := FileAccess.get_file_as_bytes(first_jpg)
	var params := {"aspectRatio": "16:9", "resolution": "720p", "durationSeconds": 8, "personGeneration": "allow_adult"}
	var sub := await c.submit("veo-3.1-lite-generate-preview", "Animate gently.", img, "image/jpeg", params)
	check(sub.ok and String(sub.operation).begins_with("models/veo-3.1-lite-generate-preview/operations/"), "submit -> operation", str(sub))
	var polls := [0]
	c.polled.connect(func(_e: float, _a: int) -> void: polls[0] += 1)
	var op := await c.wait_for_operation(sub.get("operation", ""))
	check(op.ok and op.done and String(op.uri).contains(":download") and polls[0] == 3, "polled until done (3 polls)", str(op))
	var dest := sandbox.path_join("client/out.mp4")
	var dl := await c.download(op.get("uri", ""), dest)
	check(dl.ok and FileAccess.get_file_as_bytes(dest) == FileAccess.get_file_as_bytes(sample_ok) and not FileAccess.file_exists(dest + ".part"),
		"download follows the redirect and is byte-identical", str(dl))
	var reqs := await mock_requests()
	var last: Dictionary = reqs[-1] if not reqs.is_empty() else {}
	var prm: Dictionary = last.get("params", {})
	check(prm.keys().size() == 4 and prm.get("aspectRatio") == "16:9" and prm.get("resolution") == "720p"
		and prm.get("personGeneration") == "allow_adult" and int(prm.get("durationSeconds", 0)) == 8
		and FileAccess.get_file_as_string(mock_log).contains("\"durationSeconds\": 8,")
		and last.get("image", {}).get("kind") == "JPEG" and last.get("image", {}).get("sha") == last.get("lastFrame", {}).get("sha"),
		"request body: documented parameters (durationSeconds an integer), the same JPEG as image and lastFrame", str(last))
	check(last.get("key_sha") == key.sha256_text().left(12), "the key really was sent (its hash matches)")
	# failures
	await scenario("block")
	sub = await c.submit("veo-3.1-lite-generate-preview", "p", img, "image/jpeg", params)
	op = await c.wait_for_operation(sub.get("operation", ""))
	check(not op.ok and op.get("filtered", false) and String(op.error).contains("safety filter") and String(op.error).contains("not billed")
		and String(op.error).contains("(mock)"), "safety filter -> reasons surfaced, 'not billed'", op.error)
	await scenario("op_error")
	sub = await c.submit("veo-3.1-lite-generate-preview", "p", img, "image/jpeg", params)
	op = await c.wait_for_operation(sub.get("operation", ""))
	check(not op.ok and String(op.error).contains("internal error (mock)"), "operation error surfaced", op.error)
	await scenario("bad_request")
	sub = await c.submit("veo-3.1-lite-generate-preview", "p", img, "image/jpeg", params)
	check(not sub.ok and not sub.get("maybe_sent", true) and String(sub.error).contains("nothing is billed"),
		"400 on submit: explained, nothing billed", sub.error)
	await scenario("submit_500")
	sub = await c.submit("veo-3.1-lite-generate-preview", "p", img, "image/jpeg", params)
	check(not sub.ok and sub.get("maybe_sent", false) and String(sub.error).contains("HTTP 500"), "500 on submit: 'may have been received'", sub.error)
	await scenario("quota")
	sub = await c.submit("veo-3.1-lite-generate-preview", "p", img, "image/jpeg", params)
	check(not sub.ok and String(sub.error).contains("Quota"), "429 -> quota message", sub.error)
	await scenario("drop_poll_once")
	sub = await c.submit("veo-3.1-lite-generate-preview", "p", img, "image/jpeg", params)
	op = await c.wait_for_operation(sub.get("operation", ""))
	check(op.ok and op.done, "a dropped connection while polling is retried", str(op))
	await scenario("drop_poll")
	c.max_poll_errors = 3
	sub = await c.submit("veo-3.1-lite-generate-preview", "p", img, "image/jpeg", params)
	op = await c.wait_for_operation(sub.get("operation", ""))
	check(not op.ok and op.get("resumable", false) and String(op.error).contains("resume"), "persistent network loss -> resumable error", op.error)
	await scenario("hang_poll")
	c.request_timeout_s = 1.0
	c.max_poll_errors = 2
	sub = await c.submit("veo-3.1-lite-generate-preview", "p", img, "image/jpeg", params)
	op = await c.wait_for_operation(sub.get("operation", ""))
	check(not op.ok and String(op.error).contains("did not answer in time"), "server that stops answering -> timeout error", op.error)
	c.request_timeout_s = 60.0
	c.max_poll_errors = 6
	await scenario("download_404")
	sub = await c.submit("veo-3.1-lite-generate-preview", "p", img, "image/jpeg", params)
	op = await c.wait_for_operation(sub.get("operation", ""))
	dl = await c.download(op.get("uri", ""), sandbox.path_join("client/missing.mp4"))
	check(not dl.ok and String(dl.error).contains("404") and not FileAccess.file_exists(sandbox.path_join("client/missing.mp4.part")),
		"expired download -> error, no partial file", dl.error)
	# cancel
	await scenario("ok", "", 50)
	sub = await c.submit("veo-3.1-lite-generate-preview", "p", img, "image/jpeg", params)
	var t0 := Time.get_ticks_msec()
	create_timer(0.5).timeout.connect(c.cancel)
	op = await c.wait_for_operation(sub.get("operation", ""))
	check(not op.ok and op.get("cancelled", false) and Time.get_ticks_msec() - t0 < 2000, "cancel stops the wait at once")
	await scenario("ok")
	# redirects: the key goes to the API host and Google hosts only
	c.base_url = "https://generativelanguage.googleapis.com/v1beta"
	check(c._key_allowed_for("https://generativelanguage.googleapis.com/v1beta/files/x:download")
		and c._key_allowed_for("https://storage.googleapis.com/b/o") and not c._key_allowed_for("https://evil.example.com/x")
		and not c._key_allowed_for("https://googleapis.com.evil.net/x"), "API key is only forwarded to Google hosts")
	check(VeoClient._resolve("http://127.0.0.1:5/v1beta/files/a:download?alt=media", "/blob/a.mp4") == "http://127.0.0.1:5/blob/a.mp4"
		and VeoClient._resolve("https://h/a/b?x", "c") == "https://h/a/c", "redirect targets resolve")
	c.queue_free()


func test_pipeline_success() -> void:
	print("\n== pipeline: full flow")
	await scenario("ok")
	var p := make_pipeline()
	var forest := slib.path_join("Forest")
	var before := files_in(forest)
	var cfg_before := AdventureConfigPatch.read(slib.path_join("config.json"))
	var n0 := (await mock_requests()).size()
	# refused without the cost confirmation, for a video source, and while nothing is sent
	var bad := request_for({"confirmed_cost_usd": 0.0})
	check(p.start(bad) == ERR_UNAUTHORIZED and p.get_last_error().contains("not confirmed"), "no generation without the cost confirmation")
	check(p.start(request_for({"confirmed_cost_usd": 0.96})) == ERR_UNAUTHORIZED, "confirmation must match the current estimate")
	var vid := sandbox.path_join("samples/veo_ok.mp4")
	check(p.start(request_for({"map_path": vid})) == ERR_INVALID_PARAMETER, "video maps are refused (Veo animates stills)")
	check((await mock_requests()).size() == n0, "refused starts send nothing")
	var box := watch(p)
	check(p.start(request_for({})) == OK, "start accepted")
	check(box.stages.is_empty(), "no signal before start() returns")
	await wait_until(func() -> bool: return box.result != null, 120.0)
	var res: Dictionary = box.result if box.result != null else {}
	check(res.get("ok", false), "pipeline finished OK", str(res))
	check(box.stages == [VeoPipeline.STAGE_PREPARING, VeoPipeline.STAGE_SUBMITTING, VeoPipeline.STAGE_QUEUED,
		VeoPipeline.STAGE_GENERATING, VeoPipeline.STAGE_DOWNLOADING, VeoPipeline.STAGE_CHECKING, VeoPipeline.STAGE_PROCESSING,
		VeoPipeline.STAGE_IMPORTING, VeoPipeline.STAGE_SEEDING, VeoPipeline.STAGE_DONE], "stages in order", str(box.stages))
	var mono := true
	for i in range(1, box.progress.size()):
		if float(box.progress[i]) + 1e-6 < float(box.progress[i - 1]):
			mono = false
	check(mono and box.progress.size() > 5 and is_equal_approx(float(box.progress[-1]), 1.0), "overall progress rises to 100%")
	var out := String(res.get("map_path", ""))
	check(out == forest.path_join("Witchs Herbgarden - 32x22 (animated).mp4") and FileAccess.file_exists(out),
		"imported as '<name> (animated).mp4' into the category folder", out)
	var poster := out.get_basename() + ".poster.jpg"
	check(FileAccess.file_exists(poster) and res.get("poster_path") == poster and MediaFiles.sniff(poster).format == "jpeg", "poster sidecar written")
	var added := Array(files_in(forest)).filter(func(n: String) -> bool: return not n in before)
	added.sort()
	check(added == ["Witchs Herbgarden - 32x22 (animated).mp4", "Witchs Herbgarden - 32x22 (animated).poster.jpg"],
		"nothing else lands in the category folder (no .veo.json, .tmp, .part)", str(added))
	var probe := ffprobe(out, "stream=codec_type,codec_name,width,height:format=duration")
	check(probe.begins_with("h264|video|1548|1080") and not probe.contains("audio"), "FHD H.264, no audio", probe)
	var dur := float(probe.get_slice("\n", probe.get_slice_count("\n") - 1))
	check(absf(dur - 2.0) < 0.1, "crossfade loop is clip length minus the 1 s fade", str(dur))
	var head := FileAccess.get_file_as_bytes(out).slice(0, 256 * 1024)
	var moov_at := _find_ascii(head, "moov")
	var mdat_at := _find_ascii(head, "mdat")
	check(moov_at >= 0 and (mdat_at < 0 or moov_at < mdat_at), "faststart: moov before mdat", "moov %d mdat %d" % [moov_at, mdat_at])
	var pimg := Image.load_from_file(poster)
	check(pimg != null and pimg.get_size() == Vector2i(1548, 1080), "poster is a full-size first frame")
	var cfg := AdventureConfigPatch.read(slib.path_join("config.json"))
	check(cfg.ok and cfg.data.maps.get("Witchs Herbgarden - 32x22 (animated).mp4") == {"w": COLS, "h": ROWS, "scale": 1.0, "scan_data": {}},
		"adventure config gets a V1 MapEntry with the source map's grid (w/h)", str(cfg.data.maps.get("Witchs Herbgarden - 32x22 (animated).mp4")))
	var d2: Dictionary = cfg.data
	d2.maps.erase("Witchs Herbgarden - 32x22 (animated).mp4")
	check(AdventureConfigPatch.stringify(d2, 4, cfg.lexemes) == cfg_before.text, "the rest of config.json is untouched")
	check(media.get_playable(out) != "" and FileAccess.get_size(media.get_playable(out)) > 10000,
		"Theora .ogv pre-seeded into the Media cache")
	var job := VeoJobs.load_job(sandbox_res + "/jobs", String(res.job_id))
	var jdir := ProjectSettings.globalize_path(sandbox_res + "/jobs").path_join(String(res.job_id))
	var meta := VeoFrame.read_meta(jdir.path_join("Witchs Herbgarden - 32x22.veo.json"))
	check(job.get("state") == "done" and not meta.is_empty() and int(meta.rect[0]) % 2 == 0 and int(meta.rect[2]) % 2 == 0,
		"job record done; <map>.veo.json with the even rect lives in the user:// job folder", str(job.get("state")))
	var leftovers := Array(files_in(jdir)).filter(func(n: String) -> bool: return n.ends_with(".gray") or n.ends_with(".part") or n in ["loop.mp4", "base.png", "mask.png"])
	check(leftovers.is_empty() and FileAccess.file_exists(jdir.path_join("raw.mp4")), "intermediates removed, the paid raw clip kept", str(leftovers))
	var reqs := await mock_requests()
	var last: Dictionary = reqs[-1] if not reqs.is_empty() else {}
	check(last.get("model") == "veo-3.1-lite-generate-preview" and last.get("prompt") == request_for({}).prompt
		and last.get("image", {}).get("kind") == "JPEG" and last.get("lastFrame", {}).get("sha") == last.get("image", {}).get("sha"),
		"the pipeline sent the prepared JPEG as first and last frame with the auto prompt")
	check(float(job.get("drift", {}).get("cells", 1.0)) < 0.05 and bool(job.get("hybrid_used", false)), "drift measured; hybrid composite used")
	# the new map opens and plays in a MapLayer at its native size
	var ml := MapLayer.new()
	root.add_child(ml)
	var sizes := []
	ml.map_ready.connect(func(px: Vector2) -> void: sizes.append(px))
	ml.load_map(out)
	await wait_until(func() -> bool: return ml.get_video_status() == MapLayer.STATUS_PLAYING, 30.0)
	check(sizes == [Vector2(1548, 1080)] and ml.get_video_status() == MapLayer.STATUS_PLAYING, "the imported map plays in MapLayer", str(sizes))
	ml.queue_free()
	# second run: unique name, no hybrid, no loop
	var box2 := watch(p)
	check(p.start(request_for({"hybrid": false, "loop": false})) == OK, "second start accepted")
	await wait_until(func() -> bool: return box2.result != null, 120.0)
	var res2: Dictionary = box2.result if box2.result != null else {}
	var out2 := String(res2.get("map_path", ""))
	check(res2.get("ok", false) and out2.ends_with("Witchs Herbgarden - 32x22 (animated 2).mp4"), "second import gets a unique name", out2)
	var dur2 := float(ffprobe(out2, "format=duration"))
	check(absf(dur2 - 3.0) < 0.1, "without the loop option the full clip is kept", str(dur2))
	p.queue_free()


func test_pipeline_failures() -> void:
	print("\n== pipeline: failures")
	var p := make_pipeline()
	var forest := slib.path_join("Forest")
	var before := files_in(forest)
	# safety filter
	await scenario("block")
	var box := watch(p)
	p.start(request_for({}))
	await wait_until(func() -> bool: return box.result != null, 60.0)
	var r: Dictionary = box.result if box.result != null else {}
	check(not r.get("ok", true) and r.get("filtered", false) and String(r.error).contains("safety filter"), "safety filter -> failed with reason", str(r))
	check(files_in(forest) == before, "nothing imported after a blocked generation")
	var job := VeoJobs.load_job(sandbox_res + "/jobs", String(r.get("job_id", "")))
	check(job.get("state") == "failed" and not VeoJobs.is_resumable(job), "blocked job is final (not resumable)")
	# the standard model at its own price
	await scenario("ok")
	var n0 := (await mock_requests()).size()
	box = watch(p)
	p.start(request_for({"model": "veo-3.1-generate-preview", "confirmed_cost_usd": 3.20}))
	await wait_until(func() -> bool: return box.result != null, 30.0)
	check(box.result != null and box.result.ok and (await mock_requests()).size() == n0 + 1, "Veo 3.1 (standard) at $3.20 submits normally")
	# prompt over the model's limit: refused before submitting
	n0 = (await mock_requests()).size()
	box = watch(p)
	p.start(request_for({"prompt": FileAccess.get_file_as_string("res://tests/media/fixtures/v1_prompt_example.txt")}))
	await wait_until(func() -> bool: return box.result != null, 30.0)
	r = box.result if box.result != null else {}
	check(not r.get("ok", true) and String(r.error).contains("too long") and (await mock_requests()).size() == n0,
		"over-long prompt refused before anything is sent", str(r.get("error")))
	# drift rejection, then import anyway
	await scenario("ok", sample_pan)
	before = files_in(forest)
	box = watch(p)
	p.start(request_for({}))
	await wait_until(func() -> bool: return box.result != null, 60.0)
	r = box.result if box.result != null else {}
	check(r.get("stage") == VeoPipeline.STAGE_REJECTED and String(r.get("advice", "")) != "" and float(r.drift.cells) > 0.5,
		"moving map -> rejected with advice", str(r))
	check(files_in(forest) == before, "a rejected clip is not imported")
	job = VeoJobs.load_job(sandbox_res + "/jobs", String(r.get("job_id", "")))
	check(job.get("state") == "rejected" and VeoJobs.is_resumable(job), "rejected job can still be imported")
	box = watch(p)
	check(p.resume(String(r.job_id), true) == OK, "import-anyway accepted")
	await wait_until(func() -> bool: return box.result != null, 60.0)
	check(box.result != null and box.result.ok and FileAccess.file_exists(String(box.result.map_path)), "import anyway works",
		str(box.result))
	await scenario("ok")
	p.queue_free()


func test_pipeline_resume_paths() -> void:
	print("\n== pipeline: interrupted and resumed")
	var p := make_pipeline()
	p.client.max_poll_errors = 2
	# network lost while waiting: resumable, then resumed after the network is back
	await scenario("drop_poll")
	var box := watch(p)
	p.start(request_for({}))
	await wait_until(func() -> bool: return box.result != null, 60.0)
	var r: Dictionary = box.result if box.result != null else {}
	check(not r.get("ok", true) and r.get("resumable", false) and String(r.error).contains("resume"), "lost network -> resumable failure", str(r))
	var jobs := VeoJobs.list(sandbox_res + "/jobs", map_path())
	check(not jobs.is_empty() and jobs[0].id == r.get("job_id") and VeoJobs.is_resumable(jobs[0]), "list_jobs finds the interrupted job first")
	await scenario("ok", "", 2, true)
	box = watch(p)
	check(p.resume(String(r.get("job_id", ""))) == OK, "resume accepted")
	await wait_until(func() -> bool: return box.result != null, 60.0)
	check(box.result != null and box.result.ok, "resumed job completes", str(box.result))
	# cancel while generating: the operation is kept for later
	await scenario("ok", "", 40)
	box = watch(p)
	p.start(request_for({}))
	await wait_until(func() -> bool: return p.get_stage() == VeoPipeline.STAGE_GENERATING, 30.0)
	p.cancel()
	await wait_until(func() -> bool: return box.result != null, 10.0)
	r = box.result if box.result != null else {}
	check(r.get("stage") == VeoPipeline.STAGE_CANCELLED and r.get("resumable", false) and String(r.error).contains("billed"),
		"cancel after submitting: stops waiting, warns it is billed, stays resumable", str(r))
	await scenario("ok", "", 0, true)
	box = watch(p)
	p.resume(String(r.get("job_id", "")))
	await wait_until(func() -> bool: return box.result != null, 60.0)
	check(box.result != null and box.result.ok, "cancelled generation resumed and imported")
	# cancel before submitting: nothing sent
	var n0 := (await mock_requests()).size()
	box = watch(p)
	p.start(request_for({}))
	p.cancel()
	await wait_until(func() -> bool: return box.result != null, 10.0)
	check(box.result != null and box.result.stage == VeoPipeline.STAGE_CANCELLED and (await mock_requests()).size() == n0,
		"cancel before submitting sends nothing")
	# cols/rows 0: resolved like the launcher (the sandbox entry says 20x20 for this map)
	var entry := AdventureConfigPatch.get_map_entry(slib, MAP_FILE)
	box = watch(p)
	check(p.start(request_for({"cols": 0, "rows": 0})) == OK, "start accepts cols/rows 0")
	await wait_until(func() -> bool: return box.result != null, 60.0)
	r = box.result if box.result != null else {}
	var e2 := AdventureConfigPatch.get_map_entry(slib, String(r.get("map_path", "")).get_file())
	check(r.get("ok", false) and e2.get("w") == int(entry.w) and e2.get("h") == int(entry.h),
		"grid resolved from the adventure entry when the request gives 0", str(e2))
	p.queue_free()


func test_pipeline_import_video() -> void:
	print("\n== pipeline: importing a clip generated elsewhere (free)")
	var p := make_pipeline()
	var forest := slib.path_join("Forest")
	var n0 := (await mock_requests()).size()
	# refusals
	check(p.import_video({"video_path": map_path(), "map_path": map_path()}) == ERR_INVALID_PARAMETER
		and p.get_last_error().contains("not a video file"), "a still image is refused as the clip")
	check(p.import_video({"video_path": sandbox.path_join("samples/none.mp4"), "map_path": map_path()}) == ERR_FILE_NOT_FOUND,
		"a missing clip is refused")
	# a 16:9 clip with bars (Veo's raw output) for the 795x555 map: imported as is, hybrid skipped with a warning
	var box := watch(p)
	check(p.import_video({"video_path": sample_ok, "map_path": map_path(), "cols": COLS, "rows": ROWS, "category_dir": forest}) == OK,
		"import accepted", p.get_last_error())
	await wait_until(func() -> bool: return box.result != null, 90.0)
	var r: Dictionary = box.result if box.result != null else {}
	var out := String(r.get("map_path", ""))
	check(r.get("ok", false) and out.get_file().begins_with("Witchs Herbgarden - 32x22 (animated") and FileAccess.file_exists(out),
		"clip imported as this map's animated version", str(r))
	check(box.stages == [VeoPipeline.STAGE_PREPARING, VeoPipeline.STAGE_CHECKING, VeoPipeline.STAGE_PROCESSING,
		VeoPipeline.STAGE_IMPORTING, VeoPipeline.STAGE_SEEDING, VeoPipeline.STAGE_DONE], "no Veo stages for a local clip", str(box.stages))
	var mono := true
	for i in range(1, box.progress.size()):
		if float(box.progress[i]) + 1e-6 < float(box.progress[i - 1]):
			mono = false
	check(mono and box.progress.size() > 3 and float(box.progress[0]) < 0.1 and is_equal_approx(float(box.progress[-1]), 1.0),
		"progress starts near 0 and rises to 100%", str(box.progress))
	var job := VeoJobs.load_job(sandbox_res + "/jobs", String(r.job_id))
	var warns: Array = r.get("warnings", [])
	check(job.get("kind") == VeoPipeline.KIND_LOCAL and job.get("state") == "done" and not bool(job.get("hybrid_used", true))
		and warns.size() == 1 and String(warns[0]).contains("shape"), "whole frame used; hybrid skipped because the clip is not map-shaped", str(warns))
	var probe := ffprobe(out, "stream=width,height:format=duration")
	check(probe.begins_with("1920|1080") and absf(float(probe.get_slice("\n", 1)) - 2.0) < 0.1, "fitted to FHD, crossfade loop applied", probe)
	var e := AdventureConfigPatch.get_map_entry(slib, out.get_file())
	check(e == {"w": COLS, "h": ROWS, "scale": 1.0, "scan_data": {}} and FileAccess.file_exists(out.get_basename() + ".poster.jpg")
		and media.get_playable(out) != "", "grid entry, poster and Theora cache like a generated map", str(e))
	check((await mock_requests()).size() == n0, "nothing was sent to the API")
	# a clip with the map's shape (as if Veo's output had been cropped): the hybrid composite applies
	var shaped := sandbox.path_join("samples/shaped.mp4")
	ffmpeg(["-loop", "1", "-i", "file:" + map_path(), "-vf", "scale=794:554,noise=alls=8:allf=t,format=yuv420p", "-t", "2.5",
		"-r", "24", "-c:v", "libx264", "-crf", "23", "file:" + shaped])
	box = watch(p)
	check(p.import_video({"video_path": shaped, "map_path": map_path(), "cols": COLS, "rows": ROWS, "category_dir": forest}) == OK,
		"map-shaped clip accepted")
	await wait_until(func() -> bool: return box.result != null, 90.0)
	r = box.result if box.result != null else {}
	job = VeoJobs.load_job(sandbox_res + "/jobs", String(r.get("job_id", "")))
	check(r.get("ok", false) and bool(job.get("hybrid_used", false)) and r.get("warnings", []).is_empty()
		and float(r.get("drift", {}).get("cells", 1.0)) < 0.05, "map-shaped clip: static areas pinned to the map, no drift", str(r))
	# webm (no container header parser): size and length come from ffprobe; rows resolved from the map's aspect
	var webm := sandbox.path_join("samples/veo_ok.webm")
	var ew := ffmpeg(["-i", "file:" + sample_ok, "-t", "2", "-c:v", "libvpx", "-b:v", "1M", "-an", "file:" + webm])
	var noentry := forest.path_join("Mana Tree Copy.jpg")
	copy_file(map_path(), noentry)
	box = watch(p)
	check(ew == 0 and p.import_video({"video_path": webm, "map_path": noentry, "category_dir": forest}) == OK, "webm clip accepted", p.get_last_error())
	await wait_until(func() -> bool: return box.result != null, 90.0)
	r = box.result if box.result != null else {}
	var e3 := AdventureConfigPatch.get_map_entry(slib, String(r.get("map_path", "")).get_file())
	check(r.get("ok", false) and e3.get("w") == 20 and e3.get("h") == 14,
		"webm imported via ffprobe; a map without entry or WxH name gets 20 columns and rows from its aspect", str(e3) + " " + str(r.get("error", "")))
	p.queue_free()
