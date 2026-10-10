class_name PhotoCapture
extends RefCounted
## The player's photo before it goes anywhere: decoded from the webcam or a file (turned upright by its EXIF orientation),
## cropped, at most 1024 px and re-encoded as JPEG (no EXIF or GPS survives). Also the webcams' list and the guard that
## keeps test runs and tools off the real cameras.

const MAX_SIDE := 1024
const JPEG_QUALITY := 0.85
const MAX_FILE_BYTES := 30 * 1024 * 1024
## Set (any value) to keep the real cameras closed.
const ENV_NO_CAMERA := "DND_NO_CAMERA"
## Set by tests/run_tests.sh: test runs never open a camera either.
const ENV_TEST_RUN := "DND_ASSETS_READONLY"
const SYS_VIDEO := "/sys/class/video4linux"
const CAPTURE_SIZE := Vector2i(1280, 720)
## The EXIF block sits in the first segments of a JPEG.
const EXIF_SCAN_BYTES := 256 * 1024
const EXIF_ID: PackedByteArray = [0x45, 0x78, 0x69, 0x66, 0, 0] # "Exif\0\0"
const TAG_ORIENTATION := 0x0112


## False in test runs, tools and headless runs: only the DM opens a camera, in the running app.
static func real_devices_allowed() -> bool:
	if OS.has_environment(ENV_NO_CAMERA) or OS.has_environment(ENV_TEST_RUN):
		return false
	return DisplayServer.get_name() != "headless"


## RGB8, at most MAX_SIDE px; [param square]: the centered square (a webcam frame's head and shoulders).
static func normalize(src: Image, square: bool = false) -> Image:
	var img: Image = src.duplicate()
	if img.is_compressed():
		img.decompress()
	if square and img.get_width() != img.get_height():
		var side := mini(img.get_width(), img.get_height())
		img = img.get_region(Rect2i((img.get_width() - side) >> 1, (img.get_height() - side) >> 1, side, side))
	var k := minf(1.0, float(MAX_SIDE) / maxi(img.get_width(), img.get_height()))
	if k < 1.0:
		img.resize(maxi(1, roundi(img.get_width() * k)), maxi(1, roundi(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	if img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGB8)
	return img


## The bytes that are stored and sent: a fresh JPEG of the pixels only.
static func encode_jpeg(img: Image) -> PackedByteArray:
	return img.save_jpg_to_buffer(JPEG_QUALITY)


## {ok, image, error}: JPEG, PNG, WebP or BMP by content; a JPEG turned upright as its EXIF orientation says (phones
## store portrait shots sideways with orientation 6 or 8).
static func load_photo_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "The file %s does not exist." % path.get_file()}
	if FileAccess.get_size(path) > MAX_FILE_BYTES:
		return {"ok": false, "error": "%s is larger than %d MB." % [path.get_file(), MAX_FILE_BYTES >> 20]}
	var ext := path.get_extension().to_lower()
	if ext in ["heic", "heif", "avif"]:
		return {"ok": false, "error": "%s is a %s photo, which cannot be read here: save it as JPEG first." % [path.get_file(), ext.to_upper()]}
	var r := MediaFiles.load_image_file(path)
	if not r.ok:
		return {"ok": false, "error": "%s cannot be used as a photo: %s." % [path.get_file(), r.error]}
	var img: Image = r.image
	var f := FileAccess.open(path, FileAccess.READ)
	if f != null:
		img = apply_orientation(img, exif_orientation(f.get_buffer(mini(EXIF_SCAN_BYTES, int(f.get_length())))))
	if img.get_width() < 64 or img.get_height() < 64:
		return {"ok": false, "error": "%s is too small (%d×%d) for a likeness." % [path.get_file(), img.get_width(), img.get_height()]}
	return {"ok": true, "image": img, "error": ""}


## The EXIF Orientation (1-8) of a JPEG's first bytes; 1 when there is none.
static func exif_orientation(jpeg: PackedByteArray) -> int:
	if jpeg.size() < 4 or jpeg[0] != 0xFF or jpeg[1] != 0xD8:
		return 1
	var i := 2
	while i + 4 <= jpeg.size() and jpeg[i] == 0xFF:
		var marker := jpeg[i + 1]
		if marker == 0xFF:
			i += 1 # fill byte
			continue
		if marker == 0xDA or marker == 0xD9:
			return 1 # the image data starts: no EXIF before it
		var length := (jpeg[i + 2] << 8) | jpeg[i + 3]
		if length < 2:
			return 1
		if marker == 0xE1 and jpeg.slice(i + 4, i + 10) == EXIF_ID:
			return _tiff_orientation(jpeg.slice(i + 10, mini(jpeg.size(), i + 2 + length)))
		i += 2 + length
	return 1


## [param img] upright for EXIF orientation [param o]: 2-8 mirror and/or turn it, anything else leaves it.
static func apply_orientation(img: Image, o: int) -> Image:
	if o < 2 or o > 8:
		return img
	var out: Image = img.duplicate()
	if out.is_compressed():
		out.decompress()
	match o:
		2:
			out.flip_x()
		3:
			out.rotate_180()
		4:
			out.flip_y()
		5: # transpose
			out.rotate_90(CLOCKWISE)
			out.flip_x()
		6:
			out.rotate_90(CLOCKWISE)
		7: # transverse
			out.rotate_90(CLOCKWISE)
			out.flip_y()
		8:
			out.rotate_90(COUNTERCLOCKWISE)
	return out


## The Orientation tag of IFD0 in a TIFF block (either byte order).
static func _tiff_orientation(t: PackedByteArray) -> int:
	if t.size() < 8:
		return 1
	var le := t[0] == 0x49 and t[1] == 0x49
	if not le and not (t[0] == 0x4D and t[1] == 0x4D):
		return 1
	if _u16(t, 2, le) != 42:
		return 1
	var ifd := _u16(t, 4, le) << 16 | _u16(t, 6, le) if not le else _u16(t, 4, le) | _u16(t, 6, le) << 16
	if ifd < 8 or ifd + 2 > t.size():
		return 1
	for k in _u16(t, ifd, le):
		var e := ifd + 2 + k * 12
		if e + 10 > t.size():
			break
		if _u16(t, e, le) == TAG_ORIENTATION:
			var v := _u16(t, e + 8, le)
			return v if v >= 1 and v <= 8 else 1
	return 1


static func _u16(t: PackedByteArray, at: int, le: bool) -> int:
	return (t[at] | t[at + 1] << 8) if le else (t[at] << 8 | t[at + 1])


## The V4L2 capture devices from sysfs (their names only; no device is opened): [{id: "video0", path: "/dev/video0",
## name}]. [param sys_root] is a fake folder in tests.
static func list_v4l2_devices(sys_root: String = SYS_VIDEO) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(sys_root):
		return out
	var names := Array(DirAccess.get_directories_at(sys_root))
	for entry in DirAccess.get_files_at(sys_root):
		names.append(entry) # sysfs lists the device entries as links
	names.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	for d: String in names:
		if not d.begins_with("video"):
			continue
		var index := FileAccess.get_file_as_string(sys_root.path_join(d).path_join("index")).strip_edges()
		if index != "" and index != "0":
			continue # metadata nodes of the same camera
		var device_name := FileAccess.get_file_as_string(sys_root.path_join(d).path_join("name")).strip_edges()
		var short := device_name.get_slice(":", 0).strip_edges().replace("_", " ")
		out.append({"id": d, "path": "/dev/" + d, "name": short if short != "" else d})
	return out


## ffmpeg reading [param device] (a /dev/video path), or [param input] when given (tests: a lavfi test source).
static func ffmpeg_input_args(device: String, input: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	if not input.is_empty():
		return input
	return PackedStringArray(["-f", "v4l2", "-input_format", "mjpeg", "-video_size", "%dx%d" % [CAPTURE_SIZE.x, CAPTURE_SIZE.y],
		"-i", device])


## One still on stdout, after the camera's exposure settled (the first frames are skipped).
static func ffmpeg_still_args(device: String, input: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	var args := PackedStringArray(["-hide_banner", "-nostdin", "-loglevel", "error"])
	args.append_array(ffmpeg_input_args(device, input))
	args.append_array(["-vf", "select=gte(n\\,15),scale='min(%d,iw)':-2" % CAPTURE_SIZE.x, "-frames:v", "1", "-q:v", "2",
		"-f", "image2pipe", "-c:v", "mjpeg", "pipe:1"])
	return args


## A preview stream of JPEG frames on stdout.
static func ffmpeg_stream_args(device: String, input: PackedStringArray = PackedStringArray(), fps: int = 8) -> PackedStringArray:
	var args := PackedStringArray(["-hide_banner", "-nostdin", "-loglevel", "error"])
	args.append_array(ffmpeg_input_args(device, input))
	args.append_array(["-vf", "fps=%d,scale='min(%d,iw)':-2" % [fps, CAPTURE_SIZE.x], "-q:v", "4", "-f", "image2pipe",
		"-c:v", "mjpeg", "pipe:1"])
	return args


## Splits complete JPEGs (SOI ... EOI) off the front of [param buf]; what is left stays in it.
static func take_jpegs(buf: PackedByteArray) -> Dictionary:
	var frames: Array[PackedByteArray] = []
	var start := 0
	var i := 0
	var n := buf.size()
	var begin := -1
	while i < n - 1:
		if buf[i] == 0xFF:
			var b := buf[i + 1]
			if b == 0xD8 and begin < 0:
				begin = i
			elif b == 0xD9 and begin >= 0:
				frames.append(buf.slice(begin, i + 2))
				start = i + 2
				begin = -1
				i += 1
		i += 1
	var rest := buf.slice(begin if begin >= 0 else start)
	return {"frames": frames, "rest": rest}
