class_name MediaFiles
extends RefCounted
## Static, thread-safe helpers for map and video files: sniffing, header probes, image decoding, cache keys.
## Files are classified by content because extensions lie (a library map named .jpg is really an animated GIF).

const KIND_MISSING := &"missing"
const KIND_UNKNOWN := &"unknown"   ## exists but is not a supported map format
const KIND_IMAGE := &"image"       ## still image Godot can decode
const KIND_GIF := &"gif"           ## whatever its extension; needs ffmpeg
const KIND_VIDEO := &"video"       ## needs a Theora transcode (MediaService)
const KIND_OGV := &"ogv"           ## playable by Godot as is

const VIDEO_EXTENSIONS := ["mp4", "m4v", "mov", "webm", "mkv", "avi"]
const IMAGE_EXTENSIONS := ["jpg", "jpeg", "png", "webp", "bmp", "tga", "svg"]
const POSTER_SUFFIXES := [".poster.jpg", ".poster.jpeg", ".poster.png", ".poster.webp"]
## Bigger images are halved (the map keeps its native pixel size).
const MAX_TEXTURE_SIZE := 16384


## Absolute, simplified (res:// and user:// globalized). Main thread only.
static func normalize_path(path: String) -> String:
	var p := path.strip_edges()
	if p.is_empty():
		return ""
	if p.begins_with("res://") or p.begins_with("user://"):
		p = ProjectSettings.globalize_path(p)
	return p.simplify_path()


## md5("<abs path>|<mtime>|<size>"); "" when the file does not exist.
static func cache_key(path: String) -> String:
	if path.is_empty() or not FileAccess.file_exists(path):
		return ""
	return ("%s|%d|%d" % [path, FileAccess.get_modified_time(path), FileAccess.get_size(path)]).md5_text()


## {kind: KIND_*, format: "jpeg" | "png" | "gif" | "mp4" | "webm" | "ogv" | ...}.
static func sniff(path: String) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return {"kind": KIND_MISSING, "format": ""}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"kind": KIND_MISSING, "format": ""}
	var head := f.get_buffer(64)
	return sniff_bytes(head, path.get_extension().to_lower())


## 64 bytes are plenty; [param ext] only decides formats without magic bytes.
static func sniff_bytes(b: PackedByteArray, ext: String = "") -> Dictionary:
	if _starts_with(b, [0xFF, 0xD8, 0xFF]):
		return {"kind": KIND_IMAGE, "format": "jpeg"}
	if _starts_with(b, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]):
		return {"kind": KIND_IMAGE, "format": "png"}
	if _match_ascii(b, 0, "GIF87a") or _match_ascii(b, 0, "GIF89a"):
		return {"kind": KIND_GIF, "format": "gif"}
	if _match_ascii(b, 0, "RIFF"):
		if _match_ascii(b, 8, "WEBP"):
			return {"kind": KIND_IMAGE, "format": "webp"}
		if _match_ascii(b, 8, "AVI "):
			return {"kind": KIND_VIDEO, "format": "avi"}
	for box in ["ftyp", "moov", "mdat", "free", "wide", "skip", "pnot"]:
		if _match_ascii(b, 4, box):
			return {"kind": KIND_VIDEO, "format": "mp4"}
	if _starts_with(b, [0x1A, 0x45, 0xDF, 0xA3]):
		return {"kind": KIND_VIDEO, "format": "webm"}
	if _match_ascii(b, 0, "OggS"):
		if _find_ascii(b, "theora") >= 0:
			return {"kind": KIND_OGV, "format": "ogv"}
		return {"kind": KIND_UNKNOWN, "format": "ogg"}
	if _match_ascii(b, 0, "BM"):
		return {"kind": KIND_IMAGE, "format": "bmp"}
	# No reliable magic: trust the extension.
	if ext == "tga":
		return {"kind": KIND_IMAGE, "format": "tga"}
	if ext == "svg":
		return {"kind": KIND_IMAGE, "format": "svg"}
	return {"kind": KIND_UNKNOWN, "format": ""}


## "<stem>.poster.jpg" as V1 writes them, or "".
static func find_poster_sidecar(path: String) -> String:
	var stem := path.get_basename()
	for suffix in POSTER_SUFFIXES:
		var p: String = stem + suffix
		if p != path and FileAccess.file_exists(p):
			return p
	return ""


## {ok, image, format, error}; the decoder is picked from the content, not the extension.
static func load_image_file(path: String) -> Dictionary:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		var open_err := FileAccess.get_open_error()
		return {"ok": false, "error": "cannot read '%s' (%s)" % [path.get_file(), error_string(open_err) if open_err != OK else "empty file"]}
	var s := sniff_bytes(bytes.slice(0, 64), path.get_extension().to_lower())
	if s.kind != KIND_IMAGE:
		var what := "a GIF" if s.kind == KIND_GIF else ("a video" if s.kind in [KIND_VIDEO, KIND_OGV] else "not a supported image")
		return {"ok": false, "format": s.format, "error": "'%s' is %s" % [path.get_file(), what]}
	var img := Image.new()
	var err: Error = ERR_FILE_UNRECOGNIZED
	match String(s.format):
		"jpeg": err = img.load_jpg_from_buffer(bytes)
		"png": err = img.load_png_from_buffer(bytes)
		"webp": err = img.load_webp_from_buffer(bytes)
		"bmp": err = img.load_bmp_from_buffer(bytes)
		"tga": err = img.load_tga_from_buffer(bytes)
		"svg": err = img.load_svg_from_buffer(bytes)
	if err != OK or img.is_empty():
		return {"ok": false, "format": s.format, "error": "cannot decode '%s' as %s (%s)" % [path.get_file(), s.format, error_string(err)]}
	return {"ok": true, "image": img, "format": s.format, "error": ""}


## Worker-thread decode to RGBA8 (+ mipmaps, halved past max_size): {ok, image, native_size, error}; the
## texture itself must be created on the main thread.
static func prepare_map_image(path: String, mipmaps: bool, max_size: int = MAX_TEXTURE_SIZE) -> Dictionary:
	var r := load_image_file(path)
	if not r.ok:
		return r
	var img: Image = r.image
	var native := Vector2i(img.get_width(), img.get_height())
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)   # here, so the main thread never converts on upload
	while maxi(img.get_width(), img.get_height()) > max_size:
		img.shrink_x2()
	if mipmaps:
		img.generate_mipmaps()
	return {"ok": true, "image": img, "native_size": native, "format": r.format, "error": ""}


## Size and duration without ffprobe: {ok, width, height, duration, frames (GIF), source: "header"}, or {} when
## the format is not covered or unparsable.
static func probe_header(path: String, sniffed: Dictionary = {}) -> Dictionary:
	var s := sniffed if not sniffed.is_empty() else sniff(path)
	match String(s.get("format", "")):
		"mp4": return probe_mp4(path)
		"gif": return probe_gif(path)
	return {}


static func probe_mp4(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	f.big_endian = true
	var flen := f.get_length()
	var moov := _find_child_box(f, 0, flen, "moov")
	if moov.is_empty():
		return {}
	var duration := 0.0
	var mvhd := _find_child_box(f, moov.body, moov.end, "mvhd")
	if not mvhd.is_empty():
		f.seek(mvhd.body)
		var version := f.get_8()
		f.seek(mvhd.body + 4)
		var timescale := 0
		var dur := 0
		if version == 1:
			f.seek(mvhd.body + 4 + 16)
			timescale = f.get_32()
			dur = f.get_64()
		else:
			f.seek(mvhd.body + 4 + 8)
			timescale = f.get_32()
			dur = f.get_32()
		if timescale > 0 and dur > 0:
			duration = float(dur) / float(timescale)
	var pos: int = moov.body
	while pos < moov.end:
		var box := _read_box(f, pos, moov.end)
		if box.is_empty():
			break
		if box.type == "trak":
			var t := _parse_trak(f, box)
			if t.get("video", false) and t.get("width", 0) > 0 and t.get("height", 0) > 0:
				return {"ok": true, "width": t.width, "height": t.height, "duration": duration, "source": "header"}
		pos = box.end
	return {}


## Header walk without LZW decoding; [param max_frames] > 0 stops early (2 = "is it animated?").
static func probe_gif(path: String, max_frames: int = 0) -> Dictionary:
	var b := FileAccess.get_file_as_bytes(path)
	if b.size() < 13 or not _match_ascii(b, 0, "GIF"):
		return {}
	var w := b[6] | (b[7] << 8)
	var h := b[8] | (b[9] << 8)
	var packed := b[10]
	var i := 13
	if packed & 0x80:
		i += 3 * (1 << ((packed & 7) + 1))
	var frames := 0
	var duration := 0.0
	var delay := 0.0
	var n := b.size()
	while i < n:
		var block := b[i]
		if block == 0x3B:   # trailer
			break
		elif block == 0x21:   # extension
			if i + 1 >= n:
				break
			var label := b[i + 1]
			if label == 0xF9 and i + 5 < n:   # graphic control extension: delay in 1/100 s
				delay = float(b[i + 4] | (b[i + 5] << 8)) / 100.0
			i = _skip_sub_blocks(b, i + 2)
		elif block == 0x2C:   # image descriptor
			if i + 10 > n:
				break
			var ipacked := b[i + 9]
			i += 10
			if ipacked & 0x80:
				i += 3 * (1 << ((ipacked & 7) + 1))
			i = _skip_sub_blocks(b, i + 1)   # skip LZW minimum code size, then data
			frames += 1
			duration += delay if delay >= 0.02 else 0.1   # browsers treat 0/1 cs delays as 100 ms
			delay = 0.0
			if max_frames > 0 and frames >= max_frames:
				break
		else:
			break   # corrupt stream: keep what we have
	if w <= 0 or h <= 0:
		return {}
	return {"ok": true, "width": w, "height": h, "frames": frames, "duration": duration, "source": "header"}


## From ffprobe's JSON: display size (SAR applied, 90/270 degree rotation swaps) and duration.
static func info_from_ffprobe(d: Dictionary) -> Dictionary:
	var streams: Array = d.get("streams", [])
	if streams.is_empty() or not streams[0] is Dictionary:
		return {"ok": false, "error": ""}
	var st: Dictionary = streams[0]
	var w := int(st.get("width", 0))
	var h := int(st.get("height", 0))
	if w <= 0 or h <= 0:
		return {"ok": false, "error": ""}
	var sar := String(st.get("sample_aspect_ratio", "1:1")).split(":")
	if sar.size() == 2 and sar[0].to_int() > 0 and sar[1].to_int() > 0 and sar[0] != sar[1]:
		w = roundi(w * sar[0].to_float() / sar[1].to_float())
	for sd in st.get("side_data_list", []):
		if sd is Dictionary and sd.has("rotation") and absi(int(sd.rotation)) % 180 == 90:
			var tmp := w
			w = h
			h = tmp
	var fmt: Variant = d.get("format", {})
	var dur := String(fmt.get("duration", "0")).to_float() if fmt is Dictionary else 0.0
	return {"ok": true, "width": w, "height": h, "duration": dur, "source": "ffprobe"}


static func _starts_with(b: PackedByteArray, magic: Array) -> bool:
	if b.size() < magic.size():
		return false
	for i in magic.size():
		if b[i] != magic[i]:
			return false
	return true


## Byte-wise: building strings from binary data would trip over NUL bytes.
static func _match_ascii(b: PackedByteArray, from: int, s: String) -> bool:
	if b.size() < from + s.length():
		return false
	for i in s.length():
		if b[from + i] != s.unicode_at(i):
			return false
	return true


static func _find_ascii(b: PackedByteArray, needle: String) -> int:
	var nb := needle.to_ascii_buffer()
	for i in range(0, b.size() - nb.size() + 1):
		var hit := true
		for k in nb.size():
			if b[i + k] != nb[k]:
				hit = false
				break
		if hit:
			return i
	return -1


static func _skip_sub_blocks(b: PackedByteArray, i: int) -> int:
	var n := b.size()
	while i < n:
		var sz := b[i]
		i += 1
		if sz == 0:
			break
		i += sz
	return i


## {type, body, end}, or {} when malformed or outside the limit.
static func _read_box(f: FileAccess, pos: int, limit: int) -> Dictionary:
	if pos + 8 > limit:
		return {}
	f.seek(pos)
	var size := f.get_32()
	var type := f.get_buffer(4).get_string_from_ascii()
	var body := pos + 8
	if size == 1:
		size = f.get_64()
		body = pos + 16
	elif size == 0:
		size = limit - pos
	if size < body - pos or pos + size > limit:
		return {}
	return {"type": type, "body": body, "end": pos + size}


static func _find_child_box(f: FileAccess, from: int, limit: int, type: String) -> Dictionary:
	var pos := from
	while pos < limit:
		var box := _read_box(f, pos, limit)
		if box.is_empty():
			return {}
		if box.type == type:
			return box
		pos = box.end
	return {}


static func _s32(v: int) -> int:
	return v - 0x100000000 if v >= 0x80000000 else v


static func _parse_trak(f: FileAccess, trak: Dictionary) -> Dictionary:
	var out := {"video": false, "width": 0, "height": 0}
	var pos: int = trak.body
	while pos < trak.end:
		var box := _read_box(f, pos, trak.end)
		if box.is_empty():
			break
		if box.type == "tkhd":
			f.seek(box.body)
			var version := f.get_8()
			# Skip version/flags, times, track id, duration, reserved, layer, volume: the matrix follows.
			f.seek(box.body + 4 + (32 if version == 1 else 20) + 16)
			var m := []
			for k in 9:
				m.append(_s32(f.get_32()))
			var w := roundi(f.get_32() / 65536.0)
			var h := roundi(f.get_32() / 65536.0)
			# A 90/270 degree rotation matrix (a == 0 and d == 0) transposes the displayed picture.
			if m[0] == 0 and m[4] == 0 and (m[1] != 0 or m[3] != 0):
				var tmp := w
				w = h
				h = tmp
			out.width = w
			out.height = h
		elif box.type == "mdia":
			var hdlr := _find_child_box(f, box.body, box.end, "hdlr")
			if not hdlr.is_empty():
				f.seek(hdlr.body + 8)
				out.video = f.get_buffer(4).get_string_from_ascii() == "vide"
		pos = box.end
	return out
