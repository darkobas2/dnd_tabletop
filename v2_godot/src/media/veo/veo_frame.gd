class_name VeoFrame
extends RefCounted
## Frame geometry and images around a Veo request (static; everything but write_meta() is thread-safe). Veo renders
## only 16:9 or 9:16, so the map is fitted into such a frame with even size and offset (yuv420p crops stay exact) over
## blurred bars, and the map rect is kept in the job folder (never beside the map: the scanner would list extra files).

const META_VERSION := 1
const JPEG_QUALITY := 0.92
const BAR_BRIGHTNESS := 0.55
const BAR_BLUR_DIVISOR := 24       ## the bars are downscaled by this much and scaled back up (a wide soft blur)
const MASK_BOOST := 1.6            ## soft analyzer edges -> fully animated core
const MAX_OUTPUT := Vector2i(1920, 1080)


## {canvas: Vector2i, rect: Rect2i, portrait: bool, aspect: "16:9"|"9:16", resolution}
static func layout(src_size: Vector2i, resolution: String) -> Dictionary:
	var portrait := src_size.y > src_size.x
	var canvas := VeoCatalog.frame_size(resolution, portrait)
	var s := minf(float(canvas.x) / maxf(1.0, src_size.x), float(canvas.y) / maxf(1.0, src_size.y))
	var w := clampi(2 * roundi(src_size.x * s / 2.0), 2, canvas.x)
	var h := clampi(2 * roundi(src_size.y * s / 2.0), 2, canvas.y)
	var x := floori((canvas.x - w) / 4.0) * 2   # even offsets (yuv420p)
	var y := floori((canvas.y - h) / 4.0) * 2
	return {"canvas": canvas, "rect": Rect2i(x, y, w, h), "portrait": portrait,
		"aspect": "9:16" if portrait else "16:9", "resolution": resolution}


## The map over a blurred, darkened copy of itself (so Veo does not invent scenery in the bars). RGB8.
static func compose(src: Image, lay: Dictionary) -> Image:
	var canvas: Vector2i = lay.canvas
	var rect: Rect2i = lay.rect
	var map := src.duplicate() as Image
	if map.is_compressed():
		map.decompress()
	if map.get_format() != Image.FORMAT_RGB8:
		map.convert(Image.FORMAT_RGB8)
	var bg := map.duplicate() as Image
	bg.resize(maxi(1, ceili(canvas.x / float(BAR_BLUR_DIVISOR))), maxi(1, ceili(canvas.y / float(BAR_BLUR_DIVISOR))),
		Image.INTERPOLATE_LANCZOS)
	bg.resize(canvas.x, canvas.y, Image.INTERPOLATE_CUBIC)
	bg.adjust_bcs(BAR_BRIGHTNESS, 1.0, 1.0)
	if map.get_size() != rect.size:
		map.resize(rect.size.x, rect.size.y, Image.INTERPOLATE_LANCZOS)
	bg.blit_rect(map, Rect2i(Vector2i.ZERO, rect.size), rect.position)
	return bg


## Worker: composes and writes "<stem>.veo_first.jpg": {ok, error, jpg, meta}; the caller writes the meta on the main thread.
static func prepare(map_path: String, resolution: String, out_dir: String) -> Dictionary:
	var r := MediaFiles.load_image_file(map_path)
	if not r.ok:
		return {"ok": false, "error": "Could not read the map: %s" % r.error}
	var src: Image = r.image
	var lay := layout(src.get_size(), resolution)
	var frame := compose(src, lay)
	var stem := map_path.get_file().get_basename()
	var jpg := out_dir.path_join(stem + ".veo_first.jpg")
	DirAccess.make_dir_recursive_absolute(out_dir)
	var err := frame.save_jpg(jpg, JPEG_QUALITY)
	if err != OK:
		return {"ok": false, "error": "Could not write the first frame (%s)." % error_string(err)}
	var rect: Rect2i = lay.rect
	var meta := {"version": META_VERSION, "source": map_path.get_file(), "source_path": map_path,
		"source_size": [src.get_width(), src.get_height()], "source_mtime": FileAccess.get_modified_time(map_path),
		"canvas": [lay.canvas.x, lay.canvas.y], "rect": [rect.position.x, rect.position.y, rect.size.x, rect.size.y],
		"aspectRatio": lay.aspect, "resolution": resolution, "first_frame": jpg.get_file()}
	return {"ok": true, "error": "", "jpg": jpg, "meta": meta}


static func meta_path(out_dir: String, map_path: String) -> String:
	return out_dir.path_join(map_path.get_file().get_basename() + ".veo.json")


static func write_meta(path: String, meta: Dictionary) -> Error:
	return AdventureConfigPatch.write_atomic(path, meta)


static func read_meta(path: String) -> Dictionary:
	var r := AdventureConfigPatch.read(path)
	return r.data if r.ok and r.data is Dictionary else {}


## The map rect inside the returned video (scaled when Veo returned another size), even-aligned.
static func scale_rect(meta: Dictionary, video_size: Vector2i) -> Rect2i:
	var c: Array = meta.get("canvas", [video_size.x, video_size.y])
	var r: Array = meta.get("rect", [0, 0, video_size.x, video_size.y])
	var fx := float(video_size.x) / maxf(1.0, float(c[0]))
	var fy := float(video_size.y) / maxf(1.0, float(c[1]))
	var x := clampi(2 * int(floor(float(r[0]) * fx / 2.0)), 0, maxi(0, video_size.x - 2))
	var y := clampi(2 * int(floor(float(r[1]) * fy / 2.0)), 0, maxi(0, video_size.y - 2))
	var w := clampi(2 * roundi(float(r[2]) * fx / 2.0), 2, video_size.x - x)
	var h := clampi(2 * roundi(float(r[3]) * fy / 2.0), 2, video_size.y - y)
	return Rect2i(x - x % 2, y - y % 2, w - w % 2, h - h % 2)


## Fitted inside 1920x1080 (1080x1920 for portrait), upscaling allowed, even.
static func output_size(rect_size: Vector2i) -> Vector2i:
	var box := MAX_OUTPUT if rect_size.x >= rect_size.y else Vector2i(MAX_OUTPUT.y, MAX_OUTPUT.x)
	var s := minf(float(box.x) / maxf(1.0, rect_size.x), float(box.y) / maxf(1.0, rect_size.y))
	return Vector2i(clampi(2 * floori(rect_size.x * s / 2.0 + 1e-6), 2, box.x),
		clampi(2 * floori(rect_size.y * s / 2.0 + 1e-6), 2, box.y))


## L8 weights for maskedmerge: max(water, fire, foliage, glow) * MASK_BOOST per texel.
static func motion_mask(analyzer_mask: Image, size: Vector2i) -> Image:
	var m := analyzer_mask.duplicate() as Image
	if m.get_format() != Image.FORMAT_RGBA8:
		m.convert(Image.FORMAT_RGBA8)
	var src := m.get_data()
	var n := m.get_width() * m.get_height()
	var out := PackedByteArray()
	out.resize(n)
	for i in n:
		var q := i * 4
		var v := maxi(maxi(src[q], src[q + 1]), maxi(src[q + 2], src[q + 3]))
		out[i] = mini(255, int(v * MASK_BOOST))
	var g := Image.create_from_data(m.get_width(), m.get_height(), false, Image.FORMAT_L8, out)
	g.resize(size.x, size.y, Image.INTERPOLATE_CUBIC)
	return g


## Share of the map the mask lets Veo animate, 0..1.
static func mask_coverage(mask_l8: Image) -> float:
	var d := mask_l8.get_data()
	if d.is_empty():
		return 0.0
	var total := 0
	for i in range(0, d.size(), 7):   # sampled: plenty for a percentage
		total += d[i]
	return float(total) / (255.0 * ceilf(d.size() / 7.0))


## The map at the loop's output size, RGB8.
static func static_base(src: Image, size: Vector2i) -> Image:
	var img := src.duplicate() as Image
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGB8)
	img.resize(size.x, size.y, Image.INTERPOLATE_LANCZOS)
	return img
