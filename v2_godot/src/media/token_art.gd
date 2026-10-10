class_name TokenArt
extends RefCounted

## Token art for the 2D tokens, the 3D standees and the player view: trimmed to its drawn part and, in the "none" and
## "thin_black" modes, its white sticker rim removed ("thin_black" draws a thin dark outline instead); processed once
## on a worker and cached in user://token_art. TokenDisplay holds the mode setting and the size rules.

## One file's art in one outline mode.
class Art extends RefCounted:
	var path := ""
	var mode := &""
	## "<mtime>-<size>" of the file it was made from.
	var stamp := ""
	var texture: Texture2D = null
	## RGBA8, full size only (alpha-accurate picking reads it).
	var image: Image = null
	## The drawn part inside image.
	var content := Rect2i()
	## The processed PNG in the cache ("" for the original art).
	var file := ""
	## Share of the source file's longest side its drawn part covers (0 = unknown).
	var source_fill := 0.0

	func aspect() -> float:
		return float(content.size.x) / maxf(1.0, float(content.size.y))

	## Share of the image's longest side the drawn part covers.
	func fill() -> float:
		if image == null:
			return 0.0
		return float(maxi(content.size.x, content.size.y)) / float(maxi(1, maxi(image.get_width(), image.get_height())))


const OUTLINE_THIN := &"thin_black"
const OUTLINE_NONE := &"none"
const OUTLINE_ORIGINAL := &"original"
const OUTLINE_MODES: Array[StringName] = [OUTLINE_THIN, OUTLINE_NONE, OUTLINE_ORIGINAL]
const DEFAULT_CACHE_DIR := "user://token_art"
## Part of the cache key: bump it whenever the processing changes.
const PROCESS_VERSION := 1
## Longest side of the processed drawn part, px.
const MAX_SIDE := 512
## Transparent border around the drawn part, px.
const MARGIN := 2
## The drawn part's bounding box ignores fainter haze.
const ALPHA_DRAWN := 24
const ALPHA_SOLID := 128
## Rim pixels: every channel at least RIM_MIN and at most RIM_SPREAD apart (near-white, unsaturated).
const RIM_MIN := 200
const RIM_SPREAD := 40
## A sticker rim exists when this share of the art's outermost pixels is rim-white.
const RIM_DETECT := 0.6
## An almost all-white token is left alone rather than removing more than this share of it.
const RIM_MAX_SHARE := 0.5
## Outline radius as a share of the drawn part's longest side: ~1.5-2.5 px at a usual table zoom.
const OUTLINE_SHARE := 0.025
const OUTLINE_MIN_PX := 1.5
const OUTLINE_COLOR := Color8(20, 16, 14)
## Drawn share of an unprocessed token file (until its processed art is ready).
const DEFAULT_FILL := 0.85
## Arts kept in memory; older ones are read back from the disk cache when needed again.
const MAX_CACHED := 64

## Tests point it into their sandbox.
static var cache_dir := DEFAULT_CACHE_DIR
static var _cache: Dictionary = {}    # "path|mode" -> Art
static var _waiting: Dictionary = {}  # "path|mode" -> Array[Callable]


## Calls on_ready(art: Art) on the main thread once [param path]'s art is ready in [param mode]; art is null when the
## file cannot be read.
static func request(path: String, on_ready: Callable, mode: StringName) -> void:
	if path == "":
		on_ready.call(null)
		return
	var key := path + "|" + mode
	var stamp := file_stamp(path)
	var art: Art = _cache.get(key)
	if art != null and art.stamp == stamp:
		on_ready.call(art if art.texture != null else null)
		return
	if _waiting.has(key):
		(_waiting[key] as Array).append(on_ready)
		return
	_waiting[key] = [on_ready]
	var dir := "" if mode == OUTLINE_ORIGINAL else ProjectSettings.globalize_path(cache_dir)
	var job := _prepare.bind(path, mode, stamp, dir)
	var media := MediaService.get_instance()
	if media == null:
		_on_prepared(job.call(), key, path, mode, stamp)
	else:
		media.run_async(job, _on_prepared.bind(key, path, mode, stamp))


## The ready art of [param path] in [param mode], or null.
static func get_cached(path: String, mode: StringName) -> Art:
	var art: Art = _cache.get(path + "|" + mode)
	return art if art != null and art.texture != null and art.stamp == file_stamp(path) else null


static func is_busy() -> bool:
	return not _waiting.is_empty()


## Frees the memory of the other modes' art (views reload in [param mode]).
static func keep_only_mode(mode: StringName) -> void:
	for key: String in _cache.keys():
		if not key.ends_with("|" + mode):
			_cache.erase(key)


## Forgets the art in memory (the files in the cache stay).
static func clear() -> void:
	_cache.clear()
	_waiting.clear()


static func clear_disk_cache() -> void:
	var dir := ProjectSettings.globalize_path(cache_dir)
	if SafeFiles.is_link(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))


static func file_stamp(path: String) -> String:
	if path == "" or not FileAccess.file_exists(path):
		return ""
	return "%d-%d" % [FileAccess.get_modified_time(path), FileAccess.get_size(path)]


## What the player view serves for [param path] in [param mode] right now: {file, fill, version, png}. The processed
## PNG once ready; until then the original file (processing starts, [param on_ready] is called when it is done).
static func web_art(path: String, mode: StringName, on_ready: Callable = Callable()) -> Dictionary:
	var stamp := file_stamp(path)
	var art: Art = _cache.get(path + "|" + mode)
	if art != null and art.stamp != stamp:
		art = null
	if art == null and on_ready.is_valid():
		request(path, func(_a: Art) -> void: on_ready.call(), mode)
	var out := {"file": path, "fill": DEFAULT_FILL, "version": stamp, "png": false}
	if art == null or art.texture == null:
		return out
	if art.file != "" and FileAccess.file_exists(art.file):
		return {"file": art.file, "fill": art.fill(), "version": "%s-%s%d" % [stamp, String(mode).left(1), PROCESS_VERSION], "png": true}
	if art.source_fill > 0.0:
		out["fill"] = art.source_fill
	return out


# Worker thread: the cached PNG when there is one, else the file processed (and cached).
static func _prepare(path: String, mode: StringName, stamp: String, dir: String) -> Dictionary:
	var file := ""
	if dir != "" and stamp != "":
		file = dir.path_join("%s.png" % ("%s|%s|%s|%d" % [path, stamp, mode, PROCESS_VERSION]).md5_text())
		if FileAccess.file_exists(file):
			var cached := Image.load_from_file(file)
			if cached != null and not cached.is_empty():
				if cached.get_format() != Image.FORMAT_RGBA8:
					cached.convert(Image.FORMAT_RGBA8)
				return _finish(cached, file, 0.0)
	var r := MediaFiles.load_image_file(path)
	if not r.ok:
		return {"ok": false}
	var res := process_image(r.image, mode)
	var img: Image = res["image"]
	if file != "":
		DirAccess.make_dir_recursive_absolute(dir)
		var part := file + ".part"
		if img.save_png(part) == OK:
			DirAccess.rename_absolute(part, file) # whole files only: the player view serves them
		else:
			file = ""
	return _finish(img, file, res["source_fill"])


static func _finish(img: Image, file: String, source_fill: float) -> Dictionary:
	var content := img.get_used_rect()
	img.generate_mipmaps()
	return {"ok": true, "image": img, "content": content, "file": file, "source_fill": source_fill}


static func _on_prepared(result: Variant, key: String, path: String, mode: StringName, stamp: String) -> void:
	var art := Art.new()
	art.path = path
	art.mode = mode
	art.stamp = stamp
	if typeof(result) == TYPE_DICTIONARY and (result as Dictionary).get("ok", false):
		art.image = result["image"]
		art.content = result["content"]
		art.file = result["file"]
		art.source_fill = result["source_fill"]
		art.texture = ImageTexture.create_from_image(art.image)
		art.image.clear_mipmaps() # the texture has them; picking reads the full size only
	_cache.erase(key)
	_cache[key] = art
	while _cache.size() > MAX_CACHED:
		_cache.erase(_cache.keys()[0])
	var callbacks: Array = _waiting.get(key, [])
	_waiting.erase(key)
	for cb: Callable in callbacks:
		if cb.is_valid():
			cb.call(art if art.texture != null else null)


## The processing (any thread): {image: square RGBA8 canvas with the drawn part centered, rim: rim pixels removed,
## source_fill: share of the source's longest side its drawn part covers}.
static func process_image(src: Image, mode: StringName) -> Dictionary:
	var img: Image = src.duplicate()
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	var src_side := maxi(img.get_width(), img.get_height())
	var used := img.get_used_rect()
	if used.size.x <= 0 or used.size.y <= 0:
		return {"image": _square(img), "rim": 0, "source_fill": 1.0}
	img = img.get_region(used)
	var k := minf(1.0, float(MAX_SIDE) / maxi(img.get_width(), img.get_height()))
	if k < 1.0:
		img.fix_alpha_edges() # transparent pixels' color would bleed into the resized edge
		img.resize(maxi(1, roundi(img.get_width() * k)), maxi(1, roundi(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	var drawn := drawn_rect(img, ALPHA_DRAWN)
	if drawn.size.x > 0 and drawn.size != img.get_size():
		img = img.get_region(drawn)
	var source_fill := clampf(maxi(img.get_width(), img.get_height()) / k / float(src_side), 0.0, 1.0)
	var rim := 0
	if mode != OUTLINE_ORIGINAL:
		rim = remove_rim(img)
		var trimmed := drawn_rect(img, ALPHA_DRAWN)
		if trimmed.size.x > 0 and trimmed.size != img.get_size():
			img = img.get_region(trimmed)
		if mode == OUTLINE_THIN:
			img = add_outline(img, maxf(OUTLINE_MIN_PX, OUTLINE_SHARE * maxi(img.get_width(), img.get_height())))
			img = img.get_region(drawn_rect(img, ALPHA_DRAWN))
	return {"image": _square(img), "rim": rim, "source_fill": source_fill}


## Bounding box of the pixels at least [param min_alpha] opaque.
static func drawn_rect(img: Image, min_alpha: int) -> Rect2i:
	var w := img.get_width()
	var h := img.get_height()
	var d := img.get_data()
	var x0 := w
	var x1 := -1
	var y0 := h
	var y1 := -1
	for y in h:
		var row := y * w * 4 + 3
		for x in w:
			if d[row + x * 4] >= min_alpha:
				x0 = mini(x0, x)
				x1 = maxi(x1, x)
				if y0 > y:
					y0 = y
				y1 = y
	return Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1) if x1 >= 0 else Rect2i()


## Removes a white sticker rim in place: near-white, unsaturated pixels connected through such pixels to the
## transparent outside, when most of the art's outer edge is like that. Whites the art's own outline encloses
## (eyes, highlights) are not connected and stay. Returns the number of pixels removed.
static func remove_rim(img: Image) -> int:
	var w := img.get_width()
	var h := img.get_height()
	var n := w * h
	var d := img.get_data()
	var cls := PackedByteArray() # 0 outside, 1 rim-white, 2 art, 4 faint white (the rim's anti-aliased edge)
	cls.resize(n)
	var solid := 0
	for i in n:
		var o := i * 4
		var lo := mini(d[o], mini(d[o + 1], d[o + 2]))
		var white := lo >= RIM_MIN and maxi(d[o], maxi(d[o + 1], d[o + 2])) - lo <= RIM_SPREAD
		if d[o + 3] < ALPHA_SOLID:
			if white and d[o + 3] > 0:
				cls[i] = 4
			continue
		solid += 1
		cls[i] = 1 if white else 2
	var queue := PackedInt32Array()
	queue.resize(n)
	var tail := 0
	var edge := 0
	for i in n:
		if cls[i] & 3 == 0:
			continue
		var x := i % w
		if x == 0 or x == w - 1 or i < w or i >= n - w or cls[i - 1] & 3 == 0 or cls[i + 1] & 3 == 0 or cls[i - w] & 3 == 0 or cls[i + w] & 3 == 0:
			edge += 1
			if cls[i] == 1:
				queue[tail] = i
				tail += 1
	if edge == 0 or tail < edge * RIM_DETECT:
		return 0
	var gone := PackedByteArray() # 1 = removed rim, 2 = art pixel already un-mixed
	gone.resize(n)
	for k in tail:
		gone[queue[k]] = 1
	var head := 0
	while head < tail:
		var p := queue[head]
		head += 1
		var x := p % w
		if x > 0 and cls[p - 1] & 5 != 0 and gone[p - 1] == 0:
			gone[p - 1] = 1
			queue[tail] = p - 1
			tail += 1
		if x < w - 1 and cls[p + 1] & 5 != 0 and gone[p + 1] == 0:
			gone[p + 1] = 1
			queue[tail] = p + 1
			tail += 1
		if p >= w and cls[p - w] & 5 != 0 and gone[p - w] == 0:
			gone[p - w] = 1
			queue[tail] = p - w
			tail += 1
		if p + w < n and cls[p + w] & 5 != 0 and gone[p + w] == 0:
			gone[p + w] = 1
			queue[tail] = p + w
			tail += 1
	var removed := 0
	for k in tail:
		if cls[queue[k]] == 1:
			removed += 1
	if removed > solid * RIM_MAX_SHARE:
		return 0
	for k in tail:
		d[queue[k] * 4 + 3] = 0
	# Art pixels next to the rim were blended with its white: take the white back out.
	for k in tail:
		var p := queue[k]
		var px := p % w
		@warning_ignore("integer_division")
		var py := p / w
		for dy in range(-1, 2):
			var yy := py + dy
			if yy < 0 or yy >= h:
				continue
			for dx in range(-1, 2):
				var xx := px + dx
				if xx < 0 or xx >= w:
					continue
				var q := yy * w + xx
				if gone[q] == 0 and d[q * 4 + 3] > 0:
					gone[q] = 2
					_unmix_white(d, q * 4)
	img.set_data(w, h, false, Image.FORMAT_RGBA8, d)
	return removed


## Color-to-alpha against white: the art color and coverage a white-blended pixel came from.
static func _unmix_white(d: PackedByteArray, o: int) -> void:
	var lo := mini(d[o], mini(d[o + 1], d[o + 2]))
	var t := 1.0 - lo / 255.0
	if t <= 0.004:
		d[o + 3] = 0
		return
	for c in 3:
		d[o + c] = clampi(roundi((d[o + c] - lo) / t), 0, 255)
	d[o + 3] = roundi(d[o + 3] * t)


## [param img] on a canvas grown by the outline, with a dark outline of [param radius] px under it (nearest-edge
## distances spread outward from the art's solid edge, anti-aliased).
static func add_outline(img: Image, radius: float) -> Image:
	var pad := ceili(radius) + 2
	var w := img.get_width() + pad * 2
	var h := img.get_height() + pad * 2
	var out := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	out.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i(pad, pad))
	var d := out.get_data()
	var n := w * h
	var near := PackedInt32Array()
	near.resize(n)
	near.fill(-1)
	var dist2 := PackedFloat32Array()
	dist2.resize(n)
	var queue := PackedInt32Array()
	queue.resize(n)
	var tail := 0
	var col := [OUTLINE_COLOR.r8, OUTLINE_COLOR.g8, OUTLINE_COLOR.b8]
	for i in n:
		var a := d[i * 4 + 3]
		if a < ALPHA_SOLID:
			continue
		if a < 255:
			_over_outline(d, i * 4, 1.0, col)
		# the padding keeps every solid pixel off the border
		if d[i * 4 - 1] < ALPHA_SOLID or d[i * 4 + 7] < ALPHA_SOLID or d[(i - w) * 4 + 3] < ALPHA_SOLID or d[(i + w) * 4 + 3] < ALPHA_SOLID:
			near[i] = i
			queue[tail] = i
			tail += 1
	var limit := (radius + 1.5) * (radius + 1.5)
	var head := 0
	while head < tail:
		var p := queue[head]
		head += 1
		var s := near[p]
		var sx := s % w
		@warning_ignore("integer_division")
		var sy := s / w
		var px := p % w
		@warning_ignore("integer_division")
		var py := p / w
		for dy in range(-1, 2):
			var yy := py + dy
			if yy < 0 or yy >= h:
				continue
			for dx in range(-1, 2):
				var xx := px + dx
				if xx < 0 or xx >= w:
					continue
				var q := yy * w + xx
				if d[q * 4 + 3] >= ALPHA_SOLID:
					continue
				var dd := float((xx - sx) * (xx - sx) + (yy - sy) * (yy - sy))
				if dd <= limit and (near[q] < 0 or dd < dist2[q]):
					near[q] = s
					dist2[q] = dd
					if tail >= queue.size():
						queue.resize(queue.size() * 2)
					queue[tail] = q
					tail += 1
	for i in n:
		if near[i] >= 0 and d[i * 4 + 3] < ALPHA_SOLID:
			var cov := clampf(radius + 1.0 - sqrt(dist2[i]), 0.0, 1.0)
			if cov > 0.0:
				_over_outline(d, i * 4, cov, col)
	out.set_data(w, h, false, Image.FORMAT_RGBA8, d)
	return out


## The pixel at [param o] drawn over the outline color with [param cov] coverage.
static func _over_outline(d: PackedByteArray, o: int, cov: float, col: Array) -> void:
	var a := d[o + 3] / 255.0
	var under := cov * (1.0 - a)
	var out_a := a + under
	if out_a <= 0.0:
		return
	for c in 3:
		d[o + c] = clampi(roundi((d[o + c] * a + int(col[c]) * under) / out_a), 0, 255)
	d[o + 3] = clampi(roundi(out_a * 255.0), 0, 255)


## Square canvas, drawn part centered, MARGIN transparent px around it; transparent pixels take their neighbours'
## color so filtering never shows a halo.
static func _square(img: Image) -> Image:
	var side := maxi(img.get_width(), img.get_height()) + MARGIN * 2
	var out := Image.create_empty(side, side, false, Image.FORMAT_RGBA8)
	@warning_ignore("integer_division")
	out.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i((side - img.get_width()) / 2, (side - img.get_height()) / 2))
	out.fix_alpha_edges()
	return out
