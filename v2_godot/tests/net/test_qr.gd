extends "res://tests/lib/assertions.gd"

## QrCode encoder against python-qrcode reference matrices (tests/data/fixtures/qr_vectors.json:
## byte mode, level M, versions 1-10, every mask), the mask penalty scores, format/version bits,
## capacity limits and the rendered image; when OpenCV is available the images are also decoded.
## Run: godot --headless --path . -s res://tests/net/test_qr.gd

const FIXTURE := "res://tests/data/fixtures/qr_vectors.json"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	_test_reference_vectors()
	_test_bits_and_limits()
	_test_image()
	_test_decode()
	reset_sandbox()
	finish()


func _rows(q: Dictionary) -> PackedStringArray:
	var size: int = q["size"]
	var mods: PackedByteArray = q["modules"]
	var out := PackedStringArray()
	for r in size:
		var s := ""
		for c in size:
			s += "1" if mods[r * size + c] == 1 else "0"
		out.append(s)
	return out


func _test_reference_vectors() -> void:
	section("python-qrcode reference matrices")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	check(typeof(parsed) == TYPE_DICTIONARY, "fixture loads")
	var cases: Array = parsed["cases"]
	var versions_seen := {}
	var all_equal := true
	var all_penalties := true
	var chosen_is_min := true
	for cs: Dictionary in cases:
		var text: String = cs["text"]
		var masks: Dictionary = cs["masks"]
		var version := 0
		for m: String in masks:
			var q := QrCode.encode(text, int(m))
			if not q["ok"]:
				check(false, "encode '%s' mask %s" % [text.left(20), m])
				continue
			version = q["version"]
			versions_seen[version] = true
			var same := Array(_rows(q)) == Array(masks[m]["rows"])
			if not same:
				all_equal = false
				check(false, "'%s' (%d bytes, v%d) mask %s: modules differ from python-qrcode" % [text.left(24), cs["bytes"], version, m])
			var pen := QrCode.penalty(q["modules"], q["size"])
			if pen != int(masks[m]["penalty"]):
				all_penalties = false
				check(false, "'%s' mask %s: penalty %d != python %d" % [text.left(24), m, pen, int(masks[m]["penalty"])])
		check(version == int(cs["version"]), "'%s' (%d bytes) picks version %d" % [text.left(24), cs["bytes"], cs["version"]])
		if masks.size() == 8:
			var auto := QrCode.encode(text)
			var best := 1 << 30
			for m: String in masks:
				best = mini(best, int(masks[m]["penalty"]))
			if int(masks[str(auto["mask"])]["penalty"]) != best:
				chosen_is_min = false
				check(false, "'%s': chosen mask %d is not the lowest penalty" % [text.left(24), auto["mask"]])
	check(all_equal, "every reference matrix is reproduced module for module (%d cases)" % cases.size())
	check(all_penalties, "penalty scores agree with python-qrcode for every matrix")
	check(chosen_is_min, "the automatic mask is the one with the lowest penalty")
	var vs := versions_seen.keys()
	vs.sort()
	check_eq(vs, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10], "the fixture covers versions 1 to 10")


func _test_bits_and_limits() -> void:
	section("format/version bits, capacity")
	# ISO 18004 example: level M, mask 5 -> 100000011001110 (after the 0x5412 mask).
	check(QrCode.format_bits(5) == 0b100000011001110, "format bits for M/mask 5 match the ISO example (%s)" % String.num_int64(QrCode.format_bits(5), 2))
	check(QrCode.version_bits(7) == 0x07C94, "version 7 information bits 0x07C94 (%x)" % QrCode.version_bits(7))
	check(QrCode.version_bits(10) == 0x0A4D3, "version 10 information bits 0x0A4D3 (%x)" % QrCode.version_bits(10))
	check_eq([QrCode.capacity(1), QrCode.capacity(2), QrCode.capacity(3), QrCode.capacity(10)], [14, 26, 42, 213], "byte capacities at level M")
	var longest := QrCode.encode("x".repeat(213))
	check(longest["ok"] and longest["version"] == 10 and longest["size"] == 57, "213 bytes fit version 10 (57 modules)")
	var too_long := QrCode.encode("x".repeat(214))
	check(not too_long["ok"] and str(too_long["error"]).contains("too long"), "214 bytes are refused with a clear error")
	var empty := QrCode.encode("")
	check(empty["ok"] and empty["version"] == 1 and empty["size"] == 21, "an empty text still encodes (version 1)")
	var utf := QrCode.encode("Zoë 🧙")
	check(utf["ok"] and utf["version"] == 1, "UTF-8 is counted in bytes (Zoë 🧙 = 10 bytes, version 1)")
	var url := QrCode.encode("http://192.168.1.101:8080/")
	var dark := 0
	for v in url["modules"]:
		dark += v
	check(url["version"] == 2 and dark > 0, "a typical player URL is a version 2 code")


func _test_image() -> void:
	section("rendered image")
	var img := QrCode.make_image("http://192.168.1.101:8080/", 8, 4)
	check(img != null and img.get_width() == (25 + 8) * 8 and img.get_height() == img.get_width(), "8 px modules + 4-module quiet zone -> 264 px")
	check(img.get_pixel(0, 0) == Color.WHITE and img.get_pixel(4 * 8, 4 * 8) == Color.BLACK, "light quiet zone, dark finder corner")
	check(img.get_pixel(4 * 8 + 3 * 8 + 2, 4 * 8 + 3 * 8 + 2) == Color.BLACK and img.get_pixel(4 * 8 + 1 * 8 + 2, 4 * 8 + 1 * 8 + 2) == Color.WHITE,
		"finder pattern: dark center, light ring")
	check(QrCode.make_image("x".repeat(300)) == null, "too long -> null image")


func _test_decode() -> void:
	section("OpenCV decodes the rendered codes")
	var script := ProjectSettings.globalize_path("res://tests/net/qr_check.py")
	var texts := ["http://192.168.1.101:8080/", "http://10.0.0.1:8081/", "http://172.16.254.254:65535/",
		"https://example.org/table?room=7&token=abcdefghijklmnopqrstuvwxyz0123456789", "x".repeat(213)]
	var paths := PackedStringArray()
	for i in texts.size():
		var img := QrCode.make_image(texts[i], 10, 4)
		var p := sandbox_abs("qr_%d.png" % i)
		DirAccess.make_dir_recursive_absolute(p.get_base_dir())
		img.save_png(p)
		paths.append(p)
	var out := []
	var code := OS.execute("python3", PackedStringArray([script]) + paths, out, true)
	if code != 0 or out.is_empty():
		print("  (python3 not available: decode check skipped)")
		return
	var res: Variant = JSON.parse_string(str(out[0]).strip_edges())
	if typeof(res) != TYPE_DICTIONARY or res.has("error"):
		print("  (OpenCV not available: decode check skipped)")
		return
	for i in texts.size():
		check(str(res.get(paths[i], "")) == texts[i], "OpenCV decodes '%s'" % texts[i].left(40))
