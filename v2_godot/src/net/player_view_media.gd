class_name PlayerViewMedia
extends RefCounted

## What the browser gets for a map or token file: MIME type from the content (not the extension),
## whether it is a video, and the pixel size read from the file header (no full decode).

const MIME_BY_FORMAT := {
	"jpeg": "image/jpeg", "png": "image/png", "webp": "image/webp", "bmp": "image/bmp",
	"tga": "image/x-tga", "svg": "image/svg+xml", "gif": "image/gif",
	"mp4": "video/mp4", "webm": "video/webm", "mov": "video/quicktime", "mkv": "video/x-matroska",
	"avi": "video/x-msvideo", "ogv": "video/ogg",
}


## {exists, kind, mime, is_video, width, height, serve_path, key}. Videos report 0x0 (the browser
## measures them). An .ogv map is served through its poster because browsers dropped Theora.
static func describe(path: String) -> Dictionary:
	var d := {"exists": false, "kind": MediaFiles.KIND_MISSING, "mime": "", "is_video": false,
		"width": 0, "height": 0, "serve_path": "", "key": ""}
	if path == "" or not FileAccess.file_exists(path):
		return d
	var s := MediaFiles.sniff(path)
	var kind: StringName = s["kind"]
	if kind == MediaFiles.KIND_OGV:
		var poster := MediaFiles.find_poster_sidecar(path)
		if poster != "":
			var pd := describe(poster)
			pd["key"] = file_key(path)
			return pd
	if kind == MediaFiles.KIND_MISSING or kind == MediaFiles.KIND_UNKNOWN:
		return d
	d["exists"] = true
	d["kind"] = kind
	d["serve_path"] = path
	d["mime"] = MIME_BY_FORMAT.get(str(s["format"]), "application/octet-stream")
	d["key"] = file_key(path)
	if kind == MediaFiles.KIND_VIDEO or kind == MediaFiles.KIND_OGV:
		d["is_video"] = true
	else:
		var px := image_size(path, str(s["format"]))
		d["width"] = px.x
		d["height"] = px.y
	return d


## The map players see for [param map_path]: its player version when it has one (decision D35), else the map itself.
static func served_map(map_path: String) -> String:
	var p := player_version(map_path)
	return p if p != "" else map_path


## The player version of a map: encounter.json's "player_map" for its main map, else "<stem>.player.<ext>" next to it;
## "" when there is none or its proportions differ from the map's (the grid would not line up).
static func player_version(map_path: String) -> String:
	var p := player_candidate(map_path)
	return p if p != "" and same_shape(map_path, p) else ""


## The player version's file whatever its proportions ("" when none exists).
static func player_candidate(map_path: String) -> String:
	if map_path == "" or not FileAccess.file_exists(map_path):
		return ""
	var dir := map_path.get_base_dir()
	var file := map_path.get_file()
	var enc := dir.path_join(CampaignStore.ENCOUNTER_FILE)
	if FileAccess.file_exists(enc):
		var parsed := JsonCodec.parse(FileAccess.get_file_as_string(enc))
		var data: Dictionary = parsed["data"] if parsed["ok"] and typeof(parsed["data"]) == TYPE_DICTIONARY else {}
		var named := Coerce.to_str(data.get("player_map"), "")
		if named != "" and named != file and Coerce.to_str(data.get("map"), "") == file and not named.contains("/") \
				and not named.contains("\\") and FileAccess.file_exists(dir.path_join(named)):
			return dir.path_join(named)
	var found := player_files(map_path)
	return found[0] if not found.is_empty() else ""


## Every "<stem>.player.<ext>" next to the map, matched in any letter case as the scanners hide them (".player.JPG"
## too); the exact lower-case name first.
static func player_files(map_path: String) -> PackedStringArray:
	var dir := map_path.get_base_dir()
	var stem := map_path.get_file().get_basename()
	var out := PackedStringArray()
	if map_path == "" or not DirAccess.dir_exists_absolute(dir):
		return out
	var exts := AssetScanner.IMAGE_EXTENSIONS + AssetScanner.VIDEO_EXTENSIONS
	var exact := PackedStringArray()
	for ext in exts:
		exact.append("%s.player.%s" % [stem, ext])
	var wanted := (stem + ".player").to_lower()
	for f in DirAccess.get_files_at(dir):
		if f.get_basename().to_lower() == wanted and f.get_extension().to_lower() in exts:
			out.append(dir.path_join(f))
	var order := func(p: String) -> int:
		var i := exact.find(p.get_file())
		return i if i >= 0 else exts.size() + exts.find(p.get_extension().to_lower())
	var sorted := Array(out)
	sorted.sort_custom(func(a: String, b: String) -> bool: return order.call(a) < order.call(b))
	return PackedStringArray(sorted)


## Whether two maps have the same proportions (within 2 %); a size that cannot be read counts as different.
static func same_shape(a: String, b: String) -> bool:
	return same_proportions(CampaignReadiness.map_size(a), CampaignReadiness.map_size(b))


static func same_proportions(pa: Vector2, pb: Vector2) -> bool:
	if pa.x <= 0.0 or pa.y <= 0.0 or pb.x <= 0.0 or pb.y <= 0.0:
		return false
	return absf(pa.y / pa.x - pb.y / pb.x) <= 0.02 * (pa.y / pa.x)


## Identity of a file's content ("" when missing): path, mtime and size.
static func file_key(path: String) -> String:
	if path == "" or not FileAccess.file_exists(path):
		return ""
	return "%s|%d|%d" % [path, FileAccess.get_modified_time(path), FileAccess.get_size(path)]


## MIME for token art (png/jpeg/webp by content; image/png otherwise, like V1's default).
static func token_mime(path: String) -> String:
	var s := MediaFiles.sniff(path)
	return MIME_BY_FORMAT.get(str(s["format"]), "image/png") if s["kind"] == MediaFiles.KIND_IMAGE or s["kind"] == MediaFiles.KIND_GIF else "image/png"


## Pixel size from the header (JPEG, PNG, WebP, BMP, GIF); decodes the image only as a last resort.
static func image_size(path: String, format: String = "") -> Vector2i:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return Vector2i.ZERO
	var fmt := format
	if fmt == "":
		fmt = str(MediaFiles.sniff(path)["format"])
	var px := Vector2i.ZERO
	match fmt:
		"png":
			px = _png_size(f)
		"jpeg":
			px = _jpeg_size(f)
		"webp":
			px = _webp_size(f)
		"bmp":
			px = _bmp_size(f)
		"gif":
			var g := MediaFiles.probe_gif(path)
			if g.get("ok", false):
				px = Vector2i(int(g.get("width", 0)), int(g.get("height", 0)))
	f = null
	if px.x > 0 and px.y > 0:
		return px
	var r := MediaFiles.load_image_file(path)
	if r["ok"]:
		var img: Image = r["image"]
		return Vector2i(img.get_width(), img.get_height())
	return Vector2i.ZERO


static func _png_size(f: FileAccess) -> Vector2i:
	if f.get_length() < 24:
		return Vector2i.ZERO
	f.seek(16)
	f.big_endian = true
	var w := f.get_32()
	var h := f.get_32()
	return Vector2i(w, h)


## Walks the JPEG segments to the first SOFn marker (only a few bytes are read per segment).
static func _jpeg_size(f: FileAccess) -> Vector2i:
	var length := f.get_length()
	f.big_endian = true
	var pos := 2
	while pos + 4 <= length:
		f.seek(pos)
		var marker_prefix := f.get_8()
		if marker_prefix != 0xFF:
			return Vector2i.ZERO
		var marker := f.get_8()
		while marker == 0xFF and f.get_position() < length:   # fill bytes
			marker = f.get_8()
		if marker == 0xD8 or (marker >= 0xD0 and marker <= 0xD7) or marker == 0x01:   # no length
			pos = f.get_position()
			continue
		if marker == 0xD9 or marker == 0xDA:   # end of image / scan data: no SOF found
			return Vector2i.ZERO
		var seg_len := f.get_16()
		var is_sof := marker >= 0xC0 and marker <= 0xCF and marker != 0xC4 and marker != 0xC8 and marker != 0xCC
		if is_sof:
			f.get_8()   # precision
			var h := f.get_16()
			var w := f.get_16()
			return Vector2i(w, h)
		pos = f.get_position() + seg_len - 2
	return Vector2i.ZERO


static func _webp_size(f: FileAccess) -> Vector2i:
	if f.get_length() < 30:
		return Vector2i.ZERO
	f.seek(12)
	var chunk := f.get_buffer(4).get_string_from_ascii()
	f.big_endian = false
	match chunk:
		"VP8 ":
			f.seek(26)
			return Vector2i(f.get_16() & 0x3FFF, f.get_16() & 0x3FFF)
		"VP8L":
			f.seek(21)
			var b0 := f.get_8()
			var b1 := f.get_8()
			var b2 := f.get_8()
			var b3 := f.get_8()
			return Vector2i(1 + (b0 | ((b1 & 0x3F) << 8)), 1 + ((b1 >> 6) | (b2 << 2) | ((b3 & 0x0F) << 10)))
		"VP8X":
			f.seek(24)
			var w := f.get_8() | (f.get_8() << 8) | (f.get_8() << 16)
			var h := f.get_8() | (f.get_8() << 8) | (f.get_8() << 16)
			return Vector2i(w + 1, h + 1)
	return Vector2i.ZERO


static func _bmp_size(f: FileAccess) -> Vector2i:
	if f.get_length() < 26:
		return Vector2i.ZERO
	f.seek(18)
	f.big_endian = false
	var w := _s32(f.get_32())
	var h := _s32(f.get_32())
	return Vector2i(absi(w), absi(h))


static func _s32(v: int) -> int:
	return v - 0x100000000 if v >= 0x80000000 else v
