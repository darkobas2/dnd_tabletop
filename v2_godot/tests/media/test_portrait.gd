extends "res://tests/lib/assertions.gd"

## AI tokens from a photo without paid calls: the catalog and its prices, the prompt, the consent (per player, withdrawn)
## and budget gates, the keyer on simulated model output, photo clean-up (size, EXIF, its orientation), the camera list and
## capture paths on fake devices and an ffmpeg test source, GeminiImageClient against the local mock (every answer kind,
## timeouts, no retries), the pipeline's refusals, the files written on accept and taken back on withdrawal (the sprite that
## comes back, the party row) with their privacy guards, deletion of photos and jobs, and the API key never on disk.

const Fx := preload("res://tests/media/portrait_fixtures.gd")
const JOBS := "user://test_sandbox/portrait/jobs"

var key := ""
var mock_pid := -1
var mock_base := ""
var mock_log := ""
var media: Node = null


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	key = "TEST-KEY-%s" % ("%d|%d" % [Time.get_ticks_usec(), randi()]).sha256_text().left(24)
	OS.set_environment("GEMINI_API_KEY", key)
	OS.unset_environment(GeminiImageClient.ENV_BASE_URL)
	media = root.get_node_or_null(^"Media")
	PortraitBudget.reset()
	_test_catalog()
	_test_prompts()
	_test_consent_and_budget()
	_test_keyer()
	_test_photo()
	_test_devices()
	await _test_ffmpeg_capture()
	await _test_godot_camera_protocol()
	if await _start_mock():
		await _test_client()
		await _test_pipeline()
		await _test_ab_tool()
	_test_files()
	_test_cleanup()
	_stop_mock()
	_test_key_never_written()
	finish()


func _test_catalog() -> void:
	section("catalog and prices")
	check(PortraitCatalog.DEFAULT_MODEL == "gemini-3.1-flash-image" and PortraitCatalog.label(PortraitCatalog.DEFAULT_MODEL) == "Nano Banana 2",
		"the cheaper Nano Banana 2 is the default (decision D8)")
	check_eq([PortraitCatalog.estimate_cost_usd("gemini-3.1-flash-image", "1K"), PortraitCatalog.estimate_cost_usd("gemini-3-pro-image", "1K"),
		PortraitCatalog.estimate_cost_usd("gemini-3.1-flash-lite-image", "1K")], [0.07, 0.15, 0.03], "estimates: $0.07, Pro $0.15, Lite $0.03")
	check(PortraitCatalog.estimate_cost_usd("gemini-3.1-flash-image", "2K") == 0.10 and PortraitCatalog.estimate_cost_usd("gemini-3.1-flash-lite-image", "2K") < 0.0
		and PortraitCatalog.estimate_cost_usd("gemini-2.5-flash-image", "1K") < 0.0, "2K priced where offered; Lite 2K and retired models unpriced")
	check(PortraitCatalog.validate_request("gemini-3.1-flash-lite-image", "2K").contains("does not offer 2K")
		and PortraitCatalog.validate_request("gemini-3-pro-image", "4K") != "" and PortraitCatalog.validate_request("imagen-4", "1K") != ""
		and PortraitCatalog.validate_request("gemini-3-pro-image", "2K") == "", "the image size is validated here (the API does not)")
	var usage := {"promptTokenCount": 818, "candidatesTokenCount": 1120, "thoughtsTokenCount": 412,
		"candidatesTokensDetails": [{"modality": "IMAGE", "tokenCount": 1120}]}
	check(is_equal_approx(PortraitCatalog.actual_cost_usd("gemini-3.1-flash-image", usage), (818 * 0.5 + 412 * 3.0 + 1120 * 60.0) / 1e6)
		and is_equal_approx(PortraitCatalog.actual_cost_usd("gemini-3-pro-image", usage), (818 * 2.0 + 412 * 12.0 + 1120 * 120.0) / 1e6)
		and PortraitCatalog.actual_cost_usd("gemini-3-pro-image", {}) < 0.0, "the actual cost from usageMetadata (thinking billed as text)")
	var listed := [{"id": "gemini-3-pro-image", "methods": ["generateContent"]}, {"id": "gemini-3.1-flash-image", "methods": ["countTokens"]},
		{"id": "gemini-2.5-flash-image", "methods": ["generateContent"]}]
	check_eq(PortraitCatalog.available(listed), ["gemini-3-pro-image"] as Array[String],
		"offered: priced AND in the live list with generateContent")


func _test_prompts() -> void:
	section("prompt (text-only style, decision D10)")
	var p := PortraitPrompts.build({"species": "elf", "lineage_name": "Wood Elf", "class": "wizard", "class_name": "Wizard",
		"style": "sticker", "extra": "freckles,\nred scarf"})
	check(p.contains("long pointed ears") and p.contains("wizard") and p.contains("spellbook") and p.contains("instantly recognisable")
		and p.contains("skin tone"), "ancestry, class and gear phrases; the likeness keeps the skin tone")
	check(p.contains("white die-cut border") and p.contains("chibi") and p.contains("pure green (#00FF00)") and p.contains("80%"),
		"sticker house style (decision D9) on flat green")
	check(p.contains("The player's wishes: freckles, red scarf") and not p.contains("\nred scarf"), "the player's wishes on one line")
	check(not p.to_lower().contains("image 2") and not p.contains("reference"), "no style reference image is described or sent")
	check(PortraitPrompts.key_color("orc", "fighter") == PortraitPrompts.KEY_MAGENTA and PortraitPrompts.key_color("human", "druid") == PortraitPrompts.KEY_MAGENTA
		and PortraitPrompts.key_color("human", "rogue", "a green cloak") == PortraitPrompts.KEY_MAGENTA
		and PortraitPrompts.key_color("tiefling", "warlock") == PortraitPrompts.KEY_GREEN, "magenta for green-heavy characters, never white")
	var d := PortraitPrompts.build({"species": "dragonborn", "lineage_name": "Gold", "class": "paladin", "style": "painted"})
	check(PortraitPrompts.likeness_limited("dragonborn") and d.contains("only the eye colour") and d.contains("gold scales")
		and d.contains("outside the figure") and not d.contains("white die-cut"), "a non-human head carries over less; painted has no rim")
	check(not PortraitPrompts.build({"species": "orc", "class": "barbarian"}).contains("skin tone"), "an orc's skin follows the ancestry")
	check(PortraitPrompts.clean_extra("x".repeat(500)).length() == PortraitPrompts.MAX_EXTRA, "wishes capped at 200 characters")
	check(PortraitPrompts.build({"species": "custom-folk", "species_name": "Owlfolk", "class": "artificer", "style": "nope"}).contains("an owlfolk artificer")
		and PortraitPrompts.build({"species": "", "class": ""}).contains("a human adventurer"), "custom species and unknown styles fall back")


func _test_consent_and_budget() -> void:
	section("consent and attestation gates (decisions D7, D15)")
	for lang in PortraitConsent.LANGS:
		var t := PortraitConsent.text_of(lang)
		check(t.contains("55") and t.contains("18") and t.contains("24"), "%s text: 55 days, 18+, 24 h" % lang)
	check(String(PortraitConsent.TEXT["sl"]["agree"]) == "Strinjam se" and PortraitConsent.text_of("sl").contains("Soglasje lahko kadar koli prekličeš"),
		"Slovenian wording")
	var ok := PortraitConsent.record("sl", true)
	check(PortraitConsent.is_valid(ok) and ok["lang"] == "sl" and ok["text_version"] == PortraitConsent.TEXT_VERSION and str(ok["at"]).ends_with("Z"),
		"a record: {at, text_version, adult, lang}")
	check(PortraitConsent.problem(PortraitConsent.record("en", false)).contains("18") and PortraitConsent.problem({}).contains("consent")
		and PortraitConsent.problem({"at": "x", "text_version": 0, "adult": true}).contains("earlier text"), "no attestation, none, an old text")
	check(PortraitConsent.TEXT_VERSION == 2 and PortraitConsent.text_of("sl").contains("Imeti moraš vsaj 18 let")
		and not PortraitConsent.text_of("sl").contains("Star moraš"), "Slovenian: the 18+ line addresses everyone alike (text version 2)")
	var v1 := PortraitConsent.record("sl", true)
	v1["text_version"] = 1
	check(PortraitConsent.problem(v1).contains("earlier text"), "a consent to the first text is asked again")
	var eva := PortraitConsent.record(PortraitConsent.BOTH, true, " Eva ")
	check(eva["player"] == "Eva" and PortraitConsent.reusable(eva, "eva") and not PortraitConsent.reusable(eva, "Luka")
		and not PortraitConsent.reusable(eva, ""), "a stored consent counts again only for the player who gave it")
	var gone := PortraitConsent.withdrawn(eva)
	check(not PortraitConsent.is_valid(gone) and not PortraitConsent.reusable(gone, "Eva") and PortraitConsent.problem(gone).contains("withdrew")
		and PortraitConsent.is_valid(eva), "a withdrawn consent counts for nothing")
	section("session budget (decision D8)")
	PortraitBudget.reset()
	check(PortraitBudget.cap_usd == 2.0 and PortraitBudget.allows(0.15) and PortraitBudget.text() == "Spent this session: $0.00 of $2.00",
		"$2 cap by default, shown")
	PortraitBudget.add(1.9)
	check(not PortraitBudget.allows(0.15) and PortraitBudget.problem(0.15).contains("budget") and PortraitBudget.allows(0.07),
		"a call over the cap is refused")
	PortraitBudget.set_cap(5.0)
	check(PortraitBudget.allows(0.15) and PortraitBudget.remaining() > 3.0, "a higher cap allows it")
	PortraitBudget.reset()


func _test_keyer() -> void:
	section("keyer on simulated model output")
	for spec: Array in [[PortraitPrompts.KEY_GREEN, "green"], [PortraitPrompts.KEY_MAGENTA, "magenta"]]:
		var s := Fx.sticker(384, spec[0])
		var t0 := Time.get_ticks_msec()
		var r := PortraitKeyer.key_out(s["image"])
		var ms := Time.get_ticks_msec() - t0
		check(r["ok"] and Fx.iou(r["image"], s["alpha"]) >= 0.99, "%s key: overlap with the true alpha %.4f (%d ms)" % [spec[1],
			Fx.iou(r["image"], s["alpha"]) if r["ok"] else 0.0, ms])
		if r["ok"]:
			var img: Image = r["image"]
			var hole := img.get_pixel(roundi(0.69 * 384), roundi(0.55 * 384))
			var shadow := img.get_pixel(roundi(0.5 * 384), roundi(0.9 * 384))
			var rim := img.get_pixel(192, roundi((0.3 - 0.12 - 0.012) * 384))
			check(hole.a < 0.05 and shadow.a < 0.05 and rim.a > 0.95 and rim.r > 0.9, "%s: the hole under the arm and the cast shadow go, the rim stays" % spec[1])
			check(not (img.get_pixel(int(0.5 * 384), int(0.55 * 384)).g > 0.9 and img.get_pixel(int(0.5 * 384), int(0.55 * 384)).r < 0.3), "%s: the figure is untouched" % spec[1])
	var noshadow := PortraitKeyer.key_out(Fx.sticker(256, PortraitPrompts.KEY_GREEN)["image"], {"shadows": false})
	check(noshadow["ok"] and (noshadow["image"] as Image).get_pixel(128, roundi(0.9 * 256)).a > 0.5, "re-key without shadows keeps the shadow")
	var noholes := PortraitKeyer.key_out(Fx.sticker(256, PortraitPrompts.KEY_GREEN)["image"], {"holes": false})
	check(noholes["ok"] and (noholes["image"] as Image).get_pixel(roundi(0.69 * 256), roundi(0.55 * 256)).a > 0.5, "re-key without holes keeps the gap")
	var busy := Image.create(128, 128, false, Image.FORMAT_RGB8)
	for y in 128:
		for x in 128:
			busy.set_pixel(x, y, Color.from_hsv(float(x * y % 97) / 97.0, 0.8, 0.8))
	var refused := PortraitKeyer.key_out(busy)
	check(not refused["ok"] and str(refused["error"]).contains("not one flat colour"), "a busy background is refused (generate again)")
	check(not PortraitKeyer.key_out(Image.create(8, 8, false, Image.FORMAT_RGB8))["ok"] and not PortraitKeyer.key_out(null)["ok"], "tiny or no image")
	# The library's art lost its white sticker rim (BASE/_token_originals keeps the art as it came, rim and all).
	var art_path := asset_file("_token_originals/player_sprites/Human_Fighter.png")
	if not FileAccess.file_exists(art_path):
		art_path = asset_file("player_sprites/Human_Fighter.png")
	if FileAccess.file_exists(art_path):
		var art := Image.load_from_file(art_path)
		var c := Fx.composite(art, 512, PortraitPrompts.KEY_GREEN)
		var r2 := PortraitKeyer.key_out(c["image"])
		check(r2["ok"] and Fx.iou(r2["image"], c["alpha"]) >= 0.98, "a library sticker on green comes back (overlap %.4f)" % (Fx.iou(r2["image"], c["alpha"]) if r2["ok"] else 0.0))
		check(r2["ok"] and _fringe(r2["image"]) < 6.0, "no green fringe on the edge (mean green excess %.1f)" % (_fringe(r2["image"]) if r2["ok"] else 99.0))
		var tok := TokenArt.process_image(r2["image"], TokenArt.OUTLINE_THIN)
		check(int(tok["rim"]) > 500 and (tok["image"] as Image).get_width() <= TokenArt.MAX_SIDE + 2 * TokenArt.MARGIN + 8,
			"TokenArt then removes its white rim (%d px) and draws the thin outline" % int(tok["rim"]))
	else:
		skip("library sticker composite: player_sprites/Human_Fighter.png is not next to the project")


## Mean green excess (G minus the mean of R and B) of the solid pixels next to transparency.
func _fringe(img: Image) -> float:
	var w := img.get_width()
	var d := img.get_data()
	var total := 0.0
	var count := 0
	for i in range(w + 1, (d.size() >> 2) - w - 1):
		if d[i * 4 + 3] < 128 or (d[(i - 1) * 4 + 3] >= 128 and d[(i + 1) * 4 + 3] >= 128 and d[(i - w) * 4 + 3] >= 128 and d[(i + w) * 4 + 3] >= 128):
			continue
		total += maxf(0.0, d[i * 4 + 1] - (d[i * 4] + d[i * 4 + 2]) / 2.0)
		count += 1
	return total / maxf(1.0, count)


func _test_photo() -> void:
	section("the photo: at most 1024 px, a fresh JPEG without EXIF")
	var big := Image.create(4000, 3000, false, Image.FORMAT_RGB8)
	big.fill(Color(0.6, 0.5, 0.4))
	var n := PhotoCapture.normalize(big)
	check(n.get_width() == 1024 and n.get_height() == 768 and n.get_format() == Image.FORMAT_RGB8, "4000×3000 → 1024×768")
	var sq := PhotoCapture.normalize(Image.create(1280, 720, false, Image.FORMAT_RGB8), true)
	check(sq.get_width() == 720 and sq.get_height() == 720, "a webcam frame's middle square (720×720)")
	var src := Image.create(1600, 1200, false, Image.FORMAT_RGB8)
	src.fill(Color(0.3, 0.5, 0.7))
	var path := sandbox_abs("photo_exif.jpg")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(Fx.jpeg_with_exif(src, "GPSFAKE46.05N14.50E"))
	f.close()
	check(Fx.find_bytes(FileAccess.get_file_as_bytes(path), "GPSFAKE".to_ascii_buffer()) > 0, "the test photo carries EXIF GPS data")
	var loaded := PhotoCapture.load_photo_file(path)
	check(loaded["ok"], "a JPEG with EXIF loads")
	if loaded["ok"]:
		var out := PhotoCapture.encode_jpeg(PhotoCapture.normalize(loaded["image"]))
		check(Fx.find_bytes(out, "Exif".to_ascii_buffer()) < 0 and Fx.find_bytes(out, "GPSFAKE".to_ascii_buffer()) < 0
			and out.slice(0, 3) == PackedByteArray([0xFF, 0xD8, 0xFF]), "re-encoded: no EXIF, no GPS")
	var up := Image.create(128, 96, false, Image.FORMAT_RGB8)
	for q in 4:
		up.fill_rect(Rect2i((q % 2) * 64, (q >> 1) * 48, 64, 48), [Color.RED, Color.LIME, Color.BLUE, Color.YELLOW][q])
	var upright := 0
	for o in range(1, 9):
		for le: bool in [false, true]:
			var at := sandbox_abs("orient_%d_%s.jpg" % [o, "ii" if le else "mm"])
			var fo := FileAccess.open(at, FileAccess.WRITE)
			fo.store_buffer(Fx.jpeg_with_orientation(Fx.stored_for_orientation(up, o), o, le))
			fo.close()
			var r := PhotoCapture.load_photo_file(at)
			if r["ok"] and _same_quadrants(r["image"], up):
				upright += 1
	check(upright == 16, "EXIF orientations 1-8, either byte order: the photo comes out upright (%d of 16)" % upright)
	check(PhotoCapture.exif_orientation(Fx.jpeg_with_exif(src, "GPSFAKE")) == 1 and PhotoCapture.exif_orientation(src.save_jpg_to_buffer()) == 1
		and PhotoCapture.exif_orientation(PackedByteArray([1, 2, 3])) == 1, "no orientation: as stored")
	write_text(sandbox_abs("me.heic"), "ftypheic")
	check(str(PhotoCapture.load_photo_file(sandbox_abs("me.heic"))["error"]).contains("JPEG"), "HEIC is refused with advice")
	Image.create(32, 32, false, Image.FORMAT_RGB8).save_png(sandbox_abs("tiny.png"))
	check(str(PhotoCapture.load_photo_file(sandbox_abs("tiny.png"))["error"]).contains("too small")
		and not PhotoCapture.load_photo_file(sandbox_abs("missing.jpg"))["ok"], "too small, missing")


## Same size and the same colour in each quadrant's middle (JPEG-tolerant).
func _same_quadrants(img: Image, want: Image) -> bool:
	if img.get_size() != want.get_size():
		return false
	for q in 4:
		var p := Vector2i((img.get_width() >> 2) + (q % 2) * (img.get_width() >> 1), (img.get_height() >> 2) + (q >> 1) * (img.get_height() >> 1))
		var a := img.get_pixelv(p)
		var b := want.get_pixelv(p)
		if absf(a.r - b.r) > 0.12 or absf(a.g - b.g) > 0.12 or absf(a.b - b.b) > 0.12:
			return false
	return true


func _test_devices() -> void:
	section("cameras: a fake device list, nothing opened")
	var sys := sandbox_abs("sys_video")
	Fx.fake_sysfs(sys, [["video0", "Integrated_Webcam_HD: Integrate", 0], ["video1", "Integrated_Webcam_HD: Integrate", 1],
		["video2", "eMeet Nova: eMeet Nova", 0], ["video3", "eMeet Nova: eMeet Nova", 1]])
	var devs := PhotoCapture.list_v4l2_devices(sys)
	check_eq(devs, [{"id": "video0", "path": "/dev/video0", "name": "Integrated Webcam HD"},
		{"id": "video2", "path": "/dev/video2", "name": "eMeet Nova"}] as Array[Dictionary], "capture nodes only, names from sysfs")
	check(PhotoCapture.list_v4l2_devices(sandbox_abs("no_such_dir")).is_empty(), "no cameras: an empty list")
	check(not PhotoCapture.real_devices_allowed(), "test runs never open a real camera")
	var src := FfmpegCameraSource.new()
	src.sys_root = sys
	src.list_devices()
	check(src.open("video0") == ERR_UNAUTHORIZED and not src.is_open() and src.last_error.contains("test runs"),
		"opening a real device is refused here")
	var still := PhotoCapture.ffmpeg_still_args("/dev/video2")
	check(" ".join(still).contains("-f v4l2 -input_format mjpeg -video_size 1280x720 -i /dev/video2") and " ".join(still).contains("-frames:v 1")
		and " ".join(still).contains("select=gte(n\\,15)") and still[-1] == "pipe:1", "the one-frame V4L2 grab (exposure frames skipped) on stdout")
	check(GodotCameraSource.pick_format([{"width": 640, "height": 480, "format": "YUYV 4:2:2"}, {"width": 1920, "height": 1080, "format": "Motion-JPEG"},
		{"width": 1280, "height": 720, "format": "Motion-JPEG"}]) == 2 and GodotCameraSource.pick_format([{"width": 640, "height": 480, "format": "YUYV"}]) == 0
		and GodotCameraSource.pick_format([]) == -1, "MJPEG 1280×720 is the format asked for")


func _test_ffmpeg_capture() -> void:
	section("ffmpeg capture on a test source (lavfi)")
	if OS.execute("ffmpeg", PackedStringArray(["-hide_banner", "-version"]), [], true) != 0:
		skip("ffmpeg is not installed")
		return
	var src := FfmpegCameraSource.new()
	src.input_override = PackedStringArray(["-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=30"])
	var still: Dictionary = await src.grab_still("test")
	check(still["ok"] and (still["image"] as Image).get_size() == Vector2i(1280, 720), "a one-frame grab through a pipe: 1280×720")
	var live := FfmpegCameraSource.new()
	live.input_override = PackedStringArray(["-re", "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=10"])
	var frames := [0]
	live.frame_changed.connect(func(_t: Texture2D) -> void: frames[0] += 1)
	check(live.open("test") == OK and live.is_open(), "the preview stream starts")
	var grabbed: Dictionary = await live.grab()
	check(grabbed["ok"] and (grabbed["image"] as Image).get_size() == Vector2i(1280, 720) and live.texture() != null and frames[0] >= 1,
		"preview frames arrive; the still is the newest full frame")
	live.close()
	check(not live.is_open(), "closed: ffmpeg stopped")
	var broken := FfmpegCameraSource.new()
	broken.input_override = PackedStringArray(["-f", "lavfi", "-i", "nosuchsource"])
	var bad: Dictionary = await broken.grab_still("test")
	check(not bad["ok"] and str(bad["error"]).begins_with("No picture"), "a failing camera gives a readable error")


func _test_godot_camera_protocol() -> void:
	section("CameraServer source on a stand-in (monitoring, format, close)")
	var api := Fx.FakeCameraApi.new()
	var feed: Fx.FakeFeed = api.add_feed(3, "eMeet Nova", [{"width": 640, "height": 480, "format": "YUYV 4:2:2"},
		{"width": 1280, "height": 720, "format": "Motion-JPEG"}])
	var src := GodotCameraSource.new(api)
	var devs: Array[Dictionary] = await src.list_devices()
	check(api.monitoring and devs.size() == 1 and devs[0]["name"] == "eMeet Nova", "monitoring first, then the feeds")
	check(src.open("3") == OK and src.is_open(), "opened")
	var order := ", ".join(PackedStringArray(api.calls))
	check(order.find("format 1") >= 0 and order.find("format 1") < order.find("active true") and order.find("texture 3") > order.find("active true"),
		"set_format (MJPEG 1280×720) before the feed is activated: %s" % order)
	var img := Image.create(1280, 720, false, Image.FORMAT_RGB8)
	img.fill(Color.ORANGE)
	var pushed := func() -> void: feed.push(img)
	pushed.call_deferred()
	var got: Dictionary = await src.grab()
	check(got["ok"] and (got["image"] as Image).get_pixel(5, 5).is_equal_approx(Color.ORANGE), "the still is the feed's next frame")
	src.close()
	check(not feed.is_connected("frame_changed", Callable(src, "_on_frame")) and not feed.feed_is_active and not api.monitoring
		and str(api.calls[-1]) == "monitoring false", "close: disconnected, the feed off, monitoring off")
	check(src.open("99") == ERR_DOES_NOT_EXIST, "an unknown camera")


func _start_mock() -> bool:
	section("mock server")
	var port_file := sandbox_abs("mock.port")
	mock_log = sandbox_abs("mock.log")
	var dummy := sandbox_abs("dummy.mp4")
	write_text(dummy, "x")
	mock_pid = OS.create_process("python3", PackedStringArray([ProjectSettings.globalize_path("res://tests/media/mock_veo_server.py"),
		"--port", "0", "--port-file", port_file, "--video", dummy, "--models",
		ProjectSettings.globalize_path("res://tests/media/fixtures/veo_models.json"), "--log", mock_log, "--max-page-size", "20",
		"--parent-pid", str(OS.get_process_id())]))
	var until := Time.get_ticks_msec() + 10000
	while not FileAccess.file_exists(port_file) and Time.get_ticks_msec() < until:
		await process_frame
	if not check(mock_pid > 0 and FileAccess.file_exists(port_file), "mock server started (python3)"):
		return false
	mock_base = "http://127.0.0.1:%s/v1beta" % FileAccess.get_file_as_string(port_file).strip_edges()
	return true


func _stop_mock() -> void:
	if mock_pid > 0:
		OS.kill(mock_pid)
		mock_pid = -1


func _mock(method: int, path: String, body: String = "") -> Dictionary:
	var h := HTTPRequest.new()
	h.timeout = 10.0
	root.add_child(h)
	h.request(mock_base.trim_suffix("/v1beta") + path, PackedStringArray(["Content-Type: application/json"]), method, body)
	var res: Array = await h.request_completed
	h.queue_free()
	var parsed: Variant = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8())
	return parsed if parsed is Dictionary else {}


func _scenario(mode: String, image: String = "", delay: float = 0.0) -> void:
	await _mock(HTTPClient.METHOD_POST, "/__mock/image_scenario", JSON.stringify({"mode": mode, "image": image, "delay": delay}))


func _requests() -> Array:
	return (await _mock(HTTPClient.METHOD_GET, "/__mock/image_requests")).get("requests", [])


func _client() -> GeminiImageClient:
	var c := GeminiImageClient.new()
	c.base_url = mock_base
	c.generate_timeout_s = 3.0
	root.add_child(c)
	return c


func _png_file() -> String:
	var p := sandbox_abs("model_output.png")
	if not FileAccess.file_exists(p):
		(Fx.sticker(256, PortraitPrompts.KEY_GREEN, false)["image"] as Image).save_png(p)
	return p


func _test_client() -> void:
	section("GeminiImageClient against the mock")
	var c := _client()
	var lm: Dictionary = await c.list_models()
	check(lm["ok"] and (lm["models"] as Array).size() > 20 and PortraitCatalog.available(lm["models"]).size() == 3,
		"the free model list (paginated): the three priced image models are available")
	check(not GeminiImageClient.validate_model("veo-3.1-generate-preview", lm["models"]).ok
		and str(GeminiImageClient.validate_model("veo-3.1-generate-preview", lm["models"]).error).contains("cannot generate images"),
		"a Veo model cannot make images")
	var photo := PhotoCapture.encode_jpeg(PhotoCapture.normalize(Fx.sticker(300, Color(0.5, 0.6, 0.7), false)["image"]))
	var images := [{"mime": "image/jpeg", "data": photo}]
	await _scenario("png", _png_file())
	var r: Dictionary = await c.generate("gemini-3.1-flash-image", "Make a token.", images, "1K")
	check(r["ok"] and r["mime"] == "image/png" and (r["image"] as PackedByteArray) == FileAccess.get_file_as_bytes(_png_file())
		and r["billed"] == "yes" and int(r["usage"]["candidatesTokenCount"]) == 1120, "PNG answer: the exact bytes, usage")
	var sent: Array = await _requests()
	var last: Dictionary = sent[-1] if not sent.is_empty() else {}
	check(last.get("store") == false and last.get("modalities") == ["IMAGE"] and last.get("aspect") == "1:1" and last.get("size") == "1K"
		and (last.get("images", []) as Array).size() == 1 and last["images"][0]["mime"] == "image/jpeg" and last["images"][0]["exif"] == false
		and str(last.get("prompt", "")) == "Make a token.", "the request: store false, IMAGE only, 1:1, 1K, one EXIF-free JPEG, the prompt")
	var jpg := sandbox_abs("model_output.jpg")
	var jf := FileAccess.open(jpg, FileAccess.WRITE)
	jf.store_buffer(Image.load_from_file(_png_file()).save_jpg_to_buffer(0.9))
	jf.close()
	await _scenario("jpeg", jpg)
	r = await c.generate("gemini-3-pro-image", "Make a token.", images, "2K")
	check(r["ok"] and r["mime"] == "image/jpeg", "a JPEG answer is sniffed as JPEG")
	await _scenario("thought", _png_file())
	r = await c.generate("gemini-3-pro-image", "Make a token.", images, "1K")
	check(r["ok"] and (r["image"] as PackedByteArray) == FileAccess.get_file_as_bytes(_png_file()) and str(r["text"]) == "Here is your token.",
		"thought parts are skipped: the final image")
	for spec: Array in [["image_safety", "safety filter blocked the image (IMAGE_SAFETY)", "yes"], ["block", "blocked the request (SAFETY)", "yes"],
			["text_stop", "answered with text instead of an image", "yes"], ["not_image", "no PNG or JPEG", "yes"],
			["bad_request", "Nothing was generated, so nothing is billed", "no"], ["quota", "Quota or rate limit", "no"],
			["server_error", "Google's server reported an error", "no"]]:
		await _scenario(spec[0], _png_file())
		var before: int = (await _requests()).size()
		r = await c.generate("gemini-3.1-flash-image", "Make a token.", images, "1K")
		var after: int = (await _requests()).size()
		check(not r["ok"] and str(r["error"]).contains(spec[1]) and r["billed"] == spec[2] and after == before + 1,
			"%s → \"%s\", billed %s, one request, no retry" % [spec[0], spec[1], spec[2]])
	await _scenario("hang", _png_file(), 5.0)
	r = await c.generate("gemini-3.1-flash-image", "Make a token.", images, "1K")
	check(not r["ok"] and str(r["error"]).contains("did not answer in time") and str(r["error"]).contains("unknown whether") and r["billed"] == "maybe",
		"a hanging answer times out; billing is unknown")
	var before_nokey: int = (await _requests()).size()
	OS.set_environment("GEMINI_API_KEY", "")
	r = await c.generate("gemini-3.1-flash-image", "Make a token.", images, "1K")
	OS.set_environment("GEMINI_API_KEY", key)
	check(not r["ok"] and r.get("no_key", false) and (await _requests()).size() == before_nokey, "no key: nothing is sent")
	check(not (await c.generate("gemini-3.1-flash-image", "", images, "1K"))["ok"] and not (await c.generate("gemini-3.1-flash-image", "x", [], "1K"))["ok"]
		and not (await c.generate("../evil", "x", images, "1K"))["ok"], "empty prompt, no photo, a bad model id: refused locally")
	OS.set_environment("GEMINI_API_KEY", "BAD-KEY")
	r = await c.generate("gemini-3.1-flash-image", "Make a token.", images, "1K")
	OS.set_environment("GEMINI_API_KEY", key)
	check(not r["ok"] and str(r["error"]).contains("rejected the Gemini API key"), "a rejected key")
	check_eq(GeminiImageClient.parse_response({"candidates": [{"content": {"parts": [{"inline_data": {"mime_type": "image/png",
		"data": Marshalls.raw_to_base64(FileAccess.get_file_as_bytes(_png_file()))}}]}, "finishReason": "STOP"}]})["ok"], true,
		"snake_case inline_data is read too")
	c.queue_free()


func _consent() -> Dictionary:
	return PortraitConsent.record("en", true)


func _pipeline() -> PortraitPipeline:
	var p := PortraitPipeline.new()
	p.jobs_dir = JOBS
	p.client = _client()
	root.add_child(p)
	return p


func _req(model: String, cost: float) -> Dictionary:
	return {"model": model, "size": "1K", "confirmed_cost_usd": cost, "choices": {"species": "elf", "class": "wizard", "style": "sticker"}}


func _test_pipeline() -> void:
	section("pipeline: every gate before a paid call")
	PortraitBudget.reset()
	await _scenario("png", _png_file())
	var p := _pipeline()
	await process_frame
	check(p.begin(PortraitConsent.record("en", false)) == ERR_UNAUTHORIZED and p.job.is_empty() and p.last_error.contains("18"),
		"no 18+ attestation: no job")
	check(p.begin({}) == ERR_UNAUTHORIZED and p.job.is_empty(), "no consent: no job")
	check(p.set_photo(Image.create(400, 400, false, Image.FORMAT_RGB8)) == ERR_UNAUTHORIZED, "no photo before the consent")
	check(p.begin(_consent(), {"species": "elf", "class": "wizard"}) == OK and not p.job.is_empty() and p.has_consent(), "consent given: a job")
	var start_count: int = (await _requests()).size()
	check(p.check(_req("gemini-3.1-flash-image", 0.07)).contains("photo"), "no photo yet")
	var cam := Fx.sticker(640, Color(0.45, 0.55, 0.62), false)["image"] as Image
	var wide := Image.create(1280, 720, false, Image.FORMAT_RGB8)
	wide.blit_rect(cam, Rect2i(0, 0, 640, 640), Vector2i(320, 40))
	check(p.set_photo(wide, true) == OK and p.has_photo() and p.photo.get_size() == Vector2i(720, 720), "the webcam frame's square is the photo")
	var photo_file := PortraitJobs.photo_path(JOBS, p.job)
	check((FileAccess.get_unix_permissions(photo_file) & 63) == 0, "the photo is readable by this user only (no group or other bits)")
	check(p.check(_req("gemini-3.1-flash-image", 0.07)).contains("model list"), "the live model list first")
	await p.refresh_models()
	check(p.available_models().size() == 3, "models offered: priced and listed")
	var saved_models := p.models
	p.models = [{"id": "gemini-3-pro-image", "methods": ["generateContent"]}]
	check(p.check(_req("gemini-3.1-flash-image", 0.07)).contains("not available for this API key"), "a model missing from the live list")
	p.models = saved_models
	check(p.check(_req("gemini-3.1-flash-image", -1.0)).contains("not confirmed"), "no confirmed price")
	check(p.check(_req("gemini-3-pro-image", 0.07)).contains("$0.15") and p.start(_req("gemini-3-pro-image", 0.07)) == ERR_UNAUTHORIZED,
		"a stale confirmation ($0.07 for Pro's $0.15) is refused")
	check(p.check({"model": "gemini-3.1-flash-lite-image", "size": "2K", "confirmed_cost_usd": 0.03}).contains("2K"), "an unoffered size")
	PortraitBudget.set_cap(0.05)
	check(p.check(_req("gemini-3.1-flash-image", 0.07)).contains("budget"), "over the session cap")
	PortraitBudget.set_cap(2.0)
	OS.set_environment("GEMINI_API_KEY", "")
	check(p.check(_req("gemini-3.1-flash-image", 0.07)).contains("API key"), "no key")
	OS.set_environment("GEMINI_API_KEY", key)
	p.save_check = func() -> String: return "nowhere to keep the token"
	check(p.check(_req("gemini-3.1-flash-image", 0.07)) == "nowhere to keep the token", "a token that could not be kept: refused first")
	p.save_check = Callable()
	check((await _requests()).size() == start_count, "nothing was sent while a gate was closed")
	section("pipeline: a token from the mock")
	var got := []
	p.generated.connect(func(r: Dictionary) -> void: got.append(r))
	check(p.start(_req("gemini-3.1-flash-image", 0.07)) == OK and p.is_busy(), "started")
	check(p.start(_req("gemini-3.1-flash-image", 0.07)) == ERR_UNAUTHORIZED, "one call at a time")
	var until := Time.get_ticks_msec() + 20000
	while got.is_empty() and Time.get_ticks_msec() < until:
		await process_frame
	var res: Dictionary = got[0] if not got.is_empty() else {}
	check(res.get("ok", false) and p.raw != null and p.keyed != null and p.previews.size() == 3, "generated, keyed, three outline previews")
	check(p.result_info.get("model") == "gemini-3.1-flash-image" and p.result_info.get("style") == "sticker" and p.result_info.get("file") == "result_1.png",
		"the result remembers the model and style that made it")
	var sent: Array = await _requests()
	check(sent.size() == start_count + 1 and str(sent[-1]["prompt"]).contains("long pointed ears") and sent[-1]["images"][0]["bytes"] == FileAccess.get_size(photo_file),
		"one request: the built prompt and the stored photo")
	check(is_equal_approx(PortraitBudget.spent_usd, PortraitCatalog.actual_cost_usd("gemini-3.1-flash-image", {"promptTokenCount": 818,
		"candidatesTokenCount": 1120, "thoughtsTokenCount": 412, "candidatesTokensDetails": [{"modality": "IMAGE", "tokenCount": 1120}]}))
		and PortraitBudget.calls == 1, "the session's spending counts the actual cost")
	var job := PortraitJobs.load_job(JOBS, str(p.job["id"]))
	check(job.get("consent", {}).get("adult") == true and (job.get("results", []) as Array).size() == 1
		and FileAccess.file_exists(PortraitJobs.dir_of(JOBS, str(job["id"])).path_join("result_1.png")), "job.json: consent, the result file")
	var token := p.token_image()
	check(token != null and token.get_width() == token.get_height() and token.get_width() <= 512 and token.get_pixel(0, 0).a == 0.0,
		"the token: square, at most 512 px, transparent around the figure")
	var keyed_events := []
	p.keyed_changed.connect(func(r: Dictionary) -> void: keyed_events.append(r))
	p.rekey({"tolerance": 0.3, "shadows": false, "holes": true})
	until = Time.get_ticks_msec() + 10000
	while keyed_events.is_empty() and Time.get_ticks_msec() < until:
		await process_frame
	check(not keyed_events.is_empty() and keyed_events[0]["ok"] and (await _requests()).size() == start_count + 1, "re-keying is local and free")
	section("pipeline: a refusal is final until the DM clicks again")
	await _scenario("image_safety")
	got.clear()
	p.start(_req("gemini-3.1-flash-image", 0.07))
	until = Time.get_ticks_msec() + 10000
	while got.is_empty() and Time.get_ticks_msec() < until:
		await process_frame
	for i in 30:
		await process_frame
	check(not got.is_empty() and not got[0]["ok"] and str(got[0]["error"]).contains("IMAGE_SAFETY") and (await _requests()).size() == start_count + 2
		and p.get_state() == PortraitPipeline.STATE_FAILED, "IMAGE_SAFETY: shown, no automatic retry")
	check(PortraitBudget.calls == 2 and PortraitBudget.spent_usd > 0.1, "a refused image may be billed: counted")
	section("pipeline: accept and discard")
	var dir := PortraitJobs.dir_of(JOBS, str(p.job["id"]))
	p.finish_accept()
	check(not FileAccess.file_exists(photo_file) and not FileAccess.file_exists(dir.path_join("result_1.png"))
		and PortraitJobs.load_job(JOBS, str(p.job["id"]))["photo_deleted"]["why"] == "accepted", "accept: photo and results deleted")
	var q := _pipeline()
	await process_frame
	q.begin(_consent())
	q.set_photo(cam)
	var qdir := PortraitJobs.dir_of(JOBS, str(q.job["id"]))
	q.discard("withdrawn")
	check(not DirAccess.dir_exists_absolute(qdir) and q.job.is_empty(), "withdrawn: the whole job is deleted")
	p.queue_free()
	q.queue_free()
	await process_frame


func _test_ab_tool() -> void:
	section("the A/B test tool (paid at the table; here the mock)")
	var photo := sandbox_abs("ab_photo.jpg")
	var f := FileAccess.open(photo, FileAccess.WRITE)
	f.store_buffer(PhotoCapture.encode_jpeg(PhotoCapture.normalize(Fx.sticker(400, Color(0.5, 0.6, 0.7), false)["image"])))
	f.close()
	var out := sandbox_abs("ab_out")
	OS.set_environment(GeminiImageClient.ENV_BASE_URL, mock_base)
	await _scenario("png", _png_file())
	var before: int = (await _requests()).size()
	var runner: Object = load("res://tools/portrait_ab/portrait_ab_run.gd").new()
	var code: int = await runner.call("run", self, {"photo": photo, "adult": "true", "out": out})
	check(code == 2 and (await _requests()).size() == before and str(runner.get("lines")[-1]).contains("--confirm-usd=0.25"),
		"without the confirmed total ($0.25) nothing is sent")
	runner = load("res://tools/portrait_ab/portrait_ab_run.gd").new()
	code = await runner.call("run", self, {"photo": photo, "confirm-usd": "0.25", "out": out})
	check(code == 2 and (await _requests()).size() == before, "without --adult nothing is sent")
	runner = load("res://tools/portrait_ab/portrait_ab_run.gd").new()
	code = await runner.call("run", self, {"photo": photo, "adult": "true", "confirm-usd": "0.25", "out": out})
	var summary: Variant = JSON.parse_string(FileAccess.get_file_as_string(out.path_join("summary.json")))
	var rows: Array = summary.get("rows", []) if summary is Dictionary else []
	check(code == 0 and (await _requests()).size() == before + 3 and rows.size() == 3 and rows.all(func(r: Dictionary) -> bool:
		return r["ok"] and r["keyed"] and float(r["cost_usd"]) > 0.0) and FileAccess.file_exists(out.path_join("contact_sheet.png")),
		"Pro, Nano Banana 2 and Lite at 1K: keyed, priced, a contact sheet")
	check(not FileAccess.file_exists(out.path_join("ab_photo.jpg")) and DirAccess.get_files_at(out).size() == 8, "only results are written, never the photo")
	OS.unset_environment(GeminiImageClient.ENV_BASE_URL)


func _test_files() -> void:
	section("accepted files: names and privacy")
	check(PortraitFiles.token_file_name("c_7f3a1c9e", "Mira") == "pc_mira_7f3a.png"
		and PortraitFiles.token_file_name("c_7f3a1c9e", "Žan Kovač") == "pc_zan_kovac_7f3a.png"
		and PortraitFiles.token_file_name("c_7f3a1c9e", "") == "pc_character_7f3a.png"
		and PortraitFiles.token_file_name("c_7f3a1c9e", "Mira", ["pc_mira_7f3a.png"]) == "pc_mira_7f3a1c9e.png", "pc_<slug>_<id4>.png")
	check(PortraitFiles.problem().contains("test runs") and PortraitFiles.write_token("pc_x_0000.png", Image.create(4, 4, false, Image.FORMAT_RGBA8)) == "",
		"test runs never write into the real player_sprites")
	var base := sandbox_abs("base")
	DirAccess.make_dir_recursive_absolute(base.path_join("player_sprites"))
	ConfigManager.base_dir_override = base
	check(PortraitFiles.problem() == "", "a plain folder: allowed")
	DirAccess.make_dir_recursive_absolute(base.path_join(".git"))
	write_text(base.path_join(".gitignore"), "_characters/\ncampaigns/\n")
	check(PortraitFiles.problem().contains("pc_*.png"), "a git checkout without the pc_*.png rule: refused")
	write_text(base.path_join(".gitignore"), "_characters/\nplayer_sprites/pc_*.png\n")
	check(PortraitFiles.problem() == "", "with the rule: allowed")
	var img := Image.create(64, 80, false, Image.FORMAT_RGBA8)
	img.fill_rect(Rect2i(10, 10, 40, 60), Color.CORAL)
	var tpath := PortraitFiles.write_token("pc_mira_7f3a.png", img)
	var ppath := PortraitFiles.write_portrait("c_7f3a1c9e", img)
	check(tpath == base.path_join("player_sprites/pc_mira_7f3a.png") and Image.load_from_file(tpath).get_pixel(0, 0).a == 0.0
		and ppath == base.path_join("_characters/c_7f3a1c9e/portrait.png") and FileAccess.file_exists(ppath), "token and portrait written")
	check(PortraitFiles.write_token("../evil.png", img) == "" and PortraitFiles.write_token("Elf_Cleric.png", img) == "", "only pc_ files")
	var rec := CharacterRecord.create("c_7f3a1c9e", {"name": "Mira", "sprite": "Elf_Cleric2.png"})
	var meta := PortraitFiles.meta("gemini-3.1-flash-image", "sticker", 0.0688, PortraitConsent.record("sl", true))
	var with := PortraitFiles.with_token(rec, "pc_mira_7f3a.png", meta)
	check(with["sprite"] == "pc_mira_7f3a.png" and with["sprite_aliases"] == ["Elf_Cleric2.png"] and with["portrait"]["consent"]["lang"] == "sl"
		and with["portrait"]["file"] == "portrait.png" and with["portrait"]["token"] == "pc_mira_7f3a.png" and PortraitFiles.ai_token_file(with) == "pc_mira_7f3a.png",
		"the record: new sprite, the old one an earlier sprite, the portrait entry with its token file and consent")
	check(not PortraitFiles.without_token(with)["ok"] and FileAccess.file_exists(tpath), "the earlier sprite is not in player_sprites: nothing to go back to")
	img.save_png(base.path_join("player_sprites/Elf_Cleric2.png"))
	var back := PortraitFiles.without_token(with)
	check(back["ok"] and back["record"]["sprite"] == "Elf_Cleric2.png" and back["record"]["sprite_aliases"] == ["pc_mira_7f3a.png"]
		and not (back["record"] as Dictionary).has("portrait") and FileAccess.file_exists(tpath) and FileAccess.file_exists(ppath),
		"withdrawn after accept: the library sprite back, the AI token's name an earlier sprite (rows and creatures on it find Mira); no file touched yet")
	check(PortraitFiles.remove_files(back["remove"]).size() == 2 and not FileAccess.file_exists(tpath) and not FileAccess.file_exists(ppath),
		"the files go once the record is written")
	var others: Array[Dictionary] = [CharacterRecord.create("c_0000beef", {"name": "Odile", "sprite": "Elf_Cleric2.png"})]
	check(PortraitFiles.fallback_sprite(with, others) == "" and PortraitFiles.without_token(with, "Human_Fighter.png", others)["record"]["sprite"] == "Human_Fighter.png",
		"an earlier sprite another character shows now does not come back; one the DM picks does")
	var made_with: Array[Dictionary] = [CharacterRecord.create("c_7f3a1c9e", {"name": "Mira", "sprite": "pc_mira_7f3a.png"})]
	img.save_png(base.path_join("player_sprites/pc_mira_7f3a.png"))
	var own := PortraitFiles.token_file_name("c_7f3a1c9e", "Mira", PortraitFiles.used_names(made_with))
	var over_copy := PortraitFiles.with_token(made_with[0], own, meta)
	check(own == "pc_mira_7f3a1c9e.png" and PortraitFiles.fallback_sprite(over_copy) == "pc_mira_7f3a.png"
		and PortraitFiles.without_token(over_copy)["record"]["sprite"] == "pc_mira_7f3a.png", "an AI token never overwrites the character's copy; the copy comes back")
	check(PortraitFiles.token_file_name("c_7f3a1c9e", "Mira", [own]) == "pc_mira_7f3a1c9e_2.png", "a name in use or on disk is never taken")
	check(PortraitFiles.ai_token_file({"sprite": "pc_x_0000.png", "portrait": {"file": "portrait.png"}}) == "pc_x_0000.png"
		and PortraitFiles.ai_token_file({"sprite": "pc_x_0000.png"}) == "", "earlier records: a pc_ sprite next to a portrait entry; a copy alone is no AI token")
	var adv := sandbox_abs("adventure")
	DirAccess.make_dir_recursive_absolute(adv)
	write_text(adv.path_join("config.json"), JSON.stringify({"tokens": {"Goblin.png": {"count": 2}}, "player_sprites": {"Artificer.png": {"enabled": true},
		"Elf_Cleric2.png": {"enabled": true, "name": "Mira", "size": 137}, "Elf_Cleric3.png": {"enabled": true}}}, "    "))
	var moved := PortraitFiles.rekey_party_row(adv, "Elf_Cleric2.png", "pc_mira_7f3a.png")
	var cfg := ConfigManager.load_adventure(adv)
	check(moved == OK and (cfg["player_sprites"] as Dictionary).keys() == ["Artificer.png", "pc_mira_7f3a.png", "Elf_Cleric3.png"]
		and cfg["player_sprites"]["pc_mira_7f3a.png"]["size"] == 137 and cfg["tokens"]["Goblin.png"]["count"] == 2,
		"the party row moves in place with its settings (V1 keys rows by sprite file)")
	check(PortraitFiles.rekey_party_row(adv, "Artificer.png", "Elf_Cleric3.png") == OK
		and (ConfigManager.load_adventure(adv)["player_sprites"] as Dictionary).keys() == ["Artificer.png", "pc_mira_7f3a.png", "Elf_Cleric3.png"],
		"never onto another row")
	SafeFiles.remove_tree(base.path_join("player_sprites"))
	var da := DirAccess.open(base)
	DirAccess.make_dir_recursive_absolute(sandbox_abs("elsewhere"))
	if da != null and da.create_link(sandbox_abs("elsewhere"), base.path_join("player_sprites")) == OK:
		check(PortraitFiles.problem().contains("link"), "player_sprites linked to another folder: refused")
	else:
		skip("symlinks cannot be made here")
	ConfigManager.base_dir_override = ""


func _test_cleanup() -> void:
	section("photos deleted after 24 h, jobs after 7 days")
	var fresh := PortraitJobs.create(JOBS, _consent())
	PortraitJobs.store_photo(JOBS, fresh, PackedByteArray([0xFF, 0xD8, 0xFF, 0xD9]))
	var old := PortraitJobs.create(JOBS, _consent())
	PortraitJobs.store_photo(JOBS, old, PackedByteArray([0xFF, 0xD8, 0xFF, 0xD9]))
	old["photo_unix"] = Time.get_unix_time_from_system() - PortraitJobs.PHOTO_TTL_S - 60
	PortraitJobs.save(JOBS, old)
	var ancient := PortraitJobs.create(JOBS, _consent())
	ancient["created_unix"] = Time.get_unix_time_from_system() - PortraitJobs.KEEP_S - 60
	PortraitJobs.save(JOBS, ancient)
	var n := PortraitJobs.prune(JOBS)
	check(n["photos"] >= 1 and n["jobs"] >= 1, "pruned: %s" % str(n))
	check(FileAccess.file_exists(PortraitJobs.photo_path(JOBS, fresh)) and not FileAccess.file_exists(PortraitJobs.photo_path(JOBS, old))
		and PortraitJobs.load_job(JOBS, str(old["id"]))["photo_deleted"]["why"] == "expired" and PortraitJobs.load_job(JOBS, str(ancient["id"])).is_empty(),
		"a fresh photo stays; a day-old one goes; a week-old job goes")
	check(PortraitJobs.prune(JOBS, Time.get_unix_time_from_system() + PortraitJobs.PHOTO_TTL_S + 1)["photos"] >= 1
		and not FileAccess.file_exists(PortraitJobs.photo_path(JOBS, fresh)), "24 h later the fresh one goes too")


func _test_key_never_written() -> void:
	section("the API key never reaches the disk")
	var hits := PackedStringArray()
	var scanned := [0]
	for dir: String in [sandbox_abs(), ProjectSettings.globalize_path("user://logs")]:
		_scan(dir, key.to_utf8_buffer(), hits, scanned)
	check(scanned[0] > 5 and hits.is_empty(), "no file holds the key (%d files scanned, incl. Godot's and the mock's logs)" % scanned[0])
	check(FileAccess.get_file_as_string(mock_log).contains("key_sha=" + key.sha256_text().left(12)), "the mock saw the key (by its hash only)")


func _scan(dir: String, needle: PackedByteArray, hits: PackedStringArray, scanned: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		var p := dir.path_join(f)
		if FileAccess.get_size(p) > 64 * 1024 * 1024:
			continue
		scanned[0] += 1
		if Fx.find_bytes(FileAccess.get_file_as_bytes(p), needle) >= 0:
			hits.append(p)
	for sub in SafeFiles.subfolders(dir):
		_scan(dir.path_join(sub), needle, hits, scanned)
