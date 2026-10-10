extends RefCounted
## Test material for the AI token code: simulated model output (a figure with a white die-cut rim on a flat key colour,
## its cast shadow, a gap inside an arm, noise and JPEG artefacts) with its true alpha, a JPEG carrying EXIF and GPS
## data, a fake sysfs camera list and a stand-in for the CameraServer. Nothing here touches a real camera.

const INK := Color(0.08, 0.06, 0.05)
const RIM := 0.022
const INK_W := 0.007


## {image: RGB8 simulated output, alpha: L8 true coverage}; [param jpeg] adds JPEG q90 artefacts.
static func sticker(side: int, key: Color, jpeg: bool = true, seed_value: int = 7) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var rgb := PackedByteArray()
	rgb.resize(side * side * 3)
	var alpha := PackedByteArray()
	alpha.resize(side * side)
	var s := float(side)
	for y in side:
		for x in side:
			var p := Vector2((x + 0.5) / s, (y + 0.5) / s)
			var d := figure_sdf(p)
			var c: Color
			if d < -INK_W:
				c = Color(0.86, 0.68, 0.55) if p.y < 0.43 else Color(0.25, 0.42, 0.72).darkened(clampf((p.y - 0.4) * 0.6, 0.0, 0.4))
			elif d < 0.0:
				c = INK
			elif d < RIM:
				c = Color(0.98, 0.98, 0.97)
			else:
				c = key
				var sh := Vector2((p.x - 0.5) / 0.22, (p.y - 0.9) / 0.045)
				if sh.length() < 1.0:
					c = key.darkened(0.45)
			if d < RIM:
				alpha[y * side + x] = 255
			var vig := 1.0 - 0.06 * ((p - Vector2(0.5, 0.5)).length_squared() * 2.0)
			var o := (y * side + x) * 3
			rgb[o] = clampi(roundi(c.r * 255.0 * vig + rng.randfn(0.0, 2.0)), 0, 255)
			rgb[o + 1] = clampi(roundi(c.g * 255.0 * vig + rng.randfn(0.0, 2.0)), 0, 255)
			rgb[o + 2] = clampi(roundi(c.b * 255.0 * vig + rng.randfn(0.0, 2.0)), 0, 255)
	var img := Image.create_from_data(side, side, false, Image.FORMAT_RGB8, rgb)
	if jpeg:
		var j := Image.new()
		j.load_jpg_from_buffer(img.save_jpg_to_buffer(0.9))
		img = j
	return {"image": img, "alpha": Image.create_from_data(side, side, false, Image.FORMAT_L8, alpha)}


## Negative inside: head, body, legs and an arm bent into a ring whose inside is background (a hole).
static func figure_sdf(p: Vector2) -> float:
	var head := (p - Vector2(0.5, 0.3)).length() - 0.12
	var body := _ellipse(p - Vector2(0.5, 0.58), Vector2(0.15, 0.21))
	var leg_l := _box(p - Vector2(0.44, 0.8), Vector2(0.035, 0.08))
	var leg_r := _box(p - Vector2(0.56, 0.8), Vector2(0.035, 0.08))
	var ring := absf((p - Vector2(0.69, 0.55)).length() - 0.07) - 0.025
	return minf(minf(minf(head, body), minf(leg_l, leg_r)), ring)


## A library token (or any RGBA art) on a flat key colour like model output: {image, alpha}.
static func composite(art: Image, side: int, key: Color, seed_value: int = 3) -> Dictionary:
	var a: Image = art.duplicate()
	a.convert(Image.FORMAT_RGBA8)
	var k := 0.8 * side / maxf(a.get_width(), a.get_height())
	a.resize(maxi(1, roundi(a.get_width() * k)), maxi(1, roundi(a.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	var canvas := Image.create(side, side, false, Image.FORMAT_RGBA8)
	canvas.fill(key)
	var truth := Image.create(side, side, false, Image.FORMAT_L8)
	var off := Vector2i((side - a.get_width()) >> 1, (side - a.get_height()) >> 1)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for y in a.get_height():
		for x in a.get_width():
			var px := a.get_pixel(x, y)
			var at := Vector2i(x, y) + off
			canvas.set_pixelv(at, key.lerp(Color(px.r, px.g, px.b), px.a))
			truth.set_pixelv(at, Color(px.a, px.a, px.a))
	for y in side:
		for x in side:
			var c := canvas.get_pixel(x, y)
			canvas.set_pixel(x, y, Color(clampf(c.r + rng.randfn(0.0, 2.0) / 255.0, 0.0, 1.0),
				clampf(c.g + rng.randfn(0.0, 2.0) / 255.0, 0.0, 1.0), clampf(c.b + rng.randfn(0.0, 2.0) / 255.0, 0.0, 1.0)))
	canvas.convert(Image.FORMAT_RGB8)
	var j := Image.new()
	j.load_jpg_from_buffer(canvas.save_jpg_to_buffer(0.9))
	return {"image": j, "alpha": truth}


## Coverage overlap (alpha >= 128) of a keyed RGBA8 image with the true L8 alpha.
static func iou(keyed: Image, truth: Image) -> float:
	var d := keyed.get_data()
	var t := truth.get_data()
	var inter := 0
	var uni := 0
	for i in t.size():
		var a := d[i * 4 + 3] >= 128
		var b := t[i] >= 128
		if a and b:
			inter += 1
		if a or b:
			uni += 1
	return float(inter) / maxf(1.0, uni)


## A JPEG of [param img] with an EXIF segment holding [param marker] (GPS-like data).
static func jpeg_with_exif(img: Image, marker: String) -> PackedByteArray:
	var jpg := img.save_jpg_to_buffer(0.9)
	var payload := "Exif".to_ascii_buffer()
	payload.append_array([0, 0, 0x4D, 0x4D, 0, 0x2A, 0, 0, 0, 8, 0, 0])
	payload.append_array(marker.to_ascii_buffer())
	var seg := PackedByteArray([0xFF, 0xE1, (payload.size() + 2) >> 8, (payload.size() + 2) & 0xFF])
	seg.append_array(payload)
	var out := jpg.slice(0, 2)
	out.append_array(seg)
	out.append_array(jpg.slice(2))
	return out


## A JPEG of [param img] whose EXIF IFD0 holds ImageWidth and Orientation [param o] ([param le]: "II" byte order, else "MM").
static func jpeg_with_orientation(img: Image, o: int, le: bool) -> PackedByteArray:
	var u16 := func(v: int) -> PackedByteArray: return PackedByteArray([v & 0xFF, v >> 8]) if le else PackedByteArray([v >> 8, v & 0xFF])
	var tiff := PackedByteArray([0x49, 0x49] if le else [0x4D, 0x4D])
	tiff.append_array(u16.call(42))
	tiff.append_array(PackedByteArray([8, 0, 0, 0] if le else [0, 0, 0, 8]))
	tiff.append_array(u16.call(2))
	for entry: Array in [[0x0100, img.get_width()], [0x0112, o]]:
		tiff.append_array(u16.call(entry[0]))
		tiff.append_array(u16.call(3)) # SHORT
		tiff.append_array(PackedByteArray([1, 0, 0, 0] if le else [0, 0, 0, 1]))
		tiff.append_array(u16.call(entry[1]))
		tiff.append_array(PackedByteArray([0, 0]))
	tiff.append_array(PackedByteArray([0, 0, 0, 0]))
	var payload := PackedByteArray([0x45, 0x78, 0x69, 0x66, 0, 0])
	payload.append_array(tiff)
	var jpg := img.save_jpg_to_buffer(0.95)
	var out := jpg.slice(0, 2)
	out.append_array(PackedByteArray([0xFF, 0xE1, (payload.size() + 2) >> 8, (payload.size() + 2) & 0xFF]))
	out.append_array(payload)
	out.append_array(jpg.slice(2))
	return out


## What a camera stores for the upright [param up] with EXIF orientation [param o] (the EXIF definitions of row 0 and
## column 0, e.g. 6: row 0 is the right-hand side, column 0 the top).
static func stored_for_orientation(up: Image, o: int) -> Image:
	var w := up.get_width()
	var h := up.get_height()
	var s := Image.create(h if o >= 5 else w, w if o >= 5 else h, false, Image.FORMAT_RGB8)
	for v in h:
		for u in w:
			var at := Vector2i(u, v)
			match o:
				2: at = Vector2i(w - 1 - u, v)
				3: at = Vector2i(w - 1 - u, h - 1 - v)
				4: at = Vector2i(u, h - 1 - v)
				5: at = Vector2i(v, u)
				6: at = Vector2i(v, w - 1 - u)
				7: at = Vector2i(h - 1 - v, w - 1 - u)
				8: at = Vector2i(h - 1 - v, u)
			s.set_pixelv(at, up.get_pixel(u, v))
	return s


## A sysfs-like camera list: [[folder, name, index], ...].
static func fake_sysfs(root: String, entries: Array) -> void:
	for e: Array in entries:
		var dir := root.path_join(String(e[0]))
		DirAccess.make_dir_recursive_absolute(dir)
		var f := FileAccess.open(dir.path_join("name"), FileAccess.WRITE)
		f.store_string(String(e[1]) + "\n")
		f.close()
		var i := FileAccess.open(dir.path_join("index"), FileAccess.WRITE)
		i.store_string(str(e[2]) + "\n")
		i.close()


static func find_bytes(hay: PackedByteArray, needle: PackedByteArray) -> int:
	if needle.is_empty():
		return -1
	var i := hay.find(needle[0])
	while i >= 0 and i + needle.size() <= hay.size():
		if hay.slice(i, i + needle.size()) == needle:
			return i
		i = hay.find(needle[0], i + 1)
	return -1


static func _ellipse(p: Vector2, r: Vector2) -> float:
	return (Vector2(p.x / r.x, p.y / r.y).length() - 1.0) * minf(r.x, r.y)


static func _box(p: Vector2, half: Vector2) -> float:
	var q := Vector2(absf(p.x), absf(p.y)) - half
	return Vector2(maxf(q.x, 0.0), maxf(q.y, 0.0)).length() + minf(maxf(q.x, q.y), 0.0)


## A stand-in for the CameraServer: feeds that record what was asked of them, frames pushed by the test.
class FakeCameraApi:
	extends RefCounted
	var monitoring := false
	var feed_list: Array = []
	var calls: Array = []

	func add_feed(id: int, feed_name: String, formats: Array) -> FakeFeed:
		var f := FakeFeed.new()
		f.id = id
		f.feed_name = feed_name
		f.formats = formats
		f.calls = calls
		feed_list.append(f)
		return f

	func is_monitoring() -> bool:
		return monitoring

	func set_monitoring(on: bool) -> void:
		monitoring = on
		calls.append("monitoring %s" % on)

	func feeds() -> Array:
		return feed_list if monitoring else []

	func make_texture(feed: Object) -> Texture2D:
		calls.append("texture %d" % (feed as FakeFeed).id)
		return ImageTexture.create_from_image(Image.create(8, 8, false, Image.FORMAT_RGB8))

	func still(feed: Object, _texture: Texture2D) -> Image:
		return (feed as FakeFeed).image


class FakeFeed:
	extends RefCounted
	signal frame_changed
	var id := 0
	var feed_name := ""
	var formats: Array = []
	var calls: Array = []
	var image: Image = null
	var feed_is_active := false:
		set(on):
			feed_is_active = on
			calls.append("active %s" % on)

	func get_id() -> int:
		return id

	func get_name() -> String:
		return feed_name

	func set_format(index: int, _params: Dictionary) -> bool:
		calls.append("format %d" % index)
		return true

	func push(img: Image) -> void:
		image = img
		frame_changed.emit()
